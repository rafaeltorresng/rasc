#!/usr/bin/env python3
"""Build Round8Bench (Release) against the app's pinned FluidAudio plus patches/fluidaudio-386f719-round8.patch.

build_bench.py <scratch-package-dir> --app <repo with Rasc/ at the revision to compare> --fluidaudio <patched checkout>
               --repositories <SwiftPM bare repositories of the app's other dependencies>
The app's batch and live code is copied from VoiceModel.swift; only `private` is dropped from static members.
"""
import json
import subprocess
import sys
from pathlib import Path

ROUND8 = Path(__file__).resolve().parents[1]
REMOTES = {
    "https://github.com/huggingface/swift-transformers": "swift-transformers",
    "https://github.com/huggingface/swift-jinja.git": "swift-jinja",
    "https://github.com/huggingface/swift-huggingface.git": "swift-huggingface",
    "https://github.com/apple/swift-collections.git": "swift-collections",
    "https://github.com/apple/swift-crypto.git": "swift-crypto",
    "https://github.com/apple/swift-asn1.git": "swift-asn1",
    "https://github.com/mattt/EventSource.git": "EventSource",
    "https://github.com/ibireme/yyjson.git": "yyjson",
}


def option(name):
    return Path(sys.argv[sys.argv.index(name) + 1]).resolve()


pkg, app, fluid, repos = Path(sys.argv[1]).resolve(), option("--app"), option("--fluidaudio"), option("--repositories")
sources = pkg / "Sources/Round8Bench"
sources.mkdir(parents=True, exist_ok=True)
for src in (ROUND8 / "Bench/Sources/Round8Bench").glob("*.swift"):
    dst = sources / src.name
    dst.unlink(missing_ok=True)
    dst.symlink_to(src)
text = (app / "Rasc/Features/VoiceCapture/VoiceModel.swift").read_text()
body = text[text.index("enum VoiceRecordingTranscription {"):]
body = body.replace("private static func", "static func").replace("private static let", "static let")
(sources / "RascTranscription.generated.swift").write_text(
    "// Generated from VoiceModel.swift; `private` dropped from static members, no other change.\n"
    "import Accelerate\nimport FluidAudio\nimport Foundation\n\n" + body)
(pkg / "Package.swift").write_text(f"""// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "Round8Bench", platforms: [.macOS(.v15)],
    dependencies: [.package(path: {json.dumps(str(fluid))})],
    targets: [.executableTarget(name: "Round8Bench", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
                                swiftSettings: [.swiftLanguageMode(.v5)])])
""")
config = pkg / ".swiftpm/configuration"
config.mkdir(parents=True, exist_ok=True)
(config / "mirrors.json").write_text(json.dumps({"version": 1, "object": [
    {"original": url, "mirror": str(next(repos.glob(name + "-*")))} for url, name in REMOTES.items()]}, indent=1))
pins = json.loads((app / "Rasc.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())
pins["pins"] = [p for p in pins["pins"] if p["identity"] not in {"fluidaudio", "grdb.swift", "keyboardshortcuts"}]
pins.pop("originHash", None)
(pkg / "Package.resolved").write_text(json.dumps(pins, indent=2))
subprocess.run(["xcrun", "swift", "build", "-c", "release", "--package-path", str(pkg)], check=True)
print(pkg / ".build/release/Round8Bench")
