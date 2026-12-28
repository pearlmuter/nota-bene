# Nota Bene

A native macOS editor for composing with a manuscript, a voice clipboard and an MCP assistant. Early preview for personal use.

## Build

Use a Mac with Xcode, uv and FFmpeg. The build targets macOS 14 or later. Development has been on Apple Silicon. Install MuseScore 4 in Applications for PDF, SVG, WAV, FLAC and MP3 conversion. The MusicXML and MIDI writers run directly in Swift.

```sh
bash Scripts/setup.sh
./build.sh
open "Nota Bene.app"
```

Keep the app next to the hidden .venv created by setup. It contains Basic Pitch's ONNX model and the analysis runtime. The app is locally signed. Microphone access is requested on first recording.

## First session

The example study has melody and bass in voices 1 and 2. Start a blank score with ⌘N. Set the title, instrument, beats per bar, tempo and guitar tuning before writing. Click a bar to move the insertion point. The five duration buttons run from whole to sixteenth notes. With a note selected they change its length. Press N to toggle pencil entry. Click at a pitch to place a note, then use the Note panel to adjust pitch, duration, string, velocity, articulation and timing. Arrow keys move by a semitone or a duration. Space plays from the cursor. ⌘Z undoes an edit.

Choose Melody for a sung phrase or Polyphonic for a chordal instrument. Record just the music with ⌘R, or import local audio or video with ⌘I. Import analyzes the first 30 seconds. Set a start and length in seconds and click Analyze for another excerpt, up to 600 seconds. Adjust tempo and grid to match the performance. Listen to the detected pitches or click a chip for the original sound. Secondary-click a detected pitch to raise or lower it by a semitone or octave, or remove it. Choose the destination, then place the notes. Replacement removes entire notes intersecting the phrase span in the target voice. Orange marks low model scores. A question mark flags a missing guitar position.

Save a .nota document with ⌘S. Local session recovery and microphone WAV files live in ~/Library/Application Support/Nota Bene. Documents link to absolute media paths. Keep the source files and check paths before sharing a document. Recovery stores the current score, not an unplaced take or undo history.

## Connect an assistant

Start the app and register the stdio server with a trusted MCP client. In Codex, from this folder, run once and start a new session.

```sh
codex mcp add nota-bene -- "$PWD/.venv/bin/python" "$PWD/Scripts/bridge.py"
```

Speak the instruction to your client and sing the phrase separately into the editor. Try “Read the latest take and preview it in bar three, voice two.” The client calls clip_read and clip_place with the returned revision and take IDs. Preview reports the number of overlapping notes. Commit uses preview=false with the same IDs and explicit destination. A stale revision fails. score_read, score_select, score_write, score_transpose, score_play, score_undo, clip_audition and source_seek are also available. Bar, beat and voice start at one. Note positions and durations use sixteenth-note units. MIDI keys use sounding pitch.

The MCP switch controls local requests from processes running as your user. No network server is started. The client can read score and take data and make reversible edits. To let a compatible client receive audio, enable Share clip audio for that take. clip_audio can then request successive WAV excerpts up to 12 seconds each within the analyzed range. A client may transmit received information to its provider. Disable sharing after use. The app has no bundled conversational model.

## Scope

One instrumental part, four voices, 2/4 through 7/4, a sixteenth-note grid and sharp pitch spelling. The manuscript is a working view. Dense chords, irregular durations, rests and ties need checking in exported notation. Video provides audio and synchronized visual reference. Guitar positions are heuristic. No automatic hand recognition, speaker separation, tempo inference or choral layout. MIDI 2.0 sends note events through a virtual Core MIDI source using scaled velocities. Enable MIDI step entry in Score and route a controller to the Step Entry destination to enter one pitch per selected duration. Standard MIDI files retain timing edits. Audio Unit presets are session-local. Export → Record Live Mix as WAV plays the score in real time and captures the active instrument, reverb and timing edits. Keep playback running through the tail for a complete recording. MuseScore audio conversion uses the exported notation and its own sounds.

## Tests

```sh
mkdir -p .build
swiftc Sources/Score.swift Sources/Export.swift Tests/Core.swift -o .build/test
.build/test
xmllint --noout .build/test.musicxml
.venv/bin/python Tests/Audio.py
```

With the example open in a disposable development session, run `.venv/bin/python Tests/Bridge.py`. It inserts and undoes a note, changing the cursor and undo history.

## Credits

Code under MIT. Bravura is distributed under the SIL Open Font License in Resources/Bravura-LICENSE.txt. Setup installs [Spotify Basic Pitch](https://github.com/spotify/basic-pitch) separately. FFmpeg, MuseScore, system sounds and third-party instruments are external dependencies.
