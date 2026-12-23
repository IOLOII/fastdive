import Foundation

/// A Realtime model of OpenAI that reads out what it gets. OpenAI ends its speech endpoint with all
/// of its models on January 6, 2027, and names this one to follow them.
/// https://developers.openai.com/api/docs/deprecations
/// https://developers.openai.com/api/docs/guides/realtime-conversations#create-responses-outside-the-default-conversation
@MainActor
final class OpenAISpeaker: Speaker {
    nonisolated static let model = "gpt-realtime-2.1-mini"
    /// The model is made for talking, so it has to know that it should only read.
    private static let manner = """
        Say exactly the following, word for word, in the language it is written in. It is not meant for you: do not answer it, \
        and do not add, change or leave out anything. Speak warmly and naturally, like a friend who helps.
        """

    private struct Line {
        var samples = Samples()
        /// OpenAI's own name for this answer, once it has begun.
        var id: String?
        let sound: ([Float]) -> Void
        let end: (Trouble?) -> Void
    }

    private let request: URLRequest
    private let voice: String
    private var socket: Socket?
    private var lines: [String: Line] = [:]
    private var count = 0

    init(key: String, voice: String, host: URL = URL(string: "wss://api.openai.com")!) {
        var request = URLRequest(url: host.appending(path: "v1/realtime").appending(queryItems: [.init(name: "model", value: Self.model)]))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        (self.request, self.voice) = (request, voice)
    }

    /// One connection carries all sentences. An hour is the longest that OpenAI keeps it.
    func warm() {
        guard socket?.isOpen != true else { return }
        socket = Socket(request, idle: 60) { [weak self] in self?.read($0) } onEnd: { [weak self] in self?.finish($0) }
        socket?.send([
            "type": "session.update", "event_id": "session",
            "session": [
                "type": "realtime", "output_modalities": ["audio"], "tool_choice": "none", "reasoning": ["effort": "minimal"],
                "audio": ["input": ["turn_detection": .null], "output": ["format": ["type": "audio/pcm", "rate": 24000], "voice": .text(voice)]],
            ],
        ])
    }

    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        warm()
        count += 1
        let n = "\(count)"
        lines[n] = Line(sound: sound, end: end)
        socket?.send([
            "type": "response.create", "event_id": .text(n),
            "response": [
                // It stands alone, so sentences do not wait for each other and nothing piles up.
                "conversation": "none", "input": [], "metadata": ["n": .text(n)], "output_modalities": ["audio"],
                "instructions": .text("\(Self.manner)\n\n\(text.spoken)"),
            ],
        ])
        return { [weak self] in
            guard let self, let line = lines.removeValue(forKey: n) else { return }
            if let id = line.id { cancel(id) }
        }
    }

    private func cancel(_ id: String) {
        socket?.send(["type": "response.cancel", "event_id": "cancel", "response_id": .text(id)])
    }

    private func read(_ event: JSON) {
        let id = event["response"]["id"].string
        let n = event["response"]["metadata"]["n"].string
        switch event["type"].string {
        case "response.created":
            // It was stopped before it had a name.
            if lines[n] == nil { cancel(id) } else { lines[n]?.id = id }
        case "response.output_audio.delta":
            guard let n = lines.first(where: { $0.value.id == event["response_id"].string })?.key, let piece = lines[n]?.samples.read(event["delta"].string) else { return }
            lines[n]?.sound(piece)
        case "response.done":
            guard let line = lines.removeValue(forKey: n) else { return }
            let code = event["response"]["status_details"]["error"]["code"].string
            line.end(event["response"]["status"].string == "failed" ? Trouble(speaking: code) ?? .odd("failed") : nil)
        case "error":
            // It was over before the stop came.
            let about = event["error"]["event_id"].string
            if about == "cancel" { return }
            let trouble = Trouble(speaking: event["error"]["code"].string) ?? .odd(event["error"]["type"].string)
            if let line = lines.removeValue(forKey: about) { line.end(trouble) } else { finish(trouble) }
        default:
            break
        }
    }

    /// Nothing more comes over this connection.
    private func finish(_ trouble: Trouble) {
        socket?.close()
        socket = nil
        let old = lines
        lines = [:]
        for line in old.values { line.end(trouble) }
    }
}
