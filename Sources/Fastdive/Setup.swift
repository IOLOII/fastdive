import AppKit
import FastdiveKit
import Observation
import SwiftUI

/// Watches the permissions while the setup window is open, and tries keys.
@MainActor
@Observable
final class Setup {
    private(set) var hands = Rights.hands
    private(set) var eyes = Rights.eyes
    private(set) var ears = Voice.allowed
    private(set) var askedForEyes = false
    /// A key while the person pastes it. It is kept only when it works.
    var key = ""
    private(set) var trying = false
    /// What was wrong with the key.
    private(set) var problem: String?
    /// The models that Claude Code's own settings list to choose from.
    private(set) var claudeModels: [ClaudeCode.Model] = []
    /// The model chosen for Claude Code. Empty: the one in its own settings.
    private(set) var claudeModel = ""
    @ObservationIgnored private let dive: Dive
    @ObservationIgnored private var timer: Timer?

    init(_ dive: Dive) {
        self.dive = dive
        claudeModel = dive.claudeModelChoice
        claudeModels = ClaudeCode.models()
    }

    func open() {
        look()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
    }

    private func look() {
        hands = Rights.hands
        eyes = Rights.eyes
        ears = Voice.allowed
        claudeModel = dive.claudeModelChoice
        claudeModels = ClaudeCode.models()
        if dive.link == .missing || dive.link == .signedOut { dive.recheck() }
    }

    /// Another model for Claude Code. The session starts over with it.
    func chooseModel(_ id: String) {
        claudeModel = id
        guard id != dive.claudeModelChoice else { return }
        dive.claudeModelChoice = id
    }

    func think(with brain: Brain) {
        (key, problem) = ("", nil)
        dive.brain = brain
    }

    /// A key for another provider than the chosen one switches to that one.
    func tryKey() {
        let (chosen, new) = (dive.brain, key.trimmingCharacters(in: .whitespacesAndNewlines))
        let brain = Brain.whose(new) ?? chosen
        guard !trying, !new.isEmpty else { return }
        (trying, problem) = (true, nil)
        Task {
            let wrong = await brain.test(new)
            trying = false
            guard chosen == dive.brain else { return }
            problem = wrong ?? (Keychain.own.save(new, as: brain.rawValue) ? nil : "The keychain of this Mac did not take the key.")
            if problem == nil {
                key = ""
                if brain == chosen { dive.reconnect() } else { dive.brain = brain }
            }
        }
    }

    func removeKey() {
        problem = nil
        Keychain.own.remove(dive.brain.rawValue)
        dive.reconnect()
    }

    func allowEyes() {
        askedForEyes = true
        Rights.askForEyes()
    }

    /// Runs a command where the person can see it.
    func terminal(_ command: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Fastdive setup.command")
        try? "#!/bin/zsh -l\nclear\n\(command)\n".write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }

    /// macOS gives an app the right to see the screen only when the app starts.
    func reopen() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// What Fastdive needs before it can work.
struct SetupView: View {
    let dive: Dive
    @Bindable var setup: Setup
    let done: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Mascot(dive: dive, height: 80, look: Self.look)
            VStack(spacing: 6) {
                Text("Say it, and it’s done").font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Choose what Fastdive thinks with, and give it three permissions.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                choice
                Divider()
                if dive.brain == .code { claude } else { online }
                Divider()
                SpeaksView()
                Divider()
                row("Microphone", "Microphone and on-device speech recognition. The sound stays on this Mac.", setup.ears) {
                    Button("Allow") { Voice.askToListen() }
                }
                Divider()
                row("Accessibility", "To read the controls, move the pointer and type.", setup.hands) {
                    Button("Allow") { Rights.askForHands() }
                }
                Divider()
                row("Screen Recording", setup.askedForEyes ? "Turn it on for Fastdive, then reopen Fastdive." : "To see what is on the screen when you ask.", setup.eyes) {
                    if setup.askedForEyes { Button("Reopen") { setup.reopen() } } else { Button("Allow") { setup.allowEyes() } }
                }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button(action: done) { Text("Start").frame(width: 150) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!(dive.link == .ready && setup.hands && setup.eyes && setup.ears))
            Text("Say “Fastdive” and what you want. Escape always stops.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 480)
    }

    /// Toward the pointer.
    private static func look() -> CGPoint {
        guard let window = NSApp.keyWindow?.frame else { return .zero }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: (mouse.x - window.midX) / 400, y: (window.maxY - 90 - mouse.y) / 400)
    }

    private var choice: some View {
        VStack(alignment: .leading, spacing: 9) {
            title("Thinks with")
            Picker("Thinks with", selection: Binding { dive.brain } set: { setup.think(with: $0) }) {
                ForEach(Brain.allCases, id: \.self) { Text($0.name) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            detail(dive.brain.goes)
            if dive.brain == .code { modelPicker }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    /// The model Claude Code is told to use: the one from its own settings, or any of the
    /// models that those settings list to choose from.
    private var modelPicker: some View {
        let saved = ClaudeCode.savedModel()
        return HStack(spacing: 8) {
            Text("Model")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Picker("Model", selection: Binding { setup.claudeModel } set: { setup.chooseModel($0) }) {
                Text(saved.map { "From Claude Code settings — \($0)" } ?? "Claude Code default").tag("")
                ForEach(setup.claudeModels) { option in
                    Text(option.label + (option.note.isEmpty ? "" : " · \(option.note)")).tag(option.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            Spacer(minLength: 0)
        }
    }

    /// The state of a key, or a field for one.
    @ViewBuilder private var online: some View {
        let brain = dive.brain
        switch dive.link {
        case .ready:
            row(brain.name, "Connected, with \(brain.model).", true, stays: true) { Button("Remove Key") { setup.removeKey() } }
        case .checking, .starting:
            row(brain.name, "Connecting…", false) { ProgressView().controlSize(.small) }
        default:
            let ask = dive.link == .signedOut ? "Your key does not work any more. Paste another one." : "Paste your key. It stays in your keychain."
            row(brain.name, setup.problem ?? ask, false) {
                if let page = brain.page { Link("Get a Key", destination: page) }
            }
            HStack(spacing: 8) {
                SecureField("Key", text: $setup.key).onSubmit { setup.tryKey() }
                if setup.trying {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Connect") { setup.tryKey() }.disabled(setup.key.isEmpty)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(EdgeInsets(top: 0, leading: 45, bottom: 14, trailing: 14))
        }
    }

    @ViewBuilder private var claude: some View {
        switch dive.link {
        case .ready:
            row("Claude Code", "Connected, with \(dive.claudeModelInUse ?? "its own model").", true) {}
        case .checking, .starting:
            row("Claude Code", "Connecting…", false) { ProgressView().controlSize(.small) }
        case .missing:
            row("Claude Code", "Not on this Mac yet. This runs Anthropic’s installer in Terminal.", false) {
                Button("Install") { setup.terminal(ClaudeCode.install) }
            }
        case .signedOut:
            row("Claude Code", "Sign in with your Claude account, in Terminal.", false) {
                Button("Sign In") { setup.terminal(dive.signIn) }
            }
        case .offline(let why):
            row("Claude Code", why.isEmpty ? "It does not start." : why, false) {
                Button("Try Again") { dive.connect() }
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold, design: .rounded))
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, design: .rounded))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The button goes when the thing is done, unless it stays.
    private func row(_ name: String, _ more: String, _ on: Bool, stays: Bool = false, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19))
                .foregroundStyle(on ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            VStack(alignment: .leading, spacing: 2) {
                title(name)
                detail(more)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if !on || stays { action().fixedSize() }
        }
        .padding(14)
    }
}
