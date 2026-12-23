import Foundation

/// A conversation with a model. The engine speaks the lines of Claude Code and nothing else, so
/// every kind of session takes those lines and answers with them.
@MainActor
public protocol Session: AnyObject {
    var onLine: ((Data) -> Void)? { get set }
    /// The session ended by itself, with what it said last.
    var onClose: ((String) -> Void)? { get set }
    /// The arguments are those for Claude Code. They hold the engine's prompt.
    func start(arguments: [String], environment: [String: String])
    func send(_ line: Data)
    func stop()
    /// The person begins to speak, so a request is about to come.
    func wake()
}

public extension Session {
    func wake() {}
}

/// Cuts a stream of bytes into lines.
public final class Lines: @unchecked Sendable {
    private var rest = Data()
    private let done: ([Data]) -> Void

    public init(done: @escaping ([Data]) -> Void) { self.done = done }

    public func add(_ data: Data) {
        guard let end = data.lastIndex(of: 10) else { return rest.append(data) }
        rest.append(data[data.startIndex...end])
        let lines = rest.split(separator: 10).map { Data($0) }
        rest = Data(data[data.index(after: end)...])
        done(lines)
    }
}
