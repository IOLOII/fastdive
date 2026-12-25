import AppKit
import CFastdive
import FastdiveKit
import Observation

/// Somebody who asks from elsewhere, by text or in a call.
@MainActor
protocol Caller: AnyObject {
    /// Words while it still works.
    func says(_ text: String)
    /// It needs a yes or a no. A grave question is about something that is hard to undo.
    func asks(_ question: String, _ detail: String, grave: Bool)
    /// The request is over.
    func ends(_ text: String)
}

/// Joins the parts: the engine decides, and this carries out its commands on the Mac.
@MainActor
@Observable
final class Dive {
    enum Link: Equatable { case checking, missing, signedOut, starting, ready, offline(String) }
    enum Phase { case idle, listening, working }
    struct Question: Equatable { let n: Int, title: String, detail: String, grave: Bool }

    private(set) var link = Link.checking
    private(set) var phase = Phase.idle { didSet { if phase != oldValue { fdDebug("phase \(oldValue) -> \(phase) resting=\(resting) open=\(voice.open)"); onPhase?(phase) } } }
    private(set) var mood = Face.Mood.calm
    /// What the mascot says, or what it hears.
    private(set) var words = ""
    /// The words are only a hint to speak.
    private(set) var hinting = false
    private(set) var question: Question? { didSet { onQuestion?(question) } }
    /// What is drawn on the screen. It stays until the person wipes it.
    let ink = Ink()
    /// It drew something for this request, so it stays beside that.
    private(set) var drawn = false
    /// It holds the pen.
    var drawing: Bool { ink.moving && phase != .listening }
    /// Whether steps have run, so that the mascot belongs beside the pointer.
    private(set) var acting = false
    /// Listens all the time for its name.
    var always = UserDefaults.standard.object(forKey: "always") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(always, forKey: "always")
            if !always { talking = .distantPast }
            tend()
        }
    }
    /// Says its answers aloud.
    var aloud = UserDefaults.standard.object(forKey: "aloud") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(aloud, forKey: "aloud")
            guard !aloud else { return }
            let rest = closing
            quieten()
            rest?()
        }
    }
    /// Waits for its name before it does a thing.
    var formal = UserDefaults.standard.bool(forKey: "formal") { didSet { UserDefaults.standard.set(formal, forKey: "formal") } }
    var show = UserDefaults.standard.bool(forKey: "show") { didSet { UserDefaults.standard.set(show, forKey: "show") } }
    var careful = UserDefaults.standard.bool(forKey: "careful") { didSet { UserDefaults.standard.set(careful, forKey: "careful") } }
    /// Answers without thinking first. Saves a moment on each reply, at the cost of care on
    /// long jobs. Off: Claude Code thinks briefly (--effort low) before it answers.
    var quick = UserDefaults.standard.bool(forKey: "quick") {
        didSet {
            UserDefaults.standard.set(quick, forKey: "quick")
            if quick != oldValue { reconnect() }
        }
    }
    /// What it thinks with.
    var brain = UserDefaults.standard.string(forKey: "brain").flatMap(Brain.init) ?? .code {
        didSet {
            UserDefaults.standard.set(brain.rawValue, forKey: "brain")
            if brain != oldValue { reconnect() }
        }
    }

    @ObservationIgnored var onPhase: ((Phase) -> Void)?
    @ObservationIgnored var onQuestion: ((Question?) -> Void)?
    @ObservationIgnored var onSetup: (() -> Void)?

    let voice = Voice()
    private let mouth: Mouth
    @ObservationIgnored private let face = Face()
    @ObservationIgnored let eyes = Eyes()
    @ObservationIgnored private let engine = Engine()
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private let hands = Hands()
    @ObservationIgnored private let watch = Watch()
    /// The path of Claude Code, or a key.
    @ObservationIgnored private var means: String?
    @ObservationIgnored private var checking = false
    /// The person wants to talk, and the brain is still being looked for.
    @ObservationIgnored private var wanted = false
    /// The last app in front that is not Fastdive.
    @ObservationIgnored private var other: NSRunningApplication?
    @ObservationIgnored private var fading: Task<Void, Never>?
    @ObservationIgnored private var dozing: Task<Void, Never>?
    @ObservationIgnored private var pressed: Date?
    /// The apps on this Mac, which dictionaries do not know.
    @ObservationIgnored private(set) var names: [String] = []
    /// A request is on its way, and whether one of its steps has run.
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var begun = false
    /// What was asked last, and when. More words right after it belong to it.
    @ObservationIgnored private var asked = (text: "", at: Date.distantPast)
    @ObservationIgnored private var prefix = ""
    /// Until then a request needs no name, because the two are talking.
    @ObservationIgnored private var talking = Date.distantPast
    /// What is left to do for a request once the last words are said.
    @ObservationIgnored private var closing: (() -> Void)?
    /// The words that it could still say when the person cut in.
    @ObservationIgnored private var cut: String?
    /// The person began to answer while it still asked.
    @ObservationIgnored private var answered = false
    /// The person showed that they are done, so an open sentence is over too.
    @ObservationIgnored private var sure = false
    /// It has started early on what is being said.
    @ObservationIgnored private var guessed = false
    /// The words that may be all of the request.
    @ObservationIgnored private var enough = ""
    /// The apps that the engine wants left out of every picture. Before it says so, nothing is looked at.
    @ObservationIgnored private var hide: [String]?
    /// When it began to wait for words, and what it said while it waits.
    @ObservationIgnored private var waiting = (since: Date.distantPast, hint: "")
    /// Nobody is there: the screen is locked or asleep.
    @ObservationIgnored private var locked = false
    @ObservationIgnored private var asleep = false
    private var away: Bool { locked || asleep }
    /// Who asked for what it does now, if that was not somebody at the Mac.
    @ObservationIgnored private(set) var caller: Caller?
    /// It is free for a request from elsewhere.
    @ObservationIgnored var onFree: (() -> Void)?

    init() {
        mouth = Mouth(voice.echo)
        engine.onLine = { [unowned self] in session?.send($0) }
        engine.onCommand = { [unowned self] in run($0) }
        watch.onStop = { [unowned self] in
            if phase == .listening { return leave() }
            release("Somebody is using your Mac, so I stopped. Ask me again when it’s free.")
            stop()
        }
        watch.onEscape = { [unowned self] in
            if phase == .listening { return leave() }
            stop()
            wipe()
        }
        watch.onDid = { [unowned self] in engine.event("did") }
        // Somebody speaks, so it listens. A film does not stop it.
        voice.onStart = { [unowned self] in
            guard mouth.busy, !Room.isShared else { return }
            mouth.held = true
            // It goes on only if they are really done.
            voice.pause = 0.9
        }
        mouth.onQuiet = { [unowned self] in finish() }
        voice.onWords = { [unowned self] in heard($0) }
        voice.onHush = { [unowned self] in
            // The screen is ready then when the words are.
            if phase == .listening, let hide { eyes.glance(app: front, hide: hide) }
        }
        voice.onPause = { [unowned self] in guess($0) }
        voice.onEnd = { [unowned self] in ended($0) }
        voice.onProblem = { [unowned self] in
            guard phase == .listening else { return }
            (words, hinting, mood) = ($0, false, .sorry)
            fade(after: 4)
        }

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
        // Nobody is there while the screen is locked or asleep, so the ear closes.
        let lock = DistributedNotificationCenter.default()
        for (name, from, what, now) in [
            (NSWorkspace.screensDidSleepNotification, center, \Dive.asleep, true), (NSWorkspace.screensDidWakeNotification, center, \Dive.asleep, false),
            (Notification.Name("com.apple.screenIsLocked"), lock as NotificationCenter, \Dive.locked, true), (Notification.Name("com.apple.screenIsUnlocked"), lock, \Dive.locked, false),
        ] as [(Notification.Name, NotificationCenter, ReferenceWritableKeyPath<Dive, Bool> & Sendable, Bool)] {
            from.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?[keyPath: what] = now
                    self?.tend()
                }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [eyes] _ in eyes.forget() }
    }

    /// How loud it speaks, from 0 to 1.
    var speaking: Double { mouth.level }

    /// How the mascot looks right now. It looks up when it hears somebody, also when that is not
    /// for it.
    func pose(at time: TimeInterval, look: CGPoint) -> FdPose {
        let mood = drawing ? .working : mood == .calm && voice.live ? .listening : mood
        return face.pose(at: time, mood: mood, look: look, voice: voice.level, speech: speaking)
    }

    private var allowed: Bool { Rights.hands && Rights.eyes && Voice.allowed }

    /// Everything that Fastdive needs is there. The session may still be on its way.
    var ready: Bool { (link == .ready || link == .starting) && allowed }

    /// At rest on the screen, with an open ear.
    var resting: Bool { phase == .idle && voice.open }

    private var front: NSRunningApplication? {
        let front = Eyes.front
        return front == .current ? other : front
    }

    // MARK: The brain

    /// Finds what it thinks with, checks that it can be used, and starts a session.
    func connect() {
        Task {
            await voice.prepare()
            // The ear could not open without a speech model.
            tend()
        }
        mouth.prepare()
        if link != .ready { link = .checking }
        let brain = brain
        Task {
            let (found, names) = await Task.detached { [hands] in
                hands.apps.scan()
                return (brain.check(), hands.apps.names)
            }.value
            // The person chose another one in the meantime.
            guard brain == self.brain else { return }
            self.names = names
            engine.event("apps", ["names": names])
            means = found.means
            switch found.state {
            case .ready:
                if link != .ready { link = .starting }
                engine.event("start")
            case .signedOut: link = .signedOut
            default: link = .missing
            }
            await voice.warm()
            tend()
            if wanted {
                wanted = false
                listen()
            }
        }
    }

    /// Lets go of the session, because the brain or its key is another one now.
    func reconnect() {
        if phase == .listening { leave() } else { stop() }
        engine.event("rest")
        // No session starts before the new one is found, or a key could go to the wrong place.
        means = nil
        link = .checking
        connect()
    }

    /// Looks again, without a sign of it, while the person installs Claude Code or signs in.
    func recheck() {
        guard brain == .code, !checking else { return }
        checking = true
        Task {
            let found = await Task.detached { ClaudeCode.check() }.value
            checking = false
            guard brain == .code else { return }
            if found.state == .ready || (found.state == .signedOut) != (link == .signedOut) { connect() }
        }
    }

    /// The command that signs in, for Terminal.
    var signIn: String { "'\(means ?? "claude")' auth login" }

    /// The model chosen for Claude Code. Empty: follow the model in Claude Code's own settings.
    var claudeModelChoice: String {
        get { UserDefaults.standard.string(forKey: "claudeModel") ?? "" }
        set {
            let pick = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(pick, forKey: "claudeModel")
            reconnect()
        }
    }

    /// The model that a Claude Code session is started with.
    var claudeModelInUse: String? {
        let pick = claudeModelChoice
        return pick.isEmpty ? ClaudeCode.savedModel() : pick
    }

    /// Starts over with an empty conversation.
    func forget() {
        engine.event("fresh")
    }

    // MARK: The person

    /// The shortcut goes down. It opens an ear, or ends what is said.
    func press() {
        if phase == .listening { return finishListening() }
        pressed = Date()
        voice.held = true
        listen()
    }

    /// The shortcut comes up. Held, it was a push to talk. After a tap, silence ends the request.
    func release() {
        defer { pressed = nil }
        voice.held = false
        if phase == .listening, let pressed, Date().timeIntervalSince(pressed) > 0.4 { finishListening() }
    }

    private func finishListening() {
        sure = true
        voice.finish()
    }

    func listen() {
        guard phase != .listening else { return }
        if phase == .working { stop() }
        if link == .checking, allowed {
            wanted = true
            return
        }
        guard ready else { return setUp() }
        attend()
        wait(for: show ? "What do you want to learn?" : "I’m listening")
    }

    /// Opens the ear, or closes it, as the settings and the moment want.
    func tend() {
        fdDebug("tend always=\(always) ready=\(ready) away=\(away) phase=\(phase) open=\(voice.open) talking=\(talking.timeIntervalSinceNow)")
        if always, ready, !away {
            voice.start(names: ["Fastdive"] + names)
        } else if away || (phase == .idle && Date() >= talking) {
            if phase == .listening { leave() }
            voice.stop()
            mouth.held = false
        }
        onPhase?(phase)
    }

    /// Turns to the person. From here on, everything that they say is meant for it.
    private func attend() {
        fdDebug("attend caller=\(caller != nil) busy=\(busy)")
        fading?.cancel()
        dozing?.cancel()
        cut = mouth.busy ? mouth.said(since: mouth.quiet - 3) : nil
        answered = asking
        voice.pause = Voice.short
        quieten()
        drawn = false
        acting = false
        prefix = ""
        sure = false
        guessed = false
        voice.eager = true
        mood = .listening
        phase = .listening
        watch.mode = .escape
        engine.event("start")
        session?.wake()
        eyes.wake(front)
        Task { await eyes.prepare() }
    }

    /// Waits for the person to speak.
    private func wait(for hint: String) {
        waiting = (Date(), hint)
        (words, hinting) = (hint, true)
        voice.start(names: ["Fastdive"] + names)
        if voice.open { voice.begin() }
    }

    /// Stops speaking. The words stay on the screen.
    private func quieten() {
        closing = nil
        mouth.hush()
    }

    /// Whether the words that are being said now are meant for it.
    private func meant(_ text: String) -> Bool {
        if Name.request(in: text) != nil { return true }
        if formal { return false }
        if busy, begun || !mouth.busy { return (more || Name.objection(in: text) == .correction) && !Room.isShared }
        if !ink.isEmpty, Name.wipes(text) { return true }
        // Anything goes while the two are talking, unless others can be heard too. Else it has to
        // sound like a request, and to come from the person and not from a call or a film.
        if mouth.busy || voice.began < talking { return !Room.isShared || Name.asks(text) }
        return Name.asks(text) && !Room.isShared
    }

    /// The person goes on right after a pause, before anything has happened.
    private var more: Bool { !begun && voice.began.timeIntervalSince(asked.at) < 1.2 }

    /// The words of the person, without its own that the microphone caught just before them.
    private func theirs(_ text: String) -> String {
        let said = Talk.theirs(text, own: mouth.said(since: voice.began - 0.5, like: text))
        // "The first one, or the second one?" gets its own words as the answer.
        if said.isEmpty, asking || answered, voiced > 0.5 { return text }
        // While it speaks over a film, it cannot be sure of more than a call for quiet.
        return mouth.busy && !mouth.held && !Talk.isHush(said) ? "" : said
    }

    /// How long the other voice went on after its own was silent.
    private var voiced: Double { voice.sounded.timeIntervalSince(max(mouth.quiet, voice.began)) }

    /// It is at the end of a question, so a "yes" is an answer already.
    private var asking: Bool { closing != nil && words.hasSuffix("?") && mouth.left < 1.5 }

    private func heard(_ all: String) {
        let text = theirs(all)
        fdDebug("heard all=\"\(all)\" text=\"\(text)\" phase=\(phase) mouthBusy=\(mouth.busy) startedAt=\(waiting.since.timeIntervalSinceNow)")
        if text.isEmpty || (phase != .listening && Talk.nod(text) == .hum) { return }
        // It works for somebody else, so what is said at the Mac is for it only with its name.
        if caller != nil, Name.request(in: text) == nil { return }
        if busy, Name.objection(in: Name.request(in: text) ?? text) == .stop {
            voice.drop()
            return stop()
        }
        // While it speaks, "okay" means "go on", and a single word may be the end of something else.
        if mouth.busy, !asking, Name.request(in: text) == nil, Talk.nod(text) != .none || !text.contains(" ") { return }
        if phase != .listening {
            guard ready, meant(text) else { return }
            let before = busy && more && Name.request(in: text) == nil && Name.objection(in: text) == .none ? asked.text + " " : ""
            if busy { halt() }
            attend()
            prefix = before
        }
        let said = prefix + (Name.request(in: text) ?? text)
        if letters(said) != enough { voice.pause = Voice.short }
        (words, hinting) = said.isEmpty ? ("I’m listening", true) : (said, false)
        if guessed { engine.event("heard", ["text": said]) }
    }

    /// These may be all the words, so Claude starts on them. Nothing of it shows before that is
    /// certain. A wrong start costs almost as much as a request, so there is only one, and none
    /// with Google, which counts requests by the minute.
    private func guess(_ all: String) {
        guard phase == .listening, !mouth.busy, brain != .gemini, !guessed else { return }
        let text = theirs(all)
        let said = prefix + (Name.request(in: text) ?? text)
        guard said.contains(" "), !Talk.isUnfinished(said), Talk.nod(said) == .none, !Talk.isHush(said) else { return }
        guessed = true
        enough = letters(said)
        engine.event("guess", request(said))
    }

    /// The live words and the second reading differ in commas and capitals.
    private func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    private func request(_ text: String) -> [String: Any] {
        // Who is elsewhere cannot see what it would show.
        ["text": text, "show": show && caller == nil, "careful": careful, "cut": cut ?? ""]
    }

    private func ended(_ all: String) {
        fdDebug("ended all=\"\(all)\" phase=\(phase) mouthBusy=\(mouth.busy)")
        voice.pause = Voice.short
        if mouth.busy, !interrupted(by: all) { return }
        let text = theirs(all)
        // The last words can come only now, when the recognizer is told to finish.
        if !text.isEmpty { heard(all) }
        guard phase == .listening else {
            mouth.held = false
            return teach(text)
        }
        let called = Name.request(in: text)
        let said = prefix + (called ?? text)
        let empty = said.trimmingCharacters(in: .whitespaces).isEmpty || Talk.nod(said) == .hum
        // Only "wait", or "no": it waits for the rest.
        let paused = Name.objection(in: said) == .correction && said.split(separator: " ").count < 3
        if cut != nil, Talk.isHush(said) {
            leave()
        } else if !text.isEmpty, !sure, Talk.isUnfinished(said) {
            // The person only takes a breath. Without more words, this will have to do.
            prefix = said.trimmingCharacters(in: .punctuationCharacters) + " "
            voice.begin(patience: 1.2)
        } else if !empty, !paused {
            send(said)
        } else if called != nil || paused {
            wait(for: "I’m listening")
        } else if Date().timeIntervalSince(waiting.since) < 7 {
            // That was a cough, or a door.
            voice.begin()
        } else {
            leave()
        }
    }

    /// Somebody spoke while it did. Whether they want to say something, or only want it quiet.
    /// Else it goes on where it was.
    private func interrupted(by text: String) -> Bool {
        let said = theirs(text)
        // "Stop" is often heard as "so" or "top", so one odd word in the middle of its own means it too.
        let odd = mouth.held && !asking && !said.isEmpty && !said.contains(" ") && Talk.nod(said) == .none
        let hush = (Talk.isHush(said) || odd) && (voiced > 0.05 || !mouth.held)
        if hush, busy {
            stop()
        } else if hush || (mouth.held && said.isEmpty && voiced > 0.12 && !clicked) {
            // A short "stop" can get lost in its own voice, so a voice without words counts as one.
            let rest = closing
            quieten()
            rest?()
        } else if mouth.held, voiced > 0.05, !said.isEmpty, asking || Talk.nod(said) == .none {
            return true
        } else {
            if mouth.held, voiced <= 0.05 { voice.echo.mistaken() }
            mouth.held = false
        }
        return false
    }

    /// The keyboard or the mouse made a noise since somebody seemed to speak.
    private var clicked: Bool {
        let since = Date().timeIntervalSince(voice.began) + 0.3
        return [CGEventType.keyDown, .leftMouseDown].contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < since }
    }

    /// Tells new people how to call it, when they talk to it and forget the name.
    private func teach(_ text: String) {
        let told = UserDefaults.standard.integer(forKey: "told")
        guard resting, told < 3, formal, text.split(separator: " ").count > 1 else { return }
        UserDefaults.standard.set(told + 1, forKey: "told")
        (words, hinting) = ("Say “Fastdive” first", false)
        fade(after: 3)
    }

    /// Goes back to its corner, or away.
    private func leave() {
        fdDebug("dive.leave phase=\(phase) guessed=\(guessed)")
        fading?.cancel()
        quieten()
        // Somebody may just begin to answer.
        if phase == .listening { voice.drop() }
        if guessed { engine.event("stop") }
        guessed = false
        voice.eager = false
        watch.mode = quiet
        mood = .calm
        words = ""
        drawn = false
        acting = false
        phase = .idle
        rest()
        tend()
        onFree?()
        // The ear stays open for as long as the two are talking.
        let left = talking.timeIntervalSinceNow
        if !always, left > 0 {
            Task {
                try? await Task.sleep(for: .seconds(left))
                tend()
            }
        }
    }

    // MARK: Somebody elsewhere

    /// Whether it can take a request from elsewhere now. An open ear that has heard nothing yet can wait.
    var free: Bool { caller == nil && !busy && (phase == .idle || (phase == .listening && hinting)) }
    /// It hears words at the Mac, and nobody knows yet whether they are for it.
    var hears: Bool { caller == nil && !busy && phase == .listening }

    /// Somebody just called, so a request is about to come.
    func expect() {
        guard link == .ready || link == .starting else { return }
        dozing?.cancel()
        engine.event("start")
        session?.wake()
        eyes.wake(front)
        if phase == .idle { rest() }
    }

    /// Does what somebody asks from elsewhere. The answer is why it cannot, if so.
    func take(_ text: String, from caller: Caller) -> String? {
        guard link == .ready || link == .starting else { return "Fastdive on your Mac is not connected to \(brain.name). Open its Setup there." }
        guard Rights.hands, Rights.eyes else { return "Fastdive needs its permissions first. Open its Setup on your Mac." }
        guard !locked else { return "Your Mac is locked, so I can’t do anything on it. Unlock it and ask me again." }
        fading?.cancel()
        dozing?.cancel()
        quieten()
        drawn = false
        cut = nil
        self.caller = caller
        if phase == .listening { leave() }
        engine.event("start")
        session?.wake()
        eyes.wake(front)
        Task {
            if asleep { await Awake.wake() }
            await eyes.prepare()
            guard self.caller === caller else { return }
            // Somebody at the Mac was quicker.
            guard !busy, phase == .idle else { return release("Somebody is talking to Fastdive at your Mac. Ask me again in a minute.") }
            send(text)
        }
        return nil
    }

    /// Somebody else takes over the answer, because a call is over.
    func pass(from old: Caller, to new: Caller) {
        guard caller === old else { return }
        caller = new
        if let question { new.asks(question.title, question.detail, grave: question.grave) }
    }

    /// Ends the request of a caller with these words.
    private func release(_ text: String) {
        guard let caller else { return }
        self.caller = nil
        caller.ends(text)
    }

    private func send(_ text: String) {
        fdDebug("send \"\(text)\"")
        (busy, begun, acting) = (true, false, false)
        asked = (text, Date())
        prefix = ""
        mood = .thinking
        phase = .working
        if NSApp.isActive { front?.activate() }
        if speaks { mouth.open() }
        guessed = false
        voice.eager = false
        engine.event("ask", request(text))
    }

    /// Ends the request without a word, because another one is coming.
    private func halt() {
        busy = false
        engine.event("stop")
        release("Somebody at your Mac asked me for something else, so I stopped.")
    }

    func stop() {
        let working = busy
        quieten()
        engine.event("stop")
        if !working, phase == .working { leave() }
    }

    /// Whether to say things aloud. In a call others would hear it.
    private var speaks: Bool { caller == nil && aloud && Room.isAudible && !Room.isInCall }

    /// Wipes the drawings. The engine tells Claude, who cannot see it.
    func wipe() {
        guard !ink.isEmpty else { return }
        ink.wipe()
        engine.event("wiped")
        if phase == .idle { watch.mode = .off }
    }

    /// Escape wipes the drawings, so it counts for as long as there are any.
    private var quiet: Watch.Mode { ink.isEmpty ? .off : .escape }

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
            guard let means else { return }
            let new = brain.session(with: means) { [unowned self] in
                link = .signedOut
                if phase != .idle { setUp() }
            }
            new.onLine = { [unowned self] in engine.line($0) }
            new.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
            session = new
            var args = c.args ?? []
            // The model chosen in Setup or the menu, or the one Claude Code is set to in its own
            // settings. Without either, the engine's built-in model stays.
            if let model = claudeModelInUse, let at = args.firstIndex(of: "--model"), at + 1 < args.count {
                args[at + 1] = model
            }
            var env = c.env ?? [:]
            // Claude Code turns thinking off when its budget is zero.
            if quick { env["MAX_THINKING_TOKENS"] = "0" }
            new.start(arguments: args, environment: env)
        case "kill":
            session?.stop()
        case "ready":
            link = .ready
            hide = c.hide
        case "offline":
            link = .offline(c.why ?? "")
            if phase == .working { end("Claude Code does not start. See Setup in the menu.", .sorry) }
        case "signin":
            link = .signedOut
            if caller != nil { end("Claude Code on your Mac is signed out. Open Fastdive’s Setup there.", .sorry) }
            onSetup?()
        case "begin":
            ink.wipe(points: true)
            watch.mode = c.show == true ? .escape : .takeover
        case "enough":
            // If nothing was started, there may still be a guess when the person goes on.
            guessed = c.held == true
            voice.pause = Voice.shorter
        case "mood":
            mood = Self.moods[c.mood ?? ""] ?? .calm
        case "say":
            (words, hinting) = (shown(c.text ?? ""), false)
        case "speak":
            if let caller {
                caller.says(c.text ?? "")
                break
            }
            guard speaks, let text = c.text else { break }
            // It does not talk over somebody.
            if voice.live, !mouth.busy, !Room.isShared {
                mouth.say(text)
                mouth.held = true
            } else {
                mouth.say(text)
            }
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
            caller?.asks(c.title ?? "", c.detail ?? "", grave: c.grave ?? false)
        case "draw":
            (drawn, begun) = (true, true)
            words = ""
            watch.mode = .escape
            ink.add(c, on: eyes.display)
        case "wipe":
            ink.wipe(points: c.points ?? false)
        case "lesson":
            watch.mode = .lesson
        case "halt":
            hands.halt()
            question = nil
            ink.stop()
        case "stopped":
            ink.stop()
            if busy { end("Stopped.", .calm) }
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
        (acting, begun) = (true, true)
        watch.mode = .takeover
        words = c.label ?? ""
        let app = front, turn = hands.now
        Task {
            watch.moving = true
            let why = await hands.run(c, on: eyes.display, front: app, turn: turn)
            watch.moving = false
            engine.event("step", ["n": c.n ?? 0, "ok": why == nil, "why": why ?? ""])
        }
    }

    /// Claude's words in the letters that the person uses.
    func shown(_ text: String) -> String { Talk.shown(text, to: asked.text) }

    /// Shows the last words, and is ready for more once they are said.
    private func end(_ text: String, _ mood: Face.Mood) {
        busy = false
        question = nil
        self.mood = mood
        (words, hinting) = (shown(text), false)
        if caller != nil {
            // Nobody at the Mac asked, so nobody there will answer.
            watch.mode = quiet
            talking = .distantPast
            fade(after: 1.5)
            return release(text.isEmpty ? "Done." : text)
        }
        guard mouth.busy else { return settle(text) }
        // The person can go on with their work while it speaks. Escape makes it quiet.
        watch.mode = .escape
        closing = { [unowned self] in settle(text, heard: !mouth.narrator.missed) }
    }

    private func finish() {
        let rest = closing
        closing = nil
        rest?()
    }

    /// Waits for an answer to a question, or leaves after there was time to read the words. When
    /// others can be heard too, or it has to be called by its name, an answer needs the name.
    private func settle(_ text: String, heard: Bool = false) {
        watch.mode = quiet
        if mood == .happy, text.hasSuffix("?"), Voice.allowed, !formal, !Room.isShared {
            attend()
            return wait(for: text)
        }
        let reading = min(max(1.4, Double(text.count) * 0.065 + 1.2), 24)
        // The words come when the pen is done.
        let time = (heard ? 1.6 : reading) + ink.left
        // After "stop" the two are not talking any more.
        talking = mood == .calm ? .distantPast : Date() + max(time, 10)
        fade(after: time)
    }

    private func fade(after seconds: Double) {
        fading?.cancel()
        fading = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if phase == .idle { words = "" } else { leave() }
        }
    }

    /// Ten quiet minutes end the session. That frees its memory, and it forgets.
    private func rest() {
        dozing?.cancel()
        dozing = Task {
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { engine.event("rest") }
        }
    }

}
