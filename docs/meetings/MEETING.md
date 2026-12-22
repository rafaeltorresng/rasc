# Meeting

Status: in development. Debug builds only, behind `debug.meetingNotesEnabled`.

A meeting is a transcript, not a note. Rasc writes down what **You** (microphone) and **Others** (this Mac's audio) say, on this Mac, so it can be read, searched, copied or exported later. No bot joins the call, audio is never saved or sent, and Refine does not touch it.

## Flow

1. **Start.** When a call app or browser uses the microphone and plays sound for a few seconds, Rasc asks "Transcribe this call?". Each call is asked about once. Home → Meetings, the Command Palette and the menu bar start one at any time.
2. **During.** From the question, it starts without a window. A small mark and an ink line sit beside the notch, or in a small capsule under the menu bar; a click opens the live transcript. Closing the window never stops the recording.
3. **End.** Stop, or answer "Did the call end?" when the call app lets go of the microphone and nobody has been heard for a while. That question is asked once and never stops anything by itself.
4. **After.** The window shows the saved transcript: name it, Copy (⌘⇧C), Export, Find (⌘F). It stays in Home → Meetings. A meeting without a word is not saved.

## Call detection

`CallTracker` reads, per process, whether it uses the microphone and whether it plays audio (`kAudioProcessPropertyIsRunningInput` / `Output`). That needs no permission and carries no audio, window title or address. Only a fixed list of call apps and browsers counts. `MicrophoneUseObserver` wakes it when a microphone starts being used, so it does nothing while none is.

A web page that listens and plays sound without being a call, such as a voice assistant, looks the same and can raise the question. Settings → Voice → Meetings turns it off.

## System audio permission

macOS has no public query for System Audio Recording, and a refused tap returns silence, exactly like a quiet call. `MeetingSystemAudioCheck` plays a signal at about -80 dBFS and listens for it on a tap of Rasc's own process: present means allowed, absent means refused. While refused it checks again every 2 s and takes a fresh tap once allowed. Silence alone is never reported as a refusal.

## Segments

`MeetingEnergyActivityEstimator` treats the quietest moment of the last 10 s as the room and what rises clearly above it as speech. A segment ends at a 0.7 s pause, at a breath once it is 8 s long, and at 15 s at the latest.

Word error, 14 FLEURS clips joined into one speaker, same model, fixed -42 dBFS floor → room-relative floor:

| Set | Before | After |
|---|---|---|
| Portuguese | 4.0% | 2.3% |
| Portuguese, about -46 dBFS | 54.3% | 4.3% |
| Portuguese, noisy room | 7.0% | 6.6% |
| English (most clips very quiet) | 82.3% | 8.0% |
| English, levelled, with hiss | 7.3% | 7.3% |

This is read speech, not conversation. The microphone track keeps a higher floor, so it does not pick up this Mac's own speakers.

## Checks

- `Rasc --ui-gallery <folder>` renders every state.
- `Rasc --meeting-audio-check <folder> --play <file> --expect "<words>" [--others-only]` runs the real capture, model and database (temporary) with real audio.
- `Rasc --meeting-audio-check <folder> --segments <manifest.json>` compares segment limits on a corpus.

Not verified by hand: the call question in each call app, device switching, sleep, Spaces, full screen, an external display, VoiceOver, macOS 15.
