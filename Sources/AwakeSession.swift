import Foundation

/// One stretch of staying awake, from the moment sleep is prevented until it
/// is allowed again. Decides when the stretch should end on its own.
///
/// The timer is a minimum and Claude Code extends it: with both in play, sleep
/// is allowed once the time is up *and* Claude has finished. That way neither
/// one cuts the other short.
struct AwakeSession {

    /// Claude must have been quiet this long to count as finished, so the gap
    /// between one prompt and the next doesn't end the stretch.
    static let claudeQuietPeriod: TimeInterval = 120

    let startedAt: Date
    private var sawClaudeRunning = false
    private var claudeQuietSince: Date?

    init(startedAt: Date = Date()) {
        self.startedAt = startedAt
    }

    /// - Parameters:
    ///   - expiry: when the stay-awake timer ends, or nil if none is set.
    ///   - claudeRunning: how many Claude Code sessions are working, or nil if
    ///     "Allow Sleep When Claude Finishes" is off.
    mutating func shouldAllowSleep(now: Date, expiry: Date?, claudeRunning: Int?) -> Bool {
        let timerEnded = expiry.map { now >= $0 }

        guard let claudeRunning else {
            sawClaudeRunning = false
            claudeQuietSince = nil
            return timerEnded ?? false
        }

        if claudeRunning > 0 {
            sawClaudeRunning = true
            claudeQuietSince = nil
            return false
        }
        let quietSince = claudeQuietSince ?? now
        claudeQuietSince = quietSince
        let claudeFinished = sawClaudeRunning && now.timeIntervalSince(quietSince) >= AwakeSession.claudeQuietPeriod

        // Without a timer, wait for Claude to have actually run: turning this
        // on before starting Claude must not allow sleep straight away.
        guard let timerEnded else { return claudeFinished }
        return timerEnded && (claudeFinished || !sawClaudeRunning)
    }
}
