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
    ],
    targets: [
        .target(name: "InstantCore", resources: [.process("Localizable.xcstrings")]),
        .executableTarget(name: "instant-lab", dependencies: ["InstantCore"]),
        // Instant's listenings for AI apps over MCP; Instant.app carries it in Contents/MacOS.
        .executableTarget(name: "instant-mcp", dependencies: ["InstantCore"]),
        .testTarget(name: "InstantCoreTests", dependencies: ["InstantCore"]),
    ]
)
