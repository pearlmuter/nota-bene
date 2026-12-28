import AVFoundation
import AppKit
import CoreAudioKit
import CoreMIDI

final class Performance {
  private var engine = AVAudioEngine()
  private var unit: AVAudioUnitMIDIInstrument?
  private var custom: AVAudioUnitMIDIInstrument?
  private var instrument = -1
  private var generation = 0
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
            studio.enter(key, velocity: max(1, velocity * 127 / 65535))
            studio.go(studio.cursor + studio.duration)
          }
        }, nil)
    }
  }
  private var output = MIDIEndpointRef()
  private var editor: NSWindow?
  lazy var plugins = AVAudioUnitComponentManager.shared().components(
    matching: AudioComponentDescription(
      componentType: kAudioUnitType_MusicDevice, componentSubType: 0, componentManufacturer: 0,
      componentFlags: 0, componentFlagsMask: 0)
  ).sorted { $0.name < $1.name }

  func select(_ index: Int, done: @escaping (String) -> Void) {
    stop()
    editor?.close()
    editor = nil
    custom = nil
    instrument = -1
    guard plugins.indices.contains(index) else {
      done("Built-in instruments")
      return
    }
    let component = plugins[index]
    AVAudioUnit.instantiate(with: component.audioComponentDescription, options: []) { node, error in
      DispatchQueue.main.async {
        self.custom = node as? AVAudioUnitMIDIInstrument
        self.instrument = -1
        done(error?.localizedDescription ?? component.name)
        self.showEditor()
      }
    }
  }
  func showEditor() {
    if let editor {
      editor.makeKeyAndOrderFront(nil)
      return
    }
    custom?.auAudioUnit.requestViewController { controller in
      DispatchQueue.main.async {
        guard let controller else { return }
        let w = NSWindow(contentViewController: controller)
        w.isReleasedWhenClosed = false
        self.editor = w
        w.makeKeyAndOrderFront(nil)
      }
    }
  }
  private func prepare(_ id: Int) throws {
    if instrument == id && engine.isRunning { return }
    engine.stop()
    if let unit { engine.detach(unit) }
    engine = AVAudioEngine()
    let synth: AVAudioUnitMIDIInstrument
    if let custom {
      synth = custom
    } else {
      let sampler = AVAudioUnitSampler()
      let dls = URL(
        fileURLWithPath:
          "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
      try sampler.loadSoundBankInstrument(
        at: dls, program: UInt8(programs[id]), bankMSB: 0x79, bankLSB: 0)
      synth = sampler
    }
    unit = synth
    engine.attach(synth)
    let room = AVAudioUnitReverb()
    room.loadFactoryPreset(.mediumHall)
    room.wetDryMix = 14
    engine.attach(room)
    engine.connect(synth, to: room, format: nil)
    engine.connect(room, to: engine.mainMixerNode, format: nil)
    try engine.start()
    instrument = id
    if midi == 0 && MIDIClientCreateWithBlock("Nota Bene" as CFString, &midi, nil) == 0 {
      MIDISourceCreateWithProtocol(midi, "Nota Bene • Performance" as CFString, ._2_0, &output)
    }
  }
  private func send(_ n: Note, _ on: Bool) {
    let p = UInt8(n.p)
    let c = UInt8(n.v - 1)
    if on {
      unit?.startNote(p, withVelocity: UInt8(n.attack), onChannel: c)
    } else {
      unit?.stopNote(p, onChannel: c)
    }
    guard output != 0 else { return }
    let msg =
      on
      ? MIDI2NoteOn(0, c, p, 0, 0, UInt16(n.attack * 65535 / 127)) : MIDI2NoteOff(0, c, p, 0, 0, 0)
    let words = [msg.word0, msg.word1]
    var list = MIDIEventList()
    withUnsafeMutablePointer(to: &list) { ptr in
      let packet = MIDIEventListInit(ptr, ._2_0)
      _ = MIDIEventListAdd(ptr, MemoryLayout<MIDIEventList>.size, packet, 0, 2, words)
      MIDIReceivedEventList(output, ptr)
    }
  }
  private var sounding = [UUID: Note]()
  func stop() {
    if capturing {
      engine.mainMixerNode.removeTap(onBus: 0)
      capturing = false
    }
    generation += 1
    for n in sounding.values { send(n, false) }
    sounding.removeAll()
  }
  func play(_ notes: [Note], score: Score, from: Int, capture: URL? = nil) throws {
    stop()
    try prepare(score.instrument)
    if let capture {
      let mixer = engine.mainMixerNode
      let format = mixer.outputFormat(forBus: 0)
      let file = try AVAudioFile(forWriting: capture, settings: format.settings)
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
    let token = generation
    let now = DispatchTime.now()
    for n in notes where n.end > from {
      let delay = max(0, Double(n.t - from) * score.seconds + Double(n.offset) / 1000)
      let end = delay + max(0.04, (n.gate - Double(max(0, from - n.t))) * score.seconds)
      DispatchQueue.main.asyncAfter(deadline: now + delay) {
        guard token == self.generation else { return }
        self.sounding[n.id] = n
        self.send(n, true)
      }
      DispatchQueue.main.asyncAfter(deadline: now + end) {
        guard token == self.generation else { return }
        self.sounding[n.id] = nil
        self.send(n, false)
      }
    }
  }
}
