import Cocoa
import IOKit.pwr_mgt

/// Starts the screen saver when the Mac is being kept awake but nobody is
/// using it, so a static picture doesn't sit on the display for hours.
///
/// macOS won't do this itself here: the engine script holds a display
/// assertion, which also blocks the built-in screen saver timer. Starting the
/// screen saver explicitly works regardless and leaves the Mac running.
final class IdleScreenSaver {

    /// An app that holds the display on for longer than this has leaked its
    /// assertion rather than being mid-video or mid-call, so it is ignored.
    static let staleAssertionAge: TimeInterval = 4 * 60 * 60

    private var startedThisIdleSpell = false

    /// Call regularly while sleep is prevented.
    func check(awakeSince: Date) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "screenSaverWhenIdle"), !defaults.bool(forKey: "keepScreenActive") else { return }

        let idle = min(IdleScreenSaver.secondsSinceLastInput(), Date().timeIntervalSince(awakeSince))
        guard idle >= defaults.double(forKey: "screenSaverIdleSeconds") else {
            startedThisIdleSpell = false
            return
        }
        guard !startedThisIdleSpell,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0, // lid shut or display off: nothing to protect
              !IdleScreenSaver.isDisplayInUse(assertions: IdleScreenSaver.assertionsByProcess(), now: Date())
        else { return }

        startedThisIdleSpell = true
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"),
            configuration: NSWorkspace.OpenConfiguration()
        )
    }

    private static func secondsSinceLastInput() -> TimeInterval {
        // ~0 is kCGAnyInputEventType, which Swift doesn't import.
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
    }

    private static func assertionsByProcess() -> [NSNumber: [[String: Any]]] {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess else { return [:] }
        return result?.takeRetainedValue() as? [NSNumber: [[String: Any]]] ?? [:]
    }

    /// Whether another app is deliberately keeping the display on, as video
    /// players and calls do. `caffeinate` doesn't count: ours is always there.
    static func isDisplayInUse(assertions: [NSNumber: [[String: Any]]], now: Date) -> Bool {
        assertions.values.joined().contains { assertion in
            guard let type = assertion[kIOPMAssertionTypeKey] as? String,
                  type == kIOPMAssertPreventUserIdleDisplaySleep || type == kIOPMAssertionTypeNoDisplaySleep,
                  (assertion[kIOPMAssertionLevelKey] as? NSNumber)?.uint32Value != UInt32(kIOPMAssertionLevelOff),
                  assertion["Process Name"] as? String != "caffeinate"
            else { return false }
            guard let start = assertion["AssertStartWhen"] as? Date else { return true }
            return now.timeIntervalSince(start) < staleAssertionAge
        }
    }
}
