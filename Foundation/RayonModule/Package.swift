// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "RayonModule",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(
            name: "RayonModule",
            type: .static,
            targets: ["RayonModule"]
        ),
    ],
    dependencies: [
        .package(name: "RayonSSH", path: "../RayonSSH"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/Lakr233/wcdb.xcframework", from: "2.1.26102501"),
        .package(url: "https://github.com/marksands/BetterCodable", from: "0.4.0"),
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.1.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.20"),
        .package(url: "https://github.com/Lakr233/DpkgVersion", from: "1.0.4"),
        .package(url: "https://github.com/Lakr233/ConfigurableKit", from: "4.2.0"),
        .package(name: "Logger", path: "../Logger"),
        .package(name: "Telemetry", path: "../Telemetry"),
        .package(name: "RayonDesign", path: "../RayonDesign"),
        .package(name: "RayonEditor", path: "../RayonEditor"),
        .package(name: "RayonTerminal", path: "../RayonTerminal"),
        .package(url: "https://github.com/mizorewww/UURemoteKit.git", from: "0.4.1"),
        .package(url: "https://github.com/royalapplications/royalvnc.git", revision: "090b96eddeee183e9fec293c5cd881d302a4349d"),
    ],
    targets: [
        .target(
            name: "RayonModule",
            dependencies: [
                "RayonSSH",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "WCDBSwift", package: "wcdb.xcframework"),
                .product(name: "BetterCodable", package: "BetterCodable"),
                .product(name: "OrderedCollections", package: "swift-collections"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .product(name: "DpkgVersion", package: "DpkgVersion"),
                .product(name: "ConfigurableKit", package: "ConfigurableKit"),
                "Logger",
                "Telemetry",
                "RayonDesign",
                "RayonEditor",
                "RayonTerminal",
                // iOS builds leave UU Remote out entirely.
                .product(name: "UURemoteKit", package: "UURemoteKit", condition: .when(platforms: [.macOS])),
                .product(name: "RoyalVNCKit", package: "royalvnc"),
                "RayonPTY",
            ],
            resources: [.process("Resources")]
        ),
        .target(name: "RayonPTY"),
        .testTarget(
            name: "RayonModuleTests",
            dependencies: [
                "RayonModule",
                "RayonSSH",
                "RayonPTY",
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "ConfigurableKit", package: "ConfigurableKit"),
            ]
        ),
    ]
)
