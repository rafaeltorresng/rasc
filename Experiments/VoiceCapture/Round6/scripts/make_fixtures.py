#!/usr/bin/env python3
"""Stage Round 6 inputs in a scratch directory (never in the repo, never in Rasc data).

synthetic/   rare-term sentences x several macOS voices (16 kHz mono PCM)
enroll/      each core glossary term spoken in isolation by voices that never appear in synthetic/
controls     Round 1 corpus.json speech fixtures (no glossary terms intended) via ../make-fixtures.py
voicearena   real human speech staged by Round 5 (/tmp/rasc-round5-corpora/voicearena), referenced in place
longform     Round 5 stitched FLEURS long-form clips, referenced in place (streaming only)

Usage: make_fixtures.py <scratch-dir>
"""
from __future__ import annotations

import array
import json
import subprocess as sp
import sys
import tempfile
import wave
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROUND6 = HERE.parent
LAB = ROUND6.parent
RATE = 16000
ROUND5 = Path("/tmp/rasc-round5-corpora")


def synthesize(text: str, voice: str, temp: Path) -> array.array:
    aiff = temp / "u.aiff"
    sp.run(["say", "-v", voice, "-r", "175", "-o", str(aiff), text], check=True)
    raw = sp.check_output(["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", str(aiff),
                           "-ar", str(RATE), "-ac", "1", "-f", "s16le", "-"])
    samples = array.array("h", raw)
    audible = [i for i, v in enumerate(samples) if abs(v) > 85]
    if not audible:
        raise SystemExit(f"{voice} produced no speech for {text!r}")
    return samples[audible[0]:audible[-1] + 1]


def write(path: Path, content: array.array, lead=2400, tail=3200) -> float:
    content = array.array("h", [0]) * lead + content + array.array("h", [0]) * tail
    with wave.open(str(path), "wb") as audio:
        audio.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        audio.writeframes(content.tobytes())
    return round(len(content) / RATE, 3)


def slug(voice: str) -> str:
    return voice.split(" (")[0].lower() + ("-pt" if "Portuguese" in voice else "")


def main(out: Path) -> None:
    corpus = json.loads((ROUND6 / "corpus/terms.json").read_text())
    glossary = json.loads((ROUND6 / "corpus/glossary.json").read_text())
    rows = []
    (out / "synthetic").mkdir(parents=True, exist_ok=True)
    (out / "enroll").mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as name:
        temp = Path(name)
        for s in corpus["sentences"]:
            for voice in corpus["voices"][s["group"]]:
                cid = f"{s['id']}-{slug(voice)}"
                path = out / "synthetic" / f"{cid}.wav"
                seconds = write(path, synthesize(s["text"], voice, temp))
                rows.append(dict(id=cid, set="synthetic", group=s["group"], voice=voice,
                                 audio=str(path), reference=s["text"], seconds=seconds))
        enroll = []
        for term in glossary["core"]:
            group = "pt" if any(c in term["text"] for c in "ãçíéóú") else "en"
            for voice in corpus["enrollment_voices"][group]:
                path = out / "enroll" / f"{term['text'].replace(' ', '_')}-{slug(voice)}.wav"
                content = synthesize(term["text"], voice, temp)
                write(path, content, lead=4800, tail=4800)
                enroll.append(dict(term=term["text"], voice=voice, audio=str(path),
                                   focal=[4800, 4800 + len(content)]))
    (out / "enroll.json").write_text(json.dumps(enroll, ensure_ascii=False, indent=1))

    controls = out / "controls"
    sp.run([sys.executable, str(LAB / "make-fixtures.py"), str(controls)], check=True)
    for f in json.loads((controls / "manifest.json").read_text()):
        if f.get("reference"):
            rows.append(dict(id="ctl-" + f["id"], set="controls", group=f["group"],
                             voice="Samantha/Luciana", audio=str(controls / (f["id"] + ".wav")),
                             reference=f["reference"], seconds=f["seconds"]))

    for f in json.loads((ROUND5 / "voicearena/manifest.json").read_text()):
        rows.append(dict(id=f["id"], set="voicearena", group=f["domain"], voice=str(f["speaker_id"]),
                         audio=str(ROUND5 / "voicearena" / f["audio"]), reference=f["spoken_text"],
                         seconds=f["durationSeconds"]))
    (out / "manifest.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    print(f"{len(rows)} clips, {len(enroll)} enrollment clips -> {out}")


def longform(out: Path) -> None:
    rows = []
    for f in json.loads((ROUND5 / "longform/manifest.json").read_text()):
        if f["id"].endswith("_16k") and f["durationSeconds"] <= 180:
            rows.append(dict(id=f["id"], set="longform", group=f["language"], voice="fleurs",
                             audio=str(ROUND5 / "longform" / f["audio"]), reference=f["reference"],
                             seconds=f["durationSeconds"]))
    (out / "longform.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    print(f"{len(rows)} long-form clips -> {out / 'longform.json'}")


if __name__ == "__main__":
    target = Path(sys.argv[1]).resolve()
    if "--longform-only" not in sys.argv:
        main(target)
    longform(target)
