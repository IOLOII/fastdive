import Foundation

/// Tells the person's voice from Fastdive's own, which comes back from the speakers.
///
/// It knows what the mouth plays, and learns how much of it arrives at the microphone, note by
/// note. What is louder than that is somebody else. With headphones nothing arrives, so then
/// everything is.
final class Echo: @unchecked Sendable {
    private let lock = NSLock()
    /// The sound that left the speakers in the last moments: when, and how loud in each band.
    private var own: [(time: Double, levels: [Float])] = []
    private var mouth = Bands(rate: 24000)
    private var ear = Bands(rate: 16000)
    /// How much louder each band arrives than it was played, in decibels.
    private var gain = [Float](repeating: 6, count: Bands.count)
    /// What the room still echoes, and its own noise.
    private var echo = [Float](repeating: -100, count: Bands.count)
    private var noise = [Float](repeating: -75, count: Bands.count)
    private var margin: Float = 4
    /// How late it arrives. A loudspeaker without a wire can take a quarter of a second.
    private var delay: Double?
    /// What the last look at the two sounds said about that. One look can be wrong.
    private var guess: Double?
    private var played = Trace(), heard = Trace()
    private var next = 0.0

    /// How long after a sound was played it can still arrive, in seconds.
    var late: Double { lock.withLock { delay ?? 0.3 } }

    /// The mouth plays this sound, which leaves the speakers at `time`, in seconds of the Mac's clock.
    func plays(_ sound: UnsafePointer<Float>, _ count: Int, at time: Double) {
        lock.withLock {
            let levels = mouth.levels(count) { sound[$0] }
            own.append((time, levels))
            played.add(levels, at: time)
            while let first = own.first, first.time < time - 1 { own.removeFirst() }
        }
    }

    /// Whether the mouth can be heard, and whether this sound from the microphone is somebody else.
    func hears(_ sound: UnsafePointer<Int16>, _ count: Int, at time: Double) -> (own: Bool, other: Bool) {
        lock.withLock {
            let here = ear.levels(count) { Float(sound[$0]) / 32768 }
            let seconds = Float(count) / 16000
            heard.add(here, at: time)
            if time > next, let last = own.last, last.time > time - 3 {
                next = time + 0.5
                let new = heard.delay(after: played)
                if let new, let guess, abs(new - guess) < 0.025 { delay = new }
                guess = new
            }
            let from = time - (delay ?? 0.27) - 0.06, to = time - (delay ?? 0) + 0.05
            let now = own.filter { $0.time > from && $0.time < to }
            var louder = 0
            for b in 0..<Bands.count {
                let played = now.reduce(-100) { max($0, $1.levels[b]) }
                let steady = now.count > 5 && now.allSatisfy { $0.levels[b] > -55 }
                echo[b] = max(played + gain[b], echo[b] - 120 * seconds)
                noise[b] = min(here[b], noise[b] + 3 * seconds)
                if here[b] > max(echo[b] + margin, noise[b] + 10, -70) { louder += 1 }
                // It learns the loud end of what arrives, so it soon rises and slowly falls. It
                // falls fast when nothing arrives at all, as with headphones. The end of a word
                // looks the same for a moment, so that does not count.
                let error = here[b] - played - gain[b]
                if played > -55, error > 0 {
                    gain[b] += 25 * seconds
                } else if steady {
                    gain[b] -= (error < -20 ? 60 : 6) * seconds
                }
            }
            let audible = echo.contains { $0 > -75 }
            return (audible, !audible || louder >= Bands.count / 4)
        }
    }

    /// It stopped for somebody who was not there. That should not happen again soon.
    func mistaken() { lock.withLock { margin = min(margin + 3, 16) } }

    /// The sound comes from another place now.
    func forget() {
        lock.withLock {
            gain = gain.map { _ in 6 }
            margin = 4
            (delay, guess) = (nil, nil)
        }
    }
}

/// How loud it was in the last seconds, a hundred times a second.
private struct Trace {
    private static let count = 400
    private var levels = [Float](repeating: -70, count: count)
    private var last = 0

    mutating func add(_ bands: [Float], at time: Double) {
        let now = Int(time * 100), level = max(bands.reduce(0, +) / Float(bands.count), -70)
        guard now > last else { return }
        // Nothing comes while it is silent. A piece of sound is never longer than three slots.
        for slot in max(last + 1, now - Self.count + 1)...now { levels[slot % Self.count] = slot > now - 4 ? level : -70 }
        last = now
    }

    /// How many seconds this comes after `first`, if it is the same sound.
    func delay(after first: Trace) -> Double? {
        var best = (likeness: Float(0.85), slots: -1)
        for shift in 0..<45 {
            var (n, x, y, xx, yy, xy, loud) = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), 0)
            for slot in (last - 300)..<last where slot - shift <= first.last && slot - shift > first.last - Self.count {
                let a = levels[slot % Self.count], b = first.levels[(slot - shift) % Self.count]
                (n, x, y, xx, yy, xy) = (n + 1, x + a, y + b, xx + a * a, yy + b * b, xy + a * b)
                if b > -60 { loud += 1 }
            }
            let (spreadX, spreadY) = (n * xx - x * x, n * yy - y * y)
            // It takes more than a second of speech to tell. Silence is like everything.
            guard loud > 120, min(spreadX, spreadY) > 36 * n * n else { continue }
            let likeness = (n * xy - x * y) / (spreadX * spreadY).squareRoot()
            if likeness > best.likeness { best = (likeness, shift) }
        }
        return best.slots < 0 ? nil : Double(best.slots) / 100
    }
}

/// The loudness of a sound in eight bands, from the lowest notes of a voice to its hiss.
private struct Bands {
    static let count = 8
    private var parts: [(b: Float, a1: Float, a2: Float, z1: Float, z2: Float)]

    init(rate: Double) {
        parts = (0..<Self.count).map { i in
            let low = 250 * pow(2, Double(i) * 0.56), high = low * pow(2, 0.56)
            let w = 2 * .pi * (low * high).squareRoot() / rate, alpha = sin(w) / 2 * (high - low) / (low * high).squareRoot()
            return (Float(alpha / (1 + alpha)), Float(-2 * cos(w) / (1 + alpha)), Float((1 - alpha) / (1 + alpha)), 0, 0)
        }
    }

    mutating func levels(_ count: Int, _ sample: (Int) -> Float) -> [Float] {
        parts.indices.map { i in
            var p = parts[i], sum: Float = 0
            for k in 0..<count {
                let x = sample(k), y = p.b * x + p.z1
                p.z1 = p.z2 - p.a1 * y
                p.z2 = -p.b * x - p.a2 * y
                sum += y * y
            }
            parts[i] = p
            return 10 * log10(sum / Float(max(count, 1)) + 1e-10)
        }
    }
}
