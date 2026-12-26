#!/usr/bin/env python3
"""Puts translations into the String Catalogs.

    python3 Scripts/l10n/apply.py pt-BR meeting.json voice.json …

Each file is {key: translation}. A translation is a string; {"one": …, "other": …}
for a key exported with "plural"; a list for one exported with a list (the
Shortcuts phrases). Nothing is written if any of them does not fit its key.
"""
import argparse
import json
import sys
from pathlib import Path

import catalog


def entry_localization(value):
    if isinstance(value, list):
        return {"stringSet": {"state": "translated", "values": value}}
    return catalog.localization(value)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("language", choices=catalog.LANGUAGES)
    parser.add_argument("files", nargs="+", type=Path)
    args = parser.parse_args()
    translations = {}
    for file in args.files:
        translations.update(json.loads(file.read_text()))
    tables = {table: catalog.load(table) for table in catalog.TABLES}
    problems, applied = [], set()
    for table, data in tables.items():
        for key, entry in data["strings"].items():
            if key not in translations or not entry.get("shouldTranslate", True):
                continue
            value = translations[key]
            source = catalog.english(key, entry)
            expected = dict if "other" in source else list if 0 in source else str
            if not isinstance(value, expected) or (expected is dict and not {"one", "other"} <= set(value)):
                problems.append(f"{key!r}: expected {expected.__name__}" + (" with one and other" if expected is dict else ""))
                continue
            localization = entry_localization(value)
            problems += catalog.problems(key, entry, localization)
            entry.setdefault("localizations", {})[args.language] = localization
            applied.add(key)
    problems += [f"{key!r}: not a key to translate" for key in set(translations) - applied if not any(repr(key) in p for p in problems)]
    if problems:
        print("\n".join(sorted(problems)))
        return 1
    for table, data in tables.items():
        catalog.save(table, data)
    print(f"{len(applied)} {args.language} translations applied")
    return 0


if __name__ == "__main__":
    sys.exit(main())
