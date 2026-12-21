#!/usr/bin/env python3
"""score.py accuracy RUN.jsonl | latency RUN.jsonl

accuracy: per variant and pause before Stop, WER of today's text and of the pause-reuse text (Round 5 tokenizer),
          paired bootstrap of the difference (10,000 resamples by clip), how often reuse committed, and clips
          where the reuse text lost words at its end that today's text has.
latency:  Stop -> text p50 / p90 per pause and flow, and how often the kept decode was committed.
"""
import json
import random
import statistics
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Round5/scripts"))
sys.dont_write_bytecode = True
from score_round5 import edits, tokenize  # noqa: E402


def rows(path):
    return [json.loads(x) for x in Path(path).read_text().splitlines() if x.strip()]


def lost_end(today, reuse):
    """Reuse is missing words at its end that today's text has: today's last 2 words are not reuse's last 2."""
    t, r = tokenize(today), tokenize(reuse)
    return len(t) > len(r) and t[-2:] != r[-2:]


def accuracy(path):
    cells = defaultdict(list)
    for r in rows(path):
        if r.get("event") != "clip":
            continue
        ref = tokenize(r["reference"])
        cells[r["variant"], r["pause"]].append(dict(
            n=len(ref), today=edits(ref, tokenize(r["today"])), reuse=edits(ref, tokenize(r["reuse"])),
            reused=r["reused"], same=tokenize(r["today"]) == tokenize(r["reuse"]),
            lost=r["reused"] and lost_end(r["today"], r["reuse"]), id=r["id"], plan=r["plan"]))
    rng = random.Random(8)
    out = {}
    print(f"{'variant':10} {'pause':>5} {'clips':>5} {'today':>6} {'reuse':>6} {'95% diff':>14} {'reused':>7} {'same':>5} {'lost end':>8}")
    allrows = []
    for (variant, pause), items in sorted(cells.items(), key=lambda kv: (kv[0][0], kv[0][1])):
        allrows += [(variant, pause, i) for i in items]
        n = sum(i["n"] for i in items)
        wt, wr = 100 * sum(i["today"] for i in items) / n, 100 * sum(i["reuse"] for i in items) / n
        diffs = []
        for _ in range(10_000):
            s = [items[rng.randrange(len(items))] for _ in items]
            m = sum(i["n"] for i in s)
            diffs.append(100 * (sum(i["reuse"] for i in s) - sum(i["today"] for i in s)) / m)
        diffs.sort()
        lo, hi = diffs[250], diffs[9_749]
        reused = sum(i["reused"] for i in items)
        same = sum(i["same"] for i in items)
        lost = [i["id"] for i in items if i["lost"]]
        out[f"{variant}/{pause}"] = dict(clips=len(items), words=n, todayWER=round(wt, 2), reuseWER=round(wr, 2),
                                         diffCI=[round(lo, 2), round(hi, 2)], reused=reused, sameWords=same, lostEnd=lost)
        print(f"{variant:10} {pause:>5} {len(items):>5} {wt:6.2f} {wr:6.2f} {lo:+6.2f}..{hi:+6.2f} {reused:>4}/{len(items):<3}"
              f"{same:>5} {len(lost):>8} {' '.join(lost)}")
    # Pooled over every variant and pause: the acceptance check.
    n = sum(i["n"] for _, _, i in allrows)
    print(f"pooled: today {100 * sum(i['today'] for _, _, i in allrows) / n:.2f}%  reuse {100 * sum(i['reuse'] for _, _, i in allrows) / n:.2f}%  "
          f"reused {sum(i['reused'] for _, _, i in allrows)}/{len(allrows)}  lost end {sum(i['lost'] for _, _, i in allrows)}")
    return out


def latency(path):
    cells = defaultdict(list)
    for r in rows(path):
        if r.get("event") == "clip":
            cells[r["length"], r["pause"], r["reuse"]].append(r)
    print(f"{'length':>6} {'pause':>5} {'flow':>6} {'n':>3} {'p50':>6} {'p90':>6} {'max':>6} {'reused':>7} {'decodes/rec':>12}")
    out = {}
    for (length, pause, reuse), items in sorted(cells.items()):
        ms = sorted(i["stopToTextMs"] for i in items)
        p90 = ms[min(len(ms) - 1, int(0.9 * len(ms)))]
        reused = sum(i["reused"] for i in items)
        # Model calls while recording: previews plus pause decodes (each a final decode with its retries).
        decodes = statistics.mean(i["pauseDecodes"] + i["previews"] for i in items)
        flow = "reuse" if reuse else "today"
        out[f"{length}s/{pause}/{flow}"] = dict(n=len(ms), p50=round(statistics.median(ms), 1), p90=round(p90, 1), max=round(ms[-1], 1),
                                               reused=reused, previews=round(statistics.mean(i["previews"] for i in items), 2),
                                               pauseDecodes=round(statistics.mean(i["pauseDecodes"] for i in items), 2))
        print(f"{length:>6} {pause:>5} {flow:>6} {len(ms):>3} {statistics.median(ms):6.1f} {p90:6.1f} {ms[-1]:6.1f} {reused:>4}/{len(ms):<3}{decodes:>12.2f}")
    return out


if __name__ == "__main__":
    result = {"accuracy": accuracy, "latency": latency}[sys.argv[1]](sys.argv[2])
    if "--out-json" in sys.argv:
        Path(sys.argv[sys.argv.index("--out-json") + 1]).write_text(json.dumps(result, indent=1))
