import Foundation

/// The small speech model of Gemini, through the same Interactions API that `Google` thinks with.
/// https://aistudio.google.com/docs/speech-generation#streaming
@MainActor
final class GoogleSpeaker: Speaker {
    nonisolated static let model = "gemini-3.8-flash-lite-tts"
    nonisolated static let about = "v1beta/models/\(model)"

    private let google: Google
    private let key: String
    private let voice: String
    private let channel = Channel()
    private var used = Date.distantPast

    init(key: String, voice: String, google: Google = Google()) {
        (self.google, self.key, self.voice) = (google, key, voice)
    }

    deinit { channel.end() }

    /// A free question opens the connection, which then stays open for a while.
    func warm() {
        guard used.timeIntervalSinceNow < -30 else { return }
        used = Date()
        channel.send(google.request(Self.about, key: key)) { _ in }
    }

    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        used = Date()
        var request = google.request(google.path, key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body(text.spoken).data
        var samples = Samples()
        var trouble: Trouble?
        let task = channel.send(request) { event in
            switch event["event_type"].string {
            case "step.delta" where event["delta"]["type"].string == "audio": sound(samples.read(event["delta"]["data"].string))
            case "interaction.completed" where event["interaction"]["status"].string == "failed": trouble = .odd("failed")
            case "error": trouble = Google.trouble(event["error"]["code"].string) ?? .odd(event["error"]["code"].string)
            default: break
            }
        } onEnd: { [google] in end(trouble ?? google.trouble($0)) }
        return { [channel] in channel.cancel(task) }
    }

    private func body(_ text: String) -> JSON {
        [
            "model": .text(Self.model),
            "store": false,
            "stream": true,
            "input": [["type": "user_input", "content": [[
                "type": "text", "text": .text(text), "annotations": [["type": "speech_metadata", "style": "warm, relaxed and friendly"]],
            ]]]],
            "response_format": ["type": "audio", "mime_type": "audio/l16", "sample_rate": 24000],
            "generation_config": ["speech_config": [["voice": .text(voice)]]],
        ]
    }
}
