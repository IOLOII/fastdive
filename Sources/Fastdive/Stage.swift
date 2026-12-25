import AppKit
import FastdiveKit
import SwiftUI

/// A borderless panel above everything. It never takes the front app's place, or its keys.
final class Panel: NSPanel {
    init(clicks: Bool) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = !clicks
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
}

/// Its buttons work at the first click, though the panel is not the key window.
private final class FirstClick<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Puts the mascot and its words on the screen, in the place that fits the moment.
@MainActor
final class Stage: NSObject {
    private let dive: Dive
    private let companion = Panel(clicks: false)
    private let question = Panel(clicks: true)
    /// The drawings, and the X that wipes them.
    private let paper = Panel(clicks: false)
    private let cross = Panel(clicks: true)
    private var pointer: Any?
    private var view: NSHostingView<CompanionView>?
    private var link: CADisplayLink?
    /// The middle of the mascot, and how fast it moves.
    private var place = CGPoint.zero
    private var speed = CGPoint.zero
    private var side = CompanionView.Side.below
    private var last: CFTimeInterval = 0
    /// The screen where the person last talked to it.
    private lazy var home = screen
    /// It has reached its line and holds on to it.
    private var holds = false
    /// The panel's resting place has been initialized once. Re-seeding `place` on every
    /// `appear()` makes the mascot jump between its corner and the middle of the screen
    /// whenever the listening phase flickers.
    private var placed = false
    /// Seconds that it has sat still in its corner.
    private var still = 0.0
    private let rest = Rest()
    private static let quick = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    private static let calm = CAFrameRateRange(minimum: 5, maximum: 10, preferred: 8)
    /// It hears somebody.
    private static let awake = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)

    init(_ dive: Dive) {
        self.dive = dive
        super.init()
        dive.onPhase = { [unowned self] _ in dive.phase != .idle || dive.resting ? appear() : leave() }
        dive.onQuestion = { [unowned self] in ask($0) }
        dive.ink.onChange = { [unowned self] in lay() }
        paper.contentView = NSHostingView(rootView: InkView(ink: dive.ink))
        cross.contentView = FirstClick(rootView: CrossView { dive.wipe() })
    }

    /// The screen that the person looks at: the one with the pointer.
    private var screen: NSScreen {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    // MARK: The mascot

    private func appear() {
        if dive.phase == .listening || link == nil { home = screen }
        // At rest it stays out of films and presentations.
        companion.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, dive.resting ? .fullScreenNone : .fullScreenAuxiliary]
        link?.preferredFrameRateRange = Self.quick
        still = 0
        if link != nil { return }
        let screen = home
        if !placed {
            place = dive.resting ? corner : CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            placed = true
        }
        speed = .zero
        side = .below
        let view = NSHostingView(rootView: content)
        self.view = view
        companion.contentView = view
        companion.setFrame(NSRect(origin: origin, size: CompanionView.size), display: true)
        companion.alphaValue = 1
        companion.orderFrontRegardless()
        last = CACurrentMediaTime()
        link = screen.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    private func leave() {
        link?.invalidate()
        link = nil
        rest.end()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            companion.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.link == nil else { return }
                self.companion.orderOut(nil)
                self.companion.contentView = nil
            }
        }
    }

    private var content: CompanionView {
        CompanionView(dive: dive, side: side, rest: rest) { [weak self] in self?.look ?? .zero }
    }

    /// It watches the end of its line, or the pointer.
    private var look: CGPoint {
        if pen != nil { return CGPoint(x: -0.8, y: -0.9) }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: (mouse.x - place.x) / 260, y: (place.y - mouse.y) / 260)
    }

    private var origin: CGPoint {
        CGPoint(x: place.x - CompanionView.size.width / 2, y: place.y - CompanionView.size.height / 2)
    }

    /// Its place at rest: the lower right of the screen, clear of the Dock.
    private var corner: CGPoint {
        CGPoint(x: home.visibleFrame.maxX - 32, y: home.visibleFrame.minY + 32)
    }

    /// The mascot's place when it touches a point of the drawings with its tip.
    private func touching(_ p: CGPoint) -> CGPoint {
        let size = CompanionView.small / 2
        let at = Self.flip(CGRect(origin: p, size: .zero).offsetBy(dx: dive.ink.display.minX, dy: dive.ink.display.minY))
        return CGPoint(x: at.minX - Arrow.tip.x * size, y: at.minY + Arrow.tip.y * size)
    }

    /// Where it is while it draws: its tip is the pen.
    private var pen: CGPoint? {
        dive.drawing ? dive.ink.tip(at: Date.timeIntervalSinceReferenceDate).map(touching) : nil
    }

    /// Where the mascot wants to be. It listens and thinks at the centre, works beside the
    /// pointer, and rests in a corner. Once it is done it stays put, so that its words can be read.
    private var goal: CGPoint? {
        if dive.phase == .idle { return corner }
        if dive.phase == .listening || (!dive.acting && !dive.drawn && dive.mood == .thinking) { return CGPoint(x: home.frame.midX, y: home.frame.midY) }
        if let target = dive.ink.target { return touching(target) }
        // Beside what it drew it stays too, as long as all of it is on the screen.
        guard dive.acting, dive.mood == .working || dive.mood == .thinking else { return dive.drawn ? place : nil }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x + (side == .left ? -38 : 42), y: mouse.y - 30)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(now - last, 1.0 / 30)
        last = now
        let mouse = NSEvent.mouseLocation
        // At rest it lets the person see and click what is under it.
        let near = dive.phase == .idle && hypot(mouse.x - place.x, mouse.y - place.y) < 70
        let alpha = dive.question != nil ? 0 : near ? 0.12 : 1
        if companion.alphaValue != alpha { companion.alphaValue = alpha }
        let frame = (NSScreen.screens.first { $0.frame.contains(place) } ?? screen).frame
        let pen = pen
        holds = pen.map { holds || hypot($0.x - place.x, $0.y - place.y) < 6 } ?? false
        if let pen {
            // It hurries to the start of its line, and then its tip is where the line ends.
            let part = holds ? 1 : 1 - exp(-dt * 48)
            place = CGPoint(x: place.x + (pen.x - place.x) * part, y: place.y + (pen.y - place.y) * part)
            speed = .zero
        } else if let goal {
            let to = CGPoint(x: min(max(goal.x, frame.minX + 26), frame.maxX - 26), y: min(max(goal.y, frame.minY + 26), frame.maxY - 50))
            speed.x += ((to.x - place.x) * 420 - speed.x * 36) * dt
            speed.y += ((to.y - place.y) * 420 - speed.y * 36) * dt
            place.x += speed.x * dt
            place.y += speed.y * dt
            if hypot(to.x - place.x, to.y - place.y) < 0.1, hypot(speed.x, speed.y) < 1 { (place, speed) = (to, .zero) }
        }
        // The words need room.
        let edge = frame.maxX - CompanionView.reach - (side == .left ? 90 : 40)
        let best: CompanionView.Side = dive.phase == .idle ? .left : !dive.acting && !dive.drawn ? .below : place.x > edge ? .left : .right
        if best != side {
            side = best
            view?.rootView = content
        }
        if companion.frame.origin != origin { companion.setFrameOrigin(origin) }
        if dive.phase == .idle, pen == nil, abs(speed.x) + abs(speed.y) < 1 {
            still += dt
            let rate = still < 0.5 ? Self.quick : dive.voice.live ? Self.awake : Self.calm
            if link.preferredFrameRateRange != rate { link.preferredFrameRateRange = rate }
        }
        if dive.phase == .idle, pen == nil { rest.take(dive.pose(at: Date.timeIntervalSinceReferenceDate, look: look)) } else { rest.end() }
    }

    // MARK: The question and the drawings

    private func ask(_ q: Dive.Question?) {
        guard let q else { return question.orderOut(nil) }
        let view = FirstClick(rootView: QuestionView(dive: dive, question: q))
        let (size, frame) = (view.fittingSize, screen.frame)
        question.contentView = view
        question.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height), display: true)
        question.orderFrontRegardless()
    }

    /// Puts the sheet with the drawings under the mascot, or takes it away.
    private func lay() {
        guard !dive.ink.isEmpty else {
            pointer.map(NSEvent.removeMonitor)
            pointer = nil
            cross.orderOut(nil)
            // The drawings fade first.
            Task {
                try? await Task.sleep(for: .seconds(0.25))
                if dive.ink.isEmpty { paper.orderOut(nil) }
            }
            return
        }
        paper.setFrame(Self.flip(dive.ink.display), display: true)
        if companion.isVisible { paper.order(.below, relativeTo: companion.windowNumber) } else { paper.orderFrontRegardless() }
        if pointer == nil { pointer = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.hover() } }
    }

    /// Shows the X while the pointer is near a drawing. The X stays where it came up.
    private func hover() {
        let mouse = NSEvent.mouseLocation, sheet = paper.frame
        if cross.isVisible, cross.frame.insetBy(dx: -40, dy: -40).contains(mouse) { return }
        guard !dive.ink.moving, let at = dive.ink.cross(near: CGPoint(x: mouse.x - sheet.minX, y: sheet.maxY - mouse.y)) else { return cross.orderOut(nil) }
        let half = CrossView.size / 2
        let x = min(max(sheet.minX + at.x, sheet.minX + half), sheet.maxX - half), y = min(max(sheet.maxY - at.y, sheet.minY + half), sheet.maxY - half)
        cross.setFrame(NSRect(x: x - half, y: y - half, width: CrossView.size, height: CrossView.size), display: true)
        cross.orderFrontRegardless()
    }

    /// Events count from the top of the first screen, and windows from its bottom.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - r.maxY, width: r.width, height: r.height)
    }
}
