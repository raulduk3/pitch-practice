# Add the app icon

## Parent

#13

## What to build

The app gets an icon that shows the note display: a dark background, a blue target note, and a green voice line that settles on the note at a white time marker. The source of the icon is one file in the repository. The bundle script builds the icon file from it and names it in the property list, on the Mac build machine and on the release runner.

## Specification

None.

## Acceptance criteria

- [ ] The built app holds the icon file, and its property list names it.
- [ ] The release build makes the same icon with no added tool.
- [ ] The owner looks at the icon in the Dock and in the Finder.

## Blocked by

None: can start now.
