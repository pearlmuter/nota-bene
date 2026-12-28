# Nota Bene

A native macOS manuscript editor with a voice clipboard, synchronized guitar TAB, piano grand staff and a local MCP server. This is a development build. Keep your original scores and recordings.

## Install on a Mac

Use Xcode, uv and FFmpeg. The deployment target is macOS 14. Development and testing use Apple Silicon. Install MuseScore 4 in Applications for full-score Pages and PDF, SVG, WAV, FLAC and MP3 conversion.

```sh
bash Scripts/setup.sh
./build.sh
open "Nota Bene.app"
```

Setup installs Python 3.11 packages into .venv and downloads the Basic Pitch, Whisper base.en and Demucs htdemucs weights. Leave the locally signed app next to .venv. First recording requests microphone access. No OpenAI key is needed for local transcription, editing or the stdio server.

## Try the voice clipboard

1. Start a blank score with ⌘N. In Clip, enable **Speak destination first**.
2. Press ⌘R, say “Bar three, second voice”, leave one second of silence and sing the phrase. Press ⌘R to stop. The speech prefix is limited to 20 seconds. Use a short English cue with the bar and voice.
3. Check the transcript, highlighted destination and preview. A missing or ambiguous cue may need manual correction. Turn the cue option off when recording only music.
4. Audition the pitches with **Listen**. Click a pitch for the source recording. Secondary-click to change the pitch or remove it. Orange indicates a low model score, not a calibrated probability.
5. Select a grid. An estimated tempo is available on longer rhythmic takes. **Keep recorded timing** preserves deviations from the written grid as performance offsets, capped at ±500 ms.
6. Choose **Place** to commit. Replacement removes entire notes intersecting the phrase span in the destination voices. Review the overlap count first. Undo with ⌘Z.

Recent takes holds up to ten earlier takes for this session. Audio sharing resets on source changes. Saving a .nota document stores linked local paths for placed takes. Keep the media files in place and review paths before sharing. Session recovery and microphone WAVs live in ~/Library/Application Support/Nota Bene. Unplaced takes and undo history are not part of session recovery.

## Transcribe a file

Import a local recording or video with ⌘I. Set **Melody** for a single line or **Polyphonic** for chords. Basic Pitch supports both. pYIN provides an alternate pitch track for sustained melodies. In Transcription options, choose a Demucs stem to focus on vocals, bass, accompaniment or other instruments. Choose Analyze after changing models or stems.

The first pass covers 30 seconds. Mark in and out points or edit the start and length in seconds. Analyze up to ten minutes per pass, or two minutes with separation. Loop the selected range at reduced speed for comparison. Inspect the division into voices before insertion. It estimates independent lines from pitch, overlap and continuity. Start low enough in the four voices to fit the split.

Polyphonic mode starts with a minimum model score of 50% and a **Require a fresh attack** filter. It looks for a rise in the fundamental or third harmonic to reduce false notes from strings still ringing. If quiet or legato notes disappear, disable the filter or lower the threshold. The raw candidates remain available without rerunning the model. Tempo is estimated from several beat intervals and can still be off by a factor of two.

For guitar videos with a stable camera, choose **Check guitar positions**. Mark the nut and twelfth fret wire along the middle of the neck. Vision samples fingertips near note onsets. The editor compares the projected positions to candidate frets from the pitch and tuning. Use suggestions only after review. A moving camera, hidden hand, foreshortening and very short notes can cause errors. Unresolved positions fall back to a fret and string heuristic. A question mark means no free playable string was found.

## Compose and perform

- Use + above the score to add an instrumental part. Switch parts by name. **Pages** engraves the complete ensemble via MuseScore. **Edit** returns to the working view.
- Choose N for pencil entry and click the staff. The five duration buttons run from whole to sixteenth. A selected note changes length when you press a duration button. A–G enter pitches near the previous note. Up and down change pitch by a semitone. Left and right advance by the chosen duration. Shift-⌘C and Shift-⌘V copy and paste the current bar in the selected voice.
- In Score, set instrument, meter, number of bars, key at the cursor, capo and tuning. Set the global meter before composing. Changing it re-groups the existing timeline. In Note, edit the staff, position, fingering, technique, articulation, timing and velocity. Technique marks are notation hints.
- Press Space to start or stop. Mix controls part levels, pan, mute and solo. Phrasing shapes four-bar arcs in velocity and timing. Choose an Audio Unit in Score for each focused part. Plug-ins and their settings are session-local and reset on removing parts or changing projects.
- Enable MIDI step entry in Score. Route a controller to the Step Entry destination. Notes arriving within 55 ms of each other share a position. Core MIDI sends MIDI 2.0 events using one group per part and one channel per voice, preserving 16-bit input velocity and supporting per-note pressure. The built-in sampler uses 7-bit velocity.
- **Record Live Mix as WAV** captures the actual instruments in real time. Leave playback running for the complete tail. The other audio exports use MuseScore's interpretation of the written score. Standard MIDI export uses separate channels, timing, expression, pan and pressure.

## File compatibility

Open .nota, partwise MusicXML, compressed MXL and standard MIDI files with ⌘O. Imports create a new document. The current model supports 15 parts, four voices per part, a sixteenth grid, keys with up to seven sharps or flats, and a single quarter- or eighth-based meter. Piano uses two staves. Guitar TAB uses six strings. Recheck dense voicings and accidentals against Pages.

Interchange is lossy. Tempo changes, tuplets, repeats, lyrics, complex ornaments, pedal curves, some techniques and custom engraving are not preserved. MIDI import groups by channel and skips percussion. Pickups and smaller subdivisions may need correction. The TAB staff can be interpreted as a second sounding staff by other notation programs. Hide TAB before exporting MusicXML for playback. Always save a separate .nota copy.

## Connect an assistant

Register the local stdio server in a trusted MCP client. In Codex, run once from the repository and start a fresh session.

```sh
codex mcp add nota-bene -- "$PWD/.venv/bin/python" "$PWD/Scripts/bridge.py"
```

Ask the client to read the latest take and preview it in bar three, voice two. A typical transaction uses clip_read followed by clip_place with revision, take, bar and voice. The default preview reports overlaps. To commit, use preview=false with the same identifiers and destination. Changing the cursor, voice, part, score or clip invalidates the corresponding identifier. Bar, beat, part and voice are one-based. The note fields t and d use sixteenth units. MIDI keys use sounding pitch.

The server exposes score reads, writes, selection, note corrections, transposition, part creation, mixing, playback, undo, clip analysis, corrections, audition and source seeking. The MCP switch controls requests from processes running as your user. There is no network listener. A client can read score data and the spoken cue, edit the project and process the currently open source. With **Share clip audio over MCP**, a client may request successive audio excerpts of up to 12 seconds each from the analyzed range. The client may send data to its provider.

**AI** is an independent, optional GPT-6.3 Astra review panel using the OpenAI Responses API. Enter an API key for the session or supply OPENAI_API_KEY in the launching environment. API usage is billed separately. **Send for review** sends the request, cue, up to 128 detected notes, current bar and timing context. A separate checkbox includes up to 12 seconds of audio. The panel requests structured edits to existing events and validates returned indices. Audition and preview before inserting. Tests cover this flow with an offline response fixture. A live account is required for an actual model review.

## Verify

```sh
bash Tests/run.sh
```

The suite uses macOS speech synthesis, temporary audio and video fixtures, local models, Vision on a blank frame, projection geometry, an offline Astra response, native editing and playback, MIDI parsing, XML round trips and WAV signal checks. It briefly plays audio using the system output. The Swift integration target uses an isolated recovery directory. Tests/Bridge.py is a separate live check for a disposable example session. It inserts and undoes one note and changes selection and history.

### Guitar regression

To reproduce the local benchmark, render the eight-bar study without TAB, then run the following with the corresponding MusicXML and WAV files.

```sh
.venv/bin/python Tests/Guitar.py study.musicxml study.wav
```

The comparison uses distinct (MIDI pitch, eighth-grid onset) pairs. A MuseScore render at 84 BPM produced 72 matches, 3 extras and 0 omissions with the default filters. The same recording at 85% and 118% speed produced 69 and 70 matches respectively. These are development examples used to tune the filters. They do not measure durations, fingering, voice assignment or general accuracy on live performances.

## Credits

Code under MIT. Bravura is distributed under the SIL Open Font License in Resources/Bravura-LICENSE.txt. [Basic Pitch](https://github.com/spotify/basic-pitch), [Whisper](https://github.com/openai/whisper), [Demucs](https://github.com/facebookresearch/demucs), [librosa](https://librosa.org/) and [Mido](https://mido.readthedocs.io/) are installed separately. FFmpeg, MuseScore, system sounds and third-party instruments are external dependencies.
