import Darwin
import Foundation

/// One open Claude Code session, as of the last look.
struct ClaudeSession {
    enum Activity: Equatable {
        case working
        /// Blocked until the user answers. `reason` is Claude Code's own
        /// wording, such as "permission prompt" or "input needed".
        case waiting(reason: String?, since: Date?)
        /// Claude is done, but a command it started is still running.
        case backgroundCommand(since: Date?)
        case finished
    }

    /// How long a session that has stopped but may well continue still keeps the
    /// Mac awake. Long enough to answer a question from a phone (which only
    /// works while the Mac is awake) or for a build Claude is waiting on; short
    /// enough that an ignored question or a forgotten dev server doesn't matter.
    static let pausedLimit: TimeInterval = 30 * 60

    let pid: pid_t
    let name: String
    let activity: Activity

    /// Whether the Mac should stay awake for this session.
    func needsMacAwake(now: Date) -> Bool {
        switch activity {
        case .working: return true
        case .finished: return false
        case .waiting(_, let since), .backgroundCommand(let since):
            guard let since else { return true }
            return now.timeIntervalSince(since) < ClaudeSession.pausedLimit
        }
    }
}

/// Reads what the Claude Code sessions on this Mac are doing.
///
/// Claude Code keeps one JSON file per live session in `~/.claude/sessions`,
/// with a `status` it updates as it goes. We read those files rather than run
/// `claude agents --json`, because that command reports a finished session
/// with a leftover background command (a dev server, say) as plain "busy", and
/// such a session would then hold the Mac awake forever.
///
/// The files are not a documented format, so anything unexpected counts as
/// "working": a format change must never put the Mac to sleep mid-task.
final class ClaudeMonitor {
    private let directory: URL

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/sessions")) {
        self.directory = directory
    }

    func sessions() -> [ClaudeSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            // Files are named <pid>.json.
            guard file.pathExtension == "json",
                  let pid = pid_t(file.deletingPathExtension().lastPathComponent) else { return nil }
            // Unreadable (caught mid-write, say) means no status, so "working".
            let data = (try? Data(contentsOf: file)) ?? Data()
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            guard ClaudeMonitor.isAlive(pid: pid, procStart: json["procStart"] as? String) else { return nil }
            let folder = (json["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
            return ClaudeSession(
                pid: pid,
                name: json["name"] as? String ?? folder ?? "Claude Code",
                activity: ClaudeMonitor.activity(from: json))
        }
    }

    func runningCount(now: Date = Date()) -> Int {
        sessions().filter { $0.needsMacAwake(now: now) }.count
    }

    static func activity(from json: [String: Any]) -> ClaudeSession.Activity {
        let since = (json["statusUpdatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        switch json["status"] as? String {
        case "idle":
            return .finished
        case "waiting":
            return .waiting(reason: json["waitingFor"] as? String, since: since)
        case "shell":
            return .backgroundCommand(since: since)
        default:
            return .working
        }
    }

    /// A crashed session leaves its file behind, and its pid can be reused by
    /// an unrelated process, so the process start time has to match as well.
    static func isAlive(pid: pid_t, procStart: String?) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        guard let procStart, let expected = startFormatter.date(from: procStart) else { return true }
        return abs(expected.timeIntervalSince1970 - Double(info.pbi_start_tvsec)) <= 2
    }

    /// `procStart` looks like "Wed Dec 30 16:02:14 2026", in UTC.
    private static let startFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }()
}
