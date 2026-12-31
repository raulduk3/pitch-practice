// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PitchPractice",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "PitchCore"),
        .target(name: "PitchAudio", dependencies: ["PitchCore"]),
        .executableTarget(name: "PitchPractice", dependencies: ["PitchCore", "PitchAudio"]),
        .testTarget(name: "PitchCoreTests", dependencies: ["PitchCore"]),
        .testTarget(name: "PitchAudioTests", dependencies: ["PitchCore", "PitchAudio"]),
        .testTarget(name: "PitchPracticeTests", dependencies: ["PitchPractice"]),
    ]
)
