# Build an empty program on the Mac build machine

## Parent

#2

## What to build

Make the Swift package with the core module and the macOS module. One command, started on the Linux machine, copies the tree to the Mac build machine, builds the program there and runs all tests. The program opens one empty window. `scripts/check-local` runs the core tests where Swift is present and says so where it is absent. `README.md` gives the build and run commands.

## Specification

The scope line of the SRS: the platform is macOS and the display is in scope. No requirement changes.

## Acceptance criteria

- [ ] The build command exits 0 and the tests pass on the Mac build machine.
- [ ] The program opens a window on the Mac.
- [ ] `scripts/check` passes on the Linux machine.

## Blocked by

None: can start now.
