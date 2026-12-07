import AppKit
import SwiftUI

enum LockInTheme {
    static let background = Color(red: 0.078, green: 0.098, blue: 0.090)
    static let card = Color(red: 0.118, green: 0.148, blue: 0.137)
    static let border = Color(red: 0.215, green: 0.265, blue: 0.248)
    static let text = Color(red: 0.965, green: 0.977, blue: 0.970)
    static let secondary = Color(red: 0.695, green: 0.754, blue: 0.720)
    static let accent = Color(red: 0.720, green: 0.939, blue: 0.686)
}

struct SetupView: View {
    @ObservedObject var session: FocusSession

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            countdown
            appRow
            durationRow
            Spacer(minLength: 2)
            controls
        }
        .padding(28)
        .frame(minWidth: 500, minHeight: 530)
        .background(LockInTheme.background)
        .foregroundStyle(LockInTheme.text)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: "lock.fill")
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 43, height: 43)
                .foregroundStyle(LockInTheme.background)
                .background(LockInTheme.accent, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Lock In").font(.system(size: 25, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Single-app focus").font(.system(size: 13)).foregroundStyle(LockInTheme.secondary)
            }
        }
    }

    private var countdown: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("Focus time")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LockInTheme.secondary)
                Text(session.minutes.map { FocusDuration.display(seconds: $0 * 60) } ?? "—")
                    .font(.system(size: 48, weight: .medium, design: .monospaced))
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 22)
            Text("Time counts while the chosen app is in front. Locking the screen pauses it.")
                .font(.system(size: 13))
                .foregroundStyle(LockInTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 158, alignment: .leading)
        }
        .padding(18)
        .background(LockInTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(LockInTheme.border))
    }

    private var appRow: some View {
        HStack(spacing: 12) {
            if let app = session.selectedApp {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable().aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34).accessibilityHidden(true)
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: 23))
                    .foregroundStyle(LockInTheme.secondary)
                    .frame(width: 34, height: 34).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Focus app").font(.system(size: 12)).foregroundStyle(LockInTheme.secondary)
                Text(session.selectedApp?.name ?? "Choose an app")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
            }
            Spacer()
            Button(session.selectedApp == nil ? "Choose…" : "Change…", action: session.chooseApp)
                .accessibilityLabel("Choose focus app")
                .controlSize(.large)
                .disabled(session.running)
        }
    }

    private var durationRow: some View {
        HStack(spacing: 8) {
            Text("Duration")
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 4)
            ForEach([1, 25, 60, 120], id: \.self) { minutes in
                Button("\(minutes)m") { session.duration = String(minutes) }
                    .controlSize(.regular)
                    .tint(session.minutes == minutes ? LockInTheme.accent : LockInTheme.secondary)
                    .accessibilityLabel("\(minutes) minute preset")
                    .accessibilityAddTraits(session.minutes == minutes ? .isSelected : [])
            }
            TextField("Minutes", text: $session.duration)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .accessibilityLabel("Custom duration in minutes, 1 through 1440")
            Text("min").font(.system(size: 12)).foregroundStyle(LockInTheme.secondary)
        }
        .disabled(session.running)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = session.message {
                Text(message).font(.system(size: 12)).foregroundStyle(LockInTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if session.minutes == nil {
                Text("Enter a whole number from 1 to 1440 minutes.")
                    .font(.system(size: 12)).foregroundStyle(LockInTheme.secondary)
            }
            if let permission = session.missingPermission {
                Button("Open \(permission.name) Settings", action: session.openPermissionSettings)
            }
            Button(action: session.start) {
                Label("Start Focus", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent)
            .tint(LockInTheme.accent)
            .foregroundStyle(LockInTheme.background)
            .controlSize(.large)
            .disabled(session.running || session.selectedApp == nil || session.minutes == nil)

            Text("Hold Control–Option–Shift–Esc for 3 seconds to end early.")
                .font(.system(size: 12))
                .foregroundStyle(LockInTheme.secondary)
        }
    }
}

@MainActor
final class LockInDelegate: NSObject, NSApplicationDelegate {
    private let session = FocusSession()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 552),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Lock In"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(LockInTheme.background)
        window.contentView = NSHostingView(rootView: SetupView(session: session))
        window.center()
        self.window = window
        session.settingsWindow = window
        installMenu()
        session.showSetup()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        session.showSetup()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { session.shutDown() }

    private func installMenu() {
        let main = NSMenu()
        let app = NSMenuItem()
        let appMenu = NSMenu(title: "Lock In")
        appMenu.addItem(withTitle: "Quit Lock In", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = appMenu
        main.addItem(app)

        let edit = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        main.addItem(edit)
        NSApp.mainMenu = main
    }
}

@main
enum LockInApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = LockInDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
