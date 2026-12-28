import AVKit

#if TESTING
  @main struct Integration {
    static func readFixture() throws -> Score {
      let p = Process()
      let output = Pipe()
      p.executableURL = URL(fileURLWithPath: ".venv/bin/python")
      p.arguments = ["Scripts/import_score.py", ".build/ensemble.musicxml"]
      p.standardOutput = output
      try p.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit()
      let score = try JSONDecoder().decode(Score.self, from: data)
      try score.validate()
      return score
    }
    static func main() throws {
      let e = studio
      defer { try? FileManager.default.removeItem(at: home) }
      precondition(e.score.notes.count == 72)
      let result = try JSONDecoder().decode(
        Analysis.self, from: Data(contentsOf: URL(fileURLWithPath: ".build/speech.json")))
      let neck = Neck(nut: .zero, octave: CGPoint(x: 600, y: 0))
      let sample = Note(t: 0, p: 64, d: 4)
      precondition(neck.suggestion(sample, score: e.score, tips: [neck.center(5)]) == 2)
      precondition(
        neck.suggestion(sample, score: e.score, tips: [neck.center(5), neck.center(9)]) == nil)
      let frame = try VideoHands.image(URL(fileURLWithPath: ".build/hand-test.mp4"), second: 0.2)
      let tips = try VideoHands.tips(frame)
      precondition(tips.isEmpty)
      e.cue = true
      e.media = URL(fileURLWithPath: ".build/instruction.wav")
      e.analyzedLength = 4
      e.accept(result, unchanged: true)
      precondition(e.bar == 3 && e.voice == 2 && e.clip.first?.p == 69)
      let sampleAudio = try PhraseReview.sample(e.media!, start: 0, length: 4)
      let offline = try PhraseReview.payload(["bar": 3], audio: nil)
      let online = try PhraseReview.payload(["bar": 3], audio: sampleAudio)
      precondition(!String(decoding: offline, as: UTF8.self).contains("input_audio"))
      precondition(String(decoding: online, as: UTF8.self).contains("input_audio"))
      let event = PhraseReview.Event(index: 0, pitch: 69, start: 0, duration: 4)
      let response = PhraseReview(bar: 3, voice: 2, beat: 1, comment: "test", events: [event])
      let text = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
      let simulated = try JSONSerialization.data(withJSONObject: [
        "output": [["content": [["type": "output_text", "text": text]]]]
      ])
      let corrected = try PhraseReview.parse(simulated).phrase(from: e.clip, score: e.score)
      precondition(corrected.first?.d == 4 && corrected.first?.source == e.clip.first?.source)
      let bad = PhraseReview(bar: 3, voice: 2, beat: 1, comment: "test", events: [event, event])
      precondition((try? bad.phrase(from: e.clip, score: e.score)) == nil)
      print("Astra request, audio opt-in, response mapping and duplicate rejection passed offline")
      var args: Fields = ["revision": e.revision.uuidString, "take": e.take.uuidString]
      let preview = try e.invoke("clip_place", args)
      precondition(preview["overlaps"] as? Int == 1)
      precondition((try? e.invoke("clip_audio", args)) == nil)
      e.shareAudio = true
      let audio = try e.invoke("clip_audio", args)
      precondition(audio["seconds"] as? Double == 4)
      e.go(0)
      args["preview"] = false
      precondition((try? e.invoke("clip_place", args)) == nil)
      e.go(32)
      args["revision"] = e.revision.uuidString
      precondition((try? e.invoke("clip_place", args)) == nil)
      args["replace"] = true
      _ = try e.invoke("clip_place", args)
      precondition(
        e.score.notes.last?.v == 2 && e.score.notes.last?.t == 32
          && e.score.notes.last?.source != nil)
      try e.undo()
      precondition(e.score.notes.count == 72)
      let list = try e.invoke("parts_list", [:])
      precondition((list["parts"] as? [Fields])?.count == 1)
      _ = try e.invoke("part_add", ["revision": e.revision.uuidString, "instrument": "Cello"])
      e.midiEntry = true
      e.go(0)
      e.step(48, velocity: 31001)
      e.step(55, velocity: 60000)
      precondition(e.score.notes.map(\.t) == [0, 0] && e.score.notes.last?.velocity16 == 60000)
      e.midiEntry = false
      e.edit { s in
        s.mix = Mix(volume: 70, pan: 35)
        s.expression = 50
        s.fifths = -2
      }
      _ = try e.invoke("mix_set", ["revision": e.revision.uuidString, "pan": 40])
      precondition(e.score.mix?.pan == 40)
      _ = try e.invoke("part_select", ["part": 1])
      precondition(e.score.parts.count == 2 && e.score.notes.count == 72)
      try e.score.validate()
      let data = try JSONEncoder().encode(e.score)
      let again = try JSONDecoder().decode(Score.self, from: data)
      precondition(e.score == again)
      try e.score.musicXML(tab: true).write(
        toFile: ".build/ensemble.musicxml", atomically: true, encoding: .utf8)
      try e.score.midi().write(to: URL(fileURLWithPath: ".build/ensemble.mid"))
      try e.play(from: 0, capture: URL(fileURLWithPath: ".build/mix.wav"))
      RunLoop.main.run(until: Date().addingTimeInterval(1.1))
      e.stop()
      try e.play(from: 32)
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      e.stop()
      precondition(!e.playing && e.head == -1)
      let prior = e.clip
      e.load(URL(fileURLWithPath: ".build/hand-test.mp4"))
      precondition(e.clip.isEmpty && !e.shareAudio && e.takes.count == 1)
      e.restore(e.takes[0])
      precondition(e.clip == prior && !e.shareAudio)
      let selected = e.score.notes[0]
      _ = try e.invoke(
        "note_edit",
        ["revision": e.revision.uuidString, "id": selected.id.uuidString, "velocity": 92])
      precondition(e.score.notes[0].velocity == 92)
      try e.undo()
      let imported = try readFixture()
      precondition(imported.parts.count == 2 && imported.notes.count == 72)
      print("Take recall, note correction, undo and Swift ensemble reimport passed")
      print(
        "Voice cue, permission, conflicts, stale requests, undo, chords, ensemble, playback, restart passed"
      )
    }
  }
#endif
