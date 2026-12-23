import AppKit
import FastdiveKit
import Observation
import SwiftUI

/// What the person chooses to hear. A key is kept only when it works.
@MainActor
@Observable
final class Speaks {
    static let own = Speaks()

    private(set) var tongue = Tongue.chosen
    private(set) var voice = Tongue.chosen.voice
    /// The voices to choose from.
    private(set) var voices: [(id: String, name: String)] = []
    /// The keychain entry with the key in use.
    private(set) var entry: String?
    /// The person looks at the choice.
    var open = false
    var key = ""
    private(set) var trying = false
    private(set) var problem: String?
    /// The natural voice, and whether it is here.
    private let model = Natural.own
    var pack: Pack { model.pack }
    var lacksPack: Bool { tongue == .natural && pack.state != .here }

    /// Why Fastdive was silent last time.
    var trouble: Trouble? { Mouth.here?.narrator.trouble }
    /// Its key is missing, or no good.
    var lacksKey: Bool { tongue.needsKey && (entry == nil || trouble == .key || trouble == .shut) }

    /// The choice in a line, or what is wrong with it.
    var state: String {
        if tongue == .natural { return natural }
        if lacksKey { return "\(tongue.name) needs a key. Until then you can only read the answers." }
        if let trouble { return "You could only read the last answer. \(trouble.words(tongue.name))" }
        return "A voice from \(tongue.name), with your own key."
    }

    private var natural: String {
        let what = "its voice, \(pack.megabytes) MB, from Hugging Face", until = "Until then you can read its answers."
        switch pack.state {
        case .away: return comes ? "When you press Start, Fastdive gets \(what). \(until)" : "Its voice isn’t on this Mac, so you can only read its answers. You can get \(what)."
        case .coming(let percent): return "Getting \(what). \(percent)% is here. \(until)"
        case .waiting: return "Waiting to get \(what). Your Mac is offline, or its network has a data limit. \(until)"
        case .late(let why): return "Could not get \(what) yet (\(why)). Fastdive tries again by itself. \(until)"
        case .here: break
        }
        if model.broken { return "Its voice does not run on this Mac, so you can only read its answers. You can choose another one." }
        if model.settling { return "Your Mac makes the voice ready. This takes about half a minute, once." }
        if trouble == .foreign { return "It could not say the last answer, because it does not know that language yet." }
        if trouble != nil { return "The voice had a problem, so you could only read the last answer. It comes back by itself." }
        return "One natural voice for all languages. It runs on this Mac, for free."
    }

    /// The natural voice comes by itself, unless the person did not want it.
    private var comes: Bool { tongue == .natural && !pack.unwanted }

    func fetch() { if comes { pack.start() } }

    func look() {
        (entry, voice) = (tongue.entry, tongue.voice)
        voices = tongue.voices
        if !voices.contains(where: { $0.id == voice }) {
            // It is one that the person made.
            if tongue == .elevenlabs { voices.append((voice, "Your own voice")) } else { voice = voices.first?.id ?? "" }
        }
        let now = tongue
        Task {
            let saved = await now.saved()
            if tongue == now, !saved.isEmpty { voices = now.voices + saved }
        }
    }

    func speak(with new: Tongue) {
        Tongue.chosen = new
        if new == .natural { pack.start() } else { pack.drop() }
        (tongue, key, problem) = (new, "", nil)
        use()
    }

    func pick(_ id: String) {
        tongue.voice = id
        use()
        play()
    }

    /// A key for another company than the chosen one switches to that one.
    func tryKey() {
        let (chosen, new) = (tongue, key.trimmingCharacters(in: .whitespacesAndNewlines))
        let now = Tongue.whose(new) ?? chosen
        guard !trying, !new.isEmpty else { return }
        (trying, problem) = (true, nil)
        Task {
            let wrong = await now.test(new)
            trying = false
            guard chosen == tongue else { return }
            problem = wrong ?? (Keychain.own.save(new, as: now.own) ? nil : "The keychain of this Mac did not take the key.")
            if problem == nil {
                speak(with: now)
            }
        }
    }

    func removeKey() {
        Keychain.own.remove(tongue.own)
        use()
    }

    private func use() {
        look()
        Mouth.here?.prepare()
    }

    /// The mouth says it, so that the ear knows that it is Fastdive's own voice.
    func play() {
        guard let mouth = Mouth.here else { return }
        if mouth.busy {
            mouth.hush()
            mouth.onQuiet?()
        }
        Task {
            await mouth.ready()
            mouth.open()
            mouth.say("Okay, that’s done.")
            mouth.say("Your notes are in the folder, and I moved the meeting to three.")
            if Locale.current.region == .india { mouth.say("और Hindi में भी यही आवाज़ है।") }
        }
    }
}

/// The line of the setup window about Fastdive's voice. The choice opens beside it, because the
/// window has to fit on a small screen.
struct SpeaksView: View {
    @Bindable var speaks = Speaks.own

    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                title
                detail(speaks.state)
            }
            Spacer(minLength: 8)
            Button("Choose") { speaks.open = true }
                .popover(isPresented: $speaks.open, arrowEdge: .trailing) { VoicesView(speaks: speaks) }
        }
        .padding(14)
        .onAppear { speaks.look() }
    }
}

/// Everything there is to choose about the voice.
struct VoicesView: View {
    @Bindable var speaks: Speaks

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            title
            Picker("Speaks with", selection: Binding { speaks.tongue } set: { speaks.speak(with: $0) }) {
                ForEach(Tongue.allCases, id: \.self) { Text($0.name) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
            detail(speaks.tongue.goes)
            if speaks.lacksKey { ask } else if speaks.lacksPack { arrival } else { choice }
            if speaks.trouble != nil, !speaks.lacksKey, !speaks.lacksPack { detail(speaks.state) }
        }
        .padding(16)
        .frame(width: 440, alignment: .leading)
        .onAppear { speaks.look() }
    }

    private var choice: some View {
        HStack(spacing: 8) {
            Picker("Voice", selection: Binding { speaks.voice } set: { speaks.pick($0) }) {
                ForEach(speaks.voices, id: \.id) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            .fixedSize()
            Button("Play") { speaks.play() }
            Spacer(minLength: 0)
            if speaks.entry == speaks.tongue.own { Button("Remove Key") { speaks.removeKey() } }
            if speaks.tongue == .natural { Button("Remove") { speaks.pack.remove() } }
        }
    }

    /// How far the natural voice is on its way here.
    @ViewBuilder private var arrival: some View {
        detail(speaks.state)
        HStack(spacing: 8) {
            if case .coming(let percent) = speaks.pack.state { ProgressView(value: Double(percent), total: 100) } else { Spacer(minLength: 0) }
            if speaks.pack.state == .away { Button("Get It") { speaks.pack.get() } } else { Button("Stop") { speaks.pack.remove() } }
        }
    }

    /// A field for a key.
    @ViewBuilder private var ask: some View {
        detail(speaks.problem ?? speaks.trouble?.words(speaks.tongue.name) ?? "Paste your key. It stays in your keychain.")
        HStack(spacing: 8) {
            SecureField("Key", text: $speaks.key).onSubmit { speaks.tryKey() }.textFieldStyle(.roundedBorder)
            if speaks.trying { ProgressView().controlSize(.small) } else { Button("Connect") { speaks.tryKey() }.disabled(speaks.key.isEmpty) }
            if let page = speaks.tongue.page { Link("Get a Key", destination: page) }
        }
    }
}

private let title = Text("Speaks with").font(.system(size: 14, weight: .semibold, design: .rounded))

private func detail(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 12, design: .rounded))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
}
