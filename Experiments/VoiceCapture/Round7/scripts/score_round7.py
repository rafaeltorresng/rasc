#!/usr/bin/env python3
"""Score Round 7 (developer vocabulary off vs on) from `Round6Bench vocab` output.

score_round7.py <manifest.json> <vocab.jsonl> [--out-json results.json] [--md-dir DIR]

Off = sanitized transcript (today's app with the vocabulary disabled); on = corrected transcript
(real VoiceGlossary + VoiceDeveloperVocabulary.merged(with: [], enabled: true)).

- Term recall: each expected term occurrence (count in the reference text) found in the hypothesis as a whole
  token/phrase. exact = case-sensitive written form; loose = case and accent folded.
- False insertions: any built-in vocabulary term in the corrected text beyond its count in the reference
  (exact, case-sensitive). "introduced" = beyond what the sanitized text already had, i.e. caused by the
  corrector. Counted on controls and on term sentences separately.
- WER: Round 6 tokenizer (case-folded, punctuation dropped), corpus-level (sum of edits / reference words).
- Missed terms: expected term -> hypothesis span aligned to it (word-level edit alignment), aggregated.
"""
from __future__ import annotations

import difflib
import json
import re
import sys
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

REPO = Path(__file__).resolve().parents[4]
VOCAB_SWIFT = REPO / "Rasc/Features/VoiceCapture/VoiceDeveloperVocabulary.swift"
TOKEN = re.compile(r"[^\W_]+(?:'[^\W_]+)*", re.UNICODE)


def norm(text: str) -> str:
    return unicodedata.normalize("NFC", text).replace("’", "'")


def fold(text: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFD", text.casefold()) if unicodedata.category(c) != "Mn")


def tokens(text: str) -> list[str]:
    return [m.group().casefold() for m in TOKEN.finditer(norm(text))]


def count(term: str, text: str, loose=False) -> int:
    if loose:
        term, text = fold(term), fold(text)
    return len(re.findall(r"(?<![\w])" + re.escape(term) + r"(?![\w])", text))


def align(ref: list[str], hyp: list[str]):
    n, m = len(ref), len(hyp)
    d = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n + 1):
        d[i][0] = i
    for j in range(m + 1):
        d[0][j] = j
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]))
    ops, i, j = [], n, m
    while i or j:
        if i and j and d[i][j] == d[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]):
            ops.append(("M" if ref[i - 1] == hyp[j - 1] else "S", i - 1, j - 1)); i -= 1; j -= 1
        elif i and d[i][j] == d[i - 1][j] + 1:
            ops.append(("D", i - 1, j)); i -= 1
        else:
            ops.append(("I", i, j - 1)); j -= 1
    ops.reverse()
    return d[n][m], ops


def spans(ref: list[str], hyp_text: str, ops) -> dict:
    """Map each reference index to (hyp start, hyp end) token indices, trailing insertions attached."""
    before, after = {}, {}
    j = 0
    pending = []  # insertions between aligned ops
    for kind, i, jj in ops:
        if kind == "I":
            if pending is not None and after:
                last = max(after)
                after[last] = jj + 1  # trailing insertion extends the previous ref token's span
            j = jj + 1
            continue
        before[i] = j
        j = j + (0 if kind == "D" else 1)
        after[i] = j
    return before, after


def hyp_slice(text: str, a: int, b: int) -> str:
    matches = list(TOKEN.finditer(norm(text)))
    if a >= b or not matches:
        return ""
    return norm(text)[matches[a].start():matches[min(b, len(matches)) - 1].end()]


def vocab_terms() -> list[str]:
    body = VOCAB_SWIFT.read_text()
    body = body[body.index("static let terms: [String] = ["):]
    body = body[:body.index("\n    ]")]
    return re.findall(r'"([^"]+)"', re.sub(r"//.*", "", body))


def clip_metrics(row: dict, terms: list[str], all_terms: list[str]) -> dict:
    ref = row["reference"]
    out = {}
    for name in ("sanitized", "corrected"):
        hyp = row[name]
        hits = hits_loose = expected = 0
        for term in terms:
            want = max(1, count(term, ref))
            expected += want
            hits += min(want, count(term, hyp))
            hits_loose += min(want, count(term, hyp, loose=True))
        extra = {t: count(t, hyp) - count(t, ref) for t in all_terms if count(t, hyp) > count(t, ref)}
        edits, _ = align(tokens(ref), tokens(hyp))
        out[name] = dict(expected=expected, hits=hits, loose=hits_loose, extra=extra, edits=edits)
    return out


def pct(a, b):
    return "–" if not b else f"{100 * a / b:.1f}%"


def main() -> None:
    manifest = {c["id"]: c for c in json.loads(Path(sys.argv[1]).read_text())}
    rows = []
    for line in Path(sys.argv[2]).read_text().splitlines():
        r = json.loads(line)
        if r.get("event") == "clip" and r["id"] in manifest:
            rows.append({**manifest[r["id"]], **r})
    all_terms = vocab_terms()
    for r in rows:
        r["m"] = clip_metrics(r, r["terms"], all_terms)
        r["refwords"] = len(tokens(r["reference"]))

    result: dict = {"clips": len(rows), "vocabTerms": len(all_terms)}
    md: list[str] = []
    cells = sorted({(r["set"], r["group"]) for r in rows})

    # ---- summary table
    md.append("| Set | Lang | Clips (term / control) | Recall exact off → on | Recall loose off → on | WER off → on | False ins. controls (introduced) | False ins. term sentences (introduced) | Better / worse |")
    md.append("|---|---|---|---|---|---|---|---|---|")
    summary = []
    for key in cells + [("all", "all")]:
        sel = [r for r in rows if (key[0] == "all" or r["set"] == key[0]) and (key[1] == "all" or r["group"] == key[1])]
        item = [r for r in sel if r["kind"] == "item"]
        ctl = [r for r in sel if r["kind"] == "control"]
        e = sum(r["m"]["sanitized"]["expected"] for r in item)
        s = {k: sum(r["m"][k]["hits"] for r in item) for k in ("sanitized", "corrected")}
        sl = {k: sum(r["m"][k]["loose"] for r in item) for k in ("sanitized", "corrected")}
        wer = {k: 100 * sum(r["m"][k]["edits"] for r in sel) / max(1, sum(r["refwords"] for r in sel)) for k in ("sanitized", "corrected")}

        def fi(rs):
            total = introduced = clips = 0
            for r in rs:
                on, off = r["m"]["corrected"]["extra"], r["m"]["sanitized"]["extra"]
                total += sum(on.values())
                new = sum(max(0, v - off.get(t, 0)) for t, v in on.items())
                introduced += new
                clips += bool(new)
            return total, introduced, clips

        fc, ft = fi(ctl), fi(item)
        better = sum(r["m"]["corrected"]["edits"] < r["m"]["sanitized"]["edits"] for r in sel)
        worse = sum(r["m"]["corrected"]["edits"] > r["m"]["sanitized"]["edits"] for r in sel)
        label = "**" if key == ("all", "all") else ""
        md.append(f"| {label}{key[0]}{label} | {label}{key[1]}{label} | {len(item)} / {len(ctl)} | {pct(s['sanitized'], e)} → **{pct(s['corrected'], e)}** ({s['sanitized']}/{e} → {s['corrected']}) | "
                  f"{pct(sl['sanitized'], e)} → {pct(sl['corrected'], e)} | {wer['sanitized']:.2f}% → {wer['corrected']:.2f}% | "
                  f"{fc[0]} ({fc[1]}) in {fc[2]}/{len(ctl)} | {ft[0]} ({ft[1]}) in {ft[2]}/{len(item)} | {better} / {worse} |")
        summary.append(dict(set=key[0], lang=key[1], term_clips=len(item), control_clips=len(ctl), expected=e,
                            exact=s, loose=sl, wer=wer, false_controls=fc, false_terms=ft, better=better, worse=worse))
    result["summary"] = summary

    # ---- per voice
    md.append("\n**Per voice (term recall exact, off → on; WER off → on)**\n")
    md.append("| Set | Lang | Voice | Recall exact | WER |")
    md.append("|---|---|---|---|---|")
    for key in sorted({(r["set"], r["group"], r["voice"]) for r in rows}):
        sel = [r for r in rows if (r["set"], r["group"], r["voice"]) == key]
        item = [r for r in sel if r["kind"] == "item"]
        e = sum(r["m"]["sanitized"]["expected"] for r in item)
        a, b = (sum(r["m"][k]["hits"] for r in item) for k in ("sanitized", "corrected"))
        w = [100 * sum(r["m"][k]["edits"] for r in sel) / max(1, sum(r["refwords"] for r in sel)) for k in ("sanitized", "corrected")]
        md.append(f"| {key[0]} | {key[1]} | {key[2]} | {pct(a, e)} → {pct(b, e)} | {w[0]:.2f}% → {w[1]:.2f}% |")

    # ---- false insertions (corrector-introduced) with the replaced span
    md.append("\n**False insertions introduced by the corrector (term inserted that the reference does not contain)**\n")
    md.append("| Clip | Kind | Sanitized span → corrected span | Term |")
    md.append("|---|---|---|---|")
    false_rows = []
    for r in rows:
        on, off = r["m"]["corrected"]["extra"], r["m"]["sanitized"]["extra"]
        new = {t for t, v in on.items() if v > off.get(t, 0)}
        if not new:
            continue
        a, b = r["sanitized"].split(), r["corrected"].split()
        for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
            if tag != "equal" and any(t in " ".join(b[j1:j2]) for t in new):
                false_rows.append(dict(id=r["id"], kind=r["kind"], voice=r["voice"], was=" ".join(a[i1:i2]), became=" ".join(b[j1:j2]),
                                       terms=sorted(new), sentence=r["reference"]))
    for f in false_rows:
        md.append(f"| {f['id']} | {f['kind']} | `{f['was']}` → `{f['became']}` | {', '.join(f['terms'])} |")
    if not false_rows:
        md.append("| none | | | |")
    result["false_insertions"] = false_rows

    # ---- better / worse clips
    md.append("\n**Clips changed by the vocabulary (edit distance vs reference)**\n")
    changed = [r for r in rows if r["m"]["corrected"]["edits"] != r["m"]["sanitized"]["edits"]
               or r["m"]["corrected"]["hits"] != r["m"]["sanitized"]["hits"]]
    md.append("| Clip | Δ edits | Δ term hits | Off | On |")
    md.append("|---|---:|---:|---|---|")
    clips_changed = []
    for r in sorted(changed, key=lambda r: (r["m"]["corrected"]["edits"] - r["m"]["sanitized"]["edits"], r["id"]), reverse=True):
        de = r["m"]["corrected"]["edits"] - r["m"]["sanitized"]["edits"]
        dh = r["m"]["corrected"]["hits"] - r["m"]["sanitized"]["hits"]
        clips_changed.append(dict(id=r["id"], d_edits=de, d_hits=dh, off=r["sanitized"], on=r["corrected"]))
        tag = "worse" if de > 0 or dh < 0 else "better"
        md.append(f"| {r['id']} ({tag}) | {de:+d} | {dh:+d} | {r['sanitized']} | {r['corrected']} |")
    result["clips_changed"] = clips_changed
    result["clips_worse"] = [c for c in clips_changed if c["d_edits"] > 0 or c["d_hits"] < 0]

    # ---- missed terms with aligned spans (the alias candidate list)
    def missed(system: str):
        agg: dict = defaultdict(lambda: dict(expected=0, missed=0, written=Counter(), clips=defaultdict(list)))
        for r in rows:
            if r["kind"] != "item":
                continue
            ref_tokens, hyp = tokens(r["reference"]), r[system]
            _, ops = align(ref_tokens, tokens(hyp))
            before, after = spans(ref_tokens, hyp, ops)
            for term in r["terms"]:
                key = (r["group"], term)
                want = max(1, count(term, r["reference"]))
                got = min(want, count(term, hyp))
                agg[key]["expected"] += want
                if got >= want:
                    continue
                agg[key]["missed"] += want - got
                tt = tokens(term)
                for k in range(len(ref_tokens) - len(tt) + 1):
                    if ref_tokens[k:k + len(tt)] == tt and k in before:
                        written = hyp_slice(hyp, before[k], after[k + len(tt) - 1]) or "(dropped)"
                        if count(term, hyp, loose=True):
                            written = written + "  [case only]" if fold(written) == fold(term) else written
                        agg[key]["written"][written] += 1
                        agg[key]["clips"][written].append(r["id"])
                        break
        return agg

    for system, title in (("sanitized", "Missed with vocabulary OFF (alias candidates)"), ("corrected", "Still missed with vocabulary ON")):
        agg = missed(system)
        ordered = sorted(agg.items(), key=lambda kv: (-kv[1]["missed"], kv[0][1]))
        md.append(f"\n**{title}** (term, language: missed/expected -> what Parakeet wrote x count)\n")
        md.append("| Lang | Expected term | Missed / expected | Parakeet wrote (aligned span) |")
        md.append("|---|---|---:|---|")
        out = []
        for (lang, term), v in ordered:
            if not v["missed"]:
                continue
            written = ", ".join(f"`{w}` ×{n}" for w, n in v["written"].most_common())
            md.append(f"| {lang} | {term} | {v['missed']}/{v['expected']} | {written} |")
            out.append(dict(lang=lang, term=term, missed=v["missed"], expected=v["expected"],
                            written=[dict(text=w, n=n, clips=v["clips"][w]) for w, n in v["written"].most_common()]))
        result["missed_" + ("off" if system == "sanitized" else "on")] = out

    # ---- Portuguese verb forms / inflections seen in transcripts of every language
    stems = r"(commit|comit|merge|merj|mergeia|deploy|deplo|rebase|rebas|rebeis|push|clon|refator|refact|lint|stash|squash|debug|builda|logg|checkout)"
    forms: dict = defaultdict(Counter)
    for r in rows:
        for system in ("sanitized", "corrected"):
            for word in TOKEN.findall(norm(r[system])):
                if re.match(stems, word, re.I) and not any(word.lower() == t.lower() for t in all_terms):
                    forms[system][word] += 1
    md.append("\n**Inflected or verb-like forms of vocabulary stems in transcripts** (off | on)\n")
    md.append("| Form | Count off | Count on |")
    md.append("|---|---:|---:|")
    for word in sorted(set(forms["sanitized"]) | set(forms["corrected"])):
        md.append(f"| {word} | {forms['sanitized'][word]} | {forms['corrected'][word]} |")
    result["inflected_forms"] = {k: dict(v) for k, v in forms.items()}

    text = "\n".join(md)
    if "--out-json" in sys.argv:
        Path(sys.argv[sys.argv.index("--out-json") + 1]).write_text(json.dumps(result, ensure_ascii=False, indent=1))
    print(text)


if __name__ == "__main__":
    main()
