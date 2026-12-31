# Select the separation and pitch models

## Parent

#2

## What to build

Select one vocal separation model and one pitch method for a local macOS program. Start with the models that Pitch Coach uses (https://pitch-coach.pages.dev/, https://github.com/zacharyfmarion/pitch-coach), then compare alternatives that run on Apple silicon. Run each candidate on the Mac build machine with a short clip, a complete song and a duet, from local audio that the owner supplies or original test tones. Copy no code. Treat uncertain reuse rights as unresolved.

The result is one report: `docs/research/models.json`.

## Specification

SRS-PR-01 and SRS-PR-02 with SDD-1.1.1 and SDD-1.1.2. This task changes no item.

## Acceptance criteria

- [x] The report records each candidate, its version, the environment, the inputs and repeatable steps.
- [x] The report gives the measured run time and separation quality of each candidate for a complete song.
- [x] The report compares the measured pitch of known tones and a known glide with their true values.
- [x] The report cites license evidence for the code and the model weights of each candidate.
- [ ] The report recommends one separation model and one pitch method, and the owner accepts them.

## Blocked by

None: can start now.
