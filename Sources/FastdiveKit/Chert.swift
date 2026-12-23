import Foundation

/// A line at Chert, which gives Fastdive a number for texts and FaceTime. A shared line tells
/// nobody that a text has come, so it has to be asked.
@MainActor
public final class Chert {
    public struct Text: Equatable, Sendable {
        public let id: String
        public let line: String
        /// The last digits of the sender's number. Chert shows no more of it.
        public let from: String
        public let text: String
        public let at: Date
    }

    /// What went wrong, in words for the person.
    public struct Trouble: Error, Equatable {
        public let words: String
        /// It will not go away by itself.
        public let lasts: Bool
        /// How many seconds to wait before the next try.
        public var wait = 0.0
    }

    public nonisolated static let home = URL(string: "https://app.chert.dev")!
    private let base: URL
    private let project: String
    private let key: String
    private let channel = Channel()
    private var closed = false

    /// The key goes to Chert only. A test may put a server on this Mac in its place.
    public init(project: String, key: String, base: URL = Chert.home) {
        let here = base.host() == "127.0.0.1"
        self.base = here ? base : Chert.home
        self.project = project
        self.key = key
    }

    public func close() {
        guard !closed else { return }
        closed = true
        channel.end()
    }

    var host: String? { base.host() }

    /// Whether these look like a project and its key, before they go anywhere.
    public static func fits(project: String, key: String) -> Bool {
        UUID(uuidString: project) != nil && key.hasPrefix("ftk_") && key.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F }
    }

    /// The number in the form that Chert takes, or nil when it is none.
    public static func number(_ typed: String) -> String? {
        let digits = typed.filter(\.isASCII).filter(\.isNumber)
        return typed.trimmingCharacters(in: .whitespaces).hasPrefix("+") && (8...15).contains(digits.count) ? "+" + digits : nil
    }

    /// The newest texts that came in, oldest first.
    public func texts() async -> Result<[Text], Trouble> {
        await get("shared-messages").map { answer in
            answer["items"].items.reversed().compactMap { item in
                guard item["direction"].string == "inbound", let at = Self.date(item["created_at"].string), !item["id"].string.isEmpty else { return nil }
                let from = String(item["masked_recipient"].string.filter(\.isNumber).suffix(4))
                return Text(id: item["id"].string, line: item["line_id"].string, from: from, text: item["text"].string, at: at)
            }
        }
    }

    /// The first line of the project.
    public func line() async -> Result<String?, Trouble> {
        await get("lines").map { answer in
            let all = [answer["items"], answer["lines"], answer["data"], answer].lazy.map(\.items).first { !$0.isEmpty }
            return all?.first?["id"].string
        }
    }

    /// `id` belongs to this one text for ever. So a second try after a lost answer cannot send it twice.
    public func send(_ text: String, to phone: String, on line: String, id: String) async -> Trouble? {
        let body: JSON = ["line_id": .text(line), "recipient": .text(phone), "text": .text(String(text.prefix(4000)))]
        for turn in 0..<3 {
            var request = request("shared-messages")
            request.httpMethod = "POST"
            request.httpBody = body.data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(id, forHTTPHeaderField: "Idempotency-Key")
            let answer = await ask(request)
            guard let trouble = Self.trouble(answer) else { return nil }
            if trouble.lasts || turn == 2 { return trouble }
            try? await Task.sleep(for: .seconds(max(trouble.wait, 1)))
        }
        return nil
    }

    private func get(_ what: String) async -> Result<JSON, Trouble> {
        let answer = await ask(request(what))
        if let trouble = Self.trouble(answer) { return .failure(trouble) }
        guard let body = JSON(answer.body) else { return .failure(Trouble(words: "Chert gave an answer that Fastdive does not understand.", lasts: false, wait: 10)) }
        return .success(body)
    }

    private func request(_ what: String) -> URLRequest {
        var request = URLRequest(url: base.appending(path: "api/v1/\(what)"))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(project, forHTTPHeaderField: "X-Chert-Project-Id")
        return request
    }

    private func ask(_ request: URLRequest) async -> Channel.Answer {
        guard !closed else { return Channel.Answer(status: 0, body: Data(), error: URLError(.cancelled)) }
        return await withCheckedContinuation { done in channel.send(request) { done.resume(returning: $0) } }
    }

    private static func trouble(_ answer: Channel.Answer) -> Trouble? {
        switch answer.status {
        case _ where answer.error != nil: return Trouble(words: "Chert cannot be reached.", lasts: false, wait: 5)
        case 200..<300: return nil
        case 401, 403: return Trouble(words: "Chert does not accept the project ID and key.", lasts: true)
        case 429: return Trouble(words: "Chert asks to slow down.", lasts: false, wait: 30)
        case 500...: return Trouble(words: "Chert has a problem.", lasts: false, wait: 10)
        default:
            let error = JSON(answer.body)?["error"] ?? .null
            let next = error["details"]["next_step"].string
            let why = next.isEmpty ? error["message"].string : next
            return Trouble(words: why.isEmpty ? "Chert answers with error \(answer.status)." : why, lasts: true)
        }
    }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted)))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}

extension Talk {
    /// Whether a short answer means yes or no. Anything else is a new request.
    public static func answer(in text: String) -> Bool? {
        let words = text.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard let first = words.first, words.count <= 4 else { return nil }
        let no: Set = ["no", "nope", "nah", "don't", "dont", "not", "cancel", "stop", "never", "wait", "but", "nahi", "nahin", "mat"]
        if words.contains(where: no.contains) { return false }
        return ["yes", "yeah", "yep", "yup", "y", "ok", "okay", "sure", "haan", "han", "ha", "ji"].contains(first) || nod(text) == .yes || ["go ahead", "do it", "send it"].contains(words.joined(separator: " ")) ? true : nil
    }
}
