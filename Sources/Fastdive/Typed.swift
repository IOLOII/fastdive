import AppKit
import Observation
import SwiftUI

/// Somebody at this Mac who types instead of speaking. The same road as a text from a phone line:
/// Dive takes the words and answers through this.
@MainActor
@Observable
final class Typed: Caller {
    struct Line: Identifiable {
        let id = UUID()
        let mine: Bool
        var text: String
    }

    private(set) var lines: [Line] = []
    /// The last line is an answer still being written: what comes next belongs to it.
    @ObservationIgnored private var growing = false

    /// The engine speaks an answer a sentence at a time while it is written, then hands over
    /// the whole text when it is done. Pieces join one bubble, and the finished text replaces
    /// it, instead of the answer showing up a second time under its own pieces.
    func says(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        if growing, let last = lines.indices.last, !lines[last].mine {
            lines[last].text = Self.joined(lines[last].text, words)
        } else {
            lines.append(Line(mine: false, text: words))
            growing = true
        }
    }

    /// It needs a yes or a no.
    func asks(_ question: String, _ detail: String, grave: Bool) {
        growing = false
        var words = question
        if !detail.isEmpty { words += "\n" + detail }
        words += "\n\nType yes or no."
        add(words, mine: false)
    }

    func ends(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if growing, let last = lines.indices.last, !lines[last].mine {
            growing = false
            // Finished words take the place of the pieces that led to them.
            if !words.isEmpty { lines[last].text = words }
            return
        }
        add(words.isEmpty ? "Done." : words, mine: false)
    }

    func mine(_ text: String) {
        growing = false
        add(text, mine: true)
    }

    func note(_ text: String) {
        growing = false
        add(text, mine: false)
    }

    func clear() {
        growing = false
        lines.removeAll()
    }

    private func add(_ text: String, mine: Bool) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        lines.append(Line(mine: mine, text: words))
    }

    /// A space only between two Latin words; Chinese pieces meet without one.
    private static func joined(_ sofar: String, _ next: String) -> String {
        guard let a = sofar.last, let b = next.first, a.isASCII, b.isASCII,
              a.isLetter || a.isNumber || ".,;:!?)]\"".contains(a), b.isLetter || b.isNumber else { return sofar + next }
        return sofar + " " + next
    }
}

/// A small window to talk to Fastdive when speaking is not handy.
struct TypedView: View {
    let dive: Dive
    @Bindable var typed: Typed
    @State private var text = ""
    @FocusState private var writing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if typed.lines.isEmpty {
                            Text("Type what you would say out loud, such as “what is this?”")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(typed.lines) { line in
                            Text(line.text)
                                .font(.system(size: 13, design: .rounded))
                                .textSelection(.enabled)
                                .padding(8)
                                .background(line.mine ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
                                .id(line.id)
                        }
                    }
                }
                .onChange(of: typed.lines.count) { _, _ in
                    if let last = typed.lines.last { scroll.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                TextField("Type what you would say…", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($writing)
                    .onSubmit { send() }
                if dive.phase == .working {
                    Button("Stop") { dive.stop() }
                } else {
                    Button("Send") { send() }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Text(state)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 460, height: 380)
        .onAppear { writing = true }
    }

    private var state: String {
        switch dive.link {
        case .ready: break
        case .checking, .starting: return "Connecting to \(dive.brain.name)…"
        case .missing: return "\(dive.brain.name) needs a setup."
        case .signedOut: return "\(dive.brain.name) is signed out."
        case .offline(let why): return "\(dive.brain.name) does not start. \(why)"
        }
        switch dive.phase {
        case .working: return "Working…"
        default: return "Ready. Typed words go to \(dive.brain.name), the same as speech."
        }
    }

    private func send() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        text = ""
        typed.mine(words)
        if dive.question != nil {
            let low = words.lowercased()
            let yes = ["y", "yes", "ok", "okay", "sure", "go", "好", "是", "对", "可以", "确认", "行"].contains(low)
            dive.reply(yes)
            return
        }
        if let why = dive.take(words, from: typed) { typed.note(why) }
    }
}
