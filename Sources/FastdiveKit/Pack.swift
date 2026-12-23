import CryptoKit
import Foundation
import Observation

/// The files of the natural voice. With them the app would be fifty times as big, so Fastdive gets
/// them once, from Hugging Face, and keeps them on this Mac.
@MainActor
@Observable
public final class Pack {
    struct File: Sendable {
        let path: String
        let size: Int
        let hash: String

        init(_ path: String, _ size: Int, _ hash: String) { (self.path, self.size, self.hash) = (path, size, hash) }
    }

    public enum State: Equatable {
        /// It is not here, and nobody gets it.
        case away
        /// So many percent of it are here.
        case coming(Int)
        /// There is no network, or only one that costs money or has a data limit.
        case waiting
        /// It did not come. There is another try later.
        case late(String)
        case here
    }

    public internal(set) var state = State.away
    /// All of it is here.
    @ObservationIgnored var onHere: (() -> Void)?
    /// Where the files are, once all of them are good.
    @ObservationIgnored let folder: URL
    /// Where they gather until then.
    @ObservationIgnored private let half: URL
    @ObservationIgnored private let home: URL
    @ObservationIgnored let source: URL
    @ObservationIgnored let files: [File]
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private var getting: Task<Void, Never>?
    /// Counts the tries, so that an old one changes nothing any more.
    @ObservationIgnored private var run = 0

    init(_ files: [File], from source: URL, in home: URL, name: String, settings: UserDefaults = .standard) {
        (self.files, self.source, self.home, self.settings) = (files, source, home, settings)
        folder = home.appending(path: name)
        half = home.appending(path: name + ".half")
        if files.allSatisfy({ Self.size(folder.appending(path: $0.path)) == $0.size }) { state = .here }
    }

    /// How big it is, in megabytes.
    public var megabytes: Int { files.reduce(0) { $0 + $1.size } / 1_000_000 }

    /// The person did not want it, so it does not come by itself.
    public private(set) var unwanted: Bool {
        get { settings.bool(forKey: "voice.natural.off") }
        set { settings.set(newValue, forKey: "voice.natural.off") }
    }

    // MARK: Getting it

    /// Gets it, unless the person stopped or removed it.
    public func start() { if !unwanted { get() } }

    /// Gets it because the person says so, and goes on where it ended.
    public func get() {
        unwanted = false
        guard getting == nil, state != .here else { return }
        run += 1
        state = .coming(share(0))
        getting = Task { [run] in
            var pause = 5.0
            while !Task.isCancelled {
                do {
                    try await bring(run)
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    state = .late(Self.why(error))
                }
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 4, 3600)
            }
        }
    }

    /// Leaves nothing of it on this Mac, and does not get it again by itself.
    public func remove() {
        unwanted = true
        drop()
        try? FileManager.default.removeItem(at: folder)
        state = .away
    }

    /// Ends a try, and throws away what it got so far.
    public func drop() {
        guard state != .here else { return }
        run += 1
        getting?.cancel()
        getting = nil
        try? FileManager.default.removeItem(at: half)
        state = .away
    }

    private func bring(_ run: Int) async throws {
        var before = 0
        let porter = Porter { [weak self] news in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == run, self.getting != nil else { return }
                    let now = news.map { State.coming(self.share(before + $0)) } ?? .waiting
                    if self.state != now { self.state = now }
                }
            }
        }
        defer { porter.close() }
        for file in files {
            let place = half.appending(path: file.path), part = place.appendingPathExtension("part")
            // A file gets its name when it was found to be good.
            if Self.size(place) != file.size {
                try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await porter.get(source.appending(path: file.path), to: part, size: file.size)
                let good = await Self.isGood(part, file)
                try Task.checkCancellation()
                guard good else {
                    try? FileManager.default.removeItem(at: part)
                    throw Trouble.odd("a file arrived damaged")
                }
                try? FileManager.default.removeItem(at: place)
                try FileManager.default.moveItem(at: part, to: place)
            }
            before += file.size
        }
        try Task.checkCancellation()
        // What an older Fastdive got goes too.
        for old in try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil) where old.lastPathComponent != half.lastPathComponent {
            try FileManager.default.removeItem(at: old)
        }
        try FileManager.default.moveItem(at: half, to: folder)
        // It can come again at any time, so no backup needs it.
        var place = home, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        getting = nil
        state = .here
        onHere?()
    }

    private static func why(_ error: Error) -> String {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return "this Mac is full" }
        if case .odd(let code) = error as? Trouble { return code }
        return error is Trouble ? "the connection broke" : "error \((error as NSError).code)"
    }

    /// The part of all bytes that is here, in percent.
    private func share(_ bytes: Int) -> Int { bytes * 100 / max(files.reduce(0) { $0 + $1.size }, 1) }

    /// Reads all of it again. When something is wrong with it, it goes and comes new.
    func isGood() async -> Bool {
        for file in files where await !Self.isGood(folder.appending(path: file.path), file) {
            try? FileManager.default.removeItem(at: folder)
            state = .away
            start()
            return false
        }
        return true
    }

    private nonisolated static func size(_ file: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int }

    @concurrent private nonisolated static func isGood(_ place: URL, _ file: File) async -> Bool {
        guard size(place) == file.size, let data = try? Data(contentsOf: place, options: .alwaysMapped) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == file.hash
    }
}

/// Gets files, one at a time. When one is there in part, it gets the rest.
private final class Porter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// Hears how many bytes of a file are here, or nil while there is no network for them.
    private let onNews: @Sendable (Int?) -> Void
    private let queue = OperationQueue()
    private var session: URLSession!
    // These belong to the queue.
    private var out: FileHandle?
    private var (count, size, told) = (0, 0, 0)
    private var trouble: Error?
    private var done: CheckedContinuation<Void, Error>?

    init(_ onNews: @escaping @Sendable (Int?) -> Void) {
        self.onNews = onNews
        super.init()
        queue.maxConcurrentOperationCount = 1
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpAdditionalHeaders = ["User-Agent": "Fastdive"]
        // So much is not for a phone's hotspot, or for a network where the person saves data.
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.waitsForConnectivity = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    func close() { session.invalidateAndCancel() }

    func get(_ url: URL, to file: URL, size: Int) async throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        var here = Int(try out.seekToEnd())
        if here == size { return }
        if here > size {
            try out.truncate(atOffset: 0)
            here = 0
        }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if here > 0 { request.setValue("bytes=\(here)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                queue.addOperation { [self, here] in
                    (self.out, count, self.size, told, trouble, self.done) = (out, here, size, here, nil, done)
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) { onNews(nil) }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            // Whoever does not know how to send the rest sends all of it.
            if status != 206 {
                try out?.truncate(atOffset: 0)
                count = 0
            }
            guard status == 200 || status == 206 else { throw Trouble.odd("error \(status)") }
            completionHandler(.allow)
        } catch {
            trouble = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard trouble == nil else { return }
        count += data.count
        do {
            guard count <= size else { throw Trouble.odd("a file arrived damaged") }
            try out?.write(contentsOf: data)
        } catch {
            trouble = error
            return dataTask.cancel()
        }
        guard count - told > 500_000 || count == size else { return }
        told = count
        onNews(count)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let wrong = trouble ?? (error == nil && count == size ? nil : Trouble.broken)
        out = nil
        done?.resume(with: wrong.map { .failure($0) } ?? .success(()))
        done = nil
    }
}
