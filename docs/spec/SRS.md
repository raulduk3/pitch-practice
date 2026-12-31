# Software Requirements Specification

What Pitch Practice must do, stated as requirements that a reader can verify.

## Document control

| Field | Value |
| --- | --- |
| Product | Pitch Practice. |
| Scope | Local vocal practice and note accuracy on macOS, with the display. Lyrics and song downloads are out of scope. |
| Authority | This document decides what the software does. Where code and this document disagree, one is wrong; say which, with evidence. |
| Companion documents | [SDD.md](SDD.md) states how each requirement is met. |
| Change control | Only the owner's word changes a sentence. A change edits the exact lines. Git records the change. |

## Conventions

- `MUST` states a requirement and `MUST NOT` states a prohibition. Each occurs only in a requirement sentence.
- Chapter 1 holds the system requirements. Each other section names one of them as its owner.
- Each requirement is one sentence on a `**XX-nn.**` line. A trace comment follows it: `<!-- id: SRS-XX-nn | sdd: SDD-x.y.z -->`.
- `Verified by` states the proof of a requirement. A requirement names no file and no function.
- `gap: #N` in a trace comment cites the task in `docs/tasks/` that carries the absent work.

## 1. System requirements

**VP-01.** The system MUST let a singer practice a local song and measure pitch accuracy for each lead note.
<!-- id: SYS-VP-01 -->

## 2. Song practice
<!-- section: SRS-2 | sys: SYS-VP-01 -->

**PR-01.** The system MUST separate a local song into vocals and accompaniment and save both tracks and the pitch analysis locally for repeat practice.
<!-- id: SRS-PR-01 | sdd: SDD-1.1.1, SDD-1.1.7 -->

- Verified by: Reopen a complete song and confirm that neither separation nor analysis repeats.

**PR-02.** The system MUST identify lead notes and preserve the original pitch curve, slides, vibrato and tuning.
<!-- id: SRS-PR-02 | sdd: SDD-1.1.2 -->

- Verified by: Compare a solo glide and a duet with known pitches and mark uncertain intervals for review.

**PR-03.** The singer MUST be able to hear the uncorrected microphone with either the original mix or the accompaniment through headphones.
<!-- id: SRS-PR-03 | sdd: SDD-1.1.3 -->

- Verified by: Switch to accompaniment mid-note and verify uninterrupted playback and identical scores for identical microphone input.

**PR-04.** The system MUST compare live pitch with the original voice at the same song time after compensation for device delay.
<!-- id: SRS-PR-04 | sdd: SDD-1.1.4 -->

- Verified by: Inject a known delay, check alignment at both ends of a song and measure the time to the first pitch result.

**PR-05.** For each note, the system MUST report median signed error, mean absolute error and the percentage of reliable target time within an adjustable tolerance.
<!-- id: SRS-PR-05 | sdd: SDD-1.1.5 -->

- Behavior: The default tolerance is ±25 cents.
- Verified by: Against 440 Hz, check 440 Hz (100%), 880 Hz (+1200 cents, 0%) and half silence after a correct half (50%).

**PR-07.** The system MUST take each audio file from one intake folder into the library and prepare it for practice with no further action.
<!-- id: SRS-PR-07 | sdd: SDD-1.1.6 -->

- Verified by: Put a test clip into the intake folder and confirm a complete library entry with no further action.

**PR-09.** The singer MUST be able to transpose the accompaniment, the guide vocal and the target notes together by semitones at the same tempo.
<!-- id: SRS-PR-09 | sdd: SDD-1.1.9 -->

- Behavior: The range is from 12 semitones down to 12 semitones up. The program saves the transposition with the song, and the scores use the transposed target notes.
- Verified by: Transpose a known tone and confirm the interval in each song signal and in the target notes, the same duration, and the same scores for a singer in the new key.
- Limits: The pitch of a transposed tone is correct to 3 cents, its level to 1.5 dB and its time to 5 ms. The owner judges the sound quality of a transposed song by ear.
