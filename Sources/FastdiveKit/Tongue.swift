import Foundation

/// What Fastdive speaks with. The person chooses.
public enum Tongue: String, CaseIterable, Sendable {
    case natural, mac, openai, google, elevenlabs

    public static var chosen: Tongue {
        get { UserDefaults.standard.string(forKey: "voice").flatMap(Tongue.init) ?? .natural }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "voice") }
    }

    public var name: String {
        switch self {
        case .natural: "Natural"
        case .mac: "This Mac"
        case .openai: "OpenAI"
        case .google: "Google"
        case .elevenlabs: "ElevenLabs"
        }
    }

    /// Where its words go, and what that costs.
    public var goes: String {
        switch self {
        case .natural: "Free. An AI voice that runs on this Mac, so what Fastdive says stays here. It speaks English. Your Mac’s own voice says everything else."
        case .mac: "Free. What Fastdive says stays on this Mac."
        case .openai: "An AI voice. What Fastdive says goes to OpenAI, with your own key. You pay OpenAI for what you use. This voice can change a word now and then."
        case .google: "An AI voice. What Fastdive says goes to Google, with your own key. You pay Google for what you use. With a free key, Google may use it, and people there may read it."
        case .elevenlabs: "An AI voice. What Fastdive says goes to ElevenLabs, with your own key. You pay ElevenLabs for what you use. Its free plan doesn’t include these voices."
        }
    }

    /// Where one makes a key.
    public var page: URL? {
        switch self {
        case .natural, .mac: nil
        case .openai: URL(string: "https://platform.openai.com/api-keys")
        case .google: URL(string: "https://aistudio.google.com/apikey")
        case .elevenlabs: URL(string: "https://elevenlabs.io/app/developers/api-keys")
        }
    }

    public var needsKey: Bool { page != nil }

    // MARK: Voices

    /// The voices of a model as their identifier and name. The first one is the default.
    public var voices: [(id: String, name: String)] {
        switch self {
        // Their files are in `Pack.phonon`. The words are from the catalogue of Gradium, who made them.
        case .natural:
            [("en_us_Harper", "Harper, friendly"), ("en_us_Hadley", "Hadley, calm and kind"), ("en_us_Everly", "Everly, soft and relaxed"), ("en_us_Miles", "Miles, lively"),
             ("en_us_Easton", "Easton, crisp"), ("en_gb_Maeve", "Maeve, British, attentive"), ("en_gb_Imogen", "Imogen, British, warm"), ("en_gb_Hugh", "Hugh, British, soft")]
        case .mac: []
        // OpenAI recommends the first two.
        // https://developers.openai.com/api/docs/guides/realtime-conversations#voice-options
        case .openai: ["Marin", "Cedar", "Alloy", "Ash", "Ballad", "Coral", "Echo", "Sage", "Shimmer", "Verse"].map { ($0.lowercased(), $0) }
        // https://aistudio.google.com/docs/speech-generation#prebuilt-voices
        case .google:
            [("Sulafat", "warm"), ("Achird", "friendly"), ("Vindemiatrix", "gentle"), ("Achernar", "soft"), ("Umbriel", "easy-going"), ("Callirrhoe", "easy-going"),
             ("Aoede", "breezy"), ("Zubenelgenubi", "casual"), ("Algieba", "smooth"), ("Despina", "smooth"), ("Gacrux", "mature"), ("Puck", "upbeat"), ("Charon", "informative"), ("Kore", "firm")]
                .map { ($0.0, "\($0.0), \($0.1)") }
        // The voices that ElevenLabs keeps. Its older ones end on December 31, 2026.
        // https://elevenlabs.io/docs/help-center/product/voices/my-voices/what-are-default-voices
        case .elevenlabs:
            [("OZ0L6eISlOejga3XjDFt", "Talia, warm and soft"), ("gOupLcAkjEnguROwi4oS", "Darian, warm and grounded"), ("QtY3JBOUKEB5xzrRfOKc", "Maisie, friendly"),
             ("l7kNoIfnJKPg7779LI2t", "Eddie, natural and helpful"), ("g7LVvkPWALzPxOQbF6OE", "Jade, upbeat and natural"), ("AaOhDHYJ1XLZk74lXhdE", "Caleb, trusted guide"),
             ("FrS6cKLB1wg4WYgPa9GW", "Wyatt, seasoned mentor"), ("6WwXjDDEMyNmFG95zycZ", "Eldrin, British baritone")]
        }
    }

    /// The voice that the person picked, or the default. For the Mac, nothing means the best one.
    public var voice: String {
        get { UserDefaults.standard.string(forKey: "voice.\(rawValue)") ?? voices.first?.id ?? "" }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "voice.\(rawValue)") }
    }

    // MARK: Keys

    /// Whose key this is, when its first letters tell.
    public static func whose(_ key: String) -> Tongue? {
        switch Brain.whose(key) {
        case .openai: .openai
        case .gemini: .google
        case nil where key.hasPrefix("sk_"): .elevenlabs
        default: nil
        }
    }

    /// The keychain entry of a key that is only for the voice.
    public var own: String { "voice.\(rawValue)" }

    /// The entries that can hold a key for it. The ones without "voice" are what the person gave
    /// Fastdive to think with, under the names of `Brain`.
    private var entries: [String] {
        switch self {
        case .natural, .mac: []
        case .openai: [own, "openai"]
        case .google: [own, Brain.gemini.rawValue]
        case .elevenlabs: [own]
        }
    }

    /// The entry that has a key, if there is one.
    public var entry: String? { entries.first(where: Keychain.own.has) }

    /// The natural voice, or a voice model with the person's key. Nil is the Mac's own voice, also
    /// when a key is missing.
    @MainActor
    public func speaker() async -> Speaker? {
        if self == .natural { return PhononSpeaker(.own, voice: voice) }
        guard let entry, let key = await Task.detached(operation: { Keychain.own.read(entry) }).value else { return nil }
        switch self {
        case .natural, .mac: return nil
        case .openai: return OpenAISpeaker(key: key, voice: voice)
        case .google: return GoogleSpeaker(key: key, voice: voice)
        case .elevenlabs: return ElevenSpeaker(key: key, voice: voice)
        }
    }

    /// Asks the company whether a key is good, for free. The answer is nil, or what is wrong.
    @MainActor
    public func test(_ key: String) async -> String? {
        // Every key is plain letters. Anything else was copied by mistake, and stays here.
        guard !key.isEmpty, key.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return Trouble.key.words(name) }
        let about = self == .elevenlabs ? "v1/models" : self == .google ? GoogleSpeaker.about : "v1/models/\(OpenAISpeaker.model)"
        let trouble = await ask(about, key: key).trouble
        // A key of ElevenLabs can be for speech alone, and then it may not even ask this.
        if self == .elevenlabs, trouble == .shut { return nil }
        return trouble?.words(name)
    }

    /// The voices that the person made or saved at ElevenLabs.
    @MainActor
    public func saved() async -> [(id: String, name: String)] {
        guard self == .elevenlabs, let entry, let key = await Task.detached(operation: { Keychain.own.read(entry) }).value else { return [] }
        let (body, _) = await ask("v2/voices?page_size=100&voice_type=non-default", key: key)
        let known = voices.map(\.id)
        return body["voices"].items.map { ($0["voice_id"].string, $0["name"].string) }.filter { !known.contains($0.0) }
    }

    @MainActor
    func ask(_ path: String, key: String, host: URL? = nil) async -> (body: JSON, trouble: Trouble?) {
        let (home, header) = switch self {
        case .google: ("https://generativelanguage.googleapis.com", "x-goog-api-key")
        case .elevenlabs: ("https://api.elevenlabs.io", "xi-api-key")
        default: ("https://api.openai.com", "Authorization")
        }
        var request = URLRequest(url: URL(string: path, relativeTo: host ?? URL(string: home)!)!)
        request.setValue(self == .openai ? "Bearer \(key)" : key, forHTTPHeaderField: header)
        let channel = Channel()
        defer { channel.close() }
        let answer = await withCheckedContinuation { done in channel.send(request) { done.resume(returning: $0) } }
        let body = JSON(answer.body) ?? .null
        if self == .google { return (body, Google().trouble(answer)) }
        if let error = answer.error { return (body, Trouble(error.code)) }
        let code = body[self == .elevenlabs ? "detail" : "error"]["code"].string
        return (body, answer.status == 200 ? nil : Trouble(speaking: code, status: answer.status) ?? .odd("\(answer.status)"))
    }
}
