import Foundation

/// Eleven v4 Turbo, which ElevenLabs offers only over this WebSocket.
/// https://elevenlabs.io/docs/api-reference/text-to-dialogue/ttd-websocket
@MainActor
final class ElevenSpeaker: Speaker {
    nonisolated static let model = "eleven_v4_turbo"

    /// The sound on a connection does not say which sentence it belongs to, and there is no way to
    /// stop one. So each sentence has a connection of its own, which was opened before.
    @MainActor
    private final class Line {
        var socket: Socket?
        var samples = Samples()
        var sound: ([Float]) -> Void = { _ in }
        var end: ((Trouble?) -> Void)?

        func finish(_ trouble: Trouble?) {
            let end = end
            self.end = nil
            socket?.close()
            end?(trouble)
        }
    }

    private let request: URLRequest
    private let voice: String
    private var spare: Line?

    init(key: String, voice: String, host: URL = URL(string: "wss://api.elevenlabs.io")!) {
        var request = URLRequest(url: host.appending(path: "v1/text-to-dialogue/stream-input").appending(queryItems: [
            .init(name: "model_id", value: Self.model), .init(name: "output_format", value: "pcm_24000"),
        ]))
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        (self.request, self.voice) = (request, voice)
    }

    func warm() {
        guard spare?.socket?.isOpen != true else { return }
        let line = Line()
        // ElevenLabs hangs up after 20 seconds without a word.
        line.socket = Socket(request, idle: 18) { [weak line] event in
            guard let line else { return }
            if !event["audio"].string.isEmpty { line.sound(line.samples.read(event["audio"].string)) }
            if !event["error"].string.isEmpty { line.finish(Trouble(speaking: event["error"].string)) }
            if event["is_final"].bool == true { line.finish(nil) }
        } onEnd: { [weak line] in line?.finish($0) }
        line.socket?.send(["voices": [.text(voice)]])
        spare = line
    }

    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        warm()
        let line = spare!
        (line.sound, line.end) = (sound, end)
        line.socket?.send(["inputs": [["text": .text(text.spoken), "voice_id": .text(voice)]]])
        // This only says that no more text comes. The sound still does.
        line.socket?.send(["close_socket": true])
        spare = nil
        warm()
        // The line lives for as long as somebody can still stop it.
        return {
            line.end = nil
            line.socket?.close()
        }
    }
}
