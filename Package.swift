// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SpaceSweep",
    platforms: [.macOS(.v14)],
    targets: [
        // Scanning, safety checks and removal. No interface code, so it can be tested on its own.
        .target(name: "SweepCore"),
        // The Mac app.
        .executableTarget(name: "SpaceSweep", dependencies: ["SweepCore"]),
        .testTarget(name: "SweepCoreTests", dependencies: ["SweepCore"]),
    ]
)
