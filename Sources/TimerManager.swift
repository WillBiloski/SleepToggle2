import Foundation

/// Tracks an optional one-shot auto-revert timer and formats remaining time
/// for display. This class only owns the clock — it does not itself talk to
/// SleepController; the owner decides what "prevented" and "expired" mean.
final class TimerManager {
    private(set) var expiryDate: Date?
    private var timer: Timer?

    /// Called on the main thread when the scheduled timer fires.
    var onExpire: (() -> Void)?

    /// Schedules a one-shot revert `minutes` from now, replacing any existing timer.
    func schedule(minutes: Int) {
        cancel()
        let interval = TimeInterval(minutes) * 60
        expiryDate = Date().addingTimeInterval(interval)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.fire()
        }
    }

    private func fire() {
        expiryDate = nil
        timer = nil
        onExpire?()
    }

    /// Cancels any pending timer and clears the tracked expiry.
    func cancel() {
        timer?.invalidate()
        timer = nil
        expiryDate = nil
    }

    var isActive: Bool { expiryDate != nil }

    /// Seconds remaining, or nil if no timer is active.
    func remainingSeconds() -> TimeInterval? {
        guard let expiryDate else { return nil }
        return max(0, expiryDate.timeIntervalSinceNow)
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
