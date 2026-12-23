import AppKit
import FastdiveKit
import SwiftUI

/// One movement of the pen: a line, a letter, or the gap between two words.
struct Stroke {
    enum Shape {
        /// The edge around a line keeps it readable on anything.
        case line(ink: Path, edge: Path)
        case letter(Path)
        case gap
    }

    let shape: Shape
    /// Where the tip goes, in even steps.
    let way: [CGPoint]
    let start, end: TimeInterval

    /// How far the pen is, from 0 to 1. It starts and ends a line gently.
    func part(at time: TimeInterval) -> Double {
        let t = min(max((time - start) / (end - start), 0), 1)
        if case .line = shape { return 0.4 * t + 0.6 * t * t * (3 - 2 * t) }
        return t
    }

    func tip(at time: TimeInterval) -> CGPoint {
        let at = part(at: time) * Double(way.count - 1)
        let (a, b) = (way[Int(at)], way[min(Int(at) + 1, way.count - 1)])
        let more = at - at.rounded(.down)
        return CGPoint(x: a.x + (b.x - a.x) * more, y: a.y + (b.y - a.y) * more)
    }
}

/// What the pen draws without a new thought: a shape, or one line of words.
struct Drawing: Identifiable {
    struct Color: Equatable { let ink, edge: SwiftUI.Color }

    let id: Int
    let color: Color
    /// The size of its letters. A shape has none.
    var size: CGFloat = 0
    /// It only points at something, and goes when that is done.
    let points: Bool
    var strokes: [Stroke]
    let bounds: CGRect

    var start: TimeInterval { strokes.first?.start ?? 0 }
    var end: TimeInterval { strokes.last?.end ?? 0 }

    func isNear(_ p: CGPoint) -> Bool {
        guard bounds.contains(p) else { return false }
        return size > 0 || strokes.contains { $0.way.contains { hypot($0.x - p.x, $0.y - p.y) < 24 } }
    }

    /// Draws as much as there is at `time`: the ink, or the edge that lies under all ink.
    func draw(in c: GraphicsContext, at time: TimeInterval, edge: Bool) {
        let paint = GraphicsContext.Shading.color(edge ? color.edge : color.ink)
        // The letters of the font are thinner than a marker. Their edge covers the text of a page.
        let width = size * 0.03 + (edge ? Line.edge * 2 + size * 0.09 : 0)
        for stroke in strokes {
            guard time > stroke.start else { return }
            let part = stroke.part(at: time)
            switch stroke.shape {
            case .gap: break
            case .line(let ink, let rim):
                c.fill(part < 1 ? Line.path(stroke.way, part: part, edge: edge) : edge ? rim : ink, with: paint)
            case .letter(let letter):
                var c = c
                if part < 1 {
                    // The front leans like the writing.
                    let (b, x) = (letter.boundingRect.insetBy(dx: -6, dy: -6), stroke.tip(at: time).x)
                    c.clip(to: Path { p in
                        p.addLines([CGPoint(x: b.minX, y: b.minY), CGPoint(x: x + b.height * 0.12, y: b.minY), CGPoint(x: x - b.height * 0.12, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)])
                    })
                }
                c.fill(letter, with: paint)
                c.stroke(letter, with: paint, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// The shape of a line from a soft marker: it swells and thins a little, and ends lightly.
enum Line {
    static let width: CGFloat = 4.6
    static let edge: CGFloat = 2.2

    static func path(_ way: [CGPoint], part: Double = 1, edge: Bool) -> Path {
        let at = part * Double(way.count - 1)
        let whole = Int(at)
        var points = Array(way.prefix(whole + 1))
        if whole + 1 < way.count {
            let (a, b, more) = (way[whole], way[whole + 1], at - Double(whole))
            points.append(CGPoint(x: a.x + (b.x - a.x) * more, y: a.y + (b.y - a.y) * more))
        }
        func radius(_ i: Int) -> CGFloat {
            // Lines are given in steps of 5 points. The end is thin only when the pen gets there.
            let (into, out) = (min(CGFloat(i) / 3, 1), min(CGFloat(way.count - 1 - i) / 7, 1))
            let press = (0.8 + 0.2 * into) * (0.62 + 0.38 * out) * (1 + 0.09 * sin(CGFloat(i) * 0.23 + way[0].x))
            return width / 2 * press + (edge ? Self.edge : 0)
        }
        /// Which way it goes between two points, turned to the side.
        func side(_ i: Int) -> CGPoint {
            let (a, b) = (points[i], points[i + 1]), far = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            return CGPoint(x: (b.y - a.y) / far, y: (a.x - b.x) / far)
        }
        return Path { p in
            // One outline for each part between two corners. A round end closes it, and all of
            // them turn the same way, so that parts that overlap never cut a hole.
            var (left, right) = ([CGPoint](), [CGPoint]())
            func put(_ i: Int, _ n: CGPoint) {
                let r = radius(i)
                left.append(CGPoint(x: points[i].x + n.x * r, y: points[i].y + n.y * r))
                right.append(CGPoint(x: points[i].x - n.x * r, y: points[i].y - n.y * r))
            }
            func dot(_ i: Int) { p.addEllipse(in: CGRect(x: points[i].x, y: points[i].y, width: 0, height: 0).insetBy(dx: -radius(i), dy: -radius(i))) }
            dot(0)
            for i in 0..<points.count - 1 {
                let n = side(i)
                if left.isEmpty { put(i, n) }
                let next = i + 2 < points.count ? side(i + 1) : n
                let corner = n.x * next.x + n.y * next.y < 0.8
                let both = hypot(n.x + next.x, n.y + next.y)
                put(i + 1, corner ? n : CGPoint(x: (n.x + next.x) / both, y: (n.y + next.y) / both))
                if corner || i + 2 == points.count {
                    p.addLines(left + right.reversed())
                    p.closeSubpath()
                    dot(i + 1)
                    (left, right) = ([], [])
                }
            }
        }
    }
}

/// Words in handwriting, laid out from 0, 0.
struct Handwriting {
    struct Letter {
        let path: Path?
        let from, to: CGFloat
    }

    private(set) var lines: [[Letter]] = []
    private(set) var size = CGSize.zero
    private(set) var leading: CGFloat

    init(_ text: String, size em: CGFloat, width: CGFloat) {
        leading = em * 1.2
        // Emoji are pictures and not writing.
        let text = String(text.filter { !($0.unicodeScalars.first?.properties.isEmojiPresentation ?? false) })
        // Other scripts get the fonts that macOS has for them. For Hindi that one would be too heavy.
        let hindi = CTFontDescriptorCreateWithNameAndSize("KohinoorDevanagari-Regular" as CFString, em)
        let look = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: "BradleyHandITCTT-Bold", kCTFontCascadeListAttribute: [hindi]] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(look, em, nil)
        var random = Wobble(seed: UInt64(text.utf8.count))
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = NSAttributedString(string: String(part), attributes: [.font: font])
            let setter = CTTypesetterCreateWithAttributedString(words)
            var at = 0
            repeat {
                let count = CTTypesetterSuggestLineBreak(setter, at, width)
                let line = CTTypesetterCreateLine(setter, CFRange(location: at, length: count))
                let base = em * 0.8 + CGFloat(lines.count) * leading
                lines.append(Self.letters(line, hand: font, base: base, em: em, &random))
                self.size.width = max(self.size.width, CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
                at += count
            } while at < words.length
        }
        self.size.height = em * 1.05 + CGFloat(lines.count - 1) * leading
    }

    private static func letters(_ line: CTLine, hand: CTFont, base: CGFloat, em: CGFloat, _ random: inout Wobble) -> [Letter] {
        var out: [Letter] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var (glyphs, places, widths) = ([CGGlyph](repeating: 0, count: count), [CGPoint](repeating: .zero, count: count), [CGSize](repeating: .zero, count: count))
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &places)
            CTRunGetAdvances(run, CFRange(), &widths)
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            // No two letters of a hand are the same. In other scripts they hang together, so they stay.
            let loose: CGFloat = CTFontCopyPostScriptName(font) == CTFontCopyPostScriptName(hand) ? 1 : 0
            for i in 0..<count {
                let (x, scale) = (places[i].x, 1 + 0.035 * random.next() * loose)
                var to = CGAffineTransform(translationX: x, y: base - places[i].y + em * (0.018 * random.next() * loose + 0.012 * sin(x / em)))
                    .rotated(by: 0.028 * random.next() * loose).scaledBy(x: scale, y: -scale)
                let path = CTFontCreatePathForGlyph(font, glyphs[i], &to).flatMap { $0.isEmpty ? nil : Path($0) }
                out.append(Letter(path: path, from: path?.boundingRect.minX ?? x, to: path?.boundingRect.maxX ?? x + widths[i].width))
            }
        }
        return out
    }
}

/// Small numbers from -1 to 1 that are the same each time.
struct Wobble {
    var seed: UInt64

    mutating func next() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 40 % 2001) / 1000 - 1
    }
}

/// Everything that Fastdive has drawn on the screen, and the pen that draws it.
@MainActor
@Observable
final class Ink {
    private(set) var drawings: [Drawing] = [] { didSet { onChange?() } }
    /// The pen is at work.
    private(set) var moving = false
    /// The display with the drawings, in the coordinates of events. All places here count from its corner.
    @ObservationIgnored private(set) var display = CGRect.zero
    @ObservationIgnored var onChange: (() -> Void)?
    /// What the pen draws now and next.
    @ObservationIgnored private var queue: [Stroke] = []
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var resting: Task<Void, Never>?

    private static var now: TimeInterval { Date.timeIntervalSinceReferenceDate }
    var isEmpty: Bool { drawings.isEmpty }
    /// Seconds until the pen is done.
    var left: Double { max((drawings.last?.end ?? 0) - Self.now, 0) }

    private static let white = Color(red: 1, green: 1, blue: 1), dark = Color(cgColor: Arrow.ink)
    private static let colors: [String: Drawing.Color] = [
        "red": .init(ink: Color(red: 0.93, green: 0.24, blue: 0.16), edge: white),
        "orange": .init(ink: Color(red: 0.96, green: 0.49, blue: 0.05), edge: white),
        "yellow": .init(ink: Color(red: 1, green: 0.83, blue: 0.16), edge: dark),
        "green": .init(ink: Color(red: 0.05, green: 0.60, blue: 0.31), edge: white),
        "blue": .init(ink: Color(red: 0.10, green: 0.41, blue: 0.93), edge: white),
        "pink": .init(ink: Color(red: 0.92, green: 0.22, blue: 0.55), edge: white),
        "white": .init(ink: white, edge: dark),
        "black": .init(ink: dark, edge: white),
    ]

    // MARK: Drawing

    /// Puts one item of the engine at the end of the pen's queue.
    func add(_ c: Command, on display: CGRect) {
        // There is one sheet, and it is on the display that is worked on.
        if display != self.display { (drawings, queue) = ([], []) }
        self.display = display
        // Claude thinks faster than a hand writes, so the pen hurries when much is waiting for it.
        var pen = Pen(time: max(Self.now + 0.12, drawings.last?.end ?? 0), place: drawings.last?.strokes.last?.way.last, hurry: min(1 + left, 4))
        let color = Self.colors[c.color ?? ""] ?? Self.colors["red"]!
        let points = c.points ?? false
        var new: [Drawing] = []

        let ways = (c.lines ?? []).map { line in stride(from: 0, to: line.count - 1, by: 2).map { CGPoint(x: line[$0], y: line[$0 + 1]) } }.filter { $0.count > 1 }
        if !ways.isEmpty {
            let box = ways.joined().reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            new.append(Drawing(id: count, color: color, points: points, strokes: ways.map { pen.line($0) }, bounds: box.insetBy(dx: -14, dy: -14)))
        }
        if let text = c.text, !text.isEmpty {
            let em = c.size ?? 28
            let area = CGRect(x: c.x ?? 0, y: c.y ?? 0, width: c.w ?? 0, height: c.h ?? 0)
            let room = CGRect(origin: .zero, size: display.size).insetBy(dx: 12, dy: 10)
            let beside = c.side.flatMap { $0.isEmpty ? nil : $0 }
            let keep = (c.keep ?? []).filter { $0.count == 4 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
            let wide = beside == "in" ? max(area.width - 14, 40) : beside != nil ? min(340, room.width) : min(area.width > 60 ? area.width : .infinity, max(room.maxX - area.minX, 200))
            let words = Handwriting(text, size: em, width: wide)
            let place = beside.map { spot(for: words.size, beside: area, first: $0, in: room, keep: keep) } ?? area.origin
            let x = max(min(place.x, room.maxX - words.size.width), room.minX), y = max(min(place.y, room.maxY - words.size.height), room.minY)
            // A long text goes a bit faster.
            let pace = min(28 + Double(text.count) / 12, 40)
            for (i, line) in words.lines.enumerated() {
                // Under, over and in a shape, each line is in the middle.
                let long = line.last { $0.path != nil }?.to ?? 0
                let left = ["below", "above", "in"].contains(beside) ? x + (words.size.width - long) / 2 : x
                let row = CGRect(x: left, y: y + CGFloat(i) * words.leading, width: long, height: em * 1.2)
                let strokes = line.map { pen.letter($0, at: CGPoint(x: left, y: y), row: row, em: em, pace: pace) }
                let box = strokes.reduce(row) { if case .letter(let path) = $1.shape { $0.union(path.boundingRect) } else { $0 } }
                if !strokes.isEmpty {
                    new.append(Drawing(id: count + new.count, color: color, size: em, points: points, strokes: strokes, bounds: box.insetBy(dx: -10, dy: -10)))
                }
            }
        }
        guard !new.isEmpty else { return }
        count += new.count
        queue += new.flatMap(\.strokes)
        moving = true
        drawings += new
        rest()
    }

    /// Notices when the pen is done.
    private func rest() {
        resting?.cancel()
        resting = Task {
            try? await Task.sleep(for: .seconds(left + 0.1))
            if !Task.isCancelled { moving = false }
        }
    }

    /// A place next to `area` for something of this size: on the screen, clear of the other
    /// drawings, and covering as little of `keep` as possible.
    private func spot(for size: CGSize, beside area: CGRect, first: String, in room: CGRect, keep: [CGRect]) -> CGPoint {
        let (x, y, gap) = (area.midX - size.width / 2, area.midY - size.height / 2, 9.0)
        if first == "in" { return CGPoint(x: x, y: y) }
        let places = ["below": CGPoint(x: x, y: area.maxY + gap), "above": CGPoint(x: x, y: area.minY - gap - size.height),
                      "right": CGPoint(x: area.maxX + gap, y: y), "left": CGPoint(x: area.minX - gap - size.width, y: y)]
        var best = (place: places[first]!, covers: CGFloat.infinity)
        for side in [first, "below", "above", "right", "left"] {
            // Along the area, it may move to stay on the screen.
            var box = CGRect(origin: places[side]!, size: size)
            if side == "below" || side == "above" {
                box.origin.x = max(min(box.minX, room.maxX - size.width), room.minX)
            } else {
                box.origin.y = max(min(box.minY, room.maxY - size.height), room.minY)
            }
            guard room.contains(box), !drawings.contains(where: { $0.size > 0 && $0.bounds.insetBy(dx: 10, dy: 10).intersects(box) }) else { continue }
            let covers = keep.map { $0.intersection(box) }.reduce(0) { $0 + ($1.isNull ? 0 : $1.width * $1.height) }
            if covers < best.covers { best = (box.origin, covers) }
        }
        return best.place
    }

    // MARK: The pen

    /// Gives each stroke its time.
    private struct Pen {
        var time: TimeInterval
        var place: CGPoint?
        /// How many times faster than usual.
        let hurry: Double

        private mutating func go(_ shape: Stroke.Shape, _ way: [CGPoint], seconds: Double) -> Stroke {
            let seconds = seconds / hurry
            if let place { time += Glide(from: place, to: way[0]).seconds * 0.8 / hurry }
            defer { (time, place) = (time + seconds, way.last) }
            return Stroke(shape: shape, way: way, start: time, end: time + seconds)
        }

        /// A long line is drawn faster than a short one, as an arm does it.
        mutating func line(_ way: [CGPoint]) -> Stroke {
            let long = zip(way, way.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
            return go(.line(ink: Line.path(way, edge: false), edge: Line.path(way, edge: true)), way, seconds: 0.05 + long.squareRoot() / 70)
        }

        mutating func letter(_ letter: Handwriting.Letter, at origin: CGPoint, row: CGRect, em: CGFloat, pace: Double) -> Stroke {
            let path = letter.path?.offsetBy(dx: origin.x, dy: origin.y)
            let (a, b) = (origin.x + letter.from, origin.x + letter.to)
            // Up and down with the letters, though not with each stroke of them.
            let y = { (x: CGFloat) in row.minY + em * (0.62 + 0.2 * sin(x / em * 4)) }
            // The next letter starts where this one ends, so only a new line takes time to get to.
            if let place, abs(place.y - y(a)) < em, abs(place.x - a) < em { self.place = nil }
            let seconds = (path == nil ? 0.5 : 0.5 + 0.9 * (b - a) / em) / pace
            return go(path.map { .letter($0) } ?? .gap, [CGPoint(x: a, y: y(a)), CGPoint(x: b, y: y(b))], seconds: seconds)
        }
    }

    /// Where the pen touches the screen right now, or nothing when it is done.
    func tip(at time: TimeInterval) -> CGPoint? {
        while queue.count > 1, queue[1].start <= time { queue.removeFirst() }
        guard let stroke = queue.first else { return nil }
        if time <= stroke.end { return stroke.tip(at: time) }
        guard queue.count > 1 else {
            queue = []
            return nil
        }
        let way = Glide(from: stroke.way.last!, to: queue[1].way[0])
        return way.place(at: (time - stroke.end) / (queue[1].start - stroke.end) * way.seconds)
    }

    /// Where the mascot points while the person does what it shows: at the upper right of the
    /// ring, or as near to that as it can be without covering a note or what is in the ring.
    var target: CGPoint? {
        guard let mark = drawings.first(where: { $0.points && $0.size == 0 }) else { return nil }
        let ring = mark.strokes[0].way, body = CompanionView.small
        let keep = drawings.filter { $0.size > 0 }.map(\.bounds) + [mark.bounds.insetBy(dx: 14 + mark.bounds.width / 8, dy: 26)]
        let free = ring.filter { p in !keep.contains { $0.intersects(CGRect(x: p.x, y: p.y, width: body, height: body)) } }
        return (free.isEmpty ? ring : free).max { $0.x * 2 - $0.y < $1.x * 2 - $1.y }
    }

    /// The pen stops after the letter or line that it is at.
    func stop() {
        let now = Self.now
        for i in drawings.indices { drawings[i].strokes.removeAll { $0.start > now } }
        drawings.removeAll { $0.strokes.isEmpty || $0.points }
        follow()
    }

    /// Takes everything off the screen, or only what points at something.
    func wipe(points: Bool = false) {
        guard drawings.contains(where: { $0.points || !points }) else { return }
        withAnimation(.easeOut(duration: 0.18)) { drawings.removeAll { $0.points || !points } }
        follow()
    }

    /// Keeps the pen to what is left of the drawings.
    private func follow() {
        queue = drawings.flatMap(\.strokes).filter { $0.end > Self.now }
        if queue.isEmpty { moving = false } else { rest() }
    }

    /// Where the X goes when the pointer is this near to a drawing.
    func cross(near p: CGPoint) -> CGPoint? {
        guard let bounds = drawings.first(where: { $0.isNear(p) })?.bounds else { return nil }
        return CGPoint(x: min(bounds.maxX, p.x + 60), y: max(bounds.minY, p.y - 60))
    }
}

/// The drawings, over the whole display.
struct InkView: View {
    let ink: Ink

    var body: some View {
        TimelineView(.animation(paused: !ink.moving)) { time in
            let now = ink.moving ? time.date.timeIntervalSinceReferenceDate : .infinity
            GeometryReader { _ in
                // All edges lie under all ink, so that no drawing cuts into another.
                ForEach([true, false], id: \.self) { edge in
                    ForEach(ink.drawings) { DrawingView(drawing: $0, time: min(now, $0.end), edge: edge).equatable() }
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// A drawing that is done looks the same each time, and is not drawn again.
struct DrawingView: View, Equatable {
    let drawing: Drawing
    let time: TimeInterval
    let edge: Bool

    static func == (a: Self, b: Self) -> Bool {
        a.drawing.id == b.drawing.id && a.time == b.time && a.edge == b.edge && a.drawing.strokes.count == b.drawing.strokes.count
    }

    var body: some View {
        let box = drawing.bounds
        Canvas { c, _ in
            c.translateBy(x: -box.minX, y: -box.minY)
            if edge { c.addFilter(.shadow(color: .black.opacity(0.35), radius: 2.5, y: 1)) }
            c.drawLayer { drawing.draw(in: $0, at: time, edge: edge) }
        }
        .frame(width: box.width, height: box.height)
        .offset(x: box.minX, y: box.minY)
        .transition(.asymmetric(insertion: .identity, removal: .opacity))
    }
}

/// Wipes the drawings with a click.
struct CrossView: View {
    static let size: CGFloat = 40
    let wipe: () -> Void

    var body: some View {
        Button(action: wipe) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color(cgColor: Arrow.ink), in: .circle)
                .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Wipe the drawings")
        .frame(width: Self.size, height: Self.size)
    }
}
