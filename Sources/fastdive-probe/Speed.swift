import AppKit
import FastdiveKit

/// A Mac that is only played: a form that knows what a click and a key do, and a picture of it.
/// It takes as long for each thing as a real one, and nothing on the screen moves.
@MainActor
final class Played {
    private struct Control { let role: String, sub: String, name: String, frame: CGRect; var value = "" }
    private static let size = CGSize(width: 1470, height: 956)
    private var controls: [Control] = []
    private var focus = 1
    private var app = ""

    init() { clear() }

    func clear() {
        let field = { (name: String, y: CGFloat) in Control(role: "AXTextField", sub: "", name: name, frame: CGRect(x: 560, y: y, width: 260, height: 28)) }
        controls = [
            Control(role: "AXStaticText", sub: "", name: "New Customer", frame: CGRect(x: 440, y: 262, width: 110, height: 20)),
            field("Name", 320), field("City", 364), field("Email", 408),
            Control(role: "AXPopUpButton", sub: "", name: "Plan", frame: CGRect(x: 560, y: 452, width: 140, height: 28), value: "Small"),
            Control(role: "AXCheckBox", sub: "", name: "Send news every month", frame: CGRect(x: 560, y: 496, width: 200, height: 22), value: "off"),
            Control(role: "AXButton", sub: "", name: "Delete Customer", frame: CGRect(x: 560, y: 550, width: 150, height: 30)),
            Control(role: "AXButton", sub: "", name: "Save", frame: CGRect(x: 724, y: 550, width: 80, height: 30)),
            Control(role: "AXStaticText", sub: "", name: "Not saved yet", frame: CGRect(x: 440, y: 600, width: 110, height: 20)),
        ] + ["File", "Edit", "View", "Window", "Help"].enumerated().map { i, name in
            Control(role: "AXMenuBarItem", sub: "", name: name, frame: CGRect(x: 90 + i * 60, y: 0, width: 50, height: 30))
        }
        (focus, app) = (1, "Customers")
    }

    /// Whether the form was filled in and saved, for a look at how well it went.
    var state: String { controls[1...5].map { $0.value.isEmpty ? "-" : $0.value }.joined(separator: ", ") + ". " + controls[8].name }

    private var front: [String: Any] { ["app": app, "bundle": "co.example." + app.lowercased(), "window": "New Customer", "locked": false] }

    func here(_ c: Command) -> [String: Any] {
        var out = front
        out["focus"] = named(controls[focus])
        if let node = c.node, controls.indices.contains(node) {
            let f = controls[node].frame
            out["rect"] = [f.minX, f.minY, f.width, f.height]
            out["hit"] = named(controls[node])
        } else if let point = c.point, let hit = controls.last(where: { $0.frame.contains(point) }) {
            out["hit"] = named(hit)
        }
        return out
    }

    private func named(_ c: Control) -> [String: Any] { ["r": c.role, "s": c.sub, "n": c.name] }

    func see() -> [String: Any] {
        front.merging(["w": Self.size.width, "h": Self.size.height, "pw": 1280, "busy": false, "nodes": controls.enumerated().map { i, c -> [String: Any] in
            ["i": i + 1, "r": c.role, "s": c.sub, "n": c.name, "v": c.value, "e": true, "f": i == focus,
             "x": c.frame.minX, "y": c.frame.minY, "w": c.frame.width, "h": c.frame.height]
        }]) { $1 }
    }

    func step(_ c: Command) {
        let at = c.point.flatMap { p in controls.lastIndex { $0.frame.contains(p) } }
        switch c.verb {
        case "click":
            guard let at else { return }
            if controls[at].role == "AXTextField" { focus = at }
            if controls[at].role == "AXCheckBox" { controls[at].value = controls[at].value == "on" ? "off" : "on" }
            if controls[at].name == "Save" { controls[8] = Control(role: "AXStaticText", sub: "", name: "Saved", frame: controls[8].frame) }
        case "choose":
            if let at { controls[at].value = c.text ?? "" }
        case "type":
            if let at, controls[at].role == "AXTextField" { focus = at }
            controls[focus].value = (c.replace == true ? "" : controls[focus].value) + (c.text ?? "")
        case "key" where c.key == "tab":
            focus = focus % 3 + 1
        case "open_app": app = c.text ?? ""
        default: break
        }
    }

    /// How long the real hands take for it, in seconds.
    func time(_ c: Command, from: CGPoint) -> Double {
        let glide = c.point.map { Glide(from: from, to: $0).seconds + 0.026 } ?? 0
        return switch c.verb {
        case "type": glide + 0.06 + Double((c.text ?? "").count / 18 + 1) * 0.005
        case "choose": glide + 0.25
        case "wait": min(max(c.amount ?? 1, 0.1), 5)
        case "key": 0.012
        case "open_app": 0.3
        default: glide
        }
    }

    func picture() -> Data {
        let scale = 1280 / Self.size.width
        let c = CGContext(data: nil, width: 1280, height: Int(Self.size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        NSColor(white: 0.86, alpha: 1).setFill()
        CGRect(origin: .zero, size: Self.size).fill()
        NSColor.white.setFill()
        CGRect(x: 420, y: 250, width: 440, height: 390).fill()
        for item in controls {
            let named = ["AXTextField", "AXPopUpButton"].contains(item.role)
            NSColor(white: 0.6, alpha: 1).setStroke()
            if item.role == "AXCheckBox" { NSBezierPath(rect: CGRect(x: item.frame.minX, y: item.frame.minY + 4, width: 14, height: 14)).stroke() }
            else if named || item.role == "AXButton" { NSBezierPath(rect: item.frame).stroke() }
            let words = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black] as [NSAttributedString.Key: Any]
            if named { (item.name as NSString).draw(at: CGPoint(x: 460, y: item.frame.minY + 4), withAttributes: words) }
            let text = named ? item.value : item.role == "AXCheckBox" ? (item.value == "on" ? "x  " : "    ") + item.name : item.name
            (text as NSString).draw(at: CGPoint(x: item.frame.minX + 3, y: item.frame.minY + 4), withAttributes: words)
        }
        NSGraphicsContext.current = nil
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.45])!
    }
}

/// Times whole requests to Claude Code on a played Mac, from the last word on.
@MainActor
final class Speed {
    private let engine = Engine()
    private let mac = Played()
    private let session: ClaudeSession
    private var asks: [String]
    private var began = Date()
    private var marks: [(String, Int)] = []
    private var pointer = CGPoint(x: 700, y: 700)
    private var tokens = ""
    /// What it says aloud, piece by piece.
    private var aloud: [String] = []

    init(path: String, asks: [String]) {
        session = ClaudeSession(path: path)
        self.asks = asks
    }

    private func mark(_ what: String) { marks.append((what, Int(Date().timeIntervalSince(began) * 1000))) }

    func start() {
        engine.onLine = { [unowned self] in
            if $0.starts(with: Data(#"{"type":"user""#.utf8)) { mark("sent") }
            session.send($0)
        }
        engine.onCommand = { [unowned self] in run($0) }
        session.onLine = { [unowned self] in
            follow($0)
            engine.line($0)
        }
        session.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
        engine.event("apps", ["names": ["Notes", "Safari"]])
        engine.event("start")
    }

    private func next() {
        guard !asks.isEmpty else {
            session.stop()
            exit(0)
        }
        let words = asks.removeFirst()
        mac.clear()
        (marks, tokens, aloud, began) = ([], "", [], Date())
        engine.event("ask", ["text": words, "show": false])
    }

    /// When the stages of an answer begin.
    private func follow(_ line: Data) {
        guard let v = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if v["type"] as? String == "result" {
            let usage = v["usage"] as? [String: Any]
            tokens = "\(usage?["output_tokens"] ?? 0)"
        }
        guard v["type"] as? String == "stream_event", let e = v["event"] as? [String: Any] else { return }
        switch e["type"] as? String {
        case "message_start":
            let usage = (e["message"] as? [String: Any])?["usage"] as? [String: Any]
            mark("begins(\(usage?["cache_read_input_tokens"] ?? 0)+\(usage?["cache_creation_input_tokens"] ?? 0)+\(usage?["input_tokens"] ?? 0))")
        case "content_block_start": mark((e["content_block"] as? [String: Any])?["type"] as? String ?? "")
        case "message_stop": mark("ends")
        default: break
        }
    }

    private func run(_ c: Command) {
        let n = c.n ?? 0
        let after = { (seconds: Double, then: @escaping @MainActor () -> Void) in
            _ = Task {
                try? await Task.sleep(for: .seconds(seconds))
                then()
            }
        }
        switch c.do {
        case "spawn": session.start(arguments: c.args ?? [], environment: c.env ?? [:])
        case "kill": session.stop()
        // Claude Code still gets ready for a moment after it says that it is.
        case "ready": after(3) { [unowned self] in next() }
        case "see":
            after(Double(c.settle ?? 0) / 1000 + 0.06) { [unowned self] in engine.event("screen", mac.see().merging(["n": n]) { $1 }, picture: mac.picture()) }
        case "where":
            after(0.006) { [unowned self] in engine.event("here", mac.here(c).merging(["n": n]) { $1 }) }
        case "step":
            mark("step:\(c.label ?? "")")
            after(mac.time(c, from: pointer)) { [unowned self] in
                pointer = c.point ?? pointer
                mac.step(c)
                engine.event("step", ["n": n, "ok": true])
            }
        case "ask":
            mark("asks")
            engine.event("answer", ["n": n, "yes": false])
        case "say" where !marks.contains { $0.0 == "said" }: mark("said")
        case "speak":
            mark("spoken")
            aloud.append(c.text ?? "")
        case "done":
            mark("done")
            print("\(marks.map { "\($0.0)=\($0.1)" }.joined(separator: " ")) | out \(tokens) | \(mac.state) | \(c.text ?? "") | says: \(aloud.joined(separator: " / "))")
            fflush(stdout)
            after(1) { [unowned self] in next() }
        case "offline", "signin":
            print("\(c.do) \(c.why ?? "")")
            exit(1)
        default: break
        }
    }
}
