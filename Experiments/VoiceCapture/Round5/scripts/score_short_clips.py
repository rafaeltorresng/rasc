#!/usr/bin/env python3
"""Score ShortClipProbe `crops` output: how blank-recovery strategies compare with ordinary first passes.

Crops have no human reference. A word counts as supported when the decode of the
whole clip contains it; this is a precision proxy for invented or wrong-language text.
Usage: score_short_clips.py crops.jsonl [minimum signal frames, default 3]
"""
import collections
import json
import re
import sys
import unicodedata


def words(text):
    text = unicodedata.normalize("NFC", text.lower())
    return re.sub(r"[^\w\s']", " ", text).split()


def support(hypothesis, whole):
    available = collections.Counter(words(whole))
    hyp = words(hypothesis)
    return sum(1 for word in hyp if available[word] > 0), len(hyp)


rows = []
for line in open(sys.argv[1]):
    try:
        rows.append(json.loads(line))
    except ValueError:
        pass
gate = int(sys.argv[2]) if len(sys.argv) > 2 else 3
blank = [r for r in rows if not words(r["base"]) and r["active"] >= gate]
print(f"crops {len(rows)}; blank first pass with >= {gate} signal frames: {len(blank)}")


def agree(*names):
    def pick(row):
        for i, a in enumerate(names):
            for b in names[i + 1:]:
                if words(row[a]) and words(row[a]) == words(row[b]):
                    return row[a]
        return ""
    return pick


strategies = {
    "first non-empty of lead200, lead1000": lambda r: r["lead200"] if words(r["lead200"]) else r["lead1000"],
    "lead200 only": lambda r: r["lead200"],
    "lead1000 only": lambda r: r["lead1000"],
    "lead200 and lead1000 agree (adopted)": agree("lead200", "lead1000"),
    "any 2 of lead200/500/1000 agree": agree("lead200", "lead500", "lead1000"),
}
for name, pick in strategies.items():
    recovered = supported = total = unsupported = 0
    for row in blank:
        out = pick(row)
        if words(out):
            recovered += 1
            hit, n = support(out, row["whole"])
            supported += hit
            total += n
            unsupported += hit * 2 < n
    print(f"{name:38s} recovered {recovered:4d}/{len(blank)}  supported words {100 * supported / max(1, total):5.1f}%"
          f"  mostly unsupported {unsupported}")

supported = total = unsupported = count = 0
for row in rows:
    if words(row["base"]):
        hit, n = support(row["base"], row["whole"])
        supported += hit
        total += n
        count += 1
        unsupported += hit * 2 < n
print(f"{'ordinary non-blank first passes':38s} {count:4d} crops  supported words {100 * supported / total:5.1f}%"
      f"  mostly unsupported {unsupported} ({100 * unsupported / count:.1f}%)")
