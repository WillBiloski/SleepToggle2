import Cocoa
import IOKit
import IOKit.hid

/// Knows when a person last used the keyboard, mouse or trackpad, ignoring
/// input that software generates.
///
/// The system idle timer can't tell the two apart: Claude (or any app) moving
/// the pointer resets it just as a hand on the trackpad does. Two signals can,
/// and neither needs a permission or reveals what was typed:
///  - pointer events carry the pid of the process that posted them, 0 for real
///    hardware;
///  - each keyboard's driver counts the events the hardware sent.
final class HardwareInput {
    private var lastInput = Date()
    private var keyboardCount: Int?
    private var pointerMonitor: Any?
    private var wakeObserver: NSObjectProtocol?

    /// Starts watching, counting from now. No-op if already watching.
    func start() {
        guard pointerMonitor == nil else { return }
        lastInput = Date()
        keyboardCount = HardwareInput.keyboardEventCount()

        pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel
        ]) { [weak self] event in
            if HardwareInput.isFromHardware(event.cgEvent) { self?.lastInput = Date() }
        }
        // Opening the lid is a person too, even before they touch anything.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.lastInput = Date() }
    }

    func stop() {
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        pointerMonitor = nil
        wakeObserver = nil
    }

    /// Only meaningful between `start()` and `stop()`. Keyboard use is noticed
    /// when this is called, so call it regularly.
    func secondsSinceLastInput() -> TimeInterval {
        let count = HardwareInput.keyboardEventCount()
        if count != keyboardCount {
            keyboardCount = count
            lastInput = Date()
        } else if count == nil {
            // No counter to read: fall back to the system's idle timer, which
            // can mistake software for a person but never the reverse.
            let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
            lastInput = max(lastInput, Date(timeIntervalSinceNow: -idle))
        }
        return -lastInput.timeIntervalSinceNow
    }

    static func isFromHardware(_ event: CGEvent?) -> Bool {
        event?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0 == 0
    }

    /// Events sent so far by all attached keyboards, or nil if no keyboard
    /// reports a count.
    static func keyboardEventCount() -> Int? {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDEventService"), &services) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(services) }

        var total: Int?
        forEachEntry(in: services) { service in
            let usages = property("DeviceUsagePairs", of: service) as? [[String: Int]] ?? []
            guard usages.contains(where: {
                $0["DeviceUsagePage"] == kHIDPage_GenericDesktop && $0["DeviceUsage"] == kHIDUsage_GD_Keyboard
            }) else { return }

            var clients: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &clients) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(clients) }
            forEachEntry(in: clients) { client in
                guard let state = property("DebugState", of: client) as? [String: Any],
                      let count = state["EnqueueEventCount"] as? Int else { return }
                total = (total ?? 0) + count
            }
        }
        return total
    }

    private static func forEachEntry(in iterator: io_iterator_t, _ body: (io_registry_entry_t) -> Void) {
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            body(entry)
            IOObjectRelease(entry)
        }
    }

    private static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
