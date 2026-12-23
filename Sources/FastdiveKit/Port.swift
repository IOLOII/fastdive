import Darwin
import Foundation

/// A socket on this Mac where the helper for calls brings the sound of a call. Only a process
/// that Fastdive has started itself may use it.
@MainActor
public final class Port {
    /// A new call.
    public var onOpen: ((Wire) -> Void)?
    private var source: DispatchSourceRead?
    private let path: String

    public init(path: String) { self.path = path }

    /// `parent` is the process whose children may come in.
    public func open(for parent: pid_t) -> Bool {
        close()
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let name = Array(path.utf8CString)
        guard name.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            Darwin.close(fd)
            return false
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: name.map { UInt8(bitPattern: $0) }) }
        unlink(path)
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, listen(fd, 4) == 0 else {
            Darwin.close(fd)
            return false
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            let new = accept(fd, nil, nil)
            guard new >= 0 else { return }
            guard Self.peer(of: new, comesFrom: parent) else {
                Darwin.close(new)
                return
            }
            MainActor.assumeIsolated {
                guard let self, let onOpen = self.onOpen else { return _ = Darwin.close(new) }
                onOpen(Wire(new))
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        self.source = source
        return true
    }

    public func close() {
        guard source != nil else { return }
        source?.cancel()
        source = nil
        unlink(path)
    }

    nonisolated static func peer(of fd: Int32, comesFrom parent: pid_t) -> Bool {
        var pid = pid_t(0)
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return false }
        for _ in 0..<12 where pid > 1 {
            if pid == parent { return true }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return false }
            pid = pid_t(info.pbi_ppid)
        }
        return false
    }
}

/// The sound of one call in both directions, and a few words about it.
///
/// Each message is a letter, its length in four bytes, and its bytes: "s" is sound in 16-bit
/// samples, "w" is a word such as "ready".
@MainActor
public final class Wire {
    public var onSound: ((Data) -> Void)?
    public var onWord: ((String) -> Void)?
    public var onClose: (() -> Void)?
    private let fd: Int32
    private var source: DispatchSourceRead?
    private var rest = Data()
    private let writer = DispatchQueue(label: "co.velofy.fastdive.wire", qos: .userInteractive)

    public init(_ fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // A helper that hangs must not hold up the sound for ever.
        var most = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &most, socklen_t(MemoryLayout<timeval>.size))
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read() } }
        source.setCancelHandler { [writer] in writer.async { Darwin.close(fd) } }
        source.resume()
        self.source = source
    }

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(fd, &buffer, buffer.count)
        guard count > 0 else { return close() }
        rest.append(contentsOf: buffer[..<count])
        while rest.count >= 5 {
            let head = [UInt8](rest.prefix(5))
            let size = head[1...].reduce(0) { $0 << 8 | Int($1) }
            guard size <= 1 << 20 else { return close() }
            guard rest.count >= 5 + size else { return }
            let body = Data(rest.dropFirst(5).prefix(size))
            rest = Data(rest.dropFirst(5 + size))
            switch head[0] {
            case UInt8(ascii: "s"): onSound?(body)
            case UInt8(ascii: "w"): onWord?(String(decoding: body, as: UTF8.self))
            default: break
            }
        }
    }

    public nonisolated func send(sound: Data) { write("s", sound) }
    public nonisolated func send(word: String) { write("w", Data(word.utf8)) }

    private nonisolated func write(_ kind: Unicode.Scalar, _ body: Data) {
        let size = UInt32(body.count)
        let head = Data([UInt8(ascii: kind), UInt8(size >> 24 & 255), UInt8(size >> 16 & 255), UInt8(size >> 8 & 255), UInt8(size & 255)])
        writer.async { [fd] in
            (head + body).withUnsafeBytes { bytes in
                var done = 0
                while done < bytes.count {
                    let count = Darwin.write(fd, bytes.baseAddress! + done, bytes.count - done)
                    guard count > 0 else { return }
                    done += count
                }
            }
        }
    }

    public func close() {
        guard let source else { return }
        self.source = nil
        source.cancel()
        onClose?()
    }
}
