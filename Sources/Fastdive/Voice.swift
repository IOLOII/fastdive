import AVFoundation
import FastdiveKit
import Observation
import Speech

/// Turns speech into text on this Mac. The sound goes nowhere else, and nothing of it is kept.
///
/// The ear can stay open all day. The recognizer runs only while somebody speaks, one
/// utterance at a time.
///
/// macOS 15 port: uses SFSpeechRecognizer with requiresOnDeviceRecognition instead of the
/// macOS 26 SpeechAnalyzer / SpeechTranscriber APIs. On-device recognition keeps the same
/// privacy guarantee, at the cost of slower partial results and fewer on-device locales.
@MainActor
@Observable
final class Voice {
    /// The microphone is open.
    private(set) var open = false
    /// Somebody speaks right now, or was asked to.
    private(set) var live = false
    /// How loud the person speaks, from 0 to 1.
    private(set) var level = 0.0
    /// What is in the way, in words for the person.
    private(set) var problem: String?

    /// When the utterance began, which `onWords` and `onEnd` are about, and its last sound of a voice.
    @ObservationIgnored private(set) var began = Date()
    @ObservationIgnored private(set) var sounded = Date()
    /// The shortcut is held down, so a pause is not the end.
    @ObservationIgnored var held = false
    /// A silence of this many seconds is the end of an utterance.
    @ObservationIgnored var pause = Voice.short
    static let short = 0.45
    /// For words that need no thought and can do no harm, like "open Safari".
    static let shorter = 0.28
    /// After this many seconds of silence the words are read once more, and after `breath`
    /// seconds they may be all of them.
    private static let hush = 0.08, breath = 0.15
    /// Somebody begins to speak.
    @ObservationIgnored var onStart: (() -> Void)?
    /// It gets quiet, for a moment or for good. Only while `eager`.
    @ObservationIgnored var onHush: (() -> Void)?
    /// All words so far. The last ones can still change.
    @ObservationIgnored var onWords: ((String) -> Void)?
    /// The certain words at a short silence, which may be the end already. Only while `eager`.
    @ObservationIgnored var onPause: ((String) -> Void)?
    @ObservationIgnored var eager = false
    /// All words, once the person is quiet. They can be none.
    @ObservationIgnored var onEnd: ((String) -> Void)?
    @ObservationIgnored var onProblem: ((String) -> Void)?

    @ObservationIgnored let echo = Echo()
    @ObservationIgnored private var language: Locale?
    @ObservationIgnored private var format: AVAudioFormat?
    @ObservationIgnored private var preparing = false
    @ObservationIgnored private var names: [String] = []
    @ObservationIgnored private var ear: Ear?
    @ObservationIgnored private var now: Utterance?
    /// The one before it, whose last words are still on their way.
    @ObservationIgnored private var last: Utterance?
    /// The microphones that gave nothing since the last good one.
    @ObservationIgnored private var dead: [String] = []
    @ObservationIgnored private var using: String?
    @ObservationIgnored private var again: Task<Void, Never>?
    /// The sound comes from a call, and not from a microphone.
    @ObservationIgnored private let phone: Bool

    init(phone: Bool = false) {
        self.phone = phone
        if phone { return }
        for change in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: change, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.choose() }
            }
        }
    }

    static var allowed: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// Shows the system's question for the microphone and speech recognition, or the
    /// page of Settings where the answer can change.
    static func askToListen() {
        Task {
            async let mic = AVCaptureDevice.requestAccess(for: .audio)
            async let speech = speechAuthorization()
            let answers = await (mic, speech)
            if !answers.0 || !answers.1 { Rights.open("Privacy_Microphone") }
        }
    }

    private static func speechAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// Finds a locale that has an available recognizer, and the format its ear wants.
    func prepare() async {
        guard !preparing else { return }
        preparing = true
        defer { preparing = false }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            language = nil
            format = nil
            return
        }
        let supported = SFSpeechRecognizer.supportedLocales()
        let own = Locale.current
        let candidates = [own, Locale(identifier: "en-US")] + supported.sorted { $0.identifier < $1.identifier }
        for locale in candidates {
            guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { continue }
            language = locale
            format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)
            return
        }
    }

    /// Waits a moment for the setup to finish.
    func warm() async {
        for _ in 0..<30 where format == nil { try? await Task.sleep(for: .milliseconds(50)) }
    }

    // MARK: The ear

    /// Opens the microphone. `names` are words that people say here and dictionaries do not know.
    func start(names: [String]) {
        fdDebug("voice.start open=\(open) format=\(format != nil) language=\(String(describing: language))")
        self.names = names
        guard !open else { return }
        guard let format else {
            Task { await prepare() }
            return report("macOS is still getting its speech model. Try again in a minute.")
        }
        let ear = Ear(format: format, echo: echo)
        ear.onSound = { [weak self] in self?.listen(to: $0) }
        ear.onLevel = { [weak self] in self?.hear($0, $1) }
        ear.onDead = { [weak self] in self?.next() }
        self.ear = ear
        problem = nil
        open = true
        choose()
    }

    func stop() {
        fdDebug("voice.stop open=\(open)")
        drop()
        again?.cancel()
        ear?.close()
        ear = nil
        using = nil
        problem = nil
        open = false
    }

    /// The samples per second that the recognizer wants.
    var rate: Int { Int(format?.sampleRate ?? 16_000) }

    /// More sound of the call.
    func feed(_ sound: Data) { ear?.feed(sound) }

    /// Takes the best microphone, unless it is in use already.
    func choose() {
        guard open, !phone else { return }
        dead = []
        guard let best = Microphone.order.first else { return next() }
        if best.uniqueID != using { use(best) }
    }

    /// This one gives nothing, so it's the turn of another.
    private func next() {
        // A caller who says nothing can be perfectly quiet.
        guard open, !phone else { return }
        if let using { dead.append(using) }
        using = nil
        if let other = Microphone.order.first(where: { !dead.contains($0.uniqueID) }) { return use(other) }
        report("No microphone gives any sound. Choose one in the menu.")
        again?.cancel()
        again = Task {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { choose() }
        }
    }

    private func use(_ device: AVCaptureDevice) {
        using = device.uniqueID
        ear?.open(device)
    }

    private func report(_ what: String) {
        fdDebug("voice.report \(what)")
        problem = what
        onProblem?(what)
    }

    // MARK: An utterance

    /// Listens from now on, without waiting for a voice. After `patience` seconds of silence
    /// nobody answers.
    func begin(patience: Double = 7) {
        drop()
        asked = patience
        ear?.begin()
    }

    /// The person says that this is the end.
    func finish() {
        guard let u = now else { return }
        fdDebug("voice.finish text=\"\(u.text)\"")
        (now, last) = (nil, u)
        (live, level) = (false, 0)
        ear?.end()
        Task {
            await u.settle()
            if !u.dropped { onEnd?(u.text) }
        }
    }

    /// Forgets what is being said.
    func drop() {
        asked = nil
        ear?.end()
        now?.drop()
        last?.drop()
        (now, last) = (nil, nil)
        (live, level) = (false, 0)
    }

    @ObservationIgnored private var asked: Double?

    private func listen(to sound: AsyncStream<AVAudioPCMBuffer>) {
        fdDebug("voice.listen open=\(open) language=\(String(describing: language)) asked=\(String(describing: asked))")
        guard open, let language else { return }
        now?.drop()
        let u = Utterance(locale: language, sound, names: names, patience: asked)
        let invited = asked != nil
        asked = nil
        u.onWords = { [weak self, unowned u] in
            guard let self, self.now === u else { return }
            self.onWords?($0)
        }
        u.onProblem = { [weak self] in self?.report($0) }
        now = u
        (began, sounded) = (Date(), Date())
        live = true
        if !invited { onStart?() }
        Task {
            while now === u {
                try? await Task.sleep(for: .milliseconds(15))
                guard now === u, !held else { continue }
                if u.over(after: pause) {
                    finish()
                } else if eager, u.pauses(for: Self.hush) {
                    onHush?()
                    readAgain(u)
                }
            }
        }
    }

    /// On macOS 15 there is no second fast recognizer to read the whole utterance again;
    /// the current partial transcription is already the best guess at a short silence.
    private func readAgain(_ u: Utterance) {
        guard !u.text.isEmpty else { return }
        onPause?(u.text)
    }

    private func hear(_ level: Double, _ loud: Bool) {
        if loud, problem != nil { problem = nil }
        guard let now else { return }
        self.level = level
        if loud {
            now.voiced()
            sounded = Date()
        }
    }
}

/// One stretch of speech, from the first sound to a pause.
@MainActor
private final class Utterance {
    private(set) var text = ""
    private(set) var dropped = false
    var onWords: ((String) -> Void)?
    var onProblem: ((String) -> Void)?

    private let recognizer: SFSpeechRecognizer
    private let request: SFSpeechAudioBufferRecognitionRequest
    private var task: SFSpeechRecognitionTask?
    private var feeding: Task<Void, Never>?
    private var finished = false
    /// The person was asked to speak, so silence at the start is an end for this long.
    private let patience: Double?
    private let start = Date()
    private var spoke = false
    private var sounded = Date()
    private var changed = Date()
    /// The last sound before the silence in which the words were read again, and those words.
    private var pause: (after: Date, words: String?)?

    init(locale: Locale, _ sound: AsyncStream<AVAudioPCMBuffer>, names: [String], patience: Double?) {
        self.patience = patience
        spoke = patience == nil
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            self.recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
            request = SFSpeechAudioBufferRecognitionRequest()
            onProblem?("No speech recognizer for this language. Try English or another macOS dictation language.")
            finished = true
            return
        }
        fdDebug("utterance init patience=\(String(describing: patience)) available=\(recognizer.isAvailable)")
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = names
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, !self.dropped else { return }
                if let result {
                    let said = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    fdDebug("utterance result \"\(said)\" final=\(result.isFinal)")
                    if said != self.text {
                        self.text = said
                        self.changed = Date()
                        if !said.isEmpty { self.onWords?(said) }
                    }
                    if result.isFinal { self.finished = true }
                }
                if let error {
                    fdDebug("utterance error \(error.localizedDescription)")
                    self.finished = true
                    NSLog("Fastdive could not listen: %@", error.localizedDescription)
                    self.onProblem?("Speech recognition failed: \(error.localizedDescription)")
                }
            }
        }
        feeding = Task { [request] in
            for await buffer in sound {
                if Task.isCancelled { break }
                request.append(buffer)
            }
            request.endAudio()
        }
    }

    func voiced() {
        spoke = true
        sounded = Date()
    }

    /// Whether the person is done. The recognizer writes its last words only when it is told
    /// that the sound has ended, so no words yet does not mean that nothing was said.
    func over(after pause: Double) -> Bool {
        guard spoke else { return Date().timeIntervalSince(start) > patience ?? 0 }
        // Give the on-device recognizer a moment to produce its first partial words.
        if Date().timeIntervalSince(start) < 0.6 { return false }
        if Date().timeIntervalSince(sounded) > pause { return true }
        // Only the room still makes a noise.
        return !text.isEmpty && Date().timeIntervalSince(changed) > 2.5
    }

    /// Whether a short silence begins, once for each.
    func pauses(for hush: Double) -> Bool {
        guard spoke, pause?.after != sounded, Date().timeIntervalSince(sounded) > hush else { return false }
        pause = (sounded, nil)
        return true
    }

    /// Keeps the words of the second reading, unless the person has gone on.
    func agrees(on words: String) -> Bool {
        guard pause?.after == sounded, !words.isEmpty else { return false }
        pause?.words = words
        return true
    }

    /// All words, when they are certain already.
    var sure: String? { pause?.after == sounded ? pause?.words : nil }

    /// Waits for the last words.
    func settle() async {
        request.endAudio()
        let deadline = Date().addingTimeInterval(1.0)
        while !finished, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    func drop() {
        dropped = true
        feeding?.cancel()
        task?.cancel()
        task = nil
    }
}
