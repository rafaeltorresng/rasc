// swift-tools-version: 6.0
// Research harness only: compares Rasc's Fluid Speech Pro (FluidAudio / Core ML) with two
// Metal ports of Cohere Transcribe 2.0 Nano. Not part of the app; never linked into Rasc.
//
// Paths to the three engines come from the environment (see ../scripts/setup.sh):
//   RASC_FLUIDAUDIO_DIR   FluidAudio checkout at Rasc's pinned revision
//   COHERE_METAL_DIR_SRC  BradleyFarquharson/cohere-metal checkout
//   NANOATTENTION_DIR     justrach/nanoattention checkout with zig-out/lib/libcohere.a built
import Foundation
import PackageDescription

let env = ProcessInfo.processInfo.environment
func required(_ key: String) -> String {
    guard let value = env[key], !value.isEmpty else { fatalError("Set \(key); see scripts/setup.sh") }
    return value
}
let fluid = required("RASC_FLUIDAUDIO_DIR")
let cohereMetal = required("COHERE_METAL_DIR_SRC")
let nano = required("NANOATTENTION_DIR")

let package = Package(
    name: "ASRBench",
    platforms: [.macOS("26.0")],  // cohere-metal needs Metal 4 tensor ops (macOS 26).
    dependencies: [
        .package(path: fluid),
        .package(path: cohereMetal),
    ],
    targets: [
        .target(name: "CCohereASR", path: "Sources/CCohereASR"),
        .executableTarget(
            name: "ASRBench",
            dependencies: [
                "CCohereASR",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "CohereMetal", package: "cohere-metal"),
            ],
            linkerSettings: [
                .unsafeFlags(["-L\(nano)/zig-out/lib", "-lcohere"]),
                .linkedFramework("Metal"),
                .linkedFramework("Foundation"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreML"),
                .linkedLibrary("objc"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
