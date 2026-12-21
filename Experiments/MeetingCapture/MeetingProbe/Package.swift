// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MeetingProbe",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(
            url: "https://github.com/altic-dev/FluidAudio.git",
            revision: "386f7195670b77f2954c7ee143ec63fcb50b6c3b"
        )
    ],
    targets: [
        .target(
            name: "MeetingProbeCore",
            dependencies: []
        ),
        .executableTarget(
            name: "MeetingProbe",
            dependencies: [
                "MeetingProbeCore",
                .product(name: "FluidAudio", package: "FluidAudio")
            ]
        ),
        .testTarget(
            name: "MeetingProbeTests",
            dependencies: ["MeetingProbeCore"]
        )
    ]
)
