import Carbon.HIToolbox

/// The one system-wide shortcut, Control-Option-D. It needs no permission.
@MainActor
enum HotKey {
    private static var down: (() -> Void)?
    private static var up: (() -> Void)?

    static func register(down: @escaping () -> Void, up: @escaping () -> Void) {
        self.down = down
        self.up = up
        var kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { (pressed ? HotKey.down : HotKey.up)?() }
            return noErr
        }, kinds.count, &kinds, nil, nil)
        var key: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4644_4956, id: 1), GetApplicationEventTarget(), 0, &key)
    }
}
