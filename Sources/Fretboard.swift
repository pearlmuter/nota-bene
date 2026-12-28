import AVKit
import SwiftUI
import Vision

struct Neck {
  let nut: CGPoint
  let octave: CGPoint
  var dx: Double { octave.x - nut.x }
  var dy: Double { octave.y - nut.y }
  var length: Double { hypot(dx, dy) }
  func center(_ fret: Int) -> CGPoint {
    let ratio = 2 * (1 - pow(2, -(Double(fret) - 0.38) / 12))
    return CGPoint(x: nut.x + ratio * dx, y: nut.y + ratio * dy)
  }
  func error(_ tip: CGPoint, fret: Int) -> Double {
    let target = center(fret)
    let a = tip.x - target.x
    let b = tip.y - target.y
    let cross = abs(a * dy - b * dx) / (length * length)
    guard length > 40, cross < 0.115 else { return .infinity }
    let spacing = 2 * pow(2, -Double(fret) / 12) * (pow(2, 1.0 / 12) - 1)
    return abs(a * dx + b * dy) / (length * length * spacing) + cross * 1.5
  }
  func suggestion(_ n: Note, score: Score, tips: [CGPoint]) -> Int? {
    let choices = score.positions(n).compactMap { s -> (Int, Double)? in
      let f = score.fret(n, s)
      guard f > 0, let best = tips.map({ error($0, fret: f + score.capo) }).min(), best < 0.62
      else { return nil }
      return (s, best)
    }.sorted { $0.1 < $1.1 }
    guard let first = choices.first, choices.count == 1 || choices[1].1 - first.1 > 0.24 else {
      return nil
    }
    return first.0
  }
}

enum VideoHands {
  static func image(_ url: URL, second: Double) throws -> CGImage {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    g.appliesPreferredTrackTransform = true
    g.maximumSize = CGSize(width: 1280, height: 900)
    g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 15)
    g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 15)
    return try g.copyCGImage(at: CMTime(seconds: second, preferredTimescale: 600), actualTime: nil)
  }
  static func tips(_ frame: CGImage) throws -> [CGPoint] {
    let request = VNDetectHumanHandPoseRequest()
    request.maximumHandCount = 2
    try VNImageRequestHandler(cgImage: frame, options: [:]).perform([request])
    let joints: [VNHumanHandPoseObservation.JointName] = [
      .indexTip, .middleTip, .ringTip, .littleTip,
    ]
    return (request.results ?? []).flatMap { observation in
      joints.compactMap { joint -> CGPoint? in
        guard let p = try? observation.recognizedPoint(joint), p.confidence > 0.45 else {
          return nil
        }
        return CGPoint(
          x: p.location.x * CGFloat(frame.width), y: (1 - p.location.y) * CGFloat(frame.height))
      }
    }
  }
}

struct NeckReview: View {
  @ObservedObject var e: Editor
  @Environment(\.dismiss) var dismiss
  @State var frame: CGImage?
  @State var points = [CGPoint]()
  @State var suggestions = [UUID: Int]()
  @State var status = "Reading a video frame…"
  @State var busy = false
  @State var token = UUID()
  @State var revision = UUID()
  @State var snapshot: Score?
  @State var job: Task<Void, Never>?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Guitar position review").font(.title2)
      Text(
        "Use a steady shot. Click the center of the nut, then the center of the twelfth fret wire. The lines should follow the neck."
      )
      if let frame {
        let scale = min(720.0 / CGFloat(frame.width), 380.0 / CGFloat(frame.height))
        Image(decorative: frame, scale: 1).resizable()
          .frame(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
          .overlay {
            Canvas { c, _ in
              if points.count == 2 {
                let neck = Neck(nut: points[0], octave: points[1])
                var path = Path()
                path.move(to: CGPoint(x: points[0].x * scale, y: points[0].y * scale))
                path.addLine(to: CGPoint(x: points[1].x * scale, y: points[1].y * scale))
                c.stroke(path, with: .color(.yellow), lineWidth: 2)
                for i in 1...12 {
                  let p = neck.center(i)
                  c.fill(
                    Path(
                      ellipseIn: CGRect(x: p.x * scale - 3, y: p.y * scale - 3, width: 6, height: 6)
                    ), with: .color(.white))
                }
              }
              for p in points {
                c.fill(
                  Path(
                    ellipseIn: CGRect(x: p.x * scale - 6, y: p.y * scale - 6, width: 12, height: 12)
                  ), with: .color(.yellow))
              }
            }
          }.onTapGesture { p in
            guard !busy else { return }
            if points.count == 2 {
              points = []
              suggestions = [:]
            }
            points.append(CGPoint(x: p.x / scale, y: p.y / scale))
            status = points.count == 1 ? "Now mark fret 12." : "Check the line before scanning."
          }
      }
      Text(status).foregroundStyle(.secondary)
      HStack {
        Button("Cancel") {
          job?.cancel()
          dismiss()
        }.keyboardShortcut(.cancelAction)
        Button("Scan fingertips") { scan() }.disabled(points.count != 2 || busy)
        if busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Use \(suggestions.count) positions") {
          for i in e.clip.indices { if let s = suggestions[e.clip[i].id] { e.clip[i].string = s } }
          e.take = UUID()
          dismiss()
        }.disabled(suggestions.isEmpty || token != e.take || revision != e.revision || busy)
          .buttonStyle(.borderedProminent)
      }
    }.padding(22).frame(width: 768).onDisappear { job?.cancel() }.task {
      guard let url = e.media, let t = e.clip.first?.source else { return }
      token = e.take
      revision = e.revision
      snapshot = e.score
      do {
        frame = try await Task.detached { try VideoHands.image(url, second: t) }.value
        status = "Mark the nut first."
      } catch { status = "No usable video frame at this time." }
    }
  }
  func scan() {
    guard points.count == 2, let url = e.media, let score = snapshot else { return }
    let neck = Neck(nut: points[0], octave: points[1])
    guard neck.length > 40 else {
      status = "Choose two points farther apart."
      return
    }
    let notes = e.clip
    busy = true
    suggestions = [:]
    job = Task { @MainActor in
      var hits = [UUID: Int]()
      var cache = [Int: [CGPoint]]()
      for (i, n) in notes.enumerated() {
        guard !Task.isCancelled else { return }
        guard let time = n.source else { continue }
        let bin = Int(time * 12)
        if cache[bin] == nil {
          let tips = await Task.detached(priority: .userInitiated) {
            (try? VideoHands.tips(VideoHands.image(url, second: time + 0.025))) ?? []
          }.value
          cache[bin] = tips
          status = "Checking note \(i+1) of \(notes.count)…"
        }
        if let s = neck.suggestion(n, score: score, tips: cache[bin] ?? []) { hits[n.id] = s }
      }
      busy = false
      suggestions = hits
      status = "\(hits.count) likely positions. Other notes will use the usual TAB suggestions."
    }
  }
}
