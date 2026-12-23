@testable import FastdiveKit
import Foundation
import Testing

/// A voice that says what the test makes it say.
@MainActor
private final class Actor: Speaker {
    struct Part {
        let text: String
        let sound: ([Float]) -> Void
        let end: (Trouble?) -> Void
    }
    var parts: [Part] = []
    var stopped: [String] = []
    var warmed = 0
    var texts: [String] { parts.map(\.text) }
    /// Says everything at once, as the Mac does.
    var quick: Float?

    func warm() { warmed += 1 }
    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        parts.append(Part(text: text, sound: sound, end: end))
        if let quick {
            DispatchQueue.main.async {
                sound([quick])
                end(nil)
            }
        }
        return { [self] in stopped.append(text) }
    }
}

@MainActor
@Suite(.serialized)
struct NarratorTests {
    private let mac = Actor(), model = Actor()
    /// The sound of each sentence, and which of them are whole.
    private final class Heard {
        var sound: [Int: [Float]] = [:]
        var whole: [Int] = []
        /// Seconds of sound before a sentence that are still to play.
        var ahead = 0.0
    }
    private let heard = Heard()
    private let narrator: Narrator

    init() {
        let heard = heard
        mac.quick = -1
        narrator = Narrator(mac: mac, ahead: { _ in heard.ahead }) { n, piece in
            if piece.isEmpty { heard.whole.append(n) } else { heard.sound[n, default: []] += piece }
        }
        narrator.model = model
    }

    private func soon(_ seconds: Double = 3, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test func theNextSentenceIsMadeWhileOnePlays() async {
        for (n, text) in ["a", "b", "c", "d"].enumerated() { narrator.say(text, n) }
        // Two at a time, so not all of a long answer is made and paid for at once.
        #expect(model.texts == ["a", "b"])
        model.parts[1].sound([2])
        model.parts[0].sound([1])
        #expect(heard.sound == [0: [1], 1: [2]] && heard.whole.isEmpty)
        heard.ahead = 20
        model.parts[0].end(nil)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(heard.whole == [0] && model.texts == ["a", "b"])
        heard.ahead = 2
        #expect(await soon { model.texts == ["a", "b", "c"] })
        #expect(mac.parts.isEmpty && narrator.trouble == nil)
    }

    @Test func theMacStepsInAfterAFailure() async {
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        model.parts[0].sound([1])
        model.parts[0].end(nil)
        model.parts[1].end(.money)
        #expect(await soon { heard.whole.count == 3 })
        #expect(heard.sound == [0: [1], 1: [-1], 2: [-1]] && mac.texts == ["b", "c"] && narrator.trouble == .money)
        // The model has a rest now, also in the next answer.
        narrator.stop()
        narrator.say("d", 0)
        #expect(mac.texts.last == "d" && model.texts == ["a", "b", "c"])
        // A new choice, or a new key, gets a chance at once.
        narrator.model = model
        #expect(narrator.trouble == nil)
        narrator.say("e", 1)
        #expect(model.texts.last == "e")
    }

    @Test func theMacStepsInAfterSilence() async {
        let began = Date()
        narrator.say("a", 0)
        narrator.say("b", 1)
        #expect(await soon { heard.whole.count == 2 })
        let late = Date().timeIntervalSince(began)
        #expect((1.2...1.6).contains(late) && mac.texts == ["a", "b"] && model.stopped == ["a", "b"])
        // What the model says after all comes too late.
        model.parts[0].sound([1])
        model.parts[0].end(nil)
        #expect(heard.sound == [0: [-1], 1: [-1]] && heard.whole.count == 2)
    }

    @Test func aLateSentenceIsNoHarmWhileOthersPlay() async {
        heard.ahead = 1
        narrator.say("a", 0)
        try? await Task.sleep(for: .milliseconds(1500))
        #expect(mac.parts.isEmpty)
        heard.ahead = 0.1
        #expect(await soon { mac.texts == ["a"] })
    }

    @Test func nothingIsSaidTwiceWhenItBreaksInTheMiddle() async {
        narrator.say("a", 0)
        narrator.say("b", 1)
        model.parts[0].sound([1])
        model.parts[0].end(.broken)
        #expect(await soon { heard.whole.count == 2 })
        #expect(heard.sound == [0: [1], 1: [-1]] && mac.texts == ["b"])
    }

    @Test func aSentenceThatHangsInTheMiddleIsOver() async {
        narrator.say("a", 0)
        model.parts[0].sound([1])
        #expect(await soon(4) { heard.whole == [0] })
        #expect(heard.sound == [0: [1]] && model.stopped == ["a"] && mac.parts.isEmpty)
    }

    @Test func anAnswerWithoutSoundCountsAsAFailure() async {
        narrator.say("a", 0)
        model.parts[0].end(nil)
        #expect(await soon { heard.whole == [0] } && heard.sound == [0: [-1]])
    }

    @Test func stoppingEndsAllRequests() async {
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        model.parts[0].sound([1])
        narrator.stop()
        #expect(Set(model.stopped) == ["a", "b"])
        model.parts[0].sound([1])
        model.parts[1].end(.broken)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(heard.sound == [0: [1]] && heard.whole.isEmpty && model.texts == ["a", "b"] && mac.parts.isEmpty)
    }

    @Test func withoutAModelTheMacSpeaks() async {
        narrator.model = nil
        narrator.warm()
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        #expect(mac.texts == ["a", "b", "c"] && mac.warmed == 1)
        #expect(await soon { heard.whole == [0, 1, 2] } && narrator.trouble == nil)
    }

    /// The whole way: a company that takes no key, one that says nothing, and one that is not there.
    @Test func aRealConnectionThatFailsIsNotHeard() async throws {
        let shut = try await Studio(status: 401) { _, _ in }, mute = try await Studio { _, _ in }
        let nowhere = URL(string: "ws://127.0.0.1:9")!
        for (host, most) in [(shut.url("ws"), 0.5), (nowhere, 0.5), (mute.url("ws"), 1.6)] {
            for speaker in [OpenAISpeaker(key: "x", voice: "marin", host: host), ElevenSpeaker(key: "x", voice: "x", host: host)] as [Speaker] {
                (heard.sound, heard.whole, mac.parts) = ([:], [], [])
                narrator.model = speaker
                let began = Date()
                narrator.say("a", 0)
                #expect(await soon { heard.whole == [0] } && heard.sound == [0: [-1]] && mac.texts == ["a"])
                #expect(Date().timeIntervalSince(began) < most)
                narrator.stop()
            }
        }
        #expect(mute.visits.count >= 2)
    }
}
