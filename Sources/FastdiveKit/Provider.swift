import Foundation

/// How one company wants to be asked, and how its answers read. Nothing in here knows what the
/// tools do: they come from the engine.
protocol Provider {
    /// As the person knows it.
    var name: String { get }
    var host: URL { get }
    /// Where requests go.
    var path: String { get }
    /// A free question about the model. It opens the connection, and shows whether a key is good.
    var about: String { get }
    /// Puts the key into the headers.
    func sign(_ request: inout URLRequest, with key: String)
    func body(system: String, tools: [Tool], turns: [Turn]) -> JSON
    func reader() -> Reader
    /// Whether this part of an answer still counts after its request is over.
    func lasts(_ part: JSON) -> Bool
    func trouble(status: Int, body: JSON) -> Trouble?
}

extension Provider {
    /// What went wrong, or nil.
    func trouble(_ answer: Channel.Answer) -> Trouble? {
        if let error = answer.error {
            return [.notConnectedToInternet, .dataNotAllowed, .cannotFindHost, .dnsLookupFailed].contains(error.code) ? .offline : .broken
        }
        if answer.status == 200 { return nil }
        return trouble(status: answer.status, body: JSON(answer.body) ?? .null) ?? .odd("\(answer.status)")
    }

    func request(_ path: String, key: String) -> URLRequest {
        var request = URLRequest(url: host.appending(path: path))
        // A compressed stream would arrive in lumps.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        sign(&request, with: key)
        return request
    }
}

/// Reads one answer while it is written.
protocol Reader: AnyObject {
    /// The answer so far.
    var round: Round { get }
    func read(_ event: JSON) -> [Heard]
}

enum Heard {
    /// An event in the words of the Claude API, which the engine understands.
    case event(JSON)
    /// A tool call is complete.
    case call(Call)
    /// The answer is complete, or something is wrong with it.
    case ends(Trouble?)
}

struct Tool {
    let name: String
    let description: String
    let schema: JSON
}

extension JSON {
    /// A schema with a type wherever there is a list of choices. Google wants one, and OpenAI takes it too.
    var typed: JSON {
        switch self {
        case .atom: return self
        case .list(let all): return .list(all.map(\.typed))
        case .object(let all):
            let inner = JSON.object(all.map { ($0.key, $0.value.typed) })
            return self["enum"].items.isEmpty || !self["type"].string.isEmpty ? inner : inner.with("type", "string")
        }
    }
}

/// What a tool or the person shows a model.
enum Part {
    case text(String)
    /// A picture as the JSON string of its base64.
    case picture(type: String, data: JSON)
}

struct Call {
    let id: String
    let name: String
    let input: JSON
    var result: Result?

    struct Result {
        var parts: [Part]
        let failed: Bool
    }
}

/// One answer of the model, and what its tool calls gave.
struct Round {
    /// The answer in the provider's own form. It goes back as it came.
    var said: [JSON] = []
    var text = ""
    var calls: [Call] = []
}

/// A request of the person, and all that was done for it.
struct Turn {
    var asked: [Part]
    var rounds: [Round] = []

    /// Leaves only the words, when the request is over. Its screens show what is long gone, they
    /// are most of what the next request would have to send and pay, and thinking counts only
    /// while everything before it stays as it was.
    mutating func pare(_ lasts: (JSON) -> Bool) {
        asked = Self.words(asked) { text in
            // The engine puts notes in brackets first, and what was asked last.
            let notes = text.split(separator: "\n").prefix { $0.hasPrefix("(") }
            return (notes.map(String.init) + [text.components(separatedBy: "\n\n").last ?? text]).joined(separator: "\n")
        }
        for r in rounds.indices {
            rounds[r].said = rounds[r].said.filter(lasts)
            for c in rounds[r].calls.indices {
                // How it went is on the first line, and the screen comes after it.
                let parts = rounds[r].calls[c].result?.parts ?? []
                rounds[r].calls[c].result?.parts = Self.words(parts) { $0.split(separator: "\n").first.map(String.init) ?? "Done." }
            }
        }
    }

    private static func words(_ parts: [Part], _ short: (String) -> String) -> [Part] {
        parts.compactMap { if case .text(let text) = $0 { .text(short(text)) } else { nil } }
    }
}

/// What can go wrong with a key and a provider.
public enum Trouble: Error, Equatable, Sendable {
    /// The key is wrong, or right but not allowed in, or without money, or not for this model.
    case key, shut, money, model
    /// Too much was asked for the moment, or for the day.
    case limit, day
    case busy, offline, broken, blocked
    /// The natural voice is not on this Mac, or it does not know this language.
    case absent, foreign
    case odd(String)

    /// Worth another try right away.
    var passes: Bool { self == .busy || self == .broken }

    /// In plain words, for the person. Nothing of the provider's own message is in it.
    public func words(_ who: String) -> String {
        switch self {
        case .key: "\(who) does not accept this key."
        case .shut: "\(who) does not let this key in. Its page tells you why."
        case .money: "This key has no credit left. Add some where you made the key."
        case .model: "\(who) does not offer this model for your key."
        case .limit: "That was too much for \(who) at once. Wait a minute and ask again."
        case .day: "This key has used up what \(who) gives it for a day."
        case .busy: "\(who) has too much to do right now. Please ask again."
        case .offline: "There is no internet connection."
        case .broken: "The connection to \(who) broke. Please ask again."
        case .blocked: "\(who) did not want to answer this. Please ask in another way."
        case .absent: "The voice is not on this Mac yet."
        case .foreign: "The voice does not know this language yet."
        case .odd(let code): "\(who) had a problem (\(code)). Please ask again."
        }
    }
}
