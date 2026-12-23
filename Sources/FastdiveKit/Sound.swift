import AppKit
import CoreAudio

/// The keys for sound in the top row of a Mac's keyboard. See `SOUND` in `core/src/step.rt`.
enum Sound: String {
    case louder = "volume_up", quieter = "volume_down", mute, unmute, play, pause, next = "next_track", previous = "previous_track"

    /// Presses it. The answer is nil, or why it did not work.
    func press(_ send: (CGEvent) -> Void) -> String? {
        switch self {
        case .mute, .unmute: return Self.silence(self == .mute) ? nil : "this sound output cannot be turned off"
        // One key does both, so it would do the opposite.
        case .play where Self.plays: return "something plays already"
        case .pause where !Self.plays: return "nothing plays right now"
        default: break
        }
        let code = switch self {
        case .louder: 0
        case .quieter: 1
        case .next: 17
        case .previous: 18
        default: 16
        }
        for state in [0xA, 0xB] {
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0, windowNumber: 0, context: nil,
                                       subtype: 8, data1: code << 16 | state << 8, data2: -1)?.cgEvent
            guard let e else { return "macOS refused it" }
            send(e)
        }
        return nil
    }

    // MARK: The sound output

    private static func silence(_ on: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var value = UInt32(on ? 1 : 0)
        guard let output: AudioObjectID = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice).first else { return false }
        return AudioObjectSetPropertyData(output, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    /// Another app gives out sound right now.
    static var plays: Bool {
        let all: [AudioObjectID] = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return all.contains { process in
            let running: [UInt32] = read(process, kAudioProcessPropertyIsRunningOutput), pid: [pid_t] = read(process, kAudioProcessPropertyPID)
            return running.first == 1 && pid.first != getpid()
        }
    }

    private static func read<T: BinaryInteger & BitwiseCopyable>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector) -> [T] {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [T](repeating: 0, count: Int(size) / MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &all) == noErr ? all : []
    }
}
