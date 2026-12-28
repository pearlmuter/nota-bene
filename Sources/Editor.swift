import AVKit
import SwiftUI
import UniformTypeIdentifiers

let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("Nota Bene")
let recovery = home.appendingPathComponent("Session.json")
let studio = Editor()

final class Editor: ObservableObject {
  @Published var score = Score.study
  @Published var cursor = 0
  @Published var voice = 1
  @Published var duration = 4
  @Published var selected: UUID?
  @Published var tab = true
  @Published var writing = false
  @Published var zoom = 1.0
  @Published var panel = 0
  @Published var status = "Select a note to edit it, or press N to write."
  @Published var revision = UUID()
  @Published var take = UUID()
  @Published var clip = [Note]()
  @Published var mono = true
  @Published var grid = 2
  @Published var start = 0.0
  @Published var length = 30.0
  @Published var busy = false
  @Published var recording = false
  @Published var playing = false
  @Published var head = -1
  @Published var plugin = -1
  @Published var file: URL?
  @Published var media: URL?
  @Published var midiEntry = false
  @Published var solo = false
  @Published var shareAudio = false
  @Published var bridgeOn = true
  var mediaID = UUID()
  var analyzedStart = 0.0
  var analyzedLength = 0.0
  let player = AVPlayer()
  let sound = Performance()
  var recorder: AVAudioRecorder?
  var clock: Timer?
  var raw = [Detection]()
  var past = [Score](), future = [Score]()
  var note: Note? { score.notes.first { $0.id == selected } }
  var bar: Int { cursor / score.span + 1 }
  var location: String {
    "Bar \(bar)   ·   Beat \(String(format:"%g",Double(cursor%score.span)/4+1))   ·   Voice \(voice)"
  }
  init() {
    do {
      try FileManager.default.createDirectory(
        at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      if FileManager.default.fileExists(atPath: recovery.path) {
        let saved = try JSONDecoder().decode(Score.self, from: Data(contentsOf: recovery))
        try saved.validate()
        score = saved
        restoreMedia()
        status = "Restored your last session"
      }
      try installBridge()
    } catch { status = error.localizedDescription }
  }
  func report(_ task: () throws -> Void) {
    do { try task() } catch { status = error.localizedDescription }
  }
  func apply(_ draft: Score, history: Bool = true) throws {
    var s = draft
    try s.validate()
    s.finger()
    try JSONEncoder().encode(s).write(to: recovery, options: .atomic)
    if history {
      past.append(score)
      if past.count > 100 { past.removeFirst() }
      future.removeAll()
    }
    stop()
    let tempoChanged = score.bpm != s.bpm
    score = s
    if tempoChanged { requantize() }
    cursor = min(cursor, s.length - 1)
    if note == nil { selected = nil }
    revision = UUID()
    status = "Saved locally"
  }
  func edit(_ change: (inout Score) -> Void) {
    var s = score
    change(&s)
    report { try apply(s) }
  }
  func modify(_ change: (inout Note) -> Void) {
    guard let i = score.notes.firstIndex(where: { $0.id == selected }) else { return }
    edit { s in
      change(&s.notes[i])
      s.bars = max(s.bars, (s.notes[i].end + s.span - 1) / s.span)
    }
  }
  func undo(_ redo: Bool = false) throws {
    guard let next = redo ? future.last : past.last else { throw Problem("No more changes") }
    let old = score
    try apply(next, history: false)
    if redo {
      future.removeLast()
      past.append(old)
    } else {
      past.removeLast()
      future.append(old)
    }
    status = redo ? "Redone" : "Undone"
  }
  func go(_ t: Int) {
    cursor = min(max(0, t), score.length - 1)
    selected = nil
  }
  func choose(_ n: Note) {
    cursor = n.t
    voice = n.v
    selected = n.id
    if let time = n.source, path(n) == media?.path { seek(time) }
    if !playing && !midiEntry { audition([n], from: n.t) }
  }
  func remove() {
    guard let selected else { return }
    edit { $0.notes.removeAll { $0.id == selected } }
  }
  func enter(_ pitch: Int, velocity: Int = 80) {
    let n = Note(t: cursor, p: pitch, d: duration, v: voice, velocity: velocity)
    if let old = score.notes.first(where: { $0.t == n.t && $0.p == n.p && $0.v == voice }) {
      choose(old)
      return
    }
    edit { s in
      s.notes.append(n)
      s.bars = max(s.bars, (n.end + s.span - 1) / s.span)
    }
    if score.notes.last?.id == n.id { choose(n) }
  }
  func proposal(_ notes: [Note], at: Int, layer: Int, replace: Bool) throws -> (Score, Int) {
    guard !notes.isEmpty, (0..<score.length).contains(at), (1...4).contains(layer),
      notes.allSatisfy({ (0...60000).contains($0.t) && (1...60000).contains($0.d) })
    else { throw Problem("Check the phrase, destination and voice.") }
    var s = score
    let added = notes.map { a in
      var n = a
      n.id = UUID()
      n.t += at
      n.v = layer
      return n
    }
    let end = added.map(\.end).max()!
    let count = s.notes.count
    s.notes.removeAll { $0.v == layer && $0.t < end && $0.end > at }
    let conflicts = count - s.notes.count
    if conflicts > 0 && !replace {
      throw Problem(
        "\(conflicts) notes overlap in voice \(layer). Choose a free voice or replace the overlapping notes."
      )
    }
    s.notes += added
    s.bars = max(s.bars, (end + s.span - 1) / s.span)
    try s.validate()
    s.finger()
    return (s, conflicts)
  }
  func place(_ replace: Bool = false) throws {
    var (s, _) = try proposal(clip, at: cursor, layer: voice, replace: replace)
    link(&s)
    try apply(s)
    status = "Placed \(clip.count) notes at bar \(bar), voice \(voice)"
    panel = 1
  }
  func stop() {
    clock?.invalidate()
    sound.stop()
    player.pause()
    playing = false
    head = -1
  }
  func audition(_ notes: [Note], from: Int = 0) {
    report { try sound.play(notes, score: score, from: from) }
  }
  func play(from: Int, capture: URL? = nil) throws {
    stop()
    let notes = score.notes.filter { (!solo || $0.v == voice) && $0.end > from }
    guard let end = notes.map(\.end).max() else { throw Problem("No notes to play from here.") }
    try sound.play(notes, score: score, from: from, capture: capture)
    if capture != nil { status = "Recording live mix • Stop to finish early" }
    playing = true
    let begin = ProcessInfo.processInfo.systemUptime
    clock = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.head = from + Int((ProcessInfo.processInfo.systemUptime - begin) / self.score.seconds)
      if self.head > end + (capture == nil ? 4 : Int(3 / self.score.seconds)) {
        self.stop()
        if let capture { self.status = "Recorded " + capture.lastPathComponent }
      }
    }
  }
  func seek(_ seconds: Double) {
    player.seek(
      to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero,
      toleranceAfter: .zero)
  }
  func link(_ draft: inout Score) {
    guard let media else { return }
    draft.media = media.path
    var sources = draft.sources ?? [:]
    sources[mediaID.uuidString] = media.path
    draft.sources = sources
  }
  func path(_ n: Note) -> String? {
    if let id = n.recordingID { return score.sources?[id.uuidString] }
    return score.media
  }
  func listen(_ n: Note) {
    guard let t = n.source, let path = path(n), FileManager.default.fileExists(atPath: path) else {
      status = "Source file unavailable"
      return
    }
    stop()
    if path != media?.path { load(URL(fileURLWithPath: path)) }
    panel = 0
    seek(t)
    player.play()
  }
  func restoreMedia() {
    if let path = score.media, FileManager.default.fileExists(atPath: path) {
      load(URL(fileURLWithPath: path))
    }
  }
  func load(_ url: URL) {
    stop()
    mediaID = UUID()
    shareAudio = false
    length = 30
    media = url
    start = 0
    raw = []
    clip = []
    take = UUID()
    player.replaceCurrentItem(with: AVPlayerItem(url: url))
  }
  func importMedia() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.audio, .movie, .mpeg4Movie, .quickTimeMovie]
    if p.runModal() == .OK, let url = p.url {
      panel = 0
      load(url)
      analyze()
    }
  }
  func adjust(_ n: Note, by delta: Int?) {
    guard let i = raw.firstIndex(where: { $0.time == n.source && $0.p == n.p }) else { return }
    if let delta { raw[i].p = max(21, min(108, n.p + delta)) } else { raw.remove(at: i) }
    requantize()
  }
  func requantize() {
    clip = quantize(raw, seconds: score.seconds, grid: grid, mono: mono)
    for i in clip.indices { clip[i].recordingID = mediaID }
    take = UUID()
  }
  func analyze() {
    guard let media, !busy else { return }
    shareAudio = false
    analyzedStart = min(86400, max(0, start))
    analyzedLength = min(600, max(1, length))
    busy = true
    status = "Listening locally…"
    clip = []
    raw = []
    take = UUID()
    let args = [media.path, String(analyzedStart), String(analyzedLength), mono ? "mono" : "poly"]
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
          ".venv/bin/python")
        p.arguments = [Bundle.main.resourceURL!.appendingPathComponent("analyze.py").path] + args
        p.environment = ProcessInfo.processInfo.environment.merging([
          "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        ]) { _, b in b }
        p.standardOutput = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
          throw Problem("Analysis failed. Check the media, FFmpeg and Scripts/setup.sh.")
        }
        let raw = try JSONDecoder().decode([Detection].self, from: data)
        DispatchQueue.main.async {
          self.busy = false
          guard media == self.media else { return }
          self.raw = raw
          self.requantize()
          self.status =
            raw.isEmpty
            ? "No notes detected. Try another range." : "\(self.clip.count) notes ready for review"
        }
      } catch {
        DispatchQueue.main.async {
          self.busy = false
          self.status = error.localizedDescription
        }
      }
    }
  }
  func record() {
    panel = 0
    if recording {
      recorder?.stop()
      recording = false
      if let recorder {
        load(recorder.url)
        length = 600
        mono = true
        analyze()
      }
      return
    }
    stop()
    AVCaptureDevice.requestAccess(for: .audio) { ok in
      DispatchQueue.main.async {
        guard ok else {
          self.status = "Allow microphone access in System Settings."
          return
        }
        self.report {
          let url = home.appendingPathComponent(UUID().uuidString + ".wav")
          self.recorder = try AVAudioRecorder(
            url: url,
            settings: [
              AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100,
              AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            ])
          guard self.recorder?.record() == true else { throw Problem("Microphone unavailable") }
          self.recording = true
          self.status = "Recording • Stop when your phrase is complete"
        }
      }
    }
  }
}
