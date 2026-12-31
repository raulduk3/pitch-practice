# Show the note quality in the range check and keep the range history

## Parent

#13

## What to build

In the range check, the program shows the length, the strength and the vibrato of the note that the singer holds, with the same measurement as in practice. The result of the check keeps these values for the lowest and the highest note. Each check is added to a history with its date, and the latest entry is the range that the key suggestion uses. The program still reads a range file from before this change.

## Specification

SRS-PR-14: the range check in a `Behavior` line. SRS-PR-13: the range history in a `Behavior` line, with its SDD item.

## Acceptance criteria

- [ ] A held synthesized tone in the range check gives its length, strength and vibrato.
- [ ] Two checks give two entries in the history, and the key suggestion uses the latest.
- [ ] A range file from before this change is still read.

## Blocked by

#14
