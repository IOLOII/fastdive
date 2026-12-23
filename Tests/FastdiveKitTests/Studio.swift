import CryptoKit
@testable import FastdiveKit
import Foundation
import Network

/// A company with a voice model, on this Mac. It takes requests over HTTP and over WebSockets, and
/// does with each message what the test says.
final class Studio: @unchecked Sendable {
    /// One connection.
    final class Visit: @unchecked Sendable {
        let line: String
        let headers: [String: String]
        fileprivate(set) var got: [JSON] = []
        /// The other side has hung up.
        fileprivate(set) var gone = false
        fileprivate let connection: NWConnection
        fileprivate var isSocket: Bool { headers["upgrade"] == "websocket" }

        fileprivate init(_ connection: NWConnection, _ head: String) {
            let lines = head.components(separatedBy: "\r\n")
            (self.connection, line) = (connection, lines[0])
            headers = Dictionary(lines.dropFirst().map { line in
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return (parts[0].lowercased(), parts.count > 1 ? parts[1] : "")
            }) { $1 }
        }

        /// A message, or an event of a stream.
        func send(_ event: JSON, after seconds: Double = 0) {
            let data = isSocket ? frame(event.data) : chunk(Data("data: ".utf8) + event.data + Data("\n\n".utf8))
            later(seconds) { self.connection.send(content: data, completion: .contentProcessed { _ in }) }
        }

        /// The whole answer of a stream is there.
        func end(after seconds: Double = 0) { later(seconds) { self.connection.send(content: self.chunk(Data()), completion: .contentProcessed { _ in }) } }
        func drop(after seconds: Double = 0) { later(seconds) { self.connection.cancel() } }

        private func later(_ seconds: Double, _ what: @escaping @Sendable () -> Void) {
            if seconds > 0 { Studio.queue.asyncAfter(deadline: .now() + seconds, execute: what) } else { Studio.queue.async(execute: what) }
        }

        private func chunk(_ data: Data) -> Data { Data("\(String(data.count, radix: 16))\r\n".utf8) + data + Data("\r\n".utf8) }

        private func frame(_ data: Data) -> Data {
            let n = data.count
            let size: [UInt8] = n < 126 ? [UInt8(n)] : n < 65536 ? [126, UInt8(n >> 8), UInt8(n & 255)] : [127] + (0..<8).reversed().map { UInt8(n >> ($0 * 8) & 255) }
            return Data([0x81] + size) + data
        }
    }

    fileprivate static let queue = DispatchQueue(label: "studio")
    private let lock = NSLock()
    private let listener: NWListener
    private var all: [Visit] = []
    private let status: Int
    private let take: @Sendable (Visit, JSON) -> Void

    var visits: [Visit] { lock.withLock { all } }
    func url(_ scheme: String) -> URL { URL(string: "\(scheme)://127.0.0.1:\(listener.port!.rawValue)")! }

    /// With another status than 200, nobody gets in.
    init(status: Int = 200, _ take: @escaping @Sendable (Visit, JSON) -> Void) async throws {
        (self.status, self.take) = (status, take)
        let parameters = NWParameters.tcp
        // Nobody else can reach it.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: Self.queue)
            greet(connection, Data())
        }
        await withCheckedContinuation { up in
            listener.stateUpdateHandler = { if case .ready = $0 { up.resume() } }
            listener.start(queue: Self.queue)
        }
        listener.stateUpdateHandler = nil
    }

    deinit { listener.cancel() }

    private func greet(_ connection: NWConnection, _ before: Data, after last: Visit? = nil) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, end, error in
            if end || error != nil { last?.gone = true }
            guard let self, let data, error == nil else { return connection.cancel() }
            let bytes = before + data
            guard let gap = bytes.range(of: Data("\r\n\r\n".utf8)) else { return greet(connection, bytes) }
            let visit = Visit(connection, String(decoding: bytes[..<gap.lowerBound], as: UTF8.self))
            lock.withLock { self.all.append(visit) }
            var head = ["HTTP/1.1 \(status) X", "Content-Type: text/event-stream", "Transfer-Encoding: chunked"]
            if status != 200 {
                head = ["HTTP/1.1 \(status) X", "Content-Length: 0"]
            } else if visit.isSocket {
                let hash = Insecure.SHA1.hash(data: Data("\(visit.headers["sec-websocket-key"]!)258EAFA5-E914-47DA-95CA-C5AB0DC85B11".utf8))
                head = ["HTTP/1.1 101 X", "Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Accept: \(Data(hash).base64EncodedString())"]
            }
            connection.send(content: Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8), completion: .contentProcessed { _ in })
            read(visit, Data(bytes[gap.upperBound...]))
        }
    }

    private func read(_ visit: Visit, _ bytes: Data) {
        var bytes = bytes
        while let message = visit.isSocket ? Self.message(&bytes) : Self.body(&bytes, visit) {
            visit.got.append(message)
            take(visit, message)
        }
        // The next request over the same connection.
        if !visit.isSocket, !visit.got.isEmpty { return greet(visit.connection, bytes, after: visit) }
        let rest = bytes
        visit.connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, end, error in
            if end || error != nil { visit.gone = true }
            guard let self, let data, error == nil else { return visit.connection.cancel() }
            read(visit, rest + data)
        }
    }

    private static func body(_ bytes: inout Data, _ visit: Visit) -> JSON? {
        guard visit.got.isEmpty, bytes.count >= Int(visit.headers["content-length"] ?? "0")! else { return nil }
        defer { bytes = Data() }
        return JSON(bytes) ?? .null
    }

    /// The next text in what a client sent. Its bytes are masked, and all else but text is dropped.
    private static func message(_ bytes: inout Data) -> JSON? {
        while true {
            let b = [UInt8](bytes)
            guard b.count >= 6 else { return nil }
            let short = Int(b[1] & 127), more = short == 126 ? 2 : short == 127 ? 8 : 0
            guard b.count >= 6 + more else { return nil }
            let size = more == 0 ? short : b[2..<2 + more].reduce(0) { $0 << 8 | Int($1) }, start = 6 + more
            guard b.count >= start + size else { return nil }
            let mask = b[2 + more..<start].map { $0 }
            let text = Data(b[start..<start + size].enumerated().map { $1 ^ mask[$0 % 4] })
            bytes = Data(b[(start + size)...])
            if b[0] & 15 == 1 { return JSON(text) ?? .null }
        }
    }
}

/// Sound as it goes over a wire.
func pcm(_ samples: [Int16]) -> Data { samples.withUnsafeBytes { Data($0) } }

/// The same in pieces of these sizes, which do not care where a sample ends.
func pieces(_ data: Data, _ size: Int) -> [String] {
    stride(from: 0, to: data.count, by: size).map { data[$0..<min($0 + size, data.count)].base64EncodedString() }
}
