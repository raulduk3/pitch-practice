# Take songs from the intake folder into the library

## Parent

#2

## What to build

The program watches one intake folder in the home folder of the user. For each audio file there, it makes a library entry, separates vocals and accompaniment, finds the lead notes with their pitch curve, and saves all of it. The program shows the library with the state of each song. A song that is complete is never separated or analyzed again.

## Specification

Add SRS-PR-07 (intake folder) with its SDD item. SRS-PR-01, SRS-PR-02, SDD-1.1.1 and SDD-1.1.2: add code and tests, and remove the gaps.

## Acceptance criteria

- [ ] A test clip in the intake folder becomes a complete library entry with no further action.
- [ ] A second start of the program repeats no separation and no analysis.
- [ ] A solo glide and a duet with known pitches give the known notes, and uncertain intervals are marked.

## Blocked by

#1, #3
