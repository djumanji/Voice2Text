// swift-tools-version:5.9
// Test harness only: compiles the watch app's pure-Foundation API layer so it can be
// unit-tested on the Mac with `swift test`. The watch app compiles the same files itself.
import PackageDescription

let package = Package(
    name: "Voice2TextWatchCore",
    platforms: [.macOS(.v13), .watchOS(.v10)],
    targets: [
        .target(
            name: "Voice2TextCore",
            path: "Voice2TextWatch",
            sources: ["API", "Queue", "Streaming", "Recording/RecordingMath.swift", "Recording/PCMChunker.swift"]
        ),
        .testTarget(
            name: "Voice2TextCoreTests",
            dependencies: ["Voice2TextCore"],
            path: "Tests/Voice2TextCoreTests"
        ),
    ]
)
