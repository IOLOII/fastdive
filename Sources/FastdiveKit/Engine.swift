import CFastdive
import Foundation

/// A command from the engine. Each kind uses some of the fields; see `core/src/engine.rt`.
public struct Command: Decodable, Sendable {
    public let `do`: String
    public let n: Int?
    public let args: [String]?
    public let env: [String: String]?
    public let settle: Int?
    public let hide: [String]?
    public let part: [Double]?
    public let node: Int?
    public let x, y, x2, y2, w, h: Double?
    public let verb, label, text, key: String?
    public let cmd, ctrl, opt, shift, replace: Bool?
    public let amount: Double?
    public let title, detail: String?
    public let grave: Bool?
    public let lines, keep: [[Double]]?
    public let side, color: String?
    public let size: Double?
    public let points, show: Bool?
    public let mood, why, model: String?
    public let ok, held: Bool?
    public let ran: Int?

    public var point: CGPoint? { x.flatMap { x in y.map { CGPoint(x: x, y: $0) } } }
    public var end: CGPoint? { x2.flatMap { x in y2.map { CGPoint(x: x, y: $0) } } }
}

/// The Rattle engine. It is used from the main thread only.
@MainActor
public final class Engine {
    private let core = fd_new()!
    private let decoder = JSONDecoder()
    /// A line for Claude Code.
    public var onLine: ((Data) -> Void)?
    public var onCommand: ((Command) -> Void)?

    public init() {}

    public func event(_ type: String, _ fields: [String: Any] = [:], picture: Data? = nil) {
        var all = fields
        all["type"] = type
        guard let json = try? JSONSerialization.data(withJSONObject: all) else { return }
        json.bytes { j, count in
            (picture ?? Data()).bytes { p, size in fd_event(core, j, count, p, size) }
        }
        drain()
    }

    public func line(_ line: Data) {
        line.bytes { fd_line(core, $0, $1) }
        drain()
    }

    private func drain() {
        var out: UnsafePointer<UInt8>?
        var count = 0
        while true {
            let kind = fd_next(core, &out, &count)
            guard kind != 0, let out else { return }
            let data = Data(bytes: out, count: count)
            if kind == 1 {
                onLine?(data)
            } else if let command = try? decoder.decode(Command.self, from: data) {
                onCommand?(command)
            }
        }
    }
}

private extension Data {
    func bytes(_ body: (UnsafePointer<UInt8>?, Int) -> Void) {
        withUnsafeBytes { body($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }
}

/// Fastdive's own name in what was said.
public enum Name {
    /// The words after the name, or nil when nobody said it.
    public static func request(in text: String) -> String? {
        var text = text
        return text.withUTF8 { said in
            let at = fd_called(said.baseAddress, said.count)
            return at < 0 ? nil : String(decoding: said[Int(at)...], as: UTF8.self)
        }
    }

    /// Whether words without the name sound like a request.
    public static func asks(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { fd_asks($0.baseAddress, $0.count) }
    }

    /// Whether the words only ask to wipe what is drawn.
    public static func wipes(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { fd_wipes($0.baseAddress, $0.count) }
    }

    public enum Objection: Int32 { case none, correction, stop }

    /// Whether the words stop the work, or take back what is being done.
    public static func objection(in text: String) -> Objection {
        var text = text
        return text.withUTF8 { Objection(rawValue: fd_objects($0.baseAddress, $0.count)) ?? .none }
    }
}

/// How a conversation goes. See `core/src/talk.rt`.
public enum Talk {
    /// Whether the person clearly has more to say, so that a pause is only a breath.
    public static func isUnfinished(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { fd_unfinished($0.baseAddress, $0.count) }
    }

    /// `hum` never asks for anything. `yes` means "go on" while Fastdive speaks, and else it can be an answer.
    public enum Nod: Int32 { case none, hum, yes }

    public static func nod(_ text: String) -> Nod {
        var text = text
        return text.withUTF8 { Nod(rawValue: fd_nods($0.baseAddress, $0.count)) ?? .none }
    }

    /// Whether the person wants Fastdive to be quiet.
    public static func isHush(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { fd_hushes($0.baseAddress, $0.count) }
    }

    /// Whether a text in the letters of English is Hindi, also when half of its words are English.
    public static func isHindi(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { fd_hindi($0.baseAddress, $0.count) }
    }

    /// The answer to `ask` in the letters that the person reads. The voice needs Hindi in its own.
    public static func shown(_ text: String, to ask: String) -> String {
        var (text, ask) = (text, ask)
        let shown = text.withUTF8 { text in
            ask.withUTF8 { ask in
                [UInt8](unsafeUninitializedCapacity: text.count * 2) { out, count in
                    count = fd_shown(text.baseAddress, text.count, ask.baseAddress, ask.count, out.baseAddress, out.count)
                }
            }
        }
        return shown.isEmpty ? text : String(decoding: shown, as: UTF8.self)
    }

    /// What the person said, without the words of Fastdive's own that the microphone caught before it.
    public static func theirs(_ text: String, own: String) -> String {
        var (text, own) = (text, own)
        return text.withUTF8 { said in
            let at = own.withUTF8 { fd_after_own(said.baseAddress, said.count, $0.baseAddress, $0.count) }
            return String(decoding: said[at...], as: UTF8.self)
        }
    }
}

/// The mascot's face, drawn from the engine's poses.
public final class Face {
    public enum Mood: UInt32 { case calm, listening, thinking, working, asking, happy, sorry }
    private let core = fd_face_new()!
    private var last: TimeInterval = 0

    public init() {}

    public func pose(at time: TimeInterval, mood: Mood, look: CGPoint, voice: Double = 0, speech: Double = 0) -> FdPose {
        let dt = Float(min(max(time - last, 0.001), 0.05))
        last = time
        return fd_face_step(core, dt, mood.rawValue, Float(look.x), Float(look.y), Float(voice), Float(speech))
    }
}

extension FdPose {
    /// Whether nobody could tell the two apart.
    public func isLike(_ other: FdPose) -> Bool {
        let parts: [KeyPath<FdPose, Float>] = [\.eyes, \.joy, \.look_x, \.look_y, \.tilt, \.size, \.smile, \.mouth, \.red, \.green, \.blue]
        return parts.allSatisfy { abs(self[keyPath: $0] - other[keyPath: $0]) < 0.01 }
    }
}

/// The pointer's way from one place to another.
public struct Glide {
    let from, to: CGPoint
    public let seconds: Double

    public init(from: CGPoint, to: CGPoint) {
        self.from = from
        self.to = to
        seconds = Double(fd_glide_time(from.x, from.y, to.x, to.y)) / 1000
    }

    public func place(at time: Double) -> CGPoint {
        let p = fd_glide(from.x, from.y, to.x, to.y, seconds > 0 ? time / seconds : 1)
        return CGPoint(x: p.x, y: p.y)
    }
}
