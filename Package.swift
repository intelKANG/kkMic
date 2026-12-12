// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "kkMic",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "kkMic", targets: ["kkMic"])],
    targets: [
        .target(name: "VoiceSessions", path: "Session"),
        .target(name: "RemoteAudio", path: "Audio"),
        .target(name: "SnapNote", path: "SnapNote", exclude: ["INTEGRATION.md"]),
        .executableTarget(name: "kkMic", dependencies: ["VoiceSessions", "RemoteAudio", "SnapNote"], path: "Sources/kkMic"),
        .testTarget(name: "kkMicTests", dependencies: ["kkMic", "VoiceSessions", "RemoteAudio", "SnapNote"], path: "Tests/kkMicTests")
    ]
)
