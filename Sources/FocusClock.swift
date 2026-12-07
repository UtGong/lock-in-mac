import Foundation

struct FocusClock {
    private(set) var remaining: TimeInterval
    private var lastFocusedSample: TimeInterval?

    init(seconds: TimeInterval) {
        remaining = seconds
    }

    mutating func sample(at now: TimeInterval, focused: Bool) {
        guard focused else {
            lastFocusedSample = nil
            return
        }
        if let lastFocusedSample {
            let elapsed = now - lastFocusedSample
            // Skip gaps in observation, including a suspended or stalled process.
            if elapsed > 0, elapsed <= 1.5 {
                remaining = max(0, remaining - elapsed)
            }
        }
        lastFocusedSample = now
    }

    var displaySeconds: Int { Int(remaining.rounded(.up)) }
}

enum FocusDuration {
    static func minutes(from text: String) -> Int? {
        guard let minutes = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...1440).contains(minutes) else { return nil }
        return minutes
    }

    static func display(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        let seconds = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
