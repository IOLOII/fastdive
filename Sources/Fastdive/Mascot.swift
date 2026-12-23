import CFastdive
import FastdiveKit
import SwiftUI

/// The mascot, alive.
struct Mascot: View {
    let dive: Dive
    let height: CGFloat
    var rest: Rest?
    /// Where to look, from -1 to 1 each way.
    var look: () -> CGPoint

    var body: some View {
        let resting = rest?.pose
        TimelineView(.animation(minimumInterval: dive.phase == .idle ? 1 / 10 : nil, paused: resting != nil)) { time in
            Canvas { context, size in
                let pose = resting ?? dive.pose(at: time.date.timeIntervalSinceReferenceDate, look: look())
                context.withCGContext { Arrow.draw(pose, in: $0, center: CGPoint(x: size.width / 2, y: size.height / 2), size: size.height * 0.36) }
            }
        }
        // The room around it is for its shadow.
        .frame(width: height / 0.72, height: height / 0.72)
        .accessibilityElement()
        .accessibilityLabel("Fastdive")
    }
}

/// The mascot's pose while it rests. It changes only when there is something new to see, so
/// that a mascot which sits still all day costs next to nothing.
@MainActor
@Observable
final class Rest {
    private(set) var pose: FdPose?

    func take(_ new: FdPose) {
        if let pose, pose.isLike(new) { return }
        pose = new
    }

    func end() {
        if pose != nil { pose = nil }
    }
}

/// A few words beside the mascot.
struct Caption: View {
    let text: String
    var dim = false

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(dim ? 0.65 : 1))
            .lineLimit(10)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(cgColor: Arrow.ink), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}

/// The mascot in the middle of its panel, with its words below it or beside it.
struct CompanionView: View {
    enum Side { case below, right, left }

    let dive: Dive
    let side: Side
    let rest: Rest
    let look: () -> CGPoint

    static let size = CGSize(width: 780, height: 560)
    static let reach: CGFloat = 320
    /// Its height while it works and draws.
    static let small: CGFloat = 38

    private var height: CGFloat { dive.phase == .idle ? 30 : dive.acting || dive.drawn ? Self.small : dive.phase == .listening ? 88 : 62 }

    var body: some View {
        ZStack {
            Mascot(dive: dive, height: height, rest: rest, look: look)
            // What it says waits for its hand.
            if !dive.words.isEmpty, !dive.drawing {
                Caption(text: dive.words, dim: dive.hinting)
                    // New words replace the old ones at once. Else both would show for a moment, in a
                    // bubble that fits neither.
                    .transaction(value: dive.words) { $0.animation = nil }
                    .frame(width: Self.reach, height: 200, alignment: side == .below ? .top : side == .right ? .leading : .trailing)
                    .offset(offset)
                    .transition(.opacity)
            }
        }
        .animation(.spring(duration: 0.35), value: height)
        .animation(.easeOut(duration: 0.12), value: dive.words.isEmpty)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var offset: CGSize {
        let gap = height / 2 + 12
        return switch side {
        case .below: CGSize(width: 0, height: gap + 100)
        case .right: CGSize(width: gap + Self.reach / 2, height: 0)
        case .left: CGSize(width: -gap - Self.reach / 2, height: 0)
        }
    }
}

/// The question before a step that cannot be taken back. Only a click answers yes, because
/// anybody in the room, or a video, can say it.
struct QuestionView: View {
    let dive: Dive
    let question: Dive.Question

    var body: some View {
        VStack(spacing: 14) {
            Mascot(dive: dive, height: 58) { .zero }
                .padding(.vertical, -8)
            VStack(spacing: 5) {
                Text(question.title).font(.system(size: 17, weight: .semibold, design: .rounded))
                if !question.detail.isEmpty {
                    Text(question.detail)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(6)
                }
            }
            .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                button("Don’t", filled: false) { dive.reply(false) }
                button("Yes, go ahead", filled: true) { dive.reply(true) }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: 330)
        .background(Color(cgColor: Arrow.ink), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .padding(36)
    }

    private func button(_ title: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(filled ? Color(cgColor: Arrow.ink) : .white)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(filled ? .white : .white.opacity(0.13), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
