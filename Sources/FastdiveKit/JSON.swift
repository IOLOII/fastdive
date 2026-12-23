import Foundation

/// JSON that keeps the order of its keys, which Foundation does not do. A model writes a tool
/// call in the order of the tool's schema, and the engine runs the first steps of a call while
/// the rest is still being written.
enum JSON: Sendable {
    case object([(key: String, value: JSON)])
    case list([JSON])
    /// A string, a number, true, false or null, as it is written.
    case atom(Data)

    static let null = JSON.atom(Data("null".utf8))

    init?(_ data: Data) {
        let read = data.withUnsafeBytes { bytes in
            var reader = Reader(bytes: bytes, data: data)
            let value = reader.value()
            reader.space()
            return reader.at == bytes.count ? value : nil
        }
        guard let read else { return nil }
        self = read
    }

    static func text(_ s: String) -> JSON {
        var out = Data()
        quote(s, to: &out)
        return .atom(out)
    }

    /// What an object has under this name, or null.
    subscript(_ key: String) -> JSON {
        guard case .object(let all) = self else { return .null }
        return all.first { $0.key == key }?.value ?? .null
    }

    /// The same object with another value under this name.
    func with(_ key: String, _ value: JSON) -> JSON {
        guard case .object(var all) = self else { return [key: value] }
        if let i = all.firstIndex(where: { $0.key == key }) { all[i].value = value } else { all.append((key, value)) }
        return .object(all)
    }

    var items: [JSON] { if case .list(let all) = self { all } else { [] } }

    /// The string, or nothing for all else.
    var string: String {
        guard case .atom(let raw) = self, raw.first == Self.mark, raw.count >= 2 else { return "" }
        if !raw.contains(Self.escape) { return String(decoding: raw.dropFirst().dropLast(), as: UTF8.self) }
        return (try? JSONSerialization.jsonObject(with: raw, options: .fragmentsAllowed)) as? String ?? ""
    }

    var int: Int? { if case .atom(let raw) = self { Int(String(decoding: raw, as: UTF8.self)) } else { nil } }
    var bool: Bool? { if case .atom(let raw) = self { Bool(String(decoding: raw, as: UTF8.self)) } else { nil } }

    /// All of it on one line.
    var data: Data {
        var out = Data()
        write(to: &out)
        return out
    }

    private func write(to out: inout Data) {
        switch self {
        case .atom(let raw): out.append(raw)
        case .list(let all):
            out.append(UInt8(ascii: "["))
            for (i, value) in all.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                value.write(to: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .object(let all):
            out.append(UInt8(ascii: "{"))
            for (i, (key, value)) in all.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                Self.quote(key, to: &out)
                out.append(UInt8(ascii: ":"))
                value.write(to: &out)
            }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static let mark = UInt8(ascii: "\"")
    private static let escape = UInt8(ascii: "\\")

    private static func quote(_ s: String, to out: inout Data) {
        out.append(mark)
        for b in s.utf8 {
            switch b {
            case mark, escape: out.append(contentsOf: [escape, b])
            case 0..<0x20: out.append(contentsOf: String(format: "\\u%04x", b).utf8)
            default: out.append(b)
            }
        }
        out.append(mark)
    }

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        let data: Data
        var at = 0

        mutating func space() {
            while at < bytes.count, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[at]) { at += 1 }
        }

        /// Steps over this byte if it comes next.
        private mutating func next(_ byte: Character) -> Bool {
            space()
            guard at < bytes.count, bytes[at] == byte.asciiValue else { return false }
            at += 1
            return true
        }

        mutating func value() -> JSON? {
            if next("{") { return object() }
            if next("[") { return list() }
            guard at < bytes.count else { return nil }
            return (bytes[at] == mark ? string() : word()).map(JSON.atom)
        }

        private mutating func object() -> JSON? {
            var all: [(key: String, value: JSON)] = []
            if next("}") { return .object(all) }
            repeat {
                space()
                guard let key = string(), next(":"), let value = value() else { return nil }
                all.append((JSON.atom(key).string, value))
            } while next(",")
            return next("}") ? .object(all) : nil
        }

        private mutating func list() -> JSON? {
            var all: [JSON] = []
            if next("]") { return .list(all) }
            repeat {
                guard let value = value() else { return nil }
                all.append(value)
            } while next(",")
            return next("]") ? .list(all) : nil
        }

        private mutating func string() -> Data? {
            guard at < bytes.count, bytes[at] == mark else { return nil }
            let from = at
            at += 1
            while at < bytes.count, bytes[at] >= 0x20 {
                if bytes[at] == mark {
                    at += 1
                    return cut(from)
                }
                at += bytes[at] == escape ? 2 : 1
            }
            return nil
        }

        private mutating func word() -> Data? {
            let from = at
            while at < bytes.count, "+-.".utf8.contains(bytes[at]) || Character(UnicodeScalar(bytes[at])).isLetter || Character(UnicodeScalar(bytes[at])).isNumber { at += 1 }
            let word = cut(from)
            let text = String(decoding: word, as: UTF8.self)
            return ["true", "false", "null"].contains(text) || (Double(text)?.isFinite ?? false) ? word : nil
        }

        private func cut(_ from: Int) -> Data { data[data.startIndex + from..<data.startIndex + at] }
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral s: String) { self = .text(s) }
    init(booleanLiteral b: Bool) { self = .atom(Data("\(b)".utf8)) }
    init(integerLiteral n: Int) { self = .atom(Data("\(n)".utf8)) }
    init(arrayLiteral all: JSON...) { self = .list(all) }
    init(dictionaryLiteral all: (String, JSON)...) { self = .object(all.map { (key: $0.0, value: $0.1) }) }
}
