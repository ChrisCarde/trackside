// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Runner",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "RunnerCore"),
        .executableTarget(name: "RunnerApp", dependencies: ["RunnerCore"]),
        .testTarget(name: "RunnerCoreTests", dependencies: ["RunnerCore"]),
    ]
)
