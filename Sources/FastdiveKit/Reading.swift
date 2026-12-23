import Foundation
import NaturalLanguage

/// How the natural voice reads a text: in which of its languages, and in letters that it knows.
struct Reading: Equatable, Sendable {
    let language: String
    let text: String

    /// The languages of the voice that share the letters of English.
    private static let latin: Set = ["en", "cs", "da", "de", "es", "et", "fi", "fr", "hr", "hu", "id", "it", "lt", "lv", "nl", "pl", "pt", "ro", "sk", "sl", "sv", "tr", "vi"]

    private enum Script { case latin, devanagari, hangul, kana, han, arabic, greek, cyrillic, other }

    /// Finding out takes a moment, so it is not for the main thread.
    @concurrent static func of(_ text: String) async -> Reading? { Reading(text) }

    /// Nil if it cannot read this. `mine` are the languages of the person, the first one first.
    init?(_ text: String, mine: [String] = Locale.preferredLanguages, india: Bool = Locale.current.region == .india) {
        let mine = mine.map(Self.base), (text, home) = Self.indian(text.spoken)
        let words = text.split { $0.isWhitespace }.compactMap { word in
            // Japanese has no spaces, and is known by its kana.
            let all = word.unicodeScalars.lazy.compactMap(Self.script)
            return all.first == .han && all.contains(.kana) ? .kana : all.first
        }
        var counts: [Script: Int] = [:]
        for script in words { counts[script, default: 0] += 1 }
        // Some words of Hindi make a sentence Hindi, however many English ones are in it. One can be a quote.
        let most = (counts[.devanagari] ?? 0) * 4 > words.count ? .devanagari : counts.max { $0.value < $1.value }?.key
        switch most {
        case .devanagari: language = "hi"
        case .hangul: language = "ko"
        case .kana: language = "ja"
        // Japanese has kana in nearly every sentence. Without them it is Chinese, which the voice never learned.
        case .han:
            guard counts[.kana] != nil || mine.first == "ja" else { return nil }
            language = "ja"
        // These letters are only in Urdu and Persian.
        case .arabic:
            guard !text.contains(where: { "ٹڈڑںےگچپژک".contains($0) }) else { return nil }
            language = "ar"
        case .greek: language = "el"
        case .cyrillic: language = Self.guess(text, among: ["ru", "uk", "bg"]) ?? "ru"
        case .other: return nil
        case .latin: language = Self.latin(text, mine, india)
        case nil: language = mine.first { Self.latin.contains($0) } ?? "en"
        }
        self.text = Self.plain(language == "hi" ? Self.count(text, in: home ?? "hi") : text)
    }

    private static func base(_ code: String) -> String { String(code.prefix { $0 != "-" && $0 != "_" }) }

    private static func script(_ c: Unicode.Scalar) -> Script? {
        guard c.properties.isAlphabetic else { return nil }
        return switch c.value {
        case ..<0x300, 0x1E00..<0x1F00: .latin
        case 0x370..<0x400, 0x1F00..<0x2000: .greek
        case 0x400..<0x530: .cyrillic
        case 0x600..<0x700, 0x750..<0x780: .arabic
        case 0x900..<0x980: .devanagari
        case 0x1100..<0x1200, 0x3130..<0x3190, 0xAC00..<0xD7B0: .hangul
        case 0x3040..<0x3100: .kana
        case 0x3400..<0xA000: .han
        default: .other
        }
    }

    // MARK: English and its neighbours

    /// Many languages share the letters of English. A short text says too little about which one it
    /// is, so then it is one of the person's own.
    private static func latin(_ text: String, _ mine: [String], _ india: Bool) -> String {
        // A film or a person can have a name from anywhere.
        let words = text.split { $0.isWhitespace }.enumerated().filter { i, word in i == 0 || word.first?.isUppercase != true }.map(\.element)
        let rest = words.joined(separator: " ")
        if india || mine.contains("hi"), Talk.isHindi(rest) { return "hi" }
        let own = mine.filter(latin.contains) + ["en"], near = guess(rest, among: own) ?? own[0]
        let reader = NLLanguageRecognizer()
        reader.processString(rest)
        guard words.count > 3, let (found, sure) = reader.languageHypotheses(withMaximum: 1).first, sure > 0.9 else { return near }
        // "na" is how the voice reads any other language.
        return latin.contains(found.rawValue) ? found.rawValue : own.contains(base(found.rawValue)) ? near : "na"
    }

    private static func guess(_ text: String, among codes: [String]) -> String? {
        let reader = NLLanguageRecognizer()
        reader.languageConstraints = codes.map { NLLanguage($0) }
        reader.processString(text)
        return reader.dominantLanguage?.rawValue
    }

    // MARK: Letters

    /// The scripts of India have the same letters in different shapes. The voice knows only those
    /// of Hindi, and reads the others well when they are written in them.
    private static let scripts: [(range: ClosedRange<UInt32>, name: String, language: String)] = [
        (0x980...0x9FF, "Bengali", "bn"), (0xA00...0xA7F, "Gurmukhi", "pa"), (0xA80...0xAFF, "Gujarati", "gu"), (0xB00...0xB7F, "Oriya", "or"),
        (0xB80...0xBFF, "Tamil", "ta"), (0xC00...0xC7F, "Telugu", "te"), (0xC80...0xCFF, "Kannada", "kn"), (0xD00...0xD7F, "Malayalam", "ml"),
    ]
    /// Letters of the south that Hindi does not have, with those that sound most like them.
    private static let near: [(String, String)] = [
        ("ൽ", "ल्"), ("ൻ", "न्"), ("ർ", "र्"), ("ൾ", "ळ्"), ("ൺ", "ण्"), ("\u{946}", "\u{947}"), ("\u{94A}", "\u{94B}"), ("ऎ", "ए"), ("ऒ", "ओ"), ("\u{945}", "\u{947}"),
        ("ऍ", "ए"), ("ऋ", "रि"), ("ऱ", "र"), ("ऩ", "न"), ("ऴ", "ळ"), ("य़", "य"), ("ऽ", ""), ("॥", "।"), ("ॐ", "ओम"),
    ]

    /// The text in the letters of Hindi, if it came in others of India, and its language.
    private static func indian(_ text: String) -> (text: String, language: String?) {
        guard let first = text.unicodeScalars.first(where: { 0x980...0xD7F ~= $0.value }), let from = scripts.first(where: { $0.range ~= first.value }) else {
            return (replace(text, near), nil)
        }
        return (replace(text.applyingTransform(StringTransform("\(from.name)-Devanagari"), reverse: false) ?? text, near), from.language)
    }

    /// Writes numbers out, because in Hindi the voice trips over digits.
    private static func count(_ text: String, in language: String) -> String {
        let speller = NumberFormatter()
        speller.numberStyle = .spellOut
        speller.locale = Locale(identifier: language)
        var text = text
        text.replace(#/\d+(?:,\d+)*(?:\.\d+)?/#) { found in
            // In some languages it is in letters of their own, or macOS does not know it.
            let words = Double(found.0.replacingOccurrences(of: ",", with: "")).flatMap { speller.string(from: $0 as NSNumber) } ?? ""
            return indian(words).text
        }
        // Half past three is "तीन तीस".
        text.replace(#/([\u0900-\u097F]):(?=[\u0900-\u097F])/#) { "\($0.1) " }
        return text
    }

    private static let signs: [(String, String)] = [
        ("–", "-"), ("‑", "-"), ("—", ", "), ("_", " "), ("“", "\""), ("”", "\""), ("„", "\""), ("«", "\""), ("»", "\""), ("‘", "'"), ("’", "'"), ("´", "'"), ("`", "'"),
        ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "), ("→", " "), ("←", " "), ("\\", " "), ("@", " at "), ("…", "."),
    ]

    /// The text as the model learned to read it: every accent on its own, simple signs, and an end.
    static func plain(_ text: String) -> String {
        var text = replace(text, signs).decomposedStringWithCompatibilityMapping
        text.replace(#/\s+/#, with: " ")
        text.replace(#/ (?=[,.!?;:।])/#, with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = text.last, !".!?;:,'\")।。？！".contains(last) else { return text }
        return text + "."
    }

    private static func replace(_ text: String, _ pairs: [(String, String)]) -> String { pairs.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .literal) } }
}
