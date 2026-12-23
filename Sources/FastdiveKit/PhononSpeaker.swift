import Foundation

/// The natural voice: a small model that sounds like a person, runs on this Mac, costs nothing and
/// needs no key. It knows only English, so the Mac's own voice says the rest.
@MainActor
final class PhononSpeaker: Speaker {
    private struct Line {
        let id: Int
        let text: String
        /// The silence before it, in seconds.
        let pause: Double
        let sound: ([Float]) -> Void
        let end: (Trouble?) -> Void
    }

    private let phonon: Phonon
    private let voice: String
    /// Sentences whose sound is still to be made, and the one that is being made.
    private var lines: [Line] = []
    private var count = 0
    private var before = ""
    private var making = false
    /// It has begun with this answer, so it goes on with it.
    private var mine = false

    init(_ phonon: Phonon, voice: String) {
        (self.phonon, self.voice) = (phonon, voice)
        warm()
    }

    func warm() { phonon.wake(for: voice) }

    /// An answer keeps the voice that it began with. Only a whole sentence in another language goes
    /// to the Mac's.
    func takes(_ text: String, first: Bool) -> Bool {
        let english = Self.isEnglish(text)
        if first {
            warm()
            mine = english && phonon.ready
        }
        return mine && english
    }

    func speak(_ text: String, first: Bool, sound: @escaping ([Float]) -> Void, end: @escaping (Trouble?) -> Void) -> () -> Void {
        count += 1
        let id = count
        // People breathe between two sentences, and less within one.
        let pause = first ? 0 : before.last.map { ".!?…".contains($0) } == true ? 0.32 : 0.12
        before = text
        lines.append(Line(id: id, text: Self.readable(text), pause: pause, sound: sound, end: end))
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
                for try await piece in try await phonon.sound(of: line.text, voice: voice) {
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

    // MARK: Words

    /// Whether the words are English, whatever the names among them are.
    static func isEnglish(_ text: String) -> Bool {
        let words = text.split(separator: " ")
        let plain = words.enumerated().filter { i, word in isLatin(word) && (i == 0 || word.first?.isUppercase != true) }.map(\.element)
        guard words.filter({ !isLatin($0) }).count * 2 < max(words.count, 1) else { return false }
        let rest = plain.joined(separator: " ")
        return !Talk.isHindi(rest) && MacSpeaker.language(of: rest) == "en"
    }

    private static func isLatin(_ word: some StringProtocol) -> Bool { !word.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value >= 0x300 } }

    /// The text in the letters that the model knows.
    static func readable(_ text: String) -> String {
        text.spoken.split(separator: " ").map { word in
            isLatin(word) ? String(word) : word.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? ""
        }.joined(separator: " ")
    }
}

/// Cuts the silence around a sentence. The model leaves a tenth of a second before each one and up
/// to three quarters after it, and people wait less for each other.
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
