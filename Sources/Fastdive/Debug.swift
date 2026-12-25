import Foundation

private let fdDebugMarker = "/tmp/fd-debug.on"
private let fdDebugFile = "/tmp/fd-debug.log"

/// Writes a line to `/tmp/fd-debug.log` only while the file `/tmp/fd-debug.on` exists.
/// Used to diagnose the mascot's movement without changing how it looks or behaves.
func fdDebug(_ message: @autoclosure () -> String) {
    guard FileManager.default.fileExists(atPath: fdDebugMarker) else { return }
    let line = String(format: "%.3f ", Date().timeIntervalSince1970) + message() + "\n"
    guard let data = line.data(using: .utf8) else { return }
    if let handle = FileHandle(forWritingAtPath: fdDebugFile) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: URL(fileURLWithPath: fdDebugFile))
    }
}
