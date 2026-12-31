// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "sepbench",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "sepbench", swiftSettings: [.swiftLanguageMode(.v5)])]
)
