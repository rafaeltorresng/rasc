#!/usr/bin/env python3
"""make_manifest.py <Round4/corpus> <out.json>: the Round 4 FLEURS (EN 30, PT 30) and perturbed clips (75) as one
manifest with absolute paths. The audio is not in the repository; Round4/scripts rebuilds it from public FLEURS."""
import json
import sys
import wave
from pathlib import Path

corpus, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2])
rows = []
for name in ("fleurs-en", "fleurs-pt", "perturbed"):
    for r in json.loads((corpus / name / "manifest.json").read_text()):
        path = corpus / name / r["audio"]
        with wave.open(str(path)) as w:
            assert w.getframerate() == 16_000 and w.getnchannels() == 1, path
            seconds = w.getnframes() / 16_000
        language = {"en": "en-US", "pt": "pt-BR"}.get((r.get("language") or "")[:2].lower(), "none")
        rows.append(dict(id=r["id"], set="perturbed" if name == "perturbed" else "fleurs", audio=str(path), language=language,
                         category=r.get("variant", r["category"]), reference=r["reference"] or "", seconds=round(seconds, 3)))
out.write_text(json.dumps(rows, ensure_ascii=False, indent=1))
print(len(rows), "clips")
