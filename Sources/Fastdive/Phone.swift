import AppKit
import FastdiveKit
import IOKit.pwr_mgt
import Observation

/// The person's own phone line at Chert. What they text to it or say in a call, Fastdive does on
/// this Mac, and the answer goes back the same way.
@MainActor
@Observable
final class Phone: Caller {
    enum State: Equatable { case off, checking, on, wrong(String) }

    private(set) var state = State.off
    /// The helper for calls, which has a setup of its own.
    let calls = Calls()

    private(set) var project = UserDefaults.standard.string(forKey: "line.project") ?? ""
    /// The person's own number. Texts from any other are not for Fastdive.
    private(set) var phone = UserDefaults.standard.string(forKey: "line.phone") ?? ""
    /// What the menu switches.
    var wanted = UserDefaults.standard.bool(forKey: "line") {
        didSet {
            UserDefaults.standard.set(wanted, forKey: "line")
            if wanted { start() } else { stop() }
        }
    }
    var ready: Bool { !project.isEmpty && !phone.isEmpty }

    private struct Job { let text: String, call: Call? }

    @ObservationIgnored private let dive: Dive
    @ObservationIgnored private var chert: Chert?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The line at Chert, once it is known.
    @ObservationIgnored private var line: String?
    /// The texts that were read already.
    @ObservationIgnored private var done = UserDefaults.standard.stringArray(forKey: "line.done") ?? []
    @ObservationIgnored private var jobs: [Job] = []
    /// Seconds that the first job has waited for somebody at the Mac.
    @ObservationIgnored private var waited = 0
    @ObservationIgnored private var turn: Task<Void, Never>?
    @ObservationIgnored private var talked = Date.distantPast
    /// The text that it works on, and how many answers that has had.
    @ObservationIgnored private var now = (id: "", answers: 0)
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var call: Call?
    /// Another server on this Mac, for tests.
    @ObservationIgnored private let base = ProcessInfo.processInfo.environment["FASTDIVE_CHERT"].flatMap { URL(string: $0) } ?? Chert.home

    init(_ dive: Dive) {
        self.dive = dive
        dive.onFree = { [weak self] in self?.next() }
        calls.onCall = { [weak self] in self?.answer($0) }
        calls.onReady = { [weak self] in if self?.reading != nil { self?.calls.start() } }
    }

    func open() { if wanted, ready { start() } }

    /// Keeps what the person typed when it works. The answer is what is wrong, or nil.
    func connect(project: String, key: String, phone: String) async -> String? {
        let (project, key) = (project.trimmingCharacters(in: .whitespacesAndNewlines), key.trimmingCharacters(in: .whitespacesAndNewlines))
        guard Chert.fits(project: project, key: key) else { return "Copy the project ID and a key that starts with ftk_ from Chert’s Developer page." }
        guard let phone = Chert.number(phone) else { return "Write your number with its country code, such as +1 415 555 0132." }
        let trial = Chert(project: project, key: key, base: base)
        defer { trial.close() }
        switch await trial.line() {
        case .failure(let trouble): return trouble.words
        case .success(nil): return "This project has no line yet. Get one at Chert first."
        case .success: break
        }
        guard Keychain.own.save(key, as: "chert") else { return "The keychain of this Mac did not take the key." }
        (self.project, self.phone) = (project, phone)
        UserDefaults.standard.set(project, forKey: "line.project")
        UserDefaults.standard.set(phone, forKey: "line.phone")
        wanted = true
        return nil
    }

    func forget() {
        wanted = false
        Keychain.own.remove("chert")
        (project, phone) = ("", "")
        for name in ["line.project", "line.phone", "line.done"] { UserDefaults.standard.removeObject(forKey: name) }
    }

    // MARK: Texts

    private func start() {
        stop()
        guard ready else { return }
        state = .checking
        reading = Task {
            let test = base != Chert.home ? "ftk_test" : nil
            guard let key = await Task.detached(operation: { test ?? Keychain.own.read("chert") }).value, !Task.isCancelled else {
                if !Task.isCancelled { state = .wrong("The key is not in the keychain any more.") }
                return
            }
            let chert = Chert(project: project, key: key, base: base)
            self.chert = chert
            if case .success(let found) = await chert.line() { line = found }
            // Nobody can text a Mac that sleeps.
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Fastdive waits for a call or a text")
            calls.start()
            while !Task.isCancelled { await read(chert) }
        }
    }

    private func stop() {
        reading?.cancel()
        reading = nil
        chert?.close()
        chert = nil
        jobs = []
        turn?.cancel()
        waited = 0
        if dive.caller != nil { dive.stop() }
        call?.close()
        calls.stop()
        awake.map(ProcessInfo.processInfo.endActivity)
        awake = nil
        state = .off
    }

    private func read(_ chert: Chert) async {
        var wait = Date().timeIntervalSince(talked) < 120 ? 1.5 : 3
        let answer = await chert.texts()
        guard !Task.isCancelled else { return }
        switch answer {
        case .failure(let trouble):
            wait = max(trouble.wait, trouble.lasts ? 60 : 3)
            state = .wrong(trouble.words)
        case .success(let texts):
            state = .on
            for text in texts where !done.contains(text.id) {
                done = (done + [text.id]).suffix(200)
                UserDefaults.standard.set(done, forKey: "line.done")
                // What came while the Mac was away is old news, and could surprise the person now.
                guard text.from == String(phone.suffix(4)), Date().timeIntervalSince(text.at) < 180 else { continue }
                take(text)
            }
        }
        try? await Task.sleep(for: .seconds(wait))
    }

    private func take(_ text: Chert.Text) {
        let said = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return }
        line = text.line.isEmpty ? line : text.line
        talked = Date()
        now = (text.id, 0)
        ask(said, call: nil)
    }

    /// Texts the person. Each answer has a name of its own, so none can go out twice.
    private func send(_ text: String) {
        guard let chert, let line else { return }
        now.answers += 1
        let id = "fastdive-\(now.id.isEmpty ? UUID().uuidString : now.id)-\(now.answers)"
        talked = Date()
        Task {
            guard let trouble = await chert.send(text, to: phone, on: line, id: id) else { return }
            NSLog("Fastdive could not text: %@", trouble.words)
            // Nobody can answer a question that did not arrive.
            if dive.caller != nil, dive.question != nil { dive.reply(false) }
        }
    }

    // MARK: Requests

    /// What somebody wants, by text or in a call.
    private func ask(_ text: String, call: Call?) {
        let caller: Caller = call ?? self
        if dive.caller != nil {
            if Name.objection(in: text) == .stop { return dive.stop() }
            if let question = dive.question, let yes = Talk.answer(in: text) {
                // A voice can be copied, and others may call this line too. What is hard to undo
                // takes a text from the person's own number.
                if yes, question.grave, let call { return call.says("Reply yes to the text that I sent you.") }
                return dive.reply(yes)
            }
            // Another wish instead of an answer.
            if dive.question != nil { dive.reply(false) }
        } else if Name.objection(in: text) == .stop {
            return caller.ends("Nothing is running.")
        }
        jobs.append(Job(text: text, call: call))
        next()
    }

    private func next() {
        turn?.cancel()
        guard !jobs.isEmpty else { return waited = 0 }
        // People who talk near the Mac must not keep a caller waiting for long.
        guard dive.free || (waited >= 5 && dive.hears) else {
            if waited == 15 {
                let words = "Somebody is using Fastdive at your Mac. You’re next."
                if let call = jobs[0].call, call.open { call.says(words) } else { send(words) }
            }
            turn = Task {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                // What it does for a caller has no such limit.
                if dive.caller == nil { waited += 1 }
                next()
            }
            return
        }
        waited = 0
        let job = jobs.removeFirst()
        let caller: Caller = job.call.flatMap { $0.open ? $0 : nil } ?? self
        if let why = dive.take(job.text, from: caller) {
            caller.ends(why)
            return next()
        }
        limit?.cancel()
        limit = Task {
            // A text about a long job, so that nobody waits for nothing.
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, dive.caller === self, dive.question == nil { send("On it.") }
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled, dive.caller != nil { dive.stop() }
        }
    }

    func says(_ text: String) {}

    func asks(_ question: String, _ detail: String, grave: Bool) {
        send("\(question)\(detail.isEmpty ? "" : "\n\n\(detail)")\n\nReply yes or no.")
    }

    func ends(_ text: String) {
        limit?.cancel()
        send(dive.shown(text))
    }

    // MARK: Calls

    private func answer(_ wire: Wire) {
        // A line has one call at a time, so an older one is over.
        call?.close()
        let call = Call(wire, names: dive.names)
        call.onRequest = { [weak self, unowned call] in self?.ask($0, call: call) }
        call.onAsk = { [weak self] in self?.asks($0, $1, grave: true) }
        call.onMiss = { [weak self] in if let self { send(dive.shown($0)) } }
        call.onStop = { [weak self] in if self?.dive.caller != nil { self?.dive.stop() } }
        call.onClose = { [weak self, unowned call] in
            guard let self else { return }
            // The rest goes by text.
            now = ("", 0)
            dive.pass(from: call, to: self)
            if self.call === call { self.call = nil }
        }
        self.call = call
        dive.expect()
    }
}

/// Keeps and gets the screen on, because nothing can be seen or pressed on one that sleeps.
enum Awake {
    static func wake() async {
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Fastdive has a request" as CFString, kIOPMUserActiveLocal, &id)
        try? await Task.sleep(for: .seconds(1.5))
    }
}
