import AppKit
import UniformTypeIdentifiers

extension Editor {
  func changeProject(_ s: Score, _ url: URL? = nil) {
    report {
      try apply(s)
      file = url
      go(0)
      past = []
      future = []
      voice = 1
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
    p.allowedContentTypes = [UTType(filenameExtension: "nota") ?? .data, .json]
    if p.runModal() == .OK, let url = p.url {
      report {
        let s = try JSONDecoder().decode(Score.self, from: Data(contentsOf: url))
        try s.validate()
        if confirmChange() { changeProject(s, url) }
      }
    }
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
