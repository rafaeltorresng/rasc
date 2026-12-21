// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RascCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "RascCore", targets: ["RascCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.11.1"),
    ],
    targets: [
        .target(
            name: "RascCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            swiftSettings: [
                // Match the app target: Debug keeps the Development store, Release keeps Direct.
                .define("DEBUG", .when(configuration: .debug)),
            ]
        ),
        .testTarget(
            name: "RascCoreTests",
            dependencies: [
                "RascCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ]
)
