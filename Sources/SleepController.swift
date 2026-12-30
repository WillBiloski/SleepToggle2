import Cocoa

/// Encapsulates all interaction with the bundled `sleep-toggle.sh` engine and
/// `pmset` state queries. No pmset/screensaver logic is reimplemented here —
/// everything shells out to the script, exactly as in v1.
final class SleepController {

    // MARK: - State query

    /// Runs `pmset -g` synchronously and reports whether `SleepDisabled` is `1`.
    func queryIsDisabledSync() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return false
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return false }
        return SleepController.parseSleepDisabled(from: output)
    }

    /// Whitespace-tolerant `SleepDisabled` parse. Real `pmset -g` output is
    /// tab-separated (e.g. " SleepDisabled\t\t1"), not space-separated, so we
    /// split on any run of spaces/tabs — mirroring `awk '/SleepDisabled/
    /// {print $2}'` in the shell script. (v1 had a bug here from splitting on
    /// spaces only — DO NOT regress that.)
    static func parseSleepDisabled(from output: String) -> Bool {
        for rawLine in output.split(separator: "\n") {
            guard rawLine.contains("SleepDisabled") else { continue }
            let fields = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if let nameIndex = fields.firstIndex(of: "SleepDisabled"), nameIndex + 1 < fields.count {
                return fields[nameIndex + 1] == "1"
            }
            if let value = fields.last {
                return value == "1"
            }
            return false
        }
        return false
    }

    /// Runs the state check off the main thread, then reports the result on
    /// the main thread.
    func refreshStateAsync(completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let disabled = self?.queryIsDisabledSync() ?? false
            DispatchQueue.main.async { completion(disabled) }
        }
    }

    // MARK: - Script location

    /// Locates the bundled sleep-toggle.sh, falling back to the conventional
    /// Contents/Resources path if the bundle lookup fails for any reason.
    private func scriptPath() -> String {
        if let path = Bundle.main.path(forResource: "sleep-toggle", ofType: "sh") {
            return path
        }
        return Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/sleep-toggle.sh")
            .path
    }

    // MARK: - Toggling

    /// Runs the bundled script with `on`/`off`. The script's own `sudo pmset`
    /// call relies on a NOPASSWD sudoers rule installed by install.sh; stdin
    /// is closed so a missing/misconfigured sudoers rule fails fast instead
    /// of hanging on a password prompt that can never be answered. stderr is
    /// read to completion before `waitUntilExit()` to avoid deadlocking if
    /// the script writes more than the pipe buffer can hold.
    private func runScriptSync(argument: String) -> (success: Bool, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath(), argument]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errorPipe = Pipe()
        process.standardError = errorPipe

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:" + (environment["PATH"] ?? "")
        process.environment = environment

        do {
            try process.run()
        } catch {
            return (false, "Failed to launch sleep-toggle.sh: \(error.localizedDescription)")
        }

        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stderrText = String(data: errorData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus == 0, stderrText)
    }

    /// Sets the desired sleep-prevented state by shelling out to the script
    /// (`off` = prevent sleep / SleepDisabled=1, `on` = allow sleep), then
    /// requeries the actual resulting state (in case the script partially
    /// failed) and reports back on the main thread.
    func setSleepPrevented(_ prevented: Bool, completion: @escaping (_ disabled: Bool, _ success: Bool, _ stderr: String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let argument = prevented ? "off" : "on"
            let result = self.runScriptSync(argument: argument)
            let disabled = self.queryIsDisabledSync()
            DispatchQueue.main.async {
                completion(disabled, result.success, result.stderr)
            }
        }
    }

    /// Puts the Mac to sleep immediately, regardless of other apps' idle-sleep
    /// locks. Has no effect while sleep is prevented. Needs no elevated rights.
    func sleepNow() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["sleepnow"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    // MARK: - Failure UI

    /// Shows a brief alert when the bundled script fails (e.g. the NOPASSWD
    /// sudoers rule from install.sh isn't installed yet, so `sudo pmset`
    /// can't run non-interactively and the script exits non-zero).
    func showFailureAlert(stderr: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "SleepToggle couldn't change sleep state"
        var message = "sleep-toggle.sh exited with an error."
        if !stderr.isEmpty {
            message += "\n\n\(stderr)"
        }
        message += "\n\nIf you haven't run install.sh yet, that sets up the passwordless sudo rule this app needs."
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
