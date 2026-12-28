import AVFoundation
import SwiftUI

/// The external service proposes a take. Only the user can apply it.
struct PhraseReview: Codable {
  struct Event: Codable {
    let index: Int
    let pitch: Int
    let start: Int
    let duration: Int
  }
  let bar: Int
  let voice: Int
  let beat: Double
  let comment: String
  let events: [Event]

  func phrase(from clip: [Note], score: Score) throws -> [Note] {
    let units = Double(16 / score.meterUnit)
    guard (1...score.bars).contains(bar), (1...4).contains(voice), beat >= 1,
      beat < Double(score.beats + 1),
      (beat * units).rounded() == beat * units, events.count <= clip.count,
      Set(events.map(\.index)).count == events.count
    else { throw Problem("Check the proposed destination or note count.") }
    return try events.map { event in
      guard clip.indices.contains(event.index), (21...108).contains(event.pitch),
        (0...60000).contains(event.start), (1...60000).contains(event.duration)
      else { throw Problem("A proposed edit is outside the supported range.") }
      var n = clip[event.index]
      n.p = event.pitch
      n.t = event.start
      n.d = event.duration
      return n
    }.sorted { $0.t < $1.t }
  }
  static func payload(_ context: Fields, audio: Data?) throws -> Data {
    let integer: Fields = ["type": "integer"]
    let item: Fields = [
      "type": "object",
      "properties": ["index": integer, "pitch": integer, "start": integer, "duration": integer],
      "required": ["index", "pitch", "start", "duration"], "additionalProperties": false,
    ]
    let schema: Fields = [
      "type": "object",
      "properties": [
        "bar": integer, "voice": integer, "beat": ["type": "number"], "comment": ["type": "string"],
        "events": ["type": "array", "items": item],
      ], "required": ["bar", "voice", "beat", "comment", "events"], "additionalProperties": false,
    ]
    let text = String(decoding: try JSONSerialization.data(withJSONObject: context), as: UTF8.self)
    var content: [Fields] = [["type": "input_text", "text": text]]
    if let audio {
      content.append([
        "type": "input_audio", "audio_url": "data:audio/wav;base64," + audio.base64EncodedString(),
      ])
    }
    let instructions = """
      Review a musician's take for a classical score. Read their cue and request. Return a proposed placement, never claim an edit was committed. Use only events supplied in take, each at most once. Keep the complete phrase except for likely speech or errors. If uncertain retain the source notes and explain briefly. No invented continuation. Take tuples are [zero-based index, MIDI pitch, relative onset, duration, model score in percent]. Reference bar tuples are [pitch, onset in bar, duration, voice]. Durations and starts use sixteenths, MIDI pitch is sounding. Destination bar, beat, voice are one-based. Give a concise comment about any uncertainty or collision. Consider audio only where supplied.
      """
    let body: Fields = [
      "model": "gpt-6.3-astra", "store": false, "instructions": instructions,
      "input": [["role": "user", "content": content]],
      "text": [
        "format": [
          "type": "json_schema", "name": "phrase_review", "strict": true, "schema": schema,
        ]
      ],
    ]
    return try JSONSerialization.data(withJSONObject: body)
  }
  static func parse(_ data: Data) throws -> PhraseReview {
    let response = try JSONSerialization.jsonObject(with: data) as? Fields
    for item in response?["output"] as? [Fields] ?? [] {
      for block in item["content"] as? [Fields] ?? [] {
        if block["type"] as? String == "output_text", let text = block["text"] as? String {
          return try JSONDecoder().decode(PhraseReview.self, from: Data(text.utf8))
        }
      }
    }
    throw Problem("No complete review was returned. Try a shorter range.")
  }
  static func sample(_ url: URL, start: Double, length: Double) throws -> Data {
    let p = Process()
    let path = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first {
      FileManager.default.isExecutableFile(atPath: $0)
    }
    guard let path else { throw Problem("FFmpeg is required to include audio.") }
    let out = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: out) }
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = [
      "-nostdin", "-v", "error", "-ss", String(start), "-i", url.path, "-t",
      String(min(12, length)), "-vn", "-ac", "1", "-ar", "24000", out.path,
    ]
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Problem("Unable to read the recording.") }
    let data = try Data(contentsOf: out)
    guard data.count > 100 else { throw Problem("The selected range is empty.") }
    return data
  }
}

final class AssistantReview: ObservableObject {
  @Published var key = ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? ""
  @Published var request = ""
  @Published var audio = false
  @Published var busy = false
  @Published var message = ""
  @Published var answer: PhraseReview?
  var phrase = [Note]()
  var revision = UUID()
  var take = UUID()
  var task: Task<Void, Never>?
  func valid(_ e: Editor) -> Bool { revision == e.revision && take == e.take }
  func reset() {
    task?.cancel()
    busy = false
    answer = nil
    phrase = []
    audio = false
    message = ""
  }
  @MainActor func ask(_ e: Editor) {
    guard !busy, !key.isEmpty, !e.clip.isEmpty, e.clip.count <= 128 else { return }
    revision = e.revision
    take = e.take
    let captured = e.clip
    let score = e.score
    let media = e.media
    let start = e.analyzedStart
    let length = e.analyzedLength
    let include = audio
    let context: Fields = [
      "request": request, "cue": e.instruction, "bar": e.bar, "voice": e.voice,
      "beat": Double(e.cursor % score.span) * Double(score.meterUnit) / 16 + 1,
      "instrument": instruments[score.instrument], "bpm": score.bpm, "bars": score.bars,
      "beats": score.beats, "beatUnit": score.meterUnit,
      "take": captured.enumerated().map { i, n in
        [i, n.p, n.t, n.d, Int((n.confidence ?? 0) * 100)]
      },
      "reference": score.notes.filter { $0.t / score.span == e.bar - 1 }.prefix(64).map {
        [$0.p, $0.t % score.span, $0.d, $0.v]
      },
    ]
    busy = true
    message = "Reviewing…"
    answer = nil
    let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
    task = Task { @MainActor in
      defer { if !Task.isCancelled { busy = false } }
      do {
        var excerpt: Data?
        if include, let media {
          excerpt = try await Task.detached {
            try PhraseReview.sample(media, start: start, length: length)
          }.value
        }
        try Task.checkCancellation()
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.addValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.addValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try PhraseReview.payload(context, audio: excerpt)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, res) = try await session.data(for: req)
        try Task.checkCancellation()
        guard let http = res as? HTTPURLResponse, http.statusCode == 200 else {
          throw Problem(
            "API request failed (\((res as? HTTPURLResponse)?.statusCode ?? 0)). Check your key, model access and quota."
          )
        }
        let result = try PhraseReview.parse(data)
        phrase = try result.phrase(from: captured, score: score)
        guard valid(e) else { throw Problem("The take or destination changed. Review again.") }
        answer = result
        message = result.comment
      } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
  }
}
struct ReviewPanel: View {
  @ObservedObject var e: Editor
  @ObservedObject var ai: AssistantReview
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Astra review").font(.custom("Baskerville", size: 24))
      Text("GPT-6.3 Astra · Optional API").foregroundStyle(.secondary)
      SecureField("OpenAI API key", text: $ai.key)
      Text("Key stays in memory until quit. API usage is billed separately.").font(.caption)
        .foregroundStyle(.secondary)
      if e.clip.isEmpty {
        Button("Record or import a take") { e.panel = 0 }
      } else if e.clip.count > 128 {
        Text("Select a shorter source range with at most 128 notes.")
      } else {
        Text(e.location).font(.headline)
        if !e.instruction.isEmpty { Text(e.instruction).italic() }
        TextField("Check my rhythm and voicing…", text: $ai.request, axis: .vertical).lineLimit(
          3...6
        ).textFieldStyle(.roundedBorder)
        Toggle("Include first 12 seconds of source", isOn: $ai.audio)
        Text(
          "Send the prompt, spoken cue, take, current bar and meter to OpenAI. Audio is included only when checked."
        ).font(.caption).foregroundStyle(.secondary)
        if ai.busy {
          Button("Cancel") { ai.reset() }
        } else {
          Button("Send for review") { ai.ask(e) }.disabled(ai.key.isEmpty || e.busy || e.recording)
            .buttonStyle(.borderedProminent)
        }
        Text(ai.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        if let answer = ai.answer, ai.valid(e), !ai.phrase.isEmpty {
          Text(
            "\(ai.phrase.count) notes · Bar \(answer.bar), beat \(answer.beat,specifier:"%g"), voice \(answer.voice)"
          ).font(.headline)
          Button("Audition") {
            e.stop()
            e.audition(ai.phrase)
          }
          Button("Preview in clipboard") {
            guard ai.valid(e) else { return }
            e.go(
              (answer.bar - 1) * e.score.span
                + Int((answer.beat - 1) * Double(16 / e.score.meterUnit)))
            e.voice = answer.voice
            e.originalTake = e.clip
            e.clip = ai.phrase
            e.take = UUID()
            e.panel = 0
          }
        }
      }
    }
  }
}
