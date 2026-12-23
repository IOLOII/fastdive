import AVFoundation
import FastdiveKit
import Observation

/// Speaks Fastdive's answers with the voice that the person chose.
///
/// It plays the sound itself. So it knows at every moment how loud it is, how far it has come
/// and when it is really quiet, and `Echo` can tell it from the person.
@MainActor
@Observable
final class Mouth {
    /// The one that speaks at this Mac, and not into a call.
    private(set) static weak var here: Mouth?

    /// How loud it speaks right now, from 0 to 1.
    private(set) var level = 0.0
    /// It has words left to say, also while it holds its breath.
    private(set) var busy = false
    /// All of its words are said.
    @ObservationIgnored var onQuiet: (() -> Void)?

    @ObservationIgnored let throat: Throat
    @ObservationIgnored let narrator: Narrator
    @ObservationIgnored private let echo: Echo
    @ObservationIgnored private var getting: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// With `phone`, the sound goes there and not to the speakers.
    init(_ echo: Echo, phone: (@Sendable (Data) -> Void)? = nil) {
        self.echo = echo
        let throat = Throat(echo, phone: phone)
        self.throat = throat
        narrator = Narrator(ahead: { throat.ahead(of: $0) }, sound: { throat.add($1, to: $0) })
        if phone == nil { Self.here = self }
    }

    /// Takes the voice that the person chose, and wakes it.
    func prepare() {
        getting = Task { [getting] in
            await getting?.value
            narrator.voice = await Tongue.chosen.speaker()
        }
    }

    /// Waits for the voice that `prepare` takes.
    func ready() async { await getting?.value }

    /// Opens the speakers and wakes the voice, because there may be something to say soon.
    func open() {
        throat.open()
        narrator.warm()
    }

    func say(_ text: String) {
        let text = text.aloud
        if !busy { throat.clear() }
        busy = true
        throat.open()
        narrator.say(text, throat.add(text))
        if watching == nil { watching = Task { await watch() } }
    }

    /// Holds its breath, because somebody else speaks, or goes on.
    var held: Bool {
        get { throat.held }
        set { throat.held = newValue }
    }

    /// Forgets the rest of its words.
    func hush() {
        narrator.stop()
        throat.held = true
        watching?.cancel()
        watching = nil
        (busy, level) = (false, 0)
    }

    /// How many seconds of sound it still has to say, as far as it knows.
    var left: Double { throat.left }

    /// When its last sound reached the microphone.
    var quiet: Date { Date() + throat.end + echo.late - CACurrentMediaTime() }

    /// The words that it said since then, in the letters of `heard` if the recognizer wrote some.
    func said(since: Date, like heard: String = "") -> String {
        let words = throat.words(last: quiet.timeIntervalSince(since))
        guard heard.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value < 0x250 }) else { return words }
        return Talk.shown(words, to: heard).applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? ""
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
}

/// Plays sentences. The Mac asks it for sound on a thread of its own.
final class Throat: @unchecked Sendable {
    static let format = AVAudioFormat(standardFormatWithSampleRate: Narrator.rate, channels: 1)!
    private struct Sentence {
        let text: String
        var sound: [Float] = []
        /// All of its sound is here.
        var whole = false
        /// How many samples it will have. Until they are all here, a guess at 15 letters a second.
        var size: Int { whole ? sound.count : max(sound.count, text.count * 1600) }
    }

    private let echo: Echo
    private let lock = NSLock()
    private var sentences: [Sentence] = []
    /// The next sample to play.
    private var place = (sentence: 0, sample: 0)
    /// It ran out of sound in the middle of a sentence, or has not begun with it.
    private var dry = true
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

    /// More sound of a sentence. An empty piece is the end of it.
    func add(_ piece: [Float], to n: Int) {
        lock.withLock {
            guard sentences.indices.contains(n) else { return }
            if piece.isEmpty { sentences[n].whole = true } else { sentences[n].sound += piece }
        }
    }

    /// The seconds of sound that are here and come before a sentence.
    func ahead(of n: Int) -> Double {
        lock.withLock {
            let before = sentences.prefix(n).dropFirst(place.sentence)
            return Double(before.reduce(0) { $0 + $1.sound.count } - (before.isEmpty ? 0 : place.sample)) / Self.format.sampleRate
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
                    let (all, text) = (Double(sentences[n].size), sentences[n].text)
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
                while place.sentence < sentences.count, sentences[place.sentence].whole, place.sample >= sentences[place.sentence].sound.count {
                    (place, dry) = ((place.sentence + 1, 0), true)
                }
                let here = place.sentence < sentences.count ? sentences[place.sentence].sound.count - place.sample : 0
                // A little sound in store, so that the pieces join up when they come by wire.
                if dry, here >= 1200 || place.sentence < sentences.count && sentences[place.sentence].whole { (dry, breath) = (false, min(breath, 0.02)) }
                if here == 0 { dry = true }
                guard breath > 0.01, here > 0, !dry else {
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
