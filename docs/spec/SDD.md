# Software Design Description

How Pitch Practice meets each requirement, item by item, with the code and tests that carry it.

## Document control

| Field | Value |
| --- | --- |
| Product | Pitch Practice. |
| Scope | The design of what [SRS.md](SRS.md) requires, and nothing it does not. |
| Authority | This document decides how the software is built. Where code and this document disagree, one is wrong; say which, with evidence. |
| Companion documents | [SRS.md](SRS.md) states what the software must do. |
| Change control | Only the owner's word changes a sentence. A change edits the exact lines. Git records the change. |

## Conventions

- This document states no requirement. A new behavior goes to the SRS first.
- Each item is a `#### SDD-<chapter>.<section>.<n> Title` heading that states one technical contract.
- A trace comment follows it: `<!-- id: SDD-x.y.z | implements: SRS-XX-nn | code: path#Symbol | tests: path -->`.
- `gap: #N` in a trace comment cites the task in `docs/tasks/` that carries the absent code or tests.
- A cited item is never renumbered. New items are appended.

## 1. Audio and analysis

### 1.1. Signal path

#### SDD-1.1.1 Local audio
<!-- id: SDD-1.1.1 | implements: SRS-PR-01 | gap: #1 -->

- Keep the original mix, both synchronized tracks and the analysis under one local song identifier.

#### SDD-1.1.2 Lead voice
<!-- id: SDD-1.1.2 | implements: SRS-PR-02 | code: Sources/PitchCore/LeadNotes.swift#LeadNotes | tests: Tests/PitchCoreTests/LeadNotesTests.swift -->

- Store note boundaries and timed samples of frequency, confidence and voice activity.
- Flag ambiguous voices for review and distinguish them from rests.
- Detect pitch with YIN: a window of 2048 samples, an interval of 10 ms, 65 Hz to 1100 Hz.
- Give each sample the time at the middle of the samples that its lag compares.
- Keep a glide and a vibrato in one note. Start a new note at a rest or at a step of more than 60 cents.
- Move a run of 80 ms or less at an octave from its longer neighbors to their octave.
- Mark a note uncertain when octave jumps repeat in 1 s or when the note is shorter than 50 ms.
- Make an uncertain note where sound has a confidence from 0.5 to the voiced limit of 0.75.

#### SDD-1.1.3 Headphones
<!-- id: SDD-1.1.3 | implements: SRS-PR-03 | gap: #1 -->

- Use one playback clock and switch only the song signal.
- Route the uncorrected microphone separately and retain the same reference in both modes.

#### SDD-1.1.4 Live comparison
<!-- id: SDD-1.1.4 | implements: SRS-PR-04 | gap: #1 -->

- Subtract measured device delay from capture time before lookup.
- Emit time, note, octave, Hz, signed cents, microphone level and pitch confidence independently of any display.

#### SDD-1.1.5 Note accuracy
<!-- id: SDD-1.1.5 | implements: SRS-PR-05 | code: Sources/PitchCore/NoteScorer.swift#NoteScorer | tests: Tests/PitchCoreTests/NoteScorerTests.swift -->

- Use twelve-tone equal temperament with A4 at 440 Hz for labels only.
- Compute cents as 1200 × log₂(live Hz / reference Hz) without rounding or octave reduction.
- Zero means exact, positive means sharp and negative means flat.
- Use equal time intervals and compute error statistics only for valid pitch pairs.
- Divide time within tolerance by reliable target duration, including missed time in the denominator.
- Exclude rests and uncertain targets.
- Return no score for zero target duration and no error statistics without valid pairs.
