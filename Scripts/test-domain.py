#!/usr/bin/env python3
"""Run real domain tests without LaunchServices. Native window suites stay in Xcode."""
import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WINDOW_SUITES = {
    "PanelControllerTests.swift", "HomeWindowControllerTests.swift",
    "SettingsWindowPresentationTests.swift", "WindowFrameStoreTests.swift",
    "AppReliabilityLifecycleTests.swift",
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--checkouts", type=Path, default=ROOT / ".derivedData/Rasc/SourcePackages/checkouts")
parser.add_argument("--package-dir", type=Path, default=ROOT / ".derivedData/DomainVerification")
args = parser.parse_args()
work = args.package_dir.resolve()
checkouts = args.checkouts.resolve()
for name in ["GRDB.swift", "KeyboardShortcuts", "FluidAudio"]:
    if not (checkouts / name / "Package.swift").exists():
        parser.error(f"Resolve Xcode packages first; missing {checkouts / name}")

# Domain, Data, and AI sources live in RascCore.
MOVED_ROOTS = {"Domain", "Data", "AI"}
MOVED_FILES: set[Path] = set()
CORE_SOURCES = ROOT / "Packages/RascCore/Sources/RascCore"
CORE_TESTS = ROOT / "Packages/RascCore/Tests/RascCoreTests"

def is_moved(relative):
    return relative.parts[0] in MOVED_ROOTS or relative in MOVED_FILES

def link(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.is_symlink() and destination.resolve() == source.resolve():
        return
    if destination.exists() or destination.is_symlink():
        parser.error(f"Refusing to overwrite unrelated harness file: {destination}")
    destination.symlink_to(source)

def remove_stale_symlink(destination):
    if destination.is_symlink():
        destination.unlink()
    elif destination.is_dir():
        for child in sorted(destination.rglob("*"), reverse=True):
            if child.is_symlink():
                child.unlink()
        for child in sorted(destination.rglob("*"), reverse=True):
            if child.is_dir() and not any(child.iterdir()):
                child.rmdir()
        if destination.is_dir() and not any(destination.iterdir()):
            destination.rmdir()

for relative_root in ("Domain", "Data", "AI"):
    remove_stale_symlink(work / "Sources/Rasc" / relative_root)
for relative in MOVED_FILES:
    remove_stale_symlink(work / "Sources/Rasc" / relative)

core_harness = work / "Sources/RascCore"
if core_harness.exists():
    for child in sorted(core_harness.rglob("*"), reverse=True):
        if not child.is_symlink():
            continue
        if not (CORE_SOURCES / child.relative_to(core_harness)).exists():
            child.unlink()
    for child in sorted(core_harness.rglob("*"), reverse=True):
        if child.is_dir() and not any(child.iterdir()):
            child.rmdir()

for source in (ROOT / "Rasc").rglob("*.swift"):
    relative = source.relative_to(ROOT / "Rasc")
    if source.name == "RascApp.swift" or is_moved(relative):
        continue
    link(source, work / "Sources/Rasc" / relative)
for source in CORE_SOURCES.rglob("*.swift"):
    link(source, work / "Sources/RascCore" / source.relative_to(CORE_SOURCES))
core_tests_harness = work / "Tests/RascCoreTests"
if core_tests_harness.exists():
    for child in sorted(core_tests_harness.rglob("*"), reverse=True):
        if child.is_symlink() and not (CORE_TESTS / child.relative_to(core_tests_harness)).exists():
            child.unlink()
for source in CORE_TESTS.rglob("*.swift"):
    link(source, core_tests_harness / source.relative_to(CORE_TESTS))
for source in (ROOT / "RascTests").glob("*.swift"):
    if source.name not in WINDOW_SUITES:
        link(source, work / "Tests/RascTests" / source.name)
link(ROOT / "RascTests/Fixtures", work / "Tests/RascTests/Fixtures")
# Historical corpus tests resolve paths relative to #filePath.
link(ROOT / "Evals", work / "Tests/Evals")
link(ROOT / "Evals", work / "Evals")
paths = [checkouts / name for name in ("GRDB.swift", "KeyboardShortcuts", "FluidAudio")]
paths.append(ROOT / "Vendor/ThinkingOrbsKit")
dependencies = ",\n".join(f".package(path: {json.dumps(str(path))})" for path in paths)
(work / "Package.swift").write_text(f'''// swift-tools-version:6.2
import PackageDescription
let package = Package(name: "RascDomainVerification", platforms: [.macOS(.v15)], dependencies: [
{dependencies}
], targets: [
.target(name: "RascCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")], swiftSettings: [.define("DEBUG", .when(configuration: .debug))]),
.target(name: "Rasc", dependencies: ["RascCore", .product(name: "GRDB", package: "GRDB.swift"), .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"), .product(name: "ThinkingOrbsKit", package: "ThinkingOrbsKit"), .product(name: "FluidAudio", package: "FluidAudio")]),
.testTarget(name: "RascCoreTests", dependencies: ["RascCore", .product(name: "GRDB", package: "GRDB.swift")]),
.testTarget(name: "RascTests", dependencies: ["Rasc", "RascCore"], resources: [.copy("Fixtures")])
])
''')
localization_status = subprocess.call([sys.executable, str(ROOT / "Scripts/l10n/check.py")])
print("Running actual sources and domain tests. Five native window suites require Xcode.", flush=True)
# Swift Testing schedules independent suites concurrently. Keep the wall-clock
# benchmarks in their own process so unrelated tests cannot consume their budget.
# Both invocations retain every original assertion and performance threshold.
command = ["xcrun", "swift", "test", "--package-path", str(work)]
functional_status = subprocess.call(command + ["--skip", "AppReliabilityScaleTests"], cwd=ROOT)
benchmark_status = subprocess.call(
    command + ["--skip-build", "--filter", "AppReliabilityScaleTests"], cwd=ROOT
)
raise SystemExit(localization_status or functional_status or benchmark_status)
