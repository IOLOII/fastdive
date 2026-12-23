import Foundation

/// The natural voice: a model that sounds like a person, runs on this Mac, costs nothing and needs
/// no key. It is the same speaker in every language.
@MainActor
final class NaturalSpeaker: Speaker {
    private struct Line {
        let id: Int
        let text: String
        /// The silence before it, in seconds.
        let pause: Double
        let sound: ([Float]) -> Void
        let end: (Trouble?) -> Void
    }

    private let natural: Natural
    private let voice: String
    /// Sentences whose sound is still to be made, and the one that is being made.
    private var lines: [Line] = []
    private var count = 0
    private var before = ""
    private var making = false

    init(_ natural: Natural, voice: String) {
        (self.natural, self.voice) = (natural, voice)
        warm()
    }

    func warm() { natural.wake(for: voice) }

    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        count += 1
        let id = count
        // People breathe between two sentences, and less within one.
        let pause = first ? 0 : before.last.map { ".!?…।".contains($0) } == true ? 0.3 : 0.12
        before = text
        lines.append(Line(id: id, text: text, pause: pause, sound: sound, end: end))
        if !making {
            making = true
            Task { await make() }
        }
        return { [weak self] in self?.lines.removeAll { $0.id == id } }
    }

    /// Makes one sentence after the other. When one is stopped, its next piece is the last.
    private func make() async {
        while let line = lines.first {
            var breath = Breath(pause: line.pause)
            var trouble: Trouble?
            do {
                guard let reading = await Reading.of(line.text) else { throw Trouble.foreign }
                for try await piece in try await natural.sound(of: reading, voice: voice) {
                    guard lines.first?.id == line.id else { break }
                    let sound = breath.add(piece)
                    if !sound.isEmpty { line.sound(sound) }
                }
            } catch {
                trouble = error as? Trouble ?? .odd("no sound")
            }
            guard lines.first?.id == line.id else { continue }
            lines.removeFirst()
            line.sound(breath.last)
            line.end(trouble)
        }
        making = false
    }
}

/// Cuts the silence around a sentence. The model leaves up to half a second on both sides, and
/// people wait less for each other.
struct Breath {
    /// The silence before the sentence, in seconds.
    let pause: Double
    private var begun = false
    /// Silence that belongs to the sentence only when more words follow.
    private var held: [Float] = []

    init(pause: Double) { self.pause = pause }

    mutating func add(_ piece: [Float]) -> [Float] {
        held += piece
        // Soft sounds such as an "h" are quieter than this, so a little stays on both sides.
        let isLoud = { (x: Float) in abs(x) > 0.005 }
        guard let first = held.firstIndex(where: isLoud), let last = held.lastIndex(where: isLoud) else { return [] }
        defer { held.removeFirst(last + 1) }
        if begun { return Array(held[...last]) }
        begun = true
        return [Float](repeating: 0, count: Int(pause * Narrator.rate)) + held[max(first - Self.edge, 0)...last]
    }

    /// The end of the last word, when no more comes.
    var last: [Float] { begun ? Array(held.prefix(Self.edge * 2)) : [] }

    /// A fiftieth of a second.
    private static let edge = 480
}
