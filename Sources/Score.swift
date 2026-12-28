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
  var span: Int { beats * 4 }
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
    guard version == 1, (1...2048).contains(bars), (2...7).contains(beats),
      (20...300).contains(bpm),
      instruments.indices.contains(instrument), tuning.count == 6,
      tuning.allSatisfy({ (20...88).contains($0) }),
      (0...12).contains(capo), notes.count <= 100000, Set(notes.map(\.id)).count == notes.count,
      notes.allSatisfy({
        (0..<length).contains($0.t) && (1...length).contains($0.d) && $0.end <= length
          && (21...108).contains($0.p) && (1...4).contains($0.v) && (1...127).contains($0.velocity)
          && (0...864000).contains($0.source ?? 0) && (0...1).contains($0.confidence ?? 0)
          && (1...6).contains($0.string ?? 1) && (-500...500).contains($0.offset)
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
}
func quantize(_ raw: [Detection], seconds: Double, grid: Int, mono: Bool) -> [Note] {
  guard let start = raw.map(\.time).min() else { return [] }
  var result = [Note]()
  for a in raw.sorted(by: { $0.confidence > $1.confidence }) {
    let t = Int(((a.time - start) / seconds / Double(grid)).rounded()) * grid
    let d = max(grid, Int((a.duration / seconds / Double(grid)).rounded()) * grid)
    if result.contains(where: { (mono || $0.p == a.p) && $0.t == t }) { continue }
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
