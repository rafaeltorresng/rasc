# Meetings

Status: released in 0.3.0.

It needs the speech model from Settings → Voice, Microphone access, and System Audio Recording, which macOS asks for on the first start.

A meeting is a transcript, not a note. Rasc writes down what **You** (microphone) and **Others** (this Mac's audio) say, on this Mac, so it can be read, searched, copied or exported later. Your own notes sit in the margin beside it. No bot joins the call, audio is never saved or sent, and Refine does not touch it. There is no summary: the ones tried on this Mac stated things nobody had said.

## Flow

1. **Start.** When a call app or browser uses the microphone and plays sound for a few seconds, Rasc asks "Transcribe this call?". Each call is asked about once. Home → Meetings, the Command Palette and the menu bar start one at any time.
2. **During.** From the question, it starts without a window. A small mark and an ink line sit beside the notch, or in a small capsule under the menu bar; a click opens the live transcript. Closing the window never stops the recording. **Pause** closes the microphone and this Mac's audio until you resume. **Notes for yourself**, in the margin, are saved with the meeting and never mixed into the transcript. A faint time beside each line says when it was first written; a click on it shows what was being said then.
3. **End.** Stop, or answer "Did the call end?" when the call app lets go of the microphone and nobody has been heard for a while. That question is asked once. Unanswered, the meeting stops by itself only after the call app has let go of the microphone and ten minutes have passed in silence.
4. **After.** The window shows **Moments** (⌘1) when notes were written during the call, and otherwise the transcript (⌘2): name it, Copy (⌘⇧C), Export, Find (⌘F). A click on the time of a match shows it among the words around it. Keep moves it to Kept. It stays in Home → Meetings. A meeting without a word is not saved. Discard finishes writing what was heard first, so Undo brings all of it back.

## Moments

Each note written during the call, with the exact words said around it: from about 25 s before to 10 s after, starting with a paragraph or a sentence and ending with one. It is made only of the notes and the transcript, so it cannot state anything nobody said, and it uses no language model. Notes written over the same words share them, and no line is shown twice. Copy and Export put it between the notes and the transcript. Without notes from the call there is no Moments page.

`MeetingNotes` keeps the times beside the text, never in it. They are stored in `meeting_note_times`, by line; without those rows the notes read the same.

| What happens | The time of the line |
|---|---|
| Typing, dictating or pasting one line | When its first character arrived |
| Pasting several lines at once | None, until something is typed in the line |
| Editing, autocorrection, typing over a selected line | Stays |
| Emptying a line and writing in it again | A new one |
| Splitting a line; joining two | Both keep it; the earlier one |
| Moving a line, or bringing it back with Undo | Goes with it |
| Paused | The meeting time at which it was paused |
| Before the meeting starts or after it ends | None |

## Correcting a transcript

The transcript is a record, so it cannot be written in. Two things can be done to a saved one, from the menu of a paragraph, and both can be undone until the window shows something else:

- **Correct in This Transcript…** spells the selected word or phrase right everywhere in it, in one write. Only whole words count. One with a capital is taken as a name, so correcting "Mark" leaves "mark" alone. Rasc then offers to add the word to Custom Words.
- **Remove Line** deletes a paragraph from the database and from search.

## Who said what

**You** is the microphone and **Others** is this Mac's audio. Click a name to say who it was: for everyone else in the call at any time, or for one paragraph only once it is saved. Rasc does not tell the others apart by voice: tried on recorded conversations, it gave 83–90% of the time to the right person, but merged two people into one in 22–33% of the conversations with two, and in half of those with three. A wrong name is worse than "Others".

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
- That gives every line several readings, each next to different words. The one the others agree with most is kept, on screen and in the database, unless it would lose words: a mistake rarely repeats, the right word does.
- The microphone is the one chosen in Settings → Voice. Echo cancellation, which reshapes the voice, only runs when sound comes out of speakers; with headphones the microphone is heard as Dictate hears it.
- When you talk over a loud echo, your words are kept once your usual level is known. When you answer right after the others, in the same breath as their echo, only the echo is cut. Answering with their own words ("Tudo bem?", "Tudo bem") is not an echo when the voice is plainly yours.
- Both tracks share one timeline (`MeetingTrackClock`), so a source that starts late or is switched does not put lines out of order.

While the transcript is on screen, a sentence still being said is read again after every 1.5 s of new speech and shown in a lighter ink. Those words are never saved: the line comes from the whole utterance. With the window closed, covered or on another Space, in Low Power Mode or on a hot Mac, nothing is read ahead.

### What the engine has to meet

Measured on 22 December 2026 on an M3 Pro with recorded speech played as the others' side of a call. Energy is what macOS attributes to the app; the Neural Engine is counted for the whole Mac.

| | Target | Measured |
|---|---|---|
| Word error | No worse than Dictate | 6.9% / 6.8%, Dictate 7.0% (recordings not used for tuning) |
| First words of a sentence, transcript visible | Under 2 s | 1.7 s (12–13 s before, in speech without a pause) |
| New words after that | Every 3 s | 2.5 s at most |
| App energy, no transcript on screen | Under 50 mW | 23 mW, 31 mW with the notch |
| App energy, transcript on screen | Under 100 mW | 58 mW (271 mW before, without the live words) |
| Neural Engine, transcript on screen | Under 250 mW | 94–130 mW |
| App memory | Under 100 MB | 74–89 MB |
| One hour of speech | Memory does not grow | Flat |

Not measured: both sides talking at once through a real microphone, battery over a real hour, and Macs older than the M3.

`Rasc --meeting-audio-check <dir> --play <file> --others-only --window` (Debug) repeats the live part; `--notch` shows the notch instead.

Nothing said may be lost on the way:

- Listening never waits for decoding, so a slow model load or a long Dictate does not drop sound.
- A decode that fails is tried again; a line the database refuses stays on screen and is saved with the next one.
- A microphone or output that does not reopen after a switch is tried again, quickly and then every 8 s. A microphone that stops delivering is reopened after 3 s. The usual voice level is learned again after a switch.
- A device read at the wrong rate is noticed after about 2 s, and the time it added is given back in a pause, never by cutting words.
- After a crash, a meeting ends with its last saved words, and an empty one is discarded.

Word error on sixteen simulated conversations (FLEURS clips cut into phrases with pauses, 5,080 words). Six of them imitate a call: every clip is another person, up to 22 dB apart, through Opus at 24 kbit/s with room noise. Others and You are the two tracks, which treat quiet sounds differently:

| | Dictate | Before (Others / You) | Now (Others / You) |
|---|---|---|---|
| All sixteen | 6.7% | 7.2% / 7.2% | 6.6% / 6.7% |
| Seven not used to choose the method | 7.0% | 7.4% / 7.1% | 6.9% / 6.8% |

Levelling the volume of each voice and adding silence between utterances were tried and did not help.

The first version of this, on ten of those conversations (3,156 words, four of them from clips not used for tuning):

| | Dictate | Each phrase alone | Phrases in context |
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
