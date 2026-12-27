# Meetings

Status: released since 0.3.0.

It needs the speech model from Settings → Voice, Microphone access, and System Audio Recording, which macOS asks for on the first start.

A meeting is a transcript, not a note. Rasc writes down what **You** (microphone) and **Others** (this Mac's audio) say, on this Mac, so it can be read, searched, copied or exported later. Your own notes sit in the margin beside it. No bot joins the call, audio is never saved or sent, and Refine does not touch it. There is no summary: the ones tried on this Mac stated things nobody had said.

## Flow

1. **Start.** When a call app or browser uses the microphone and plays sound for a few seconds, Rasc asks "Transcribe this call?". A call is asked about once more, about two minutes later, when nobody answered; after **Not Now** it is not. Home → Meetings, the Command Palette and the menu bar start one at any time. Listening starts at once, also while the speech model is still loading: what is said meanwhile is written as soon as it has loaded. The meeting and its notes are saved from the first second, before the model has loaded.
2. **During.** From the question, it starts without a window. A small mark and an ink line sit beside the notch, or in a small capsule under the menu bar; a click opens the live transcript. Closing the window never stops the recording. **Pause** closes the microphone and this Mac's audio until you resume. **Notes for yourself**, in the margin, are saved with the meeting and never mixed into the transcript. A faint time beside each line says when it was first written; a click on it shows what was being said then.
3. **End.** Stop, or answer "Did the call end?" when the call app lets go of the microphone and nobody has been heard for a while. That question is asked once. Unanswered, the meeting stops by itself only after the call app has let go of the microphone and ten minutes have passed in silence. When the next call starts while the last one is still being transcribed, Rasc asks "Is this a new call?": **New Transcript** saves this one and starts another. No answer for 45 s, or **Same Call**, keeps the one that is running.
4. **After.** The window shows **Moments** (⌘1) when notes were written during the call, and otherwise the transcript (⌘2): name it, Copy (⌘⇧C), Export, Find (⌘F). Copies and exports begin with the name and the date, from Home too, and an exported file is named after both. A click on the time of a match shows it among the words around it. Keep moves it to Kept, also when it only has notes. It stays in Home → Meetings, on the day it was held however late it is edited or kept. A meeting without a word is not saved, and when Rasc could not hear one side it says so instead of "Nothing was said". Discard, here or in Home, finishes writing what was heard first, so Undo brings all of it back.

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

- **Correct in This Transcript…** spells the selected word or phrase right everywhere in it, in one write. Only whole words count. One with a capital is taken as a name, so correcting "Mark" leaves "mark" alone. A spelling with a capital of its own ("iPhone") is written as typed; one without takes the capital of the word it replaces. Rasc then offers to add the word to Custom Words.
- **Remove Line** deletes a paragraph from the database and from search.

## Finding a meeting

Search in Home → Meetings and Quick Search finds a meeting when each word stands somewhere in it: its name, your notes, any line, or a name given to a speaker. Those with all the words in one place come first, then the others, newest first. The line shown is the best one with all the words, or else the first with the longest of them.

## Who said what

**You** is the microphone and **Others** is this Mac's audio. Click a name to say who it was: for everyone else in the call at any time, or for one paragraph only once it is saved. Rasc does not tell the others apart by voice: tried on recorded conversations, it gave 83–90% of the time to the right person, but merged two people into one in 22–33% of the conversations with two, and in half of those with three. A wrong name is worse than "Others".

## Transcribing a file

**Transcribe File…** (Command Palette, Home → Meetings) or a file dropped on Home. Accepted: m4a, mp3, wav, aiff, caf, flac, ogg, opus, mp4, mov, m4v. Only the first of several dropped files is taken, and one file is transcribed at a time: asking again shows the one in progress.

- The result is a meeting with one voice (`meetings.from_file`, migration `v16_meeting_from_file`; segments are stored on the `others` track). It is named after the file, dated when it was transcribed, lasts as long as the file, and no speaker name is shown until one is given. Copy, Export, Find, Correct, Remove Line, Keep, Discard with Undo and search work as on a meeting. An older Rasc refuses a database with this migration, as with every migration before it; backups carry it.
- `AudioFileReader` reads about a second at a time with `AVAssetReader` as 16 kHz mono, mixing channels and every sound track of a video. Nothing is copied or saved. Segmentation, context, cleanup and Custom Words are the meeting's; there is no echo handling.
- **Nothing is saved until the whole file has been read.** Cancel, quitting or a crash leave no partial transcript, and quitting asks first. Closing the window does not stop it. An update waits for it to finish before relaunching. A transcript the database refuses stays in memory with **Try Again** and **Discard…**: another file waits for it, so does an update, and Quit asks (logging out or shutting down tries once more, for up to 10 s).
- **It gives way.** A meeting started during a file pauses the file until it ends; asking for a file during a meeting says so. It also pauses while Voice records or reads, so a dictation waits at most for the piece being read. When the Mac sleeps it lets go of the model and carries on after waking. Under memory pressure the model is released and loaded again for the next piece, as in a meeting. The model is released when the file ends.
- A file with no sound, one that cannot be read, protected media and a file with no words each say so. Without the speech model, the window offers the download first.

## Call detection

`CallTracker` reads, per process, whether it uses the microphone and whether it plays audio (`kAudioProcessPropertyIsRunningInput` / `Output`). That needs no permission and carries no audio, window title or address. Only a fixed list of call apps and browsers counts. `MicrophoneUseObserver` wakes it when a microphone starts being used, so it does nothing while none is.

All of Zoom counts, because its calls may run in a process of their own (`us.zoom.ZoomMeeting` in 7.2.5), except the recorder of its video messages. A phone call taken through FaceTime's service is named FaceTime.

A second call is told from the first by a hang-up: the app lets go of the microphone and of the sound within 4 s of each other, after both were in use, and stays quiet for 8 s. Muting lets go of the microphone at most, so it never raises the question, and a headset switch is over sooner. Another app's call counts only once the first one has been quiet for 8 s. What this does not notice: a hang-up while muted, in the browsers that let go of the microphone on mute, or while another tab of the same browser plays. What is said between the start of the new call and the answer stays in the old transcript, and what is said while **New Transcript** saves the old one, a second or two, is in neither.

Once a call has clearly been hung up, music or a video in the same browser no longer keeps the meeting open, and a call that starts while the last one is being saved is asked about when that is done. When the Mac sleeps during a call the meeting ends, and the rest of the call is offered after waking.

Rasc cannot see the mute button of the call app: what you say while muted in Meet is still written under You. Pause stops that.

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

This is read speech, not conversation. The microphone track keeps a higher floor (-48 dBFS), so it does not pick up this Mac's own speakers. With headphones there is nothing to pick up, so it uses the same low floor as the others (-62 dBFS) and a soft voice is never taken for an echo. A Bluetooth speaker looks like headphones until the others are heard through the microphone; from then on it counts as a speaker.

A word that lasts a quarter of a second ("sim") is kept; the click of a key is not.

## Accuracy: Dictate is the reference

Dictate hears a whole recording at once. A meeting is cut into utterances, and a few words heard alone are misread, sometimes as another language. So:

- An utterance under 6 s is decoded in one model window (15 s) with the ones before it on the same track, and words are given to utterances by their time. The model always runs a full window, so this costs nothing extra.
- That gives every line several readings, each next to different words. The one the others agree with most is kept, on screen and in the database, unless it would lose words: a mistake rarely repeats, the right word does.
- The microphone is the one chosen in Settings → Voice, heard as Dictate hears it.
- **Rasc never makes you faint to the people in the call.** macOS's echo cancellation puts the built-in microphone in a voice mode for every app: measured on an M3 Pro, any other app then hears it 42–47 dB softer, so in a Chrome call the others would barely hear you. Rasc does not turn it on. When the call itself did, as apps that use macOS's voice processing do, Rasc joins within about 2 s, because outside that mode it would hear you just as faintly.
- Instead, `MeetingEchoCanceller` takes the others out of your track afterwards. Rasc has both what this Mac played and what the microphone heard, so for each utterance it finds the filter (speakers, room, microphone) that turns one into the other, and subtracts it. What the others explain is an echo; each half of an utterance is judged with the filter learned from the other half, so chance explains nothing. About 30 ms per utterance, only while the others are talking.
- When you talk over a loud echo, your words are kept once your usual level is known. When you interrupt them, or answer in the same breath as their echo, only the echo is cut: every tenth of a second is compared with how loud that echo can be at that moment. Answering with their own words ("Tudo bem?", "Tudo bem") is not an echo when the voice is plainly yours, when nobody else was talking at that moment, or with headphones.
- Both tracks share one timeline (`MeetingTrackClock`), so a source that starts late or is switched does not put lines out of order.

Short interruptions over the others on speakers, 10 simulated calls per level in Portuguese and English (macOS voices, 57 words said by You). The simulated room is harder than a plain echo: a small speaker without bass that distorts, and reflections louder than the direct sound. The level is the echo's, next to the voice of the person who interrupts. "Before" is the echo guard without the canceller:

| Echo | Words kept, before → now | Others' words under You, before → now | The same with nobody interrupting |
|---|---|---|---|
| Headphones | 100% → 100% | 0 → 0 | – |
| -30 dB | 100% → 100% | 0 → 0 | 0 → 0 |
| -18 dB | 100% → 100% | 17 → 0 | 0 → 0 |
| -12 dB | 91% → 96% | 77 → 2 | 0 → 0 |
| -6 dB | 61% → 91% | 116 → 3 | 0 → 0 |
| 0 dB | 5% → 88% | 167 → 155 | 99 → 0 |

In a real room, a simulated call from Chrome through a MacBook Pro's speakers at 19% volume left no echo under You. At a louder volume that was only tried before the canceller, when one line of echo got through in a minute.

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
- This Mac's audio that cannot be opened at first does not stop the meeting: your side goes on, Rasc says that the others can't be heard, and it tries again. A tap that delivers nothing for 5 s while an app plays sound is taken afresh.
- When the database refuses the meeting itself, listening goes on and it is asked again for about a minute.
- A device read at the wrong rate is noticed after about 2 s, and the time it added is given back in a pause, never by cutting words.
- When more than 60 s of speech is waiting to be read, Rasc says it is behind and to keep it open, until less than 15 s is left. Audio overwritten in the capture buffers before it was taken is said too, for the rest of the meeting.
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
- `MeetingOverlapBenchTests` runs the real pipeline and model on simulated calls over speakers, only when it is given clips and a model (its header says how). It counts the words kept under You, the others' words that end up there, and the word error of Others.
- `Rasc --meeting-audio-check <folder> --against-dictate <manifest.json>` runs the same recordings through Dictate and through a meeting and compares their word error. Public recordings only.

Not verified by hand: accuracy in a real call, the microphone track with a real microphone, the call question in each call app, device switching, sleep, Spaces, full screen, an external display, VoiceOver, macOS 15.
