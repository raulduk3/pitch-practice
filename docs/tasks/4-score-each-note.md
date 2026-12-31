# Score each note

## Parent

#2

## What to build

For each lead note, calculate the median signed error, the mean absolute error and the percentage of reliable target time within the tolerance, from timed samples of live pitch and reference pitch. The default tolerance is ±25 cents and the singer can change it.

## Specification

SRS-PR-05 and SDD-1.1.5: add code and tests, and remove the gap.

## Acceptance criteria

- [x] Against 440 Hz, a 440 Hz input scores 100%.
- [x] Against 440 Hz, an 880 Hz input reports +1200 cents and scores 0%.
- [x] A correct half followed by silence scores 50%.
- [x] A note with zero target duration returns no score.

## Blocked by

#3
