import AVFoundation
import AppKit
import CoreAudioKit
import CoreMIDI

final class Performance {
  private var engine = AVAudioEngine()
  private var units = [AVAudioUnitMIDIInstrument]()
  private var rack = [Int]()
  private var mixers = [AVAudioMixerNode]()
  private var hall = AVAudioUnitReverb()
  private var requests = [Int: UUID]()
  private let scheduler = DispatchQueue(label: "studio.notabene.events", qos: .userInteractive)
  private var timer: DispatchSourceTimer?
  private struct Event {
    var time: Double
    var part: Int
    var note: Note
    var on: Bool
  }
  private var custom = [Int: AVAudioUnitMIDIInstrument]()
  private var midi = MIDIClientRef()
  private var input = MIDIEndpointRef()
  private var capturing = false
  func openInput() {
    guard input == 0 else { return }
    if midi == 0 {
      guard MIDIClientCreateWithBlock("Nota Bene" as CFString, &midi, nil) == 0 else { return }
      MIDISourceCreateWithProtocol(midi, "Nota Bene • Performance" as CFString, ._2_0, &output)
    }
    MIDIDestinationCreateWithProtocol(midi, "Nota Bene • Step Entry" as CFString, ._2_0, &input) {
      list, _ in
      MIDIEventListForEachEvent(
        list,
        { _, _, event in
          guard event.type.rawValue == 4, event.channelVoice2.status.rawValue == 9 else { return }
          let key = Int(event.channelVoice2.note.number)
          let velocity = Int(event.channelVoice2.note.velocity)
          guard velocity > 0, (21...108).contains(key) else { return }
          DispatchQueue.main.async {
            guard studio.midiEntry, !studio.playing, !studio.recording else { return }
            studio.step(key, velocity: UInt16(velocity))
          }
        }, nil)
    }
  }
  private var output = MIDIEndpointRef()
  private var editors = [Int: NSWindow]()
  lazy var plugins = AVAudioUnitComponentManager.shared().components(
    matching: AudioComponentDescription(
      componentType: kAudioUnitType_MusicDevice, componentSubType: 0, componentManufacturer: 0,
      componentFlags: 0, componentFlagsMask: 0)
  ).sorted { $0.name < $1.name }

  func clearPlugins() {
    stop()
    for window in editors.values { window.close() }
    requests.removeAll()
    editors.removeAll()
    custom.removeAll()
    rack = []
  }
  func select(_ index: Int, part: Int, done: @escaping (Bool, String) -> Void) {
    stop()
    editors[part]?.close()
    editors[part] = nil
    custom[part] = nil
    rack = []
    let token = UUID()
    requests[part] = token
    guard plugins.indices.contains(index) else {
      done(true, "Built-in instrument")
      return
    }
    let component = plugins[index]
    AVAudioUnit.instantiate(with: component.audioComponentDescription, options: []) { node, error in
      DispatchQueue.main.async {
        guard self.requests[part] == token else { return }
        guard let synth = node as? AVAudioUnitMIDIInstrument else {
          done(false, error?.localizedDescription ?? "Could not load instrument")
          return
        }
        self.custom[part] = synth
        self.rack = []
        done(true, component.name)
        self.showEditor(part)
      }
    }
  }
  func showEditor(_ part: Int) {
    if let editor = editors[part] {
      editor.makeKeyAndOrderFront(nil)
      return
    }
    guard let unit = custom[part] else { return }
    unit.auAudioUnit.requestViewController { controller in
      DispatchQueue.main.async {
        guard let controller, self.custom[part] === unit else { return }
        let w = NSWindow(contentViewController: controller)
        w.isReleasedWhenClosed = false
        self.editors[part] = w
        w.makeKeyAndOrderFront(nil)
      }
    }
  }
  private func prepare(_ score: Score) throws {
    let parts = score.parts
    let ids = parts.map(\.instrument)
    if rack != ids || !engine.isRunning {
      engine.stop()
      for node in units { engine.detach(node) }
      units = []
      mixers = []
      rack = []
      engine = AVAudioEngine()
      hall = AVAudioUnitReverb()
      hall.loadFactoryPreset(.mediumHall)
      let bus = AVAudioMixerNode()
      engine.attach(bus)
      engine.attach(hall)
      engine.connect(bus, to: hall, format: nil)
      engine.connect(hall, to: engine.mainMixerNode, format: nil)
      for (i, id) in ids.enumerated() {
        let synth: AVAudioUnitMIDIInstrument
        if let plugin = custom[i] {
          synth = plugin
        } else {
          let sampler = AVAudioUnitSampler()
          let dls = URL(
            fileURLWithPath:
              "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
          )
          try sampler.loadSoundBankInstrument(
            at: dls, program: UInt8(programs[id]), bankMSB: 0x79, bankLSB: 0)
          synth = sampler
        }
        let mixer = AVAudioMixerNode()
        engine.attach(synth)
        engine.attach(mixer)
        engine.connect(synth, to: mixer, format: nil)
        engine.connect(mixer, to: bus, format: nil)
        units.append(synth)
        mixers.append(mixer)
      }
      try engine.start()
      rack = ids
    }
    hall.wetDryMix = Float(score.room ?? 14)
    for (i, part) in parts.enumerated() {
      mixers[i].outputVolume = Float(part.mix.volume) / 100
      mixers[i].pan = Float(part.mix.pan) / 100
    }
    if midi == 0 && MIDIClientCreateWithBlock("Nota Bene" as CFString, &midi, nil) == 0 {
      MIDISourceCreateWithProtocol(midi, "Nota Bene • Performance" as CFString, ._2_0, &output)
    }
  }
  private func send(_ n: Note, _ on: Bool, _ part: Int) {
    let unit = units[part]
    let p = UInt8(n.p)
    let c = UInt8(n.v - 1)
    if on {
      unit.startNote(p, withVelocity: UInt8(n.attack), onChannel: c)
    } else {
      unit.stopNote(p, onChannel: c)
    }
    guard output != 0 else { return }
    let msg =
      on
      ? MIDI2NoteOn(UInt8(part), c, p, 0, 0, n.velocity16 ?? UInt16(n.attack * 65535 / 127))
      : MIDI2NoteOff(UInt8(part), c, p, 0, 0, 0)
    emit(msg)
    if on, let pressure = n.pressure { emit(MIDI2PolyPressure(UInt8(part), c, p, pressure)) }
  }
  private func emit(_ msg: MIDIMessage_64) {
    let words = [msg.word0, msg.word1]
    var list = MIDIEventList()
    withUnsafeMutablePointer(to: &list) { ptr in
      let packet = MIDIEventListInit(ptr, ._2_0)
      _ = MIDIEventListAdd(ptr, MemoryLayout<MIDIEventList>.size, packet, 0, 2, words)
      MIDIReceivedEventList(output, ptr)
    }
  }
  private var sounding = [UUID: Event]()
  func stop() {
    if capturing {
      engine.mainMixerNode.removeTap(onBus: 0)
      capturing = false
    }
    scheduler.sync {
      timer?.cancel()
      timer = nil
      for event in sounding.values { send(event.note, false, event.part) }
      sounding.removeAll()
    }
  }
  func play(_ notes: [Note], score: Score, from: Int, capture: URL? = nil) throws {
    try perform([(score.index, notes)], score: score, from: from, capture: capture)
  }
  func perform(_ tracks: [(Int, [Note])], score: Score, from: Int, capture: URL? = nil) throws {
    stop()
    try prepare(score)
    if let capture {
      let mixer = engine.mainMixerNode
      let format = mixer.outputFormat(forBus: 0)
      var settings = format.settings
      settings[AVLinearPCMIsNonInterleaved] = false
      let file = try AVAudioFile(forWriting: capture, settings: settings)
      mixer.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        do { try file.write(from: buffer) } catch {
          DispatchQueue.main.async {
            studio.stop()
            studio.status = error.localizedDescription
          }
        }
      }
      capturing = true
    }
    var events = [Event]()
    for (part, notes) in tracks {
      for source in notes where source.end > from {
        let n = score.performed(source)
        let delay = max(0, Double(n.t - from) * score.seconds + Double(n.offset) / 1000)
        let end = delay + max(0.04, (n.gate - Double(max(0, from - n.t))) * score.seconds)
        events.append(Event(time: delay, part: part, note: n, on: true))
        events.append(Event(time: end, part: part, note: n, on: false))
      }
    }
    events.sort { $0.time == $1.time ? (!$0.on && $1.on) : $0.time < $1.time }
    let timeline = events
    guard !timeline.isEmpty else { return }
    scheduler.sync {
      var index = 0
      let origin = DispatchTime.now()
      let source = DispatchSource.makeTimerSource(flags: .strict, queue: scheduler)
      timer = source
      source.setEventHandler { [weak self] in
        guard let self else { return }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - origin.uptimeNanoseconds) / 1e9
        while index < timeline.count && timeline[index].time <= elapsed + 0.0002 {
          let item = timeline[index]
          self.sounding[item.note.id] = item.on ? item : nil
          self.send(item.note, item.on, item.part)
          index += 1
        }
        if index < timeline.count {
          self.timer?.schedule(deadline: origin + timeline[index].time, leeway: .microseconds(150))
        } else {
          self.timer?.cancel()
          self.timer = nil
        }
      }
      source.schedule(deadline: origin + timeline[0].time)
      source.resume()
    }
  }
}
