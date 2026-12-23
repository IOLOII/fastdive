import FastdiveKit
import Foundation

/// A FaceTime call on the person's line. The sound comes here, so the words are made on this Mac.
@MainActor
final class Call: Caller {
    var onRequest: ((String) -> Void)?
    /// A question that only a text can answer.
    var onAsk: ((String, String) -> Void)?
    var onStop: (() -> Void)?
    /// The voice failed, so these words have to go another way.
    var onMiss: ((String) -> Void)?
    var onClose: (() -> Void)?
    private(set) var open = true

    private let wire: Wire
    private let voice = Voice(phone: true)
    private let mouth: Mouth
    private var greeted = false
    /// The start of a sentence that was not over yet.
    private var prefix = ""
    /// The letters of all that it has said about what it does now.
    private var spoken = ""
    private var working = false
    private var nudge: Task<Void, Never>?

    init(_ wire: Wire, names: [String]) {
        self.wire = wire
        mouth = Mouth(voice.echo, phone: { [weak wire] in wire?.send(sound: $0) })
        mouth.prepare()
        wire.onSound = { [weak self] in self?.voice.feed($0) }
        wire.onWord = { [weak self] in if $0 == "ready" { self?.greet() } }
        wire.onClose = { [weak self] in self?.ended() }
        voice.onStart = { [weak self] in
            guard let self, mouth.busy else { return }
            mouth.held = true
        }
        voice.onEnd = { [weak self] in self?.heard($0) }
        Task {
            await voice.prepare()
            await voice.warm()
            guard open else { return }
            voice.start(names: ["Fastdive"] + names)
            // From now on the helper sends sound that the recognizer can read.
            wire.send(word: "rate \(voice.rate)")
        }
    }

    func close() { wire.close() }

    private func ended() {
        guard open else { return }
        open = false
        nudge?.cancel()
        voice.stop()
        mouth.hush()
        onClose?()
    }

    private func greet() {
        guard !greeted else { return }
        greeted = true
        mouth.say("Hi, it’s Fastdive. What do you need?")
    }

    private func heard(_ all: String) {
        let text = all.trimmingCharacters(in: .whitespaces)
        // A cough, or "mm-hm": it goes on where it was.
        if text.isEmpty || Talk.nod(text) == .hum { return mouth.held = false }
        if Talk.isHush(text) || Name.objection(in: text) == .stop {
            mouth.hush()
            prefix = ""
            if working { onStop?() }
            return
        }
        mouth.hush()
        let said = prefix + (Name.request(in: text) ?? text)
        if Talk.isUnfinished(said) {
            prefix = said.trimmingCharacters(in: .punctuationCharacters) + " "
            return voice.begin(patience: 1.5)
        }
        prefix = ""
        // Only its name.
        if said.trimmingCharacters(in: .whitespaces).isEmpty { return mouth.say("Yes?") }
        (spoken, working) = ("", true)
        nudge?.cancel()
        nudge = Task {
            // Silence on a phone sounds like a lost call.
            for (i, seconds) in [4.0, 12, 20, 20, 20].enumerated() {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, working else { return }
                if !mouth.busy, i > 0 || spoken.isEmpty { mouth.say(i == 0 ? "On it." : "Still working on it.") }
            }
        }
        onRequest?(said)
    }

    func says(_ text: String) {
        guard !text.isEmpty else { return }
        spoken += Self.letters(text)
        mouth.say(text)
    }

    func asks(_ question: String, _ detail: String, grave: Bool) {
        nudge?.cancel()
        let what = "\(question) \(detail.prefix(160))."
        if grave { onAsk?(question, detail) }
        mouth.say(grave ? "\(what) I’ve texted you. Reply yes there." : "\(what) Say yes or no.")
    }

    func ends(_ text: String) {
        nudge?.cancel()
        working = false
        // Most answers were said while they were written.
        let start = Self.letters(text).prefix(12)
        if start.isEmpty || !spoken.contains(start) { mouth.say(text) }
        Task {
            while mouth.busy { try? await Task.sleep(for: .milliseconds(200)) }
            if mouth.narrator.missed, !working { onMiss?(text) }
        }
    }

    private static func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
}
