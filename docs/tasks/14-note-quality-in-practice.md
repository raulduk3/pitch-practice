# Measure the quality of each note in practice

## Parent

#13

## What to build

During practice, the program shows three values for the note that the singer sings: the length (voiced seconds and the longest run with no break), the strength (mean level in dBFS and its steadiness in dB) and the vibrato (rate in Hz and extent in cents, or none). The values are next to the note, the error, the level and the confidence. After the session, the note table shows the same values for each note, and the takes view shows them for each take, also for takes that were saved before this change. The values come from the stored samples. The pitch score does not change.

## Specification

Add SRS-PR-14 (note quality) with its SDD item.

## Acceptance criteria

- [ ] A synthesized tone of a known length gives that length, and a tone with a break gives the longest run.
- [ ] A tone with a known level gives that level, and a known level change gives the expected steadiness.
- [ ] A tone with a known vibrato rate and extent gives both within a stated tolerance, and a steady tone gives no vibrato.
- [ ] An earlier take file gives the values with no change of the file.
- [ ] The scores of the earlier tests do not change.

## Blocked by

None: can start now.
