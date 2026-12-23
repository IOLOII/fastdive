import AVFoundation
import NaturalLanguage
import Observation

/// The Mac's own voice, which costs nothing and stays on the Mac.
///
/// macOS shows an app only some of its voices. Those of Siri are missing, and the good ones among
/// the rest have to be downloaded first.
@MainActor
@Observable
public final class MacSpeaker: Speaker {
    /// Where one downloads better voices: System Settings, Accessibility, Read & Speak.
    /// https://support.apple.com/guide/mac-help/mchlp2290/mac
    public static let settings = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?TextToSpeech")!

    /// The voices on this Mac, the best ones first.
    private(set) var voices: [AVSpeechSynthesisVoice] = []
    /// The one that the person picked. It is for its own language only.
    @ObservationIgnored public var pick = ""

    private struct Line {
        let id: Int
        let text: String
        let voice: AVSpeechSynthesisVoice?
        /// The silence before it, in samples.
        let pause: Int
        let sound: ([Float]) -> Void
        let end: (Trouble?) -> Void
    }

    @ObservationIgnored private let maker = AVSpeechSynthesizer()
    /// Sentences whose sound is still to be made, and the one that is being made. macOS loses some
    /// of them when it gets two at a time.
    @ObservationIgnored private var lines: [Line] = []
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var before = ""
    @ObservationIgnored private var used = Date.distantPast

    public init() {
        look()
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func look() {
        voices = AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, Self.grade($0.identifier)) > ($1.quality.rawValue, Self.grade($1.identifier)) }
    }

    // MARK: Speaking

    /// The first words of a voice take up to half a second. So it says something in time that
    /// nobody hears, again after a while without words.
    public func warm() {
        guard lines.isEmpty, used.timeIntervalSinceNow < -60 else { return }
        for language in Self.languages { add(Line(id: 0, text: "OK", voice: voice(in: language), pause: 0, sound: { _ in }, end: { _ in })) }
    }

    public func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        count += 1
        let id = count
        // Every sentence ends with a fifth of a second of silence. People take twice that.
        let pause = !first && before.last.map { ".!?…।".contains($0) } == true ? Int(Narrator.rate * 0.2) : 0
        before = text
        add(Line(id: id, text: text, voice: voice(for: text), pause: pause, sound: sound, end: end))
        return { [weak self] in
            guard let self, let i = lines.firstIndex(where: { $0.id == id }) else { return }
            lines.remove(at: i)
            if i == 0 {
                maker.stopSpeaking(at: .immediate)
                make()
            }
        }
    }

    private func add(_ line: Line) {
        lines.append(line)
        if lines.count == 1 { make() }
    }

    private func make() {
        guard let line = lines.first else { return }
        used = Date()
        let utterance = AVSpeechUtterance(string: line.text)
        utterance.voice = line.voice
        utterance.rate = line.voice.map(Self.pace) ?? AVSpeechUtteranceDefaultSpeechRate
        let tape = Tape()
        maker.write(utterance) { [weak self] part in
            // It comes on the main thread, which Swift does not know.
            nonisolated(unsafe) let part = part as? AVAudioPCMBuffer
            MainActor.assumeIsolated {
                guard let self, let part, self.lines.first?.id == line.id else { return }
                if part.frameLength > 0 { return line.sound((tape.empty ? [Float](repeating: 0, count: line.pause) : []) + tape.read(part)) }
                // An empty part is the end.
                self.lines.removeFirst()
                self.make()
                line.end(nil)
            }
        }
    }

    // MARK: Voices

    /// How good a basic voice is. The smallest ones and those of old Macs sound like robots.
    static func grade(_ id: String) -> Int { id.contains(".super-compact.") ? 1 : id.hasPrefix("com.apple.voice.") ? 2 : 0 }

    /// The basic voices hurry, with 200 words a minute and more. The next pace that macOS has below
    /// that is a tenth slower. The Indian one takes its time already.
    static func pace(_ voice: AVSpeechSynthesisVoice) -> Float {
        voice.quality == .default && voice.language != "en-IN" ? 0.44 : AVSpeechUtteranceDefaultSpeechRate
    }

    /// The best voice on this Mac for these words.
    func voice(for text: String) -> AVSpeechSynthesisVoice? {
        // Hindi in the letters of English sounds right only from somebody who lives in India.
        voice(in: Self.language(of: text), region: Talk.isHindi(text) ? "IN" : nil)
    }

    private func voice(in language: String, region: String? = nil) -> AVSpeechSynthesisVoice? {
        let fits = voices.filter { $0.language.hasPrefix(language) && $0.language.hasSuffix(region ?? "") }
        if let own = fits.first(where: { $0.identifier == pick }) { return own }
        let region = region ?? Locale.current.region?.identifier ?? ""
        let usual = AVSpeechSynthesisVoice(language: "\(language)-\(region)") ?? AVSpeechSynthesisVoice(language: language)
        func rank(_ v: AVSpeechSynthesisVoice) -> (Int, Int) { (v.quality.rawValue, v == usual ? 2 : v.language == usual?.language ? 1 : 0) }
        return fits.max { rank($0) < rank($1) } ?? usual
    }

    /// Whether the person's own language has only basic voices here. Better ones are free.
    public var isBasic: Bool { voice(in: Self.languages[0])?.quality == .default }

    /// The voices for the person's languages, as their identifier and name.
    public var choices: [(id: String, name: String)] {
        var seen = Set<String>()
        return voices.filter { voice in
            voice.quality != .default || Self.grade(voice.identifier) > 0
        }.filter { voice in
            Self.languages.contains(Self.base(voice.language))
        }.compactMap { voice in
            let place = Locale.current.localizedString(forRegionCode: String(voice.language.suffix(2))) ?? voice.language
            let better = voice.quality != .default && !voice.name.contains("(") ? ", better" : ""
            // The small version of a voice has the same name as the good one.
            return seen.insert(voice.name + voice.language).inserted ? (voice.identifier, "\(voice.name)\(better), \(place)") : nil
        }
    }

    private static func base(_ code: String) -> String { String(code.prefix { $0 != "-" && $0 != "_" }) }

    /// Those that the person uses, and English.
    private static var languages: [String] {
        (Locale.preferredLanguages.map(base) + ["en"]).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The language of a text, such as "en". Many languages share the letters of English, so
    /// there it only chooses among those that the person uses.
    static func language(of text: String) -> String {
        let reader = NLLanguageRecognizer()
        if text.unicodeScalars.allSatisfy({ $0.value < 0x300 || (0x2000..<0x2100).contains($0.value) }) {
            reader.languageConstraints = languages.map { NLLanguage($0) }
        }
        reader.processString(text)
        return reader.dominantLanguage.map { base($0.rawValue) } ?? "en"
    }
}

/// Turns the sound of the Mac's voices, which have rates of their own, into the one of the mouth.
final class Tape {
    private static let format = AVAudioFormat(standardFormatWithSampleRate: Narrator.rate, channels: 1)!
    private var converter: AVAudioConverter?
    var empty: Bool { converter == nil }

    func read(_ part: AVAudioPCMBuffer) -> [Float] {
        if converter == nil { converter = AVAudioConverter(from: part.format, to: Self.format) }
        let room = AVAudioFrameCount(Double(part.frameLength) * Self.format.sampleRate / part.format.sampleRate) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: room) else { return [] }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            defer { given = true }
            status.pointee = given ? .noDataNow : .haveData
            return given ? nil : part
        }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}
