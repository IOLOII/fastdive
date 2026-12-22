import AppKit
import Carbon.HIToolbox

/// Notices when the person takes over. It looks at events only while Fastdive works or its
/// drawings are on the screen, and keeps none of them.
public final class Watch: @unchecked Sendable {
    public enum Mode {
        case off
        /// Only Escape counts.
        case escape
        /// A click, a key, or a grab of the mouse during a step stops.
        case takeover
        /// The person does what Fastdive points at.
        case lesson
    }

    public init() {}

    public var mode: Mode {
        get { lock.withLock { current } }
        set {
            lock.withLock {
                current = newValue
                pushed = 0
            }
            if tap == nil, newValue != .off { install() }
            if let tap { CGEvent.tapEnable(tap: tap, enable: newValue != .off) }
        }
    }

    /// The pointer is in Fastdive's hand.
    public var moving: Bool {
        get { lock.withLock { busy } }
        set {
            lock.withLock {
                busy = newValue
                pushed = 0
            }
        }
    }

    public var onStop: (@MainActor () -> Void)?
    public var onEscape: (@MainActor () -> Void)?
    public var onDid: (@MainActor () -> Void)?

    private let lock = NSLock()
    private var current = Mode.off
    private var busy = false
    private var pushed = 0.0
    private var tap: CFMachPort?

    /// A hand that only rests on the mouse moves it less than this.
    private static let grab = 40.0

    private func install() {
        let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .mouseMoved, .leftMouseDragged]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        let me = Unmanaged.passUnretained(self).toOpaque()
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
            let watch = Unmanaged<Watch>.fromOpaque(me!).takeUnretainedValue()
            return watch.keeps(type, event) ? Unmanaged.passUnretained(event) : nil
        }, userInfo: me)
        guard let tap, let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
        // Its own thread, so that a busy window never makes the mouse feel slow.
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Looks at one event. Only the Escape that is for Fastdive is kept from the app in front.
    private func keeps(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Hands.tag else { return true }
        let key = type == .keyDown ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : nil
        let (mode, grabbed) = lock.withLock { () -> (Mode, Bool) in
            if busy, type == .mouseMoved || type == .leftMouseDragged {
                pushed += abs(event.getDoubleValueField(.mouseEventDeltaX)) + abs(event.getDoubleValueField(.mouseEventDeltaY))
            }
            return (current, pushed > Self.grab)
        }
        if mode == .off { return true }
        if key == kVK_Escape {
            tell(onEscape)
            return false
        }
        switch (mode, type) {
        case (.takeover, .keyDown), (.takeover, .leftMouseDown), (.takeover, .rightMouseDown): tell(onStop)
        case (.takeover, _) where grabbed: tell(onStop)
        case (.lesson, .leftMouseUp): tell(onDid)
        case (.lesson, .keyDown) where key == kVK_Return: tell(onDid)
        default: break
        }
        return true
    }

    private func tell(_ what: (@MainActor () -> Void)?) {
        lock.withLock { pushed = 0 }
        DispatchQueue.main.async { MainActor.assumeIsolated { what?() } }
    }
}
