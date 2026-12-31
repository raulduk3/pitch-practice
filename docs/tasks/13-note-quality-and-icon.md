# Note quality and an app icon

## Problem

The program scores only the pitch of a note. It does not tell the singer how long the note was held, how strong and steady it was, or if it had vibrato. The app has no icon.

## Solution

While the singer sings a note, in practice and in the range check, the program shows its length, its strength and its vibrato as plain values next to the note, the error, the level and the confidence. After a session, the note table and the takes view show the same values for each note. The pitch score does not change. The app gets an icon.

## User stories

1. As a singer, I want to see how long I held a note, so that I can train sustained notes.
2. As a singer, I want to see the level of a note and how steady it was, so that I can train an even voice.
3. As a singer, I want to see the rate and the extent of my vibrato, so that I can control it.
4. As a singer, I want the same values for each note after a session and in my earlier takes, so that I can compare them.
5. As a singer, I want the same values in the range check, so that I know the quality of the notes at the ends of my range.
6. As a singer, I want each range check kept with its date, so that I can see my range change.
7. As a singer, I want an icon for the app, so that I can find it in the Dock.

## Choices

- Strength is the mean level of the note in dBFS, with its steadiness. Steadiness is the spread of the level through the note, in dB.
- Length is the voiced time of the note in seconds, with the longest run that has no break.
- Vibrato is its rate in Hz and its extent in cents. The program reports no vibrato when the note is too short or the pitch has no regular cycle of about 4 to 8 for each second.
- The values are information only. They do not change the pitch score.
- The values are in the readout and in the tables. The note display does not change.
- All values come from the samples that a take already stores (pitch and level for each 10 ms). No new file is added, and earlier takes get the values too.
- Each range check is added to a history with its date. The existing range file is still read. No new view shows the history.
- The icon shows the note display: a dark background, a blue target note, and a green voice line that settles on the note at a white time marker.

## Specification

- New: SRS-PR-14 (note quality) with its SDD item.
- Changed: SRS-PR-13 gets the range history in a `Behavior` line, and its SDD item changes with it.

## Tests

- Core tests with synthesized input: a tone of known length, a tone with a break, a tone with a known level and a known level change, a tone with a known vibrato rate and extent, a steady tone with no vibrato, and a short note.
- An earlier take file gives the values with no change of the file.
- The range history: two checks give two entries, and an earlier range file is still read.
- The bundle holds the icon file, and its property list names it.

## Out of scope

- A measure of the tone of the voice.
- A view of progress through time.
- Marks on the note display.
- Any change of the pitch score.
