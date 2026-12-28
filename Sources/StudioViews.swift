import AVKit
import PDFKit
import SwiftUI

struct Pages: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> PDFView {
    let view = PDFView()
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.autoScales = true
    return view
  }
  func updateNSView(_ view: PDFView, context: Context) {
    if view.document?.documentURL != url {
      view.document = PDFDocument(url: url)
      view.autoScales = true
    }
  }
}

struct PartStrip: View {
  @ObservedObject var e: Editor
  var body: some View {
    HStack(spacing: 8) {
      Menu {
        ForEach(instruments.indices, id: \.self) { i in
          Button(instruments[i]) { e.report { try e.addPart(i) } }
        }
      } label: {
        Image(systemName: "plus").frame(width: 20)
      }.menuStyle(.borderlessButton).fixedSize().help("New part")
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(Array(e.score.parts.enumerated()), id: \.offset) { i, part in
            Button {
              e.report { try e.focus(i) }
            } label: {
              HStack(spacing: 5) {
                if part.mix.mute { Image(systemName: "speaker.slash.fill") }
                Text("\(i+1)  " + instruments[part.instrument])
              }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).padding(
                .vertical, 4
              )
              .foregroundStyle(i == e.score.index ? teal : ink.opacity(0.7))
              .background(i == e.score.index ? teal.opacity(0.1) : Color.clear, in: Capsule())
            }.buttonStyle(.plain)
          }
        }
      }
      if e.proofBusy { ProgressView().controlSize(.small) }
      Button {
        e.proofScore()
      } label: {
        Label(
          e.proof == nil ? "Pages" : "Edit", systemImage: e.proof == nil ? "doc.richtext" : "pencil"
        )
      }.disabled(e.proofBusy).help("Engrave all parts in MuseScore")
    }.padding(.horizontal, 16).frame(height: 35)
  }
}

struct Mixer: View {
  @ObservedObject var e: Editor
  @State private var removing = false
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      Text("Ensemble").font(.custom("Baskerville", size: 24))
      ForEach(Array(e.score.parts.enumerated()), id: \.offset) { i, p in
        Button {
          e.report { try e.focus(i) }
        } label: {
          HStack {
            Image(systemName: i == e.score.index ? "checkmark.circle.fill" : "circle")
            Text(instruments[p.instrument])
            Spacer()
            Text(p.mix.mute ? "Muted" : p.mix.solo ? "Solo" : "\(p.mix.volume)%").monospacedDigit()
          }.foregroundStyle(i == e.score.index ? teal : ink)
        }.buttonStyle(.plain)
      }
      Divider()
      Text("Part \(e.score.index+1) · " + instruments[e.score.instrument]).font(.headline)
      HStack {
        Toggle("Mute", isOn: e.mixField(\.mute))
        Toggle("Solo", isOn: e.mixField(\.solo))
      }.toggleStyle(.button)
      Stepper(
        "Level   \((e.score.mix ?? Mix()).volume)%", value: e.mixField(\.volume), in: 0...120,
        step: 5)
      Stepper(
        "Pan   \((e.score.mix ?? Mix()).pan)", value: e.mixField(\.pan), in: -100...100, step: 5)
      if e.score.parts.count > 1 {
        Button("Remove part…", role: .destructive) { removing = true }.confirmationDialog(
          "Remove this part and its notes?", isPresented: $removing
        ) {
          Button("Remove part", role: .destructive) {
            e.edit { score in
              var list = score.parts
              list.remove(at: score.index)
              score.setParts(list, focus: 0)
            }
          }
        }
      }
      Divider()
      Text("Performance").font(.headline)
      Stepper(
        "Hall   \(e.score.room ?? 14)%",
        value: Binding(get: { e.score.room ?? 14 }, set: { v in e.edit { $0.room = v } }),
        in: 0...100, step: 2)
      Stepper(
        "Phrasing   \(e.score.expression ?? 0)%",
        value: Binding(
          get: { e.score.expression ?? 0 }, set: { v in e.edit { $0.expression = v } }),
        in: 0...100, step: 5)
      Text("Phrasing shapes velocity and timing in four-bar arcs. It leaves written rhythm intact.")
        .font(.caption).foregroundStyle(.secondary)
      Button("Record live mix…") {
        if let url = e.target("wav") { e.report { try e.play(from: 0, capture: url) } }
      }.buttonStyle(.borderedProminent)
    }
  }
}
struct ClipOptions: View {
  @ObservedObject var e: Editor
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Toggle("Speak destination first", isOn: $e.cue)
      if e.cue {
        Text(
          "Say “Bar three, second voice”, pause for a second, then sing. Check the result before placing."
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      DisclosureGroup("Transcription options") {
        VStack(alignment: .leading, spacing: 9) {
          Picker("Source", selection: $e.stem) {
            Text("Full mix").tag("mix")
            Text("Vocals").tag("vocals")
            Text("Without vocals").tag("backing")
            Text("Bass").tag("bass")
            Text("Other instruments").tag("other")
          }
          if e.stem != "mix" { Text("Demucs · Select up to two minutes per pass.").font(.caption) }
          if e.mono {
            Picker("Model", selection: $e.pitchTrack) {
              Text("Basic Pitch").tag(false)
              Text("pYIN").tag(true)
            }
          } else {
            Stepper(
              "Split into \(e.split) voices",
              value: Binding(
                get: { e.split },
                set: {
                  e.split = $0
                  e.requantize()
                }), in: 1...4)
          }
          if e.media != nil {
            Text("Choose Analyze to apply source or model changes.").font(.caption).foregroundStyle(
              .secondary)
          }
        }.padding(.top, 6)
      }
    }.disabled(e.busy || e.recording)
  }
}
struct ClipTransport: View {
  @ObservedObject var e: Editor
  var body: some View {
    HStack {
      Button {
        e.loop()
      } label: {
        Image(systemName: e.repeatRange ? "stop.fill" : "repeat")
      }.help("Loop selected source range")
      Picker("Speed", selection: $e.rate) {
        ForEach([0.5, 0.75, 1, 1.25], id: \.self) { v in Text(String(format: "%g×", v)).tag(v) }
      }.labelsHidden().onChange(of: e.rate) { _, value in
        if e.player.rate > 0 { e.player.rate = Float(value) }
      }
      Button("Mark in") {
        let t = e.player.currentTime().seconds
        if t.isFinite { e.start = max(0, t) }
      }.help("Set start to playhead")
      Button("Out") {
        let t = e.player.currentTime().seconds
        if t.isFinite { e.length = max(1, t - e.start) }
      }.help("End range at playhead")
    }.controlSize(.small)
  }
}

extension Inspector {
  func pressureControl(_ n: Note) -> some View {
    let pressure = Int(n.pressure ?? 0) * 100 / Int(UInt32.max)
    let value = Binding<Int>(
      get: { pressure },
      set: { pct in
        let v = UInt32((pct * Int(UInt32.max) + 99) / 100)
        e.modify { $0.pressure = v }
      })
    return Stepper("MIDI pressure \(pressure)%", value: value, in: 0...100, step: 5)
  }
}
