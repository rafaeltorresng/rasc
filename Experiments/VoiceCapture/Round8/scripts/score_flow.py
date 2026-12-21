#!/usr/bin/env python3
"""Round 8 Stop -> text scores: score_flow.py LABEL=dir [...] [--out-json F]. Each dir holds FlowBench runs."""
import json
import statistics
import sys
from collections import defaultdict
from pathlib import Path


def q(values, p):
    values = sorted(values)
    return values[min(len(values) - 1, int(p * len(values)))]


def cell(rows):
    col = lambda f: [f(r) for r in rows]
    med = lambda f: round(statistics.median(col(f)), 1)
    first = [r["firstDecode"] for r in rows if r["firstDecode"] >= 0]
    return {
        "n": len(rows),
        "stopToText": {"p50": med(lambda r: r["stopToText"]), "max": round(max(col(lambda r: r["stopToText"])), 1)},
        # parts of Stop -> text (medians)
        "tail": med(lambda r: r["tail"]), "previewDrain": med(lambda r: r["previewDrain"]), "modelWait": med(lambda r: r["modelWait"]),
        "finalDecode": med(lambda r: r["finalDecode"]),
        "other": med(lambda r: r["seal"] + r["prepareAudio"] + r["cleanup"] + r["postText"]),
        # work that happens while the user is still talking
        "load": {"p50": med(lambda r: r["warmMs"]), "max": round(max(col(lambda r: r["warmMs"])), 1)},
        "loadEndsAfterListening": {"p50": med(lambda r: r["warmEndAfterListening"]), "max": round(max(col(lambda r: r["warmEndAfterListening"])), 1)},
        "firstDecode": {"n": len(first), "p50": round(statistics.median(first), 1), "max": round(max(first), 1)} if first else None,
        "warmLeftAtStop": {"max": round(max(col(lambda r: r["warmLeftAtStop"])), 1), "clips": sum(r["warmUnfinishedAtStop"] for r in rows)},
        "noPreviewBeforeStop": sum(r["firstDecode"] < 0 for r in rows),
        "memoryBeforeMiB": {k: round(statistics.median(r["memoryBefore"][k] for r in rows)) for k in ("footprint", "neuralOutsideFootprint")},
        "pressure": [r["eviction"].get("levelAtEnd") for r in rows if "reached" in r["eviction"]] or None,
    }


result = {}
for label, folder in (a.split("=", 1) for a in sys.argv[1:] if "=" in a):
    result[label] = {}
    want = {"battery": "Battery Power", "ac": "AC Power"}.get(label)
    for path in sorted(Path(folder).glob("*.jsonl")):
        rows = [json.loads(x) for x in path.read_text().splitlines()]
        if rows and rows[0]["event"] == "memory":
            phases = defaultdict(list)
            for r in rows:
                phases[r["phase"]].append(r["memory"])
            result[label][path.stem] = {p: {k: round(statistics.median(m[k] for m in v)) for k in v[0]} for p, v in phases.items()}
            continue
        wrong = sum(r["power"] != want for r in rows) if want else 0
        by = defaultdict(list)
        for r in rows:
            if not want or r["power"] == want:
                by[r["seconds"]].append(r)
        result[label][path.stem] = {"droppedWrongPower": wrong, **{str(s): cell(v) for s, v in sorted(by.items())}}

print("| power | state | clip s | n | Stop->text p50 / max | tail | drain | model wait | final decode | other | load p50 / max | load ends after listening | first decode p50 / max | unfinished at Stop | ANE MiB before |")
print("|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|")
for label, states in result.items():
    for state, cells in states.items():
        for seconds, c in cells.items():
            if not isinstance(c, dict) or "stopToText" not in c:
                continue
            f = c["firstDecode"]
            print(f"| {label} | {state} | {seconds} | {c['n']} | {c['stopToText']['p50']:.0f} / {c['stopToText']['max']:.0f} | {c['tail']:.0f} | {c['previewDrain']:.1f} | "
                  f"{c['modelWait']:.1f} | {c['finalDecode']:.0f} | {c['other']:.0f} | {c['load']['p50']:.0f} / {c['load']['max']:.0f} | {c['loadEndsAfterListening']['p50']:.0f} / {c['loadEndsAfterListening']['max']:.0f} | "
                  f"{f['p50']:.0f} / {f['max']:.0f} ({f['n']}) | " .replace("None", "–") + f"{c['warmLeftAtStop']['clips']} | {c['memoryBeforeMiB']['neuralOutsideFootprint']} |" if f else f"| {label} | {state} | {seconds} | {c['n']} | no preview |")
    for phase, m in states.get("idle", {}).items():
        print(label, phase, m)
if "--out-json" in sys.argv:
    Path(sys.argv[sys.argv.index("--out-json") + 1]).write_text(json.dumps(result, indent=1) + "\n")
