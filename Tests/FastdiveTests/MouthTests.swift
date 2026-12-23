@testable import Fastdive
import FastdiveKit
import Foundation
import QuartzCore
import Testing

/// The other end of a phone call. It hears what the mouth says, and nothing goes to the speakers.
private final class Line: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Int16] = []
    private var sizes: Set<Int> = []
    var sound: [Int16] { lock.withLock { all } }
    var pieces: Set<Int> { lock.withLock { sizes } }

    func take(_ data: Data) {
        lock.withLock {
            sizes.insert(data.count)
            all += data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        }
    }

    /// Where somebody can be heard for the first time after a place.
    func loud(from: Int = 0) -> Int? { sound.indices.dropFirst(from).first { abs(Int(sound[$0])) > 1000 } }
}

/// A voice model that hums. It gives half of a sentence at once, and the rest when it is told to.
@MainActor
private final class Hum: Speaker {
    var rest: [() -> Void] = []
    var stopped = 0
    func warm() {}
    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        let half = [Float](repeating: text == "one" ? 0.25 : 0.5, count: 6000)
        DispatchQueue.main.async { sound(half) }
        rest.append {
            sound(half)
            end(nil)
        }
        return { [self] in stopped += 1 }
    }
}

@MainActor
@Suite(.serialized)
struct MouthTests {
    private let line = Line()
    private let echo = Echo()
    private let mouth: Mouth

    init() {
        mouth = Mouth(echo, phone: { [line] in line.take($0) })
    }

    private func soon(_ seconds: Double = 3, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test func soundLeavesBeforeTheSentenceIsWholeAndInOrder() async {
        let hum = Hum()
        mouth.narrator.model = hum
        var quiet = false
        mouth.onQuiet = { quiet = true }
        mouth.say("one")
        mouth.say("two")
        #expect(await soon(1) { line.loud() != nil })
        #expect(hum.rest.count == 2 && mouth.left == .infinity && mouth.busy)
        #expect(await soon(1) { mouth.level > 0.5 })
        // The second sentence is whole first.
        hum.rest[1]()
        try? await Task.sleep(for: .milliseconds(100))
        hum.rest[0]()
        #expect(await soon { quiet } && !mouth.busy && mouth.level == 0)

        let steady = line.sound.filter { abs($0) > 8000 }
        #expect(steady.filter { $0 == 8191 }.count > 11000 && steady.filter { $0 == 16383 }.count > 11000)
        #expect(steady.lastIndex(of: 8191)! < steady.firstIndex(of: 16383)!)
        // A call takes a fiftieth of a second at a time, at 24000 samples a second.
        #expect(line.pieces == [960])
        // `Echo` knows that this was its own voice.
        #expect(mouth.said(since: Date() - 3) == "one two")
    }

    @Test func itStopsAtOnceAndEndsTheRequest() async {
        let hum = Hum()
        mouth.narrator.model = hum
        mouth.say("one")
        #expect(await soon(1) { line.loud() != nil })
        mouth.held = true
        try? await Task.sleep(for: .milliseconds(120))
        let place = line.sound.count
        try? await Task.sleep(for: .milliseconds(100))
        #expect(line.sound.count > place && line.loud(from: place) == nil && mouth.busy)
        mouth.held = false
        #expect(await soon(1) { line.loud(from: place) != nil })
        mouth.hush()
        #expect(hum.stopped == 1 && !mouth.busy)
        // What comes too late is not heard in the next answer.
        let next = line.sound.count
        mouth.say("two")
        hum.rest[0]()
        try? await Task.sleep(for: .milliseconds(50))
        hum.rest[1]()
        #expect(await soon { !mouth.busy })
        let heard = line.sound.dropFirst(next + 2400).filter { $0 != 0 }
        #expect(heard.count > 9000 && heard.allSatisfy { $0 > 8191 })
    }

    @Test func theMacSpeaksIntoACallInstead() async {
        final class Broken: Speaker {
            func warm() {}
            func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
                DispatchQueue.main.async { end(.offline) }
                return {}
            }
        }
        mouth.narrator.model = Broken()
        mouth.say("Hello there.")
        #expect(await soon(5) { line.loud() != nil } && mouth.narrator.trouble == .offline)
        #expect(await soon(5) { !mouth.busy })
    }

    @Test func aFreeVoiceAnswersFast() async {
        mouth.mac.warm()
        mouth.open()
        try? await Task.sleep(for: .seconds(2))
        var times: [Double] = []
        for text in ["Okay, done.", "I’ve added the meeting to your calendar for tomorrow at three.", "Do you want me to send it to Paul as well?"] {
            // The clock of a call runs a little ahead, so this counts samples and not seconds.
            let (place, began) = (line.sound.count, CACurrentMediaTime())
            mouth.say(text)
            #expect(await soon(3) { line.loud(from: place) != nil })
            times.append(CACurrentMediaTime() - began)
            mouth.hush()
            try? await Task.sleep(for: .milliseconds(200))
        }
        print("first sound of the Mac after", times.map { "\(Int($0 * 1000)) ms" }.joined(separator: ", "))
        #expect(times.allSatisfy { $0 < 0.3 })
    }
}
