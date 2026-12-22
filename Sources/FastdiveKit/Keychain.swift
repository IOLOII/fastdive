import Foundation
import Security

/// The person's keys, in the login keychain of this Mac and nowhere else.
public struct Keychain: Sendable {
    public static let own = Keychain(service: "co.velofy.fastdive")
    let service: String

    private func item(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecAttrSynchronizable: false]
    }

    /// macOS may ask the person first, so this is not for the main thread.
    public func read(_ name: String) -> String? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        guard status == errSecSuccess, let data = found as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Whether there is a key, without looking at it.
    public func has(_ name: String) -> Bool {
        SecItemCopyMatching(item(name) as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    public func save(_ key: String, as name: String) -> Bool {
        remove(name)
        let new: [CFString: Any] = [
            kSecValueData: Data(key.utf8), kSecAttrLabel: "Fastdive: \(name)",
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        return SecItemAdd(item(name).merging(new) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    public func remove(_ name: String) {
        SecItemDelete(item(name) as CFDictionary)
    }
}
