#!/usr/bin/env python3
"""Fails when Rasc's translations or String Catalogs fall behind the sources.

    python3 Scripts/l10n/check.py                        # literals and placeholders
    python3 Scripts/l10n/check.py --require-translations # also: nothing left to translate
    python3 Scripts/l10n/check.py --write-allowlist      # after reviewing new literals

Missing translations are not an error until REQUIRE_TRANSLATIONS below is True.
"""
import argparse
import re
import sys

import catalog
from swift_literals import HOLE, literals

# Turn on once pt-BR and es have landed.
REQUIRE_TRANSLATIONS = False

ALLOWLIST = catalog.ROOT / "Scripts/l10n/not-visible.txt"
SOURCES = ("Rasc", "Packages/RascCore/Sources", "VoiceModelDownloader")
# Nothing in these is shown: evaluation tools, model prompts, language checks, recognition word lists.
SKIPPED = (
    "Rasc/Eval/", "Packages/RascCore/Sources/RascCore/AI/",
    "Rasc/Features/VoiceCapture/VoiceDeveloperVocabulary.swift",
    "Rasc/Features/VoiceCapture/VoiceRestarts.swift",
)
NOT_SHOWN_LINE = re.compile(
    r"logger|Logger|\.log\(|\.(debug|notice|fault|warning|info|error)\(\"|fatalError|precondition|assert|"
    r"print\(|fputs|NSLog|sql:|#Preview|accessibilityIdentifier|systemName:|systemImage|comment:\s*$"
)
SQL = re.compile(r"\b(SELECT|INSERT INTO|UPDATE \w+ SET|DELETE FROM|CREATE (TABLE|INDEX|TRIGGER|VIRTUAL)|WHERE)\b")


def looks_visible(text):
    words = text.replace(HOLE, " ")
    return bool(re.search(r"[A-Za-zÀ-ÿ]{1,} +[A-Za-zÀ-ÿ]", words) or re.match(r"^[A-Z][a-z]+…?$", words))


def key_matchers(keys):
    """A literal with interpolations matches the key the compiler made of it."""
    patterns = []
    for key in keys:
        parts = []
        last = 0
        for match in catalog.SPECIFIER.finditer(key):
            parts.append(key[last:match.start()])
            parts.append("%" if match.group(0) == "%%" else HOLE)
            last = match.end()
        parts.append(key[last:])
        patterns.append("".join(parts))
    return set(patterns) | set(keys)


def unlisted_literals():
    known = set()
    for table in catalog.TABLES:
        for key, entry in catalog.load(table)["strings"].items():
            known |= key_matchers([key, *catalog.english(key, entry).values()])
    for folder in SOURCES:
        for file in sorted((catalog.ROOT / folder).rglob("*.swift")):
            name = file.relative_to(catalog.ROOT).as_posix()
            if name.startswith(SKIPPED):
                continue
            for line, text, before in literals(file.read_text()):
                if not looks_visible(text) or text in known:
                    continue
                if NOT_SHOWN_LINE.search(before) or SQL.search(text):
                    continue
                yield name, line, text.replace(HOLE, "{}").replace("\n", "\\n")


def catalog_problems(require_translations):
    found = []
    for table in catalog.TABLES:
        for key, entry in catalog.load(table)["strings"].items():
            if not entry.get("shouldTranslate", True):
                continue
            source = catalog.english(key, entry)
            if "%lld" in key and table == "Localizable" and "other" in source and "one" not in source:
                found.append(f"{table}: {key!r} has no English form for one")
            for language in catalog.LANGUAGES:
                translation = entry.get("localizations", {}).get(language)
                if translation is None:
                    if require_translations:
                        found.append(f"{table}: {key!r} has no {language} translation")
                    continue
                if require_translations and set(source) - set(catalog.forms(translation)):
                    found.append(f"{table}: {key!r} is missing {language} plural forms")
                found += [f"{table} {language}: {problem}" for problem in catalog.problems(key, entry, translation)]
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--require-translations", action="store_true", default=REQUIRE_TRANSLATIONS)
    parser.add_argument("--write-allowlist", action="store_true")
    args = parser.parse_args()
    unlisted = list(unlisted_literals())
    if args.write_allowlist:
        lines = sorted({f"{name}\t{text}" for name, _, text in unlisted})
        ALLOWLIST.write_text("# Literals that are never shown, one per line: file, tab, text.\n" + "\n".join(lines) + "\n")
        print(f"{len(lines)} literals allowed")
        return 0
    allowed = set(ALLOWLIST.read_text().splitlines()) if ALLOWLIST.exists() else set()
    found = [
        f"{name}:{line}: not in the String Catalog: {text!r}"
        for name, line, text in unlisted if f"{name}\t{text}" not in allowed
    ]
    found += catalog_problems(args.require_translations)
    if found:
        print("\n".join(found))
        print(f"\n{len(found)} localization problems. Visible text: String(localized:) then Scripts/l10n/sync.py."
              " Never shown: Scripts/l10n/check.py --write-allowlist.")
        return 1
    print("Localization: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
