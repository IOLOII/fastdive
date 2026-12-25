import AppKit
import Carbon.HIToolbox

/// Moves the pointer, presses keys and opens things. Every event carries a tag, so that
/// Fastdive can tell its own hand from the person's.
public final class Hands: @unchecked Sendable {
    public static let tag: Int64 = 0x4644_4956

    private let source = CGEventSource(stateID: .combinedSessionState)
    private let queue = DispatchQueue(label: "co.velofy.fastdive.hands", qos: .userInteractive)
    private let lock = NSLock()
    private var turn = 0
    public let apps = Apps()

    public init() {
        source?.localEventsSuppressionInterval = 0
        // Read the keyboard layout here: `hands` was made on the main thread, and the layout
        // API traps anywhere else.
        Layout.reload()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"),
            object: nil, queue: .main
        ) { _ in Layout.reload() }
    }

    /// Ends the step under way, at once.
    public func halt() { lock.withLock { turn += 1 } }

    private struct Stopped: Error {}
    private struct Failure: Error { let why: String }

    /// Every `halt` begins a new turn.
    public var now: Int { lock.withLock { turn } }

    /// Runs a step that was asked for in `turn`. The answer is nil when it worked, or the reason
    /// why not.
    public func run(_ step: Command, on display: CGRect, front: NSRunningApplication?, turn mine: Int) async -> String? {
        let check = { [self] in if now != mine { throw Stopped() } }
        guard now == mine else { return "it was stopped" }
        switch step.verb {
        case "open_app": return await apps.open(step.text ?? "")
        case "open_url": return await apps.open(url: step.text ?? "", front: front)
        default: break
        }
        return await withCheckedContinuation { done in
            queue.async { [self] in
                do {
                    try check()
                    try perform(step, display, front, check)
                    done.resume(returning: nil)
                } catch let failure as Failure {
                    done.resume(returning: failure.why)
                } catch {
                    done.resume(returning: "it was stopped")
                }
            }
        }
    }

    private func perform(_ step: Command, _ display: CGRect, _ front: NSRunningApplication?, _ check: () throws -> Void) throws {
        let shift = { (p: CGPoint) in CGPoint(x: p.x + display.minX, y: p.y + display.minY) }
        let point = step.point.map(shift)
        switch step.verb {
        case "click", "double_click", "right_click":
            guard let point else { throw Failure(why: "it has no place") }
            try move(to: point, check)
            let app = front.map { AX.app($0.processIdentifier) }
            let item = app.flatMap { menuItem(at: point, in: $0) }
            try click(point, right: step.verb == "right_click", times: step.verb == "double_click" ? 2 : 1)
            if let app, item != nil { try waitForMenu(at: point, in: app, check) }
        case "hover":
            if let point { try move(to: point, check) }
        case "choose":
            guard let point, let front else { throw Failure(why: "it has no place") }
            try move(to: point, check)
            try click(point)
            try choose(step.text ?? "", at: point, in: front, check)
        case "drag":
            guard let point, let end = step.end.map(shift) else { throw Failure(why: "it has no place") }
            try move(to: point, check)
            post(.leftMouseDown, point)
            pause(0.06)
            // The button goes up again even when the person stops the drag.
            defer { post(.leftMouseUp, pointer) }
            try move(to: end, dragging: true, check)
            pause(0.06)
        case "type":
            if let point {
                try move(to: point, check)
                try click(point)
                pause(0.05)
            }
            if step.replace == true { press(CGKeyCode(kVK_ANSI_A), .maskCommand, character: "a") }
            let text = step.text ?? ""
            if text.isEmpty { press(CGKeyCode(kVK_Delete), []) } else { try write(text, check) }
        case "key":
            var held: CGEventFlags = []
            if step.cmd == true { held.insert(.maskCommand) }
            if step.ctrl == true { held.insert(.maskControl) }
            if step.opt == true { held.insert(.maskAlternate) }
            if step.shift == true { held.insert(.maskShift) }
            if let sound = Sound(rawValue: step.key ?? "") {
                for _ in 0..<min(max(Int(step.amount ?? 1), 1), 10) {
                    try check()
                    if let why = sound.press({ send($0, $0.flags) }) { throw Failure(why: why) }
                    pause(0.02)
                }
            } else {
                try key(step.key ?? "", held)
            }
        case "scroll":
            try scroll(step.amount ?? 0, at: point, front, check)
        case "menu":
            guard let front else { throw Failure(why: "no app is in front") }
            try menu(step.text ?? "", of: front)
        case "wait":
            for _ in 0..<Int(min(max(step.amount ?? 1, 0.1), 5) * 20) {
                try check()
                pause(0.05)
            }
        default:
            throw Failure(why: "Fastdive cannot do this")
        }
        try check()
    }

    // MARK: Pointer

    private var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func move(to end: CGPoint, dragging: Bool = false, _ check: () throws -> Void) throws {
        let glide = Glide(from: pointer, to: end)
        let start = CACurrentMediaTime()
        var time = 0.0
        repeat {
            try check()
            time = CACurrentMediaTime() - start
            post(dragging ? .leftMouseDragged : .mouseMoved, glide.place(at: time))
            if time < glide.seconds { pause(1 / 120) }
        } while time < glide.seconds
        pause(0.012)
    }

    private func click(_ point: CGPoint, right: Bool = false, times: Int = 1) throws {
        for n in 1...times {
            post(right ? .rightMouseDown : .leftMouseDown, point, clicks: n)
            pause(0.014)
            post(right ? .rightMouseUp : .leftMouseUp, point, clicks: n)
            if n < times { pause(0.04) }
        }
    }

    private func post(_ type: CGEventType, _ point: CGPoint, clicks: Int = 1) {
        let button: CGMouseButton = type == .rightMouseDown || type == .rightMouseUp ? .right : .left
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
        send(e, [])
    }

    private func scroll(_ lines: Double, at point: CGPoint?, _ front: NSRunningApplication?, _ check: () throws -> Void) throws {
        // Scrolling goes to what is under the pointer, so that has to be the front window.
        let window = front.flatMap { AX.window(of: AX.app($0.processIdentifier)) }.flatMap(AX.frame)
        if let point {
            try move(to: point, check)
        } else if let window, !window.contains(pointer) {
            try move(to: CGPoint(x: window.midX, y: window.midY), check)
        }
        let total = -min(max(lines, -400), 400) * 18
        let count = min(max(Int(abs(total) / 60), 4), 24)
        var sent = 0
        for i in 1...count {
            try check()
            let upTo = Int(total * Double(i) / Double(count))
            if let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: Int32(upTo - sent), wheel2: 0, wheel3: 0) { send(e, []) }
            sent = upTo
            pause(0.007)
        }
    }

    // MARK: Keys

    /// Types without the clipboard, so what the person copied stays there.
    private func write(_ text: String, _ check: () throws -> Void) throws {
        var chunk: [UniChar] = []
        func flush() throws {
            guard !chunk.isEmpty else { return }
            try check()
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                send(e, [])
            }
            chunk.removeAll(keepingCapacity: true)
            pause(0.004)
        }
        for c in text {
            if c == "\n" || c == "\r\n" || c == "\t" {
                try flush()
                press(CGKeyCode(c == "\t" ? kVK_Tab : kVK_Return), [])
                pause(0.01)
                continue
            }
            let units = Array(String(c).utf16)
            if chunk.count + units.count > 18 { try flush() }
            chunk += units
        }
        try flush()
    }

    private func key(_ name: String, _ held: CGEventFlags) throws {
        if let code = Self.named[name] { return press(CGKeyCode(code), held) }
        guard let code = Layout.code(for: name) else { throw Failure(why: "this keyboard has no \(name) key") }
        press(code.key, code.shift ? held.union(.maskShift) : held)
    }

    private func press(_ code: CGKeyCode, _ held: CGEventFlags, character: String? = nil) {
        let code = character.flatMap { Layout.code(for: $0)?.key } ?? code
        for down in [true, false] {
            if let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) { send(e, held) }
            pause(0.006)
        }
    }

    /// The flags are always set, so that a key which the person still holds does not count.
    private func send(_ e: CGEvent, _ flags: CGEventFlags) {
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        e.post(tap: .cghidEventTap)
    }

    private func pause(_ seconds: Double) { usleep(UInt32(seconds * 1_000_000)) }

    private static let named: [String: Int] = {
        var all = ["return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "forward_delete": kVK_ForwardDelete,
                   "escape": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
                   "home": kVK_Home, "end": kVK_End, "page_up": kVK_PageUp, "page_down": kVK_PageDown]
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13,
                         kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19]
        for (i, code) in functions.enumerated() { all["f\(i + 1)"] = code }
        return all
    }()

    // MARK: Menus

    private func plain(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces)
    }

    private func menuItem(at point: CGPoint, in app: AXUIElement) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, let hit,
              AX.text(hit, kAXRoleAttribute) == kAXMenuItemRole else { return nil }
        return hit
    }

    /// A menu blinks and fades after a choice, and swallows every click until it is gone.
    private func waitForMenu(at point: CGPoint, in app: AXUIElement, _ check: () throws -> Void) throws {
        for _ in 0..<40 where menuItem(at: point, in: app) != nil {
            try check()
            pause(0.015)
        }
        pause(0.12)
    }

    /// Picks an item of the pop-up that was just clicked, as soon as its menu is there.
    private func choose(_ name: String, at point: CGPoint, in app: NSRunningApplication, _ check: () throws -> Void) throws {
        let element = AX.app(app.processIdentifier)
        for _ in 0..<40 {
            try check()
            pause(0.015)
            guard let item = menuItem(at: point, in: element), let menu = AX.element(item, kAXParentAttribute) else { continue }
            let items = AX.elements(menu, kAXChildrenAttribute)
            if let choice = items.first(where: { plain(AX.name($0)) == plain(name) }) {
                AXUIElementPerformAction(choice, kAXPressAction as CFString)
                return try waitForMenu(at: point, in: element, check)
            }
            press(CGKeyCode(kVK_Escape), [])
            let known = items.map(AX.name).filter { !$0.isEmpty }.prefix(40).joined(separator: ", ")
            throw Failure(why: "there is no \(name) here, only: \(known)")
        }
        throw Failure(why: "no menu opened there. Look at the new screen")
    }

    /// Presses a menu item by its path, without opening the menu.
    private func menu(_ path: String, of app: NSRunningApplication) throws {
        let names = path.split(separator: ">").map { plain(String($0)) }.filter { !$0.isEmpty }
        guard names.count > 1, let bar = AX.element(AX.app(app.processIdentifier), kAXMenuBarAttribute) else {
            throw Failure(why: "a menu path looks like File > Save")
        }
        var items = AX.elements(bar, kAXChildrenAttribute)
        for (i, name) in names.enumerated() {
            guard let item = items.first(where: { plain(AX.text($0, kAXTitleAttribute)) == name }) else {
                let known = items.map { AX.text($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.prefix(40).joined(separator: ", ")
                throw Failure(why: "there is no \(name) here, only: \(known)")
            }
            if i == names.count - 1 {
                guard AX.get(item, kAXEnabledAttribute) as? Bool != false else { throw Failure(why: "\(name) is greyed out") }
                // Some apps answer only after the window that the item opens has closed.
                let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
                guard result == .success || result == .cannotComplete else { throw Failure(why: "the menu did not answer") }
            } else {
                items = AX.elements(item, kAXChildrenAttribute).first.map { AX.elements($0, kAXChildrenAttribute) } ?? []
            }
        }
    }
}

/// Which key makes a character on the person's own keyboard.
///
/// The keyboard layout API (`TISCopyCurrentASCIICapableKeyboardLayoutInputSource` and
/// `TISGetInputSourceProperty`) traps when it is called off the main thread, and the steps
/// run on the hands queue. So the table is read once on the main thread, when `Hands` is
/// made, and looked up from there without touching the API again.
enum Layout {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var table: [String: (key: CGKeyCode, shift: Bool)]?

    /// Reads the current layout on the main thread. Called when `Hands` starts and whenever
    /// the person chooses another input source.
    static func reload() {
        guard Thread.isMainThread else { return }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var map: [String: (key: CGKeyCode, shift: Bool)] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for shift in [false, true] {
                for code in 0..<UInt16(128) {
                    var dead: UInt32 = 0
                    var length = 0
                    var out = [UniChar](repeating: 0, count: 4)
                    let held = shift ? UInt32(shiftKey >> 8) : 0
                    UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), held, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                   &dead, 4, &length, &out)
                    guard length > 0 else { continue }
                    let name = String(utf16CodeUnits: out, count: length).lowercased()
                    if map.index(forKey: name) == nil { map[name] = (CGKeyCode(code), shift) }
                }
            }
        }
        lock.withLock { table = map }
    }

    static func code(for name: String) -> (key: CGKeyCode, shift: Bool)? {
        let ready = lock.withLock { table != nil }
        if !ready {
            // Only reached if a step runs before `Hands` has read the layout on the main thread.
            if Thread.isMainThread { reload() } else { DispatchQueue.main.sync { reload() } }
        }
        return lock.withLock { table?[name] }
    }
}

/// The apps on this Mac, by name.
public final class Apps: @unchecked Sendable {
    private let lock = NSLock()
    private var places: [String: URL] = [:]

    public var names: [String] { lock.withLock { Array(places.keys) } }

    public func scan() {
        let folders = ["/System/Applications", "/System/Applications/Utilities", "/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var found = ["Finder": URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for folder in folders {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
                found[String(item.dropLast(4))] = URL(fileURLWithPath: "\(folder)/\(item)")
            }
        }
        lock.withLock { places = found }
    }

    private func place(_ name: String) -> URL? {
        let wanted = name.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName?.lowercased() == wanted }) {
            return running.bundleURL
        }
        let all = lock.withLock { places }
        let exact = all.first { $0.key.lowercased() == wanted }
        // "Chrome" is Google Chrome, and "Photoshop" is Adobe Photoshop 2027.
        return (exact ?? all.filter { " \($0.key.lowercased()) ".contains(" \(wanted) ") }.min { $0.key.count < $1.key.count })?.value
    }

    /// Terminals whose window may be busy with another program, such as a sign-in prompt or a
    /// long command. A command typed into such a window would go to that program instead.
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
    ]

    func open(_ name: String) async -> String? {
        if place(name) == nil { scan() }
        guard let url = place(name) else { return "there is no app called \(name) on this Mac" }
        let options = NSWorkspace.OpenConfiguration()
        // Opening a terminal that is already running would show its old window, where a prompt
        // of some other program may be waiting for words. A new instance comes up with its own
        // window and a shell that is ready for a command.
        let bundle = Bundle(url: url)?.bundleIdentifier ?? ""
        let named = ["terminal", "iterm", "ghostty", "warp", "kitty", "alacritty", "wezterm", "hyper"]
        if Self.terminals.contains(bundle) || named.contains(where: { url.lastPathComponent.lowercased().hasPrefix($0) }) {
            options.createsNewApplicationInstance = true
        }
        return await start { try await NSWorkspace.shared.openApplication(at: url, configuration: options) }
    }

    /// Opens an address in the browser that is in front, or else in the person's own.
    func open(url text: String, front: NSRunningApplication?) async -> String? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) else { return "this is not a web address" }
        let browsers = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://velofy.co")!)
        return await start {
            if let app = front?.bundleURL, browsers.contains(app) {
                return try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())
            }
            return try await NSWorkspace.shared.open(url, configuration: .init())
        }
    }

    /// Waits until the app is in front with a window, for three seconds at most.
    private func start(_ launch: () async throws -> NSRunningApplication) async -> String? {
        do {
            let pid = try await launch().processIdentifier
            for _ in 0..<120 {
                let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
                if front == pid, AX.window(of: AX.app(pid)) != nil { return nil }
                try await Task.sleep(for: .milliseconds(25))
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
