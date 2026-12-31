# Singing coach for macOS

## Problem

The repository has a specification of five requirements and no code. The singer has no tool that takes a song file, shows the notes of the lead voice, and measures each sung note against the original in a key that fits the voice.

## Solution

Pitch Practice becomes a local macOS program that coaches a singer and helps the singer learn songs for covers. The singer puts an audio file into one folder, and the program makes the song ready with no further action. The singer then practices with headphones: the program plays the accompaniment, shows the target notes and the live voice, and gives a score for each note. The singer can lower the key, lower the tempo, repeat a section, and hear and compare takes.

## User stories

1. As a singer, I want to put a song file into one folder, so that the song is in my library with no manual steps.
2. As a singer, I want the program to separate the vocals and find the lead notes automatically, so that each song is ready for practice.
3. As a singer, I want to hear the accompaniment and my own voice in headphones, so that I can sing with the music.
4. As a singer, I want to see the target notes, the original pitch curve and my live voice together, so that I can see where I am sharp or flat.
5. As a singer, I want a score for each note, so that I know which notes need work.
6. As a singer, I want to move a song down or up by semitones with no change of tempo, so that all the notes fit my range.
7. As a singer, I want to lower the tempo with no change of pitch, so that I can learn a hard passage.
8. As a singer, I want to repeat a marked section, so that I can train one phrase.
9. As a singer, I want to save each take and compare takes, so that I can hear and measure my progress.
10. As a singer, I want the program to measure my range and suggest a key for each song, so that I do not find the key by trial.

## Choices

- The product is a professional coach tool. It has no game language, no points and no streaks.
- The program is local and runs on macOS, for the best audio capture.
- The Mac build machine builds and runs the program. The source work is on a Linux machine.
- The language is Swift, built with the Swift package manager and no Xcode project. The Mac build machine has Swift from the Command Line Tools and no Xcode.
- A core module with no Apple framework holds the note model, the cents calculation, the scores, the library model and the range logic. A macOS module holds audio capture, playback, separation, analysis and the display.
- `scripts/check-local` runs the core tests where Swift is present. One command builds and tests the full program on the Mac build machine through SSH.
- The library has one intake folder in the home folder of the user. The program takes each audio file from it into its own library, then does the separation and the analysis automatically. The program downloads no song. It gets the separation model one time on first use and verifies its checksum. The model weights are not in the repository or in a release.
- Transposition moves the accompaniment, the guide vocal and the target notes together by the same number of semitones. The tempo stays the same.
- A song is one library entry: the original mix, the vocal track, the accompaniment track, the lead notes with their pitch curve, and the takes.
- Pitch Coach is a browser product, so the program cannot use it directly. Task #1 selects the separation model and the pitch method.

## Specification

- The scope line of the SRS changes: the display is in scope, the platform is macOS, and lyrics and downloads are out of scope.
- SRS-PR-01 to SRS-PR-05 keep their sentences. Each gets its code and tests.
- New items: SRS-PR-07 (intake folder), SRS-PR-08 (note display), SRS-PR-09 (transposition), SRS-PR-10 (slow practice), SRS-PR-11 (section loop), SRS-PR-12 (takes) and SRS-PR-13 (range check), each with its SDD item. The number PR-06 stays unused.

## Tests

- Core tests with known tones: the cases of SRS-PR-05, a transposed target, and a range from known input.
- Library tests with a short original test clip: one file in the intake folder gives one complete entry, and a second start repeats no separation.
- Audio tests on the Mac build machine: an injected delay, a switch of the song signal in the middle of a note, and a shift of a known tone by a known interval at the same duration.
- The owner reviews the display and the sound in headphones on the Mac.

## Out of scope

- Lyrics.
- Downloads of songs.
- Game elements.
- Windows, Linux and browser versions of the program.
- Pitch correction of the voice of the singer.
