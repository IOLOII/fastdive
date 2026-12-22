import AppKit
import FastdiveKit
import Observation

/// Joins the parts: the engine decides, and this carries out its commands on the Mac.
@MainActor
@Observable
final class Dive {
    enum Link: Equatable { case checking, missing, signedOut, starting, ready, offline(String) }
    enum Phase { case idle, listening, working }
    struct Question: Equatable { let n: Int, title: String, detail: String, grave: Bool }

    private(set) var link = Link.checking
    private(set) var phase = Phase.idle { didSet { if phase != oldValue { onPhase?(phase) } } }
    private(set) var mood = Face.Mood.calm
    /// What the mascot says, or what it hears.
    private(set) var words = ""
    /// The words are only a hint to speak.
    private(set) var hinting = false
    private(set) var question: Question? { didSet { onQuestion?(question) } }
    private(set) var marks: [Command.Mark] = [] { didSet { onMarks?(marks) } }
    /// Whether steps have run, so that the mascot belongs beside the pointer.
    private(set) var acting = false
    var show = UserDefaults.standard.bool(forKey: "show") { didSet { UserDefaults.standard.set(show, forKey: "show") } }
    var careful = UserDefaults.standard.bool(forKey: "careful") { didSet { UserDefaults.standard.set(careful, forKey: "careful") } }

    @ObservationIgnored var onPhase: ((Phase) -> Void)?
    @ObservationIgnored var onQuestion: ((Question?) -> Void)?
    @ObservationIgnored var onMarks: (([Command.Mark]) -> Void)?
    @ObservationIgnored var onSetup: (() -> Void)?

    let voice = Voice()
    @ObservationIgnored let face = Face()
    @ObservationIgnored let eyes = Eyes()
    @ObservationIgnored private let engine = Engine()
    @ObservationIgnored private let session = ClaudeSession()
    @ObservationIgnored private let hands = Hands()
    @ObservationIgnored private let watch = Watch()
    @ObservationIgnored private var claude: String?
    @ObservationIgnored private var checking = false
    /// The person wants to talk, and Claude Code is still being looked for.
    @ObservationIgnored private var wanted = false
    /// The last app in front that is not Fastdive.
    @ObservationIgnored private var other: NSRunningApplication?
    @ObservationIgnored private var fading: Task<Void, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var pressed: Date?
    @ObservationIgnored private var names: [String] = []

    init() {
        engine.onLine = { [unowned self] in session.send($0) }
        engine.onCommand = { [unowned self] in run($0) }
        session.onLine = { [unowned self] in engine.line($0) }
        session.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
        watch.onStop = { [unowned self] in phase == .listening ? leave() : stop() }
        watch.onDid = { [unowned self] in engine.event("did") }

        let center = NSWorkspace.shared.notificationCenter
        other = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, app != .current else { return }
                self.other = app
                if self.phase != .idle { self.eyes.wake(app) }
            }
        }
        for change in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: change, object: nil, queue: .main) { [eyes] _ in eyes.forget() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [eyes] _ in eyes.forget() }
    }

    private var allowed: Bool { Rights.hands && Rights.eyes && Voice.allowed }

    /// Everything that Fastdive needs is there. The session may still be on its way.
    var ready: Bool { (link == .ready || link == .starting) && allowed }

    private var front: NSRunningApplication? {
        let front = Eyes.front
        return front == .current ? other : front
    }

    // MARK: Claude Code

    /// Finds Claude Code, checks that it is signed in, and starts a session.
    func connect() {
        Task { await voice.prepare() }
        if link != .ready { link = .checking }
        Task {
            let (found, names) = await Task.detached { [hands] in
                hands.apps.scan()
                return (ClaudeCode.check(), hands.apps.names)
            }.value
            self.names = names
            engine.event("apps", ["names": names])
            claude = found.path
            switch found.state {
            case .ready:
                if link != .ready { link = .starting }
                engine.event("start")
            case .signedOut: link = .signedOut
            default: link = .missing
            }
            if wanted {
                wanted = false
                await voice.warm()
                listen()
            }
        }
    }

    /// Looks again, without a sign of it, while the person installs Claude Code or signs in.
    func recheck() {
        guard !checking else { return }
        checking = true
        Task {
            let found = await Task.detached { ClaudeCode.check() }.value
            checking = false
            if found.state == .ready || (found.state == .signedOut) != (link == .signedOut) { connect() }
        }
    }

    /// The command that signs in, for Terminal.
    var signIn: String { "'\(claude ?? "claude")' auth login" }

    /// Starts over with an empty conversation.
    func forget() {
        engine.event("fresh")
    }

    // MARK: The person

    /// The shortcut goes down. It opens an ear, or ends what is said.
    func press() {
        if phase == .listening { return finishListening() }
        pressed = Date()
        listen()
    }

    /// The shortcut comes up. Held, it was a push to talk. After a tap, silence ends the request.
    func release() {
        defer { pressed = nil }
        if phase == .listening, let pressed, Date().timeIntervalSince(pressed) > 0.4 { finishListening() }
    }

    func listen() {
        guard phase != .listening else { return }
        if phase == .working { stop() }
        if link == .checking, allowed {
            wanted = true
            return
        }
        guard ready else { return setUp() }
        fading?.cancel()
        resting?.cancel()
        marks = []
        acting = false
        engine.event("start")
        eyes.wake(front)
        Task { await eyes.prepare() }
        hear(hint: show ? "What do you want to learn?" : "I’m listening")
    }

    /// Listens at the place where the mascot is.
    private func hear(hint: String) {
        words = hint
        hinting = true
        mood = .listening
        if let problem = voice.start(names: names, heard: { [unowned self] in (words, hinting) = ($0, false) }) {
            (words, hinting, mood) = (problem, false, .sorry)
            phase = .listening
            fade(after: 3)
            return
        }
        phase = .listening
        watch.mode = .escape
        fading = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, voice.on else { return }
                if pressed != nil { continue }
                let quiet = Date().timeIntervalSince(voice.sounded)
                let same = Date().timeIntervalSince(voice.changed)
                if voice.text.isEmpty {
                    if same > 7 { return leave() }
                } else if quiet > 0.8 || same > 2.5 {
                    // They are done, or only the room still makes a noise.
                    return finishListening()
                }
            }
        }
    }

    private func finishListening() {
        guard voice.on else { return leave() }
        fading?.cancel()
        mood = .thinking
        Task {
            let text = await voice.finish()
            text.isEmpty ? leave() : send(text)
        }
    }

    /// Goes away without a word.
    private func leave() {
        fading?.cancel()
        voice.cancel()
        watch.mode = .off
        phase = .idle
        rest()
    }

    private func send(_ text: String) {
        acting = false
        phase = .working
        if NSApp.isActive { front?.activate() }
        engine.event("ask", ["text": text, "show": show, "careful": careful])
    }

    func stop() { engine.event("stop") }

    func setUp() {
        if phase == .listening { leave() }
        onSetup?()
    }

    func reply(_ yes: Bool) {
        guard let q = question else { return }
        question = nil
        watch.mode = .takeover
        engine.event("answer", ["n": q.n, "yes": yes])
    }

    // MARK: The engine

    private func run(_ c: Command) {
        switch c.do {
        case "spawn":
            guard let claude else { return }
            session.start(path: claude, arguments: c.args ?? [], environment: c.env ?? [:])
        case "kill":
            session.stop()
        case "ready":
            link = .ready
        case "offline":
            link = .offline(c.why ?? "")
            if phase == .working { end("Claude Code does not start. See Setup in the menu.", .sorry) }
        case "signin":
            link = .signedOut
            onSetup?()
        case "begin":
            watch.mode = c.show == true ? .escape : .takeover
        case "mood":
            mood = Self.moods[c.mood ?? ""] ?? .calm
        case "say":
            (words, hinting) = (c.text ?? "", false)
        case "see":
            see(c)
        case "where":
            let app = front
            let n = c.n ?? 0
            Task.detached(priority: .userInitiated) { [eyes, engine] in
                let here = eyes.here(app: app, node: c.node, point: c.point)
                await MainActor.run { engine.event("here", here.merging(["n": n]) { $1 }) }
            }
        case "step":
            step(c)
        case "ask":
            watch.mode = .escape
            question = Question(n: c.n ?? 0, title: c.title ?? "", detail: c.detail ?? "", grave: c.grave ?? false)
        case "draw":
            marks = c.marks ?? []
            words = ""
            watch.mode = c.wait == true ? .lesson : .escape
        case "halt":
            hands.halt()
            question = nil
            marks = []
        case "stopped":
            end("Stopped.", .calm)
        case "done":
            end(c.text ?? "", c.ok == true ? .happy : .sorry)
        default:
            break
        }
    }

    private static let moods: [String: Face.Mood] = [
        "listening": .listening, "thinking": .thinking, "working": .working, "asking": .asking, "happy": .happy, "sorry": .sorry,
    ]

    private func see(_ c: Command) {
        let app = front
        let part = c.part.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
        Task.detached(priority: .userInitiated) { [eyes, engine] in
            let sight = await eyes.see(app: app, settle: c.settle ?? 0, hide: c.hide ?? [], part: part)
            await MainActor.run { engine.event("screen", sight.fields.merging(["n": c.n ?? 0]) { $1 }, picture: sight.picture) }
        }
    }

    private func step(_ c: Command) {
        acting = true
        words = c.label ?? ""
        let app = front
        Task {
            watch.moving = true
            let why = await hands.run(c, on: eyes.display, front: app)
            watch.moving = false
            engine.event("step", ["n": c.n ?? 0, "ok": why == nil, "why": why ?? ""])
        }
    }

    /// Says the last words, and leaves after there was time to read them.
    private func end(_ text: String, _ mood: Face.Mood) {
        watch.mode = .off
        question = nil
        self.mood = mood
        (words, hinting) = (text, false)
        // A question gets an ear for its answer.
        if mood == .happy, text.hasSuffix("?"), Voice.allowed { return hear(hint: text) }
        // Drawings stay for as long as the words do.
        fade(after: min(max(1.4, Double(text.count) * 0.065 + (marks.isEmpty ? 1.2 : 4)), 24))
    }

    private func fade(after seconds: Double) {
        fading?.cancel()
        fading = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            marks = []
            leave()
        }
    }

    /// Ten quiet minutes end the session. That frees its memory, and it forgets.
    private func rest() {
        resting?.cancel()
        resting = Task {
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { engine.event("rest") }
        }
    }

}
