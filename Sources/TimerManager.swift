import Foundation

/// Tracks the optional "stay awake for" timer and formats remaining time for
/// display. The end time lives in a small file shared with sleep-toggle.sh, so
/// a timer set in the terminal and one set in the menu are the same timer, and
/// it survives the app being relaunched. The owner polls `expiryDate` and
/// decides what happens when it passes.
final class TimerManager {
    private let file: URL

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".commands/.sleep-toggle-expiry")) {
        self.file = file
    }

    /// When the timer ends (possibly already in the past), or nil if none is set.
    var expiryDate: Date? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let epoch = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return Date(timeIntervalSince1970: epoch)
    }

    /// Sets the timer to end `minutes` from now, replacing any existing one.
    func schedule(minutes: Int) {
        let epoch = Int(Date().timeIntervalSince1970) + minutes * 60
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "\(epoch)\n".write(to: file, atomically: true, encoding: .utf8)
    }

    func cancel() {
        try? FileManager.default.removeItem(at: file)
    }

    var isActive: Bool { remainingSeconds() != nil }

    /// Seconds remaining, or nil if no timer is running.
    func remainingSeconds() -> TimeInterval? {
        guard let remaining = expiryDate?.timeIntervalSinceNow, remaining > 0 else { return nil }
        return remaining
    }

    /// Compact display text for the status bar button, e.g. "59m", "1h 3m",
    /// "<1m". Empty string when idle (no active timer).
    func remainingButtonText() -> String {
        guard let seconds = remainingSeconds() else { return "" }
        return TimerManager.formatRemaining(seconds: seconds)
    }

    /// Formats a remaining-time interval as compact text.
    /// Boundary examples: 0s/30s -> "<1m", 59m -> "59m", 60m -> "1h", 125m -> "2h 5m".
    static func formatRemaining(seconds: TimeInterval) -> String {
        if seconds < 60 { return "<1m" }
        let totalMinutes = Int(seconds / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 { return "\(minutes)m" }
        if minutes == 0 { return "\(hours)h" }
        return "\(hours)h \(minutes)m"
    }
}
