// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "HapticsEngine",
    // macOS, so that the tests run with `swift test`
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "HapticsEngine", targets: ["HapticsEngine"]),
        .library(name: "HapticsEngineVideo", targets: ["HapticsEngineVideo"]),
    ],
    targets: [
        .target(name: "HapticsEngine"),
        // A product of its own, so that apps that show no video don't link UIKit views
        .target(name: "HapticsEngineVideo", dependencies: ["HapticsEngine"]),
        .testTarget(
            name: "HapticsEngineTests",
            dependencies: ["HapticsEngine"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "HapticsEngineVideoTests", dependencies: ["HapticsEngineVideo"]),
    ]
)
