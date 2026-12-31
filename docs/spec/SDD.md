# Software Design Description

How Pitch Practice meets each requirement, item by item, with the code and tests that carry it.

## Document control

| Field | Value |
| --- | --- |
| Product | Pitch Practice. |
| Scope | The design of what [SRS.md](SRS.md) requires, and nothing it does not. |
| Authority | This document decides how the software is built. Where code and this document disagree, one is wrong; say which, with evidence. |
| Companion documents | [SRS.md](SRS.md) states what the software must do. |
| Change control | Only the owner's word changes a sentence. A change edits the exact lines. Git records the change. |

## Conventions

- This document states no requirement. A new behavior goes to the SRS first.
- Each item is a `#### SDD-<chapter>.<section>.<n> Title` heading that states one technical contract.
- A trace comment follows it: `<!-- id: SDD-x.y.z | implements: SRS-XX-nn | code: path#Symbol | tests: path -->`.
- `gap: #N` in a trace comment cites the issue that carries the absent code or tests.
- A cited item is never renumbered. New items are appended.

## 1. Audio and analysis

### 1.1. Signal path

#### SDD-1.1.1 Local audio
<!-- id: SDD-1.1.1 | implements: SRS-PR-01 | code: Sources/PitchAudio/ImportPipeline.swift#ImportPipeline | tests: Tests/PitchAudioTests/ImportPipelineTests.swift -->

- Keep the original mix, both synchronized tracks and the analysis under one local song identifier.
- Separate with the HTDemucs Core ML model on the CPU, in segments of 343980 samples with an overlap of 25 %.
- Save the state of the song before each stage. A start does only the stages that are not complete.
- At its peak, the separation holds 44 bytes for each frame of the song: the mix, four sums, the weights and four result rows.
- A song of 15 minutes needs 1.75 GB, and the model needs 0.75 GB. That is the maximum for a Mac with 8 GB of memory.
- Read the duration from the header of the file. Refuse a longer song before the decode.

#### SDD-1.1.2 Lead voice
<!-- id: SDD-1.1.2 | implements: SRS-PR-02 | code: Sources/PitchCore/LeadNotes.swift#LeadNotes | tests: Tests/PitchCoreTests/LeadNotesTests.swift -->

- Store note boundaries and timed samples of frequency, confidence and voice activity.
- Flag ambiguous voices for review and distinguish them from rests.
- Detect pitch with YIN: a window of 2048 samples, an interval of 10 ms, 65 Hz to 1100 Hz.
- Give each sample the time at the middle of the samples that its lag compares.
- Keep a glide and a vibrato in one note. Start a new note at a rest or at a step of more than 60 cents.
- Move a run of 80 ms or less at an octave from its longer neighbors to their octave.
- Mark a note uncertain when octave jumps repeat in 1 s or when the note is shorter than 50 ms.
- Make an uncertain note where sound has a confidence from 0.5 to the voiced limit of 0.75.

#### SDD-1.1.3 Headphones
<!-- id: SDD-1.1.3 | implements: SRS-PR-03 | code: Sources/PitchAudio/PracticeEngine.swift#PracticeEngine, Sources/PitchPractice/ControlBar.swift#ControlBar | tests: Tests/PitchPracticeTests/ControlBarTests.swift, Tests/PitchAudioTests/PracticeEngineTests.swift, Tests/PitchAudioTests/TempoEngineTests.swift, Tests/PitchAudioTests/DeviceChangeTests.swift, Tests/PitchPracticeTests/PracticeModelTests.swift -->

- Load the vocal track and the accompaniment of the song. Practice does not load the original file.
- The song signal is the sum of the two tracks, each multiplied by its gain. A voice that is off has a gain of 0.
- Read both tracks at one frame position. That position is the song time.
- Give both tracks to the same time-pitch unit as one signal, so that the key and the tempo keep them aligned.
- Move a gain to its new value with a ramp. A change over the full range takes 10 ms.
- Give each gain to the render thread as an atomic value. The render call takes no lock and makes no allocation.
- Route the uncorrected microphone separately, with a level control and an off switch.
- Give each voice one large button in the control bar (SDD-1.1.11) that sets it to on or off, with its volume below it. The music has a volume only.
- Show the state of a voice with the icon and with a word, "On" with the volume or "Off", so that it does not depend on color.
- Use one playback clock and one reference. The levels change neither of them.
- Open the microphone, and ask for its permission, only when the singer starts practice.
- The system stops the audio engine when a device connects or disconnects. Observe that notification of each engine.
- At the notification, end the practice session, the playback of a take or the range check, and show a text. Start nothing again automatically.

#### SDD-1.1.4 Live comparison
<!-- id: SDD-1.1.4 | implements: SRS-PR-04 | code: Sources/PitchCore/PracticeSession.swift#PracticeSession | tests: Tests/PitchCoreTests/PracticeSessionTests.swift, Tests/PitchAudioTests/PracticeEngineTests.swift, Tests/PitchPracticeTests/SongMoveModelTests.swift -->

- Subtract measured device delay from capture time before lookup.
- In a pause, keep the voice of the time before the pause that still arrives. It is late by the device delay, and the runs of the song stream give its song time.
- Emit time, note, octave, Hz, signed cents, microphone level and pitch confidence independently of any display.
- The device delay is the input latency and the output latency that the system reports, plus one offset that the singer sets.
- Give each piece of the microphone signal its song time from the playback clock.
- Put the live pitch on the time of each reference sample: interpolate between the two adjacent live values.
- Give one live value at most to each interval of the reference, and join no values across a pause or a jump of the song time.
- Give the first pitch result after 100 ms or less of microphone signal.
- Measure and report the calculation time of the first result. It depends on the load of the machine, so no test asserts it.
- Keep the emitted samples as the result of the session, and score each note from them.

#### SDD-1.1.5 Note accuracy
<!-- id: SDD-1.1.5 | implements: SRS-PR-05 | code: Sources/PitchCore/NoteScorer.swift#NoteScorer, Sources/PitchCore/NoteTries.swift#NoteTries, Sources/PitchPractice/PracticeModel.swift#PracticeModel, Sources/PitchPractice/SettingsPanel.swift#SettingsPanel | tests: Tests/PitchPracticeTests/ControlBarTests.swift, Tests/PitchCoreTests/NoteScorerTests.swift, Tests/PitchCoreTests/NoteTriesTests.swift, Tests/PitchPracticeTests/TakesTests.swift -->

- Use twelve-tone equal temperament with A4 at 440 Hz for labels only.
- Compute cents as 1200 × log₂(live Hz / reference Hz) without rounding or octave reduction.
- Zero means exact, positive means sharp and negative means flat.
- Use equal time intervals and compute error statistics only for valid pitch pairs.
- Divide time within tolerance by reliable target duration, including missed time in the denominator.
- Exclude rests and uncertain targets.
- Return no score for zero target duration and no error statistics without valid pairs.
- Cut the samples of a session into plays: a new play starts where the song time goes back by more than 50 ms. A pause or a move forward starts none.
- A try is the part of one play that is in the note. It has a voice when 10 % of the slots of the note or more have a pitch.
- A try is full when 20 % of the slots or less are absent, or three slots or less in a short note.
- Score the last full try with a voice. With none, score the last try with a voice, and then the last try. Do not mix the samples of two tries.
- Use the same try for the score, for the quality of the note (SDD-1.1.14) and for the voice curve of a take (SDD-1.1.12). For a pass, use only the samples of the pass.
- The settings of the practice view hold one tolerance control with steps of 5 cents. The note display uses the same value for the height of each target bar.
- Keep one tolerance for one session. A change during practice ends the session and starts a new session at the same song time.
- Show the note table only in the state after the stop. In a pause the session is not at its end, so the note display keeps the height.

#### SDD-1.1.6 Intake folder
<!-- id: SDD-1.1.6 | implements: SRS-PR-07 | code: Sources/PitchAudio/IntakeWatcher.swift#IntakeWatcher | tests: Tests/PitchAudioTests/ImportPipelineTests.swift -->

- The intake folder is `Pitch Practice/Inbox` in the home folder. The library is `Pitch Practice/Library`, with one folder for each song.
- Look at the intake folder at an interval of 2 s. Take a file only when two looks give the same size.
- Use the SHA-256 of the file content as the song identifier, so that the same file gives one entry.
- Copy the file into the library. Do not change the intake folder.
- Report each file whose copy fails as an event with the name of the file and the reason. Such a file has no song, so each later run takes it again.
- Show the title, the duration and the state of each song, with the progress of the separation.

#### SDD-1.1.7 Model store
<!-- id: SDD-1.1.7 | implements: SRS-PR-01 | code: Sources/PitchAudio/ModelStore.swift#ModelStore | tests: Tests/PitchAudioTests/ModelStoreTests.swift -->

- Download the separation model one time, at the first separation, into the application support folder of the program.
- Compare the SHA-256 of the download with the known value. Delete a file that differs.
- Keep the model weights out of the repository and out of each release.
- When `PITCH_MODEL_DIR` names a folder, use the model in that folder and download nothing.
- Show the state of the download, and show a clear text when it fails.

#### SDD-1.1.8 Note display
<!-- id: SDD-1.1.8 | implements: SRS-PR-08 | code: Sources/PitchCore/NoteDisplay.swift#NoteDisplay, Sources/PitchCore/Phrase.swift#Phrase, Sources/PitchPractice/NoteDisplayArea.swift#NoteDisplayArea | tests: Tests/PitchCoreTests/NoteDisplayTests.swift, Tests/PitchCoreTests/PhraseTests.swift, Tests/PitchPracticeTests/NoteDisplayImageTests.swift -->

- Compute the geometry in the core module with no display framework. The display module only draws it.
- Show 8 s of song time. Put the time marker at 30 % of the width. A later time is to the right of the marker.
- Use the song time that the singer hears: the place in the song stream at the time of the audio clock minus the output latency. In a pause, use the place at which the song continues.
- Map pitch to height on a semitone scale. A higher pitch is higher in the display.
- Fit the pitch range to the notes near the visible time, with a margin of 2 semitones and a span of 12 semitones or more.
- Fix the pitch range at each 2 s of song time and move it without a jump between these times.
- Join the saved notes into phrases in the core module. A note after a gap at the phrase limit or longer starts a new phrase. The limit is one value of the display rules.
- Measure the gap from the end of the last sound. An uncertain note that is not shown is sound.
- Add a note to the bar before it when both are certain or both are uncertain, the time between them is below the phrase limit and the pitches agree to 60 cents.
- Compare the note with the pitch of the full bar, so that a slow drift through small pieces is not one bar. This pitch is the mean of the pieces on the semitone scale, with their lengths as weights.
- Keep in each bar the positions of its pieces in the analysis. The scores and the length, strength and vibrato values use the pieces.
- Compute the phrases one time for each analysis and again after a transposition, not at each frame.
- Show a straight line from each bar to the next bar of its phrase. The line is wide and has the color of the bars, and the curve is thin. The line to or from an uncertain note is thin and broken.
- Show each target note as a bar. The height of the bar is the tolerance on each side of the note.
- Show the original pitch curve as a line. Break the line at a rest and at a step of more than 3 semitones.
- Show the live voice as a thicker line and as a point at the time marker.
- State the side of the voice with color and with a second sign: the position against the bar, and the live cue (SDD-1.1.16) or the error.
- The error is a number with its sign, a shape and a word. Show it only where the content has no live help, which is the takes view.
- Show an uncertain note as a bar with a broken outline and its curve as a thin line. Do not show an uncertain note shorter than 0.25 s or its curve.
- Draw only the notes and the samples of the visible time at each frame of the display.
- Use fixed colors for the light and the dark appearance.

#### SDD-1.1.9 Transposition
<!-- id: SDD-1.1.9 | implements: SRS-PR-09 | code: Sources/PitchAudio/PracticeEngine.swift#PracticeEngine | tests: Tests/PitchAudioTests/TranspositionEngineTests.swift, Tests/PitchCoreTests/TranspositionTests.swift -->

- Move the song signal with one time-pitch unit between the song mixer and the main mixer. The microphone route does not pass the unit.
- At zero semitones and full tempo, connect the song mixer to the main mixer with no unit, so that the samples of the song do not change.
- Multiply each frequency of the analysis by 2 to the power of (semitones / 12). Do not change a time.
- Keep one transposition for one session. A change during practice ends the session and starts a new session at the same song time.
- Count the frames of the output with a node that is not behind the unit. The song time is the frame of the song that the output sounds.
- The unit takes frames before the output sounds them. Keep the last 64 runs of the song stream to find the frame that sounds, because each move in the song opens a run.
- Add the latency that the unit reports to the output latency of the device delay.
- Save the transposition in the file of the song.

#### SDD-1.1.10 Slow practice
<!-- id: SDD-1.1.10 | implements: SRS-PR-10 | code: Sources/PitchAudio/PracticeEngine.swift#PracticeEngine | tests: Tests/PitchAudioTests/TempoEngineTests.swift, Tests/PitchCoreTests/TempoTests.swift -->

- Set the rate of the time-pitch unit of the transposition. At 100 % and zero semitones the song does not pass the unit.
- Keep the transient preservation of the unit on, which is its default. It keeps an attack sharp and starts a sound of more than one tone early.
- The unit has rate steps of 1/512. Use the step nearest to the tempo for the unit and for the song time.
- The song time is the count of output frames multiplied by the rate, from the start of the engine.
- Give each pitch value of the microphone its song time: multiply its time in the microphone signal by the rate.
- Multiply the device delay by the rate before the subtraction from the song time.
- Multiply the output latency by the rate for the time marker of the note display.
- End the session when the output sounded the last frame of the song and the voice of that frame arrived.
- Keep one tempo for one session. A change during practice ends the session and starts a new session at the same song time.
- The tempo is a setting of the practice view. The result of a session holds its transposition and its tempo.

#### SDD-1.1.11 Section loop
<!-- id: SDD-1.1.11 | implements: SRS-PR-11 | code: Sources/PitchCore/SongSection.swift#SongSection, Sources/PitchAudio/SongRenderer.swift#SongRenderer, Sources/PitchPractice/SectionLoopModel.swift#SectionLoopModel, Sources/PitchPractice/ControlBar.swift#ControlBar, Sources/PitchPractice/SettingsPanel.swift#SettingsPanel | tests: Tests/PitchPracticeTests/ControlBarTests.swift, Tests/PitchCoreTests/SongSectionTests.swift, Tests/PitchAudioTests/SectionLoopTests.swift, Tests/PitchPracticeTests/SectionLoopModelTests.swift -->

- A section has a start and an end in song time. Refuse a section that is shorter than 1 s or outside the song.
- Wrap in the render call of the song signal: the frame after the last frame of the section is its first frame.
- Go to the start of the section when the singer starts the repeat. A session with a repeat starts at the current place when it is in the section. After the stop of the repeat, do not wrap at the end of the section.
- Open a new run of the song stream at each wrap. Each run holds the number of its pass.
- Detect the pitch of the microphone on the time of the song stream, which has no jump at a wrap.
- Subtract the device delay from the stream time of each pitch value. Then find the song time and the pass in the runs.
- A move in the section opens a run with the number of the same pass.
- A voice that arrives after a wrap belongs to the pass before the wrap. The runs give its song time. With the minimum length, it arrives before the pass after the wrap ends.
- Keep the number of the pass in each comparison sample, because one song time has one sample for each pass.
- Score each pass from its own samples. Cut each note to the section, and score the part that is in the section.
- A note played in a pass when the pass has a comparison sample in its time, as in the summary of a take (SDD-1.1.12). Give a note that did not play no score.
- A pass is complete when its samples fill the section from its start to its end with no gap of more than 0.1 s. A start and a pause can lose less than this.
- A take keeps the scores of its passes as the program saved them.
- Keep the passes in the result of the session.
- The summary of a pass is the mean of the note scores. Each note counts with its duration.
- Set each mark at the song time that the singer hears. In the settings, move a mark in steps of 0.1 s.
- Round each mark to 10 ms. A mark that is then after the end of the song is at the end of the song.
- Show the reason why two marks make no section in the bar, above the buttons of the section, and in the settings.
- Show the section on the note display as a band with a line at each mark. Show the voice of the pass in progress only, from the last move back.
- Compute the summaries and the note quality of the passes at the end of the session. During the session, the view has no pass.
- After the stop, show one line for each pass with its summary, and the notes of the selected pass.
- Put the controls that the singer uses during the song in one bar below the song bar. The bar has a fixed height and does not scroll.
- The first row of the bar holds play, stop, the target tone, the song time, the two voices and the music. The second row holds the tempo, the key, the section and the settings.
- Play is the largest control. The bar is complete at the minimum window of 640 × 560 points, also with the longest texts. This is so in the control style of macOS 26 and in the style before it.
- Change the tempo and the key with a minus button and a plus button. A click on the value goes back to 100 % or to the original key.
- Put the tolerance, the delay correction and the exact section times in a popover that the settings button opens.
- Give the note display the height that stays. Its minimum is 180 points.
- After the stop, a table of scores takes from 72 to 220 points of the height of the note display. Only the table scrolls.
- Give each control a name for VoiceOver and a help text. Use the controls of the system, so that each one takes the keyboard focus.

#### SDD-1.1.12 Takes
<!-- id: SDD-1.1.12 | implements: SRS-PR-12 | code: Sources/PitchCore/Take.swift#Take, Sources/PitchAudio/TakeRecorder.swift#TakeRecorder, Sources/PitchAudio/TakePlayer.swift#TakePlayer, Sources/PitchPractice/TakesModel.swift#TakesModel | tests: Tests/PitchCoreTests/TakeTests.swift, Tests/PitchAudioTests/TakeAudioTests.swift, Tests/PitchPracticeTests/TakesTests.swift -->

- Keep each take in `takes/<take identifier>/` below the folder of its song. The identifier starts with the date, so the names sort by time.
- `take.json` holds the date, the transposition, the tempo, the tolerance, the device delay, the scores, the comparison samples and the passes of a section.
- Only the date is a necessary field. Give each absent field a value, so that a later version reads an earlier file.
- Read the fields of a list of takes without the samples and the scores.
- A folder with no `take.json` is not a take. Remove such a folder at the start of the next session of the song.
- Write the microphone signal of the session to `voice.wav`: mono, 16 bit, at the rate of the device.
- Give each piece of the microphone signal to a queue that writes the file. The microphone thread does not wait for the disk.
- Do not write a piece that arrives after the end of the session. The complete voice file stays.
- Keep the timeline of the session in the take: each run of the song stream, the time of the first voice sample and the latency of the time-pitch unit.
- For the playback of a take, play the accompaniment along the timeline through a time-pitch unit with the settings of the take.
- In that playback, give the start, each move and each pause of the timeline the fades of the session (SDD-1.1.15). The repeat of the section of the take has no fade.
- The voice file is real time. Start it earlier than the song by the device delay minus the latency of the unit.
- The summary of a take counts each note that has a comparison sample in its time. Each note counts with its duration.
- The summary holds the mean absolute error, the mean signed error and the percentage in tolerance. A note with no voice counts as 0 % in tolerance.
- Put two takes in the sequence of their dates. Show one row for each note with its score in both takes and the change.
- Show the two voice curves, each with the last try of each note, over the target notes in the key of the first take. Move the voice of the second take by the difference of the keys.
- Ask for a confirmation before the delete of a take. The delete removes the folder of the take.

#### SDD-1.1.13 Range check
<!-- id: SDD-1.1.13 | implements: SRS-PR-13 | code: Sources/PitchCore/RangeCheck.swift#RangeCheck, Sources/PitchCore/KeySuggestion.swift#KeySuggestion, Sources/PitchCore/VocalRange.swift#VocalRange, Sources/PitchAudio/LivePitchSource.swift#LivePitchSource, Sources/PitchPractice/RangeCheckModel.swift#RangeCheckModel, Sources/PitchPractice/KeyAdvice.swift#KeyAdvice | tests: Tests/PitchCoreTests/RangeCheckTests.swift, Tests/PitchCoreTests/KeySuggestionTests.swift, Tests/PitchAudioTests/LivePitchSourceTests.swift, Tests/PitchPracticeTests/RangeCheckModelTests.swift -->

- Detect the pitch of the microphone with the live tracker and no song. Open the microphone only for the time of the check.
- A frame is reliable at a confidence of 0.85 or more and a level of -40 dBFS or more.
- A held note is a run of reliable frames of 0.5 s or more in a span of one semitone or less. A gap of more than 50 ms ends the run. The pitch of the note is the median of the run.
- When a frame goes outside the span, remove the oldest frames of the run until the span is one semitone or less.
- The check is a state machine with three steps: lowest, highest and finished. The lowest step keeps the lowest held note. The highest step keeps the highest held note that is a semitone or more above the lowest note.
- A step goes to the next step only at the command of the singer and only with a held note. A check that the singer stops changes nothing.
- An entry of the range history holds the two frequencies and the date of one finished check. It can also hold the quality of the two notes (SDD-1.1.14).
- Store the history in `range.json` in the root folder of the library, as the list `checks` with the earliest entry first. The last entry is the range of the singer.
- Add an entry only when a check finishes. Keep each entry: one entry is less than 1 kB, so the history has no limit.
- A file with no `checks` is one range from before the history. Read it as one entry. The next finished check writes the list with that entry first.
- Read each field that is not a frequency or the date only when it is present. A quality that is not readable is absent, and the entry stays.
- Only an absent file is an empty history. For a file that is present and is not a range file, refuse the save, keep the file and show a text.
- An entry that is not readable is not in the history that the program shows. A save keeps that entry and each other field of the file with no change.
- Compare the nearest semitone of each note. For a song, add the durations of the notes with a clear pitch at each semitone.
- From each end of the song range, remove the semitones that hold 1 % or less of the note time together.
- Examine each transposition of the transposition range in the sequence of its size, the downward one first. Use the first that leaves no note time outside the range.
- When each transposition leaves note time outside, use the one with the least note time outside. Between equal ones, use the one whose notes outside are nearest to the range, then the smallest one.
- The suggestion is one of three cases: the song fits, a transposition fits, or a transposition leaves a stated note time below and above the range.
- Read the analysis of each ready song one time, off the main thread. Show the suggestion in the library list only when a range is stored.
- Save an applied suggestion as the transposition of the song.

#### SDD-1.1.14 Note quality
<!-- id: SDD-1.1.14 | implements: SRS-PR-14 | code: Sources/PitchCore/NoteQuality.swift#NoteQuality, Sources/PitchCore/NoteQuality.swift#VibratoDetector, Sources/PitchPractice/NoteQualityText.swift#QualityText, Sources/PitchCore/RangeCheck.swift#RangeCheck | tests: Tests/PitchCoreTests/NoteQualityTests.swift, Tests/PitchPracticeTests/NoteQualityViewTests.swift, Tests/PitchCoreTests/RangeCheckTests.swift, Tests/PitchAudioTests/LivePitchSourceTests.swift, Tests/PitchPracticeTests/RangeCheckModelTests.swift -->

- Measure one note from its samples in the sequence of time: the time, the pitch or none, and the level as RMS. The input does not depend on practice.
- A sample with a pitch is voiced. The voiced time is the count of these samples times the real interval.
- A run continues through two absent samples or fewer. The length of a run is the time from its first to its last sample plus one interval.
- Change the level of each voiced sample to dBFS, with a floor of -100 dBFS. Report the mean and the standard deviation of these values.
- Find the vibrato in the longest run. Change its pitch to cents. Give each absent sample the value on the line between its neighbors.
- Subtract from each value the mean of the values to 0.12 s before and after it. This removes the center of the note, a glide and a slow drift.
- Do not read 0.12 s at each end of the run. A run of 1 s then holds three cycles of the lowest rate.
- Report no vibrato when two adjacent values differ by more than 300 cents. That step is an error of the pitch detector, for example an octave.
- Correlate the result with itself at each lag to one cycle of 3.9 Hz, which is 0.26 s at a real interval of 10 ms. The first peak after the first negative value is one cycle. A parabola through three lags gives its place.
- The correlation at a lag is the mean product of the values at that distance, divided by the mean square of the full result. A cycle that decays gets a low value.
- Report no vibrato when the peak is below 0.5, or when the largest correlation at the three lags nearest to two cycles is below 0.5.
- The rate range is 4 Hz to 8 Hz with a tolerance of 0.1 Hz. Report no vibrato when the rate is outside 3.9 Hz to 8.1 Hz, or when the extent is below 10 cents or above 200 cents.
- The limit of 200 cents is above the extent of a wide vibrato of a trained voice, which is about 150 cents.
- The extent is the amplitude of the result at the rate, with a Hann window, divided by the gain of the trend removal at that rate.
- For the notes of a session or of a take, put each sample at its slot. The last try of a note counts, as in the scores (SDD-1.1.5). For a pass, use only its samples.
- The slots are on the 10 ms grid of the song. After the slot step, divide each time and the interval by the playback rate. The result is the real interval.
- The length and the rate of the vibrato are then in real time. At a tempo of 50 %, the real interval is 20 ms.
- The playback rate is the rate step that the audio plays at, not the percentage of the settings. For a take, it is the rate of its timeline.
- A take with no rate in its timeline gets the rate step of its tempo, as the playback of the take does.
- Compute the values when the program shows them. A take of 15 minutes needs about 0.3 s in a debug build, so `take.json` gets no new field.
- For two takes, compute the values one time when the singer selects the takes. The readout at the time marker reads the values of the full note of the first take.
- The note in progress is the last target note with a clear pitch that starts at or before the last sample. Measure it at each refresh of 50 ms from the last 3000 samples, and only from those after the last move back.
- In the range check, measure the frames of the run of a held note (SDD-1.1.13) with the same measurement. Each frame of the run has a pitch.
- Show the values of the last held note of the step. They stay after the end of the note until the next held note.
- Keep for each end of the range the values of the run that set it, to the end of that run. A run that loses its oldest frames is a new run.
- The measurement reads the held note and changes no state of the check.
- Show the values of the note in progress in a second line of the readout, at fixed places. Keep the note display below it.
- Show the values as three columns in each note table. Where the width is too small, show them as a second row below the scores of each note.
- For two takes, show the values of both takes in one row. Where the width is too small, show one row for each take.

#### SDD-1.1.15 Moves in the song
<!-- id: SDD-1.1.15 | implements: SRS-PR-15 | code: Sources/PitchPractice/SongBar.swift#SongBar, Sources/PitchPractice/NoteDisplayDrag.swift#NoteDisplayDrag, Sources/PitchPractice/PlaybackKeys.swift#PlaybackKeys, Sources/PitchPractice/PracticeModel.swift#PracticeModel, Sources/PitchAudio/PracticeEngine.swift#PracticeEngine, Sources/PitchAudio/SongRenderer.swift#SongRenderer, Sources/PitchAudio/CutFade.swift#CutFade, Sources/PitchCore/Phrase.swift#Phrase | tests: Tests/PitchPracticeTests/SongMoveModelTests.swift, Tests/PitchAudioTests/SongMoveTests.swift, Tests/PitchAudioTests/TakeAudioTests.swift, Tests/PitchCoreTests/PhraseTests.swift -->

- The practice model holds the place. With a session, a move gives the place to the audio engine. With no session, the next start begins at the place.
- A move sets the frame position of the song renderer. The next render call opens a run of the song stream there and keeps the session.
- Several moves before one render call open one run, because only the last one sounds.
- At a move during playback, fade out the signal of the old place and fade in the signal of the new place. The two fades take the same 10 ms.
- The run of the new place starts at the first frame of the fade, so a fade changes no song time.
- A pause fades out in the 10 ms after the held song time, and the song continues at the held song time with a fade in of 10 ms.
- A session that starts after 0:00 fades in for 10 ms from its first frame, because the signal there can be at a peak.
- A start at 0:00 and the repeat of a section have no fade.
- At the cut, put the full tail of the old signal in a buffer with a fixed size. A cut during a fade adds its tail there, so quick moves also make no click. The render call takes no lock and makes no allocation.
- Do not reset the pitch detection at a move. The runs give each pitch value its song time, so a voice that arrives after the move gets the place before it.
- Keep the last 64 runs, and copy each new run to the timeline of the take at each piece of the microphone signal and at each refresh.
- A pitch value whose run is not kept gets no song time and gives no sample.
- After a move, the heard place is the new place until the output sounds it. The time marker does not go back to the old place in that time.
- End the session at the end of the song only when no move and no other run comes after that end.
- During a drag, the model holds the place of the pointer for the display and for the song bar. One move follows at the end of the drag, so a drag opens one run.
- A drag that the system cancels also ends with a move to its last place.
- Convert a drag of the note display with its time scale: the full width of the plot is 8 s.
- A move clears the live cue, the values of the moment and the quality of the note in progress, also after the stop.
- The start of a repeat and a new mark of a section that repeats go to the start of the section. They clear the same values as a move.
- A change of the key also clears them, because they belong to the target in the old key. The table of scores stays.
- A voice of the old place that arrives in a pause after the move gives no values.
- During the song, the voice that is late by the device delay can still show for that time. It is too short for a cue at a delay below 0.35 s.
- Find the phrase starts from the place at the time marker, in song time. A place 50 ms or less before a start is at that start.
- Compare a place with a repeated section with a tolerance of 10 ms, because each mark is rounded to 10 ms.
- Read the playback keys with a monitor of the key events of the window, so that a click on a control does not take the keys. The popover of the settings is a second window and has its own monitor.
- Give the event to the control with the focus when it is a text, or when the keyboard navigation of the system is on and the control uses the key.
- A held arrow key moves again and again. A held space bar is one key.
- Draw the song bar at the full width directly below the note display. End the mark of a phrase one point before the next one, so that a song of 15 minutes shows separate phrases.
- VoiceOver reads the song bar as an adjustable element with the place and the duration. One step is 5 s.

#### SDD-1.1.16 Live help
<!-- id: SDD-1.1.16 | implements: SRS-PR-16 | code: Sources/PitchCore/LiveHelp.swift#CueReader, Sources/PitchCore/LiveHelp.swift#NextNote, Sources/PitchCore/LiveHelp.swift#JoinedNote, Sources/PitchAudio/TonePlayer.swift#TonePlayer, Sources/PitchPractice/NoteDisplayArea.swift#LiveHelp, Sources/PitchPractice/PracticeModel.swift#PracticeModel, Sources/PitchPractice/ControlBar.swift#ControlBar | tests: Tests/PitchPracticeTests/TargetToneTests.swift, Tests/PitchPracticeTests/ControlBarTests.swift, Tests/PitchCoreTests/LiveHelpTests.swift, Tests/PitchAudioTests/TonePlayerTests.swift, Tests/PitchPracticeTests/NoteDisplayImageTests.swift, Tests/PitchPracticeTests/PracticeModelTests.swift, Tests/PitchPracticeTests/SongMoveModelTests.swift -->

- Decide the cue in the core module from each comparison sample in sequence. The practice model gives the new samples to the reader at each refresh of 50 ms.
- Divide the song time by the playback rate, so that each time limit is in real time.
- Use the mean error of the last 0.2 s. This is one cycle of a vibrato of 5 Hz, and the mean of a full cycle is its center.
- Limit each error in the mean to the tolerance plus 100 cents. A short octave error of the pitch detector then moves the mean little.
- Change the cue when the mean asks for a different cue for 0.15 s without a break. This is longer than half a cycle of a vibrato of 4 Hz.
- Keep each cue for 0.6 s before a different cue replaces it. A singer can read one word in this time.
- Go from "good" to a direction at 5 cents outside the tolerance, and from a direction to "good" at the tolerance.
- Use the median error to select an octave cue. From 1000 cents, a move of one octave puts the voice nearer to the target.
- Clear the cue and the mean after 0.3 s with no comparison, and when the song time goes back or goes forward by more than that.
- Do not clear them at a new target note. Its errors fill the mean in 0.2 s, and a clear at each note would make the cue blink.
- Draw the cue next to the time marker, on the side of the voice that is away from the target. Its height is the mean pitch of the last 0.2 s, so a vibrato does not move it.
- Give the point of the voice the color of the cue. A voice outside the visible pitches is a ring at the edge, because an arrow there has the opposite direction of the cue.
- Compute the next note in the core module from the phrases (SDD-1.1.8) and the song time that the singer hears. The phrases have the transposition of the song.
- The current note is the last certain bar that starts at or before the song time. The next note is the certain bar after it.
- Round the difference of the two pitches to a semitone. Do not use the difference of the two note names, which can be one semitone more.
- Show the next note from 1 s before its start, but not before the start of the current note. Show nothing when this time is less than 0.5 s.
- The result depends on the song time only and has no state, so a move in the song needs no reset. During a drag, use the place of the drag.
- Clear the cue at a move and at each refresh in a pause. Show no cue during a drag.
- Draw the next note as a filled label with the color of the target notes, at a fixed place at the top of the plot next to the time marker. The cue is an outlined label at the voice and stays below that place.
- VoiceOver says the word of the cue in place of the error, then the next note with its semitones and its direction.
- Select the target of the tone in the core module: the first certain bar of the phrases that ends after the time at the marker.
- Give the tone the mean pitch of this bar. Do not round it to a semitone, because the scores use the pitch of the original voice.
- Play the tone with its own audio engine, which has an output and no input. No session and no take gets its signal.
- Add six harmonics, where the harmonic n has the amplitude 1/n. A pure sine is hard to hear at a low pitch and hard to match with a voice.
- The tone is 1.5 s long at a fixed level of -20 dBFS. It starts in 0.03 s and ends in 0.2 s, on a curve with no corner.
- A second tone or a stop fades the tone that sounds in 0.02 s.
- Keep the output open for 0.3 s of silence after the tone, because wireless headphones play the sound later. Then close it.
- A change of the audio devices ends the tone (SDD-1.1.3).
- The practice model has no target while the song plays, so the button is off and shows no name that changes with each note.
- A start, a continue, a stop and a change of the settings in a session stop the tone before the song sounds.
- Make a new player for a tone when no tone sounds. The new player uses the audio devices of that moment.
