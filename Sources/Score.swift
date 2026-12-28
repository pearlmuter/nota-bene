import Foundation

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
let instruments = [
  "Classical guitar", "Piano", "Violin", "Viola", "Cello", "Flute", "Oboe", "Harp", "Strings",
]
let programs = [24, 0, 40, 41, 42, 73, 68, 46, 48]
let pitches = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
func spelling(_ pitch: Int) -> String { pitches[pitch % 12] + String(pitch / 12 - 1) }
struct Note: Codable, Identifiable, Equatable {
  var id = UUID()
  var t: Int
  var p: Int
  var d: Int
  var v = 1
  var velocity = 80
  var string: Int? = nil
  var source: Double? = nil
  var confidence: Double? = nil
  var recordingID: UUID?
  var articulation = ""
  var offset = 0  // performance offset, milliseconds
  var staff: Int?
  var stave: Int { staff ?? (p < 60 ? 2 : 1) }
  var velocity16: UInt16?
  var pressure: UInt32?
  var technique: String?
  var finger: Int?
  var end: Int { t + d }
}
struct Score: Codable, Equatable {
  var version = 1
  var title = "Untitled"
  var composer = ""
  var bpm = 84
  var beats = 4
  var bars = 12
  var instrument = 0
  var tuning = [64, 59, 55, 50, 45, 40]
  var capo = 0
  var notes = [Note]()
  var media: String?
  var sources: [String: String]?
  // The focused part stays in the original fields for v1 compatibility.
  var otherParts: [Part]?
  var focused: Int?
  var mix: Mix?
  var room: Int?
  var expression: Int?
  var fifths: Int?
  var keyChanges: [String: Int]?
  var denominator: Int?
  var meterUnit: Int { denominator ?? 4 }
  var piano: Bool { instrument == 1 }
  func key(_ bar: Int) -> Int {
    let keys = keyChanges ?? [:]
    let previous = keys.keys.compactMap { Int($0) }.filter { $0 <= bar }.max()
    if let previous, let value = keys[String(previous)] { return value }
    return fifths ?? 0
  }
  var index: Int { focused ?? 0 }
  var parts: [Part] {
    var list = otherParts ?? []
    list.insert(
      Part(instrument: instrument, notes: notes, tuning: tuning, capo: capo, mix: mix ?? Mix()),
      at: index)
    return list
  }
  mutating func setParts(_ list: [Part], focus: Int) {
    var rest = list
    let part = rest.remove(at: focus)
    instrument = part.instrument
    notes = part.notes
    capo = part.capo
    tuning = part.tuning
    mix = part.mix
    otherParts = rest
    focused = focus
  }
  func projection(_ part: Part) -> Score {
    var s = self
    s.setParts([part], focus: 0)
    return s
  }
  var span: Int { beats * 16 / meterUnit }
  var length: Int { bars * span }
  var seconds: Double { 15 / Double(bpm) }
  var guitar: Bool { instrument == 0 }
  func fret(_ n: Note, _ s: Int) -> Int { n.p - tuning[s - 1] - capo }
  func positions(_ n: Note) -> [Int] {
    (1...6).filter { (0...20).contains(fret(n, $0)) }
  }
  mutating func finger() {
    guard guitar else { return }
    var until = Array(repeating: 0, count: 7)
    var hand = 2
    for i in notes.indices.sorted(by: {
      notes[$0].t == notes[$1].t ? notes[$0].p > notes[$1].p : notes[$0].t < notes[$1].t
    }) {
      let n = notes[i]
      let options = positions(n).filter { until[$0] <= n.t }
      func cost(_ s: Int) -> Int {
        let f = fret(n, s)
        return f == 0 ? 0 : abs(hand - f) * 2 + f
      }
      let s =
        n.string.flatMap { options.contains($0) ? $0 : nil } ?? options.min { cost($0) < cost($1) }
      notes[i].string = s
      if let s {
        until[s] = n.end
        if fret(n, s) > 0 { hand = fret(n, s) }
      }
    }
  }
  func validate() throws {
    guard (0...(otherParts?.count ?? 0)).contains(index), (otherParts?.count ?? 0) < 15,
      (0...100).contains(room ?? 14), (0...100).contains(expression ?? 0),
      [4, 8].contains(meterUnit), (-7...7).contains(fifths ?? 0),
      (keyChanges ?? [:]).values.allSatisfy({ (-7...7).contains($0) })
    else { throw Problem("Invalid ensemble or key signature.") }
    for part in parts {
      guard (0...120).contains(part.mix.volume), (-100...100).contains(part.mix.pan) else {
        throw Problem("Invalid mix")
      }
      try projection(part).validatePart()
    }
    let ids = parts.flatMap { $0.notes.map(\.id) }
    guard ids.count <= 100000, Set(ids).count == ids.count else {
      throw Problem("Too many or duplicate notes")
    }
  }
  private func validatePart() throws {
    guard version == 1, (1...2048).contains(bars), (1...12).contains(beats),
      (20...300).contains(bpm),
      instruments.indices.contains(instrument), tuning.count == 6,
      tuning.allSatisfy({ (20...88).contains($0) }),
      (0...12).contains(capo), notes.count <= 100000, Set(notes.map(\.id)).count == notes.count,
      notes.allSatisfy({
        (0..<length).contains($0.t) && (1...length).contains($0.d) && $0.end <= length
          && (21...108).contains($0.p) && (1...4).contains($0.v) && (1...127).contains($0.velocity)
          && (0...864000).contains($0.source ?? 0) && (0...1).contains($0.confidence ?? 0)
          && (1...6).contains($0.string ?? 1) && (-500...500).contains($0.offset)
          && (1...2).contains($0.staff ?? 1)
          && (0...5).contains($0.finger ?? 0)
          && ["", "hammer-on", "pull-off", "slide", "harmonic", "let-ring"].contains(
            $0.technique ?? "")
          && ["", "staccato", "accent", "tenuto"].contains($0.articulation)
      })
    else { throw Problem("Check the file version, tempo, note range or document length.") }
  }
  static var study: Score {
    var s = Score(title: "Study in E minor", composer: "Andante")
    for (bar, chord) in [
      [40, 55, 59, 64], [45, 57, 60, 64], [50, 54, 59, 62], [43, 55, 59, 67], [48, 55, 60, 64],
      [45, 57, 60, 65], [47, 54, 59, 63], [40, 55, 59, 64],
    ].enumerated() {
      s.notes.append(Note(t: bar * 16, p: chord[0], d: 16, v: 2, velocity: 68))
      for (i, j) in [1, 2, 3, 2, 1, 3, 2, 1].enumerated() {
        s.notes.append(
          Note(
            t: bar * 16 + i * 2, p: chord[j], d: 2, velocity: [68, 74, 90, 72, 65, 84, 74, 61][i]))
      }
    }
    s.finger()
    return s
  }
}
struct Detection: Codable {
  var p: Int
  var time, duration, confidence: Double
  var attack: Bool?
}
func quantize(_ raw: [Detection], seconds: Double, grid: Int, mono: Bool) -> [Note] {
  guard let start = raw.map(\.time).min() else { return [] }
  var result = [Note]()
  var seen = Set<Int>()
  for a in raw.sorted(by: { $0.confidence > $1.confidence }) {
    let t = Int(((a.time - start) / seconds / Double(grid)).rounded()) * grid
    let d = max(grid, Int((a.duration / seconds / Double(grid)).rounded()) * grid)
    if !seen.insert(t * 128 + (mono ? 0 : a.p)).inserted { continue }
    result.append(
      Note(
        t: t, p: a.p, d: d, velocity: min(112, Int(48 + 60 * a.confidence)), source: a.time,
        confidence: a.confidence))
  }
  result.sort { $0.t < $1.t }
  var next = [Int: Int]()
  for i in result.indices.reversed() {
    let key = mono ? 0 : result[i].p
    if let t = next[key] { result[i].d = min(result[i].d, t - result[i].t) }
    next[key] = result[i].t
  }
  return result
}

struct Mix: Codable, Equatable {
  var volume = 85
  var pan = 0
  var mute = false
  var solo = false
}
struct Part: Codable, Equatable {
  var instrument: Int
  var notes: [Note] = []
  var tuning = [64, 59, 55, 50, 45, 40]
  var capo = 0
  var mix = Mix()
}

extension Score {
  var channels: [UInt8] { [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15] }
  var audible: [Int] {
    let list = parts
    let anySolo = list.contains { $0.mix.solo }
    return list.indices.filter { !list[$0].mix.mute && (!anySolo || list[$0].mix.solo) }
  }
  // Shape each four-bar phrase without rewriting the engraved notes.
  func performed(_ n: Note) -> Note {
    guard let strength = expression, strength > 0 else { return n }
    var out = n
    let amount = Double(strength) / 100
    let arc = sin(Double(n.t % (span * 4)) / Double(span * 4) * Double.pi)
    let accent: Double = n.t % span == 0 ? 7 : n.t % 4 == 0 ? 1 : -4
    out.velocity = max(1, min(127, n.velocity + Int(((arc - 0.5) * 16 + accent) * amount)))
    out.offset += Int((1 - arc) * 22 * amount)
    return out
  }
}

struct Analysis: Decodable {
  var notes: [Detection]?
  var instruction: String?
  var target: [String: Int]?
  var tempo: Int?
  var error: String?
  var musicStart: Double?
}

// Separate sustained lines by register and melodic continuity, keeping rests.
func allocateVoices(_ input: [Note], count: Int) -> [Note] {
  guard count > 1 else { return input }
  var output = [Note]()
  var last = [Int: Note]()
  for var n in input.sorted(by: { $0.t == $1.t ? $0.p > $1.p : $0.t < $1.t }) {
    func cost(_ v: Int) -> Int {
      var value = 0
      if let prev = last[v] {
        value += abs(n.p - prev.p)
        if prev.end > n.t { value += 120 + min(20, prev.end - n.t) }
      } else {
        value += v * 3 + 6
      }
      for (i, prev) in last where (i < v && prev.p < n.p) || (i > v && prev.p > n.p) { value += 22 }
      return value
    }
    n.v = (1...count).min { cost($0) < cost($1) }!
    last[n.v] = n
    output.append(n)
  }
  return output
}

extension Score {
  func names(_ bar: Int) -> [String] {
    key(bar) < 0 ? ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"] : pitches
  }
}

struct StoredTake: Identifiable {
  let id: UUID
  let url: URL
  let mediaID: UUID
  let start, length: Double
  let raw: [Detection]
  let notes: [Note]
  let grid, split: Int
  let mono: Bool
  let instruction: String
  let tempo: Int?
  let timing: Bool
  let threshold: Int
  let attacks: Bool
}
