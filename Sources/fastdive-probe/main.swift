// Tries the app's parts from the command line, with no window.
//
//   fastdive-probe eyes            what the engine is told about the front window, and how fast
//   fastdive-probe claude          whether Claude Code is found and signed in
//   fastdive-probe ask "words"     one whole request on this Mac: it moves the pointer
//   fastdive-probe show "words"    the same in the mode that only points
//   fastdive-probe speed "words"   times requests to Claude Code on a Mac that is only played
//   fastdive-probe icons <folder>  the app icon and the menu bar glyph
//   fastdive-probe window          a window to try things on, which prints what happens in it
import AppKit
import CFastdive
import FastdiveKit

@MainActor
final class Probe {
    let engine = Engine()
    var session: Session!
    let eyes = Eyes()
    let hands = Hands()
    let watch = Watch()
    let began = Date()

    func log(_ words: String) {
        FileHandle.standardError.write(Data(String(format: "%6.0f ms  %@\n", Date().timeIntervalSince(began) * 1000, words).utf8))
    }

    func ask(_ words: String, show: Bool) {
        let check = ClaudeCode.check()
        guard check.state == .ready, let path = check.means else { log("Claude Code: \(check.state)"); exit(1) }
        session = ClaudeSession(path: path)
        hands.apps.scan()
        engine.onLine = { [unowned self] in session.send($0) }
        engine.onCommand = { [unowned self] in run($0) }
        session.onLine = { [unowned self] in engine.line($0) }
        session.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
        watch.onStop = { [unowned self] in engine.event("stop") }
        watch.onEscape = watch.onStop
        watch.mode = show ? .lesson : .takeover
        engine.event("apps", ["names": hands.apps.names])
        engine.event("start")
        engine.event("ask", ["text": words, "show": show])
    }

    func run(_ c: Command) {
        switch c.do {
        case "spawn": session.start(arguments: c.args ?? [], environment: c.env ?? [:])
        case "kill": session.stop()
        case "ready": log("ready \(c.model ?? "")")
        case "see":
            let part = c.part.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
            Task {
                let start = Date()
                let sight = await eyes.see(app: Eyes.front, settle: c.settle ?? 0, hide: c.hide ?? [], part: part)
                log("saw \(sight.fields["app"] ?? "") \((sight.fields["nodes"] as? [Any])?.count ?? 0) nodes, \((sight.picture?.count ?? 0) / 1024) KB, in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                engine.event("screen", sight.fields.merging(["n": c.n ?? 0]) { $1 }, picture: sight.picture)
            }
        case "where":
            engine.event("here", eyes.here(app: Eyes.front, node: c.node, point: c.point).merging(["n": c.n ?? 0]) { $1 })
        case "step":
            Task {
                watch.moving = true
                let why = await hands.run(c, on: eyes.display, front: Eyes.front, turn: hands.now)
                watch.moving = false
                log("\(c.label ?? "")\(why.map { ": \($0)" } ?? "")")
                engine.event("step", ["n": c.n ?? 0, "ok": why == nil, "why": why ?? ""])
            }
        case "ask":
            log("asks: \(c.title ?? "") \(c.detail ?? "") (the probe says no)")
            engine.event("answer", ["n": c.n ?? 0, "yes": false])
        case "draw": log("draws \(c.lines?.count ?? 0) lines \"\(c.text ?? "")\" at \(c.x ?? 0), \(c.y ?? 0)")
        case "done", "offline", "stopped", "signin":
            log("\(c.do): \(c.text ?? c.why ?? "")")
            session.stop()
            exit(c.ok == true ? 0 : 1)
        default: break
        }
    }
}

/// A form with nothing of value in it, on an empty backdrop.
@MainActor
final class Form: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private let name = NSTextField(string: "")
    private let city = NSTextField(string: "")
    private let plan = NSPopUpButton()
    private let state = NSTextField(labelWithString: "")
    private let news = NSButton(checkboxWithTitle: "Send news every month", target: nil, action: nil)

    func applicationDidFinishLaunching(_ note: Notification) {
        plan.addItems(withTitles: ["Small", "Medium", "Large"])
        plan.setAccessibilityLabel("Plan")
        let secret = NSSecureTextField(string: "")
        for (field, label) in [(name, "Name"), (city, "City"), (secret, "Password")] {
            field.setAccessibilityLabel(label)
            field.controlSize = .large
            field.font = .systemFont(ofSize: 15)
            field.widthAnchor.constraint(equalToConstant: 260).isActive = true
        }
        let rows: [[NSView]] = [("Name", name as NSView), ("City", city), ("Password", secret), ("Plan", plan), ("", news)].map { [NSTextField(labelWithString: $0.0), $0.1] }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 14
        grid.columnSpacing = 14
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        let buttons = NSStackView(views: ["Delete Customer", "Save"].map { title in
            let b = NSButton(title: title, target: self, action: #selector(press))
            b.controlSize = .large
            return b
        })
        buttons.spacing = 12
        buttons.addArrangedSubview(state)
        let all = NSStackView(views: [grid, buttons])
        all.orientation = .vertical
        all.alignment = .trailing
        all.spacing = 26
        all.translatesAutoresizingMaskIntoConstraints = false
        let page = NSView()
        page.addSubview(all)
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: page.topAnchor, constant: 28), all.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -28),
            all.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 36), all.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -36),
        ])

        let screen = NSScreen.main!.frame
        let back = NSWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
        back.backgroundColor = NSColor(srgbRed: 0.86, green: 0.86, blue: 0.87, alpha: 1)
        let front = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        front.appearance = NSAppearance(named: .aqua)
        front.title = "New Customer"
        front.contentView = page
        front.setContentSize(page.fittingSize)
        front.center()
        front.setFrameOrigin(NSPoint(x: front.frame.minX - 215, y: front.frame.minY))
        windows = [back, front]
        // Command-A works in a text field only with a menu for it.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let menu = NSMenu()
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = NSMenu()
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = menu
        back.orderFrontRegardless()
        front.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        print("open")
        fflush(stdout)
    }

    @objc private func press(_ button: NSButton) {
        state.stringValue = button.title == "Save" ? "Saved" : "Deleted"
        print("\(button.title): name=\(name.stringValue) city=\(city.stringValue) news=\(news.state == .on) plan=\(plan.titleOfSelectedItem ?? "")")
        fflush(stdout)
    }
}

/// Draws the app icon and the menu bar glyph with the app's own mascot.
enum Icons {
    static func png(_ px: Int, _ path: String, _ draw: (CGContext, CGFloat) -> Void) {
        let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(px))
        c.scaleBy(x: 1, y: -1)
        draw(c, CGFloat(px))
        try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }

    static func app(_ c: CGContext, _ s: CGFloat) {
        let tile = CGRect(x: s * 0.0977, y: s * 0.0977, width: s * 0.8046, height: s * 0.8046)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.024, color: CGColor(gray: 0, alpha: 0.35))
        c.addPath(CGPath(roundedRect: tile, cornerWidth: s * 0.181, cornerHeight: s * 0.181, transform: nil))
        c.setFillColor(Arrow.ink)
        c.fillPath()
        c.restoreGState()
        Arrow.draw(rest, in: c, center: CGPoint(x: s * 0.46, y: s * 0.505), size: s * 0.335, shadow: false)
    }

    /// The face when nothing happens.
    static let rest = {
        let face = Face()
        return (1...40).map { face.pose(at: Double($0) / 20, mood: .calm, look: .zero) }.last { $0.eyes > 0.98 }!
    }()

    /// One colour, with the face cut out.
    static func bar(_ c: CGContext, _ s: CGFloat) {
        c.translateBy(x: s * 0.44, y: s * 0.5)
        c.scaleBy(x: s * 0.47, y: s * 0.47)
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.addPath(Arrow.body)
        c.fillPath()
        c.setBlendMode(.clear)
        c.addPath(Arrow.face(rest))
        c.fillPath()
    }

    static func write(to folder: String) {
        let set = folder + "/Fastdive.iconset"
        try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            png(size, "\(set)/icon_\(size)x\(size).png", app)
            png(size * 2, "\(set)/icon_\(size)x\(size)@2x.png", app)
        }
        png(54, folder + "/MenuBar.png", bar)
    }
}

let words = Array(CommandLine.arguments.dropFirst())
let probe = MainActor.assumeIsolated { Probe() }
var speed: Speed?
switch words.first {
case "claude":
    print(ClaudeCode.check())
    exit(0)
case "icons" where words.count > 1:
    Icons.write(to: words[1])
    exit(0)
case "window":
    let form = MainActor.assumeIsolated { Form() }
    NSApplication.shared.delegate = form
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.run()
case "eyes":
    Task { @MainActor in
        for _ in 0..<4 {
            let start = Date()
            let sight = await probe.eyes.see(app: Eyes.front)
            let nodes = sight.fields["nodes"] as? [[String: Any]] ?? []
            print("\(sight.fields["app"] ?? ""): \(nodes.count) nodes, picture \(sight.picture?.count ?? 0) bytes, \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        }
        // The app looks while the person falls silent, and asks for it when the words are sure.
        probe.eyes.glance(app: Eyes.front, hide: [])
        try? await Task.sleep(for: .milliseconds(100))
        let start = Date()
        _ = await probe.eyes.see(app: Eyes.front)
        print("after a glance: \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        exit(0)
    }
case "ask" where words.count > 1, "show" where words.count > 1:
    MainActor.assumeIsolated { probe.ask(words[1], show: words[0] == "show") }
case "speed" where words.count > 1:
    guard let path = ClaudeCode.check().means else { exit(1) }
    speed = MainActor.assumeIsolated { Speed(path: path, asks: Array(words.dropFirst())) }
    MainActor.assumeIsolated { speed!.start() }
default:
    print("fastdive-probe eyes | claude | icons <folder> | window | ask \"words\" | show \"words\" | speed \"words\"...")
    exit(2)
}
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
