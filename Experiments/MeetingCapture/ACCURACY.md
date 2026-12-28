# Meetings: accuracy, echo and energy

Taken from the old meetings guide on 2026-12-27. They say what was measured then, not how Rasc works now.

## Interruptions over the others' voices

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

## Targets and energy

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

## Word error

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
