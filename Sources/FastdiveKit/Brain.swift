import Foundation

/// What Fastdive thinks with. The person chooses.
public enum Brain: String, CaseIterable, Sendable {
    case code, claude, gemini

    public var name: String {
        switch self {
        case .code: "Claude Code"
        case .claude: "Claude API"
        case .gemini: "Google Gemini"
        }
    }

    public var model: String { self == .gemini ? "Gemini Helium" : "Sonnet 5.6" }

    /// Where the words and the picture of the screen go.
    public var goes: String {
        switch self {
        case .code: "What you say and a picture of the screen go to Anthropic, through your own Claude account."
        case .claude: "What you say and a picture of the screen go to Anthropic, with your own key. You pay Anthropic for what you use."
        case .gemini: "What you say and a picture of the screen go to Google, with your own key. If the key is a free one, Google may use them for its products, and people there may see them."
        }
    }

    /// Where one makes a key.
    public var page: URL? {
        switch self {
        case .code: nil
        case .claude: URL(string: "https://platform.claude.com/keys/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        }
    }

    private var provider: Provider? {
        switch self {
        case .code: nil
        case .claude: Anthropic()
        case .gemini: Google()
        }
    }

    /// Whether the person still has to give a key.
    public var lacksKey: Bool { self != .code && !Keychain.own.has(rawValue) }

    /// Whether it can be used, and what it takes: the path of Claude Code, or the key.
    public func check() -> (state: ClaudeCode.State, means: String?) {
        if self == .code { return ClaudeCode.check() }
        let key = Keychain.own.read(rawValue)
        return (key == nil ? .missing : .ready, key)
    }

    /// `refused` is called when a key turns out to be no good.
    @MainActor
    public func session(with means: String, refused: @escaping () -> Void) -> Session {
        provider.map { DirectSession($0, key: means, refused: refused) } ?? ClaudeSession(path: means)
    }

    /// Asks the provider whether the key is good, for free. The answer is nil, or what is wrong.
    @MainActor
    public func test(_ key: String) async -> String? {
        guard let provider else { return nil }
        // Every key is plain letters. Anything else was copied by mistake, and stays here.
        guard !key.isEmpty, key.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return Trouble.key.words(provider.name) }
        let channel = Channel()
        defer { channel.close() }
        let answer = await withCheckedContinuation { done in
            channel.send(provider.request(provider.about, key: key)) { done.resume(returning: $0) }
        }
        return provider.trouble(answer)?.words(provider.name)
    }
}
