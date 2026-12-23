import AppKit
import FastdiveKit
import Observation

/// Runs the helper that brings FaceTime calls to this Mac. Its parts are in `line/`.
@MainActor
@Observable
final class Calls {
    enum State: Equatable { case none, starting, on, wrong(String) }

    private(set) var state = State.none
    @ObservationIgnored var onCall: ((Wire) -> Void)?
    /// The person has just finished the setup in Terminal.
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// A test has a folder of its own, so that it leaves the person's line alone.
    static let folder = ProcessInfo.processInfo.environment["FASTDIVE_LINE"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Fastdive/line")
    @ObservationIgnored private let port = Port(path: folder.deletingLastPathComponent().appending(path: "line.sock").path)
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var pipe: Pipe?
    @ObservationIgnored private var again: Task<Void, Never>?
    @ObservationIgnored private var tries = 0

    /// The person went through the setup in Terminal.
    var isSetUp: Bool { FileManager.default.fileExists(atPath: Self.folder.appending(path: ".ready").path) }

    init() {
        port.onOpen = { [weak self] in self?.onCall?($0) }
    }

    /// Puts the parts of this version where they can run, and opens the setup in Terminal.
    func setUp() {
        stop()
        guard copy() else { return state = .wrong("Fastdive could not write its files for calls.") }
        try? FileManager.default.removeItem(at: Self.folder.appending(path: ".ready"))
        let command = Self.folder.appending(path: "Set up calls.command")
        try? "#!/bin/zsh -l\nclear\nexec /bin/zsh -l '\(Self.folder.path)/setup.sh'\n".write(to: command, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
        NSWorkspace.shared.open(command)
        watching?.cancel()
        watching = Task {
            for _ in 0..<1800 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                if isSetUp { return onReady?() ?? () }
            }
        }
    }

    private func copy() -> Bool {
        guard let parts = Bundle.main.url(forResource: "line", withExtension: nil), let names = try? FileManager.default.contentsOfDirectory(atPath: parts.path) else { return false }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for name in names { try Data(contentsOf: parts.appending(path: name)).write(to: Self.folder.appending(path: name), options: .atomic) }
            return true
        } catch {
            NSLog("Fastdive could not copy the parts for calls: %@", error.localizedDescription)
            return false
        }
    }

    func start() {
        guard isSetUp, process == nil else { return }
        state = .starting
        let (p, stdin, stdout) = (Process(), Pipe(), Pipe())
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-l", Self.folder.appending(path: "run.sh").path]
        p.environment = ProcessInfo.processInfo.environment.merging(["FASTDIVE_SOCKET": Self.folder.deletingLastPathComponent().appending(path: "line.sock").path]) { $1 }
        (p.standardInput, p.standardOutput, p.standardError) = (stdin, stdout, FileHandle.nullDevice)
        // The connector tells what happens, one record on each line.
        let lines = Lines { [weak self] batch in
            let records = batch.compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async { MainActor.assumeIsolated { records.forEach { self?.read($0) } } }
        }
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { lines.add(data) }
        }
        p.terminationHandler = { [weak self] old in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(old) } }
        }
        do {
            try p.run()
            (process, pipe) = (p, stdin)
            if !port.open(for: p.processIdentifier) { state = .wrong("Fastdive could not open its socket for calls.") }
        } catch {
            state = .wrong(error.localizedDescription)
        }
    }

    func stop() {
        again?.cancel()
        tries = 0
        port.close()
        let old = process
        (process, state) = (nil, .none)
        old?.terminate()
        pipe = nil
    }

    private func ended(_ old: Process) {
        guard old === process else { return }
        process = nil
        port.close()
        tries += 1
        if case .wrong = state {} else { state = .wrong("The helper for calls stopped. Fastdive tries again.") }
        again = Task {
            // The line may be busy with another call, or the network away.
            try? await Task.sleep(for: .seconds(min(10 * Double(tries), 120)))
            if !Task.isCancelled { start() }
        }
    }

    private func read(_ record: [String: Any]) {
        let code = record["code"] as? String ?? ""
        if let action = record["action"] as? String {
            state = .wrong(action)
        } else if code == "agent_warm" || code == "dev_reconnected" || code.hasPrefix("call_") {
            (state, tries) = (.on, 0)
        } else if ["agent_not_warm", "displaced", "release_failed", "reconnecting"].contains(code) {
            state = .wrong(record["message"] as? String ?? "The line is not ready.")
        }
    }
}
