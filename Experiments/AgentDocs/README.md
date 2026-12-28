# Does agent-facing text earn its place?

2026-12-27. Which documents change what a coding agent delivers here? The rule for cutting was written before each round: a larger set of text stays only if its median beats the next smaller one by at least 2 points out of 20.

## Answer

No set of documents did. The repository keeps a 2 KB `AGENTS.md`, the checks in `Scripts/check-rules.py`, and the reasons as comments beside the code.

| What the agent had | Round 1, as registered | Round 1, fair test | Round 2 |
|---|---|---|---|
| **A** everything: 8 KB `AGENTS.md` and about 200 KB of current documents | 17.4 | 18.1 | |
| **B** 2 KB root and short notes on voice, meetings, design and translation | 18.8 | 19.0 | 18.5 |
| **C** 2 KB root alone | 16.4 | 18.4 | 18.0 |

Round 1: a feature with silent traps and a real bug put back, 3 runs of each per condition (18). Round 2: the bug alone, 5 runs each for B and C (10). Every run was a fresh `sonnet` agent on a one-commit copy, without a build. Hidden tests, the existing suites, the checks and a blind judge (`opus`, only the diffs, twice) gave the score.

## Why there was a second round

A hidden test of round 1 demanded that a paste report `inserted`. The task never said so, and the runs that reported `inserted and copied` were more accurate: the text does stay on the clipboard. That test took 4 points from them, and by itself decided B over C. All nine fixes worked. Correcting a ruler after reading the score settles nothing, so the corrected test and the same rule were registered again, before new runs.

## What was seen

- All 9 features avoided both traps, in every condition. All 19 fixes keep the clipboard from ending up empty.
- With everything at hand, agents worked through 4 to 6 documents and spent edits keeping them in step. They never opened the archive, the brand or the release guide.
- The two worst fixes came from A: one with a test that fails, one that gives up on the paste when something was copied meanwhile.
- Seven of the eight agents with the voice note opened it, and did no better. Most of its reasons were already comments in the files they were editing.

## Limits

Two tasks, a few runs and one model find large effects, not small ones: differences under a point here mean nothing. Nobody measured releases, manual checks or brand work; those pages were shortened by reading each claim against the code. The feature was easy enough that every condition nearly reached the top.

The two registrations and what is needed to repeat the runs are beside this file. In `kit/ProbeT2.swift`, `pKeeps` and `pMixedKeeps` are the corrected tests.
