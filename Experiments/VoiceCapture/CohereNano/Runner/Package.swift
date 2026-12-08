// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CohereNanoBench",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "CohereNanoBench",
            swiftSettings: [
                .unsafeFlags(["-O"])
            ],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreML"),
            ]
        )
    ]
)
