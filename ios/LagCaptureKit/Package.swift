// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "LagCaptureKit",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "LagCaptureCore", targets: ["LagCaptureCore"]),
        .library(name: "LagCaptureMedia", targets: ["LagCaptureMedia"]),
    ],
    targets: [
        .target(name: "LagCaptureCore"),
        .target(name: "LagCaptureMedia", dependencies: ["LagCaptureCore"]),
        .testTarget(name: "LagCaptureKitTests", dependencies: ["LagCaptureCore", "LagCaptureMedia"]),
    ]
)
