#!/usr/bin/env python3
"""Long recordings for LongBench, never played. make_audio.py <out dir>

`<lang>-<seconds>`: the FLEURS references of Round 4 read by `say`. `<lang>real-<seconds>`: the Round 4
FLEURS recordings of people in Round4/examples. Both shuffled with a fixed seed, with the pauses of
dictation between them. Writes .wav (48 kHz float mono) and .txt (the reference).
"""
import json
import random
import subprocess
import sys
import wave
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
OUT = Path(sys.argv[1]).resolve()
OUT.mkdir(parents=True, exist_ok=True)
VOICES = {"en_us": "Samantha", "pt_br": "Luciana"}
# 299 s is just under the old limit; 1,790 s stays under the new one.
LENGTHS = [30, 90, 240, 299, 360, 900, 1790]
RATE = 16_000
manifest = json.loads((HERE.parent / "Round4/corpus/manifest.json").read_text())



def frames_of(wav):
    with wave.open(str(wav)) as f:
        assert (f.getframerate(), f.getnchannels(), f.getsampwidth()) == (RATE, 1, 2)
        return f.readframes(f.getnframes())


def convert(source, wav):
    subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{RATE}", "-c", "1", str(source), str(wav)], check=True)


def write(name, pieces, seconds):
    rng = random.Random(seconds)
    audio, said, order = bytearray(), [], []
    while True:
        if not order:
            order = list(range(len(pieces)))
            rng.shuffle(order)
        text, frames = pieces[order.pop()]
        pause = bytes(2 * int(RATE * rng.choice([0.25, 0.4, 0.6, 0.9, 1.5])))
        if len(audio) + len(frames) + len(pause) > 2 * RATE * seconds:
            break
        audio += frames + pause
        said.append(text)
    with wave.open(str(OUT / "tmp.wav"), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(bytes(audio))
    stem = OUT / f"{name}-{seconds}"
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEF32@48000", "-c", "1", str(OUT / "tmp.wav"), f"{stem}.wav"], check=True)
    (OUT / "tmp.wav").unlink()
    Path(f"{stem}.txt").write_text(" ".join(said))
    print(stem.name, round(len(audio) / 2 / RATE), "s", len(" ".join(said).split()), "words")


for language, voice in VOICES.items():
    clips = sorted((c for c in manifest if c["language"] == language and c["reference"]), key=lambda c: c["reference"])
    read, real = {}, []
    for i, clip in enumerate(clips):
        source = HERE.parent / "Round4/examples" / Path(clip["audio"]).name
        if source.exists():
            convert(source, OUT / "clip.wav")
            real.append((clip["reference"], frames_of(OUT / "clip.wav")))
        if clip["reference"] not in read:
            aiff = OUT / f"{language}-s{i}.aiff"
            subprocess.run(["say", "-v", voice, "-o", str(aiff), clip["reference"]], check=True)
            convert(aiff, OUT / "clip.wav")
            read[clip["reference"]] = frames_of(OUT / "clip.wav")
            aiff.unlink()
        (OUT / "clip.wav").unlink(missing_ok=True)
    for seconds in LENGTHS:
        write(language, list(read.items()), seconds)
        if real:
            write(language.split("_")[0] + "real", real, seconds)
