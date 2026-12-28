import AppKit
import UniformTypeIdentifiers

extension Editor {
  func changeProject(_ s: Score, _ url: URL? = nil) {
    report {
      try apply(s)
      file = url
      sound.clearPlugins()
      plugins = [:]
      originalTake = []
      assistant.request = ""
      go(0)
      past = []
      future = []
      voice = 1
      retainTake()
      cancelAnalysis()
      shareAudio = false
      instruction = ""
      cueWarning = ""
      tempoHint = nil
      player.replaceCurrentItem(with: nil)
      media = nil
      raw = []
      clip = []
      take = UUID()
      restoreMedia()
    }
  }
  func confirmChange() -> Bool {
    let a = NSAlert()
    a.messageText = "Save the current session first?"
    a.informativeText = "Opening another score replaces local recovery and undo history."
    for title in ["Save…", "Cancel", "Discard Session"] { a.addButton(withTitle: title) }
    switch a.runModal() {
    case .alertFirstButtonReturn: return save()
    case .alertThirdButtonReturn: return true
    default: return false
    }
  }
  func open() {
    let p = NSOpenPanel()
    p.allowedContentTypes = ["nota", "json", "xml", "musicxml", "mxl", "mid", "midi"].compactMap {
      UTType(filenameExtension: $0)
    }
    if p.runModal() == .OK, let url = p.url {
      report {
        let native = ["nota", "json"].contains(url.pathExtension.lowercased())
        let bytes = try native ? Data(contentsOf: url) : importScore(url)
        var s = try JSONDecoder().decode(Score.self, from: bytes)
        try s.validate()
        for i in s.parts.indices where i != s.index {
          var list = s.parts
          var part = s.projection(list[i])
          part.finger()
          list[i].notes = part.notes
          s.setParts(list, focus: s.index)
        }
        if confirmChange() {
          changeProject(s, native ? url : nil)
          if !native { status = "Imported a copy · Check timing on the sixteenth-note grid" }
        }
      }
    }
  }
  func importScore(_ url: URL) throws -> Data {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
      ".venv/bin/python")
    p.arguments = [
      "-B", Bundle.main.resourceURL!.appendingPathComponent("import_score.py").path, url.path,
    ]
    p.standardOutput = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if let error = (try? JSONSerialization.jsonObject(with: data) as? Fields)?["error"] as? String {
      throw Problem(error)
    }
    return data
  }
  func target(_ ext: String) -> URL? {
    let p = NSSavePanel()
    p.nameFieldStringValue = score.title.replacingOccurrences(of: "/", with: "-") + "." + ext
    return p.runModal() == .OK ? p.url : nil
  }
  @discardableResult func save(_ new: Bool = false) -> Bool {
    guard let url = (new ? nil : file) ?? target("nota") else { return false }
    do {
      try JSONEncoder().encode(score).write(to: url, options: .atomic)
      file = url
      status = "Saved \(url.lastPathComponent)"
      return true
    } catch {
      status = error.localizedDescription
      return false
    }
  }
  func export(_ ext: String) {
    guard let url = target(ext) else { return }
    report {
      let xml = Data(score.musicXML(tab: tab && !["wav", "flac", "mp3"].contains(ext)).utf8)
      switch ext {
      case "mid": try score.midi().write(to: url, options: .atomic)
      case "musicxml": try xml.write(to: url, options: .atomic)
      default:
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(
          UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let source = tmp.appendingPathComponent("score.musicxml")
        try xml.write(to: source)
        let p = Process()
        p.executableURL = URL(
          fileURLWithPath: "/Applications/MuseScore 4.app/Contents/MacOS/mscore")
        p.arguments = ["-o", url.path, source.path]
        p.terminationHandler = { proc in
          try? FileManager.default.removeItem(at: tmp)
          DispatchQueue.main.async {
            self.status =
              proc.terminationStatus == 0
              ? "Exported \(ext.uppercased()) with MuseScore" : "Export failed. Check MuseScore 4."
          }
        }
        try p.run()
        status = "Rendering with MuseScore…"
        return
      }
      status = "Exported \(url.lastPathComponent)"
    }
  }
}

extension Editor {
  func proofScore() {
    if proof != nil {
      proof = nil
      return
    }
    guard !proofBusy else { return }
    let snapshot = score
    let showTab = tab
    proofBusy = true
    status = "Engraving full score…"
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let input = dir.appendingPathComponent("draft.musicxml")
        let output = dir.appendingPathComponent("draft.pdf")
        try snapshot.musicXML(tab: showTab).write(to: input, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(
          fileURLWithPath: "/Applications/MuseScore 4.app/Contents/MacOS/mscore")
        p.arguments = ["-o", output.path, input.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: output.path) else {
          throw Problem("Check MuseScore 4 and try again.")
        }
        try? FileManager.default.removeItem(at: input)
        DispatchQueue.main.async {
          self.proofBusy = false
          if snapshot == self.score && showTab == self.tab {
            self.proof = output
            self.status = "Full score · Choose Edit to return to the manuscript"
          } else {
            self.status = "The score changed. Open Pages again to refresh."
          }
        }
      } catch {
        DispatchQueue.main.async {
          self.proofBusy = false
          self.status = error.localizedDescription
        }
      }
    }
  }
}
