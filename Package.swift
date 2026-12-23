// swift-tools-version: 6.2
import PackageDescription

// The engine is a static library built from core/ by scripts/build-app.sh.
let engine: [LinkerSetting] = [.unsafeFlags(["-Lcore/target/release", "-lfastdive_core"])]

let package = Package(
    name: "Fastdive",
    platforms: [.macOS(.v26)],
    // The natural voice needs only its part for speech.
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["TTS"])],
    targets: [
        .target(name: "CFastdive"),
        .target(name: "FastdiveKit", dependencies: ["CFastdive", .product(name: "FluidAudio", package: "FluidAudio")], linkerSettings: engine),
        .executableTarget(name: "Fastdive", dependencies: ["FastdiveKit"]),
        .executableTarget(name: "fastdive-probe", dependencies: ["CFastdive", "FastdiveKit"]),
        .testTarget(name: "FastdiveKitTests", dependencies: ["FastdiveKit"]),
        .testTarget(name: "FastdiveTests", dependencies: ["Fastdive"]),
    ],
    swiftLanguageModes: [.v5]
)
