import Carbon
import Cocoa

/// A small control that captures a single keyDown while focused, extracts a
/// Carbon-style (keyCode, modifiers) pair, and reports it via `onCapture`.
/// Requires at least one modifier key so it doesn't swallow plain typing.
final class ShortcutRecorderView: NSView {
    var onCapture: ((UInt32, UInt32) -> Void)?

    var displayKeyCode: UInt32?
    var displayModifiers: UInt32?

    private var isRecording = false {
        didSet { needsDisplay = true }
    }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.15) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()

        let text: String
        if isRecording {
            text = "Type shortcut… (Esc to cancel)"
        } else if let keyCode = displayKeyCode, let modifiers = displayModifiers {
            text = ShortcutRecorderView.string(forKeyCode: keyCode, modifiers: modifiers)
        } else {
            text = "Click to record shortcut"
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.systemFont(ofSize: 13)
        ]
        let size = text.size(withAttributes: attrs)
        let point = NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        text.draw(at: point, withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isRecording = true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 { // Escape cancels recording without changing anything
            isRecording = false
            return
        }
        let modifiers = ShortcutRecorderView.carbonModifiers(from: event.modifierFlags)
        guard modifiers != 0 else {
            NSSound.beep()
            return
        }
        let keyCode = UInt32(event.keyCode)
        displayKeyCode = keyCode
        displayModifiers = modifiers
        isRecording = false
        onCapture?(keyCode, modifiers)
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return super.resignFirstResponder()
    }

    func setDisplay(keyCode: UInt32?, modifiers: UInt32?) {
        displayKeyCode = keyCode
        displayModifiers = modifiers
        needsDisplay = true
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        return mods
    }

    static func string(forKeyCode keyCode: UInt32, modifiers: UInt32) -> String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "\u{2303}" } // ⌃
        if modifiers & UInt32(optionKey) != 0 { s += "\u{2325}" } // ⌥
        if modifiers & UInt32(shiftKey) != 0 { s += "\u{21E7}" } // ⇧
        if modifiers & UInt32(cmdKey) != 0 { s += "\u{2318}" } // ⌘
        s += keyName(for: keyCode)
        return s
    }

    /// Minimal keycode -> display-name map for common keys; unknown codes
    /// fall back to "Key<code>".
    static func keyName(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
            27: "-", 28: "8", 29: "0", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J",
            40: "K", 41: ";", 45: "N", 46: "M",
            36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Escape",
            123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}"
        ]
        return map[keyCode] ?? "Key\(keyCode)"
    }

    /// The single-character key-equivalent Cocoa needs to *display* this
    /// combo on a menu item. Returns "" for keys without a simple ASCII
    /// representation (Return/Tab/arrows/etc.) — display only, not wired to
    /// a real local key-equivalent action.
    static func menuKeyEquivalent(for keyCode: UInt32) -> String {
        let name = keyName(for: keyCode)
        guard name.count == 1 else { return "" }
        return name.lowercased()
    }

    static func menuModifierMask(for modifiers: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }
}

/// Preferences window: global shortcut recorder + battery floor controls.
/// Opening it switches activation policy to `.regular` so the window can
/// become key; closing reverts to `.accessory` so no Dock icon lingers.
final class PreferencesWindow: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {

    /// Fired whenever the persisted hotkey changes (captured or cleared), so
    /// the owner can re-register the global hotkey. Returns whether the
    /// resulting registration is actually active (false if a captured combo
    /// failed to register, e.g. already claimed by another app) — used to
    /// avoid showing a shortcut as active in the UI when it didn't take.
    var onHotkeyChanged: (() -> Bool)?

    private var shortcutRecorder: ShortcutRecorderView!
    private var clearButton: NSButton!
    private var floorCheckbox: NSButton!
    private var floorField: NSTextField!
    private var floorStepper: NSStepper!

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 230),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "SleepToggle Preferences"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        loadFromDefaults()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - UI construction

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        let shortcutLabel = label("Global Shortcut:", frame: NSRect(x: 20, y: 186, width: 140, height: 20))
        contentView.addSubview(shortcutLabel)

        let recorder = ShortcutRecorderView(frame: NSRect(x: 165, y: 182, width: 150, height: 26))
        recorder.onCapture = { [weak self] keyCode, modifiers in
            self?.persistHotkey(keyCode: keyCode, modifiers: modifiers, enabled: true)
        }
        shortcutRecorder = recorder
        contentView.addSubview(recorder)

        let clear = NSButton(frame: NSRect(x: 325, y: 182, width: 56, height: 26))
        clear.bezelStyle = .rounded
        clear.title = "Clear"
        clear.target = self
        clear.action = #selector(clearHotkey)
        clearButton = clear
        contentView.addSubview(clear)

        let hint = label(
            "Toggles Prevent/Allow Sleep from anywhere, even when SleepToggle isn't focused.",
            frame: NSRect(x: 20, y: 160, width: 360, height: 16)
        )
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        contentView.addSubview(hint)

        let separator = NSBox(frame: NSRect(x: 20, y: 145, width: 360, height: 1))
        separator.boxType = .separator
        contentView.addSubview(separator)

        let checkbox = NSButton(
            checkboxWithTitle: "Allow sleep when battery drops below:",
            target: self,
            action: #selector(floorCheckboxChanged)
        )
        checkbox.frame = NSRect(x: 20, y: 105, width: 260, height: 20)
        floorCheckbox = checkbox
        contentView.addSubview(checkbox)

        let formatter = NumberFormatter()
        formatter.minimum = 5
        formatter.maximum = 95
        formatter.maximumFractionDigits = 0
        formatter.allowsFloats = false

        let field = NSTextField(frame: NSRect(x: 285, y: 103, width: 44, height: 22))
        field.formatter = formatter
        field.alignment = .right
        field.delegate = self
        floorField = field
        contentView.addSubview(field)

        let percentLabel = label("%", frame: NSRect(x: 332, y: 105, width: 14, height: 20))
        contentView.addSubview(percentLabel)

        let stepper = NSStepper(frame: NSRect(x: 350, y: 103, width: 20, height: 22))
        stepper.minValue = 5
        stepper.maxValue = 95
        stepper.increment = 1
        stepper.target = self
        stepper.action = #selector(floorStepperChanged)
        floorStepper = stepper
        contentView.addSubview(stepper)

        let batteryHint = label(
            "Only trips while running on battery power (never while charging).",
            frame: NSRect(x: 20, y: 78, width: 360, height: 16)
        )
        batteryHint.font = NSFont.systemFont(ofSize: 11)
        batteryHint.textColor = .secondaryLabelColor
        contentView.addSubview(batteryHint)
    }

    private func label(_ text: String, frame: NSRect) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = frame
        return field
    }

    // MARK: - Loading / persisting

    private func loadFromDefaults() {
        let defaults = UserDefaults.standard
        let enabled = defaults.bool(forKey: "hotKeyEnabled")
        if enabled, defaults.object(forKey: "hotKeyCode") != nil {
            let keyCode = UInt32(defaults.integer(forKey: "hotKeyCode"))
            let modifiers = UInt32(defaults.integer(forKey: "hotKeyModifiers"))
            shortcutRecorder.setDisplay(keyCode: keyCode, modifiers: modifiers)
        } else {
            shortcutRecorder.setDisplay(keyCode: nil, modifiers: nil)
        }

        let floorEnabled = defaults.bool(forKey: "batteryFloorEnabled")
        floorCheckbox.state = floorEnabled ? .on : .off
        let percent = defaults.integer(forKey: "batteryFloorPercent")
        let clamped = min(max(percent, 5), 95)
        floorField.integerValue = clamped
        floorStepper.integerValue = clamped
        setBatteryControlsEnabled(floorEnabled)
    }

    private func persistHotkey(keyCode: UInt32, modifiers: UInt32, enabled: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(Int(keyCode), forKey: "hotKeyCode")
        defaults.set(Int(modifiers), forKey: "hotKeyModifiers")
        defaults.set(enabled, forKey: "hotKeyEnabled")

        let registered = onHotkeyChanged?() ?? true
        if !registered {
            // Registration failed (combo already claimed elsewhere, etc.) —
            // don't leave the recorder showing a combo that isn't actually
            // active; the owner already reset hotKeyEnabled to false.
            shortcutRecorder.setDisplay(keyCode: nil, modifiers: nil)
            showRegistrationFailedAlert()
        }
    }

    private func showRegistrationFailedAlert() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't register that shortcut"
        alert.informativeText = "That key combination may already be in use by another app. Try a different combination."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func clearHotkey() {
        UserDefaults.standard.set(false, forKey: "hotKeyEnabled")
        shortcutRecorder.setDisplay(keyCode: nil, modifiers: nil)
        _ = onHotkeyChanged?()
    }

    @objc private func floorCheckboxChanged() {
        let enabled = floorCheckbox.state == .on
        UserDefaults.standard.set(enabled, forKey: "batteryFloorEnabled")
        setBatteryControlsEnabled(enabled)
    }

    @objc private func floorStepperChanged() {
        let value = floorStepper.integerValue
        floorField.integerValue = value
        UserDefaults.standard.set(value, forKey: "batteryFloorPercent")
    }

    /// Persists on commit (Enter / focus-loss) rather than per keystroke —
    /// typing "50" would otherwise transiently persist "5" as the user types.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard obj.object as? NSTextField === floorField else { return }
        let value = min(max(floorField.integerValue, 5), 95)
        floorField.integerValue = value
        floorStepper.integerValue = value
        UserDefaults.standard.set(value, forKey: "batteryFloorPercent")
    }

    private func setBatteryControlsEnabled(_ enabled: Bool) {
        floorField.isEnabled = enabled
        floorStepper.isEnabled = enabled
    }
}
