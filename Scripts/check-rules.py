#!/usr/bin/env python3
"""Rasc's rules that a machine can check. Runs in seconds and needs no build.

    python3 Scripts/check-rules.py                      # the source tree
    python3 Scripts/check-rules.py --commits origin/main # also the commits since that one
    python3 Scripts/check-rules.py --release            # also: every migration is recorded
    python3 Scripts/check-rules.py --record-migrations  # while preparing a release: new ones will ship

A rule that comes up twice in review belongs here, not in a document.
"""
import argparse
import hashlib
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ("Rasc", "Packages/RascCore/Sources", "VoiceLanguageReader")
TESTS = ("RascTests", "Packages/RascCore/Tests")
SHIPPED_MIGRATIONS = ROOT / "Scripts/shipped-migrations.txt"
MIGRATIONS = (
    "Packages/RascCore/Sources/RascCore/Data/AppDatabase.swift",
    "Rasc/Features/Clipboard/ClipboardStore.swift",
)

# name, pattern, folders, files where it is allowed (a prefix ending in / allows a folder), why
SOURCE_RULES = [
    ("network", r"\b(URLSession|URLRequest|NWConnection|NWListener|NWPathMonitor|CFSocket|CFReadStream)\b|^import (Network|WebKit)\b", APP,
     ("Rasc/Features/VoiceCapture/VoiceModelDownloadState.swift",),
     "Nothing in the app talks to the network. Only VoiceModelDownloader.xpc (the speech model) and Sparkle (updates) do."),
    ("model", r"^import FoundationModels\b|\bLanguageModelSession\(", APP,
     ("Packages/RascCore/Sources/RascCore/AI/FoundationModelsRefinementProvider.swift",
      "Packages/RascCore/Sources/RascCore/AI/RefineSupportedLocales.swift"),
     "The language model is for Refine alone, one new session per request. Meetings have no summary: it invented things."),
    ("console", r"(?<![\w.])(print|debugPrint|dump|NSLog)\(", APP, ("Rasc/Eval/",),
     "Use Logger. Printed text can hold what someone wrote or said."),
    ("private-logs", r"\\\((?:(?!\.count\b)[^()]|\([^()]*\))*\b(text|content|transcript|title|query|word|words|clipboard)\b(?!\.count\b)(?:(?!\.count\b)[^()]|\([^()]*\))*privacy: *\.public", APP, (),
     "Never log what people write, say or copy. Log a count, a status or a duration."),
    ("audio-files", r"forWriting:|\b(ExtAudioFileCreate|AudioFileCreate|AVAssetWriter|AVAudioRecorder)", APP, ("Rasc/Eval/",),
     "Audio stays in memory. Rasc never writes a recording to disk."),
    ("echo-cancellation", r"setVoiceProcessingEnabled|VoiceProcessingIO", APP, ("Rasc/Features/Meeting/MeetingAudioCapture.swift",),
     "macOS echo cancellation makes the microphone 42 to 47 dB softer for the call itself. Rasc removes echo from the transcript instead."),
    ("dictate-focus", r"\b(NSApp|NSApplication\.shared|\w*[aA]pp|\w*[aA]pplication|target)\.activate\(",
     ("Rasc/Platform/VoiceTextInsertion.swift",), (),
     "Dictate writes where the person is and never brings an app forward."),
    ("copper", r"(?i)copper|\bkeep(Accent|Fill)\b", APP,
     ("Rasc/UI/TransientSurfaceStyle.swift", "Rasc/Features/Scratchpad/ScratchpadView.swift", "Rasc/Features/Home/HomeView.swift",
      "Rasc/Features/Home/HomeReturnSection.swift", "Rasc/Features/Search/HistorySearchView.swift", "Rasc/Features/Meeting/MeetingView.swift",
      "Rasc/Features/Onboarding/OnboardingView.swift", "Rasc/Features/Onboarding/OnboardingScratchpadOverlay.swift"),
     "Copper means Keep and Kept, nothing else. Focus and selection are neutral."),
    ("database-reset", r"eraseDatabaseOnSchemaChange|\.erase\(\)", APP, ("Rasc/Eval/",),
     "Never reset a database to recover from an error. Its notes exist nowhere else."),
    ("isolated-tests", r"NSPasteboard\.general\b|Application Support/Rasc", TESTS, ("RascTests/ScratchpadSessionTests.swift",),
     "Tests use their own folder, defaults and pasteboard (NSPasteboard.withUniqueName()), never the person's."),
]

PACKAGES = {"https://github.com/altic-dev/FluidAudio.git", "https://github.com/sindresorhus/KeyboardShortcuts", "https://github.com/groue/GRDB.swift"}
ENTITLEMENTS = {
    "Rasc/Rasc.entitlements": {"com.apple.security.device.audio-input"},
    "Rasc/Rasc.sparkle.entitlements": {"com.apple.security.device.audio-input", "com.apple.security.cs.disable-library-validation"},
    "VoiceModelDownloader/VoiceModelDownloader.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.network.client"},
    "VoiceLanguageReader/VoiceLanguageReader.entitlements": {"com.apple.security.app-sandbox"},
}
# Every agent reads AGENTS.md in every session. Blind runs did no better with 8 KB of it: Experiments/AgentDocs.
AGENTS_LIMIT = 2_500
# Kept as they were written; their links may point at things that are gone.
HISTORY = ("Experiments/", "Evals/", "docs/releases/", "docs/evidence/", "Vendor/")
COMMIT = re.compile(r"^(?:Revert \"|(feat|fix|docs|test|chore|refactor|perf|style|build|ci|revert)(\([\w./, -]+\))?!?: \S)")
TRAILER = re.compile(r"(?im)^(co-authored-by:|signed-off-by: .*\b(claude|copilot|bot)\b|.*\b(generated|built|made) with \[)")

problems = []


def problem(rule, where, why):
    problems.append(f"{where}: [{rule}] {why}")


def git(*arguments):
    return subprocess.run(["git", *arguments], cwd=ROOT, capture_output=True, text=True, check=True).stdout


def swift_files(folders):
    for folder in folders:
        path = ROOT / folder
        yield from [path] if path.is_file() else sorted(path.rglob("*.swift"))


def check_sources():
    for rule, pattern, folders, allowed, why in SOURCE_RULES:
        expression = re.compile(pattern)
        for entry in (*folders, *allowed):
            if not (ROOT / entry).exists():
                problem(rule, "Scripts/check-rules.py", f"{entry} is gone. Point the rule at where that code lives now.")
        for file in swift_files(folders):
            name = file.relative_to(ROOT).as_posix()
            if any(name == entry or (entry.endswith("/") and name.startswith(entry)) for entry in allowed):
                continue
            for number, line in enumerate(file.read_text().splitlines(), 1):
                if not line.lstrip().startswith("//") and expression.search(line):
                    problem(rule, f"{name}:{number}", why)


def check_project():
    project = (ROOT / "Rasc.xcodeproj/project.pbxproj").read_text()
    floors = set(re.findall(r"MACOSX_DEPLOYMENT_TARGET = ([\d.]+);", project))
    if floors != {"15.0"}:
        problem("platform-floor", "project.pbxproj", f"Rasc runs on macOS 15.0; found {sorted(floors)}. Gate newer APIs with #available.")
    versions = set(re.findall(r"MARKETING_VERSION = ([^;]+);", project))
    if not all(re.fullmatch(r"0\.4\.\d+", version) for version in versions):
        problem("version", "project.pbxproj", f"The maintainer keeps Rasc on 0.4.x, however much a release adds; found {sorted(versions)}. Raise only the last number.")
    for url in set(re.findall(r'repositoryURL = "([^"]+)"', project)) - PACKAGES:
        problem("dependency", "project.pbxproj", f"{url} is a new dependency. The maintainer decides that; then add it to PACKAGES.")
    for name, expected in ENTITLEMENTS.items():
        if set(plistlib.loads((ROOT / name).read_bytes())) != expected:
            problem("entitlements", name, f"Expected exactly {sorted(expected)}. The app has no network entitlement; only the downloader does.")


def migrations():
    """Every migration's name and a hash of its code, comments and spaces aside."""
    for name in MIGRATIONS:
        source = (ROOT / name).read_text()
        for match in re.finditer(r'registerMigration\(\s*"([^"]+)"[^{]*\{', source):
            depth, end = 1, match.end()
            while depth:
                depth += {"{": 1, "}": -1}.get(source[end], 0)
                end += 1
            code = [line for line in source[match.end():end].splitlines() if not line.lstrip().startswith("//")]
            body = "".join("".join(code).split())
            yield match[1], hashlib.sha256(body.encode()).hexdigest()[:16]


def shipped_migrations():
    return dict(line.split() for line in SHIPPED_MIGRATIONS.read_text().splitlines() if line.strip())


def check_migrations(release):
    current, shipped = dict(migrations()), shipped_migrations()
    for name, digest in shipped.items():
        if current.get(name) != digest:
            problem("migrations", name, "This migration is on people's Macs. Never change, rename or remove it: add a new one after it.")
    if release:
        for name in current.keys() - shipped.keys():
            problem("migrations", name, "Not recorded as shipped. Run Scripts/check-rules.py --record-migrations.")


def check_links():
    for file in sorted(ROOT.glob("*.md")) + sorted((ROOT / "docs").rglob("*.md")):
        name = file.relative_to(ROOT).as_posix()
        if name.startswith(HISTORY) or name == "CHANGELOG.md":
            continue
        for target in re.findall(r"\]\(([^)#\s]+)[^)]*\)", file.read_text()):
            if not re.match(r"[a-z]+:", target) and not (file.parent / target).exists():
                problem("links", name, f"{target} does not exist.")
    for name in git("ls-files", "*.swift", "*.sh", "*.py", "*.yml").split("\n"):
        if name and not name.startswith(HISTORY) and (ROOT / name).exists():
            for target in set(re.findall(r"(?<![\w/])docs/[\w./-]+\.md\b", (ROOT / name).read_text())):
                if not (ROOT / target).exists():
                    problem("links", name, f"{target} does not exist. Say the reason here instead.")


def shown_text(entry):
    """Every text in a String Catalog entry, plurals included, without the notes for translators."""
    if isinstance(entry, dict):
        for key, value in entry.items():
            if key == "value" and isinstance(value, str):
                yield value
            elif key != "comment":
                yield from shown_text(value)


def check_words():
    texts = [("README.md", line) for line in (ROOT / "README.md").read_text().splitlines()]
    for catalog in sorted((ROOT / "Rasc").rglob("*.xcstrings")):
        for key, entry in json.loads(catalog.read_text())["strings"].items():
            texts += [(catalog.name, text) for text in (key, *shown_text(entry))]
    for name, text in texts:
        if re.search(r"\b(AI|IA)\b", text):
            problem("words", name, f"“{text[:60]}” says AI. Say what it does for the person instead.")


def check_agents():
    size = len((ROOT / "AGENTS.md").read_bytes())
    if size > AGENTS_LIMIT:
        problem("agents", "AGENTS.md", f"{size} bytes, over {AGENTS_LIMIT}. Turn a rule into a check or a test, or replace one.")


def check_commits(base):
    noticed = False
    for commit in git("log", "--no-merges", "--format=%h", f"{base}..HEAD").split():
        subject, _, body = git("log", "-1", "--format=%B", commit).partition("\n")
        match = COMMIT.match(subject)
        files = git("show", "--format=", "--name-only", commit).split("\n")
        noticed |= bool(match) and match[1] in ("feat", "fix") and any(
            name.startswith(("Rasc/", "Packages/RascCore/Sources/")) and not name.startswith("Rasc/Eval/") for name in files)
        if not match:
            problem("commits", commit, f"“{subject}” is not a Conventional Commit, such as fix(voice): keep the last word.")
        if TRAILER.search(body):
            problem("commits", commit, "No Co-Authored-By or other attribution lines.")
    if noticed and "CHANGELOG.md" not in git("diff", "--name-only", f"{base}...HEAD").split("\n"):
        problem("changelog", "CHANGELOG.md", "People will notice this change: say it under [Unreleased], in their words.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--commits", metavar="BASE")
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--record-migrations", action="store_true")
    options = parser.parse_args()
    if options.record_migrations:
        # Those already recorded keep their hash, so recording never approves a changed one.
        recorded = dict(migrations()) | shipped_migrations()
        SHIPPED_MIGRATIONS.write_text("".join(f"{name} {digest}\n" for name, digest in recorded.items()))
    check_sources()
    check_project()
    check_migrations(options.release)
    check_links()
    check_words()
    check_agents()
    if options.commits:
        check_commits(options.commits)
    print("\n".join(problems) or "Rules: OK")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
