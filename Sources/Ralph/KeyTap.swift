import CoreGraphics
import Foundation

/// A pass-through tap on key presses and clicks in every app, run on its own thread.
/// AppKit's global event monitors stop Ralph's own windows from receiving key presses (the PIN
/// boxes took no typing), and removing the monitor doesn't undo it. This tap hands every event on unchanged. A listen-only
/// tap would need Input Monitoring, a second permission; this one is covered by Accessibility.
final class KeyTap: @unchecked Sendable {
    private let onEvent: @Sendable (CGEvent) -> Void
    private let lock = NSLock()
    private var tap: CFMachPort?

    /// `onEvent` runs on the tap's thread with a copy of each key press or click.
    init(onEvent: @escaping @Sendable (CGEvent) -> Void) { self.onEvent = onEvent }

    var running: Bool { lock.lock(); defer { lock.unlock() }; return tap != nil }

    @discardableResult func start() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard tap == nil else { return true }
        let types: [CGEventType] = [.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        // Unretained: Ralph keeps one KeyTap for its whole life.
        let info = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.tailAppendEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{ _, type, event, info in
            if let info { Unmanaged<KeyTap>.fromOpaque(info).takeUnretainedValue().received(type,event) }
            return Unmanaged.passUnretained(event)
        },userInfo:info) else { return false }
        tap = port
        let source = CFMachPortCreateRunLoopSource(nil,port,0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(),source,.commonModes)
            CGEvent.tapEnable(tap:port,enable:true)
            CFRunLoopRun() // returns once stop() invalidates the port and the loop has nothing left
        }
        thread.name = "Ralph typed shortcuts"
        thread.start()
        return true
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        guard let port = tap else { return }
        CGEvent.tapEnable(tap:port,enable:false)
        CFMachPortInvalidate(port)
        tap = nil
    }

    private func received(_ type: CGEventType,_ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock(); let port = tap; lock.unlock()
            if let port { CGEvent.tapEnable(tap:port,enable:true) }
            return
        }
        if let copy = event.copy() { onEvent(copy) }
    }
}
