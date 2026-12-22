# Meeting

Status: in development. Debug builds only, behind `debug.meetingNotesEnabled`:

```bash
defaults write com.rafaeltorres.rasc debug.meetingNotesEnabled -bool true
```

It needs the speech model from Settings → Voice, Microphone access, and System Audio Recording, which macOS asks for on the first start.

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

A word that lasts a quarter of a second ("sim") is kept; the click of a key is not.

## Accuracy: Dictate is the reference

Dictate hears a whole recording at once. A meeting is cut into utterances, and a few words heard alone are misread, sometimes as another language. So:

- An utterance under 6 s is decoded in one model window (15 s) with the ones before it on the same track, and words are given to utterances by their time. The model always runs a full window, so this costs nothing extra.
- That second hearing also corrects the lines before it, on screen and in the database, unless it would lose words.
- The microphone is the one chosen in Settings → Voice. Echo cancellation, which reshapes the voice, only runs when sound comes out of speakers; with headphones the microphone is heard as Dictate hears it.
- When you talk over a loud echo, your words are kept once your usual level is known.
- Both tracks share one timeline (`MeetingTrackClock`), so a source that starts late or is switched does not put lines out of order.

Word error on ten simulated conversations (FLEURS clips cut into phrases with pauses, 3,156 words, four of them from clips not used for tuning):

| | Dictate | Meeting before | Meeting now |
|---|---|---|---|
| All ten | 6.0% | 9.2% | 6.5% |
| Short phrases, Portuguese | 5.6% | 11.6% | 7.9% |
| Short phrases, English | 7.0% | 14.7% | 8.7% |
| Short phrases, Portuguese, unseen clips | 7.3% | 10.3% | 8.2% |
| Short phrases, English, unseen clips | 7.4% | 13.9% | 7.7% |
| Alternating Portuguese and English | 10.7% | 12.3% | 9.1% |
| Long speech, Portuguese | 2.3% | 2.3% | 2.3% |

This is still read speech. Real calls add codecs, people talking at once and room noise, which it does not measure. Someone who changes language within a sentence can still be misheard, as in Dictate.

## Checks

- `Rasc --ui-gallery <folder>` renders every state.
- `Rasc --meeting-audio-check <folder> --play <file> --expect "<words>" [--others-only]` runs the real capture, model and database (temporary) with real audio.
- `Rasc --meeting-audio-check <folder> --against-dictate <manifest.json>` runs the same recordings through Dictate and through a meeting and compares their word error. Public recordings only.

Not verified by hand: accuracy in a real call, the microphone track with a real microphone, the call question in each call app, device switching, sleep, Spaces, full screen, an external display, VoiceOver, macOS 15.
