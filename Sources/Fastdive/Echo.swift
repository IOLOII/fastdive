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

    /// The mouth plays this sound, which leaves the speakers at `time`, in seconds of the Mac's clock.
    func plays(_ sound: UnsafePointer<Float>, _ count: Int, at time: Double) {
        lock.withLock {
            own.append((time, mouth.levels(count) { sound[$0] }))
            while let first = own.first, first.time < time - 1 { own.removeFirst() }
        }
    }

    /// Whether the mouth can be heard, and whether this sound from the microphone is somebody else.
    func hears(_ sound: UnsafePointer<Int16>, _ count: Int, at time: Double) -> (own: Bool, other: Bool) {
        lock.withLock {
            let here = ear.levels(count) { Float(sound[$0]) / 32768 }
            let seconds = Float(count) / 16000
            // The microphone is a little late, and so is a loudspeaker without a wire.
            let now = own.filter { $0.time > time - 0.15 && $0.time < time + 0.03 }
            var louder = 0
            for b in 0..<Bands.count {
                let played = now.reduce(-100) { max($0, $1.levels[b]) }
                echo[b] = max(played + gain[b], echo[b] - 180 * seconds)
                noise[b] = min(here[b], noise[b] + 3 * seconds)
                if here[b] > max(echo[b] + margin, noise[b] + 10, -70) { louder += 1 }
                // It learns the loud end of what arrives, so it soon rises and slowly falls.
                if played > -55 {
                    let error = here[b] - played - gain[b]
                    gain[b] += (error > 0 ? 25 : error < -20 ? -60 : -6) * seconds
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
        }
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
