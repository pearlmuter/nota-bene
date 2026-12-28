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
          ForEach(["c", "d", "e", "f", "g", "a", "b"], id: \.self) { letter in
            Button("Enter " + letter.uppercased()) { studio.letter(letter) }.keyboardShortcut(
              KeyEquivalent(Character(letter)), modifiers: [])
          }
          Button("Copy Bar in Voice") { studio.copyBar() }.keyboardShortcut(
            "c", modifiers: [.command, .shift])
          Button("Paste Bar in Voice") { studio.report { try studio.pasteBar() } }.keyboardShortcut(
            "v", modifiers: [.command, .shift])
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
          PartStrip(e: e)
          Divider()
          EntryToolbar(e: e).disabled(e.proof != nil)
          Divider()
          if let url = e.proof { Pages(url: url) } else { Manuscript(e: e) }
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
  @State var neckReview = false
  var body: some View {
    VStack(spacing: 0) {
      Picker("", selection: $e.panel) {
        Text("Clip").tag(0)
        Text("Note").tag(1)
        Text("Score").tag(2)
        Text("Mix").tag(3)
        Text("AI").tag(4)
      }.pickerStyle(.segmented).labelsHidden().padding(12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if e.panel == 0 { clipboard }
          if e.panel == 1 { properties }
          if e.panel == 2 { settings }
          if e.panel == 3 { Mixer(e: e) }
          if e.panel == 4 { ReviewPanel(e: e, ai: e.assistant) }
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.background(Color(white: 0.98)).onChange(of: e.revision) { _, _ in replace = false }.onChange(
      of: e.take
    ) { _, _ in replace = false }
  }
  func heading(_ text: String) -> some View { Text(text).font(.custom("Baskerville", size: 24)) }
  var destination: some View {
    VStack(alignment: .leading, spacing: 9) {
      Stepper(
        "Bar \(e.bar) of \(e.score.bars)",
        value: Binding(get: { e.bar }, set: { e.go(($0 - 1) * e.score.span) }), in: 1...e.score.bars
      )
      Stepper(
        "Beat \(String(format:"%g",Double(e.cursor%e.score.span)*Double(e.score.meterUnit)/16+1))",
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
    if !e.takes.isEmpty {
      Menu("Recent takes") {
        ForEach(e.takes) { saved in
          Button(
            saved.url.lastPathComponent + " · " + String(Int(saved.start)) + " s · "
              + String(saved.notes.count) + " notes"
          ) { e.restore(saved) }
        }
        Divider()
        Button("Clear list") { e.takes = [] }
      }.disabled(e.busy || e.recording)
    }
    Picker(
      "",
      selection: Binding(
        get: { e.mono },
        set: { mode in
          guard e.mono != mode else { return }
          e.mono = mode
          if e.media != nil && !e.busy { e.analyze() }
        })
    ) {
      Text("Melody").tag(true)
      Text("Polyphonic").tag(false)
    }.pickerStyle(.segmented).labelsHidden().disabled(e.busy || e.recording)
    ClipOptions(e: e)
    if let url = e.media {
      Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.caption)
      VideoPlayer(player: e.player).frame(height: 138).clipShape(RoundedRectangle(cornerRadius: 7))
      ClipTransport(e: e)
      HStack {
        TextField("From", value: $e.start, format: .number)
        Text("for")
        TextField("Length", value: $e.length, format: .number)
        Text("sec")
        Button("Analyze") { e.analyze() }.disabled(e.busy)
      }.help("Start and length in seconds. Up to 10 minutes per pass.")
      if e.busy {
        HStack {
          ProgressView("Transcribing…").controlSize(.small)
          Spacer()
          Button("Cancel") {
            e.cancelAnalysis()
            e.status = "Analysis cancelled"
          }
        }
      }
      if !e.instruction.isEmpty { Text(e.instruction).font(.headline).foregroundStyle(teal) }
      if !e.cueWarning.isEmpty {
        Text(e.cueWarning).foregroundStyle(clay).fixedSize(horizontal: false, vertical: true)
      }
      if let tempo = e.tempoHint, tempo != e.score.bpm {
        Button("Use estimated tempo · " + String(tempo) + " BPM") { e.edit { $0.bpm = tempo } }
      }
      if !e.mono && !e.raw.isEmpty {
        Stepper(
          "Minimum score   " + String(e.threshold) + "%",
          value: Binding(
            get: { e.threshold },
            set: {
              e.threshold = $0
              e.requantize()
            }), in: 0...95, step: 5)
        Toggle(
          "Require a fresh attack",
          isOn: Binding(
            get: { e.attacks },
            set: {
              e.attacks = $0
              e.requantize()
            }))
        Text(
          String(e.raw.count - e.filtered.count)
            + " detections hidden. Lower the score or allow sustained tones to restore them."
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if !e.clip.isEmpty {
        HStack {
          Button {
            e.stop()
            e.audition(e.clip)
          } label: {
            Label("Listen", systemImage: "play.fill")
          }
          Picker(
            "Grid",
            selection: Binding(
              get: { e.grid },
              set: {
                e.grid = $0
                e.requantize()
              })
          ) {
            Text("1/4").tag(4)
            Text("1/8").tag(2)
            Text("1/16").tag(1)
          }
        }
        if e.score.guitar
          && ["mov", "mp4", "m4v", "webm", "mkv"].contains(url.pathExtension.lowercased())
        {
          Button("Check guitar positions…") { neckReview = true }.sheet(isPresented: $neckReview) {
            NeckReview(e: e)
          }
        }
        if !e.originalTake.isEmpty {
          Button("Restore detected take") {
            e.clip = e.originalTake
            e.originalTake = []
            e.take = UUID()
          }
        }
        Toggle(
          "Keep recorded timing",
          isOn: Binding(
            get: { e.sourceTiming },
            set: {
              e.sourceTiming = $0
              e.requantize()
            })
        ).help("Keep deviations from the grid for playback and MIDI only.")
        Toggle("Preview on staff", isOn: $e.previewClip)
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
      let conflicts = e.clipConflicts
      if conflicts > 0 {
        Toggle("Replace " + String(conflicts) + " overlapping notes", isOn: $replace)
          .foregroundStyle(clay)
      }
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
      if e.score.piano {
        Picker(
          "Staff",
          selection: Binding(get: { n.stave }, set: { staff in e.modify { $0.staff = staff } })
        ) {
          Text("Treble").tag(1)
          Text("Bass").tag(2)
        }
      }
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
        value: Binding(
          get: { n.velocity },
          set: { v in
            e.modify {
              $0.velocity = v
              $0.velocity16 = nil
            }
          }), in: 1...127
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
      if e.score.guitar {
        Picker(
          "Technique",
          selection: Binding(
            get: { n.technique ?? "" }, set: { v in e.modify { $0.technique = v } })
        ) {
          ForEach(["", "hammer-on", "pull-off", "slide", "harmonic", "let-ring"], id: \.self) { t in
            Text(t.isEmpty ? "Normal" : t.capitalized).tag(t)
          }
        }
      }
      Picker(
        "Finger",
        selection: Binding(
          get: { n.finger ?? -1 }, set: { v in e.modify { $0.finger = v < 0 ? nil : v } })
      ) {
        Text("Unmarked").tag(-1)
        ForEach(0...5, id: \.self) { v in Text(String(v)).tag(v) }
      }
      pressureControl(n)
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
    Picker(
      "Key · bar \(e.bar)",
      selection: Binding(
        get: { e.score.key(e.bar - 1) },
        set: { v in
          e.edit { s in
            if e.bar == 1 {
              s.fifths = v
            } else {
              var changes = s.keyChanges ?? [:]
              changes[String(e.bar - 1)] = v
              s.keyChanges = changes
            }
          }
        })
    ) {
      ForEach(-7...7, id: \.self) { k in
        Text(
          [
            "C♭ / A♭m", "G♭ / E♭m", "D♭ / B♭m", "A♭ / Fm", "E♭ / Cm", "B♭ / Gm", "F / Dm", "C / Am",
            "G / Em", "D / Bm", "A / F♯m", "E / C♯m", "B / G♯m", "F♯ / D♯m", "C♯ / A♯m",
          ][k + 7]
        ).tag(k)
      }
    }
    HStack {
      Stepper("Meter   \(e.score.beats)", value: e.field(\.beats), in: 1...12)
      Picker(
        "",
        selection: Binding(get: { e.score.meterUnit }, set: { v in e.edit { $0.denominator = v } })
      ) {
        Text("/ 4").tag(4)
        Text("/ 8").tag(8)
      }.labelsHidden().frame(width: 70)
    }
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
    Picker(
      "Audio Unit",
      selection: Binding(get: { e.plugins[e.score.index] ?? -1 }, set: { e.selectPlugin($0) })
    ) {
      Text("Built-in").tag(-1)
      ForEach(e.sound.plugins.indices, id: \.self) { i in Text(e.sound.plugins[i].name).tag(i) }
    }
    if (e.plugins[e.score.index] ?? -1) >= 0 {
      Button("Open instrument") { e.sound.showEditor(e.score.index) }
    }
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
