# Rasc

A native macOS app for saying and holding unfinished thoughts: capture, refine if needed, back to work. Speed, trust and few decisions come before features.

## Before you finish

```sh
python3 Scripts/check-rules.py    # seconds; each failure says what to do and why
python3 Scripts/l10n/check.py     # every visible string in English, Portuguese and Spanish
python3 Scripts/test-domain.py    # both of the above, and everything without a window
```

Behavior is in the code and its tests, not in documents. When a rule can be checked, add it to `check-rules.py` instead of writing it down.

## What no check can see

- Capture never waits: not for AI, the network, a model or an animation. Notes open, save and search without any of them.
- Never lose words. The original stays until the person accepts a refinement; a failure says so, keeps the text and can be tried again.
- Nothing written, said or copied leaves the Mac without an explicit choice. Privacy promises are in `docs/DATA-AND-PRIVACY.md`: a change there is a product decision.
- Refine is asked for, one note at a time, and keeps meaning, doubt, names, numbers and dates.
- No folders, tags, chat, agents, sync, accounts, tasks or summaries. Do not add a setting or a control nobody asked for; removing one is better.
- Two speech models: the accurate one, recommended, and a light one for a small download. No third, and none for a single language; what was measured is in `Experiments/VoiceCapture`.
- When something is unavailable, say why in plain words and keep the rest working.
- Native, keyboard-first and quiet. Follow the pattern next door and make the smallest change that solves the task.

## Changes

- A changed behavior gets a test that fails without it. Wait for a state, with a generous deadline, never a fixed time.
- If people will notice, add a line under `[Unreleased]` in `CHANGELOG.md`, in their words.
- Say what you did not check. Focus, Spaces, full screen, several displays and other macOS versions need a person at a Mac.
- Commits read `fix(voice): …`, with no `Co-Authored-By` or other attribution lines.
- Commit, push, merge or publish only when asked. Everything lands on `main` through a pull request. The website is another repository, `rasc-web`: when a fact changes here, say so. A release (tag, GitHub Release, appcast, website) needs the maintainer's explicit yes, and published files are never replaced.
