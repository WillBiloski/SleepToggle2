import ApplicationServices
import Cocoa
import CoreGraphics

/// Defeats an MDM-enforced screensaver/auto-lock idle timer by periodically
/// posting a synthetic (net-zero, effectively invisible) mouse-moved event
/// to the HID system, which resets macOS's idle timer just like real user
/// input would.
///
/// Posting a `CGEvent` to `.cghidEventTap` silently no-ops until this process
/// has been granted Accessibility permission — the event tap simply drops
/// it. That means it's safe to call `start()` before permission is granted:
/// nothing crashes, idle just won't be reset until the user grants trust in
/// System Settings, at which point this starts working with no further
/// action needed.
final class Jiggler {

    /// Well under the 600s MDM-forced idle threshold, so the idle timer
    /// never has a chance to cross it.
    private static let pokeInterval: TimeInterval = 30.0

    private(set) var isRunning = false
    private var timer: Timer?

    /// Starts posting synthetic activity every 30s. No-op if already running.
    func start() {
        guard !isRunning else { return }
        isRunning = true

        poke()
        // Add the timer in `.common` modes so it keeps firing even while a
        // modal panel (e.g. an NSAlert) or menu tracking is running — those
        // run the loop in a non-default mode, which a plain scheduledTimer
        // would not service, silently stalling the poke past the idle
        // threshold while a dialog sits open.
        let t = Timer(timeInterval: Jiggler.pokeInterval, repeats: true) { [weak self] _ in
            self?.poke()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Stops posting synthetic activity.
    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
    }

    /// Posts two `mouseMoved` events that net to the cursor's current
    /// location — one pixel over and immediately back — which registers as
    /// genuine HID activity (resetting the idle timer) without visibly
    /// moving the pointer. Guards every optional; never crashes if the
    /// current event/cursor location can't be determined or event creation
    /// fails.
    private func poke() {
        guard let location = CGEvent(source: nil)?.location else { return }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        let nudged = CGPoint(x: location.x + 1, y: location.y)

        if let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: nudged, mouseButton: .left) {
            move.post(tap: .cghidEventTap)
        }
        if let moveBack = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: location, mouseButton: .left) {
            moveBack.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Accessibility

    /// Whether this process currently has Accessibility (AX) trust — required
    /// for posted `CGEvent`s to actually reach `.cghidEventTap` and reset the
    /// idle timer.
    static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Triggers the system "SleepToggle would like to control this computer"
    /// Accessibility prompt (if not already trusted/prompted).
    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }
}
