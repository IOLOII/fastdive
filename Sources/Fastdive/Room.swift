import AudioToolbox
import CoreAudio
import Foundation

/// Whether other voices than the person's may be in the room: a call, or a film on the speakers.
enum Room {
    static var isShared: Bool {
        isInCall || (speakersAreOpen && others.contains { get($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 })
    }

    /// Another app listens to the microphone, so other people may hear what is said here.
    static var isInCall: Bool { others.contains { get($0, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0 } }

    /// Whether anybody could hear Fastdive speak: there is a sound output, and it is turned up.
    static var isAudible: Bool {
        let volume = get(output, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(1), kAudioObjectPropertyScopeOutput)
        return output != 0 && get(output, kAudioDevicePropertyMute, UInt32(0), kAudioObjectPropertyScopeOutput) == 0 && volume > 0
    }

    private static var others: [AudioObjectID] {
        processes().filter { get($0, kAudioProcessPropertyPID, pid_t(0)) != getpid() && !isSystem($0) }
    }

    private static var output: AudioObjectID {
        return get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    }

    /// The sound goes to speakers. What plays in headphones reaches no microphone.
    private static var speakersAreOpen: Bool {
        let device = output
        let transport = get(device, kAudioDevicePropertyTransportType, UInt32(0))
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE { return false }
        // The headphone socket of a Mac is another source of its own device.
        let source = get(device, kAudioDevicePropertyDataSource, UInt32(0), kAudioObjectPropertyScopeOutput)
        let muted = get(device, kAudioDevicePropertyMute, UInt32(0), kAudioObjectPropertyScopeOutput)
        return source != 0x6864_706E && muted == 0
    }

    /// Parts of macOS that hold the microphone for themselves.
    private static func isSystem(_ process: AudioObjectID) -> Bool {
        let name = get(process, kAudioProcessPropertyBundleID, nil as Unmanaged<CFString>?)?.takeRetainedValue() as String? ?? ""
        return name.isEmpty || ["com.apple.CoreSpeech", "com.apple.corespeechd", "com.apple.controlcenter", "com.apple.audio", "com.apple.systemsound"].contains { name.hasPrefix($0) }
    }

    private static func processes() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else { return [] }
        return all
    }

    private static func get<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ none: T, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value = none
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : none
    }
}
