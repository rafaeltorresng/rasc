#!/usr/bin/env python3
"""Brings the String Catalogs up to date with the sources.

Builds Rasc with string extraction on for every target (packages do not extract
on their own), then merges what the compiler found into Rasc/Resources/*.xcstrings.
Translations already in the catalogs are kept.

    python3 Scripts/l10n/sync.py [--no-build] [--plurals forms.json ...]

A string with a count needs English plural forms: pass them once, as
{"%lld thoughts": {"one": "%lld thought", "other": "%lld thoughts"}}.
"""
import argparse
import json
import plistlib
import subprocess
from pathlib import Path

import catalog

DERIVED = catalog.ROOT / ".derivedData/Rasc"


def stringsdata():
    """The extraction files of Rasc's own two targets, for sources that still exist."""
    found = []
    base = DERIVED / "Build/Intermediates.noindex"
    for pattern in ("Rasc.build/*/Rasc.build", "RascCore.build/*/RascCore.build"):
        for folder in base.glob(pattern):
            for file in folder.rglob("*.stringsdata"):
                source = json.loads(file.read_text()).get("source", "")
                if Path(source).is_absolute() and not Path(source).exists():
                    continue
                found.append(file)
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--no-build", action="store_true")
    parser.add_argument("--plurals", nargs="*", type=Path, default=[])
    args = parser.parse_args()
    if not args.no_build:
        subprocess.run([
            "xcodebuild", "-project", "Rasc.xcodeproj", "-scheme", "Rasc", "-configuration", "Debug",
            "-derivedDataPath", str(DERIVED), "SWIFT_EMIT_LOC_STRINGS=YES", "-quiet", "build",
        ], cwd=catalog.ROOT, check=True)
    files = stringsdata()
    if not files:
        parser.error("No extraction files; build first.")
    command = ["xcrun", "xcstringstool", "sync", *map(str, map(catalog.path, catalog.TABLES))]
    for file in files:
        command += ["--stringsdata", str(file)]
    subprocess.run(command, check=True)

    plurals = {}
    for file in args.plurals:
        plurals.update(json.loads(file.read_text()))

    # Two tables have no extraction: the Info.plist texts and the Services menu item.
    info = plistlib.loads((catalog.ROOT / "Rasc/Info.plist").read_bytes())
    manual = {
        "InfoPlist": {key: info[key] for key in ("NSMicrophoneUsageDescription", "NSAudioCaptureUsageDescription")},
        "ServicesMenu": {item["NSMenuItem"]["default"]: item["NSMenuItem"]["default"] for item in info["NSServices"]},
    }
    for table in catalog.TABLES:
        data = catalog.load(table)
        strings = data["strings"]
        for key, value in manual.get(table, {}).items():
            entry = strings.setdefault(key, {})
            entry["extractionState"] = "manual"
            entry.setdefault("localizations", {})["en"] = catalog.localization(value)
        for key, entry in list(strings.items()):
            if entry.get("extractionState") == "stale":
                del strings[key]
                continue
            if table == "Localizable" and key in plurals:
                entry.setdefault("localizations", {})["en"] = catalog.localization(plurals[key])
            if key in catalog.PRODUCT_NAMES:
                entry["comment"] = "Product name; the same in every language."
                entry["shouldTranslate"] = False
            elif not catalog.SPECIFIER.sub("", key).strip(" ·—–-:,.()/×+…“”\"'\n%"):
                entry["shouldTranslate"] = False
        catalog.save(table, data)
        print(f"{table}: {len(strings)} strings")


if __name__ == "__main__":
    main()
