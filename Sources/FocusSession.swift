import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import UniformTypeIdentifiers

struct AppChoice {
    let url: URL
    let bundleID: String
    let name: String

    init?(url: URL) {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url),
              let identifier = bundle.bundleIdentifier,
              identifier != Bundle.main.bundleIdentifier else { return nil }
        self.url = url
        bundleID = identifier
        name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }
}

private struct VisibleWindow {
    let pid: pid_t
    let owner: String
    let frame: CGRect
    let level: Int

    var isWorkWindow: Bool {
        level == Int(CGWindowLevelForKey(.normalWindow)) && frame.width >= 80 && frame.height >= 60
    }

    static func current() -> [VisibleWindow] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? NSNumber,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  let level = window[kCGWindowLayer as String] as? Int,
                  level >= Int(CGWindowLevelForKey(.normalWindow)),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { return nil }
            return VisibleWindow(pid: pid.int32Value, owner: window[kCGWindowOwnerName as String] as? String ?? "",
                                 frame: frame, level: level)
        }
    }
}

@MainActor
final class FocusSession: ObservableObject {
    enum Permission {
        case accessibility, inputMonitoring

        var name: String {
            self == .accessibility ? "Accessibility" : "Input Monitoring"
        }

        var settingsURL: URL {
            let pane = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ListenEvent"
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
        }
    }

    private enum Suspension: Hashable {
        case sleep, displaySleep, inactiveUser, lockScreen
    }

    private struct Run {
        let id = UUID()
        let choice: AppChoice
        var clock: FocusClock
        var foregroundDeadline: TimeInterval
        var hasEnteredTarget = false
        var openInProgress = false
        var lastOpen: TimeInterval = 0
        var lastActivation: TimeInterval = 0
        var target: NSRunningApplication?
    }

    @Published private(set) var selectedApp: AppChoice?
    @Published var duration = "120"
    @Published private(set) var message: String?
    @Published private(set) var missingPermission: Permission?
    @Published private(set) var running = false

    weak var settingsWindow: NSWindow?

    private let workspace = NSWorkspace.shared
    private let input = InputGuard()
    private let display = SessionDisplay()
    private let selfPID = ProcessInfo.processInfo.processIdentifier
    private var run: Run?
    private var timer: Timer?
    private var suspended = Set<Suspension>()
    private var hiddenApps: [pid_t: NSRunningApplication] = [:]
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var screenObservers: [NSObjectProtocol] = []
    private var visible: [VisibleWindow] = []
    private var lastWindowRead: TimeInterval = 0

    var minutes: Int? { FocusDuration.minutes(from: duration) }

    init() {
        let defaults = UserDefaults.standard
        if let location = defaults.string(forKey: "targetPath") {
            selectedApp = AppChoice(url: URL(fileURLWithPath: location))
        }
        if selectedApp == nil, let word = workspace.urlForApplication(withBundleIdentifier: "com.microsoft.Word") {
            selectedApp = AppChoice(url: word)
        }
        if let priorDuration = defaults.string(forKey: "durationMinutes"), FocusDuration.minutes(from: priorDuration) != nil {
            duration = priorDuration
        }
        input.isEnforcing = { [weak self] in self?.isEnforcing == true }
        input.targetIsFrontmost = { [weak self] in self?.targetIsFrontmost == true }
        input.allowsPointerAt = { [weak self] point in self?.allowsPointer(at: point) == true }
        input.onEmergencyExit = { [weak self] in
            self?.finish("Session ended early.", showSettings: false)
        }
        input.onFailure = { [weak self] in
            self?.finish("Input protection was interrupted. Your session was released.", showSettings: true)
        }
    }

    func chooseApp() {
        guard !running else { return }
        let chooser = NSOpenPanel()
        chooser.title = "Choose the app to focus on"
        chooser.prompt = "Choose App"
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.allowedContentTypes = [.applicationBundle]
        chooser.allowsMultipleSelection = false
        chooser.canChooseFiles = true
        chooser.canChooseDirectories = false
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        guard let app = AppChoice(url: url) else {
            message = "Choose a different installed macOS app."
            return
        }
        selectedApp = app
        message = nil
        UserDefaults.standard.set(app.url.path, forKey: "targetPath")
    }

    func openPermissionSettings() {
        guard let missingPermission else { return }
        workspace.open(missingPermission.settingsURL)
    }

    func start() {
        guard run == nil, let selectedApp, let minutes else { return }
        message = nil
        missingPermission = nil
        guard AXIsProcessTrusted() else {
            missingPermission = .accessibility
            message = "Enable Lock In under Accessibility in System Settings, then click Start Focus again."
            return
        }
        guard input.install() else {
            missingPermission = .inputMonitoring
            message = "Enable Lock In under Input Monitoring. Reopen Lock In if macOS asks you to."
            return
        }
        UserDefaults.standard.set(String(minutes), forKey: "durationMinutes")
        run = Run(choice: selectedApp, clock: FocusClock(seconds: TimeInterval(minutes * 60)),
                  foregroundDeadline: ProcessInfo.processInfo.systemUptime + 15)
        observeWorkspace()
        running = true
        message = "Opening \(selectedApp.name)…"
        openTarget()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func shutDown() {
        finish(nil, showSettings: false)
    }

    private var targetIsFrontmost: Bool {
        guard let target = run?.target, !target.isTerminated else { return false }
        return workspace.frontmostApplication?.processIdentifier == target.processIdentifier
    }

    private var isEnforcing: Bool {
        run?.hasEnteredTarget == true && suspended.isEmpty && !systemInFront
    }

    private var systemInFront: Bool {
        guard let app = workspace.frontmostApplication else { return true }
        return isProtected(app)
    }

    private func isProtected(_ app: NSRunningApplication) -> Bool {
        switch app.bundleIdentifier {
        case "com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent",
             "com.apple.CoreServicesUIAgent":
            return true
        default:
            return false
        }
    }

    private func openTarget() {
        guard let current = run, !current.openInProgress else { return }
        run?.openInProgress = true
        run?.lastOpen = ProcessInfo.processInfo.systemUptime
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        if let target = NSRunningApplication.runningApplications(withBundleIdentifier: current.choice.bundleID).first,
           NSApp.isActive {
            NSApp.yieldActivation(to: target)
        }
        workspace.openApplication(at: current.choice.url, configuration: configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self, self.run?.id == current.id else { return }
                self.run?.openInProgress = false
                guard let app, error == nil, app.activationPolicy != .prohibited else {
                    self.finish("Couldn’t open \(current.choice.name). Choose an app with a visible window.", showSettings: true)
                    return
                }
                self.run?.target = app
                self.update()
            }
        }
    }

    private func update() {
        guard let current = run else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !suspended.isEmpty || systemInFront {
            run?.clock.sample(at: now, focused: false)
            display.hide()
            return
        }

        input.check(at: now)
        guard run != nil else { return }
        if !targetIsFrontmost, now >= current.foregroundDeadline {
            finish("Couldn’t return to \(current.choice.name). Open it once and try again.", showSettings: true)
            return
        }
        guard let target = current.target, !target.isTerminated else {
            run?.clock.sample(at: now, focused: false)
            display.hide()
            if now - current.lastOpen >= 1 { openTarget() }
            return
        }

        let frontmost = targetIsFrontmost
        if frontmost, !current.hasEnteredTarget {
            run?.hasEnteredTarget = true
            settingsWindow?.orderOut(nil)
            hideOtherApps(than: target.processIdentifier)
        }

        if frontmost {
            run?.foregroundDeadline = now + 15
            refreshWindows(at: now)
            let working = visible.first { $0.pid == target.processIdentifier && $0.isWorkWindow }
            run?.clock.sample(at: now, focused: working != nil)
            guard let clock = run?.clock else { return }
            if clock.remaining <= 0 {
                finish("Focus session complete.", showSettings: false)
                return
            }
            display.showTimer(app: current.choice.name, seconds: clock.displaySeconds,
                              running: working != nil, on: working?.frame)
        } else {
            run?.clock.sample(at: now, focused: false)
            if current.hasEnteredTarget {
                display.showShield(app: current.choice.name, seconds: current.clock.displaySeconds)
            }
            if now - current.lastOpen >= 2, now > current.foregroundDeadline - 12 {
                openTarget()
            } else if now - current.lastActivation >= 0.55, !current.openInProgress {
                run?.lastActivation = now
                returnToTarget(target)
            }
        }
    }

    private func returnToTarget(_ target: NSRunningApplication) {
        if target.isHidden { target.unhide() }
        let applicationElement = AXUIElementCreateApplication(target.processIdentifier)
        AXUIElementSetMessagingTimeout(applicationElement, 0.1)
        let result = AXUIElementSetAttributeValue(applicationElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if result != .success {
            if NSApp.isActive { NSApp.yieldActivation(to: target) }
            _ = target.activate(options: [])
        }
    }

    private func hideOtherApps(than targetPID: pid_t) {
        for app in workspace.runningApplications { hideApp(app, otherThan: targetPID) }
    }

    private func hideApp(_ app: NSRunningApplication, otherThan targetPID: pid_t) {
        let pid = app.processIdentifier
        guard pid != targetPID, pid != selfPID,
              app.activationPolicy == .regular, !app.isTerminated, !app.isHidden,
              !isProtected(app) else { return }
        if app.hide() { hiddenApps[pid] = app }
    }

    private func refreshWindows(at now: TimeInterval) {
        guard now - lastWindowRead >= 0.06 else { return }
        visible = VisibleWindow.current()
        lastWindowRead = now
    }

    private func allowsPointer(at point: CGPoint) -> Bool {
        guard let targetPID = run?.target?.processIdentifier else { return false }
        refreshWindows(at: ProcessInfo.processInfo.systemUptime)
        let overMenuBar = SessionDisplay.menuBarContains(point)
        for window in visible where window.pid != selfPID && window.frame.contains(point) {
            if window.pid == targetPID { return true }
            let layer = window.level
            if overMenuBar, layer == Int(CGWindowLevelForKey(.mainMenuWindow)) { return true }
            if window.owner == "Window Server" { continue }
            if let owner = NSRunningApplication(processIdentifier: window.pid) {
                let identifier = owner.bundleIdentifier ?? ""
                if isProtected(owner) || identifier.hasPrefix("com.apple.inputmethod.") ||
                    identifier == "com.apple.CharacterPaletteIM" ||
                    identifier.hasPrefix("com.apple.appkit.xpc.openAndSavePanelService") { return true }
            }
            return false
        }
        return overMenuBar
    }

    private func finish(_ message: String?, showSettings: Bool) {
        guard run != nil else { return }
        run = nil
        timer?.invalidate()
        timer = nil
        input.remove()
        display.hide()
        for (center, observer) in observers { center.removeObserver(observer) }
        for observer in screenObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        observers.removeAll()
        screenObservers.removeAll()
        suspended.removeAll()
        for app in hiddenApps.values where !app.isTerminated { app.unhide() }
        hiddenApps.removeAll()
        visible.removeAll()
        running = false
        self.message = message
        if showSettings { showSetup() }
    }

    func showSetup() {
        guard !isEnforcing else { return }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func observeWorkspace() {
        let center = workspace.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            observe(center, name: name) { session, notice in
                let app = notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if let app, let target = session.run?.target, session.isEnforcing {
                    if notice.name == NSWorkspace.didActivateApplicationNotification, app != target {
                        session.run?.clock.sample(at: ProcessInfo.processInfo.systemUptime, focused: false)
                    }
                    session.hideApp(app, otherThan: target.processIdentifier)
                }
                session.update()
            }
        }
        observe(center, name: NSWorkspace.activeSpaceDidChangeNotification) { session, _ in
            session.lastWindowRead = 0
            session.update()
        }
        observe(.default, name: NSApplication.didChangeScreenParametersNotification) { session, _ in
            session.lastWindowRead = 0
            session.display.hide()
            session.update()
        }
        let changes: [(Notification.Name, Suspension, Bool)] = [
            (NSWorkspace.willSleepNotification, .sleep, true),
            (NSWorkspace.didWakeNotification, .sleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true),
            (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .inactiveUser, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .inactiveUser, false),
        ]
        for (name, reason, paused) in changes {
            observe(center, name: name) { session, _ in session.setSuspended(reason, paused) }
        }
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            let observer = distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSuspended(.lockScreen, locked) }
            }
            screenObservers.append(observer)
        }
    }

    private func observe(_ center: NotificationCenter, name: Notification.Name,
                         action: @escaping @MainActor (FocusSession, Notification) -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notice in
            MainActor.assumeIsolated {
                if let self { action(self, notice) }
            }
        }
        observers.append((center, observer))
    }

    private func setSuspended(_ reason: Suspension, _ paused: Bool) {
        if paused {
            suspended.insert(reason)
            input.resetInputState()
        } else {
            suspended.remove(reason)
            run?.foregroundDeadline = ProcessInfo.processInfo.systemUptime + 15
        }
        update()
    }
}
