import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Reads the front window, and takes the picture that goes with it. Nothing is written to disk.
public final class Eyes: @unchecked Sendable {
    public struct Sight: @unchecked Sendable {
        public var fields: [String: Any]
        public var picture: Data?
    }

    /// The longest side of a picture, and its JPEG quality. A full page of text stays readable, and
    /// the picture stays near 200 KB: a larger one is still on its way when Claude could have begun.
    private static let longest: CGFloat = 1280
    private static let quality = 0.45
    private static let mostNodes = 900
    private static let mostSeconds = 0.22

    private let lock = NSLock()
    /// The controls of the last list. The engine names them by their place in it.
    private var nodes: [AXUIElement] = []
    /// The numbers that controls keep while they exist.
    private var numbers: [Control: Int] = [:]
    private var frame = CGDisplayBounds(CGMainDisplayID())
    private var woken: Set<pid_t> = []
    private var content: (SCShareableContent, Date)?
    /// What a look found, and the display and the controls that the engine then means.
    private struct Look: @unchecked Sendable {
        var sight: Sight
        var frame: CGRect?
        var nodes: [AXUIElement] = []
    }
    /// A look that began before anybody asked for it.
    private var early: (app: pid_t, hide: [String], at: Date, look: Task<Look, Never>)?
    /// An early look counts for this many seconds.
    private static let fresh = 0.6

    public init() {}

    /// The display that the last list came from, in the coordinates of events.
    public var display: CGRect { lock.withLock { frame } }

    /// The app that the person works in. Fastdive's own panels never become it.
    @MainActor
    public static var front: NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication
    }

    /// Browsers and Electron apps describe their pages only when someone asks them to.
    public func wake(_ app: NSRunningApplication?) {
        guard let app, lock.withLock({ woken.insert(app.processIdentifier).inserted }) else { return }
        let element = AX.app(app.processIdentifier)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let chromium = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser", "com.vivaldi.Vivaldi", "com.operasoftware"]
        if let id = app.bundleIdentifier, chromium.contains(where: id.hasPrefix) {
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    /// Gets ready while the person still types or speaks.
    public func prepare() async { _ = await shareable() }

    /// Looks already, because a request is about to come. `see` takes this look if it comes soon.
    /// Until then it changes nothing: the engine may still work with the controls of the last list.
    public func glance(app: NSRunningApplication?, hide: [String]) {
        guard let app else { return }
        lock.withLock {
            early = (app.processIdentifier, hide, Date(), Task.detached(priority: .userInitiated) { [self] in await look(app, hide, nil) })
        }
    }

    public func see(app: NSRunningApplication?, settle: Int = 0, hide: [String] = [], part: CGRect? = nil) async -> Sight {
        if settle > 0 { try? await Task.sleep(for: .milliseconds(settle)) }
        guard let app else { return Sight(fields: ["app": "", "nodes": []]) }
        let early = lock.withLock {
            defer { self.early = nil }
            return self.early
        }
        let fits = early.map { settle == 0 && part == nil && $0.app == app.processIdentifier && $0.hide == hide && Date().timeIntervalSince($0.at) < Self.fresh } ?? false
        let look = if fits, let early { await early.look.value } else { await look(app, hide, part) }
        lock.withLock {
            frame = look.frame ?? frame
            nodes = look.nodes
        }
        return look.sight
    }

    private func look(_ app: NSRunningApplication, _ hide: [String], _ part: CGRect?) async -> Look {
        wake(app)
        let id = app.bundleIdentifier ?? ""
        if hide.contains(id) {
            let size = display.size
            return Look(sight: Sight(fields: ["app": app.localizedName ?? "", "bundle": id, "w": size.width, "h": size.height]))
        }
        let element = AX.app(app.processIdentifier)
        let window = AX.window(of: element)
        let screen = Self.screen(under: window.flatMap(AX.frame))
        let frame = CGDisplayBounds(screen)

        async let picture = photograph(screen, hide: hide, part: part)
        var (fields, nodes) = read(element, window, on: frame)
        let shot = await picture
        fields["app"] = app.localizedName ?? ""
        fields["bundle"] = id
        fields["pw"] = shot?.width ?? 0
        fields["locked"] = IsSecureEventInputEnabled()
        return Look(sight: Sight(fields: fields, picture: shot?.data), frame: frame, nodes: nodes)
    }

    // MARK: The list

    private static let wanted = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPositionAttribute,
        kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, "AXPlaceholderValue", kAXHelpAttribute, "AXVisibleRows",
        "AXVisibleChildren", kAXChildrenAttribute, "AXLoaded",
    ] as CFArray

    /// The same control is an equal reference each time that macOS gives it.
    private struct Control: Hashable {
        let element: AXUIElement
        static func == (a: Control, b: Control) -> Bool { CFEqual(a.element, b.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private struct Node {
        var element: AXUIElement
        var role: String
        var sub: String
        var name: String
        var value: String
        var frame: CGRect
        var enabled: Bool
        var focused: Bool
        var gone = false
    }

    private func read(_ app: AXUIElement, _ window: AXUIElement?, on display: CGRect) -> ([String: Any], [AXUIElement]) {
        var found: [Node] = []
        var visits = 0
        var busy = false
        let deadline = Date().addingTimeInterval(Self.mostSeconds)

        func walk(_ element: AXUIElement, _ clip: CGRect, _ depth: Int) {
            guard visits < Self.mostNodes, depth < 60, Date() < deadline else { return }
            visits += 1
            let v = AX.many(element, Self.wanted)
            guard v.count == 15 else { return }
            let role = v[0] as? String ?? ""
            let sub = v[1] as? String ?? ""
            var frame = CGRect.null
            if let p = AX.point(v[5]), let s = AX.size(v[6]) { frame = CGRect(origin: p, size: s) }
            let sized = !frame.isNull && frame.width > 0 && frame.height > 0
            if sized && !frame.intersects(clip) { return }
            if role == "AXWebArea", let loaded = v[14] as? Bool, !loaded { busy = true }

            let text = { (i: Int) in (v[i] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            var value = String(text(4).prefix(400))
            if role == kAXCheckBoxRole || role == kAXRadioButtonRole { value = (v[4] as? Int ?? 0) == 0 ? "off" : "on" }
            if sub == "AXSecureTextField" { value = "" }
            var name = text(2).isEmpty ? text(3) : text(2)
            if role == kAXStaticTextRole || role == "AXHeading" { (name, value) = (name.isEmpty ? value : name, "") }
            if name.isEmpty { name = text(9).isEmpty ? text(10) : text(9) }

            let place = found.count
            if sized {
                found.append(Node(element: element, role: role, sub: sub, name: name, value: value, frame: frame,
                                  enabled: v[7] as? Bool ?? true, focused: v[8] as? Bool ?? false))
            }
            // Long tables and lists say which of their rows can be seen.
            let rows = v[11] as? [AXUIElement] ?? v[12] as? [AXUIElement] ?? v[13] as? [AXUIElement] ?? []
            let inner = sized && [kAXScrollAreaRole, "AXWebArea", kAXWindowRole].contains(role) ? clip.intersection(frame) : clip
            if role != kAXMenuBarItemRole { rows.forEach { walk($0, inner, depth + 1) } }

            // A row, link or button without a name is called by the words inside it.
            if sized, [kAXRowRole, kAXCellRole, "AXLink", kAXButtonRole].contains(role), found[place].name.isEmpty {
                var words: [String] = []
                for i in found.indices.dropFirst(place + 1) where !found[i].gone && !found[i].focused {
                    let isText = [kAXStaticTextRole, "AXHeading"].contains(found[i].role)
                    let isLabel = role == kAXRowRole && found[i].role == kAXTextFieldRole
                    guard isText || isLabel else { continue }
                    let word = found[i].name.isEmpty ? found[i].value : found[i].name
                    if !word.isEmpty, words.count < 6 { words.append(word) }
                    found[i].gone = true
                }
                found[place].name = words.joined(separator: " ")
            }
        }

        if let window { walk(window, display, 0) }
        // The menu bar, and the menu that hangs open from it.
        if let bar = AX.element(app, kAXMenuBarAttribute) {
            for item in AX.elements(bar, kAXChildrenAttribute).dropFirst() {
                if AX.get(item, kAXSelectedAttribute) as? Bool == true {
                    found.removeAll()
                    AX.elements(item, kAXChildrenAttribute).forEach { walk($0, display, 0) }
                }
                walk(item, display, 0)
            }
        }
        // A menu that hangs open anywhere else belongs to the app itself.
        for child in AX.elements(app, kAXChildrenAttribute) where AX.text(child, kAXRoleAttribute) == kAXMenuRole {
            walk(child, display, 0)
        }

        found.removeAll(where: \.gone)
        let ids = lock.withLock {
            if numbers.count > 3000 { numbers = [:] }
            return found.map { node in
                let control = Control(element: node.element)
                if numbers[control] == nil { numbers[control] = numbers.count + 1 }
                return numbers[control]!
            }
        }
        let fields: [String: Any] = [
            "window": window.map { AX.text($0, kAXTitleAttribute) } ?? "",
            "w": display.width, "h": display.height, "busy": busy,
            "nodes": zip(ids, found).map { id, n -> [String: Any] in
                ["i": id, "r": n.role, "s": n.sub, "n": n.name, "v": n.value, "e": n.enabled, "f": n.focused,
                 "x": n.frame.minX - display.minX, "y": n.frame.minY - display.minY, "w": n.frame.width, "h": n.frame.height]
            },
        ]
        return (fields, found.map(\.element))
    }

    // MARK: Right now

    /// What is in front at this moment, for the engine's rules. It takes a few milliseconds.
    public func here(app: NSRunningApplication?, node: Int?, point: CGPoint?) -> [String: Any] {
        guard let app else { return ["app": "", "bundle": ""] }
        let element = AX.app(app.processIdentifier)
        let display = display, window = AX.window(of: element)
        var out: [String: Any] = [
            "app": app.localizedName ?? "", "bundle": app.bundleIdentifier ?? "",
            "window": window.map { AX.text($0, kAXTitleAttribute) } ?? "",
            "locked": IsSecureEventInputEnabled(),
        ]
        let focus = AX.element(element, kAXFocusedUIElementAttribute)
        if let focus { out["focus"] = Self.named(focus) }
        // Return presses this button of a dialog, or of a sheet on the window.
        let dialog = focus.flatMap { AX.element($0, kAXTopLevelUIElementAttribute) } ?? window
        if let enter = dialog.flatMap({ AX.element($0, kAXDefaultButtonAttribute) }) { out["enter"] = Self.named(enter) }
        var spot = point.map { CGPoint(x: $0.x + display.minX, y: $0.y + display.minY) }
        let target = node.flatMap { node in lock.withLock { nodes.indices.contains(node) ? nodes[node] : nil } }
        if let target {
            if let f = AX.frame(target), f.width > 0, f.height > 0 {
                out["rect"] = [f.minX - display.minX, f.minY - display.minY, f.width, f.height]
                let seen = f.intersection(display)
                if !seen.isNull { spot = CGPoint(x: seen.midX, y: seen.midY) }
            } else {
                out["gone"] = true
            }
        }
        if let spot {
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(element, Float(spot.x), Float(spot.y), &hit) == .success, let hit {
                out["hit"] = Self.named(Self.control(around: hit))
            }
            // The items of a closed menu still say where they were.
            if let target, AX.text(target, kAXRoleAttribute) == kAXMenuItemRole, hit.map({ AX.text($0, kAXRoleAttribute) }) != kAXMenuItemRole {
                out["gone"] = true
            }
        }
        return out
    }

    private static func named(_ element: AXUIElement) -> [String: Any] {
        ["r": AX.text(element, kAXRoleAttribute), "s": AX.text(element, kAXSubroleAttribute), "n": AX.name(element)]
    }

    /// The button around a label or a picture.
    private static func control(around element: AXUIElement) -> AXUIElement {
        let pressed = [kAXButtonRole, "AXLink", kAXMenuItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
                       kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
        var current = element
        for _ in 0..<4 {
            if pressed.contains(AX.text(current, kAXRoleAttribute)) { return current }
            guard let parent = AX.element(current, kAXParentAttribute) else { break }
            current = parent
        }
        return element
    }

    // MARK: The picture

    private func photograph(_ screen: CGDirectDisplayID, hide: [String], part: CGRect?) async -> (data: Data, width: Int)? {
        guard Rights.eyes, let content = await shareable(), let display = content.displays.first(where: { $0.displayID == screen }) else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        let out = content.applications.filter { $0.processID == own || hide.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: out, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let size = part?.size ?? CGSize(width: display.width, height: display.height)
        let room = Self.longest / max(size.width, size.height)
        let scale = min(room, part == nil ? 1 : CGFloat(filter.pointPixelScale))
        if let part { config.sourceRect = part }
        config.width = Int(size.width * scale)
        config.height = Int(size.height * scale)
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            lock.withLock { self.content = nil }
            return nil
        }
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: Self.quality] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { return nil }
        // Places in the list are always in pixels of the whole picture.
        return (data as Data, part == nil ? image.width : Int(CGFloat(display.width) * min(Self.longest / CGFloat(max(display.width, display.height)), 1)))
    }

    /// The displays and apps that can be photographed. The list is slow to get, so it is kept
    /// for as long as no app starts or ends.
    private func shareable() async -> SCShareableContent? {
        if let (known, at) = lock.withLock({ content }), Date().timeIntervalSince(at) < 60 { return known }
        guard let new = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return nil }
        lock.withLock { content = (new, Date()) }
        return new
    }

    /// Call when an app starts or ends, or a display changes.
    public func forget() { lock.withLock { content = nil } }

    private static func screen(under window: CGRect?) -> CGDirectDisplayID {
        let point = window.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGEvent(source: nil)?.location ?? .zero
        var id = CGMainDisplayID()
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        return count > 0 ? id : CGMainDisplayID()
    }
}
