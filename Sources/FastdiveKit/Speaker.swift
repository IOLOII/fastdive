import Foundation
import Observation

/// Something that can say a sentence.
@MainActor
public protocol Speaker: AnyObject {
    /// There may be something to say soon.
    func warm()
    /// Makes the sound of a sentence, 24000 samples a second, and hands over each piece as soon as
    /// it is there. `end` comes once and never before this returns, with what went wrong. After
    /// the closure that it returns was called, nothing more comes. `first` opens an answer.
    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void
}

/// Gets the sound of an answer, sentence by sentence, from the one voice that the person chose.
///
/// No other voice ever steps in, because that sounds like somebody else in the middle of an answer.
/// When this one fails twice, the rest of the answer is only there to read.
@MainActor
@Observable
public final class Narrator {
    /// Samples a second, everywhere in here.
    public nonisolated static let rate = 24000.0
    /// How long the first sound of a sentence may take, in seconds, and a gap in the middle of one.
    static let patience = 1.8, gap = 3.0

    @ObservationIgnored public var voice: Speaker? {
        didSet { trouble = nil }
    }
    /// Why it was silent last time.
    public private(set) var trouble: Trouble?
    /// Some words of this answer were not heard.
    @ObservationIgnored public private(set) var missed = false

    /// How many seconds of sound there are to play before a sentence.
    @ObservationIgnored private let ahead: (Int) -> Double
    /// Takes the sound of a sentence. An empty piece is the end of it.
    @ObservationIgnored private let sound: (Int, [Float]) -> Void

    private struct Line {
        let id: Int
        let text: String
        /// It was asked for once before.
        let again: Bool
        /// When it was asked for, or when its last sound came.
        var since = Date()
        var sounds = false
        var stop = {}
    }

    @ObservationIgnored private var waiting: [(n: Int, text: String)] = []
    @ObservationIgnored private var lines: [Int: Line] = [:]
    @ObservationIgnored private var count = 0
    /// The voice failed in this answer, so it says no more of it.
    @ObservationIgnored private var mute = false
    @ObservationIgnored private var clock: Task<Void, Never>?

    public init(ahead: @escaping (Int) -> Double, sound: @escaping (Int, [Float]) -> Void) { (self.ahead, self.sound) = (ahead, sound) }

    /// There may be something to say soon.
    public func warm() { voice?.warm() }

    /// The sentences of an answer count from 0.
    public func say(_ text: String, _ n: Int) {
        if n == 0 { (mute, missed) = (false, false) }
        waiting.append((n, text))
        step()
        guard clock == nil else { return }
        clock = Task { [weak self] in
            while let self, !Task.isCancelled, !(waiting.isEmpty && lines.isEmpty) {
                step()
                try? await Task.sleep(for: .milliseconds(40))
            }
            if !Task.isCancelled { self?.clock = nil }
        }
    }

    /// Forgets all that is not said yet, and ends the requests for it.
    public func stop() {
        clock?.cancel()
        clock = nil
        waiting = []
        let old = lines
        lines = [:]
        for line in old.values { line.stop() }
    }

    private func step() {
        // The next sentence is made while one plays, so there is no gap. More than that would
        // often be made and paid for nothing, because people interrupt.
        while let next = waiting.first, mute || voice == nil || (lines.count < 2 && ahead(next.n) < 8) {
            waiting.removeFirst()
            if let voice, !mute { ask(voice, next.text, next.n) } else { skip(next.n) }
        }
        guard let n = lines.keys.min(), let line = lines[n] else { return }
        let quiet = Date().timeIntervalSince(line.since)
        // While there is something else to hear, a late sentence is no harm.
        if quiet > (line.sounds ? Self.gap : Self.patience), line.sounds || ahead(n) < 0.15 { fail(n, .odd("too slow")) }
    }

    private func ask(_ voice: Speaker, _ text: String, _ n: Int, again: Bool = false) {
        count += 1
        let id = count
        lines[n] = Line(id: id, text: text, again: again)
        let stop = voice.speak(text, first: n == 0) { [weak self] piece in
            guard let self, lines[n]?.id == id, !piece.isEmpty else { return }
            lines[n]?.since = Date()
            lines[n]?.sounds = true
            if trouble != nil { trouble = nil }
            sound(n, piece)
        } end: { [weak self] trouble in
            guard let self, let line = lines[n], line.id == id else { return }
            if trouble == nil, line.sounds {
                lines[n] = nil
                sound(n, [])
                step()
            } else {
                fail(n, trouble ?? .odd("silence"))
            }
        }
        lines[n]?.stop = stop
    }

    /// Whether a second try may go better.
    private static func passes(_ trouble: Trouble) -> Bool { if case .odd = trouble { true } else { trouble.passes } }

    private func skip(_ n: Int) {
        lines[n] = nil
        missed = true
        sound(n, [])
    }

    private func fail(_ n: Int, _ trouble: Trouble) {
        guard let line = lines[n] else { return }
        line.stop()
        if !line.sounds, !line.again, Self.passes(trouble), let voice { return ask(voice, line.text, n, again: true) }
        self.trouble = trouble
        skip(n)
        // One sentence that broke off, or that is in a language it does not know, says nothing about the next.
        if !line.sounds, trouble != .foreign {
            mute = true
            for (n, line) in lines.sorted(by: { $0.key < $1.key }) {
                line.stop()
                skip(n)
            }
        }
        step()
    }
}

/// Reads sound as it comes over a wire: 16 bits a sample, the low byte first. A piece can end in
/// the middle of a sample.
struct Samples {
    private var half: UInt8?

    mutating func read(_ data: Data) -> [Float] {
        let bytes = (half.map { [$0] } ?? []) + data
        half = bytes.count % 2 == 1 ? bytes.last : nil
        return stride(from: 0, to: bytes.count - 1, by: 2).map {
            Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768
        }
    }

    /// The same for sound inside JSON.
    mutating func read(_ base64: String) -> [Float] { read(Data(base64Encoded: base64) ?? Data()) }
}

extension String {
    /// Voice models take words in brackets for stage directions.
    var spoken: String { filter { !"<>[]".contains($0) } }
}
