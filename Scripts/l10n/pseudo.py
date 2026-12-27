#!/usr/bin/env python3
"""Writes a fake translation: every value in brackets and about 40% longer.

    python3 Scripts/l10n/export.py
    python3 Scripts/l10n/pseudo.py /tmp/pseudo.json
    python3 Scripts/l10n/apply.py pt-BR /tmp/pseudo.json

Then build, run the offscreen gallery with `-AppleLanguages "(pt-BR)"`, look at
the images and `git checkout Rasc/Resources`. Text without brackets is not in
the catalog; a cut "]" is a layout that will not hold a translation.
"""
import json
import math
import sys
from pathlib import Path

from export import OUTPUT


def fake(text):
    if text.startswith("${"):
        return f"[{text}]"
    padding = math.ceil(len(text) * 0.4)
    filler = ("óõ çñ " * (padding // 6 + 1))[:max(padding - 1, 1)].rstrip()
    return f"[{text} {filler}]"


def main():
    translations = {}
    for file in sorted(OUTPUT.glob("*.json")):
        for item in json.loads(file.read_text()):
            if item["plural"]:
                translations[item["key"]] = {category: fake(text) for category, text in item["plural"].items()}
            elif isinstance(item["english"], list):
                translations[item["key"]] = [fake(text) for text in item["english"]]
            else:
                translations[item["key"]] = fake(item["english"])
    Path(sys.argv[1]).write_text(json.dumps(translations, ensure_ascii=False, indent=1))
    print(f"{len(translations)} fake translations")


if __name__ == "__main__":
    main()
