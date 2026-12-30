import Foundation

/// Parsed result of a `pmset -g batt` query.
struct BatteryStatus {
    let percent: Int
    let isDischarging: Bool
}

/// Polls `pmset -g batt` periodically and trips an auto-revert-to-sleep
/// callback when the battery floor conditions are met. Never acts while
/// charging/plugged in.
final class BatteryMonitor {
    /// At or below this, an unattended Mac on battery is put to sleep.
    static let criticalPercent = 5
    /// Start noting real input a little earlier, so that by the time the
    /// battery is critical we already know whether anyone is there.
    static let watchInputPercent = 10
    static let criticalIdleLimit: TimeInterval = 5 * 60

    private let hardwareInput = HardwareInput()
    private var timer: Timer?
    private let pollInterval: TimeInterval = 30.0

    /// Supplied by the owner: whether sleep is currently prevented.
    var isSleepPreventedProvider: (() -> Bool)?
    /// Called on the main thread when the floor trips and sleep should be
    /// re-allowed. The notification (best-effort) is already posted by the
    /// time this fires; the caller is responsible for the actual revert.
    var onFloorTripped: (() -> Void)?
    /// Called on the main thread when the battery is critical and nobody is
    /// using the Mac, so it should be put to sleep now. Repeats on every poll
    /// for as long as that stays true.
    var onCriticalAndUnattended: (() -> Void)?

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, let status = self.queryBatterySync() else { return }
            DispatchQueue.main.async {
                self.evaluate(status)
            }
        }
    }

    private func evaluate(_ status: BatteryStatus) {
        if isCriticalAndUnattended(status) {
            onCriticalAndUnattended?()
            return
        }
        guard UserDefaults.standard.bool(forKey: "batteryFloorEnabled") else { return }
        guard status.isDischarging else { return } // never act while charging
        guard isSleepPreventedProvider?() == true else { return }
        let threshold = UserDefaults.standard.integer(forKey: "batteryFloorPercent")
        guard status.percent < threshold else { return }

        postNotification(percent: status.percent, threshold: threshold)
        // Auto-revert must happen even if the notification above failed —
        // postNotification is fire-and-forget and never blocks this call.
        onFloorTripped?()
    }

    /// Applies whether or not sleep is currently prevented: Claude Code holds
    /// its own wake lock while it works, which would run the battery flat too.
    private func isCriticalAndUnattended(_ status: BatteryStatus) -> Bool {
        guard UserDefaults.standard.bool(forKey: "sleepAtCriticalBattery"),
              status.isDischarging, status.percent <= BatteryMonitor.watchInputPercent else {
            hardwareInput.stop()
            return false
        }
        hardwareInput.start()
        return BatteryMonitor.shouldSleep(status, idle: hardwareInput.secondsSinceLastInput())
    }

    static func shouldSleep(_ status: BatteryStatus, idle: TimeInterval) -> Bool {
        status.isDischarging && status.percent <= criticalPercent && idle >= criticalIdleLimit
    }

    /// Best-effort local notification via osascript. An unsigned local app
    /// can't post real NSUserNotifications reliably, so we shell out.
    private func postNotification(percent: Int, threshold: Int) {
        let message = "Battery at \(percent)% (below \(threshold)%) — sleep re-enabled."
        let script = "display notification \"\(message)\" with title \"SleepToggle\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private func queryBatterySync() -> BatteryStatus? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "batt"]
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        return BatteryMonitor.parse(output)
    }

    /// Parses a line like:
    /// " -InternalBattery-0 (id=22937699)\t93%; discharging; 19:01 remaining present: true"
    /// into a percent + charging/discharging state. Tolerant of the "AC
    /// Power" case where the state field reads "charging"/"charged"/etc.
    static func parse(_ output: String) -> BatteryStatus? {
        for line in output.split(separator: "\n") {
            guard line.contains("%") else { continue }
            let parts = line.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = parts.first,
                  let percentRange = first.range(of: "%", options: .backwards) else { continue }
            let beforePercent = first[..<percentRange.lowerBound]
            let digits = String(beforePercent.reversed().prefix(while: { $0.isNumber }).reversed())
            guard let percent = Int(digits) else { continue }
            let state = parts.count > 1 ? parts[1].lowercased() : ""
            return BatteryStatus(percent: percent, isDischarging: state.contains("discharging"))
        }
        return nil
    }
}
