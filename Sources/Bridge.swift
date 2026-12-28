import Foundation

let mailbox = home.appendingPathComponent("Bridge")
typealias Fields = [String: Any]
extension Editor {
  func installBridge() throws {
    try FileManager.default.createDirectory(
      at: mailbox, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    _ = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.poll()
    }
  }
  func poll() {
    guard bridgeOn,
      let files = try? FileManager.default.contentsOfDirectory(
        at: mailbox, includingPropertiesForKeys: nil)
    else { return }
    for url in files where url.pathExtension == "request" {
      let reply = url.deletingPathExtension().appendingPathExtension("reply")
      defer { try? FileManager.default.removeItem(at: url) }
      var result: Fields
      do {
        guard
          let envelope = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Fields,
          let name = envelope["name"] as? String, let args = envelope["args"] as? Fields,
          let expires = envelope["expires"] as? Double, expires > Date().timeIntervalSince1970
        else { continue }
        result = try invoke(name, args)
      } catch { result = ["error": error.localizedDescription] }
      try? JSONSerialization.data(withJSONObject: result).write(to: reply, options: .atomic)
    }
  }
  func invoke(_ name: String, _ a: Fields) throws -> Fields {
    let stale = Problem("Score or clip has changed. Read the current revision and take again.")
    func pack(_ notes: [Note]) throws -> Any {
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(notes))
    }
    let s = score
    let b = a["bar"] as? Int ?? bar
    let v = a["voice"] as? Int ?? voice
    let beatLength = Double(16 / s.meterUnit)
    let beat =
      a["beat"] as? Double ?? (a["bar"] == nil ? Double(cursor % s.span) / beatLength + 1 : 1)
    guard (1...s.bars).contains(b), (1...4).contains(v), beat >= 1, beat < Double(s.beats + 1),
      (beat * beatLength).rounded() == beat * beatLength
    else { throw Problem("Invalid bar, beat or voice") }
    let t = (b - 1) * s.span + Int((beat - 1) * beatLength)
    var response: Fields = [:]
    switch name {
    case "parts_list":
      response["instruments"] = instruments
      response["parts"] = s.parts.enumerated().map { i, part -> Fields in
        [
          "part": i + 1, "instrument": instruments[part.instrument], "notes": part.notes.count,
          "volume": part.mix.volume, "pan": part.mix.pan, "mute": part.mix.mute,
          "solo": part.mix.solo,
        ]
      }
    case "part_select":
      guard let index = a["part"] as? Int, (1...s.parts.count).contains(index) else {
        throw Problem("Unknown part")
      }
      try focus(index - 1)
    case "part_add":
      guard a["revision"] as? String == revision.uuidString else { throw stale }
      guard let label = a["instrument"] as? String, let index = instruments.firstIndex(of: label)
      else { throw Problem("Unknown instrument") }
      try addPart(index)
    case "mix_set":
      guard a["revision"] as? String == revision.uuidString else { throw stale }
      var draft = s
      var level = s.mix ?? Mix()
      level.volume = a["volume"] as? Int ?? level.volume
      level.pan = a["pan"] as? Int ?? level.pan
      level.mute = a["mute"] as? Bool ?? level.mute
      level.solo = a["solo"] as? Bool ?? level.solo
      draft.mix = level
      if let value = a["room"] as? Int { draft.room = value }
      if let value = a["expression"] as? Int { draft.expression = value }
      try apply(draft)
    case "note_edit":
      guard a["revision"] as? String == revision.uuidString else { throw stale }
      guard let i = s.notes.firstIndex(where: { $0.id.uuidString == a["id"] as? String }) else {
        throw Problem("Unknown note")
      }
      var draft = s
      if a["remove"] as? Bool == true {
        draft.notes.remove(at: i)
      } else {
        var n = s.notes[i]
        n.t = a["t"] as? Int ?? n.t
        n.d = a["d"] as? Int ?? n.d
        n.p = a["p"] as? Int ?? n.p
        if let velocity = a["velocity"] as? Int {
          n.velocity = velocity
          n.velocity16 = nil
        }
        n.v = a["v"] as? Int ?? n.v
        n.offset = a["offset"] as? Int ?? n.offset
        n.articulation = a["articulation"] as? String ?? n.articulation
        if let f = a["finger"] as? Int { n.finger = f }
        if let technique = a["technique"] as? String { n.technique = technique }
        if let string = a["string"] as? Int { n.string = string }
        draft.notes[i] = n
        try draft.validate()
        draft.finger()
        if let string = a["string"] as? Int, draft.notes[i].string != string {
          throw Problem("That string is unavailable.")
        }
      }
      try apply(draft)
    case "clip_adjust":
      guard a["take"] as? String == take.uuidString else { throw stale }
      guard let n = clip.first(where: { $0.id.uuidString == a["id"] as? String }) else {
        throw Problem("Unknown clip note")
      }
      if a["remove"] as? Bool == true {
        adjust(n, by: nil)
      } else if let delta = a["semitones"] as? Int, (-48...48).contains(delta) {
        adjust(n, by: delta)
      } else {
        throw Problem("Specify semitones or remove")
      }
      response["take"] = take.uuidString
    case "clip_analyze":
      guard media != nil, !busy, !recording, let from = a["start"] as? Double,
        (0...86400).contains(from),
        let len = a["length"] as? Double, (1...600).contains(len),
        let model = a["model"] as? String, ["mono", "pitch", "poly"].contains(model)
      else { throw Problem("Load media and check range and model.") }
      let requested = a["stem"] as? String ?? "mix"
      guard ["mix", "backing", "vocals", "bass", "other"].contains(requested),
        requested == "mix" || len <= 120
      else { throw Problem("Check stem and range (120 seconds max for stems).") }
      stem = requested
      start = from
      length = len
      cue = a["cue"] as? Bool ?? false
      split = max(1, min(4, a["voices"] as? Int ?? 1))
      mono = model != "poly"
      pitchTrack = model == "pitch"
      analyze()
      response["busy"] = true
    case "score_read":
      let from = (b - 1) * s.span
      let to = from + min(16, max(1, a["count"] as? Int ?? 1)) * s.span
      response = [
        "title": s.title, "bars": s.bars, "beats": s.beats, "beatUnit": s.meterUnit,
        "fifths": s.key(b - 1), "bpm": s.bpm,
        "instrument": instruments[s.instrument], "tuning": s.tuning, "capo": s.capo,
        "notes": try pack(s.notes.filter { $0.t < to && $0.end > from }),
      ]
    case "clip_read":
      response = [
        "take": take.uuidString, "busy": busy, "audioAllowed": shareAudio, "start": analyzedStart,
        "length": analyzedLength, "count": clip.count, "instruction": instruction,
        "warning": cueWarning, "tempoEstimate": tempoHint ?? 0, "status": status,
        "notes": try pack(
          Array(
            clip.dropFirst(max(0, a["offset"] as? Int ?? 0)).prefix(
              max(1, min(256, a["count"] as? Int ?? 64))))),
      ]
    case "clip_place", "score_write":
      guard a["revision"] as? String == revision.uuidString else { throw stale }
      let isClip = name == "clip_place"
      var phrase = clip
      if isClip {
        guard a["take"] as? String == take.uuidString else { throw stale }
      } else {
        guard let items = a["notes"] as? [Fields], items.count <= 4096 else {
          throw Problem("Expected up to 4096 notes")
        }
        phrase = try items.map { item in
          guard let pos = item["t"] as? Int, let pitch = item["p"] as? Int,
            let d = item["d"] as? Int
          else { throw Problem("Provide t, p and d.") }
          return Note(
            t: pos, p: pitch, d: d, velocity: item["velocity"] as? Int ?? 80,
            string: item["string"] as? Int, articulation: item["articulation"] as? String ?? "",
            offset: item["offset"] as? Int ?? 0)
        }
      }
      let preview = a["preview"] as? Bool ?? true
      var (draft, conflicts) = try proposal(
        phrase, at: t, layer: v, replace: preview || a["replace"] as? Bool == true, divided: isClip)
      response = [
        "preview": preview, "overlaps": conflicts, "notes": phrase.count, "start": t, "voice": v,
        "bars": draft.bars,
      ]
      if !preview {
        if isClip { link(&draft) }
        try apply(draft)
        go(t)
        voice = v
        status = "MCP inserted \(phrase.count) notes · Undo with ⌘Z"
      }
    case "clip_audio":
      guard shareAudio, !busy, let media, !clip.isEmpty, a["take"] as? String == take.uuidString
      else {
        throw Problem("Enable Share clip audio in the Clip panel and read the current take.")
      }
      let offset = a["offset"] as? Double ?? 0
      let duration = min(analyzedLength - offset, a["seconds"] as? Double ?? 6)
      guard offset >= 0, duration > 0, duration <= 12 else {
        throw Problem("Choose up to 12 seconds inside the analyzed range.")
      }
      response = ["path": media.path, "start": analyzedStart + offset, "seconds": duration]
    case "score_transpose":
      guard a["revision"] as? String == revision.uuidString else { throw stale }
      guard let delta = a["semitones"] as? Int, (-48...48).contains(delta) else {
        throw Problem("Specify semitones from -48 through 48.")
      }
      let last = b + min(128, max(1, a["count"] as? Int ?? 1)) - 1
      var draft = score
      var changed = 0
      for i in draft.notes.indices {
        let n = draft.notes[i]
        if n.t >= (b - 1) * s.span && n.t < last * s.span && (a["voice"] == nil || n.v == v) {
          draft.notes[i].p += delta
          changed += 1
        }
      }
      try draft.validate()
      let preview = a["preview"] as? Bool ?? true
      if !preview { try apply(draft) }
      response = ["preview": preview, "notes": changed]
    case "score_select":
      go(t)
      voice = v
    case "score_undo":
      guard a["revision"] as? String == revision.uuidString else { throw stale }
      try undo()
    case "score_play":
      if a["stop"] as? Bool == true { stop() } else { try play(from: t) }
    case "clip_audition":
      stop()
      try sound.play(clip, score: score, from: 0)
    case "source_seek":
      guard let seconds = a["seconds"] as? Double, (0...86400).contains(seconds), media != nil
      else { throw Problem("Load media and specify seconds") }
      stop()
      seek(seconds)
      player.play()
    default: throw Problem("Unknown tool")
    }
    response["part"] = score.index + 1
    response["revision"] = revision.uuidString
    response["selection"] = location
    return response
  }
}
