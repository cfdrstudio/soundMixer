// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SoundMixer",
    platforms: [.macOS("14.4")],  // Core Audio process taps
    targets: [
        .target(name: "SoundMixerCore"),
        .executableTarget(name: "SoundMixer", dependencies: ["SoundMixerCore"]),
        .testTarget(name: "SoundMixerCoreTests", dependencies: ["SoundMixerCore"]),
    ]
)
