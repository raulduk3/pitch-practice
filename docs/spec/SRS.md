# Software Requirements Specification

This is a requirements specification. It holds no design and no decision.

## Document control

| Field               | Value                                                                                                                                |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| Product             | Pitch Practice.                                                                                                                |
| Target version      | Unscheduled.                                                                                                 |
| Scope               | Local vocal practice and note accuracy. The display is future scope.                                                                                       |
| Authority           | This document decides what the software does. Where code and this document disagree, one is wrong; say which, with evidence.         |
| Companion documents | [SDD.md](SDD.md) states how each requirement is met.                                                                                 |
| Change control      | Only the owner's word changes a sentence. A change edits the exact lines. Git records the change. No decision record is written.     |

## Normative language

- `MUST` states a requirement.
- `MUST NOT` states a prohibition.
- Only the capitals make a requirement, and they occur only in a requirement sentence. A proposal that is not decided does not appear here. It is a question for the owner, or a task for the person who answers it.

## Conventions

- The first chapter holds the system requirements: what the whole system is and does. Each is a `**XX-nn.**` line with the comment `<!-- id: SYS-XX-nn -->`.
- Each other section names one system requirement as its owner, in a comment below its heading: `<!-- section: SRS-2 | sys: SYS-XX-nn -->`.
- Each requirement is one sentence on a `**XX-nn.**` line: a two-letter area code and a two-digit number. The sentence has `MUST` or `MUST NOT` one time, and it has 25 words or less.
- A trace comment follows it: `<!-- id: SRS-XX-nn | sdd: SDD-x.y.z -->`. The SDD item that it names also names the requirement.
- Bullets follow the trace comment. Use only these parts: `Actor`, `Behavior`, `Observable`, `On failure`, `Verified by` and `Limits`. `Verified by` is necessary.
- A requirement names no file, no function and no table. Those names belong to the SDD.
- The document holds no status. An item with a known gap cites the task in `docs/tasks/` (or the issue) that carries the work: `gap: #N` in its trace comment.

Example, not part of the specification:

```text
**XX-01.** When a request carries no credential, the service MUST reject the request.
<!-- id: SRS-XX-01 | sdd: SDD-1.1.1 | gap: #12 -->

- Actor: a client that sends a request.
- Behavior: the service rejects the request before any work is done.
- Observable: the response status is 401 and the body names the missing credential.
- On failure: the rejection is logged once with the request id.
- Verified by: a test that sends a request with no credential and checks the response.
- Limits: the rejection is returned within 100 ms.
```

## 1. System requirements

**VP-01.** The system MUST let a singer practice a local song and measure pitch accuracy for each lead note.
<!-- id: SYS-VP-01 -->

## 2. Song practice
<!-- section: SRS-2 | sys: SYS-VP-01 -->

**PR-01.** The system MUST separate a local song into vocals and accompaniment and save both tracks and the pitch analysis locally for repeat practice.
<!-- id: SRS-PR-01 | sdd: SDD-1.1.1 | gap: #1 -->

- Verified by: Reopen a complete song and confirm that neither separation nor analysis repeats.

**PR-02.** The system MUST identify lead notes and preserve the original pitch curve, slides, vibrato and tuning.
<!-- id: SRS-PR-02 | sdd: SDD-1.1.2 | gap: #1 -->

- Verified by: Compare a solo glide and a duet with known pitches and mark uncertain intervals for review.

**PR-03.** The singer MUST be able to hear the uncorrected microphone with either the original mix or the accompaniment through headphones.
<!-- id: SRS-PR-03 | sdd: SDD-1.1.3 | gap: #1 -->

- Verified by: Switch to accompaniment mid-note and verify uninterrupted playback and identical scores for identical microphone input.

**PR-04.** The system MUST compare live pitch with the original voice at the same song time after compensation for device delay.
<!-- id: SRS-PR-04 | sdd: SDD-1.1.4 | gap: #1 -->

- Verified by: Inject a known delay, check alignment at both ends of a song and measure the time to the first pitch result.

**PR-05.** For each note, the system MUST report median signed error, mean absolute error and the percentage of reliable target time within an adjustable tolerance.
<!-- id: SRS-PR-05 | sdd: SDD-1.1.5 | gap: #1 -->

- Behavior: The default tolerance is ±25 cents.

- Verified by: Against 440 Hz, check 440 Hz (100%), 880 Hz (+1200 cents, 0%) and half silence after a correct half (50%).

**PR-06.** The future display MUST show target notes, the original pitch curve and the live voice together with pitch, error, level and confidence.
<!-- id: SRS-PR-06 | sdd: SDD-1.1.6 | gap: #1 -->

- Verified by: Check that a known sharp input appears above the reference at the same time marker.
