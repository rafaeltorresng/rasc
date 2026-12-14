#!/usr/bin/env python3
"""Scores every run in results/raw with Round5/scripts/score_round5.py and prints the REPORT.md tables.

Power: integrates macmon samples (results/raw/power_macmon.jsonl, 200 ms) over each run's timed loop window
(loopStartEpoch..loopEndEpoch in *.meta.json), minus the idle baseline from the first 15 s of the session.
"""
from __future__ import annotations

import json
import math
import subprocess
import sys
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
RAW = HERE.parent / "results/raw"
SCORED = HERE.parent / "results/scored"
SCORER = HERE.parents[1] / "Round5/scripts/score_round5.py"
ENGINES = ["fluid", "cmetal", "nano"]
NAMES = {"fluid": "Fluid Speech Pro (Rasc)", "cmetal": "cohere-metal (GPU)", "nano": "nanoattention (GPU)"}


def rows(path: Path) -> list[dict]:
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()]


def meta(tag: str, eng: str) -> dict | None:
    p = RAW / f"{tag}_{eng}.meta.json"
    return json.loads(p.read_text()) if p.exists() else None


def pct(vals: list[float], q: float) -> float | None:
    v = sorted(vals)
    if not v:
        return None
    return v[(len(v) - 1) // 2] if q == 50 else v[min(len(v) - 1, math.ceil(len(v) * q / 100) - 1)]


def latency(tag: str, eng: str, skip_cold: bool = True) -> tuple[float | None, float | None, float | None]:
    p = RAW / f"{tag}_{eng}.jsonl"
    if not p.exists():
        return None, None, None
    rs = [r for r in rows(p) if not r.get("error") and not (skip_cold and r.get("coldFirstClip"))]
    t = [r["transcribeTotalMs"] for r in rs]
    return pct(t, 50), pct(t, 95), max(t) if t else None


def score(corpus: str, tag: str) -> dict:
    inputs = [f"{e}={RAW / f'{tag}_{e}.jsonl'}" for e in ENGINES if (RAW / f"{tag}_{e}.jsonl").exists()]
    if not inputs:
        return {}
    out = SCORED / f"{tag}.json"
    SCORED.mkdir(parents=True, exist_ok=True)
    cmd = [sys.executable, "-I", str(SCORER), "--corpus", corpus, "--out", str(out)]
    for i in inputs:
        cmd += ["--input", i]
    subprocess.run(cmd, check=True, capture_output=True)
    return json.loads(out.read_text())["engines"]


import importlib.util
_spec = importlib.util.spec_from_file_location("score_round5", SCORER)
SR = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(SR)


def wer_subset(tag: str, eng: str, pred) -> float | None:
    p = RAW / f"{tag}_{eng}.jsonl"
    if not p.exists():
        return None
    return SR.score_asr([r for r in rows(p) if pred(r)])["werPercent"]


def power_samples() -> list[tuple[float, dict]]:
    p = RAW / "power_macmon.jsonl"
    if not p.exists():
        return []
    out = []
    for line in p.read_text().splitlines():
        try:
            d = json.loads(line)
            out.append((datetime.fromisoformat(d["timestamp"]).timestamp(), d))
        except Exception:
            pass
    return out


SAMPLES = power_samples()
BASE = {}
if SAMPLES:
    t0 = SAMPLES[0][0]
    idle = [d for t, d in SAMPLES if t < t0 + 14]
    for k in ("cpu_power", "gpu_power", "ane_power", "all_power"):
        BASE[k] = sum(d[k] for d in idle) / max(1, len(idle))


def power(m: dict | None) -> dict | None:
    if not m or not SAMPLES:
        return None
    win = [d for t, d in SAMPLES if m["loopStartEpoch"] <= t <= m["loopEndEpoch"]]
    if len(win) < 3:
        return None
    wall = m["loopEndEpoch"] - m["loopStartEpoch"]
    avg = {k: sum(d[k] for d in win) / len(win) for k in ("cpu_power", "gpu_power", "ane_power", "all_power")}
    net = {k: max(0.0, avg[k] - BASE[k]) for k in avg}
    audio_min = m["audioSeconds"] / 60
    return {
        "samples": len(win),
        "wallS": wall,
        "avgW": avg,
        "netJ": {k: net[k] * wall for k in net},
        "netJPerAudioMin": {k: net[k] * wall / audio_min for k in net},
        "gpuActive": sum(d["gpu_active_ratio"] for d in win) / len(win),
    }


def f(x, n=2, unit=""):
    return "—" if x is None else f"{x:.{n}f}{unit}"


def main() -> None:
    out: list[str] = []
    w = out.append
    sets = [("fleurs60", "fleurs60_auto"), ("voicearena", "voicearena_auto"), ("round3_held", "round3_auto"),
            ("longform_norm", "longform_native")]
    scored = {tag: score(c, tag) for c, tag in sets}
    for c, tag in [("fleurs60", "fleurs60_fixed"), ("round3_held", "round3_fixed"), ("longform_norm", "longform_pause20"),
                   ("fleurs60", "gap5_fleurs30"), ("fleurs60", "gap5kw_fleurs30"), ("fleurs60", "contention_fleurs60")]:
        scored[tag] = score(c, tag)

    w("## Accuracy (WER %, lower is better; language `auto`)\n")
    w("| Engine | FLEURS-60 | FLEURS en / pt | VoiceArena spoken | VoiceArena intended normCER | Num/Email/URL kept | Round 3 held | AMI en-meeting | Tarsila pt | CS PT-EN | Long-form 300 s (native) | Empty (R3) |")
    w("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for e in ENGINES:
        fl = scored["fleurs60_auto"].get(e, {})
        va = scored["voicearena_auto"].get(e, {})
        r3 = scored["round3_auto"].get(e, {})
        lf = scored["longform_native"].get(e, {})
        g = lambda d, k: d.get("speechRecognitionByGroup", {}).get(k, {}).get("werPercent")
        lf300 = [g(lf, k) for k in lf.get("speechRecognitionByGroup", {}) if "300" in k]
        w(f"| {NAMES[e]} | {f(fl.get('speechRecognition', {}).get('werPercent'))} | {f(wer_subset('fleurs60_auto', e, lambda r: (r.get('language') or '').startswith('en')))} / {f(wer_subset('fleurs60_auto', e, lambda r: (r.get('language') or '').startswith('pt')))} | "
          f"{f(va.get('speechRecognition', {}).get('werPercent'))} | {f(va.get('dictationIntendedText', {}).get('intendedNormalizedCerPercent'))} | "
          f"{f(va.get('dictationIntendedText', {}).get('numericEmailUrlRetainedPercent'))} | {f(r3.get('speechRecognition', {}).get('werPercent'))} | "
          f"{f(g(r3, 'en-meeting'))} | {f(g(r3, 'pt-conversation'))} | {f(g(r3, 'pt-en-read-switch'))} | "
          f"{f(lf.get('speechRecognition', {}).get('werPercent'))} ({', '.join(f(x) for x in lf300)}) | {r3.get('speechRecognition', {}).get('emptyTranscripts', '—')} |")
    w("")
    w("Variants (Cohere engines only):\n")
    w("| Engine | FLEURS-60 fixed lang | Round 3 fixed lang | Long-form pause20 overall | Long-form pause20 300 s groups |")
    w("|---|---:|---:|---:|---:|")
    for e in ["cmetal", "nano"]:
        a = scored["fleurs60_fixed"].get(e, {}).get("speechRecognition", {}).get("werPercent")
        b = scored["round3_fixed"].get(e, {}).get("speechRecognition", {}).get("werPercent")
        lf = scored["longform_pause20"].get(e, {})
        groups = {k: v["werPercent"] for k, v in lf.get("speechRecognitionByGroup", {}).items()}
        c300 = ", ".join(f"{k} {f(v)}" for k, v in groups.items() if "300" in k)
        w(f"| {NAMES[e]} | {f(a)} | {f(b)} | {f(lf.get('speechRecognition', {}).get('werPercent'))} | {c300} |")
    w("")

    w("## batch=1 finish latency (ms; warm, back-to-back; first clip excluded)\n")
    w("| Engine | FLEURS-60 p50 / p95 | VoiceArena p50 / p95 / max | Round 3 p50 / p95 | Long-form native p50 / max | Long-form pause20 p50 / max | 5 s idle gap p50 / p95 | gap + keepWarm p50 / p95 | under GPU load p50 / p95 |")
    w("|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    for e in ENGINES:
        a = latency("fleurs60_auto", e)
        b = latency("voicearena_auto", e)
        c = latency("round3_auto", e)
        d = latency("longform_native", e)
        p20 = latency("longform_pause20", e)
        g5 = latency("gap5_fleurs30", e, skip_cold=False)
        kw = latency("gap5kw_fleurs30", e, skip_cold=False)
        ct = latency("contention_fleurs60", e)
        w(f"| {NAMES[e]} | {f(a[0],1)} / {f(a[1],1)} | {f(b[0],1)} / {f(b[1],1)} / {f(b[2],0)} | {f(c[0],1)} / {f(c[1],1)} | "
          f"{f(d[0],0)} / {f(d[2],0)} | {f(p20[0],0)} / {f(p20[2],0)} | {f(g5[0],1)} / {f(g5[1],1)} | {f(kw[0],1)} / {f(kw[1],1)} | {f(ct[0],1)} / {f(ct[1],1)} |")
    w("")

    w("## Load, idle and memory (FLEURS-60 run)\n")
    w("| Engine | Model on disk | Cold load (new process) | First clip | Post-idle reload (10 s) | First clip after reload | Footprint after load / peak | Metal allocated | System used Δ after load / peak | Footprint after release |")
    w("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for e in ENGINES:
        m = meta("fleurs60_auto", e)
        if not m:
            continue
        w(f"| {NAMES[e]} | {m['modelBytes']/1e6:.1f} MB | {f(m['coldLoadMs'],0)} ms | {f(m['firstInferMs'],0)} ms | {f(m['postIdleReloadMs'],0)} ms | "
          f"{f(m['postIdleFirstInferMs'],0)} ms | {f(m['footprintAfterLoadMiB'],0)} / {f(m['footprintPeakMiB'],0)} MiB | {f(m.get('gpuAllocatedPeakMiB'),0)} MiB | "
          f"{f(m['systemUsedDeltaAfterLoadMiB'],0)} / {f(m['systemUsedDeltaPeakMiB'],0)} MiB | {f(m['footprintPostReleaseMiB'],0)} MiB |")
    w("")
    w("Peak footprint across all runs (MiB): " + ", ".join(
        f"{NAMES[e]} {max((meta(t, e) or {}).get('footprintPeakMiB', 0) for t in ['fleurs60_auto','voicearena_auto','round3_auto','longform_native','longform_pause20']):.0f}"
        for e in ENGINES))
    w("")

    w("## Power (macmon, net of idle baseline; J per minute of audio)\n")
    w(f"Idle baseline: {', '.join(f'{k} {v:.2f} W' for k, v in BASE.items())}\n")
    w("| Engine / run | wall s | avg chip W | CPU J/min | GPU J/min | ANE J/min | chip J/min | GPU active |")
    w("|---|---:|---:|---:|---:|---:|---:|---:|")
    for tag in ["fleurs60_auto", "voicearena_auto", "longform_native", "gap5_fleurs30", "gap5kw_fleurs30"]:
        for e in ENGINES:
            p = power(meta(tag, e))
            if not p:
                continue
            j = p["netJPerAudioMin"]
            w(f"| {NAMES[e]} / {tag} | {p['wallS']:.1f} | {p['avgW']['all_power']:.2f} | {j['cpu_power']:.2f} | {j['gpu_power']:.2f} | {j['ane_power']:.2f} | {j['all_power']:.2f} | {p['gpuActive']*100:.0f}% |")
    w("")

    w("## GPU contention (other process running a steady Metal compute load)\n")
    alone = [int(l.split()[1]) for l in (RAW / "stress_alone.log").read_text().split("\n") if l.strip()] if (RAW / "stress_alone.log").exists() else []
    base = sum(alone[2:]) / max(1, len(alone[2:])) if alone else None
    w(f"Stress alone: {f(base,1)} passes/s\n")
    w("| Engine | FLEURS-60 p50 / p95 idle machine | p50 / p95 under GPU load | slowdown p50 | stress passes/s while engine ran | stress slowdown |")
    w("|---|---:|---:|---:|---:|---:|")
    for e in ENGINES:
        a = latency("fleurs60_auto", e)
        c = latency("contention_fleurs60", e)
        m = meta("contention_fleurs60", e)
        log = RAW / f"stress_during_{e}.log"
        during = None
        if m and log.exists():
            pts = [l.split() for l in log.read_text().split("\n") if l.strip()]
            inwin = [int(n) for t, n in pts if m["loopStartEpoch"] <= float(t) <= m["loopEndEpoch"] + 1]
            during = sum(inwin) / len(inwin) if inwin else None
        w(f"| {NAMES[e]} | {f(a[0],1)} / {f(a[1],1)} | {f(c[0],1)} / {f(c[1],1)} | {f(c[0]/a[0] if a[0] and c[0] else None,2)}× | {f(during,1)} | "
          f"{f((1 - during/base)*100 if during and base else None,0)}% |")
    print("\n".join(out))


if __name__ == "__main__":
    main()
