import AppKit
import FastdiveKit
import Observation
import SwiftUI

/// Watches the permissions while the setup window is open.
@MainActor
@Observable
final class Setup {
    private(set) var hands = Rights.hands
    private(set) var eyes = Rights.eyes
    private(set) var ears = Voice.allowed
    private(set) var askedForEyes = false
    @ObservationIgnored private let dive: Dive
    @ObservationIgnored private var timer: Timer?

    init(_ dive: Dive) { self.dive = dive }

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
        if dive.link == .missing || dive.link == .signedOut { dive.recheck() }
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
    let setup: Setup
    let done: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Mascot(dive: dive, height: 96, look: Self.look)
            VStack(spacing: 6) {
                Text("Say it, and it’s done").font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Fastdive uses your own Claude Code, and needs three permissions.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                claude
                Divider()
                row("Microphone", "To hear you while the mascot listens. The sound stays on this Mac.", setup.ears) {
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
            Text("Press Control-Option-D and talk. Escape always stops.")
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

    @ViewBuilder private var claude: some View {
        switch dive.link {
        case .ready:
            row("Claude Code", "Connected, with Sonnet 5.6.", true) {}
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

    private func row(_ title: String, _ detail: String, _ on: Bool, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19))
                .foregroundStyle(on ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(detail)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !on { action() }
        }
        .padding(14)
    }
}
