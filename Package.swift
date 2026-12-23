// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EdgePad",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "EdgePadCore"),
        .executableTarget(name: "EdgePad", dependencies: ["EdgePadCore"]),
        .testTarget(name: "EdgePadCoreTests", dependencies: ["EdgePadCore"]),
    ]
)
