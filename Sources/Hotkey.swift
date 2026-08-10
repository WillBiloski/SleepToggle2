import Carbon
import Cocoa

/// Wraps Carbon's global hotkey APIs so the app can register a system-wide
/// keyboard shortcut without needing Accessibility permissions.
final class HotkeyManager {
    /// 'SlpT' four-char-code, used to identify our hotkey among any others
    /// registered process-wide.
    fileprivate static let signature: OSType = 0x53_6C_70_54

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    /// Called on the main thread when the registered combo is pressed.
    var onHotKey: (() -> Void)?

    /// Registers a global hotkey for (keyCode, modifiers), replacing any
    /// previous registration. Returns whether registration actually
    /// succeeded — e.g. `RegisterEventHotKey` fails if the combo is already
    /// claimed by another process. Callers must not assume success.
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard installStatus == noErr else {
            eventHandler = nil
            return false
        }

        let hotKeyID = EventHotKeyID(signature: HotkeyManager.signature, id: 1)
        let registerStatus = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard registerStatus == noErr else {
            hotKeyRef = nil
            // Don't leak the handler we just installed if the hotkey itself
            // failed to register.
            if let eventHandler {
                RemoveEventHandler(eventHandler)
                self.eventHandler = nil
            }
            return false
        }
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    fileprivate func handleEvent(_ eventRef: EventRef?) {
        guard let eventRef else { return }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr, hotKeyID.signature == HotkeyManager.signature else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onHotKey?()
        }
    }
}

/// Top-level C function pointer (no captures) for InstallEventHandler.
/// Bridges back to the HotkeyManager instance via userData.
private func hotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ eventRef: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    manager.handleEvent(eventRef)
    return noErr
}
