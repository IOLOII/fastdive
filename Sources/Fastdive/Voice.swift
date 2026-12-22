import AVFoundation
import FastdiveKit
import Observation
import Speech

/// Turns speech into text on this Mac. The sound goes nowhere else.
@MainActor
@Observable
final class Voice {
    private(set) var on = false
    /// How loud the person speaks, from 0 to 1.
    private(set) var level = 0.0
    /// What was said so far. The end of it can still change.
    @ObservationIgnored private(set) var text = ""
    /// When the person last made a sound, and when the words last changed.
    @ObservationIgnored private(set) var sounded = Date()
    @ObservationIgnored private(set) var changed = Date()

    @ObservationIgnored private var language: Locale?
    @ObservationIgnored private var format: AVAudioFormat?
    @ObservationIgnored private var ear: Ear?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var reading: Task<Void, Never>?

    static var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Shows the question of macOS, or the page of Settings where the answer can change.
    static func askToListen() {
        Task {
            if !(await AVCaptureDevice.requestAccess(for: .audio)) { Rights.open("Privacy_Microphone") }
        }
    }

    /// Finds the person's language, and gets its speech model from Apple when it is not here yet.
    func prepare() async {
        guard format == nil else { return }
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) ?? Locale(identifier: "en_US")
        let module = Self.transcriber(locale)
        do {
            try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
            language = locale
        } catch {
            NSLog("Fastdive has no speech model: %@", error.localizedDescription)
        }
    }

    /// Waits a moment for a model that is on this Mac already. One that must come from Apple takes longer.
    func warm() async {
        for _ in 0..<30 where format == nil { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Starts to listen. `names` are words that people say here and dictionaries do not know.
    /// The answer is nil, or what is in the way.
    func start(names: [String], heard: @escaping (String) -> Void) -> String? {
        guard !on else { return nil }
        guard let language, let format else {
            Task { await prepare() }
            return "macOS is still getting its speech model. Try again in a minute."
        }
        (text, sounded, changed) = ("", Date(), Date())
        let ear = Ear(format: format) { [weak self] level, loud in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.ear != nil else { return }
                    self.level = level
                    if loud { self.sounded = Date() }
                }
            }
        }
        // The ear opens first, so that no word is lost while the recognizer wakes up.
        do { try ear.open() } catch { return "The microphone does not answer." }
        self.ear = ear
        on = true

        let transcriber = Self.transcriber(language)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        self.analyzer = analyzer
        reading = Task {
            let context = AnalysisContext()
            context.contextualStrings[.general] = names
            var settled = ""
            do {
                try await analyzer.setContext(context)
                try await analyzer.start(inputSequence: ear.sound)
                for try await result in transcriber.results {
                    guard self.analyzer === analyzer else { return }
                    let piece = String(result.text.characters)
                    text = (settled + piece).trimmingCharacters(in: .whitespaces)
                    if result.isFinal { settled += piece }
                    changed = Date()
                    if on, !text.isEmpty { heard(text) }
                }
            } catch {
                NSLog("Fastdive could not listen: %@", error.localizedDescription)
            }
        }
        return nil
    }

    /// Stops listening, and gives the words once the last ones are settled.
    func finish() async -> String {
        close()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await reading?.value
        analyzer = nil
        return text
    }

    func cancel() {
        close()
        guard let analyzer else { return }
        self.analyzer = nil
        Task { await analyzer.cancelAndFinishNow() }
    }

    private func close() {
        ear?.close()
        ear = nil
        level = 0
        on = false
    }

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }
}

/// The microphone, in the format that the recognizer wants. Its sound arrives on a thread of its own.
private final class Ear: @unchecked Sendable {
    let sound: AsyncStream<AnalyzerInput>
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private let hear: (Double, Bool) -> Void
    private let audio = AVAudioEngine()
    private var converter: AVAudioConverter?
    /// The noise of the room, in decibels.
    private var room: Float = -45

    init(format: AVAudioFormat, hear: @escaping (Double, Bool) -> Void) {
        (sound, feed) = AsyncStream.makeStream()
        self.format = format
        self.hear = hear
    }

    func open() throws {
        let input = audio.inputNode
        let natural = input.outputFormat(forBus: 0)
        guard natural.sampleRate > 0, natural.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        input.installTap(onBus: 0, bufferSize: 1024, format: natural) { [self] buffer, _ in take(buffer) }
        try audio.start()
    }

    func close() {
        audio.inputNode.removeTap(onBus: 0)
        audio.stop()
        feed.finish()
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let loudness = 10 * log10(sum / Float(buffer.frameLength) + 1e-9)
        // The room's noise is learned fast when it falls, and slowly when it rises.
        let seconds = Float(Double(buffer.frameLength) / buffer.format.sampleRate)
        room = max(loudness < room ? loudness : room + 3 * seconds, -70)
        hear(Double(min(max((loudness - room - 6) / 30, 0), 1)), loudness > room + 10)

        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: format) }
        let size = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        if out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
    }

}
