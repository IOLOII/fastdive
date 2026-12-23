import Foundation
@testable import FastdiveKit
import Network

/// A provider on this Mac. It gets real requests over HTTP, and answers each as its script says.
final class Mock: @unchecked Sendable {
    enum Step {
        case head(Int, [String: String] = ["Content-Type": "text/event-stream"])
        /// The bytes arrive in small pieces that do not care for lines or letters.
        case send(String, by: Int = 61)
        case wait(Double)
        /// The connection breaks.
        case drop
    }

    struct Request {
        let line: String
        let headers: [String: String]
        let body: JSON
        /// The connection that it came over.
        let connection: ObjectIdentifier
        var asks: Bool { line.hasPrefix("POST") }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "mock")
    private let listener: NWListener
    private var got: [Request] = []
    private var script: [[Step]] = []
    /// What it answers when somebody only reads, by the end of the address.
    private var pages: [String: (Int, String)] = [:]

    /// All requests, less the free question about the model.
    var requests: [Request] { lock.withLock { got.filter(\.asks) } }
    var all: [Request] { lock.withLock { got } }
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }

    init(_ script: [Step]...) async throws {
        self.script = script
        let parameters = NWParameters.tcp
        // Nobody else can reach it.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: queue)
            take(connection, Data())
        }
        await withCheckedContinuation { up in
            listener.stateUpdateHandler = { if case .ready = $0 { up.resume() } }
            listener.start(queue: queue)
        }
        listener.stateUpdateHandler = nil
    }

    deinit { listener.cancel() }

    func add(_ steps: [Step]...) { lock.withLock { script += steps } }
    func page(_ end: String, _ body: String, status: Int = 200) { lock.withLock { pages[end] = (status, body) } }

    private func take(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, end, error in
            guard let self, let data, error == nil else { return connection.cancel() }
            let all = before + data
            guard let gap = all.range(of: Data("\r\n\r\n".utf8)) else { return take(connection, all) }
            let lines = String(decoding: all[..<gap.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let headers = Dictionary(lines.dropFirst().map { line in
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return (parts[0].lowercased(), parts.count > 1 ? parts[1] : "")
            }) { $1 }
            let body = all[gap.upperBound...]
            guard body.count >= Int(headers["content-length"] ?? "0")! else { return take(connection, all) }
            let request = Request(line: lines[0], headers: headers, body: JSON(Data(body)) ?? .null, connection: ObjectIdentifier(connection))
            let steps: [Step] = lock.withLock {
                self.got.append(request)
                if !request.asks {
                    let page = self.pages.first { request.line.contains($0.key + " ") }?.value
                    return page.map { [.head($0.0), .send($0.1)] } ?? [.head(200), .send("{}")]
                }
                return self.script.isEmpty ? [.head(500), .send("no script")] : self.script.removeFirst()
            }
            play(steps[...], connection)
        }
    }

    private func play(_ steps: ArraySlice<Step>, _ connection: NWConnection) {
        guard let step = steps.first else {
            connection.send(content: Data("0\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            return take(connection, Data())
        }
        let rest = steps.dropFirst()
        switch step {
        case .head(let status, let headers):
            let lines = ["HTTP/1.1 \(status) X", "Transfer-Encoding: chunked"] + headers.map { "\($0): \($1)" }
            write(Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8), connection) { self.play(rest, connection) }
        case .send(let text, let size):
            pieces(Data(text.utf8), size, connection) { self.play(rest, connection) }
        case .wait(let seconds):
            queue.asyncAfter(deadline: .now() + seconds) { self.play(rest, connection) }
        case .drop:
            connection.cancel()
        }
    }

    private func pieces(_ data: Data, _ size: Int, _ connection: NWConnection, _ then: @escaping () -> Void) {
        if data.isEmpty { return then() }
        let piece = data.prefix(size)
        write(Data("\(String(piece.count, radix: 16))\r\n".utf8) + piece + Data("\r\n".utf8), connection) {
            self.pieces(Data(data.dropFirst(size)), size, connection, then)
        }
    }

    private func write(_ data: Data, _ connection: NWConnection, _ then: @escaping () -> Void) {
        connection.send(content: data, completion: .contentProcessed { error in
            if error == nil { self.queue.async(execute: then) } else { connection.cancel() }
        })
    }
}
