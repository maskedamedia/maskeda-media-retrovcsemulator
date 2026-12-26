import AVFoundation
import EmulatorCore

@MainActor
final class AudioOutput {
  private var engine: AVAudioEngine?
  private var queue: GameAudio?
  private var settings = Options()
  private var processor = AudioProcessor()
  private var levels = SignalLevels()

  func takeLevels() -> String {
    defer { levels = SignalLevels() }
    guard levels.sampleCount > 0 else { return "Mix inactive" }
    func db(_ value: Double) -> String {
      value > 0 ? String(format: "%.1f", 20 * log10(value / 32768)) : "−∞"
    }
    return "Mix peak " + db(Double(levels.peak)) + " dBFS  |  RMS " + db(levels.rms)
      + " dBFS  |  Full scale " + String(levels.fullScale)
  }
  private(set) var recording: WaveRecording?
  private(set) var movie: MovieRecording?
  func startMovie(_ url: URL, frame: VideoFrame, fps: Double) throws {
    movie = try MovieRecording(url: url, frame: frame, fps: fps, rate: rate)
  }
  func stopMovie() throws {
    let current = movie
    movie = nil
    try current?.finish()
  }
  private var route = ""
  private var rate = 31440.0
  private(set) var outputDelay = 0.0
  func restartIfNeeded(force: Bool = false) {
    let uid =
      UserDefaults.standard.string(forKey: Preferences.shared.console.settingsKey("sound.output"))
      ?? ""
    if force || uid != route || engine?.isRunning != true { start(rate: rate) }
  }

  func beginRecording(at url: URL) throws {
    recording = try WaveRecording(url: url, rate: rate)
  }

  func endRecording() {
    recording?.finish()
    recording = nil
  }
  private var observer: NSObjectProtocol?

  nonisolated private static func source(_ format: AVAudioFormat, _ queue: GameAudio)
    -> AVAudioSourceNode
  {
    AVAudioSourceNode(format: format) { _, _, frames, list in
      let buffers = UnsafeMutableAudioBufferListPointer(list)
      let count = Int(frames)
      guard buffers.count == 2,
        buffers[0].mDataByteSize >= count * MemoryLayout<Float>.size,
        buffers[1].mDataByteSize >= count * MemoryLayout<Float>.size,
        let left = buffers[0].mData, let right = buffers[1].mData
      else { return kAudio_ParamError }
      queue.render(
        left: .init(start: left.assumingMemoryBound(to: Float.self), count: count),
        right: .init(start: right.assumingMemoryBound(to: Float.self), count: count))
      return noErr
    }
  }

  func start(rate: Double) {
    self.rate = rate
    stopDevice()
    let engine = AVAudioEngine()
    route =
      UserDefaults.standard.string(forKey: Preferences.shared.console.settingsKey("sound.output"))
      ?? ""
    if !SoundDevice.route(engine, to: route) {
      Retro7800Log.info("Preferred device unavailable. Using system output.")
    }
    guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0,
      let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
      let queue = GameAudio()
    else { return }
    let node = Self.source(format, queue)
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    do {
      try engine.start()
      outputDelay = engine.outputNode.presentationLatency
      self.engine = engine
      self.queue = queue
      configure(settings)
      observer = NotificationCenter.default.addObserver(
        forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
      ) { [weak self, weak queue] _ in
        Task { @MainActor in
          guard let self, let queue, self.queue === queue, self.engine?.isRunning == false else {
            return
          }
          self.start(rate: rate)
        }
      }
    } catch {
      Retro7800Log.error("Audio unavailable: \(error.localizedDescription)")
    }
  }

  func configure(_ options: Options) {
    if settings.speed != options.speed || settings.mute != options.mute
      || settings.latency != options.latency || settings.filter != options.filter
      || settings.centerAudio != options.centerAudio
      || settings.audioEffects != options.audioEffects
    {
      flush()
    }
    settings = options
    queue?.setVolume(options.mute || options.speed != 1 ? 0 : options.volume)
  }

  func enqueue(_ frame: Playback.Frame) {
    guard settings.speed == 1, !settings.mute || recording != nil || movie != nil else { return }
    let samples = processor.process(
      frame.stereo, rate: frame.sampleRate,
      effects: settings.audioEffects ?? AudioEffects(), center: settings.centerAudio != false,
      warm: settings.filter)
    SignalTap.shared.record(samples, frame)
    if settings.counter || settings.debug { levels.add(samples) }
    if let movie {
      do {
        try movie.append(
          frame.video.enhanced(settings.pictureEffects ?? PictureEffects()), stereo: samples)
      } catch {
        try? stopMovie()
        recordingFailed?(error)
      }
    }
    do { try recording?.append(samples) } catch {
      endRecording()
      recordingFailed?(error)
    }
    guard !settings.mute, let queue else { return }
    if !queue.appendMix(samples, latency: settings.latency) {
      queue.flush()
    }
  }

  func monitor(_ samples: [Int16]) {
    restartIfNeeded()
    guard !settings.mute else { return }
    _ = queue?.appendMix(samples, latency: 1)
  }

  var recordingFailed: ((Error) -> Void)?

  func flush() {
    levels = SignalLevels()
    processor = AudioProcessor()
    queue?.flush()
  }

  func stop() {
    levels = SignalLevels()
    do { try stopMovie() } catch { recordingFailed?(error) }
    endRecording()
    processor = AudioProcessor()
    stopDevice()
  }

  private func stopDevice() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    engine?.stop()
    engine = nil
    queue = nil
  }
}
