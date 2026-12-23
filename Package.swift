// swift-tools-version: 6.2
import PackageDescription

// The engine is a static library built from core/ by scripts/build-app.sh.
let engine: [LinkerSetting] = [.unsafeFlags(["-Lcore/target/release", "-lfastdive_core"])]

let package = Package(
    name: "Fastdive",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CFastdive"),
        // The natural voice, from FluidAudio. Sources/PocketTTS/README.md tells which parts.
        .target(name: "PocketTTS", exclude: ["LICENSE", "README.md"], swiftSettings: [.define("TTS")]),
        .target(name: "FastdiveKit", dependencies: ["CFastdive", "PocketTTS"], linkerSettings: engine),
        .executableTarget(name: "Fastdive", dependencies: ["FastdiveKit"]),
        .executableTarget(name: "fastdive-probe", dependencies: ["CFastdive", "FastdiveKit"]),
        .testTarget(name: "FastdiveKitTests", dependencies: ["FastdiveKit"]),
        .testTarget(name: "FastdiveTests", dependencies: ["Fastdive"]),
    ],
    swiftLanguageModes: [.v5]
)
