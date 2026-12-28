import AVKit
import SwiftUI

@main struct NotaBene: App {
  init() {
    if let font = Bundle.main.url(forResource: "Bravura", withExtension: "otf") {
      CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
    }
  }
  var body: some Scene {
    Window("Nota Bene", id: "main") { Workspace(e: studio).frame(minWidth: 1000, minHeight: 665) }
      .defaultSize(width: 1310, height: 880)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button("New Score…") { if studio.confirmChange() { studio.changeProject(Score()) } }
            .keyboardShortcut("n")
          Button("Open…") { studio.open() }.keyboardShortcut("o")
          Button("Open Example…") { if studio.confirmChange() { studio.changeProject(.study) } }
          Button("Import Audio or Video…") { studio.importMedia() }.keyboardShortcut("i")
        }
        CommandGroup(replacing: .saveItem) {
          Button("Save…") { studio.save() }.keyboardShortcut("s")
          Button("Save As…") { studio.save(true) }.keyboardShortcut(
            "s", modifiers: [.command, .shift])
          Menu("Export") { Exports(e: studio) }
        }
        CommandGroup(replacing: .undoRedo) {
          Button("Undo") { studio.report { try studio.undo() } }.keyboardShortcut("z")
          Button("Redo") { studio.report { try studio.undo(true) } }.keyboardShortcut(
            "z", modifiers: [.command, .shift])
        }
        CommandMenu("Score") {
          Button("Write Notes") { studio.writing.toggle() }.keyboardShortcut("n", modifiers: [])
          Button("Play or Stop") { studio.togglePlay() }.keyboardShortcut(.space, modifiers: [])
          Button("Record or Stop") { if !studio.busy { studio.record() } }.keyboardShortcut(
            "r", modifiers: [.command])
          Button("Delete Selected Note") { studio.remove() }.keyboardShortcut(
            .delete, modifiers: [])
          Button("Append Measure") { studio.edit { $0.bars += 1 } }.keyboardShortcut("b")
          Button("Increase Pitch") { studio.modify { $0.p += 1 } }.keyboardShortcut(
            .upArrow, modifiers: [])
          Button("Decrease Pitch") { studio.modify { $0.p -= 1 } }.keyboardShortcut(
            .downArrow, modifiers: [])
          Button("Advance") { studio.go(studio.cursor + studio.duration) }.keyboardShortcut(
            .rightArrow, modifiers: [])
          Button("Back") { studio.go(studio.cursor - studio.duration) }.keyboardShortcut(
            .leftArrow, modifiers: [])
        }
      }
  }
}
extension Editor {
  func togglePlay() {
    if playing { stop() } else { report { try play(from: cursor) } }
  }
  func field<T>(_ path: WritableKeyPath<Score, T>) -> Binding<T> {
    Binding(
      get: { self.score[keyPath: path] }, set: { value in self.edit { $0[keyPath: path] = value } })
  }
}
struct Exports: View {
  let e: Editor
  var body: some View {
    Button("Record Live Mix as WAV…") {
      if let url = e.target("wav") { e.report { try e.play(from: 0, capture: url) } }
    }
    Divider()
    ForEach(["musicxml", "mid", "pdf", "svg", "wav", "flac", "mp3"], id: \.self) { ext in
      Button(ext == "mid" ? "MIDI" : ext == "musicxml" ? "MusicXML" : ext.uppercased()) {
        e.export(ext)
      }
    }
  }
}
struct Workspace: View {
  @ObservedObject var e: Editor
  @State var sidebar = true
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 13) {
        Text("Nota Bene").font(.custom("Baskerville-Italic", size: 23))
        Divider()
        Button {
          e.report { try e.undo() }
        } label: {
          Image(systemName: "arrow.uturn.backward")
        }.disabled(e.past.isEmpty).help("Undo")
        Button {
          e.report { try e.undo(true) }
        } label: {
          Image(systemName: "arrow.uturn.forward")
        }.disabled(e.future.isEmpty).help("Redo")
        Spacer()
        Button {
          e.stop()
          e.go(0)
        } label: {
          Image(systemName: "backward.end.fill")
        }.help("Return to start")
        Button {
          e.togglePlay()
        } label: {
          Image(systemName: e.playing ? "stop.fill" : "play.fill").foregroundStyle(.white).frame(
            width: 34, height: 34
          ).background(teal, in: Circle())
        }.help("Play from cursor · Space")
        Button {
          sidebar = true
          e.record()
        } label: {
          Image(systemName: e.recording ? "stop.circle.fill" : "record.circle").font(
            .system(size: 22)
          ).foregroundStyle(.red).frame(width: 26, height: 26)
        }.disabled(e.busy).help("Record a phrase · ⌘R")
        Stepper("♩ \(e.score.bpm)", value: e.field(\.bpm), in: 20...300).fixedSize().frame(
          width: 78
        )
        .monospacedDigit()
        Spacer()
        Button {
          e.save()
        } label: {
          Image(systemName: "square.and.arrow.down")
        }.help("Save score")
        Menu {
          Exports(e: e)
        } label: {
          Label("Export", systemImage: "square.and.arrow.up")
        }.fixedSize().menuStyle(.borderlessButton)
        Button {
          sidebar.toggle()
        } label: {
          Image(systemName: "sidebar.right")
        }.help("Toggle inspector")
      }.font(.system(size: 15)).buttonStyle(.plain).padding(.horizontal, 20).frame(height: 53)
      Divider()
      HStack(spacing: 0) {
        VStack(spacing: 0) {
          EntryToolbar(e: e)
          Divider()
          Manuscript(e: e)
        }
        if sidebar {
          Divider()
          Inspector(e: e).frame(width: 290)
        }
      }
      Divider()
      HStack {
        Text(e.location).fontWeight(.medium)
        Divider().frame(height: 14)
        Text(e.status).foregroundStyle(.secondary).lineLimit(2).help(e.status)
        Spacer()
        Toggle("MCP", isOn: $e.bridgeOn).toggleStyle(.switch).controlSize(.mini).help(
          "Allow local assistant tools")
        Button {
          e.zoom = max(0.75, e.zoom - 0.1)
        } label: {
          Image(systemName: "minus")
        }
        Button("\(Int((e.zoom*100).rounded()))%") { e.zoom = 1 }.monospacedDigit()
        Button {
          e.zoom = min(2, e.zoom + 0.1)
        } label: {
          Image(systemName: "plus")
        }
      }.buttonStyle(.plain).font(.system(size: 11)).padding(.horizontal, 16).frame(height: 34)
    }.background(Color(white: 0.975)).tint(teal).preferredColorScheme(.light)
  }
}

struct Inspector: View {
  @ObservedObject var e: Editor
  @State var replace = false
  var body: some View {
    VStack(spacing: 0) {
      Picker("", selection: $e.panel) {
        Text("Clip").tag(0)
        Text("Note").tag(1)
        Text("Score").tag(2)
      }.pickerStyle(.segmented).labelsHidden().padding(12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if e.panel == 0 { clipboard }
          if e.panel == 1 { properties }
          if e.panel == 2 { settings }
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.background(Color(white: 0.98))
  }
  func heading(_ text: String) -> some View { Text(text).font(.custom("Baskerville", size: 24)) }
  var destination: some View {
    VStack(alignment: .leading, spacing: 9) {
      Stepper(
        "Bar \(e.bar) of \(e.score.bars)",
        value: Binding(get: { e.bar }, set: { e.go(($0 - 1) * e.score.span) }), in: 1...e.score.bars
      )
      Stepper(
        "Beat \(String(format:"%g",Double(e.cursor%e.score.span)/4+1))",
        value: Binding(get: { e.cursor }, set: { e.go($0) }), in: 0...(e.score.length - 1))
      Picker("Voice", selection: $e.voice) {
        ForEach(1...4, id: \.self) { Text(String($0)).tag($0) }
      }.pickerStyle(.segmented)
    }
  }
  func clipButton(_ n: Note) -> some View {
    let confidence: Double = n.confidence ?? 0
    let percent = String(Int(confidence * 100)) + "%"
    return Button {
      e.stop()
      e.seek(n.source ?? 0)
      e.player.play()
    } label: {
      VStack {
        Text(spelling(n.p)).bold()
        Text(percent).font(.caption2)
      }
    }.foregroundStyle(confidence < 0.45 ? clay : teal).contextMenu {
      Button("Raise semitone") { e.adjust(n, by: 1) }
      Button("Lower semitone") { e.adjust(n, by: -1) }
      Button("Raise octave") { e.adjust(n, by: 12) }
      Button("Lower octave") { e.adjust(n, by: -12) }
      Button("Remove from take") { e.adjust(n, by: nil) }
    }.help("Click to hear source. Secondary click to correct pitch or remove.")

  }
  @ViewBuilder var clipboard: some View {
    heading("Voice clipboard")
    Text("Sing a phrase or bring in a recording. Review the notes before placing them.")
      .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    HStack {
      Button {
        e.record()
      } label: {
        Label(e.recording ? "Stop" : "Record", systemImage: e.recording ? "stop.fill" : "mic.fill")
          .frame(maxWidth: .infinity)
      }.buttonStyle(.borderedProminent).tint(e.recording ? .red : teal)
      Button {
        e.importMedia()
      } label: {
        Label("Import", systemImage: "folder").frame(maxWidth: .infinity)
      }.disabled(e.recording)
    }.controlSize(.large).disabled(e.busy)
    Picker("", selection: $e.mono) {
      Text("Melody").tag(true)
      Text("Polyphonic").tag(false)
    }.pickerStyle(.segmented).labelsHidden().disabled(e.busy).onChange(of: e.mono) { _, _ in
      if e.media != nil && !e.busy { e.analyze() }
    }
    if let url = e.media {
      Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.caption)
      VideoPlayer(player: e.player).frame(height: 138).clipShape(RoundedRectangle(cornerRadius: 7))
      HStack {
        TextField("From", value: $e.start, format: .number)
        Text("for")
        TextField("Length", value: $e.length, format: .number)
        Text("sec")
        Button("Analyze") { e.analyze() }.disabled(e.busy)
      }.help("Start and length in seconds. Up to 10 minutes per pass.")
      if e.busy { ProgressView("Transcribing…").controlSize(.small) }
      if !e.clip.isEmpty {
        HStack {
          Button {
            e.stop()
            e.audition(e.clip)
          } label: {
            Label("Listen", systemImage: "play.fill")
          }
          Picker("Grid", selection: $e.grid) {
            Text("1/4").tag(4)
            Text("1/8").tag(2)
            Text("1/16").tag(1)
          }.onChange(of: e.grid) { _, _ in e.requantize() }
        }
        Toggle("Share clip audio over MCP", isOn: $e.shareAudio).help(
          "Allow audio requests up to 12 seconds at a time from the analyzed range. Resets on each analysis."
        )
        Text("\(e.clip.count) notes · Click to hear source").font(.caption).foregroundStyle(
          .secondary)
        ScrollView(.horizontal) {
          LazyHStack {
            ForEach(e.clip) { n in clipButton(n) }
          }.padding(.vertical, 3)
        }
      }
    }
    Divider()
    Text("Insert at").font(.headline)
    destination
    if !e.clip.isEmpty {
      Toggle("Replace overlapping notes", isOn: $replace)
      Button {
        e.report {
          try e.place(replace)
          replace = false
        }
      } label: {
        Text("Place \(e.clip.count) notes").frame(maxWidth: .infinity)
      }.buttonStyle(.borderedProminent).controlSize(.large)
    } else {
      Text("Try saying to your assistant").font(.caption).foregroundStyle(.secondary).padding(
        .top, 8)
      Text("“Put this in bar three, second voice.”").font(.custom("Baskerville-Italic", size: 19))
        .fixedSize(horizontal: false, vertical: true)
    }
  }
  @ViewBuilder var properties: some View {
    if let n = e.note {
      heading(spelling(n.p))
      Text(e.location).foregroundStyle(.secondary)
      Stepper(
        "MIDI key \(n.p)", value: Binding(get: { n.p }, set: { p in e.modify { $0.p = p } }),
        in: 21...108)
      Stepper(
        "Length   \(n.d)/16", value: Binding(get: { n.d }, set: { d in e.modify { $0.d = d } }),
        in: 1...64)
      Picker(
        "Voice",
        selection: Binding(
          get: { n.v },
          set: { v in
            e.voice = v
            e.modify { $0.v = v }
          })
      ) { ForEach(1...4, id: \.self) { Text(String($0)).tag($0) } }
      if e.score.guitar {
        Picker(
          "Position",
          selection: Binding(get: { n.string ?? 0 }, set: { s in e.modify { $0.string = s } })
        ) {
          if n.string == nil { Text("Unassigned").tag(0) }
          ForEach(e.score.positions(n), id: \.self) { s in
            Text("String \(s) · fret \(e.score.fret(n,s))").tag(s)
          }
        }
      }
      Divider()
      heading("Performance")
      Stepper(
        "Velocity   \(n.velocity)",
        value: Binding(get: { n.velocity }, set: { v in e.modify { $0.velocity = v } }), in: 1...127
      )
      Stepper(
        "Timing   \(n.offset) ms",
        value: Binding(get: { n.offset }, set: { v in e.modify { $0.offset = v } }), in: -500...500,
        step: 5)
      Picker(
        "Articulation",
        selection: Binding(get: { n.articulation }, set: { v in e.modify { $0.articulation = v } })
      ) {
        ForEach(["", "accent", "tenuto", "staccato"], id: \.self) {
          Text($0.isEmpty ? "Normal" : $0.capitalized).tag($0)
        }
      }
      if let t = n.source { Button("Listen at \(t,specifier:"%.2f") s") { e.listen(n) } }
      Button("Delete note", role: .destructive) { e.remove() }
    } else {
      heading("Note entry")
      Text(
        "Select a note, or press N and click the staff to write. Use ↑ and ↓ for semitones, ← and → to move by the chosen duration."
      ).fixedSize(horizontal: false, vertical: true)
      destination
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
        ForEach(60..<72, id: \.self) { p in Button(spelling(p)) { e.enter(p) } }
      }
    }
    Toggle("Solo current voice", isOn: $e.solo)
  }
  @ViewBuilder var settings: some View {
    heading("Manuscript")
    TextField("Title", text: e.field(\.title))
    TextField("Composer", text: e.field(\.composer))
    Picker("Instrument", selection: e.field(\.instrument)) {
      ForEach(instruments.indices, id: \.self) { i in Text(instruments[i]).tag(i) }
    }
    Stepper("Meter   \(e.score.beats)/4", value: e.field(\.beats), in: 2...7)
    Stepper("Measures   \(e.score.bars)", value: e.field(\.bars), in: 1...2048)
    if e.score.guitar {
      Divider()
      heading("Guitar")
      Stepper("Capo   \(e.score.capo)", value: e.field(\.capo), in: 0...12)
      DisclosureGroup("Tuning") {
        ForEach(0..<6, id: \.self) { i in
          Stepper(
            "String \(i+1)   \(spelling(e.score.tuning[i]))",
            value: Binding(get: { e.score.tuning[i] }, set: { v in e.edit { $0.tuning[i] = v } }),
            in: 20...88)
        }
      }
    }
    Divider()
    heading("Sound")
    Toggle("MIDI step entry", isOn: $e.midiEntry).onChange(of: e.midiEntry) { _, on in
      if on { e.sound.openInput() }
    }
    if e.midiEntry {
      Text("Route your controller to Nota Bene • Step Entry. Each key advances one duration.").font(
        .caption)
    }
    Picker("Audio Unit", selection: $e.plugin) {
      Text("Built-in").tag(-1)
      ForEach(e.sound.plugins.indices, id: \.self) { i in Text(e.sound.plugins[i].name).tag(i) }
    }.onChange(of: e.plugin) { _, i in e.sound.select(i) { e.status = $0 } }
    if e.plugin >= 0 { Button("Open instrument") { e.sound.showEditor() } }
    Text(
      "Live playback also sends MIDI 2.0 to the Nota Bene virtual source. Record Live Mix captures this instrument. Other audio exports use MuseScore 4."
    ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
  }
}

struct EntryToolbar: View {
  @ObservedObject var e: Editor

  private func segment<Content: View>(
    _ selected: Bool, _ name: String, width: CGFloat = 33,
    action: @escaping () -> Void, @ViewBuilder label: () -> Content
  ) -> some View {
    Button(action: action) {
      label()
        .foregroundStyle(selected ? Color.white : ink)
        .frame(width: width, height: 27)
        .background(selected ? teal : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .help(name)
  }

  private func strip<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    HStack(spacing: 0, content: content)
      .padding(2)
      .background(ink.opacity(0.065), in: RoundedRectangle(cornerRadius: 8))
      .fixedSize()
  }

  var body: some View {
    HStack(spacing: 12) {
      strip {
        segment(!e.writing, "Select · N") {
          e.writing = false
        } label: {
          Image(systemName: "cursorarrow")
        }
        segment(e.writing, "Write · N") {
          e.writing = true
        } label: {
          Image(systemName: "pencil")
        }
      }
      strip {
        ForEach(0..<5, id: \.self) { i in
          let d = [16, 8, 4, 2, 1][i]
          let title = ["Whole note", "Half note", "Quarter note", "Eighth note", "Sixteenth note"][
            i]
          segment((e.note?.d ?? e.duration) == d, title, width: 36) {
            e.duration = d
            if e.note?.d != d { e.modify { $0.d = d } }
          } label: {
            DurationIcon(index: i)
          }
        }
      }
      Divider().frame(height: 18)
      Text("Voice").font(.callout).foregroundStyle(.secondary).fixedSize()
      strip {
        ForEach(1...4, id: \.self) { v in
          segment(e.voice == v, "Voice " + String(v), width: 27) {
            e.voice = v
            e.selected = nil
          } label: {
            Text(String(v)).font(.system(size: 12, weight: .medium))
          }
        }
      }
      Spacer(minLength: 0)
      if e.score.guitar {
        segment(e.tab, "Show tablature", width: 42) {
          e.tab.toggle()
        } label: {
          Text("TAB").font(.system(size: 11, weight: .semibold))
        }
      }
      Button {
        e.edit { $0.bars += 1 }
      } label: {
        Label("Bar", systemImage: "plus")
      }.help("Append a measure").fixedSize()
    }.padding(.horizontal, 16).frame(height: 46).transaction { $0.animation = nil }
  }
}
