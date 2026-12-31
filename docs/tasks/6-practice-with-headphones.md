# Practice a song with headphones

## Parent

#2

## What to build

The singer selects a song and starts practice. The program plays the accompaniment or the original mix, plays the uncorrected microphone in the headphones, and compares live pitch with the original voice at the same song time after compensation for device delay. After the song, it shows the score of each note as a list.

## Specification

SRS-PR-03, SRS-PR-04, SDD-1.1.3 and SDD-1.1.4: add code and tests, and remove the gaps.

## Acceptance criteria

- [x] A switch to accompaniment in the middle of a note does not interrupt playback.
- [x] Identical microphone input gives identical scores in both playback modes.
- [x] With an injected known delay, the comparison stays aligned at both ends of a song.
- [ ] The owner hears the accompaniment and the microphone in headphones on the Mac.

## Blocked by

#4, #5
