"""Shared reading and writing of Rasc's String Catalogs."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
CATALOG_DIR = ROOT / "Rasc/Resources"
TABLES = ("Localizable", "InfoPlist", "ServicesMenu", "AppShortcuts")
LANGUAGES = ("pt-BR", "es")
# Names of Rasc's own features. They are the same in every language.
PRODUCT_NAMES = (
    "Rasc", "Scratchpad", "Keep", "Kept", "Thoughts", "Home", "Refine", "Dictate",
    "Voice to Scratchpad", "Quick Search", "Command Palette",
)
SPECIFIER = re.compile(r"%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(lld|llu|ld|lu|lf|d|u|f|@|s)|%%|\$\{\w+\}")


def path(table):
    return CATALOG_DIR / f"{table}.xcstrings"


def load(table):
    return json.loads(path(table).read_text())


def save(table, data):
    text = json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
    path(table).write_text(text + "\n")


def placeholders(text):
    """{position: type}, so a translation may reorder numbered placeholders."""
    found, implicit = {}, 0
    for match in SPECIFIER.finditer(text):
        token = match.group(0)
        if token == "%%":
            continue
        if token.startswith("${"):
            found[token] = token
            continue
        if match.group(1):
            position = int(match.group(1))
        else:
            implicit += 1
            position = implicit
        found[position] = match.group(2)
    return found


def forms(localization):
    """{plural category or "": value} for one language of one entry."""
    if "variations" in localization:
        plural = localization["variations"]["plural"]
        return {category: unit["stringUnit"]["value"] for category, unit in plural.items()}
    if "stringSet" in localization:
        return dict(enumerate(localization["stringSet"]["values"]))
    return {"": localization["stringUnit"]["value"]}


def english(key, entry):
    localization = entry.get("localizations", {}).get("en")
    return forms(localization) if localization else {"": key}


def localization(value, state="translated"):
    def unit(text):
        return {"stringUnit": {"state": state, "value": text}}

    if isinstance(value, dict):
        return {"variations": {"plural": {category: unit(text) for category, text in value.items()}}}
    return unit(value)


def problems(key, entry, translation):
    """Why a translation's placeholders do not match the English."""
    source = english(key, entry)
    reference = placeholders(source.get("other", next(iter(source.values()))))
    found = []
    for category, value in forms(translation).items():
        actual = placeholders(value)
        # "one" may spell the number out ("a thought"); nothing may be invented or retyped.
        if category in ("zero", "one"):
            matches = all(reference.get(position) == kind for position, kind in actual.items())
        else:
            matches = actual == reference
        if not matches:
            found.append(f"placeholders differ {category or ''}: {value!r} vs {key!r}".replace("  ", " "))
    return found
