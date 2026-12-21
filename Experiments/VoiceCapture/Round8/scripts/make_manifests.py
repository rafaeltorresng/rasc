#!/usr/bin/env python3
"""Unify the Round 3-7 corpora into Round 8 manifests (absolute audio paths; audio stays outside the repo).

make_manifests.py <out-dir> --round4 <Round4/corpus> --staged /tmp/rasc-round5-corpora [--synthetic <round7 manifest.json>]
  accuracy.json  fleurs (60), voicearena (151), round3-held (168: AMI, Tarsila, CS-FLEURS), longform_norm (11)
  latency.json   3 s and 10 s clips cut from FLEURS at a pause when possible, plus 60 s stitched FLEURS
  vocab.json     Round 7 synthetic developer-vocabulary clips
"""
import json
import subprocess
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

out = Path(sys.argv[1]).resolve()
opt = lambda name: Path(sys.argv[sys.argv.index(name) + 1]).resolve()
round4, staged = opt("--round4"), opt("--staged")
audio_dir = out / "latency"
audio_dir.mkdir(parents=True, exist_ok=True)
lang = lambda v: {"pt": "pt-BR", "en": "en-US", "es": "es-MX"}.get(v[:2].lower(), v)
seconds = lambda p: round(sf.info(str(p)).duration, 3)


def row(id, set_, audio, language, category, reference):
    return dict(id=id, set=set_, audio=str(audio), language=language, category=category, reference=reference, seconds=seconds(audio))


accuracy, fleurs = [], []
for name in ("fleurs-en", "fleurs-pt"):
    for r in json.loads((round4 / name / "manifest.json").read_text()):
        fleurs.append(row(r["id"], "fleurs", round4 / name / r["audio"], lang(r["language"]), name, r["reference"]))
accuracy += fleurs
for r in json.loads((staged / "voicearena/manifest.json").read_text()):
    accuracy.append(row(r["id"], "voicearena", staged / "voicearena" / r["audio"], "en-US", r["domain"], r["spoken_text"]))
for r in json.loads((staged / "round3-held/manifest.json").read_text()):
    accuracy.append(row(r["id"], "held", staged / "round3-held" / (r["id"] + ".wav"), r["locale"], r["scenario"], r["reference"]))
(out / "16k").mkdir(exist_ok=True)
for r in json.loads((staged / "longform_norm/manifest.json").read_text()):
    path = staged / "longform_norm" / r["audio"]
    if sf.info(str(path)).samplerate != 16000 or sf.info(str(path)).channels != 1:
        source, path = path, out / "16k" / path.name
        subprocess.run(["ffmpeg", "-nostdin", "-y", "-v", "error", "-i", source, "-ar", "16000", "-ac", "1", path], check=True)
    accuracy.append(row(r["id"], "longform", path,
                        lang(r["language"]) if r["language"] != "mixed" else "mixed", r["category"], r["reference"]))
# Runtimes that take one language per session: rows grouped by language, mixed long-form as Portuguese.
(out / "accuracy-fixed-language.json").write_text(json.dumps(sorted(
    [{**r, "language": "pt-BR" if r["language"] == "mixed" else r["language"]} for r in accuracy],
    key=lambda r: r["language"]), ensure_ascii=False, indent=1))
(out / "accuracy.json").write_text(json.dumps(accuracy, ensure_ascii=False, indent=1))

latency = []
for target in (3, 10):
    n = 0
    for r in fleurs:
        audio, sr = sf.read(r["audio"], dtype="float32")
        voiced = np.flatnonzero(np.abs(audio) > 0.02)
        audio = audio[max(0, voiced[0] - 1600):] if voiced.size else audio
        if len(audio) < target * sr:
            continue
        path = audio_dir / f"{target}s-{r['id']}.wav"
        sf.write(path, audio[:target * sr], sr, subtype="PCM_16")
        latency.append(row(path.stem, f"{target}s", path, r["language"], f"{target}s", ""))
        n += 1
    print(target, "s:", n, "clips")
for offset in range(10):  # ten different 60 s recordings, alternating language
    rows = [r for r in fleurs if r["language"] == ("en-US" if offset % 2 == 0 else "pt-BR")]
    rows = rows[offset * 3:] + rows[:offset * 3]
    parts, size = [], 0
    for r in rows:
        audio, sr = sf.read(r["audio"], dtype="float32")
        parts += [audio, np.zeros(int(0.55 * sr), "float32")]
        size += len(audio) + int(0.55 * sr)
        if size >= 60 * sr:
            break
    path = audio_dir / f"60s-{offset}.wav"
    sf.write(path, np.concatenate(parts)[:60 * 16000], 16000, subtype="PCM_16")
    latency.append(row(path.stem, "60s", path, rows[0]["language"], "60s", ""))
order = {s: [r for r in latency if r["set"] == s] for s in ("3s", "10s", "60s")}  # interleaved, so --limit covers every length
latency = [order[s][i] for i in range(60) for s in order if i < len(order[s])]
(out / "latency.json").write_text(json.dumps(latency, ensure_ascii=False, indent=1))

if "--synthetic" in sys.argv:
    rows = json.loads(opt("--synthetic").read_text())
    (out / "vocab.json").write_text(json.dumps(
        [dict(id=r["id"], set=r["set"], audio=r["audio"], language=lang(r["group"]), category=r["kind"], reference=r["reference"],
              seconds=r["seconds"]) for r in rows], ensure_ascii=False, indent=1))
print(len(accuracy), "accuracy,", len(latency), "latency")
