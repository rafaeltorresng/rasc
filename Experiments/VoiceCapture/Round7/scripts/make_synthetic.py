#!/usr/bin/env python3
"""Stage Round 7 clips (never in the repo) and write a Round6Bench-compatible manifest.

Synthetic: every item and control in corpus/sentences.json spoken with several macOS `say` voices per
language, 16 kHz mono PCM (same synthesize/write as Round 6 make_fixtures.py).
Human:     --recordings DIR holding <sentence id>.wav (16 kHz mono), e.g. pt01.wav, cpt03.wav; set "human".

Manifest rows: id, set, group (=lang), voice, audio, reference, seconds, plus sid, kind (item|control),
terms (expected written forms). Round6Bench ignores the extra keys; score_round7.py uses them.

Usage: make_synthetic.py <out-dir> [--recordings DIR] [--recordings-only]
"""
from __future__ import annotations

import json
import re
import subprocess as sp
import sys
import tempfile
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "Round6/scripts"))
from make_fixtures import RATE, synthesize, write  # noqa: E402

CORPUS = HERE.parent / "corpus/sentences.json"
VOICES = {
    "pt": ["Luciana", "Eddy (Portuguese (Brazil))", "Flo (Portuguese (Brazil))", "Reed (Portuguese (Brazil))"],
    "en": ["Samantha", "Eddy (English (US))"],
    "es": ["Eddy (Spanish (Mexico))", "Flo (Spanish (Mexico))"],
}


def slug(voice: str) -> str:
    return voice.split(" (")[0].lower()


def available() -> set[str]:
    listing = sp.check_output(["say", "-v", "?"], text=True)
    names = set()
    for line in listing.splitlines():
        match = re.match(r"^(.*?)\s+[a-z]{2}_[A-Z]{2}\s", line)
        if match:
            names.add(match.group(1).strip())
    return names


def sentences() -> list[dict]:
    data = json.loads(CORPUS.read_text())
    rows = [dict(i, kind="item") for i in data["items"]] + [dict(c, kind="control", terms=[]) for c in data["controls"]]
    return rows


def row(s: dict, set_name: str, voice: str, path: Path, seconds: float, cid: str) -> dict:
    return dict(id=cid, set=set_name, group=s["lang"], voice=voice, audio=str(path), reference=s["text"],
                seconds=seconds, sid=s["id"], kind=s["kind"], terms=s["terms"])


def main() -> None:
    out = Path(sys.argv[1]).resolve()
    recordings = Path(sys.argv[sys.argv.index("--recordings") + 1]) if "--recordings" in sys.argv else None
    out.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []
    all_sentences = sentences()
    if "--recordings-only" not in sys.argv:
        have = available()
        (out / "synthetic").mkdir(parents=True, exist_ok=True)
        jobs = []
        missing = {v for vs in VOICES.values() for v in vs} - have
        for voice in sorted(missing):
            print(f"voice not installed, skipped: {voice}", file=sys.stderr)
        for s in all_sentences:
            for voice in VOICES[s["lang"]]:
                if voice not in have:
                    continue
                jobs.append((s, voice))

        def run(job):
            s, voice = job
            cid = f"{s['id']}-{slug(voice)}"
            path = out / "synthetic" / f"{cid}.wav"
            with tempfile.TemporaryDirectory() as name:
                seconds = write(path, synthesize(s["text"], voice, Path(name)))
            return row(s, "synthetic", voice, path, seconds, cid)

        with ThreadPoolExecutor(4) as pool:
            rows += list(pool.map(run, jobs))
    if recordings:
        by_id = {s["id"]: s for s in all_sentences}
        for path in sorted(recordings.glob("*.wav")):
            s = by_id.get(path.stem)
            if not s:
                print(f"no sentence id for {path.name}, skipped", file=sys.stderr)
                continue
            with wave.open(str(path)) as audio:
                if (audio.getframerate(), audio.getnchannels()) != (RATE, 1):
                    raise SystemExit(f"{path}: need 16 kHz mono")
                seconds = round(audio.getnframes() / RATE, 3)
            rows.append(row(s, "human", "human", path, seconds, s["id"]))
    name = "manifest.json" if "--recordings-only" not in sys.argv else "manifest_human.json"
    (out / name).write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    print(f"{len(rows)} clips -> {out / name}")


if __name__ == "__main__":
    main()
