import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import UniformTypeIdentifiers

struct AppChoice: Identifiable, Equatable {
    let url: URL
    let bundleID: String
    let name: String

    var id: String { bundleID }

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

    static func unique(_ choices: [AppChoice]) -> [AppChoice] {
        var seen = Set<String>()
        return choices.filter { seen.insert($0.id).inserted }
    }
}

@MainActor
final class FocusSession: ObservableObject {
    private enum Suspension: Hashable {
        case sleep, displaySleep, inactiveUser, lockScreen
    }

    private struct AppOpening {
        let id = UUID()
        let choice: AppChoice
        var deadline: TimeInterval
    }

    private struct Run {
        let apps: [AppChoice]
        let allowedIDs: Set<String>
        var clock: FocusClock
        var engaged = false
        var opening: AppOpening?
        var lastAllowedID: String?
        var nextRefocus: TimeInterval = 0
        var openingError: String?

        init(apps: [AppChoice], seconds: TimeInterval) {
            self.apps = apps
            allowedIDs = Set(apps.map(\.id))
            clock = FocusClock(seconds: seconds)
        }

        func allows(_ app: NSRunningApplication) -> Bool {
            guard let id = app.bundleIdentifier else { return false }
            return allowedIDs.contains(id)
        }
    }

    @Published private(set) var selectedApps: [AppChoice] = []
    @Published var duration = "120"
    @Published private(set) var message: String?
    @Published private(set) var missingPermission: FocusPermission?
    @Published private(set) var running = false

    weak var settingsWindow: NSWindow?

    private let workspace = NSWorkspace.shared
    private let input = InputGuard()
    private let display = SessionDisplay()
    private let lockInPID = ProcessInfo.processInfo.processIdentifier
    private var run: Run?
    private var timer: Timer?
    private var suspended = Set<Suspension>()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var screenObservers: [NSObjectProtocol] = []
    private var desktop: FocusDesktop?
    private var lastWindowRead: TimeInterval = 0

    var minutes: Int? { FocusDuration.minutes(from: duration) }

    var permissionName: String? {
        missingPermission?.settingsName(on: ProcessInfo.processInfo.operatingSystemVersion)
    }

    var canRevealApp: Bool {
        let url = Bundle.main.bundleURL
        return url.pathExtension == "app" && !url.pathComponents.contains("AppTranslocation")
    }

    var permissionRecovery: String? {
        guard let permissionName else { return nil }
        if !canRevealApp {
            return "Move Lock In.app to Applications in Finder, then reopen it from there and add it under \(permissionName)."
        }
        return "If Lock In is already enabled, remove its entry with − and add this copy with +. Then quit and reopen Lock In."
    }

    init() {
        let defaults = UserDefaults.standard
        if let paths = defaults.stringArray(forKey: "targetPaths") {
            selectedApps = AppChoice.unique(paths.compactMap { AppChoice(url: URL(fileURLWithPath: $0)) })
        } else if let path = defaults.string(forKey: "targetPath"),
                  let prior = AppChoice(url: URL(fileURLWithPath: path)) {
            selectedApps = [prior]
        } else if let url = workspace.urlForApplication(withBundleIdentifier: "com.microsoft.Word"),
                  let word = AppChoice(url: url) {
            selectedApps = [word]
        }
        if let prior = defaults.string(forKey: "durationMinutes"), FocusDuration.minutes(from: prior) != nil {
            duration = prior
        }
        input.isEnforcing = { [weak self] in self?.isEnforcing == true }
        input.allowedAppIsFrontmost = { [weak self] in self?.allowedFrontApp != nil }
        input.allowsPointerAt = { [weak self] point in self?.allowsPointer(at: point) == true }
        input.onFailure = { [weak self] in
            self?.finish("Input protection was interrupted. Your session ended.", showSettings: true)
        }
        display.onSwitch = { [weak self] choice in self?.open(choice) }
        display.onEnd = { [weak self] in self?.endEarly() }
    }

    func chooseApps() {
        guard !running else { return }
        let chooser = NSOpenPanel()
        chooser.title = "Choose focus apps"
        chooser.prompt = "Add Apps"
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.allowedContentTypes = [.applicationBundle]
        chooser.allowsMultipleSelection = true
        chooser.canChooseFiles = true
        chooser.canChooseDirectories = false
        guard chooser.runModal() == .OK else { return }
        let apps = chooser.urls.compactMap { AppChoice(url: $0) }
        guard !apps.isEmpty else {
            message = "Choose an installed macOS app."
            return
        }
        selectedApps = AppChoice.unique(selectedApps + apps)
        saveApps()
        message = nil
    }

    func removeApp(_ app: AppChoice) {
        guard !running else { return }
        selectedApps.removeAll { $0.id == app.id }
        saveApps()
        message = nil
    }

    private func saveApps() {
        UserDefaults.standard.set(selectedApps.map(\.url.path), forKey: "targetPaths")
    }

    func openPermissionSettings() {
        guard let missingPermission else { return }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if let url = missingPermission.settingsURL(on: version), workspace.open(url) { return }
        if let settingsApp = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            workspace.open(settingsApp)
        }
    }

    func revealRunningApp() {
        guard canRevealApp else { return }
        workspace.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func recheckPermission() {
        guard let missingPermission else { return }
        let allowed: Bool
        switch missingPermission {
        case .deviceControl: allowed = AXIsProcessTrusted()
        case .eventControl: allowed = AXIsProcessTrusted() && CGPreflightPostEventAccess()
        case .inputMonitoring: allowed = CGPreflightListenEventAccess()
        }
        if allowed {
            self.missingPermission = nil
            message = nil
        }
    }

    private func showPermission(_ permission: FocusPermission) {
        missingPermission = permission
        let pane = permission.settingsName(on: ProcessInfo.processInfo.operatingSystemVersion)
        message = "Enable this copy of Lock In under \(pane)."
    }

    func start() {
        guard run == nil, let firstApp = selectedApps.first, let minutes else { return }
        message = nil
        missingPermission = nil
        guard AXIsProcessTrusted() else {
            showPermission(.deviceControl)
            return
        }
        guard input.install() else {
            if !CGPreflightPostEventAccess() {
                showPermission(.eventControl)
            } else if !CGPreflightListenEventAccess() {
                showPermission(.inputMonitoring)
            } else {
                message = "macOS couldn’t start the input filter. Quit and reopen Lock In, then try again."
            }
            return
        }
        UserDefaults.standard.set(String(minutes), forKey: "durationMinutes")
        run = Run(apps: selectedApps, seconds: TimeInterval(minutes * 60))
        observeWorkspace()
        running = true
        message = "Opening \(firstApp.name)…"
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        open(firstApp)
    }

    func endEarly() { finish("Focus session ended early.", showSettings: false) }

    func shutDown() { finish(nil, showSettings: false) }

    private var allowedFrontApp: NSRunningApplication? {
        guard let run, let app = workspace.frontmostApplication, run.allows(app) else { return nil }
        return app
    }

    private var isEnforcing: Bool {
        run?.engaged == true && suspended.isEmpty && !systemInFront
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

    private func open(_ app: AppChoice) {
        guard run?.allowedIDs.contains(app.id) == true else { return }
        let opening = AppOpening(choice: app, deadline: ProcessInfo.processInfo.systemUptime + 12)
        run?.opening = opening
        run?.openingError = nil

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first,
           NSApp.isActive {
            NSApp.yieldActivation(to: running)
        }
        workspace.openApplication(at: app.url, configuration: configuration) { [weak self] application, error in
            DispatchQueue.main.async {
                guard let self, self.run?.opening?.id == opening.id else { return }
                if application == nil || application?.activationPolicy == .prohibited || error != nil {
                    self.openingFailed(app)
                }
                self.update()
            }
        }
    }

    private func openingFailed(_ app: AppChoice) {
        let feedback = "Couldn’t open \(app.name)."
        if run?.engaged == true {
            run?.opening = nil
            run?.openingError = feedback
        } else {
            finish(feedback, showSettings: true)
        }
    }

    private func update() {
        guard run != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !suspended.isEmpty || systemInFront {
            run?.clock.sample(at: now, focused: false)
            display.hide()
            return
        }

        input.check(at: now)
        let front = allowedFrontApp
        if let front {
            if run?.engaged == false {
                run?.engaged = true
                settingsWindow?.orderOut(nil)
            }
            run?.lastAllowedID = front.bundleIdentifier
            if run?.opening?.choice.id == front.bundleIdentifier { run?.opening = nil }
        }
        if let opening = run?.opening, now >= opening.deadline {
            openingFailed(opening.choice)
        }
        guard let current = run, current.engaged else { return }

        refreshDesktop(at: now)
        let workWindow = front.flatMap { desktop?.workWindow(for: $0.processIdentifier) }
        run?.clock.sample(at: now, focused: workWindow != nil)
        guard let updated = run else { return }
        if updated.clock.remaining <= 0 {
            finish("Focus session complete.", showSettings: false)
            return
        }

        let status: String
        if let opening = updated.opening {
            status = "Opening \(opening.choice.name)…"
        } else if let error = updated.openingError {
            status = error
        } else if let front, workWindow != nil {
            status = current.apps.first { $0.id == front.bundleIdentifier }?.name ?? "Focus time remaining"
        } else if front != nil {
            status = "Open a window to continue"
        } else {
            status = "Choose a focus app to continue"
        }

        display.show(apps: current.apps, frontID: front?.bundleIdentifier,
                     seconds: updated.clock.displaySeconds, status: status,
                     counting: workWindow != nil, workWindow: workWindow,
                     regions: desktop?.maskRegions(below: SessionDisplay.maskLevel.rawValue) ?? [])

        if front == nil, current.opening == nil, now >= current.nextRefocus {
            run?.nextRefocus = now + 0.55
            refocusLastRunningApp(current)
        }
    }

    private func refocusLastRunningApp(_ current: Run) {
        let running = workspace.runningApplications.filter { !$0.isTerminated && current.allows($0) }
        guard let app = running.first(where: { $0.bundleIdentifier == current.lastAllowedID }) ?? running.first else {
            return
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.1)
        let result = AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if result != .success { _ = app.activate(options: []) }
    }

    private func refreshDesktop(at now: TimeInterval) {
        guard let run, now - lastWindowRead >= 0.06 else { return }
        let windows = DesktopWindow.current()
        var allowedOwners = Set(workspace.runningApplications.filter { run.allows($0) }.map(\.processIdentifier))
        let front = allowedFrontApp
        if let front { allowedOwners.insert(front.processIdentifier) }
        for pid in Set(windows.map(\.pid)).subtracting(allowedOwners) {
            guard pid != lockInPID, let app = NSRunningApplication(processIdentifier: pid) else { continue }
            if isProtected(app) || (front != nil && helpsWithInputOrFiles(app)) { allowedOwners.insert(pid) }
        }
        desktop = FocusDesktop(windows: windows, allowedOwners: allowedOwners, lockInPID: lockInPID)
        lastWindowRead = now
    }

    private func helpsWithInputOrFiles(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return id.hasPrefix("com.apple.inputmethod.") || id == "com.apple.CharacterPaletteIM" ||
            id.hasPrefix("com.apple.appkit.xpc.openAndSavePanelService")
    }

    private func allowsPointer(at point: CGPoint) -> Bool {
        if display.controlsContain(point) { return true }
        refreshDesktop(at: ProcessInfo.processInfo.systemUptime)
        return desktop?.allowsPointer(at: point, overMenuBar: SessionDisplay.menuBarContains(point),
                                      allowedAppInFront: allowedFrontApp != nil) == true
    }

    private func finish(_ message: String?, showSettings: Bool) {
        guard run != nil else { return }
        run = nil
        timer?.invalidate()
        timer = nil
        input.remove()
        display.reset()
        for (center, observer) in observers { center.removeObserver(observer) }
        for observer in screenObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        observers.removeAll()
        screenObservers.removeAll()
        suspended.removeAll()
        desktop = nil
        lastWindowRead = 0
        running = false
        self.message = message
        if showSettings { showSetup() }
    }

    func showSetup() {
        guard run?.engaged != true else { return }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func observeWorkspace() {
        let center = workspace.notificationCenter
        observe(center, name: NSWorkspace.didActivateApplicationNotification) { session, notice in
            if let app = notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               session.run?.allows(app) == false {
                session.run?.clock.sample(at: ProcessInfo.processInfo.systemUptime, focused: false)
            }
            session.lastWindowRead = 0
            session.update()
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
            run?.opening?.deadline = ProcessInfo.processInfo.systemUptime + 12
        }
        update()
    }
}
