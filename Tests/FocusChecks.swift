import Carbon
import AppKit
import CoreGraphics
import Foundation

@main
enum FocusChecks {
    static func main() {
        var clock = FocusClock(seconds: 2)
        clock.sample(at: 10, focused: true)
        clock.sample(at: 10.5, focused: true)
        require(clock.remaining == 1.5, "Credit the time between focused samples.")
        clock.sample(at: 11, focused: false)
        clock.sample(at: 15, focused: true)
        require(clock.remaining == 1.5, "Leave the countdown paused while unfocused.")
        clock.sample(at: 25, focused: true)
        require(clock.remaining == 1.5, "Skip a sleep or stalled observation gap.")
        clock.sample(at: 26, focused: true)
        require(clock.displaySeconds == 1, "Round displayed time up until the session is over.")
        clock.sample(at: 27, focused: true)
        require(clock.remaining == 0, "Finish and clamp the countdown at zero.")

        require(FocusDuration.minutes(from: " 120 ") == 120, "Parse a custom duration.")
        require(FocusDuration.minutes(from: "1") == 1, "Allow a one-minute trial.")
        require(FocusDuration.minutes(from: "0") == nil, "Reject zero minutes.")
        require(FocusDuration.minutes(from: "1441") == nil, "Reject durations beyond one day.")
        require(FocusDuration.minutes(from: "12.5") == nil, "Reject fractional minutes.")
        require(FocusDuration.display(seconds: 7200) == "2:00:00", "Show hours for the default session.")
        require(FocusDuration.display(seconds: 60) == "01:00", "Show short sessions in minutes and seconds.")

        require(FocusKeys.blocks(kVK_Tab, [.maskCommand]), "Block the application switcher.")
        require(FocusKeys.blocks(kVK_Space, [.maskCommand]), "Block Spotlight.")
        require(FocusKeys.blocks(kVK_LeftArrow, [.maskControl]), "Block switching Spaces.")
        require(!FocusKeys.blocks(kVK_ANSI_S, [.maskCommand]), "Keep Save available.")
        require(!FocusKeys.blocks(kVK_ANSI_O, [.maskCommand]), "Keep Open available.")
        require(!FocusKeys.blocks(kVK_Space, [.maskControl]), "Keep input-source switching available.")
        require(FocusKeys.isSystemEscape(kVK_Escape, [.maskCommand, .maskAlternate]), "Preserve Force Quit.")
        require(FocusKeys.isSystemEscape(kVK_ANSI_Q, [.maskCommand, .maskControl]), "Preserve Lock Screen.")
        require(FocusKeys.blocks(kVK_ANSI_Q, [.maskCommand, .maskShift]), "Block the Log Out shortcut during focus.")
        require(FocusKeys.blocks(kVK_ANSI_Q, [.maskCommand, .maskAlternate, .maskShift]),
                "Block immediate Log Out during focus.")
        require(FocusKeys.blocks(kVK_Escape, [.maskCommand, .maskAlternate, .maskShift]),
                "Block the front-app force-quit chord during focus.")

        let normal = NSWindow.Level.normal.rawValue
        let modal = NSWindow.Level.modalPanel.rawValue
        let allowedA = DesktopWindow(pid: 10, ownerName: "A", frame: CGRect(x: 0, y: 0, width: 200, height: 160), level: normal)
        let allowedB = DesktopWindow(pid: 11, ownerName: "B", frame: CGRect(x: 220, y: 0, width: 180, height: 160), level: normal)
        let unrelated = DesktopWindow(pid: 12, ownerName: "Unselected", frame: CGRect(x: 110, y: 0, width: 100, height: 110), level: normal)
        let overlay = DesktopWindow(pid: 13, ownerName: "Lock In", frame: CGRect(x: 0, y: 0, width: 500, height: 400), level: modal)
        let desktop = FocusDesktop(windows: [overlay, unrelated, allowedA, allowedB], allowedOwners: [10, 11], lockInPID: 13)
        require(desktop.allowsPointer(at: CGPoint(x: 60, y: 90), overMenuBar: false, allowedAppInFront: true),
                "Allow input in the first selected app.")
        require(desktop.allowsPointer(at: CGPoint(x: 250, y: 90), overMenuBar: false, allowedAppInFront: true),
                "Allow clicking into the second selected app.")
        require(!desktop.allowsPointer(at: CGPoint(x: 140, y: 90), overMenuBar: false, allowedAppInFront: true),
                "Block input over an unselected window overlapping a selected app.")

        let mask = desktop.maskRegions(below: modal)
        require(mask.map(\.revealsApp) == [true, true, false] && mask.last?.frame == unrelated.frame,
                "Draw approved app holes before covering an unselected foreground window.")

        var shared = FocusClock(seconds: 1)
        shared.sample(at: 1, focused: desktop.workWindow(for: 10) != nil)
        shared.sample(at: 1.5, focused: desktop.workWindow(for: 11) != nil)
        shared.sample(at: 2, focused: desktop.workWindow(for: 12) != nil)
        require(shared.remaining == 0.5, "Accumulate time across selected apps and pause on an unselected app.")
        shared.sample(at: 3, focused: desktop.workWindow(for: 10) != nil)
        shared.sample(at: 3.5, focused: desktop.workWindow(for: 11) != nil)
        require(shared.remaining == 0, "Complete the session with focus time from both selected apps.")

        let macOS26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 0)
        let macOS27 = OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1)
        let splitSettings = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        require(FocusPermission.deviceControl.settingsName(on: macOS26) == "Accessibility",
                "Use the Accessibility label on earlier Macs.")
        require(FocusPermission.deviceControl.settingsName(on: macOS27) == "Device Control and Data Access",
                "Use the name in macOS 27.0.1 settings.")
        require(FocusPermission.eventControl.settingsName(on: splitSettings) == "System & App Protection Override",
                "Identify the device-control setting after the settings split.")
        require(FocusPermission.inputMonitoring.settingsURL(on: splitSettings)?.query == "Privacy_ListenEvent",
                "Keep the Input Monitoring link separate.")
        print("Focus clock, duration, shortcuts, multi-app window, and permission checks passed.")
    }

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("Failed: \(message)\n", stderr)
            exit(1)
        }
    }
}
