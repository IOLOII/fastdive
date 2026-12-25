import Foundation

/// The Claude Code CLI on this Mac: where it is, whether it is signed in, and one session.
public enum ClaudeCode {
    public static let install = "curl -fsSL https://claude.ai/install.sh | bash"

    public enum State: Equatable, Sendable { case checking, missing, signedOut, ready }

    /// The usual places first. Asking the login shell costs a moment, so that comes last.
    public static func find() -> String? {
        let home = NSHomeDirectory()
        let places = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                      "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude",
                      "\(home)/.volta/bin/claude"]
        if let found = places.first(where: FileManager.default.isExecutableFile) { return found }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let said = run(shell, ["-lic", "whence -p claude || type -P claude"], timeout: 6).out
        return said.split(separator: "\n").map(String.init).last { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whether the CLI is there and signed in.
    public static func check() -> (state: State, means: String?) {
        guard let path = find() else { return (.missing, nil) }
        let (status, out) = run(path, ["auth", "status"], timeout: 10)
        let json = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any]
        // An old CLI without this command counts as ready: the session itself will tell.
        let signedIn = json?["loggedIn"] as? Bool ?? (status == 0 || json == nil)
        return (signedIn ? .ready : .signedOut, path)
    }

    /// The person's own Claude Code settings, ~/.claude/settings.json, where a proxy or a key,
    /// the model and the list of models to choose from usually live.
    private static func settings() -> [String: Any] {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: file),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return root
    }

    /// The environment kept in those settings. A session here runs with no setting sources, so
    /// it has to be handed over this way or Claude Code says it is not logged in.
    static func saved() -> [String: String] {
        let env = settings()["env"] as? [String: Any] ?? [:]
        return env.compactMapValues { $0 as? String }
    }

    /// A model that the person's own Claude Code offers to choose from.
    public struct Model: Equatable, Sendable, Identifiable {
        /// What `--model` takes.
        public let id: String
        public let label: String
        public let note: String
    }

    /// The model Claude Code itself is set to use (`model`, or `env.ANTHROPIC_MODEL`).
    /// nil when its settings leave the choice to the CLI.
    public static func savedModel() -> String? {
        let root = settings()
        if let model = root["model"] as? String, !model.isEmpty { return model }
        let env = root["env"] as? [String: Any]
        return (env?["ANTHROPIC_MODEL"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The models listed in Claude Code's own model picker (`modelPicker.options`).
    public static func models() -> [Model] {
        guard let picker = settings()["modelPicker"] as? [String: Any],
              let options = picker["options"] as? [[String: Any]] else { return [] }
        return options.compactMap { option in
            guard let model = option["model"] as? String, !model.isEmpty else { return nil }
            let label = (option["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? model
            return Model(id: model, label: label, note: option["description"] as? String ?? "")
        }
    }

    /// The app's own environment, less what belongs to a Claude Code session that started it.
    static func environment(for path: String, adding more: [String: String] = [:]) -> [String: String] {
        let kept = ["CLAUDE_CONFIG_DIR", "CLAUDE_CODE_OAUTH_TOKEN"]
        var env = ProcessInfo.processInfo.environment.filter { name, _ in
            !name.hasPrefix("CLAUDE") || kept.contains(name) || name.hasPrefix("CLAUDE_CODE_USE_")
        }
        let folder = (path as NSString).deletingLastPathComponent
        env["PATH"] = "\(folder):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["TERM"] = "dumb"
        for (name, value) in saved() where env[name] == nil { env[name] = value }
        return env.merging(more) { $1 }
    }

    private static func run(_ path: String, _ arguments: [String], timeout: Double) -> (status: Int32, out: String) {
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.environment = environment(for: path)
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, "") }
        let guardian = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: guardian)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guardian.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// One running `claude`, spoken to line by line over its own pipes.
@MainActor
public final class ClaudeSession: Session {
    private let path: String
    private var process: Process?
    private var input: FileHandle?
    private let writer = DispatchQueue(label: "co.velofy.fastdive.write")
    /// Counts processes, so that the end of an old one is not taken for the end of the new one.
    private var run = 0
    public var onLine: ((Data) -> Void)?
    public var onClose: ((String) -> Void)?

    public init(path: String) {
        self.path = path
        // Writing to a process that just died must not take the app with it.
        signal(SIGPIPE, SIG_IGN)
    }

    public func start(arguments: [String], environment: [String: String]) {
        stop()
        run += 1
        let run = run
        let p = Process()
        let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.environment = ClaudeCode.environment(for: path, adding: environment)
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        (p.standardInput, p.standardOutput, p.standardError) = (stdin, stdout, stderr)

        let complaint = Complaint(stderr.fileHandleForReading)
        stderr.fileHandleForReading.readabilityHandler = { if !complaint.read() { $0.readabilityHandler = nil } }
        let lines = Lines { [weak self] batch in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == run else { return }
                    batch.forEach { self.onLine?($0) }
                }
            }
        }
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { lines.add(data) }
        }
        p.terminationHandler = { [weak self] _ in
            stderr.fileHandleForReading.readabilityHandler = nil
            // Its last words can still be in the pipe.
            _ = complaint.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == run else { return }
                    self.process = nil
                    self.input = nil
                    self.onClose?(complaint.text)
                }
            }
        }
        do {
            try p.run()
            process = p
            input = stdin.fileHandleForWriting
        } catch {
            let why = error.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onClose?(why) } }
        }
    }

    public func send(_ line: Data) {
        guard let input else { return }
        writer.async { try? input.write(contentsOf: line + Data([10])) }
    }

    public func stop() {
        run += 1
        process?.terminate()
        process = nil
        input = nil
    }
}

/// The last words that a process wrote to its error output.
private final class Complaint: @unchecked Sendable {
    private let lock = NSLock()
    private let pipe: FileHandle
    private var data = Data()

    init(_ pipe: FileHandle) {
        self.pipe = pipe
        // Another process can keep the pipe open for longer, and nobody waits for that one.
        _ = fcntl(pipe.fileDescriptor, F_SETFL, O_NONBLOCK)
    }

    /// Takes all that is there by now. The answer is whether more can come.
    func read() -> Bool {
        lock.withLock {
            var part = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(pipe.fileDescriptor, &part, part.count)
                guard count > 0 else { return count < 0 && [EAGAIN, EINTR].contains(errno) }
                data = (data + part.prefix(count)).suffix(2000)
            }
        }
    }

    var text: String { lock.withLock { String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
}
