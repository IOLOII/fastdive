import AVFoundation
import CoreAudio

/// The microphones that Fastdive may use.
enum Microphone {
    static var all: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    /// The one that the person chose in the menu, or nil for the best one.
    static var chosen: String? {
        get { UserDefaults.standard.string(forKey: "microphone") }
        set { UserDefaults.standard.set(newValue, forKey: "microphone") }
    }

    /// The ones to try, best first. The Mac's own comes before the system's choice: an open
    /// headset microphone turns the music in it into a phone call.
    static var order: [AVCaptureDevice] {
        let all = all
        let wanted = [all.first { $0.uniqueID == chosen }, all.first { $0.transportType == kAudioDeviceTransportTypeBuiltIn }, AVCaptureDevice.default(for: .audio)]
        return wanted.compactMap(\.self).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// An open microphone. It keeps the last second in memory, and gives sound away only from the
/// moment that somebody speaks until it is told to end. Fastdive's own voice does not count.
final class Ear: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Somebody speaks, or `begin` was called: this is the sound.
    var onSound: (@MainActor (AsyncStream<AVAudioPCMBuffer>) -> Void)?
    /// How loud it is, from 0 to 1, and whether that is a voice. It comes only while sound is given away.
    var onLevel: (@MainActor (Double, Bool) -> Void)?
    /// The microphone gives nothing at all, not even the noise of a room.
    var onDead: (@MainActor () -> Void)?

    private let format: AVAudioFormat
    private let echo: Echo
    private let queue = DispatchQueue(label: "co.velofy.fastdive.ear", qos: .userInteractive)
    // All of the rest belongs to the queue.
    private var session: AVCaptureSession?
    private var feed: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var past: [AVAudioPCMBuffer] = []
    /// All that was given away since the last beginning.
    private var given: [AVAudioPCMBuffer] = []
    /// The noise of the room, in decibels.
    private var room: Float = -45
    /// Seconds of voice, which fade fast, so that a key click is not a word.
    private var voice = 0.0
    /// Time of the last end of an utterance. Room noise must not start a new one at once.
    private var cooled = 0.0
    private var zeros = 0.0
    private var alive = false
    /// When the last sound came.
    private var came = 0.0
    private var peak = (level: 0.0, loud: false, seconds: 0.0)

    init(format: AVAudioFormat, echo: Echo) {
        self.format = format
        self.echo = echo
    }

    func open(_ device: AVCaptureDevice) {
        queue.async { [self] in
            shut()
            let session = AVCaptureSession()
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = format.settings
            output.setSampleBufferDelegate(self, queue: queue)
            guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(output) else {
                return tell { $0.onDead?() }
            }
            session.addInput(input)
            session.addOutput(output)
            (room, voice, zeros, alive) = (-45, 0, 0, false)
            self.session = session
            session.startRunning()
            came = CACurrentMediaTime()
            if session.isRunning { mind(session) } else { tell { $0.onDead?() } }
        }
    }

    /// A microphone can stop without a word, so somebody has to notice.
    private func mind(_ session: AVCaptureSession) {
        queue.asyncAfter(deadline: .now() + 2) { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            guard CACurrentMediaTime() - came > 3 else { return mind(session) }
            shut()
            tell { $0.onDead?() }
        }
    }

    /// Sound of a call, in samples of 16 bits.
    func feed(_ sound: Data) {
        queue.async { [self] in
            let count = AVAudioFrameCount(sound.count / 2)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let samples = buffer.int16ChannelData?[0] else { return }
            buffer.frameLength = count
            _ = sound.copyBytes(to: UnsafeMutableBufferPointer(start: samples, count: Int(count)))
            take(buffer, at: CACurrentMediaTime() - Double(count) / format.sampleRate)
        }
    }

    func close() {
        queue.async { [self] in
            stopFeeding()
            shut()
        }
    }

    /// Gives sound away from now on, without waiting for a voice.
    func begin() {
        queue.async { [self] in
            stopFeeding()
            startFeeding()
        }
    }

    func end() { queue.async { [self] in stopFeeding() } }

    /// All of the sound since the beginning, once more.
    func again(_ then: @escaping @MainActor ([AVAudioPCMBuffer]) -> Void) {
        queue.async { [self] in
            let all = given
            DispatchQueue.main.async { MainActor.assumeIsolated { then(all) } }
        }
    }

    private func shut() {
        session?.stopRunning()
        session = nil
    }

    private func startFeeding() {
        let (sound, feed) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        self.feed = feed
        for buffer in past { give(buffer) }
        past = []
        peak = (0, false, 0)
        tell { $0.onSound?(sound) }
    }

    private func stopFeeding() {
        feed?.finish()
        feed = nil
        given = []
        voice = 0
        cooled = CACurrentMediaTime()
    }

    private func give(_ buffer: AVAudioPCMBuffer) {
        given.append(buffer)
        feed?.yield(buffer)
    }

    private func tell(_ what: @escaping @MainActor (Ear) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { what(self) } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        came = CACurrentMediaTime()
        let count = AVAudioFrameCount(sample.numSamples)
        guard count > 0, session != nil, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr,
              buffer.int16ChannelData != nil else { return }
        take(buffer, at: CACurrentMediaTime() - Double(count) / format.sampleRate)
    }

    /// Hears a piece of sound that began at `time`.
    func take(_ buffer: AVAudioPCMBuffer, at time: Double) {
        let samples = buffer.int16ChannelData![0], count = buffer.frameLength
        let seconds = Double(count) / format.sampleRate
        var sum: Float = 0
        for i in 0..<Int(count) { sum += Float(samples[i]) * Float(samples[i]) }

        // A room is never perfectly quiet, but a headset that lies in its case is.
        zeros = sum == 0 ? zeros + seconds : 0
        alive = alive || sum > 0
        if zeros > (alive ? 8 : 1.2) {
            zeros = 0
            tell { $0.onDead?() }
        }

        let loudness = 10 * log10(sum / Float(count) / 1_073_741_824 + 1e-9)
        // The room's noise is learned fast when it falls, and slowly when it rises.
        room = max(loudness < room ? loudness : room + 3 * Float(seconds), -70)
        let (own, other) = echo.hears(samples, Int(count), at: time)
        let loud = loudness > max(room + 10, -58) && other
        voice = min(max(voice + (loud ? seconds : -seconds / 2), 0), 0.3)

        if feed != nil {
            give(buffer)
            let level = Double(min(max((loudness - room - 6) / 30, 0), 1))
            peak = (max(peak.level, level), peak.loud || loud, peak.seconds + seconds)
            if peak.seconds > 0.03 {
                let now = peak
                peak = (0, false, 0)
                tell { $0.onLevel?(now.level, now.loud) }
            }
        } else {
            past.append(buffer)
            // While it speaks itself, most of what was heard is its own voice.
            let kept = format.sampleRate * (own ? 0.4 : 1)
            while past.count > 1, past.reduce(0, { $0 + Double($1.frameLength) }) > kept { past.removeFirst() }
            // On macOS 15 the on-device recognizer emits partial results more eagerly than
            // SpeechAnalyzer, so a short burst of room noise must not reopen an utterance
            // immediately after the last one ended.
            if voice > 0.18, CACurrentMediaTime() - cooled > 1.0 { startFeeding() }
        }
    }
}
