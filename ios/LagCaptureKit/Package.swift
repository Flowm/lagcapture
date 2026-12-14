// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "LagCaptureKit",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "LagCaptureCore", targets: ["LagCaptureCore"]),
        .library(name: "LagCaptureMedia", targets: ["LagCaptureMedia"]),
        .executable(name: "lagcapture", targets: ["LagCaptureCLI"]),
        .executable(name: "lagcapture-fixtures", targets: ["GenerateFixtures"]),
    ],
    targets: [
        .target(name: "LagCaptureCore"),
        .target(name: "LagCaptureMedia", dependencies: ["LagCaptureCore"]),
        .target(name: "LagCaptureFixtures", dependencies: ["LagCaptureCore"]),
        .executableTarget(name: "LagCaptureCLI", dependencies: ["LagCaptureCore", "LagCaptureMedia"]),
        .executableTarget(name: "GenerateFixtures", dependencies: ["LagCaptureFixtures", "LagCaptureCore"]),
        .testTarget(
            name: "LagCaptureCoreTests",
            dependencies: ["LagCaptureCore", "LagCaptureFixtures"]
        ),
        .testTarget(
            name: "LagCaptureMediaTests",
            dependencies: ["LagCaptureCore", "LagCaptureMedia", "LagCaptureFixtures"]
        ),
    ]
)
