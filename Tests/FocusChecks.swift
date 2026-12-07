import Carbon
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
        print("Focus clock, duration, and shortcut checks passed.")
    }

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("Failed: \(message)\n", stderr)
            exit(1)
        }
    }
}
