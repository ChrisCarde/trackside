// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Trackside",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Before 2.11.2, the updater itself had a security hole.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.2"),
    ],
    targets: [
        .target(name: "RunnerCore"),
        .executableTarget(
            name: "Trackside",
            dependencies: ["RunnerCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "RunnerCoreTests", dependencies: ["RunnerCore"]),
    ]
)
