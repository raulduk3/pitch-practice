# Software Design Description

How the software is built to meet each requirement, item by item, with the code and tests that carry it.

## Document control

| Field               | Value                                                                                                                                |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| Product             | Pitch Practice.                                                                                                                |
| Target version      | Unscheduled.                                                                                                 |
| Scope               | The design of what [SRS.md](SRS.md) requires, and nothing it does not.                                                               |
| Authority           | This document decides how the software is built. Where code and this document disagree, one is wrong; say which, with evidence.      |
| Companion documents | [SRS.md](SRS.md) states what the software must do.                                                                                   |
| Change control      | Only the owner's word changes a sentence. A change edits the exact lines. Git records the change. No decision record is written.     |

## Normative language

This document states no requirement. `MUST` and `MUST NOT` do not occur in it.

## Conventions

- The chapters and the sections follow the parts of the software: its interfaces, its data, its sequences and its operation. They do not copy the sections of the SRS.
- Each item is a `#### SDD-<chapter>.<section>.<n> Title` heading. One item states one technical contract.
- A trace comment follows it: `<!-- id: SDD-x.y.z | implements: SRS-XX-nn | code: path#Symbol | tests: path -->`. Each requirement that it implements also names the item.
- An item names its code and its tests. An item with no code or no test yet cites the task in `docs/tasks/` (or the issue) that carries the work: `gap: #N` in its trace comment.
- The text of an item is lists and tables. One sentence is on one line, and a line has 60 words or less.
- An item states no behavior that no SRS item requires. A new behavior goes to the SRS first.
- The document holds no status and no history.
- Items are numbered in reading order. A cited item is never renumbered; new items are appended.

Example, not part of the specification:

```text
#### SDD-1.1.1 Reject a request without a credential
<!-- id: SDD-1.1.1 | implements: SRS-XX-01 | code: src/http/auth.ts#requireCredential | tests: tests/http/auth.test.ts | gap: #12 -->

- The request handler calls `requireCredential` before routing.
- With no credential, `requireCredential` returns the rejection response.
- It logs the request id one time.

| Case | Status | Body |
| --- | --- | --- |
| No credential | 401 | The name of the missing credential |
```

## 1. Audio and analysis

### 1.1. Signal path

#### SDD-1.1.1 Local audio
<!-- id: SDD-1.1.1 | implements: SRS-PR-01 | gap: #1 -->

- Keep the original mix, both synchronized tracks and the analysis under one local song identifier.

#### SDD-1.1.2 Lead voice
<!-- id: SDD-1.1.2 | implements: SRS-PR-02 | gap: #1 -->

- Store note boundaries and timed samples of frequency, confidence and voice activity.
- Flag ambiguous voices for review and distinguish them from rests.

#### SDD-1.1.3 Headphones
<!-- id: SDD-1.1.3 | implements: SRS-PR-03 | gap: #1 -->

- Use one playback clock and switch only the song signal.
- Route the uncorrected microphone separately and retain the same reference in both modes.

#### SDD-1.1.4 Live comparison
<!-- id: SDD-1.1.4 | implements: SRS-PR-04 | gap: #1 -->

- Subtract measured device delay from capture time before lookup.
- Emit time, note, octave, Hz, signed cents, microphone level and pitch confidence independently of any display.

#### SDD-1.1.5 Note accuracy
<!-- id: SDD-1.1.5 | implements: SRS-PR-05 | gap: #1 -->

- Use twelve-tone equal temperament with A4 at 440 Hz for labels only.
- Compute cents as 1200 × log₂(live Hz / reference Hz) without rounding or octave reduction.
- Zero means exact, positive means sharp and negative means flat.
- Use equal time intervals and compute error statistics only for valid pitch pairs.
- Use ±25 cents until the singer changes the tolerance.
- Divide time within tolerance by reliable target duration, including missed time in the denominator.
- Exclude rests and uncertain targets.
- Return no score for zero target duration and no error statistics without valid pairs.

#### SDD-1.1.6 Future display
<!-- id: SDD-1.1.6 | implements: SRS-PR-06 | gap: #1 -->

- Map time horizontally and pitch vertically with equal spacing per semitone.
- Move notes past a fixed time marker and show all live comparison fields.
