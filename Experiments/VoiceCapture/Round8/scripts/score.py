#!/usr/bin/env python3
"""Round 8 scores: score.py accuracy|latency|cuts LABEL=run.jsonl [...] [--out-json F]

accuracy: corpus-level WER (Round 5 tokenizer: case-folded, punctuation dropped) per set and language, plus
          paired bootstrap (10,000 resamples by clip) of the difference to the first label.
latency:  p50/p95/real-time factor per set from warm rows (run 0's first clip excluded).
cuts:     WER of the clip ended N ms after the detected end of speech, and how often a decode made at N ms
          has the same words (and the same exact text) as one made later.
"""
import json
import random
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Round5/scripts"))
sys.dont_write_bytecode = True
from score_round5 import edits, tokenize  # noqa: E402


def group(r):
    if r["set"] == "held":
        return {"en-meeting": "AMI (EN)", "pt-conversation": "Tarsila (PT)", "pt-en-read-switch": "CS-FLEURS (PT+EN)"}[r["category"]]
    return {"fleurs": "FLEURS ", "voicearena": "VoiceArena ", "longform": "Longo "}[r["set"]] + r["language"][:2].upper()


def load(path):
    rows = [json.loads(x) for x in Path(path).read_text().splitlines()]
    rows, seen = [r for r in rows if r["event"] == "clip"], defaultdict(int)
    for r in rows:  # FLEURS repeats a sentence id across speakers
        seen[r["id"], r.get("run")] += 1
        r["key"] = f"{r['id']}#{seen[r['id'], r.get('run')]}"
    return rows


def wer(items):
    n = sum(i[1] for i in items)
    return 100 * sum(i[0] for i in items) / n if n else float("nan")


def accuracy(runs):
    table, per = {}, {}
    for label, path in runs:
        cells = {}
        for r in load(path):
            ref = tokenize(r["reference"])
            name = "Longo PT+EN" if "mixed" in r["category"] else group(r)
            cells[r["key"]] = (name, edits(ref, tokenize(r["transcript"])), len(ref), not r["transcript"].strip())
        per[label] = cells
    base = runs[0][0]
    names = sorted({c[0] for c in per[base].values()})
    rng = random.Random(8)
    for label, _ in runs:
        out = {}
        for name in names + ["todos"]:
            ids = [i for i, c in per[base].items() if (name == "todos" or c[0] == name) and i in per[label]]
            a = [(per[base][i][1], per[base][i][2]) for i in ids]
            b = [(per[label][i][1], per[label][i][2]) for i in ids]
            cell = dict(clips=len(ids), words=sum(x[1] for x in b), wer=round(wer(b), 2), empty=sum(per[label][i][3] for i in ids))
            if label != base:
                diffs = []
                for _ in range(10_000 if name == "todos" else 2_000):
                    pick = [rng.randrange(len(ids)) for _ in ids]
                    diffs.append(wer([b[k] for k in pick]) - wer([a[k] for k in pick]))
                diffs.sort()
                cell["delta95"] = [round(diffs[int(.025 * len(diffs))], 2), round(diffs[int(.975 * len(diffs))], 2)]
            out[name] = cell
        table[label] = out
    print("| Conjunto | clipes | " + " | ".join(l for l, _ in runs) + " |")
    print("|---|--:|" + "--:|" * len(runs))
    for name in names + ["todos"]:
        cells = []
        for label, _ in runs:
            c = table[label][name]
            cells.append(f"{c['wer']:.2f}" + (f" ({c['delta95'][0]:+.2f}..{c['delta95'][1]:+.2f})" if "delta95" in c else "")
                         + (f" vazios {c['empty']}" if c["empty"] else ""))
        print(f"| {name} | {table[base][name]['clips']} | " + " | ".join(cells) + " |")
    return table


def latency(runs):
    table = {}
    print("| Motor | conjunto | n | p50 ms | p95 ms | × tempo real | pré / encoder / decode |")
    print("|---|---|--:|--:|--:|--:|---|")
    for label, path in runs:
        sets = defaultdict(list)
        for r in load(path):
            if not r["coldFirstClip"]:
                sets[r["set"]].append(r)
        for name, rows in sorted(sets.items(), key=lambda kv: kv[1][0]["audioSeconds"]):
            ms = sorted(r["transcribeTotalMs"] for r in rows)
            q = lambda v, p: v[min(len(v) - 1, int(p * len(v)))]
            rtf = q(sorted(r["audioSeconds"] * 1000 / r["transcribeTotalMs"] for r in rows), .5)
            stages = [q(sorted(r.get("stages", {}).get(s, 0) for r in rows), .5) for s in ("preprocessor", "encoder", "decode")]
            table.setdefault(label, {})[name] = dict(n=len(ms), p50=round(q(ms, .5), 1), p95=round(q(ms, .95), 1), x=round(rtf), stages=[round(s, 1) for s in stages])
            print(f"| {label} | {name} | {len(ms)} | {q(ms, .5):.1f} | {q(ms, .95):.1f} | {rtf:.0f} | " + (" / ".join(f"{s:.1f}" for s in stages) if any(stages) else "–") + " |")
    return table


def cuts(runs):
    table = {}
    for label, path in runs:
        rows = load(path)
        offsets = sorted(map(int, rows[0]["cuts"]))
        out = {"clips": len(rows)}
        print(f"{label}: {len(rows)} clipes\n| fim + ms | WER | " + " | ".join(f"= {o} ms (palavras / exato)" for o in offsets) + " |")
        print("|--:|--:|" + "--:|" * len(offsets))
        for o in offsets:
            text = lambda r, k: r["cuts"][str(k)]["text"].strip()
            w = wer([(edits(tokenize(r["reference"]), tokenize(text(r, o))), len(tokenize(r["reference"]))) for r in rows])
            same = {p: (100 * sum(tokenize(text(r, o)) == tokenize(text(r, p)) for r in rows) / len(rows),
                        100 * sum(text(r, o) == text(r, p) for r in rows) / len(rows)) for p in offsets}
            out[o] = dict(wer=round(w, 2), same={p: [round(x, 1) for x in v] for p, v in same.items()})
            # Paired bootstrap against the decode at 500 ms, i.e. reuse at a pause versus waiting for it to end
            if o != 500 and 500 in offsets:
                rng, pairs = random.Random(8), []
                for r in rows:
                    ref = tokenize(r["reference"])
                    pairs.append((edits(ref, tokenize(text(r, o))) - edits(ref, tokenize(text(r, 500))), len(ref)))
                picks = sorted(wer([pairs[rng.randrange(len(pairs))] for _ in pairs]) for _ in range(2_000))
                out[o]["delta95_vs_500"] = [round(picks[50], 2), round(picks[1949], 2)]
                print(f"{o} ms vs 500 ms: {picks[50]:+.2f}..{picks[1949]:+.2f}", file=sys.stderr)
            print(f"| {o} | {w:.2f} | " + " | ".join(f"{a:.1f} / {b:.1f}" for a, b in same.values()) + " |")
        table[label] = out
    return table


runs = [tuple(a.split("=", 1)) for a in sys.argv[2:] if "=" in a]
result = {"accuracy": accuracy, "latency": latency, "cuts": cuts}[sys.argv[1]](runs)
if "--out-json" in sys.argv:
    Path(sys.argv[sys.argv.index("--out-json") + 1]).write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")
