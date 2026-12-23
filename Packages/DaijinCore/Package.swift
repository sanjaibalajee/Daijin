// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DaijinCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "DaijinCore",
            targets: ["DaijinCore"]
        ),
    ],
    dependencies: [
        // MIT. Notice reproduced in THIRD_PARTY_NOTICES.md and in the app's Acknowledgements.
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    ],
    targets: [
        .target(
            name: "DaijinCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "DaijinCoreTests",
            dependencies: ["DaijinCore"]
        ),
    ]
)
