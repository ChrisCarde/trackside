// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Trackside",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "RunnerCore"),
        .executableTarget(name: "Trackside", dependencies: ["RunnerCore"]),
        .testTarget(name: "RunnerCoreTests", dependencies: ["RunnerCore"]),
    ]
)
