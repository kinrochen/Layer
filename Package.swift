// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Layer",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Layer", targets: ["Layer"])],
    targets: [
        .target(name: "LayerCore"),
        .executableTarget(name: "Layer", dependencies: ["LayerCore"]),
        .testTarget(name: "LayerCoreTests", dependencies: ["LayerCore"])
    ]
)
