// Tries the app's parts from the command line, with no window.
//
//   fastdive-probe eyes            what the engine is told about the front window, and how fast
//   fastdive-probe claude          whether Claude Code is found and signed in
//   fastdive-probe ask "words"     one whole request on this Mac: it moves the pointer
//   fastdive-probe show "words"    the same in the mode that only points
//   fastdive-probe icons <folder>  the app icon and the menu bar glyph
//   fastdive-probe window          a window to try things on, which prints what happens in it
import AppKit
import CFastdive
import FastdiveKit

@MainActor
final class Probe {
    let engine = Engine()
    let session = ClaudeSession()
    let eyes = Eyes()
    let hands = Hands()
    let watch = Watch()
    let began = Date()
    var path = ""

    func log(_ words: String) {
        FileHandle.standardError.write(Data(String(format: "%6.0f ms  %@\n", Date().timeIntervalSince(began) * 1000, words).utf8))
    }

    func ask(_ words: String, show: Bool) {
        let check = ClaudeCode.check()
        guard check.state == .ready, let path = check.path else { log("Claude Code: \(check.state)"); exit(1) }
        self.path = path
        hands.apps.scan()
        engine.onLine = { [unowned self] in session.send($0) }
        engine.onCommand = { [unowned self] in run($0) }
        session.onLine = { [unowned self] in engine.line($0) }
        session.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
        watch.onStop = { [unowned self] in engine.event("stop") }
        watch.mode = show ? .lesson : .takeover
        engine.event("apps", ["names": hands.apps.names])
        engine.event("start")
        engine.event("ask", ["text": words, "show": show])
    }

    func run(_ c: Command) {
        switch c.do {
        case "spawn": session.start(path: path, arguments: c.args ?? [], environment: c.env ?? [:])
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
                let why = await hands.run(c, on: eyes.display, front: Eyes.front)
                watch.moving = false
                log("\(c.label ?? "")\(why.map { ": \($0)" } ?? "")")
                engine.event("step", ["n": c.n ?? 0, "ok": why == nil, "why": why ?? ""])
            }
        case "ask":
            log("asks: \(c.title ?? "") \(c.detail ?? "") (the probe says no)")
            engine.event("answer", ["n": c.n ?? 0, "yes": false])
        case "draw": log("points at \(c.marks?.map { "\($0.text) \($0.rect)" } ?? [])")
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

    /// Looking up and to one side.
    static let pose = FdPose(eyes: 1, joy: 0, look_x: 0.8, look_y: -0.9, tilt: -0.34, size: 1)

    static func app(_ c: CGContext, _ s: CGFloat) {
        let tile = CGRect(x: s * 0.0977, y: s * 0.0977, width: s * 0.8046, height: s * 0.8046)
        let shape = CGPath(roundedRect: tile, cornerWidth: s * 0.181, cornerHeight: s * 0.181, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.024, color: CGColor(gray: 0, alpha: 0.35))
        c.addPath(shape)
        c.setFillColor(Ball.ink)
        c.fillPath()
        c.restoreGState()
        c.addPath(shape)
        c.clip()
        Ball.draw(pose, in: c, center: CGPoint(x: s * 0.43, y: s * 0.625), radius: s * 0.40, shadow: false)
    }

    /// One colour, with the eyes cut out.
    static func bar(_ c: CGContext, _ s: CGFloat) {
        let radius = s * 0.44
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.fillEllipse(in: CGRect(x: s / 2 - radius, y: s / 2 - radius, width: radius * 2, height: radius * 2))
        c.translateBy(x: s / 2, y: s / 2)
        c.scaleBy(x: radius, y: radius)
        c.setBlendMode(.clear)
        c.addPath(Ball.eyes(FdPose(eyes: 1.1, joy: 0, look_x: 0.45, look_y: -0.45, tilt: -0.2, size: 1)))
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
        exit(0)
    }
case "ask" where words.count > 1, "show" where words.count > 1:
    MainActor.assumeIsolated { probe.ask(words[1], show: words[0] == "show") }
default:
    print("fastdive-probe eyes | claude | icons <folder> | window | ask \"words\" | show \"words\"")
    exit(2)
}
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
