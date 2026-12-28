import CoreText
import SwiftUI

let ink = Color(red: 0.13, green: 0.15, blue: 0.16)
let paper = Color(red: 1, green: 0.994, blue: 0.967)
let teal = Color(red: 0.02, green: 0.40, blue: 0.36)
let clay = Color(red: 0.76, green: 0.32, blue: 0.18)
private let music = CTFontCreateWithName("Bravura" as CFString, 40, nil)
private func glyph(_ code: Int, _ x: Double, _ y: Double, _ scale: Double = 1) -> Path {
  var char = UniChar(code)
  var g: CGGlyph = 0
  CTFontGetGlyphsForCharacters(music, &char, &g, 1)
  var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: x, ty: y)
  guard let path = CTFontCreatePathForGlyph(music, g, &transform) else { return Path() }
  return Path(path)
}
private let naturals = [0, 2, 4, 5, 7, 9, 11]
func step(_ p: Int) -> Int { p / 12 * 7 + [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6][p % 12] }

struct Staff: View {
  @ObservedObject var e: Editor
  let row: Int
  let width: Double
  var s: Score { e.score }
  var showTab: Bool { s.guitar && e.tab }
  var height: Double { showTab || s.piano ? 245 : 162 }
  var base: Int { step(s.guitar ? 52 : s.instrument == 4 ? 43 : 64) }
  var per: Int { width > 990 ? 4 : width > 715 ? 3 : 2 }
  var first: Int { row * per }
  var margin: Double { 78 + Double(abs(s.key(first))) * 9 }
  var w: Double { (width - margin) / Double(per) }
  var local: [Note] { s.notes.filter { $0.t < (first + per) * s.span && $0.end > first * s.span } }
  // Split at the barline and at representable durations. Keep a shared ID for editing.
  var segments: [Note] {
    var pieces = [Note]()
    for original in local {
      var pos = max(original.t, first * s.span)
      while pos < min(original.end, (first + per) * s.span) {
        var n = original
        let available = min(original.end - pos, s.span - pos % s.span)
        n.t = pos
        n.d = [16, 12, 8, 6, 4, 3, 2, 1].first { $0 <= available }!
        if pos != original.t { n.articulation = "" }
        pieces.append(n)
        pos += n.d
      }
    }
    return pieces
  }
  func x(_ t: Int) -> Double {
    let b = t / s.span - first
    return margin + Double(b) * w + 20 + Double(t % s.span) / Double(s.span) * (w - 27)
  }
  func y(_ n: Note) -> Double {
    let lower = s.piano && n.stave == 2
    let flat = s.key(n.t / s.span) < 0 && pitches[n.p % 12].count > 1
    return (lower ? 194 : 92) - Double(step(n.p) + (flat ? 1 : 0) - (lower ? step(43) : base)) * 5
  }
  func click(_ point: CGPoint) {
    let col = Int(floor((point.x - margin) / w))
    let b = first + col
    guard col >= 0, col < per, b < s.bars else { return }
    let rel = (point.x - margin - 20 - Double(col) * w) / (w - 27) * Double(s.span)
    let t = b * s.span + min(s.span - 1, max(0, Int(rel.rounded())))
    let isTab = showTab && point.y > 126
    let string = min(6, max(1, Int(((point.y - 144) / 12).rounded()) + 1))
    let hit = segments.min { a, b in
      func dist(_ n: Note) -> Double {
        hypot(x(n.t) - point.x, (isTab ? 144 + Double((n.string ?? 0) - 1) * 12 : y(n)) - point.y)
      }
      return dist(a) < dist(b)
    }
    if let hit, abs(x(hit.t) - point.x) < 10,
      isTab ? hit.string == string : abs(y(hit) - point.y) < 8
    {
      if let original = local.first(where: { $0.id == hit.id }) { e.choose(original) }
      return
    }
    e.go(t)
    if e.writing {
      if isTab {
        e.enter(s.tuning[string - 1] + s.capo)
      } else {
        let lower = s.piano && point.y > 123
        let line = (lower ? step(43) : base) + Int((((lower ? 194 : 92) - point.y) / 5).rounded())
        guard line >= 0 else { return }
        let natural = line / 7 * 12 + naturals[line % 7]
        let key = s.key(b)
        let altered = (key < 0 ? [11, 4, 9, 2, 7, 0, 5] : [5, 0, 7, 2, 9, 4, 11]).prefix(abs(key))
        e.enter(
          natural + (altered.contains(natural % 12) ? (key < 0 ? -1 : 1) : 0),
          staff: s.piano ? (lower ? 2 : 1) : nil)
      }
    }
  }
  var body: some View {
    Canvas { c, _ in
      func line(
        _ x: Double, _ y: Double, _ x2: Double, _ y2: Double, _ size: Double = 0.85,
        _ color: Color = ink
      ) {
        var p = Path()
        p.move(to: CGPoint(x: x, y: y))
        p.addLine(to: CGPoint(x: x2, y: y2))
        c.stroke(p, with: .color(color), lineWidth: size)
      }
      func label(
        _ text: String, _ x: Double, _ y: Double, _ size: Double, _ color: Color = ink,
        _ bold: Bool = false
      ) {
        c.draw(
          Text(text).font(
            .system(size: size, weight: bold ? .semibold : .regular, design: .rounded)
          ).foregroundColor(color), at: CGPoint(x: x, y: y))
      }
      func mark(_ code: Int, _ x: Double, _ y: Double, _ scale: Double = 1, _ color: Color = ink) {
        c.fill(glyph(code, x, y, scale), with: .color(color))
      }
      let count = min(per, s.bars - first)
      let end = margin + Double(count) * w
      guard count > 0 else { return }
      let notes = segments.sorted { $0.t < $1.t }
      let ends = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0.end) })
      let endY: Double = showTab ? 204 : s.piano ? 194 : 92
      for col in 0..<count {
        let b = first + col
        let left = margin + Double(col) * w
        let here = e.cursor / s.span == b
        if here {
          c.fill(
            Path(
              roundedRect: CGRect(x: left + 1, y: 32, width: w - 2, height: endY - 16),
              cornerRadius: 5), with: .color(teal.opacity(0.055)))
        }
        label(String(b + 1), left + 6, 20, 11, here ? teal : ink.opacity(0.52), here)
        if col > 0 && s.key(b) != s.key(b - 1) {
          let key = s.key(b)
          label(
            key == 0 ? "♮" : String(abs(key)) + (key < 0 ? "♭" : "♯"), left + 33, 20, 12, teal, true
          )
        }
        for staff in 1...(s.piano ? 2 : 1) {
          let inside = notes.filter { $0.t / s.span == b && (!s.piano || $0.stave == staff) }
          let dy: Double = staff == 1 ? 0 : 102
          if inside.isEmpty {
            mark(0xE4E3, left + w / 2 - 6, 62 + dy)
            continue
          }
          let voices = Set(inside.map(\.v))
          for v in voices {
            let sy = dy + 72 + (voices.count == 1 ? 0 : v % 2 == 0 ? 18 : -18)
            var pos = b * s.span
            let layer = inside.filter { $0.v == v }
            while pos < (b + 1) * s.span {
              if let until = layer.filter({ $0.t <= pos && $0.end > pos }).map(\.end).max() {
                pos = until
                continue
              }
              let gap = (layer.first { $0.t > pos }?.t ?? (b + 1) * s.span) - pos
              let length = [8, 4, 2, 1].first { $0 <= gap }!
              let code = [8: 0xE4E4, 4: 0xE4E5, 2: 0xE4E6, 1: 0xE4E7][length]!
              mark(code, x(pos) - 5, sy, 0.9, ink.opacity(0.72))
              pos += length
            }
          }
        }
        line(left + w, 52, left + w, endY)
        if b == s.bars - 1 {
          line(left + w - 5, 52, left + w - 5, endY, 1.5)
          line(left + w, 52, left + w, endY, 3)
        }
      }
      for i in 0...4 {
        let a = 52 + Double(i) * 10
        line(0, a, end, a)
      }
      line(0, 52, 0, endY)
      mark(s.instrument == 4 ? 0xE062 : s.guitar ? 0xE052 : 0xE050, 8, s.instrument == 4 ? 62 : 82)
      if s.piano {
        for i in 0...4 {
          let a = 154 + Double(i) * 10
          line(0, a, end, a)
        }
        mark(0xE062, 8, 164)
      }
      for staff in 1...(s.piano ? 2 : 1) {
        let dy: Double = staff == 1 ? 0 : 102
        let key = s.key(first)
        let ys = key < 0 ? [72, 57, 77, 62, 82, 67, 87] : [52, 67, 47, 62, 77, 57, 72]
        for i in 0..<abs(key) {
          mark(
            key < 0 ? 0xE260 : 0xE262, 40 + 9 * Double(i),
            dy + Double(ys[i]) + ((staff == 2 || s.instrument == 4) ? 10 : 0), 0.87)
        }
        if row == 0 {
          for (i, c) in String(s.beats).enumerated() {
            mark(
              0xE080 + c.wholeNumberValue!, margin - 23 + 11 * Double(i) - (s.beats >= 10 ? 6 : 0),
              62 + dy)
          }
          mark(0xE080 + s.meterUnit, margin - 23, 82 + dy)
        }
      }
      if showTab {
        for i in 0...5 {
          let a = 144 + Double(i) * 12
          line(0, a, end, a, 0.75, ink.opacity(0.83))
        }
        mark(0xE06D, 13, 174, 1.15)
      }
      let at = e.head >= 0 ? e.head : e.cursor
      if at / s.span >= first && at / s.span < first + count {
        line(x(at), 34, x(at), endY + 13, 1.45, teal.opacity(0.65))
        c.fill(
          Path(ellipseIn: CGRect(x: x(at) - 3, y: 30, width: 6, height: 6)), with: .color(teal))
      }
      if e.panel == 0 && e.previewClip {
        for n in e.clip
        where (n.t + e.cursor) / s.span >= first && (n.t + e.cursor) / s.span < first + count {
          var ghost = n
          ghost.t += e.cursor
          let yy = y(ghost)
          let xx = x(ghost.t)
          mark(0xE0A4, xx - 6, yy, 1, teal.opacity(0.5))
          line(xx + 5, yy, xx + 5, yy - 28, 1.1, teal.opacity(0.5))
        }
      }
      var accidentals = [Int: Int]()
      var groups = [Int: [Note]]()
      for n in notes where n.d == 2 && n.t >= first * s.span {
        groups[(n.t / 4) * 10 + n.v, default: []].append(n)
      }
      for n in notes {
        let start = max(n.t, first * s.span)
        let xx = x(start)
        let yy = y(n)
        let color = n.id == e.selected ? teal : (n.confidence ?? 1) < 0.45 ? clay : ink
        if n.id == e.selected {
          c.fill(
            Path(ellipseIn: CGRect(x: xx - 12, y: yy - 12, width: 24, height: 24)),
            with: .color(teal.opacity(0.16)))
        }
        let dy: Double = s.piano && n.stave == 2 ? 102 : 0
        if yy <= 42 + dy || yy >= 102 + dy {
          for a in stride(
            from: yy < 52 + dy ? 42 + dy : 102 + dy, through: yy, by: yy < 52 + dy ? -10 : 10)
          {
            line(xx - 10, a, xx + 10, a, 1.1)
          }
        }
        let key = s.key(start / s.span)
        let alteration = pitches[n.p % 12].count > 1 ? (key < 0 ? -1 : 1) : 0
        let natural = (n.p - alteration) % 12
        let affected = (key < 0 ? [11, 4, 9, 2, 7, 0, 5] : [5, 0, 7, 2, 9, 4, 11]).prefix(abs(key))
        let address = start / s.span * 256 + (n.p - alteration) + (dy > 0 ? 128 : 0)
        let previous = accidentals[address] ?? (affected.contains(natural) ? (key < 0 ? -1 : 1) : 0)
        if previous != alteration { mark(0xE261 + alteration, xx - 17, yy, 0.84, color) }
        accidentals[address] = alteration
        if let finger = n.finger { label(String(finger), xx + 10, yy - 14, 10, teal) }
        if let technique = n.technique, !technique.isEmpty {
          label(
            ["hammer-on": "H", "pull-off": "P", "slide": "↗", "harmonic": "◇", "let-ring": "l.r."][
              technique] ?? "", xx, showTab ? 132 : yy + 17, 10, ink)
        }
        mark(
          n.d >= 16 ? 0xE0A2 : n.d >= 8 ? 0xE0A3 : 0xE0A4, xx - (n.d >= 16 ? 8 : 6), yy, 1, color)
        if [3, 6, 12].contains(n.d) { mark(0xE1E7, xx + 9, yy - 2, 0.92, color) }
        let down = n.v % 2 == 0
        let sign: Double = down ? 1 : -1
        let stem = xx - sign * 5.55
        if n.d < 16 {
          let pair = (groups[(n.t / 4) * 10 + n.v] ?? []).sorted { $0.t < $1.t }
          let beamed = n.d == 2 && pair.count == 2 && pair[1].t - pair[0].t == 2
          let tip = yy + sign * 32
          line(stem, yy, stem, tip, 1.2, color)
          if beamed {
            if n.id == pair[0].id {
              line(stem, tip, x(pair[1].t) - sign * 5.55, y(pair[1]) + sign * 32, 4.6)
            }
          } else if n.d < 4 {
            mark((down ? 0xE241 : 0xE240) + (n.d == 1 ? 2 : 0), stem, tip, 0.92, color)
          }
        }
        if !n.articulation.isEmpty {
          mark(
            n.articulation == "accent" ? 0xE4A0 : n.articulation == "tenuto" ? 0xE4A4 : 0xE4A2,
            xx - 3, yy - sign * 13, 0.8, color)
        }
        if n.end < (ends[n.id] ?? n.end) {
          var tie = Path()
          tie.move(to: CGPoint(x: xx + 5, y: yy + 5))
          tie.addQuadCurve(
            to: CGPoint(x: min(end, x(n.end) - 6), y: yy + 5),
            control: CGPoint(x: (xx + min(end, x(n.end))) / 2, y: yy + 19))
          c.stroke(tie, with: .color(color), lineWidth: 1.2)
        }
        if showTab {
          let fy = 144 + Double((n.string ?? 1) - 1) * 12
          c.fill(Path(CGRect(x: xx - 8, y: fy - 6, width: 16, height: 12)), with: .color(paper))
          label(
            n.string.map { String(s.fret(n, $0)) } ?? "?", xx, fy, 13,
            n.string == nil ? clay : color, true)
        }
      }
    }.frame(width: width, height: height).contentShape(Rectangle()).onTapGesture { click($0) }
  }
}

struct Manuscript: View {
  @ObservedObject var e: Editor
  var body: some View {
    GeometryReader { geo in
      let w = max(610, min(1120, (geo.size.width - 46) / e.zoom - 96))
      let per = w > 990 ? 4 : w > 715 ? 3 : 2
      let rows = (e.score.bars + per - 1) / per
      let h = Double(rows) * ((e.score.guitar && e.tab) || e.score.piano ? 245 : 162) + 198
      ScrollViewReader { proxy in
        ScrollView([.vertical, .horizontal]) {
          VStack(spacing: 0) {
            Text(e.score.title).font(.custom("Baskerville", size: 38)).lineLimit(1).padding(
              .top, 40)
            Text(e.score.composer).font(.custom("Baskerville-Italic", size: 18)).frame(height: 26)
            HStack {
              Text(instruments[e.score.instrument]).font(.custom("Baskerville-Italic", size: 17))
              Spacer()
              Text("♩ = \(e.score.bpm)").font(.custom("Baskerville", size: 17))
            }.padding(.top, 13)
            LazyVStack(spacing: 0) {
              ForEach(0..<rows, id: \.self) { row in Staff(e: e, row: row, width: w).id(row) }
            }
            Spacer(minLength: 20)
          }.foregroundStyle(ink).frame(width: w, height: h, alignment: .top).padding(
            .horizontal, 48
          )
          .background(paper).shadow(color: .black.opacity(0.13), radius: 6, y: 2)
          .scaleEffect(e.zoom, anchor: .topLeading).frame(
            width: (w + 96) * e.zoom, height: h * e.zoom, alignment: .topLeading
          )
          .padding(21).frame(minWidth: geo.size.width)
        }.onChange(of: (e.head >= 0 ? e.head : e.cursor) / e.score.span / per) { _, r in
          proxy.scrollTo(r)
        }
      }
    }.background(Color(red: 0.9, green: 0.9, blue: 0.88))
  }
}

struct DurationIcon: View {
  let index: Int
  var body: some View {
    let path = glyph([0xE1D2, 0xE1D3, 0xE1D5, 0xE1D7, 0xE1D9][index], 0, 0, 0.47)
    let bounds = path.boundingRect
    path.offsetBy(dx: 10 - bounds.midX, dy: 11 - bounds.midY).fill().frame(width: 20, height: 22)
  }
}
