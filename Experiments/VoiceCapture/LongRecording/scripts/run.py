#!/usr/bin/env python3
"""run.py <audio dir> <models dir> <out dir> <base LongBench> <new LongBench>

Runs both versions over every recording, one process each, and writes summary.json and summary.md:
word error against the reference, wait after Stop, peak memory and whether the text is identical.
The version before has a 5 minute limit; past it, it runs with the limit raised to 30 minutes, and
also decodes the whole recording at once (--batch), which is the text the new one must give.
Transcripts stay in <out dir>, which is not committed. A recording already measured is not run again.
Recordings named after the five paths, such as `en_us-*`, narrow the run.
"""
import json
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

audio, models, out, base, new = (Path(a).resolve() for a in sys.argv[1:6])
only = sys.argv[6:] or ["*"]
out.mkdir(parents=True, exist_ok=True)


def words(text):
    text = unicodedata.normalize("NFC", text.lower())
    return re.sub(r"[^\w\s]", " ", text).split()


def errors(reference, hypothesis):
    row = list(range(len(hypothesis) + 1))
    for i, word in enumerate(reference, 1):
        previous, row[0] = row[0], i
        for j, other in enumerate(hypothesis, 1):
            previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (word != other))
    return row[-1]


def bench(binary, wav, name, *extra):
    target = out / f"{name}.json"
    if not target.exists():
        subprocess.run([str(binary), "--models", str(models), "--audio", str(wav), "--out", str(target), *extra], check=True)
    return json.loads(target.read_text())


rows = []
wavs = {wav for pattern in only for wav in audio.glob(pattern + ".wav")}
for wav in sorted(wavs, key=lambda p: (p.stem.split("-")[0], int(p.stem.split("-")[1]))):
    language, seconds = wav.stem.split("-")
    reference = words(wav.with_suffix(".txt").read_text())
    long = int(seconds) > 300
    results = {
        "before": bench(base, wav, f"{wav.stem}-before", *(["--limit", "1800"] if long else [])),
        "after": bench(new, wav, f"{wav.stem}-after"),
    }
    if long:
        results["whole"] = bench(base, wav, f"{wav.stem}-whole", "--limit", "1800", "--batch")
    row = {"recording": wav.stem, "words": len(reference)}
    for name, result in results.items():
        row[name] = {
            "wer": round(100 * errors(reference, words(result["text"])) / len(reference), 2),
            "stopMs": round(result["readMs"] + result["textPassesMs"]),
            "textPassesMs": round(result["textPassesMs"]),
            "peakMB": round(result["peakMB"]), "idleMB": round(result["idleMB"]),
            "audioSeconds": round(result["seconds"], 1), "plan": result["plan"],
            "sameTextAsBefore": result["text"] == results["before"]["text"],
        }
    rows.append(row)
    print(json.dumps(row), flush=True)

(out / "summary.json").write_text(json.dumps(rows, indent=1))
table = ["| Recording | Version | WER % | Wait after Stop, ms | Peak MB | Same text |", "| --- | --- | --- | --- | --- | --- |"]
for row in rows:
    for name in ("before", "after", "whole"):
        if name in row:
            r = row[name]
            same = "" if name == "before" else ("yes" if r["sameTextAsBefore"] else "NO")
            table.append(f"| {row['recording']} | {name} | {r['wer']} | {r['stopMs']} | {r['peakMB']} | {same} |")
(out / "summary.md").write_text("\n".join(table) + "\n")
