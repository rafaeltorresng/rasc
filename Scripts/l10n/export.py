#!/usr/bin/env python3
"""Writes the strings to translate, one JSON file per area, for the translators.

    python3 Scripts/l10n/export.py [--missing pt-BR]

Files land in .derivedData/l10n/<area>.json. Run sync.py first: the area comes
from the last build's extraction files.
"""
import argparse
import json
import re
from pathlib import Path

import catalog
from sync import stringsdata

OUTPUT = catalog.ROOT / ".derivedData/l10n"
LIMIT = 250
# First match wins.
AREAS = (
    ("meeting", "Features/Meeting/"), ("meeting", "Domain/Meeting"),
    ("voice", "Features/VoiceCapture/"), ("voice", "VoiceTextInsertion"), ("voice", "Notch"),
    ("voice", "VoiceCustomWord"), ("clipboard", "Features/Clipboard/"),
    ("home-search", "Features/Home/"), ("home-search", "Features/Search/"), ("home-search", "Domain/Note"),
    ("onboarding", "Features/Onboarding/"), ("settings", "/Settings/"), ("settings", "Shortcut"),
    ("scratchpad", "Features/Scratchpad/"), ("scratchpad", "Domain/Refinement"),
    ("commands-menus", "Features/Commands/"), ("commands-menus", "MenuBarController"),
    ("commands-menus", "RascApp"), ("app", ""),
)


def locations():
    found = {}
    for file in stringsdata():
        data = json.loads(file.read_text())
        source = data.get("source", "")
        if not source.startswith(str(catalog.ROOT)):
            continue
        name = Path(source).relative_to(catalog.ROOT).as_posix()
        for entries in data.get("tables", {}).values():
            for entry in entries:
                line = entry.get("location", {}).get("startingLine", 0)
                key = entry["key"]
                found[key] = min(found.get(key, (name, line)), (name, line))
    return found


def comment(entry, english):
    notes = [entry.get("comment", "").strip()]
    text = json.dumps(english, ensure_ascii=False)
    names = [name for name in catalog.PRODUCT_NAMES if re.search(rf"\b{re.escape(name)}\b", text)]
    # "Rasc" alone needs no reminder; the others are also ordinary words.
    if names := [name for name in names if name != "Rasc"]:
        notes.append("Keep in English where they name the feature: " + ", ".join(names) + ".")
    return " ".join(note for note in notes if note)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--missing", choices=catalog.LANGUAGES, help="only what this language still lacks")
    args = parser.parse_args()
    where = locations()
    areas = {}
    for table in catalog.TABLES:
        for key, entry in catalog.load(table)["strings"].items():
            if not entry.get("shouldTranslate", True):
                continue
            if args.missing and args.missing in entry.get("localizations", {}):
                continue
            forms = catalog.english(key, entry)
            plural = forms if "other" in forms else None
            if plural:
                english = forms["other"]
            elif 0 in forms:
                english = list(forms.values())
            else:
                english = forms[""]
            file, line = where.get(key, ("Rasc/Info.plist", 0))
            area = "system" if table != "Localizable" else next(area for area, part in AREAS if part in file)
            areas.setdefault(area, []).append((file, line, {
                "key": key, "english": english, "comment": comment(entry, english), "file": file, "plural": plural,
            }))
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for old in OUTPUT.glob("*.json"):
        old.unlink()
    total = 0
    for area, items in sorted(areas.items()):
        items = [item for _, _, item in sorted(items, key=lambda x: (x[0], x[1], x[2]["key"]))]
        total += len(items)
        parts = [items[i:i + LIMIT] for i in range(0, len(items), LIMIT)]
        for number, part in enumerate(parts, 1):
            name = f"{area}-{number}" if len(parts) > 1 else area
            (OUTPUT / f"{name}.json").write_text(json.dumps(part, ensure_ascii=False, indent=1) + "\n")
            print(f"{name}: {len(part)}")
    print(f"{total} strings in {OUTPUT}")


if __name__ == "__main__":
    main()
