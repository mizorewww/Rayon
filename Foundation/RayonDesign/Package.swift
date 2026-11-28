// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "RayonDesign",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(
            name: "RayonDesign",
            targets: ["RayonDesign"]
        ),
    ],
    targets: [
        .target(
            name: "RayonDesign",
            resources: [.process("Resources")]
        ),
    ]
)
