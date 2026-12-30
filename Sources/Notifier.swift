import Cocoa
import Darwin
import UserNotifications

/// Shows Claude alerts as macOS notifications. Clicking one brings forward the
/// app the session is running in (VS Code, Terminal, ...).
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    /// Must be called before the app finishes launching, so that a click which
    /// launches the app is delivered too.
    func activate() {
        center.delegate = self
    }

    /// Asks for permission the first time; macOS remembers the answer.
    /// `whenDenied` runs on the main thread if notifications are turned off.
    func requestPermission(whenDenied: (() -> Void)? = nil) {
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error { NSLog("SleepToggle: notifications unavailable: \(error.localizedDescription)") }
            if !granted { DispatchQueue.main.async { whenDenied?() } }
        }
    }

    func show(_ alert: ClaudeAlerts.Alert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.userInfo = ["pid": Int(alert.pid)]
        // One notification per session: a newer one replaces the last.
        let request = UNNotificationRequest(identifier: "claude-\(alert.pid)", content: content, trigger: nil)
        center.add(request) { error in
            if let error { NSLog("SleepToggle: couldn't show notification: \(error.localizedDescription)") }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let pid = response.notification.request.content.userInfo["pid"] as? Int {
            DispatchQueue.main.async { Notifier.hostApp(of: pid_t(pid))?.activate() }
        }
        completionHandler()
    }

    /// The nearest ancestor of `pid` that is a regular app with windows.
    static func hostApp(of pid: pid_t) -> NSRunningApplication? {
        var current = pid
        while current > 1 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular { return app }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            current = pid_t(info.pbi_ppid)
        }
        return nil
    }
}
