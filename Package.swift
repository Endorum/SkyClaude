// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SkyClaude",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SkyCore", targets: ["SkyCore"]),
        .library(name: "SkyMac", targets: ["SkyMac"]),
        .executable(name: "SkyClaudeApp", targets: ["SkyClaudeApp"]),
        .executable(name: "skyclaude", targets: ["skyclaude"]),
        .executable(name: "SkyTestBench", targets: ["SkyTestBench"]),
        .executable(name: "skyprobe", targets: ["skyprobe"]),
    ],
    targets: [
        .target(name: "SkyCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "SkyMac", dependencies: ["SkyCore"]),
        .executableTarget(name: "SkyClaudeApp", dependencies: ["SkyCore", "SkyMac"]),
        .executableTarget(name: "skyclaude", dependencies: ["SkyCore"]),
        .executableTarget(name: "SkyTestBench"),
        .executableTarget(name: "skyprobe", dependencies: ["SkyCore", "SkyMac"]),
        .testTarget(name: "SkyCoreTests", dependencies: ["SkyCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
