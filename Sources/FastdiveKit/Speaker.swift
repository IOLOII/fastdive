import Foundation
import Observation

/// Something that can say a sentence: a voice model, or the Mac itself.
@MainActor
public protocol Speaker: AnyObject {
    /// There may be something to say soon.
    func warm()
    /// Whether it can say this now. If not, the Mac's own voice does. `first` opens an answer.
    func takes(_ text: String, first: Bool) -> Bool
    /// Makes the sound of a sentence, 24000 samples a second, and hands over each piece as soon as
    /// it is there. `end` comes once and never before this returns, with what went wrong. After
    /// the closure that it returns was called, nothing more comes. `first` opens an answer.
    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void
}

extension Speaker {
    public func takes(_ text: String, first: Bool) -> Bool { true }
}

/// Gets the sound of an answer, sentence by sentence: from a voice model, and from the Mac's own
/// voice when there is no model, or when it fails or takes too long. Nothing is said twice.
@MainActor
@Observable
public final class Narrator {
    /// Samples a second, everywhere in here.
    public nonisolated static let rate = 24000.0
    /// How long the first sound of a sentence may take, in seconds, and a gap in the middle of one.
    static let patience = 1.2, gap = 3.0

    /// The voice model, if the person chose one.
    @ObservationIgnored public var model: Speaker? {
        didSet { (tired, trouble) = (.distantPast, nil) }
    }
    /// Why the Mac's own voice spoke instead. Nobody hears of it, but the setup window shows it.
    public private(set) var trouble: Trouble?

    @ObservationIgnored private let mac: Speaker
    /// How many seconds of sound there are to play before a sentence.
    @ObservationIgnored private let ahead: (Int) -> Double
    /// Takes the sound of a sentence. An empty piece is the end of it.
    @ObservationIgnored private let sound: (Int, [Float]) -> Void

    private struct Line {
        let id: Int
        let text: String
        let speaker: Speaker
        /// When it was asked for, or when its last sound came.
        var since = Date()
        var sounds = false
        var stop = {}
    }

    @ObservationIgnored private var waiting: [(n: Int, text: String)] = []
    @ObservationIgnored private var lines: [Int: Line] = [:]
    @ObservationIgnored private var count = 0
    /// Until then the model gets a rest, because it failed.
    @ObservationIgnored private var tired = Date.distantPast
    @ObservationIgnored private var clock: Task<Void, Never>?

    public init(mac: Speaker, ahead: @escaping (Int) -> Double, sound: @escaping (Int, [Float]) -> Void) {
        (self.mac, self.ahead, self.sound) = (mac, ahead, sound)
    }

    private var able: Speaker? { tired < Date() ? model : nil }

    /// There may be something to say soon. The Mac wakes too, because it may have to step in.
    public func warm() {
        mac.warm()
        able?.warm()
    }

    /// The sentences of an answer count from 0.
    public func say(_ text: String, _ n: Int) {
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
        while let next = waiting.first, able == nil || (lines.count < 2 && ahead(next.n) < 8) {
            waiting.removeFirst()
            ask(able.flatMap { $0.takes(next.text, first: next.n == 0) ? $0 : nil } ?? mac, next.text, next.n)
        }
        guard let n = lines.keys.min(), let line = lines[n], line.speaker !== mac else { return }
        let quiet = Date().timeIntervalSince(line.since)
        // While there is something else to hear, a late sentence is no harm.
        if quiet > (line.sounds ? Self.gap : Self.patience), line.sounds || ahead(n) < 0.15 { fail(n, .odd("too slow")) }
    }

    private func ask(_ speaker: Speaker, _ text: String, _ n: Int) {
        count += 1
        let id = count
        lines[n] = Line(id: id, text: text, speaker: speaker)
        let stop = speaker.speak(text, first: n == 0) { [weak self] piece in
            guard let self, lines[n]?.id == id, !piece.isEmpty else { return }
            lines[n]?.since = Date()
            lines[n]?.sounds = true
            sound(n, piece)
        } end: { [weak self] trouble in
            guard let self, let line = lines[n], line.id == id else { return }
            if speaker === mac || (trouble == nil && line.sounds) {
                close(n)
            } else {
                fail(n, trouble ?? .odd("silence"))
            }
        }
        lines[n]?.stop = stop
    }

    private func close(_ n: Int) {
        lines[n] = nil
        sound(n, [])
        step()
    }

    /// The model rests for a while. What it has begun to say stays as it is, because nothing is said
    /// twice, and the Mac says the rest of the answer.
    private func fail(_ n: Int, _ trouble: Trouble) {
        guard let line = lines[n] else { return }
        if line.speaker === model {
            self.trouble = trouble
            tired = Date() + ([.key, .shut, .money, .model].contains(trouble) ? 600 : 60)
        }
        if line.sounds {
            line.stop()
            close(n)
        }
        for (n, line) in lines.sorted(by: { $0.key < $1.key }) where line.speaker !== mac && !line.sounds {
            line.stop()
            ask(mac, line.text, n)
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
