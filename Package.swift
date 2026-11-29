// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dragonfly",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(name: "Dragonfly", path: "Sources/Dragonfly"),
        .executableTarget(name: "DragonflyIcon", path: "Sources/DragonflyIcon"),
        .testTarget(name: "DragonflyTests", dependencies: ["Dragonfly"], path: "Tests/DragonflyTests"),
    ],
    swiftLanguageModes: [.v5]
)
