# Pitch Practice

Pitch Practice is a local macOS program that coaches a singer: it shows the notes of a song and measures each sung note.

```sh
swift build
swift test
swift run PitchPractice
```

The program needs macOS 15 or later.

## Songs

Put an audio file into the folder `Pitch Practice/Inbox` in your home folder. The program copies the file into `Pitch Practice/Library`, separates the vocals from the accompaniment, and finds the lead notes. The list in the window shows the state of each song. A song that is ready is not prepared again.

The first separation downloads the separation model (287 MB) one time into `~/Library/Application Support/Pitch Practice/Models`. The repository and the releases do not contain the model.

## Tests with the model

`swift test` downloads nothing. The tests with the real model run only when these variables are set:

| Variable | Value |
| --- | --- |
| `PITCH_MODEL_DIR` | A folder that holds `htdemucs.mlpackage` or `htdemucs.mlmodelc`. The program also uses this folder and then downloads nothing. |
| `PITCH_TEST_AUDIO_DIR` | A folder that holds `clip30.wav` and `duet.mp3` (see `docs/research/models.json`). |
| `PITCH_TEST_DOWNLOAD` | Any value. One test then downloads the model into a temporary folder. |

A push of a `vX.Y.Z` tag builds the app as a download on the GitHub release.
