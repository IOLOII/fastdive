import Foundation

/// What Fastdive thinks with. The person chooses.
public enum Brain: String, CaseIterable, Sendable {
    case code, claude, gemini, openai

    public var name: String {
        switch self {
        case .code: "Claude Code"
        case .claude: "Claude API"
        case .gemini: "Google Gemini"
        case .openai: "OpenAI"
        }
    }

    public var model: String {
        switch self {
        case .code, .claude: "Sonnet 5.6"
        case .gemini: "Gemini Helium"
        case .openai: "GPT-6.1 Terra"
        }
    }

    /// Where the words and the picture of the screen go.
    public var goes: String {
        switch self {
        case .code: "Your words and a picture of the screen go to Anthropic, through your own Claude account."
        case .claude: "Your words and a picture of the screen go to Anthropic, with your own key. You pay Anthropic for what you use."
        case .gemini: "New, and not tried much yet. Your words and a picture of the screen go to Google, with your own key. With a free key, Google may use them, and people there may see them."
        case .openai: "New, and not tried much yet. Your words and a picture of the screen go to OpenAI, with your own key. You pay OpenAI for what you use."
        }
    }

    /// Where one makes a key.
    public var page: URL? {
        switch self {
        case .code: nil
        case .claude: URL(string: "https://platform.claude.com/keys/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .openai: URL(string: "https://platform.openai.com/settings/organization/api-keys")
        }
    }

    /// Whose key this is, when its first letters tell. Others than OpenAI also begin theirs with
    /// sk-, so an old one of OpenAI is known by the letters that all of its keys have inside.
    public static func whose(_ key: String) -> Brain? {
        func begins(_ all: String...) -> Bool { all.contains(where: key.hasPrefix) }
        if begins("sk-ant-") { return .claude }
        if begins("AIza", "AQ.") { return .gemini }
        return begins("sk-proj-", "sk-svcacct-", "sk-admin-") || begins("sk-") && key.contains("T3BlbkFJ") ? .openai : nil
    }

    private var provider: Provider? {
        switch self {
        case .code: nil
        case .claude: Anthropic()
        case .gemini: Google()
        case .openai: OpenAI()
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
