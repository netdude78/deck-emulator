// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DeckEmulator",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DeckCore"),
        .executableTarget(name: "DeckEmulator", dependencies: ["DeckCore"]),
        .testTarget(name: "DeckCoreTests", dependencies: ["DeckCore"]),
    ]
)
