// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Runner",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "RunnerCore"),
        .executableTarget(name: "RunnerApp", dependencies: ["RunnerCore"]),
        .testTarget(name: "RunnerCoreTests", dependencies: ["RunnerCore"]),
    ]
)
