import AVFoundation
import FastdiveKit
import NaturalLanguage
import Observation

/// Speaks Fastdive's answers, on this Mac.
///
/// It plays the sound itself. So it knows at every moment how loud it is, how far it has come
/// and when it is really quiet, and `Echo` can tell it from the person.
@MainActor
@Observable
final class Mouth {
    /// How loud it speaks right now, from 0 to 1.
    private(set) var level = 0.0
    /// It has words left to say, also while it holds its breath.
    private(set) var busy = false
    /// All of its words are said.
    @ObservationIgnored var onQuiet: (() -> Void)?

    @ObservationIgnored let throat: Throat
    @ObservationIgnored private let echo: Echo
    @ObservationIgnored private let maker = AVSpeechSynthesizer()
    @ObservationIgnored private var voices: [AVSpeechSynthesisVoice] = []
    /// Sentences whose sound is still to be made, with their number in the throat. macOS loses
    /// some of them when it gets two at a time.
    @ObservationIgnored private var waiting: [(text: String, n: Int)] = []
    /// Counts sentences, so that sound which comes too late is known.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var making = false
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// With `phone`, the sound goes there and not to the speakers.
    init(_ echo: Echo, phone: (@Sendable (Data) -> Void)? = nil) {
        self.echo = echo
        throat = Throat(echo, phone: phone)
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    /// Finds the voices and wakes the one that will speak, which takes a moment the first time.
    func prepare() {
        look()
        make("OK", -1)
    }

    private func look() {
        voices = AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
    }

    /// Opens the speakers, because there may be something to say soon.
    func open() { throat.open() }

    func say(_ text: String) {
        if !busy { throat.clear() }
        busy = true
        throat.open()
        waiting.append((text, throat.add(text)))
        if !making { next() }
        if watching == nil { watching = Task { await watch() } }
    }

    private func next() {
        making = false
        if !waiting.isEmpty {
            let (text, n) = waiting.removeFirst()
            make(text, n)
        }
    }

    private func make(_ text: String, _ n: Int) {
        turn += 1
        making = true
        let (turn, utterance) = (turn, AVSpeechUtterance(string: text))
        utterance.voice = voice(for: text)
        maker.write(utterance) { [weak self] part in
            // It comes on the main thread, which Swift does not know.
            nonisolated(unsafe) let part = part as? AVAudioPCMBuffer
            MainActor.assumeIsolated {
                guard let self, let part, self.turn == turn else { return }
                self.throat.add(part, to: n)
                // An empty part is the end.
                if part.frameLength == 0 { self.next() }
            }
        }
    }

    /// Holds its breath, because somebody else speaks, or goes on.
    var held: Bool {
        get { throat.held }
        set { throat.held = newValue }
    }

    /// Forgets the rest of its words.
    func hush() {
        waiting = []
        if making { maker.stopSpeaking(at: .immediate) }
        making = false
        turn += 1
        throat.held = true
        watching?.cancel()
        watching = nil
        (busy, level) = (false, 0)
    }

    /// How many seconds of sound it still has to say, as far as it knows.
    var left: Double { throat.left }

    /// When its last sound reached the microphone.
    var quiet: Date { Date() + throat.end + echo.late - CACurrentMediaTime() }

    /// The words that it said since then, in the letters that the recognizer uses.
    func said(since: Date) -> String {
        throat.words(last: quiet.timeIntervalSince(since)).applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? ""
    }

    /// Follows the sound, for the face and for the end of it.
    private func watch() async {
        var moved = Date()
        while !throat.done, Date().timeIntervalSince(moved) < 4 {
            level = throat.level
            if held || quiet > moved { moved = Date() }
            try? await Task.sleep(for: .milliseconds(33))
            if Task.isCancelled { return }
        }
        // That was all, or no sound comes, for whatever reason.
        hush()
        onQuiet?()
    }

    // MARK: Voices

    /// The best voice on this Mac for these words.
    func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let language = Self.language(of: text)
        // Hindi in the letters of English sounds right only from somebody who lives in India.
        let region = Talk.isHindi(text) ? "IN" : Locale.current.region?.identifier ?? ""
        let usual = AVSpeechSynthesisVoice(language: "\(language)-\(region)") ?? AVSpeechSynthesisVoice(language: language)
        let fits = voices.filter { $0.language.hasPrefix(language) && (region != "IN" || !Talk.isHindi(text) || $0.language.hasSuffix("IN")) }
        func rank(_ v: AVSpeechSynthesisVoice) -> (Int, Int) { (v.quality.rawValue, v == usual ? 2 : v.language == usual?.language ? 1 : 0) }
        return fits.max { rank($0) < rank($1) } ?? usual
    }

    /// The language of a text, such as "en". Many languages share the letters of English, so
    /// there it only chooses among those that the person uses.
    static func language(of text: String) -> String {
        let base = { (code: String) in String(code.prefix { $0 != "-" && $0 != "_" }) }
        let reader = NLLanguageRecognizer()
        if text.unicodeScalars.allSatisfy({ $0.value < 0x300 || (0x2000..<0x2100).contains($0.value) }) {
            reader.languageConstraints = Set(["en"] + Locale.preferredLanguages.map(base)).map { NLLanguage($0) }
        }
        reader.processString(text)
        return reader.dominantLanguage.map { base($0.rawValue) } ?? "en"
    }
}

/// Plays sentences. The Mac asks it for sound on a thread of its own.
final class Throat: @unchecked Sendable {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private struct Sentence {
        let text: String
        var sound: [Float] = []
        var converter: AVAudioConverter?
        /// All of its sound is here.
        var whole = false
    }

    private let echo: Echo
    private let lock = NSLock()
    private var sentences: [Sentence] = []
    /// The next sample to play.
    private var place = (sentence: 0, sample: 0)
    private var holding = false
    /// Goes from 0 to 1 in a few milliseconds, because sound that starts or ends at once clicks.
    private var breath: Float = 0
    private var last = 0.0
    /// How long sound takes from here to the air.
    private var delay = 0.0
    private var loud = 0.0
    private var idle = 0.0

    private let queue = DispatchQueue(label: "co.velofy.fastdive.mouth", qos: .userInteractive)
    // These belong to the queue.
    private var engine: AVAudioEngine?
    private var changes: NSObjectProtocol?
    private let phone: (@Sendable (Data) -> Void)?
    private var clock: DispatchSourceTimer?

    init(_ echo: Echo, phone: (@Sendable (Data) -> Void)? = nil) {
        self.echo = echo
        self.phone = phone
    }

    deinit { clock?.cancel() }

    // MARK: Sentences

    /// Starts over, with nothing to say.
    func clear() {
        lock.withLock {
            sentences = []
            place = (0, 0)
            holding = false
        }
    }

    func add(_ text: String) -> Int {
        lock.withLock {
            sentences.append(Sentence(text: text))
            return sentences.count - 1
        }
    }

    /// More sound of a sentence. An empty part is the end of it.
    func add(_ part: AVAudioPCMBuffer, to n: Int) {
        lock.withLock {
            guard sentences.indices.contains(n) else { return }
            guard part.frameLength > 0 else { return sentences[n].whole = true }
            if sentences[n].converter == nil { sentences[n].converter = AVAudioConverter(from: part.format, to: Self.format) }
            let room = AVAudioFrameCount(Double(part.frameLength) * Self.format.sampleRate / part.format.sampleRate) + 32
            guard let converter = sentences[n].converter, let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: room) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                defer { given = true }
                status.pointee = given ? .noDataNow : .haveData
                return given ? nil : part
            }
            sentences[n].sound += UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))
        }
    }

    var held: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }

    /// Everything was said, and the last of it has left the speakers.
    var done: Bool { lock.withLock { place.sentence == sentences.count && last < CACurrentMediaTime() } }

    /// The seconds of sound that are left to play.
    var left: Double {
        lock.withLock {
            let rest = sentences.dropFirst(place.sentence)
            return rest.allSatisfy(\.whole) ? Double(rest.reduce(0) { $0 + $1.sound.count } - place.sample) / Self.format.sampleRate : .infinity
        }
    }

    /// When its last sound leaves the speakers, by the Mac's clock.
    var end: Double { lock.withLock { last } }
    var level: Double { lock.withLock { loud } }

    /// The words that fill the last seconds of what it has said.
    func words(last seconds: Double) -> String {
        lock.withLock {
            var (left, n, to) = (Int(max(seconds, 0) * Self.format.sampleRate), place.sentence, place.sample)
            var words: [Substring] = []
            while left > 0, n >= 0 {
                if n < sentences.count, to > 0 {
                    let (all, text) = (Double(sentences[n].sound.count), sentences[n].text)
                    let ends = [max(to - left, 0), to].map { Int(Double($0) / all * Double(text.count)) }
                    // The letters of a sentence take about the same time each.
                    words = text.split(separator: " ").filter {
                        let start = text.distance(from: text.startIndex, to: $0.startIndex)
                        return start < ends[1] && start + $0.count >= ends[0]
                    } + words
                    left -= to
                }
                n -= 1
                to = n >= 0 ? sentences[n].sound.count : 0
            }
            return words.joined(separator: " ")
        }
    }

    /// Writes the next sound, which the Mac plays at `time`.
    func fill(_ out: UnsafeMutablePointer<Float>, _ count: Int, at time: Double) {
        let (sounds, time, forgotten) = lock.withLock {
            let time = time + delay
            var sum: Float = 0
            var sounds = false
            for i in 0..<count {
                breath += ((holding ? 0 : 1) - breath) * 0.02
                while place.sentence < sentences.count, sentences[place.sentence].whole, place.sample >= sentences[place.sentence].sound.count { place = (place.sentence + 1, 0) }
                guard breath > 0.01, place.sentence < sentences.count, place.sample < sentences[place.sentence].sound.count else {
                    out[i] = 0
                    continue
                }
                out[i] = sentences[place.sentence].sound[place.sample] * breath
                sum += out[i] * out[i]
                place.sample += 1
                sounds = true
            }
            let seconds = Double(count) / Self.format.sampleRate
            if sounds { last = time + seconds }
            loud = min(max(Double(10 * log10(sum / Float(count) + 1e-6)) + 42, 0) / 30, 1)
            idle = sounds ? 0 : idle + seconds
            return (sounds, time, idle > 20)
        }
        if sounds { echo.plays(out, count, at: time) }
        if forgotten { queue.async { self.close() } }
    }

    // MARK: The speakers

    /// Opens the speakers if they are not. They close by themselves after a while without words.
    func open() {
        queue.async { [self] in
            lock.withLock { idle = 0 }
            if let phone { return call(phone) }
            guard engine == nil else { return }
            let engine = build()
            changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                // The sound goes somewhere else from now on, such as to headphones.
                self?.queue.async {
                    guard let self, self.engine != nil else { return }
                    self.close()
                    self.echo.forget()
                    if !self.done { self.open() }
                }
            }
            do {
                try engine.start()
                self.engine = engine
                lock.withLock { delay = engine.outputNode.presentationLatency }
            } catch {
                NSLog("Fastdive cannot speak: %@", error.localizedDescription)
                clear()
            }
        }
    }

    /// Sends sound into a call, a little ahead of the clock so that there are no gaps.
    private func call(_ phone: @escaping @Sendable (Data) -> Void) {
        guard clock == nil else { return }
        let count = 480, ahead = 0.06
        var next = CACurrentMediaTime()
        let clock = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        clock.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
        clock.setEventHandler { [weak self] in
            guard let self else { return }
            let now = CACurrentMediaTime()
            // The Mac was too busy. What is late stays late, or it would all come at once.
            if next < now - 0.2 { next = now }
            while next < now + ahead {
                var sound = [Float](repeating: 0, count: count)
                fill(&sound, count, at: next)
                phone(sound.map { Int16(max(min($0, 1), -1) * 32767) }.withUnsafeBytes { Data($0) })
                next += Double(count) / Self.format.sampleRate
            }
        }
        self.clock = clock
        clock.resume()
    }

    private func close() {
        clock?.cancel()
        clock = nil
        engine?.stop()
        engine = nil
        changes.map(NotificationCenter.default.removeObserver)
        changes = nil
    }

    func build() -> AVAudioEngine {
        let engine = AVAudioEngine()
        let source = AVAudioSourceNode(format: Self.format) { [unowned self] _, stamp, count, list in
            let time = stamp.pointee.mFlags.contains(.hostTimeValid) ? AVAudioTime.seconds(forHostTime: stamp.pointee.mHostTime) : CACurrentMediaTime()
            let out = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self)
            fill(out, Int(count), at: time)
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: Self.format)
        return engine
    }
}
