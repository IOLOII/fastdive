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

    func warm() { warmed += 1 }
    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        parts.append(Part(text: text, sound: sound, end: end))
        return { [self] in stopped.append(text) }
    }
}

@MainActor
@Suite(.serialized)
struct NarratorTests {
    private let voice = Actor()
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
        narrator = Narrator(ahead: { _ in heard.ahead }) { n, piece in
            if piece.isEmpty { heard.whole.append(n) } else { heard.sound[n, default: []] += piece }
        }
        narrator.voice = voice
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
        #expect(voice.texts == ["a", "b"])
        voice.parts[1].sound([2])
        voice.parts[0].sound([1])
        #expect(heard.sound == [0: [1], 1: [2]] && heard.whole.isEmpty)
        heard.ahead = 20
        voice.parts[0].end(nil)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(heard.whole == [0] && voice.texts == ["a", "b"])
        heard.ahead = 2
        #expect(await soon { voice.texts == ["a", "b", "c"] })
        #expect(narrator.trouble == nil && !narrator.missed)
    }

    @Test func aHiccupIsTriedOnceMore() async {
        narrator.say("a", 0)
        voice.parts[0].end(.broken)
        #expect(voice.texts == ["a", "a"] && heard.whole.isEmpty)
        voice.parts[1].sound([1])
        voice.parts[1].end(nil)
        #expect(heard.sound == [0: [1]] && heard.whole == [0] && narrator.trouble == nil && !narrator.missed)
        // What the first try says after all comes too late.
        voice.parts[0].sound([2])
        #expect(heard.sound == [0: [1]])
    }

    @Test func aVoiceThatFailsIsSilentForTheRestOfTheAnswer() async {
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        voice.parts[0].sound([1])
        voice.parts[0].end(nil)
        voice.parts[1].end(.money)
        #expect(heard.whole == [0, 1, 2] && heard.sound == [0: [1]])
        #expect(voice.texts == ["a", "b", "c"] && narrator.trouble == .money && narrator.missed)
        narrator.say("d", 3)
        #expect(voice.texts.count == 3 && heard.whole == [0, 1, 2, 3])
        // The next answer gets a chance.
        narrator.stop()
        narrator.say("e", 0)
        #expect(voice.texts.last == "e" && !narrator.missed)
        voice.parts[3].sound([1])
        #expect(narrator.trouble == nil)
    }

    @Test func silenceEndsAfterTwoTries() async {
        let began = Date()
        narrator.say("a", 0)
        narrator.say("b", 1)
        #expect(await soon(5) { heard.whole.count == 2 })
        let late = Date().timeIntervalSince(began)
        // The mouth gives up after four seconds without a sound.
        #expect((3.6...3.95).contains(late) && voice.texts == ["a", "b", "a"] && heard.sound.isEmpty && narrator.missed)
        voice.parts[0].sound([1])
        voice.parts[0].end(nil)
        #expect(heard.sound.isEmpty && heard.whole.count == 2)
    }

    @Test func aLateSentenceIsNoHarmWhileOthersPlay() async {
        heard.ahead = 1
        narrator.say("a", 0)
        try? await Task.sleep(for: .milliseconds(2000))
        #expect(voice.texts == ["a"])
        heard.ahead = 0.1
        #expect(await soon { voice.texts == ["a", "a"] })
    }

    @Test func aSentenceInAnUnknownLanguageIsOnlySkipped() async {
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        voice.parts[0].end(.foreign)
        #expect(heard.whole == [0] && narrator.missed && voice.texts == ["a", "b", "c"])
        voice.parts[1].sound([1])
        voice.parts[1].end(nil)
        #expect(heard.sound == [1: [1]] && heard.whole == [0, 1])
    }

    @Test func nothingIsSaidTwiceWhenItBreaksInTheMiddle() async {
        narrator.say("a", 0)
        narrator.say("b", 1)
        voice.parts[0].sound([1])
        voice.parts[0].end(.broken)
        #expect(heard.whole == [0] && voice.texts == ["a", "b"] && narrator.missed)
        voice.parts[1].sound([2])
        voice.parts[1].end(nil)
        #expect(heard.sound == [0: [1], 1: [2]] && heard.whole == [0, 1])
    }

    @Test func aSentenceThatHangsInTheMiddleIsOver() async {
        narrator.say("a", 0)
        voice.parts[0].sound([1])
        #expect(await soon(4) { heard.whole == [0] })
        #expect(heard.sound == [0: [1]] && voice.stopped == ["a"] && voice.texts == ["a"])
    }

    @Test func stoppingEndsAllRequests() async {
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        voice.parts[0].sound([1])
        narrator.stop()
        #expect(Set(voice.stopped) == ["a", "b"])
        voice.parts[0].sound([1])
        voice.parts[1].end(.broken)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(heard.sound == [0: [1]] && heard.whole.isEmpty && voice.texts == ["a", "b"])
    }

    @Test func withoutAVoiceTheAnswerIsOnlyToRead() async {
        narrator.voice = nil
        for (n, text) in ["a", "b", "c"].enumerated() { narrator.say(text, n) }
        #expect(heard.whole == [0, 1, 2] && heard.sound.isEmpty && narrator.missed)
    }

    /// The whole way: a company that takes no key, one that is not there, and one that says nothing.
    @Test func aRealConnectionThatFailsEndsInTime() async throws {
        let shut = try await Studio(status: 401) { _, _ in }, mute = try await Studio { _, _ in }
        let nowhere = URL(string: "ws://127.0.0.1:9")!
        for (host, most) in [(shut.url("ws"), 0.6), (nowhere, 0.6), (mute.url("ws"), 3.95)] {
            // Side by side, because silence takes its time.
            let speakers = [OpenAISpeaker(key: "x", voice: "marin", host: host), ElevenSpeaker(key: "x", voice: "x", host: host)] as [Speaker]
            var ends: [Date] = []
            let began = Date()
            let narrators = speakers.map { speaker in
                let new = Narrator(ahead: { _ in 0 }) { _, piece in if piece.isEmpty { ends.append(Date()) } }
                new.voice = speaker
                new.say("a", 0)
                return new
            }
            #expect(await soon(5) { ends.count == 2 } && narrators.allSatisfy { $0.missed && $0.trouble != nil })
            #expect(ends.allSatisfy { $0.timeIntervalSince(began) < most })
        }
        #expect(mute.visits.count >= 2)
    }
}
