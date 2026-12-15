// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "InstantCore",
    // The strings in the code are Traditional Chinese; the others are in Localizable.xcstrings.
    defaultLocalization: "zh-Hant",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "InstantCore", targets: ["InstantCore"]),
        .executable(name: "instant-lab", targets: ["instant-lab"]),
        .executable(name: "instant-mcp", targets: ["instant-mcp"]),
        .library(name: "InstantRelisten", targets: ["InstantRelisten"]),
    ],
    dependencies: [
        // Runs Cohere Transcribe 2 in Core ML, for InstantRelisten. Speech recognition alone:
        // without its traits it leaves out speech synthesis, speaker diarization and the text
        // normalizer (a prebuilt binary).
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.7", traits: []),
    ],
    targets: [
        .target(name: "InstantCore", resources: [.process("Localizable.xcstrings")]),
        // Hears a finished recording again with a model more accurate than the live one. Its own
        // library, so only what uses it (the Mac app, instant-lab) links the model's runtime.
        .target(name: "InstantRelisten", dependencies: ["InstantCore", .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "instant-lab", dependencies: ["InstantCore", "InstantRelisten"]),
        // Instant's listenings for AI apps over MCP; Instant.app carries it in Contents/MacOS.
        .executableTarget(name: "instant-mcp", dependencies: ["InstantCore"]),
        .testTarget(name: "InstantCoreTests", dependencies: ["InstantCore"]),
    ]
)
