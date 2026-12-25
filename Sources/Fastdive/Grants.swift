import Foundation
import Security

/// macOS records a permission against the exact binary that asked for it. Every rebuild gets a
/// new signature (and so a new cdhash), while the records from older builds linger in System
/// Settings and no longer match. Those have to be removed by hand before the new build can be
/// granted. This sweeps them out once per build: the next time Setup asks, macOS writes a fresh
/// entry and the person only has to switch it on.
enum Grants {
    /// The cdhash whose old records have already been cleared.
    private static let cleared = "clearedBuild"

    /// Clears this app's records from older builds. Does nothing when the binary is the same one
    /// that was already cleared, so permissions given to the current build stay in place.
    static func sweepOldBuilds() {
        guard let build = cdhash() else { return }
        let defaults = UserDefaults.standard
        if defaults.string(forKey: cleared) == build { return }
        let id = Bundle.main.bundleIdentifier ?? "co.velofy.fastdive"
        let status = forget(id)
        // Remember the build even if `tccutil` failed: a sweep on every launch would wipe the
        // permissions that were just given. A failed sweep leaves the old behaviour.
        defaults.set(build, forKey: cleared)
        fdDebug("grants sweep build=\(build) bundle=\(id) status=\(status)")
    }

    /// The cdhash that the system uses to tell builds apart.
    private static func cdhash() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(rawValue: 0), &staticCode) == errSecSuccess,
              let staticCode
        else { return nil }
        var signed: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: 0), &signed) == errSecSuccess,
              let info = signed as? [String: Any],
              let unique = info[kSecCodeInfoUnique as String] as? Data
        else { return nil }
        return unique.map { String(format: "%02x", $0) }.joined()
    }

    /// Removes every permission record of this bundle, in the personal and the system stores.
    private static func forget(_ id: String) -> Int32 {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tool.arguments = ["reset", "All", id]
        let output = Pipe()
        tool.standardOutput = output
        tool.standardError = output
        do {
            try tool.run()
        } catch {
            return -1
        }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        tool.waitUntilExit()
        if !text.isEmpty { fdDebug("grants tccutil: \(text.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return tool.terminationStatus
    }
}
