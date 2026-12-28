import AVKit
import SwiftUI
import UniformTypeIdentifiers

#if TESTING
  let home = FileManager.default.temporaryDirectory.appendingPathComponent(
    "NB-" + UUID().uuidString)
#else
  let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Nota Bene")
#endif
let recovery = home.appendingPathComponent("Session.json")
let studio = Editor()

final class Editor: ObservableObject {
  @Published var score = Score.study
  @Published var cursor = 0 { didSet { if cursor != oldValue { revision = UUID() } } }
  @Published var voice = 1 { didSet { if voice != oldValue { revision = UUID() } } }
  @Published var duration = 4
  @Published var selected: UUID?
  @Published var tab = true
  @Published var writing = false
  @Published var zoom = 1.0
  @Published var panel = 0
  @Published var status = "Select a note to edit it, or press N to write."
  @Published var revision = UUID()
  let assistant = AssistantReview()
  @Published var originalTake = [Note]()
  @Published var take = UUID() { didSet { assistant.reset() } }
  @Published var clip = [Note]()
  @Published var previewClip = true
  @Published var sourceTiming = false
  @Published var takes = [StoredTake]()
  var clipConflicts: Int {
    let layers = Set(clip.map { voice + $0.v - 1 })
    let end = cursor + (clip.map(\.end).max() ?? 0)
    return score.notes.lazy.filter { layers.contains($0.v) && $0.t < end && $0.end > self.cursor }
      .count
  }
  func retainTake() {
    guard let media, !clip.isEmpty, !takes.contains(where: { $0.id == take }) else { return }
    takes.insert(
      StoredTake(
        id: take, url: media, mediaID: mediaID, start: analyzedStart, length: analyzedLength,
        raw: raw, notes: clip, grid: grid, split: split, mono: mono, instruction: instruction,
        tempo: tempoHint, timing: sourceTiming, threshold: threshold, attacks: attacks), at: 0)
    takes = Array(takes.prefix(10))
  }
  func restore(_ saved: StoredTake) {
    load(saved.url)
    mediaID = saved.mediaID
    analyzedStart = saved.start
    analyzedLength = saved.length
    start = saved.start
    length = saved.length
    raw = saved.raw
    grid = saved.grid
    mono = saved.mono
    split = saved.split
    instruction = saved.instruction
    tempoHint = saved.tempo
    clip = saved.notes
    sourceTiming = saved.timing
    threshold = saved.threshold
    attacks = saved.attacks
    take = UUID()
    panel = 0
    status = "Restored a take · Audio sharing is off"
  }
  @Published var cue = false
  @Published var pitchTrack = false
  @Published var stem = "mix"
  @Published var split = 1
  @Published var threshold = 50
  @Published var attacks = true
  var filtered: [Detection] {
    mono
      ? raw
      : raw.filter { $0.confidence * 100 >= Double(threshold) && (!attacks || $0.attack != false) }
  }
  @Published var tempoHint: Int?
  @Published var instruction = ""
  @Published var cueWarning = ""
  @Published var repeatRange = false
  @Published var rate = 1.0
  @Published var proof: URL?
  @Published var proofBusy = false
  @Published var mono = true
  var loopToken: Any?
  var worker: Process?
  var analysisID = UUID()
  var copied = [Note]()
  var previewWindow: NSWindow?
  var stepTime = 0.0
  var stepPosition = 0
  func step(_ pitch: Int, velocity: UInt16) {
    guard midiEntry, !playing, !recording else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if now - stepTime > 0.055 { stepPosition = cursor }
    stepTime = now
    go(stepPosition)
    enter(pitch, velocity: max(1, Int(velocity) * 127 / 65535), fine: velocity)
    if cursor + duration >= score.length { edit { $0.bars += 1 } }
    go(cursor + duration)
  }
  @Published var grid = 2
  @Published var start = 0.0
  @Published var length = 30.0
  @Published var busy = false
  @Published var recording = false
  @Published var playing = false
  @Published var head = -1
  @Published var plugins = [Int: Int]()
  func selectPlugin(_ plugin: Int) {
    stop()
    let part = score.index
    plugins[part] = plugin
    sound.select(plugin, part: part) { ok, message in
      if !ok { self.plugins[part] = nil }
      self.status = message
    }
  }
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
    "Bar \(bar)   ·   Beat \(String(format:"%g",Double(cursor%score.span)*Double(score.meterUnit)/16+1))   ·   Voice \(voice)"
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
    if s.parts.count < score.parts.count {
      sound.clearPlugins()
      plugins = [:]
    }
    let tempoChanged = score.bpm != s.bpm
    proof = nil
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
  func enter(_ pitch: Int, velocity: Int = 80, fine: UInt16? = nil, staff: Int? = nil) {
    let n = Note(
      t: cursor, p: pitch, d: duration, v: voice, velocity: velocity, staff: staff, velocity16: fine
    )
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
  func proposal(_ notes: [Note], at: Int, layer: Int, replace: Bool, divided: Bool = false) throws
    -> (Score, Int)
  {
    guard !notes.isEmpty, (0..<score.length).contains(at), (1...4).contains(layer),
      notes.allSatisfy({ (0...60000).contains($0.t) && (1...60000).contains($0.d) })
    else { throw Problem("Check the phrase, destination and voice.") }
    var s = score
    let added = notes.map { a in
      var n = a
      n.id = UUID()
      n.t += at
      n.v = layer + (divided ? a.v - 1 : 0)
      return n
    }
    let end = added.map(\.end).max()!
    let count = s.notes.count
    let layers = Set(added.map(\.v))
    guard layers.allSatisfy({ (1...4).contains($0) }) else {
      throw Problem("Choose a lower starting voice for this split.")
    }
    s.notes.removeAll { layers.contains($0.v) && $0.t < end && $0.end > at }
    let conflicts = count - s.notes.count
    if conflicts > 0 && !replace {
      throw Problem(
        "\(conflicts) notes overlap the target voices. Choose a free voice or replace the overlapping notes."
      )
    }
    s.notes += added
    s.bars = max(s.bars, (end + s.span - 1) / s.span)
    try s.validate()
    return (s, conflicts)
  }
  func place(_ replace: Bool = false) throws {
    var (s, _) = try proposal(clip, at: cursor, layer: voice, replace: replace, divided: true)
    link(&s)
    try apply(s)
    status = "Placed \(clip.count) notes at bar \(bar), voice \(voice)"
    panel = 1
  }
  func stop() {
    clock?.invalidate()
    sound.stop()
    player.pause()
    if let loopToken {
      player.removeTimeObserver(loopToken)
      self.loopToken = nil
    }
    repeatRange = false
    playing = false
    head = -1
  }
  func audition(_ notes: [Note], from: Int = 0) {
    report { try sound.play(notes, score: score, from: from) }
  }
  func play(from: Int, capture: URL? = nil) throws {
    stop()
    let list = score.parts
    let tracks = score.audible.map { i in
      (
        i,
        list[i].notes.filter { n in (!solo || (i == score.index && n.v == voice)) && n.end > from }
      )
    }
    let notes = tracks.flatMap { $0.1 }
    guard let end = notes.map(\.end).max() else { throw Problem("No notes to play from here.") }
    try sound.perform(tracks, score: score, from: from, capture: capture)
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
    if path != media?.path {
      let reference = AVPlayer(url: URL(fileURLWithPath: path))
      let controller = NSViewController()
      let view = AVPlayerView()
      view.player = reference
      controller.view = view
      let window = NSWindow(contentViewController: controller)
      window.setContentSize(NSSize(width: 640, height: 400))
      window.isReleasedWhenClosed = false
      window.title = "Source reference"
      previewWindow = window
      window.makeKeyAndOrderFront(nil)
      reference.seek(to: CMTime(seconds: t, preferredTimescale: 600))
      reference.play()
      return
    }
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
    cancelAnalysis()
    retainTake()
    instruction = ""
    cueWarning = ""
    tempoHint = nil
    mediaID = UUID()
    originalTake = []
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
    if !originalTake.isEmpty {
      status = "Restore the detected take to edit source pitches."
      return
    }
    if let delta { raw[i].p = max(21, min(108, n.p + delta)) } else { raw.remove(at: i) }
    requantize()
  }
  func requantize() {
    originalTake = []
    let detected = filtered
    clip = allocateVoices(
      quantize(detected, seconds: score.seconds, grid: grid, mono: mono), count: mono ? 1 : split)
    let first = detected.map(\.time).min() ?? 0
    for i in clip.indices {
      clip[i].recordingID = mediaID
      if sourceTiming, let onset = clip[i].source {
        let delta = (onset - first - Double(clip[i].t) * score.seconds) * 1000
        clip[i].offset = min(500, max(-500, Int(delta.rounded())))
      }
    }
    take = UUID()
  }
  func analyze() {
    guard let media, !busy else { return }
    retainTake()
    shareAudio = false
    analyzedStart = min(86400, max(0, start))
    analyzedLength = min(600, max(1, length))
    busy = true
    instruction = ""
    cueWarning = ""
    tempoHint = nil
    let job = UUID()
    analysisID = job
    let originalRevision = revision
    let p = Process()
    worker = p
    status = "Listening locally…"
    clip = []
    raw = []
    take = UUID()
    let args = [
      media.path, String(analyzedStart), String(analyzedLength),
      mono ? (pitchTrack ? "pitch" : "mono") : "poly", cue ? "cue" : "plain", stem,
    ]
    DispatchQueue.global(qos: .userInitiated).async {
      do {

        let pipe = Pipe()
        p.executableURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
          ".venv/bin/python")
        p.arguments = [Bundle.main.resourceURL!.appendingPathComponent("transcribe.py").path] + args
        p.environment = ProcessInfo.processInfo.environment.merging([
          "PYTHONDONTWRITEBYTECODE": "1",
          "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
        ]) { _, b in b }
        p.standardOutput = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
          throw Problem("Analysis failed. Check the media, FFmpeg and Scripts/setup.sh.")
        }
        let response = try JSONDecoder().decode(Analysis.self, from: data)
        if let problem = response.error { throw Problem(problem) }
        DispatchQueue.main.async {
          guard self.analysisID == job else { return }
          self.busy = false
          self.worker = nil
          self.accept(response, unchanged: self.revision == originalRevision)
        }
      } catch {
        DispatchQueue.main.async {
          guard self.analysisID == job else { return }
          self.busy = false
          self.worker = nil
          self.status = error.localizedDescription
        }
      }
    }
  }

  func accept(_ result: Analysis, unchanged: Bool) {
    raw = result.notes ?? []
    instruction = result.instruction ?? ""
    tempoHint = result.tempo
    if cue {
      let target = result.target ?? [:]
      let beat = target["beat"] ?? 1
      if unchanged, let b = target["bar"], let v = target["voice"], (1...score.bars).contains(b),
        (1...4).contains(v), (1...score.beats).contains(beat)
      {
        go((b - 1) * score.span + (beat - 1) * 16 / score.meterUnit)
        voice = v
      } else {
        cueWarning =
          "Check the destination. The cue was incomplete, outside the score or the cursor moved."
      }
    }
    requantize()
    status =
      clip.isEmpty
      ? "No notes detected. Try another range." : "\(clip.count) notes ready for review"
  }

  func cancelAnalysis() {
    analysisID = UUID()
    if let worker, worker.isRunning { worker.terminate() }
    worker = nil
    busy = false
  }

  func loop() {
    let wasLooping = repeatRange
    stop()
    if wasLooping { return }
    let a = max(0, start)
    let b = a + max(0.1, length)
    repeatRange = true
    seek(a)
    player.playImmediately(atRate: Float(rate))
    loopToken = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 30), queue: .main
    ) { [weak self] t in
      guard let self, self.repeatRange else { return }
      let duration = self.player.currentItem?.duration.seconds ?? b
      if t.seconds >= min(b, duration) - 0.04 {
        self.seek(a)
        self.player.playImmediately(atRate: Float(self.rate))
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
        length = stem == "mix" ? 600 : 120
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

extension Editor {
  func focus(_ index: Int) throws {
    guard score.parts.indices.contains(index) else { throw Problem("Choose an existing part.") }
    if score.index == index { return }
    var draft = score
    draft.setParts(score.parts, focus: index)
    try apply(draft, history: false)
    selected = nil
  }
  func addPart(_ instrument: Int) throws {
    guard instruments.indices.contains(instrument) else { throw Problem("Choose an instrument.") }
    var s = score
    var list = s.parts
    list.append(Part(instrument: instrument))
    s.setParts(list, focus: list.count - 1)
    try apply(s)
    voice = 1
    selected = nil
  }
  func mixField<T>(_ key: WritableKeyPath<Mix, T>) -> Binding<T> {
    Binding(
      get: { (self.score.mix ?? Mix())[keyPath: key] },
      set: { value in
        self.edit { score in
          var mix = score.mix ?? Mix()
          mix[keyPath: key] = value
          score.mix = mix
        }
      })
  }
  func letter(_ letter: String) {
    let offset = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11][letter]!
    let last = score.notes.filter { $0.v == voice && $0.t <= cursor }.max { $0.t < $1.t }?.p ?? 60
    let key = (21...108).filter { $0 % 12 == offset }.min { abs($0 - last) < abs($1 - last) }!
    let signature = score.key(bar - 1)
    let altered = (signature < 0 ? [11, 4, 9, 2, 7, 0, 5] : [5, 0, 7, 2, 9, 4, 11]).prefix(
      abs(signature))
    enter(key + (altered.contains(key % 12) ? (signature < 0 ? -1 : 1) : 0))
    if cursor + duration >= score.length { edit { $0.bars += 1 } }
    go(cursor + duration)
  }
  func copyBar() {
    let origin = (bar - 1) * score.span
    copied = score.notes.filter { $0.t >= origin && $0.t < origin + score.span && $0.v == voice }
      .map { a in
        var n = a
        n.t -= origin
        return n
      }
    status = "Copied \(copied.count) notes in voice \(voice)"
  }
  func pasteBar() throws {
    let (s, _) = try proposal(copied, at: cursor, layer: voice, replace: false)
    try apply(s)
  }
}
