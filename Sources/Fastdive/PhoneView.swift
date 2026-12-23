import FastdiveKit
import Observation
import SwiftUI

/// What the person types to connect a line. It is kept only when it works.
@MainActor
@Observable
final class PhoneForm {
    var project = ""
    var key = ""
    var number = ""
    private(set) var trying = false
    private(set) var problem: String?
    var full: Bool { ![project, key, number].contains("") }

    func connect(_ phone: Phone) {
        guard !trying, full else { return }
        (trying, problem) = (true, nil)
        Task {
            problem = await phone.connect(project: project, key: key, phone: number)
            trying = false
            if problem == nil { (project, key, number) = ("", "", "") }
        }
    }
}

/// The window where the person connects their phone line.
struct PhoneView: View {
    let phone: Phone
    @Bindable var form: PhoneForm

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Call your Mac").font(.system(size: 22, weight: .bold, design: .rounded))
                detail("Text or FaceTime Fastdive from your phone. It does the work on this Mac and answers the same way.")
            }
            VStack(spacing: 0) {
                if phone.ready { line } else { fields }
                if phone.ready {
                    Divider()
                    calls
                }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                detail("It asks you for a yes before it sends, buys or deletes. Text “stop” to stop it.")
                detail("The Mac has to be on and unlocked. Fastdive keeps its screen awake while the line is on.")
                detail("Texts and calls go through Chert, and the sound of a call through LiveKit. Everybody whom you verify on this line at Chert can call your Mac, so verify only yourself.")
            }
        }
        .padding(28)
        .frame(width: 480)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    title("A line at Chert")
                    detail("Get one and verify your phone. Then make a key on the Developer page.")
                }
                Spacer(minLength: 8)
                Link("Get a Line", destination: Chert.home).fixedSize()
            }
            Group {
                TextField("Project ID", text: $form.project)
                SecureField("Project key, starts with ftk_", text: $form.key)
                TextField("Your phone number, such as +1 415 555 0132", text: $form.number).onSubmit { form.connect(phone) }
            }
            .textFieldStyle(.roundedBorder)
            HStack {
                if let problem = form.problem { detail(problem) }
                Spacer(minLength: 8)
                if form.trying { ProgressView().controlSize(.small) } else {
                    Button("Connect") { form.connect(phone) }.disabled(!form.full).fixedSize()
                }
            }
        }
        .padding(14)
    }

    private var line: some View {
        row("Texts", words, phone.state == .on) {
            Button("Remove") { phone.forget() }
        }
    }

    private var words: String {
        switch phone.state {
        case .off: "The line is off. Turn it on in the menu."
        case .checking: "Connecting…"
        case .on: "On. Text your line from \(phone.phone)."
        case .wrong(let why): why
        }
    }

    private var calls: some View {
        let state: String = switch phone.calls.state {
        case .none: phone.calls.isSetUp ? "The line is off." : "This needs Node, and opens Terminal once to sign in."
        case .starting: "Connecting…"
        case .on: "On. FaceTime your line."
        case .wrong(let why): why
        }
        return row("FaceTime calls", state, phone.calls.state == .on) {
            Button("Set Up") { phone.calls.setUp() }
        }
    }

    private func title(_ text: String) -> some View { Text(text).font(.system(size: 14, weight: .semibold, design: .rounded)) }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ name: String, _ more: String, _ on: Bool, @ViewBuilder action: () -> some View) -> some View {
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
            action().fixedSize()
        }
        .padding(14)
    }
}
