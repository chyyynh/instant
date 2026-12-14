// swift-tools-version: 6.2
import PackageDescription

// Instant's live pipeline with NVIDIA's Nemotron 3.5 streaming recognizer (through speech-swift,
// Core ML) in place of Apple's, to compare the two on the same recordings. Its own package so
// the app doesn't take speech-swift's dependencies until it's an engine.
//
//   swift build -c release --scratch-path ../../build/nemotron.noindex
//   ../../build/nemotron.noindex/release/nemotron-lab <audio> [--source ja-JP] [--target zh-Hant-TW] [--trace file]
//   then: instant-lab report <trace>
let package = Package(
    name: "NemotronLab",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../../Packages/InstantCore"),
        .package(url: "https://github.com/soniqo/speech-swift", branch: "main"),
    ],
    targets: [
        .executableTarget(
            name: "nemotron-lab",
            dependencies: [
                .product(name: "InstantCore", package: "InstantCore"),
                .product(name: "NemotronStreamingASR", package: "speech-swift"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
