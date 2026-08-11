import Carbon
import Cocoa
import ServiceManagement

/// How often we poll `pmset -g` in the background so the icon stays in sync
/// even when sleep is toggled from the command line instead of the menu.
private let statusRefreshInterval: TimeInterval = 5.0

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private var statusLineItem: NSMenuItem!
    private var toggleItem: NSMenuItem!
    private var untilOffItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private var keepScreenActiveItem: NSMenuItem!
    private var refreshTimer: Timer?

    private var isSleepPrevented = false
    private var isToggling = false

    private let sleepController = SleepController()
    private let timerManager = TimerManager()
    private let batteryMonitor = BatteryMonitor()
    private let hotkeyManager = HotkeyManager()
    private let preferencesWindow = PreferencesWindow()
    private let jiggler = Jiggler()

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        registerDefaultDefaults()

        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)

        buildMenu()

        preferencesWindow.onHotkeyChanged = { [weak self] in self?.reregisterHotkey() ?? true }

        timerManager.onExpire = { [weak self] in self?.handleTimerExpired() }

        batteryMonitor.isSleepPreventedProvider = { [weak self] in self?.isSleepPrevented ?? false }
        batteryMonitor.onFloorTripped = { [weak self] in self?.handleBatteryFloorTripped() }
        batteryMonitor.start()

        hotkeyManager.onHotKey = { [weak self] in self?.toggleSleep() }
        reregisterHotkey()

        updateLaunchAtLoginItemState()
        refreshStateAsync()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: statusRefreshInterval, repeats: true) { [weak self] _ in
            self?.refreshStateAsync()
        }

        if UserDefaults.standard.bool(forKey: "keepScreenActive") {
            jiggler.start()
        }
    }

    /// Seeds UserDefaults so `object(forKey:)`/`bool(forKey:)`/etc. return
    /// sane values before any explicit persistence has happened, including
    /// the default hotkey (⌃⌥⌘S).
    private func registerDefaultDefaults() {
        UserDefaults.standard.register(defaults: [
            "hotKeyEnabled": true,
            "hotKeyCode": Int(kVK_ANSI_S),
            "hotKeyModifiers": Int(controlKey | optionKey | cmdKey),
            "batteryFloorEnabled": false,
            "batteryFloorPercent": 20,
            "keepScreenActive": false
        ])
    }

    // MARK: - Menu construction

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let statusLine = NSMenuItem(title: "Normal sleep", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        statusLineItem = statusLine
        menu.addItem(statusLine)

        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "Prevent Sleep", action: #selector(toggleSleep), keyEquivalent: "")
        toggle.target = self
        toggleItem = toggle
        menu.addItem(toggle)

        let stayAwakeItem = NSMenuItem(title: "Stay awake for", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let durations: [(String, Int)] = [("15 minutes", 15), ("30 minutes", 30), ("1 hour", 60), ("2 hours", 120)]
        for (title, minutes) in durations {
            let item = NSMenuItem(title: title, action: #selector(selectDuration(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            submenu.addItem(item)
        }
        let untilOff = NSMenuItem(title: "Until I turn it off", action: #selector(selectUntilOff), keyEquivalent: "")
        untilOff.target = self
        untilOffItem = untilOff
        submenu.addItem(untilOff)

        let custom = NSMenuItem(title: "Custom\u{2026}", action: #selector(selectCustom), keyEquivalent: "")
        custom.target = self
        submenu.addItem(custom)

        stayAwakeItem.submenu = submenu
        menu.addItem(stayAwakeItem)

        let keepScreenActive = NSMenuItem(title: "Keep Screen Active", action: #selector(toggleKeepScreenActive), keyEquivalent: "")
        keepScreenActive.target = self
        keepScreenActive.toolTip = "Prevents the screensaver/auto-lock by simulating activity. Requires Accessibility permission; overrides the enforced auto-lock while on."
        keepScreenActiveItem = keepScreenActive
        menu.addItem(keepScreenActive)

        menu.addItem(.separator())

        let prefs = NSMenuItem(title: "Preferences\u{2026}", action: #selector(openPreferences), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        let launchAtLogin = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLogin.target = self
        launchAtLoginItem = launchAtLogin
        menu.addItem(launchAtLogin)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    // MARK: - State application

    private func refreshStateAsync() {
        sleepController.refreshStateAsync { [weak self] disabled in
            self?.applyState(disabled: disabled)
        }
    }

    private func applyState(disabled: Bool) {
        isSleepPrevented = disabled

        let symbolName = disabled ? "cup.and.saucer.fill" : "moon.zzz"
        let accessibilityDescription = disabled ? "Sleep prevented" : "Sleep allowed"
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)
        image?.isTemplate = true
        statusItem.button?.image = image

        // Remaining-time text only shown while an auto-revert timer is
        // active; idle or "until off" shows just the symbol.
        statusItem.button?.title = disabled ? timerManager.remainingButtonText() : ""

        statusLineItem.title = statusLineText(disabled: disabled)
        toggleItem.title = disabled ? "Allow Sleep" : "Prevent Sleep"
        untilOffItem.state = (disabled && !timerManager.isActive) ? .on : .off
    }

    private func statusLineText(disabled: Bool) -> String {
        guard disabled else { return "Normal sleep" }
        if let seconds = timerManager.remainingSeconds() {
            return "Staying awake \u{2014} \(TimerManager.formatRemaining(seconds: seconds)) left"
        }
        return "Staying awake"
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        // Rebuild labels/checkmarks from the last-known cached state
        // immediately — no synchronous subprocess on the main thread — then
        // kick off an async requery in case sleep was toggled from the CLI
        // since the last ~5s poll. applyState(disabled:) runs again once
        // that returns.
        applyState(disabled: isSleepPrevented)
        updateLaunchAtLoginItemState()
        updateHotkeyDisplay()
        keepScreenActiveItem.state = UserDefaults.standard.bool(forKey: "keepScreenActive") ? .on : .off
        refreshStateAsync()
    }

    private func updateHotkeyDisplay() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "hotKeyEnabled"), defaults.object(forKey: "hotKeyCode") != nil else {
            toggleItem.keyEquivalent = ""
            toggleItem.keyEquivalentModifierMask = []
            return
        }
        let keyCode = UInt32(defaults.integer(forKey: "hotKeyCode"))
        let modifiers = UInt32(defaults.integer(forKey: "hotKeyModifiers"))
        toggleItem.keyEquivalent = ShortcutRecorderView.menuKeyEquivalent(for: keyCode)
        toggleItem.keyEquivalentModifierMask = ShortcutRecorderView.menuModifierMask(for: modifiers)
    }

    // MARK: - Actions

    @objc private func toggleSleep() {
        guard !isToggling else { return }
        isToggling = true
        toggleItem.isEnabled = false

        let wasPrevented = isSleepPrevented
        timerManager.cancel()

        sleepController.setSleepPrevented(!wasPrevented) { [weak self] disabled, success, stderr in
            guard let self else { return }
            self.applyState(disabled: disabled)
            self.toggleItem.isEnabled = true
            self.isToggling = false
            if !success {
                self.sleepController.showFailureAlert(stderr: stderr)
            }
        }
    }

    /// Ensures sleep is currently prevented (shelling out only if needed),
    /// then runs `completion` on the main thread once state is confirmed.
    /// `completion`'s `success` parameter reflects whether sleep actually
    /// ended up prevented (the requeried `disabled` state) — callers must
    /// not proceed with timer scheduling etc. when this is false, otherwise
    /// a one-shot timer could later fire and stomp on unrelated state.
    private func ensureSleepPrevented(completion: @escaping (_ success: Bool) -> Void) {
        if isSleepPrevented {
            completion(true)
            return
        }
        sleepController.setSleepPrevented(true) { [weak self] disabled, success, stderr in
            guard let self else { return }
            self.applyState(disabled: disabled)
            if !success {
                self.sleepController.showFailureAlert(stderr: stderr)
            }
            completion(disabled)
        }
    }

    @objc private func selectDuration(_ sender: NSMenuItem) {
        startTimer(minutes: sender.tag)
    }

    private func startTimer(minutes: Int) {
        timerManager.cancel()
        ensureSleepPrevented { [weak self] success in
            guard success, let self else { return }
            self.timerManager.schedule(minutes: minutes)
            self.applyState(disabled: self.isSleepPrevented)
        }
    }

    @objc private func selectUntilOff() {
        timerManager.cancel()
        ensureSleepPrevented { [weak self] success in
            guard success, let self else { return }
            self.applyState(disabled: self.isSleepPrevented)
        }
    }

    /// Custom-minutes ceiling: 1440 minutes (24h) is a sane upper bound —
    /// beyond that a user almost certainly meant "until I turn it off".
    private static let maxCustomMinutes = 1440

    @objc private func selectCustom() {
        let alert = NSAlert()
        alert.messageText = "Stay awake for how many minutes?"
        alert.informativeText = "Sleep will be automatically re-allowed after this many minutes (up to \(AppDelegate.maxCustomMinutes), i.e. 24h)."
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "Minutes"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }
        guard let minutes = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), minutes > 0 else { return }
        guard minutes <= AppDelegate.maxCustomMinutes else {
            showCustomMinutesTooLargeAlert()
            return
        }
        startTimer(minutes: minutes)
    }

    private func showCustomMinutesTooLargeAlert() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "That's too long"
        alert.informativeText = "Choose \(AppDelegate.maxCustomMinutes) minutes (24 hours) or less, or use \u{201C}Until I turn it off\u{201D} for an indefinite stay-awake."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func handleTimerExpired() {
        sleepController.setSleepPrevented(false) { [weak self] disabled, success, stderr in
            guard let self else { return }
            self.applyState(disabled: disabled)
            if !success {
                self.sleepController.showFailureAlert(stderr: stderr)
            }
        }
    }

    private func handleBatteryFloorTripped() {
        timerManager.cancel()
        sleepController.setSleepPrevented(false) { [weak self] disabled, _, _ in
            self?.applyState(disabled: disabled)
        }
    }

    @objc private func openPreferences() {
        preferencesWindow.show()
    }

    /// Re-registers the global hotkey from persisted defaults. Returns
    /// whether the resulting state is consistent (true if disabled-as-
    /// intended, or successfully registered; false if registration was
    /// attempted and failed, e.g. the combo is already claimed by another
    /// app) — callers use this to avoid showing a shortcut as "active" in
    /// Preferences when it didn't actually take.
    @discardableResult
    private func reregisterHotkey() -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "hotKeyEnabled"), defaults.object(forKey: "hotKeyCode") != nil else {
            hotkeyManager.unregister()
            return true
        }
        let keyCode = UInt32(defaults.integer(forKey: "hotKeyCode"))
        let modifiers = UInt32(defaults.integer(forKey: "hotKeyModifiers"))
        let success = hotkeyManager.register(keyCode: keyCode, modifiers: modifiers)
        if !success {
            // Don't leave a hotkey marked "enabled" in defaults that isn't
            // actually active — the menu's key-equivalent display and any
            // future reregistration should treat it as cleared.
            defaults.set(false, forKey: "hotKeyEnabled")
        }
        return success
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            // Ignore; the checkmark below reflects whatever the real status is.
        }
        updateLaunchAtLoginItemState()
    }

    private func updateLaunchAtLoginItemState() {
        launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    /// Toggles the opt-in synthetic-input "jiggler" that resets the system
    /// idle timer, defeating an MDM-enforced screensaver/auto-lock that
    /// `caffeinate` and `pmset` alone can't reliably suppress. Requires
    /// Accessibility permission to actually take effect; if not yet
    /// granted, prompts for it and still starts the jiggler so it picks up
    /// automatically once trust is granted.
    @objc private func toggleKeepScreenActive() {
        let newState = !UserDefaults.standard.bool(forKey: "keepScreenActive")
        UserDefaults.standard.set(newState, forKey: "keepScreenActive")

        if newState {
            if !Jiggler.isTrusted() {
                Jiggler.requestTrust()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
                showAccessibilityNeededAlert()
            }
            jiggler.start()
        } else {
            jiggler.stop()
        }

        keepScreenActiveItem.state = newState ? .on : .off
    }

    private func showAccessibilityNeededAlert() {
        let alert = NSAlert()
        alert.messageText = "Grant Accessibility to keep the screen active"
        alert.informativeText = "SleepToggle needs Accessibility permission to simulate activity and reset the idle timer. It will start working automatically once you grant it in System Settings \u{2014} no need to relaunch. While Keep Screen Active is on, it overrides the Mac's auto-lock, including IBM's enforced screensaver policy, so use it deliberately."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
