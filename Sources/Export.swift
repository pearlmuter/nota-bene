import Foundation

extension String {
  var xml: String {
    replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }
}

extension Score {
  func musicXML(tab: Bool) -> String {
    let list = parts
    var xml = """
      <?xml version="1.0" encoding="UTF-8"?>
      <score-partwise version="4.0"><work><work-title>\(title.xml)</work-title></work>
      <identification><creator type="composer">\(composer.xml)</creator></identification>
      <part-list>
      """
    for (i, part) in list.enumerated() {
      let name = instruments[part.instrument]
      xml += """
        <score-part id="P\(i+1)"><part-name>\(name)</part-name>
        <score-instrument id="I\(i+1)"><instrument-name>\(name)</instrument-name></score-instrument>
        <midi-instrument id="I\(i+1)"><midi-channel>\(channels[i]+1)</midi-channel><midi-program>\(programs[part.instrument]+1)</midi-program>
        <volume>\(min(100,part.mix.volume))</volume><pan>\(part.mix.pan*90/100)</pan></midi-instrument></score-part>
        """
    }
    xml += "</part-list>"
    for (i, part) in list.enumerated() {
      xml += "<part id=\"P\(i+1)\">" + projection(part).measures(tab: tab) + "</part>"
    }
    return xml + "</score-partwise>"
  }

  private func measures(tab: Bool) -> String {
    let staves = (guitar && tab) || piano ? 2 : 1
    func pitch(_ p: Int, _ prefix: String = "", bar: Int = 0) -> String {
      let name = names(bar)[p % 12]
      var a = "<\(prefix)step>\(name.first!)</\(prefix)step>"
      if name.count > 1 { a += "<\(prefix)alter>\(name.contains("♭") ? -1:1)</\(prefix)alter>" }
      return a + "<\(prefix)octave>\(p/12-1)</\(prefix)octave>"
    }
    var x = ""
    for bar in 0..<bars {
      let start = bar * span
      let end = start + span
      x += "<measure number=\"\(bar+1)\">"
      if bar == 0 {
        let clef = instrument == 4 ? "<sign>F</sign><line>4</line>" : "<sign>G</sign><line>2</line>"
        x +=
          "<attributes><divisions>4</divisions><key><fifths>\(fifths ?? 0)</fifths></key><time><beats>\(beats)</beats><beat-type>\(meterUnit)</beat-type></time><staves>\(staves)</staves><clef number=\"1\">\(clef)"
        if guitar { x += "<clef-octave-change>-1</clef-octave-change>" }
        x += "</clef>"
        if piano {
          x += "<clef number=\"2\"><sign>F</sign><line>4</line></clef>"
        } else if staves == 2 {
          x +=
            "<clef number=\"2\"><sign>TAB</sign><line>5</line></clef><staff-details number=\"2\"><staff-lines>6</staff-lines>"
          for i in 1...6 {
            x += "<staff-tuning line=\"\(i)\">\(pitch(tuning[6-i],"tuning-"))</staff-tuning>"
          }
          x += "<capo>\(capo)</capo></staff-details>"
        }
        x +=
          "</attributes><direction><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>\(bpm)</per-minute></metronome></direction-type><sound tempo=\"\(bpm)\"/></direction>"
      }
      if bar > 0, let change = keyChanges?[String(bar)] {
        x += "<attributes><key><fifths>\(change)</fifths></key></attributes>"
      }
      let local = notes.filter { $0.t < end && $0.end > start }

      var first = true
      for staff in 1...staves {
        let staffNotes = local.filter { !piano || $0.stave == staff }
        let voices = staffNotes.isEmpty ? [1] : Set(staffNotes.map(\.v)).sorted()
        for v in voices {
          if !first { x += "<backup><duration>\(span)</duration></backup>" }
          first = false
          let layer = staffNotes.filter { $0.v == v }
          let voice = (staff - 1) * 4 + v
          var t = start
          while t < end {
            let active = layer.filter { $0.t <= t && $0.end > t }
            let stop = min(end, layer.flatMap { [$0.t, $0.end] }.filter { $0 > t }.min() ?? end)
            let d = [16, 12, 8, 6, 4, 3, 2, 1].first { $0 <= stop - t }!
            let type = [
              16: "whole", 12: "half", 8: "half", 6: "quarter", 4: "quarter", 3: "eighth",
              2: "eighth", 1: "16th",
            ][d]!
            let dot = [3, 6, 12].contains(d) ? "<dot/>" : ""
            let suffix = "<voice>\(voice)</voice><type>\(type)</type>\(dot)<staff>\(staff)</staff>"
            if active.isEmpty { x += "<note><rest/><duration>\(d)</duration>\(suffix)</note>" }
            for (i, n) in active.enumerated() {
              x += "<note dynamics=\"\(n.velocity*100/90)\">" + (i > 0 ? "<chord/>" : "")
              x += "<pitch>\(pitch(n.p,bar:bar))</pitch><duration>\(d)</duration>"
              var marks = ""
              for kind in ["stop", "start"] where kind == "stop" ? n.t < t : n.end > t + d {
                x += "<tie type=\"\(kind)\"/>"
                marks += "<tied type=\"\(kind)\"/>"
              }
              if n.t == t && !n.articulation.isEmpty {
                marks += "<articulations><\(n.articulation)/></articulations>"
              }
              if let f = n.finger { marks += "<technical><fingering>\(f)</fingering></technical>" }
              if let technique = n.technique, !technique.isEmpty {
                if technique == "harmonic" {
                  marks += "<technical><harmonic><natural/></harmonic></technical>"
                } else if technique == "let-ring" {
                  marks += "<tied type=\"let-ring\"/>"
                } else {
                  marks +=
                    "<technical><other-technical>\(technique.xml)</other-technical></technical>"
                }
              }
              if guitar, let s = n.string {
                marks += "<technical><string>\(s)</string><fret>\(fret(n,s))</fret></technical>"
              }
              x += suffix + "<notations>\(marks)</notations></note>"
            }
            t += d
          }
        }
      }
      x += "</measure>"
    }
    return x
  }

  func midi() -> Data {
    func bytes(_ n: Int, _ count: Int) -> [UInt8] {
      (0..<count).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }
    }
    func variable(_ value: Int) -> [UInt8] {
      var n = value
      var result = [UInt8(n & 127)]
      while n >= 128 {
        n >>= 7
        result.insert(UInt8(n & 127) | 128, at: 0)
      }
      return result
    }
    var track: [UInt8] = [0, 255, 81, 3] + bytes(60_000_000 / bpm, 3)
    track += [0, 255, 88, 4, UInt8(beats), UInt8(meterUnit == 8 ? 3 : 2), 24, 8]

    var events = [(Int, [UInt8])]()
    let list = parts
    for i in audible {
      let channel = channels[i]
      let part = list[i]
      track += [0, 192 + channel, UInt8(programs[part.instrument])]
      track += [0, 176 + channel, 7, UInt8(min(127, part.mix.volume * 127 / 100))]
      track += [0, 176 + channel, 10, UInt8((100 + part.mix.pan) * 127 / 200)]
      track += [0, 176 + channel, 91, UInt8((room ?? 14) * 127 / 100)]
      for source in part.notes {
        let n = performed(source)
        let key = UInt8(n.p)
        let at = max(0, n.t * 120 + Int(Double(n.offset) * 0.008 * Double(bpm)))
        events.append((at, [144 + channel, key, UInt8(n.attack)]))
        if let pressure = n.pressure {
          events.append((at, [160 + channel, key, UInt8(pressure >> 25)]))
        }
        events.append((at + Int(n.gate * 120), [128 + channel, key, 0]))
      }
    }
    events.sort { $0.0 == $1.0 ? $0.1[0] < $1.1[0] : $0.0 < $1.0 }
    var last = 0
    for (time, event) in events {
      track += variable(time - last) + event
      last = time
    }
    track += [0, 255, 47, 0]
    var data = Data("MThd".utf8)
    data.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, 1, 224])
    data.append(contentsOf: "MTrk".utf8)
    data.append(contentsOf: bytes(track.count, 4) + track)
    return data
  }
}
extension Note {
  var attack: Int { min(127, velocity + (articulation == "accent" ? 18 : 0)) }
  var gate: Double {
    Double(d) * (articulation == "staccato" ? 0.45 : articulation == "tenuto" ? 1 : 0.94)
  }
}
