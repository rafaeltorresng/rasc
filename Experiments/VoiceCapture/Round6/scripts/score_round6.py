#!/usr/bin/env python3
"""Score Round 6 runs.

vocab  <glossary.json> <batch.jsonl> [--ctc ctc.jsonl ...] [--pron pron.jsonl]
stream <stream.jsonl> [<stream.jsonl> ...]

Metrics (all on identical audio):
- WER: case-folded word edit distance (same tokenizer as Round 1 score.py), punctuation dropped.
- Term recall: glossary terms present in the reference that appear in the hypothesis spelled exactly
  as in the glossary (case and accents included) - the thing a glossary promises. "loose" folds case/accents.
- False insertions: glossary-term occurrences in the hypothesis beyond the reference count (strict).
"""
from __future__ import annotations

import json
import math
import re
import statistics
import sys
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path


def tokenize(text: str) -> list[str]:
    text = unicodedata.normalize("NFC", text.casefold()).replace("’", "'")
    return re.findall(r"[^\W_]+(?:'[^\W_]+)*", text, flags=re.UNICODE)


def edits(ref: list[str], hyp: list[str]) -> int:
    prior = list(range(len(hyp) + 1))
    for i, expected in enumerate(ref, 1):
        current = [i]
        for j, actual in enumerate(hyp, 1):
            current.append(min(prior[j] + 1, current[-1] + 1, prior[j - 1] + (expected != actual)))
        prior = current
    return prior[-1]


def fold(text: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFD", text.casefold()) if unicodedata.category(c) != "Mn")


def count(term: str, text: str, loose=False) -> int:
    if loose:
        term, text = fold(term), fold(text)
    return len(re.findall(r"(?<![\w])" + re.escape(term) + r"(?![\w])", text))


def pct(values, q):
    values = sorted(v for v in values if v is not None)
    if not values:
        return None
    return round(values[min(len(values) - 1, max(0, math.ceil(len(values) * q) - 1))], 2)


def dist(values):
    values = [v for v in values if v is not None]
    if not values:
        return None
    return {"n": len(values), "p50": round(statistics.median(values), 2), "p95": pct(values, 0.95),
            "max": round(max(values), 2), "mean": round(statistics.mean(values), 2)}


def read(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines() if line.strip()]


def vocab(argv):
    glossary = json.loads(Path(argv[0]).read_text())
    core = [t["text"] for t in glossary["core"]]
    full = core + [t["text"] for t in glossary["distractors"]]
    rows = [r for r in read(argv[1]) if r["event"] == "clip"]
    manifest = {c["id"]: c for c in json.loads(Path(argv[argv.index("--manifest") + 1]).read_text())}
    systems = {"baseline": {r["id"]: r["baseline"] for r in rows},
               "postcorrect(core)": {r["id"]: r["pcCore"] for r in rows},
               "postcorrect(core+distractors)": {r["id"]: r["pcFull"] for r in rows},
               "postcorrect(no dictionary guard)": {r["id"]: r["pcFullNoGuard"] for r in rows}}
    if "pcFullStrict" in rows[0]:
        systems["postcorrect-v2(core)"] = {r["id"]: r["pcCoreStrict"] for r in rows}
        systems["postcorrect-v2(core+distractors)"] = {r["id"]: r["pcFullStrict"] for r in rows}
    for flag, key, label in (("--ctc", "ctcText", "ctc"), ("--pron", "pronunciation", "pronunciation")):
        for i, a in enumerate(argv):
            if a == flag:
                path = argv[i + 1]
                extra = [r for r in read(path) if r["event"] == "clip"]
                systems[f"{label}:{Path(path).stem}"] = {r["id"]: r[key] for r in extra}
                if label == "pronunciation":
                    systems[f"pron-unboosted:{Path(path).stem}"] = {r["id"]: r["unboosted"] for r in extra}

    report = {}
    for name, hyps in systems.items():
        by_set = defaultdict(lambda: Counter())
        missed = Counter()
        inserted = Counter()
        for cid, hyp in hyps.items():
            ref = manifest[cid]["reference"]
            s = manifest[cid]["set"]
            for bucket in (s, "all"):
                c = by_set[bucket]
                c["clips"] += 1
                c["ref_words"] += len(tokenize(ref))
                c["edits"] += edits(tokenize(ref), tokenize(hyp))
                base = systems["baseline"].get(cid)
                if base is not None and name != "baseline":
                    d = edits(tokenize(ref), tokenize(hyp)) - edits(tokenize(ref), tokenize(base))
                    c["clips_better"] += d < 0
                    c["clips_worse"] += d > 0
                has_term = False
                for term in full:
                    r_strict, h_strict = count(term, ref), count(term, hyp)
                    r_loose, h_loose = count(term, ref, True), count(term, hyp, True)
                    if r_strict:
                        has_term = True
                        c["term_ref"] += r_strict
                        c["term_hit"] += min(r_strict, h_strict)
                        c["term_hit_loose"] += min(r_loose, h_loose)
                        if bucket == "all" and h_strict < r_strict:
                            missed[term] += r_strict - h_strict
                    extra = max(0, h_strict - r_strict)
                    if extra and r_loose >= h_strict:
                        extra = 0  # same word in the reference with other casing is not an insertion of a new term
                    c["false_insertions"] += extra
                    if extra and bucket == "all":
                        inserted[term] += extra
                c["clips_with_terms"] += has_term
                if not has_term:
                    c["termless_clips"] += 1
                    c["termless_clips_with_insertion"] += any(count(t, hyp) > count(t, ref, True) for t in full)
        report[name] = {
            bucket: {
                "clips": c["clips"],
                "wer_pct": round(100 * c["edits"] / max(1, c["ref_words"]), 2),
                "term_recall_pct": round(100 * c["term_hit"] / c["term_ref"], 1) if c["term_ref"] else None,
                "term_recall_loose_pct": round(100 * c["term_hit_loose"] / c["term_ref"], 1) if c["term_ref"] else None,
                "term_occurrences": c["term_ref"],
                "false_insertions": c["false_insertions"],
                "termless_clips_with_insertion": f'{c["termless_clips_with_insertion"]}/{c["termless_clips"]}',
                "clips_better_vs_baseline": c["clips_better"],
                "clips_worse_vs_baseline": c["clips_worse"],
            } for bucket, c in sorted(by_set.items())
        }
        report[name]["missed_terms"] = dict(missed.most_common())
        report[name]["inserted_terms"] = dict(inserted.most_common())

    latency = {
        "baseline_ms": dist([r["baselineMs"] for r in rows]),
        "postcorrect_core_ms": dist([r["pcCoreMs"] for r in rows]),
        "postcorrect_full_ms": dist([r["pcFullMs"] for r in rows]),
    }
    report["latency"] = latency
    if "--table" in argv:
        print("| System | Set | WER | Term recall (exact) | Term recall (loose) | False insertions | Term-free clips with an insertion | Clips better / worse |")
        print("|---|---|---:|---:|---:|---:|---:|---:|")
        for name, sets in report.items():
            if name == "latency":
                continue
            for bucket in ("synthetic", "voicearena", "controls", "all"):
                if bucket not in sets:
                    continue
                s = sets[bucket]
                print(f"| {name} | {bucket} | {s['wer_pct']}% | {s['term_recall_pct']}% | {s['term_recall_loose_pct']}% | "
                      f"{s['false_insertions']} | {s['termless_clips_with_insertion']} | "
                      f"{s['clips_better_vs_baseline']} / {s['clips_worse_vs_baseline']} |")
        print()
    print(json.dumps(report, indent=1, ensure_ascii=False))


def stream(argv):
    out = {}
    for path in argv:
        rows = read(path)
        setup = next(r for r in rows if r["event"] == "setup")
        summary = next((r for r in rows if r["event"] == "summary"), {})
        clips = [r for r in rows if r["event"] == "clip"]
        manifest_ref = {}
        lag, compute, first, cores, stable, flips = [], [], [], [], 0, 0
        compute_long = []
        same_final = same_last_partial = 0
        n_final = 0
        wer = Counter()
        finish, batch, jump = [], [], []
        for r in clips:
            parts = r["partials"]
            for p in parts:
                lag.append(1000 * (p["wallSec"] - p["audioSec"]))
                (compute_long if p["audioSec"] > 15 else compute).append(p["computeMs"])
            nonempty = [p for p in parts if p["text"].strip()]
            if nonempty:
                first.append(1000 * nonempty[0]["wallSec"])
            for a, b in zip(parts, parts[1:]):
                prev, cur = tokenize(a["text"]), tokenize(b["text"])
                keep = prev[:-2]
                if cur[:len(keep)] == keep:
                    stable += 1
                else:
                    flips += 1
            if r["streamWallSec"] > 0 and setup["realtime"]:
                cores.append(r["streamCpuSec"] / r["streamWallSec"])
            if "incrementalFinal" in r and "batch" in r:
                n_final += 1
                same_final += r["incrementalFinal"] == r["batch"]
                if parts:
                    same_last_partial += parts[-1]["text"] == r["batch"]
                finish.append(r["finishMs"])
                batch.append(r["batchMs"])
                if parts:
                    final_words = tokenize(r["batch"])
                    jump.append(100 * edits(final_words, tokenize(parts[-1]["text"])) / max(1, len(final_words)))
        out[Path(path).stem] = {
            "realtime": setup["realtime"], "preview_ms": setup["previewMs"], "clips": len(clips),
            "audio_seconds": round(sum(r["seconds"] for r in clips), 1),
            "preview_compute_ms_le15s": dist(compute),
            "preview_compute_ms_gt15s": dist(compute_long),
            "display_lag_ms(wall-audio)": dist(lag) if setup["realtime"] else None,
            "first_nonempty_partial_ms": dist(first) if setup["realtime"] else None,
            "avg_cpu_cores_while_streaming": dist(cores),
            "partial_prefix_stable_pct": round(100 * stable / max(1, stable + flips), 1),
            "incremental_final_equals_batch": f"{same_final}/{n_final}",
            "last_partial_equals_batch": f"{same_last_partial}/{n_final}",
            "commit_jump_pct_words(last partial vs committed batch)": dist(jump),
            "stop_latency_finish_ms": dist(finish),
            "stop_latency_batch_ms": dist(batch),
            "peak_footprint_mib": round(summary.get("peakFootprintMiB", 0), 1),
        }
    print(json.dumps(out, indent=1))


def stream_wer(manifest_path, paths):
    manifest = {c["id"]: c for c in json.loads(Path(manifest_path).read_text())}
    res = {}
    for path in paths:
        clips = [r for r in read(path) if r["event"] == "clip" and "batch" in r]
        tally = Counter()
        for r in clips:
            ref = tokenize(manifest[r["id"]]["reference"]) if r["id"] in manifest else None
            if ref is None:
                continue
            tally["ref"] += len(ref)
            tally["batch"] += edits(ref, tokenize(r["batch"]))
            tally["inc"] += edits(ref, tokenize(r.get("incrementalFinal", "")))
            tally["last"] += edits(ref, tokenize(r["partials"][-1]["text"] if r["partials"] else ""))
        res[Path(path).stem] = {k: round(100 * tally[k] / max(1, tally["ref"]), 2) for k in ("batch", "inc", "last")}
    print(json.dumps(res, indent=1))


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "vocab":
        vocab(sys.argv[2:])
    elif mode == "stream":
        stream(sys.argv[2:])
    elif mode == "stream-wer":
        stream_wer(sys.argv[2], sys.argv[3:])
