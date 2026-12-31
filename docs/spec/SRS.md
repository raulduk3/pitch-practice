# Software Requirements Specification

What Pitch Practice must do, stated as requirements that a reader can verify.

## Document control

| Field | Value |
| --- | --- |
| Product | Pitch Practice. |
| Scope | Local vocal practice and note accuracy on macOS, with the display. Lyrics and song downloads are out of scope. |
| Authority | This document decides what the software does. Where code and this document disagree, one is wrong; say which, with evidence. |
| Companion documents | [SDD.md](SDD.md) states how each requirement is met. |
| Change control | Only the owner's word changes a sentence. A change edits the exact lines. Git records the change. |

## Conventions

- `MUST` states a requirement and `MUST NOT` states a prohibition. Each occurs only in a requirement sentence.
- Chapter 1 holds the system requirements. Each other section names one of them as its owner.
- Each requirement is one sentence on a `**XX-nn.**` line. A trace comment follows it: `<!-- id: SRS-XX-nn | sdd: SDD-x.y.z -->`.
- `Verified by` states the proof of a requirement. A requirement names no file and no function.
- `gap: #N` in a trace comment cites the issue that carries the absent work.

## 1. System requirements

**VP-01.** The system MUST let a singer practice a local song and measure pitch accuracy for each lead note.
<!-- id: SYS-VP-01 -->

## 2. Song practice
<!-- section: SRS-2 | sys: SYS-VP-01 -->

**PR-01.** The system MUST separate a local song into vocals and accompaniment and save both tracks and the pitch analysis locally for repeat practice.
<!-- id: SRS-PR-01 | sdd: SDD-1.1.1, SDD-1.1.7 -->

- Behavior: The program downloads the separation model one time, at the first separation, and verifies its checksum. It downloads no song.
- Verified by: Reopen a complete song and confirm that neither separation nor analysis repeats.

**PR-02.** The system MUST identify lead notes and preserve the original pitch curve, slides, vibrato and tuning.
<!-- id: SRS-PR-02 | sdd: SDD-1.1.2 -->

- Verified by: Compare a solo glide and a duet with known pitches and mark uncertain intervals for review.
- Limits: The uncertain mark is measured for a second voice from 3 dB to 4 dB below the lead, with no common period. Two voices at equal level can read as a rest or as one note at their common period.

**PR-03.** The singer MUST be able to hear the uncorrected microphone, the original voice and the music through headphones, each at its own volume.
<!-- id: SRS-PR-03 | sdd: SDD-1.1.3 -->

- Behavior: The original voice is the vocal track of the song, and the music is the accompaniment. Each of the two voices also has an on/off switch.
- Behavior: At the start, the original voice is off, the music is at full volume and the microphone is on at 50 %.
- Behavior: A change of a switch or a volume works immediately while the song plays. It does not change a score.
- Behavior: The original voice and the music at full volume together give the sound of the full song.
- Behavior: When the audio devices change during a session, the program ends the session with a text. The usual rule for a take applies.
- Verified by: Change each switch and each volume mid-note and verify uninterrupted playback and identical scores for identical microphone input.
- Verified by: Set the original voice to off and confirm that the output holds no signal of the vocal track.
- Verified by: In another key and at a lower tempo, confirm that a known tone in the original voice and a known tone in the music stay aligned.
- Limits: The full song is the sum of the two separated tracks. The separation is an estimate, so the sum is not exact to the sample.

**PR-04.** The system MUST compare live pitch with the original voice at the same song time after compensation for device delay.
<!-- id: SRS-PR-04 | sdd: SDD-1.1.4 -->

- Verified by: Inject a known delay, check alignment at both ends of a song and measure the time to the first pitch result.

**PR-05.** For each note, the system MUST report median signed error, mean absolute error and the percentage of reliable target time within an adjustable tolerance.
<!-- id: SRS-PR-05 | sdd: SDD-1.1.5 -->

- Behavior: The default tolerance is ±25 cents.
- Behavior: The singer sets the tolerance from ±5 cents to ±100 cents. One session has one tolerance, and a take keeps it.
- Behavior: The scores show only after the stop, not while the song plays and not in a pause.
- Behavior: A note that the singer sings more than one time in a session has the score of the last try. A try is one play of the note with no move back. A pause does not end a try.
- Behavior: The last try is the last one that plays the full note and has a voice. When no try does, the last try with a voice counts.
- Behavior: A move back to listen, with no voice, thus changes no score. A move into the middle of a note, or out of it, keeps the score of an earlier full try.
- Verified by: Against 440 Hz, check 440 Hz (100%), 880 Hz (+1200 cents, 0%) and half silence after a correct half (50%).
- Verified by: Sing a note two times, listen to it with no voice and sing a part of it, and confirm the score of the last full try.
- Verified by: Pause in the last try of a note at three device delays and confirm its score.
- Limits: A try with a pitch in less than 10 % of the note has no voice. A try plays the full note when 20 % of the note or less is absent.

**PR-07.** The system MUST take each audio file from one intake folder into the library and prepare it for practice with no further action.
<!-- id: SRS-PR-07 | sdd: SDD-1.1.6 -->

- Behavior: When a file does not go into the library, the program shows the name of the file and the reason. A later start takes the file again.
- Verified by: Put a test clip into the intake folder and confirm a complete library entry with no further action.
- Limits: A song is 15 minutes or shorter. A longer file becomes a failed entry with the reason, and the program does not separate it.

**PR-08.** The system MUST show target notes, the original pitch curve and the live voice together on one time axis.
<!-- id: SRS-PR-08 | sdd: SDD-1.1.8 -->

- Behavior: The song time of the moment is at a fixed time marker. Each semitone has the same height.
- Behavior: The live note, the level and the confidence are next to the time marker. In practice, the live cue is with them, not the error in cents.
- Behavior: The scores after the stop give the error in cents. The takes view gives the error in cents next to the time marker.
- Behavior: An uncertain note has a quieter form. An uncertain note shorter than 0.25 s is not shown.
- Behavior: The target notes of each phrase are one connected line. The line breaks only where the original singer stops for 0.3 s or more.
- Behavior: Two pieces with a pitch difference of 60 cents or less and a shorter gap are one bar. Two different notes of one phrase have a connecting line.
- Behavior: The bars are for the display only. They do not change a score, the saved analysis or the original pitch curve.
- Verified by: Give a voice 40 cents above a target note and confirm that it is above the note at the time marker.
- Verified by: Give notes with short gaps, a pitch step and a stop, and confirm the bars, the connecting line, the two phrases and the same scores.
- Limits: An uncertain note that is not shown is sound, so it does not make a stop.

**PR-09.** The singer MUST be able to transpose the accompaniment, the guide vocal and the target notes together by semitones at the same tempo.
<!-- id: SRS-PR-09 | sdd: SDD-1.1.9 -->

- Behavior: The range is from 12 semitones down to 12 semitones up. The program saves the transposition with the song, and the scores use the transposed target notes.
- Verified by: Transpose a known tone and confirm the interval in each song signal and in the target notes, the same duration, and the same scores for a singer in the new key.
- Limits: The pitch of a transposed tone is correct to 3 cents, its level to 1.5 dB and its time to 5 ms. A listen test judges the sound quality of a transposed song.

**PR-10.** The singer MUST be able to practice a song at a lower tempo with no change of pitch.
<!-- id: SRS-PR-10 | sdd: SDD-1.1.10 -->

- Behavior: The range is from 50 % to 100 % of the tempo of the song. The tempo works together with a transposition, and the target notes stay aligned with the audio.
- Verified by: Play a known tone at a lower tempo and confirm its pitch, the longer duration, and the alignment of the target notes and of the comparison at both ends of a song.
- Limits: The pitch of a tone at a lower tempo is correct to 3 cents. The time of a melody and of the end of a tone is correct to 5 ms.
- Limits: A tone or a drum hit can start early by up to 15 ms, because the program keeps the attack of each sound sharp. The song time and the scores do not change.
- Limits: The tempo has steps of 1/512, so 60 % plays at 59.96 %. The program does not save the tempo.

**PR-11.** The singer MUST be able to mark a section of a song and repeat it until stop, with scores for each pass.
<!-- id: SRS-PR-11 | sdd: SDD-1.1.11 -->

- Behavior: The singer marks the start and the end of the section on the time axis. The playback has no gap at the repeat.
- Behavior: A pass is one play of the section. Each pass has its own score for each note of the section that played in it.
- Behavior: A note that did not play in the pass has no score and does not count in the summary. A note that played with no voice counts as 0 %.
- Behavior: A pass that starts after the start of the section, skips a part or stops before the end shows "Not complete".
- Behavior: A move in the section stays in the same pass. A move out of the section stops the repeat (SRS-PR-15).
- Behavior: After the stop of the repeat, the song continues after the end of the section.
- Verified by: Repeat a section of a known signal three times and confirm no gap, the song time of each pass and different scores for a singer who is sharp in one pass.
- Verified by: Start a pass at the last note of a section, and move forward in a second pass. Confirm no score for each note that did not play and "Not complete".
- Limits: A section is 1 s or longer. With no transposition at full tempo, the output at the repeat is exact to the sample. The repeat has no cross-fade, and a listen test judges its sound.

**PR-12.** The system MUST save each take with its audio, pitch curve, scores, transposition and tempo, and show two takes of one song together.
<!-- id: SRS-PR-12 | sdd: SDD-1.1.12 -->

- Behavior: The program saves a take at the end of each session in which the voice has a pitch in one note or more.
- Behavior: The singer can hear a take again with the accompaniment, at the transposition and the tempo of the take, and can delete a take after a confirmation.
- Behavior: Two takes together show their two summaries, their two voice curves and the score of each note in both takes with the change.
- Verified by: Save a take, read it with a new start of the library, and confirm its audio, its curve and its scores. Show two takes of one song together.
- Limits: A session that does not end, for example at the end of the program, leaves no take. A listen test judges the sound of a take.

**PR-13.** The system MUST measure the lowest and the highest reliable note of the singer and suggest one transposition for each song.
<!-- id: SRS-PR-13 | sdd: SDD-1.1.13 -->

- Behavior: The range check has two steps: the lowest comfortable note, then the highest. The program stores the range with its date, and the singer can do the check again.
- Behavior: Each finished check is one entry of the range history. The suggestion uses the latest entry. The program reads a range file from before the history as one entry.
- Behavior: The suggestion is the smallest transposition that puts each counted lead note in the range. A song that fits gets no transposition.
- Behavior: When no transposition fits the song, the suggestion leaves the least note time outside the range. The program states that note time and its side.
- Behavior: One button applies the suggestion to the song. The program asks for the microphone only when the singer starts the check.
- Verified by: Give a low tone and a high tone with a short crack, a noise and a short tone at the octave, and confirm the range. Give a song above the range and confirm that the suggestion puts each note in the range.
- Limits: A note is reliable when the singer holds it in a span of one semitone for 0.5 s. Each moment of it has a confidence of 0.85 or more and a level of -40 dBFS or more. The range and the notes use the nearest semitone.
- Limits: An uncertain note does not count. The notes at each end of the song range that hold 1 % of the note time or less do not count. The suggestion is from 12 semitones down to 12 semitones up.

**PR-14.** The system MUST report the length, the strength and the vibrato of each sung note in practice, in each take and in the range check.
<!-- id: SRS-PR-14 | sdd: SDD-1.1.14 -->

- Behavior: The values are information only. They do not change a pitch score.
- Behavior: The length is the time with a pitch in the note, and the longest run with no break.
- Behavior: The length and the rate of the vibrato are in real time, also at a lower tempo. A note that the singer holds for 2 s shows 2 s.
- Behavior: The strength is the mean level in dBFS and its steadiness. The steadiness is the standard deviation of the level in dB.
- Behavior: The vibrato is its rate in Hz and its extent in cents, or none. The extent is half of the distance between the top and the bottom of the cycle.
- Behavior: During practice, the values of the target note in progress are next to the note, the live cue, the level and the confidence. They stay until the next target note starts or the singer moves in the song.
- Behavior: After a session, the note table shows the values of each note, also for each pass of a section. The takes view shows them for each note of two takes.
- Behavior: In the range check, the values of the last held note show during each step. The result keeps the values of the lowest and of the highest note. They do not change which note is reliable.
- Behavior: The values come from the samples that a take holds. A take that the program saved before this requirement gives the values with no change of its file.
- Verified by: Give a tone of a known length, level and vibrato, and confirm each value. Give a steady tone, a glide, a pitch step and noise, and confirm no vibrato.
- Verified by: Practice at a tempo of 50 % with a tone of a known length and vibrato, and confirm the length and the rate in real time. Do the same for a stored take.
- Limits: Two absent samples or fewer are no break. The level is the mean of the dB values of the samples with a pitch, not of the power.
- Limits: A vibrato has a rate from 4 Hz to 8 Hz, an extent from 10 cents to 200 cents and a regular cycle. It needs a run of 1 s or longer.
- Limits: The rate of a short run is not exact, so a measured rate to 0.1 Hz outside the range is in the range.
- Limits: A pitch step of more than 300 cents between two samples is an error of the pitch detector. A run with this step shows no vibrato.
- Limits: A cycle is regular when the pitch is like itself one cycle later and two cycles later. Two cycles of overshoot after a pitch change are no vibrato.
- Limits: A wobble with no regular cycle can show as a vibrato when three or four of its cycles are almost equal, most of all in a run shorter than 2 s.
- Limits: For a sine vibrato, the rate is correct to 0.25 Hz and the extent to 5 cents. The pitch detector reads the extent of a fast vibrato some cents low.
- Limits: The note in progress uses the last 30 s of samples. A target note with no clear pitch starts no new values next to the note.

**PR-15.** The singer MUST be able to go to any place in the song before the start, while the song plays and in a pause.
<!-- id: SRS-PR-15 | sdd: SDD-1.1.15 -->

- Behavior: The song bar shows the full song with its phrases, the marked section and the current place. A click or a drag on the bar goes to that place.
- Behavior: A drag of the note display to the right goes back in the song, and a drag to the left goes forward.
- Behavior: The display follows a drag. The song plays on and goes to the new place at the end of the drag.
- Behavior: The space bar starts, pauses and continues the song. The right arrow key goes to the start of the next phrase.
- Behavior: The left arrow key goes to the start of the phrase in progress. In the first second of a phrase, it goes to the start of the phrase before it.
- Behavior: Before the first phrase and in its first second, the left arrow key goes to 0:00. After the start of the last phrase, the right arrow key does nothing.
- Behavior: A move does not end the session. One session stays one take with all its audio, and the playback of the take follows the moves.
- Behavior: A move to a place outside a repeated section stops the repeat. A move in the section keeps it.
- Behavior: A start begins at the current place. A stop keeps the place. A start at the end of the song begins at 0:00.
- Behavior: After the end of a session, a move sets the place of the next start and does not change the scores that show.
- Verified by: Move with the song bar and with the note display before the start, during the song and in a pause, and confirm the song time and the audio.
- Verified by: Move forward and back with a known voice and a known delay, also in another key at a lower tempo, and confirm the alignment of the comparison.
- Verified by: Play a take of a session with two moves and confirm that a known tone and the voice stay aligned.
- Limits: A move, a pause, a continue and a start in the middle of the song have a fade of 10 ms, and a listen test judges their sound.
- Limits: With the keyboard navigation of the system on, a slider or a stepper with the focus keeps the arrow keys, and a button keeps the space bar.

**PR-16.** The system MUST show in which direction to correct the voice and how far the next note is, and play the target note on request.
<!-- id: SRS-PR-16 | sdd: SDD-1.1.16 -->

- Behavior: The cue is "higher" for a flat voice, "lower" for a sharp voice and "good" for a voice in the tolerance. Each cue has a word and a shape.
- Behavior: The arrow of the cue shows the direction to go. In practice, no other mark at the voice has an arrow.
- Behavior: A voice that is 1000 cents or more from the original gets the cue "octave higher" or "octave lower". Its error in the scores does not change.
- Behavior: A cue stays for 0.6 s or more before a different cue replaces it. This time is real time at each tempo.
- Behavior: The cue goes away after 0.3 s with no voice or with no original pitch, at a move in the song and at a pause. After a pause, the cue starts new.
- Behavior: Before a target note comes, an arrow and a number show its direction and its distance in semitones from the current note. In a stop, the distance is from the last note.
- Behavior: The distance is in the key that the singer set. A note on the same rounded semitone has the word "same" and no arrow.
- Behavior: The next note shows 1 s of real time before it comes. It has its own place, form and the word "next", so that it does not look like the cue.
- Behavior: The cue and the next note do not show before the start and after the stop.
- Behavior: Before the start, in a pause and after the stop, one button plays the target note at the time marker as a tone. With no target note there, it plays the next one.
- Behavior: The tone has the pitch of the original voice in the key that the singer set. The button shows the name of the note.
- Behavior: The button is off while the song plays and after the last note. A start of the song stops the tone.
- Behavior: The tone does not go into the scores or into the take. It opens no microphone and asks for no permission.
- Verified by: Give a flat, a sharp and a correct voice at two tempos, and confirm each cue and the error in cents in the scores after the stop.
- Verified by: Give vibratos from 4 Hz to 8 Hz with an extent from 50 cents to 100 cents, and confirm one cue that does not change.
- Verified by: Give a voice that corrects its pitch, a rest and a new note, and confirm the new cue in less than 0.4 s when the old cue is older than 0.6 s, and no cue in the rest.
- Verified by: Give a next note above, below and on the same semitone, a stop and a transposition, and confirm the direction and the distance.
- Verified by: Play the tone in three keys and confirm its pitch to 1 cent. Compare the scores, the voice file and the timeline of a paused session with and without a tone.
- Verified by: Confirm that the button is off while the song plays, and that the tone asks for no permission.
- Limits: The first cue of a voice comes after 0.35 s, so a shorter note after a rest gets no cue.
- Limits: The cue "good" stays until the voice is 5 cents outside the tolerance, so that a small drift does not change it.
- Limits: A distance that would show for less than 0.5 s does not show. A run of short notes thus gives no distances.
- Limits: An uncertain note gives no distance. The first note of the song and a note after the end of a repeated section have none.
- Limits: An uncertain note gives no tone. With loudspeakers, the microphone of a paused session also records the tone from the air.
- Limits: The tone has a fixed level. The volume of the music does not change it, and a listen test judges its sound.
