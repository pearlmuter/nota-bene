import Foundation

@main struct Test {
  static func main() throws {
    var s = Score.study
    try s.validate()
    precondition(s.notes.count == 72 && s.notes.allSatisfy { $0.string != nil })
    s.title = "A & B"
    s.notes.append(Note(t: 127, p: 69, d: 4, v: 3))
    let xml = s.musicXML(tab: true)
    precondition(xml.contains("A &amp; B") && xml.contains("<tie type=\"start\"/>"))
    try xml.write(toFile: ".build/test.musicxml", atomically: true, encoding: .utf8)
    try s.midi().write(to: URL(fileURLWithPath: ".build/test.mid"))
    let restored = try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(s))
    precondition(restored == s)
    s.notes[0].t = Int.max
    precondition((try? s.validate()) == nil)
    let clip = quantize(
      [
        Detection(p: 69, time: 1, duration: 0.5, confidence: 0.9),
        Detection(p: 72, time: 1.5, duration: 0.5, confidence: 0.8),
      ], seconds: 0.125, grid: 2, mono: true)
    precondition(clip.map(\.t) == [0, 4] && clip.map(\.d) == [4, 4])
    print("Score, validation, positioning, clip, MusicXML and MIDI passed")
  }
}
