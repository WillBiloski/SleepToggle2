import Foundation

/// Decides when a change in what Claude Code is doing is worth an alert.
struct ClaudeAlerts {
    struct Alert: Equatable {
        let pid: pid_t
        let title: String
        let body: String
    }

    /// A session must stay stopped this long first, so nothing pops up when the
    /// user answers right away or another prompt is already queued.
    static let settleTime: TimeInterval = 10
    /// Finishing is only news after a task long enough to walk away from.
    static let minimumWork: TimeInterval = 60

    private enum Phase { case working, waiting, finished }

    private struct Track {
        var phase: Phase
        var phaseSince: Date
        /// When the current piece of work began; nil once it's been dealt with.
        var workStarted: Date?
        var alerted: Bool
    }

    private var tracks: [pid_t: Track] = [:]

    /// Call on every poll. Returns the alerts to show now.
    mutating func update(sessions: [ClaudeSession], now: Date) -> [Alert] {
        var alerts: [Alert] = []
        var updated: [pid_t: Track] = [:]
        for session in sessions {
            let phase = ClaudeAlerts.phase(of: session.activity)
            // The state a session is first seen in is old news.
            var track = tracks[session.pid] ?? Track(phase: phase, phaseSince: now, workStarted: nil, alerted: true)

            if track.phase != phase {
                // Work resuming before the pause settled is still the same work.
                let continuesWork = phase == .working && !track.alerted && track.workStarted != nil
                if phase == .working && !continuesWork { track.workStarted = now }
                track.phase = phase
                track.phaseSince = now
                track.alerted = false
            } else if phase == .working && track.workStarted == nil {
                track.workStarted = now
            }

            if phase != .working, !track.alerted, now.timeIntervalSince(track.phaseSince) >= ClaudeAlerts.settleTime {
                let worked = track.workStarted.map { track.phaseSince.timeIntervalSince($0) } ?? 0
                if phase == .waiting || worked >= ClaudeAlerts.minimumWork {
                    alerts.append(ClaudeAlerts.alert(for: session))
                }
                track.alerted = true
                track.workStarted = nil
            }
            updated[session.pid] = track
        }
        tracks = updated // drops sessions that have been closed
        return alerts
    }

    private static func phase(of activity: ClaudeSession.Activity) -> Phase {
        switch activity {
        case .working: return .working
        case .waiting: return .waiting
        case .finished, .backgroundCommand: return .finished
        }
    }

    private static func alert(for session: ClaudeSession) -> Alert {
        let title: String
        switch session.activity {
        case .waiting(let reason, _):
            let isPermission = reason == "permission prompt" || reason == "sandbox request"
            title = isPermission ? "Claude needs your permission" : "Claude needs your answer"
        case .backgroundCommand:
            title = "Claude finished (a command is still running)"
        case .working, .finished:
            title = "Claude finished"
        }
        return Alert(pid: session.pid, title: title, body: session.name)
    }
}
