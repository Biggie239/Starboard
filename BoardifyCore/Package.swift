// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "BoardifyCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "BoardifyCore", targets: ["BoardifyCore"]),
    ],
    targets: [
        .target(name: "BoardifyCore"),
        .testTarget(
            name: "BoardifyCoreTests",
            dependencies: ["BoardifyCore"]
        ),
    ]
)
