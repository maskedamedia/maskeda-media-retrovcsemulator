import AppKit
import EmulatorCore
import SwiftUI

/// Capture one lossless picture and a tenth of a second of stereo per segment.
@MainActor
final class MediaHistory {
  static let shared = MediaHistory()
  struct Segment {
    let width, height: Int
    let number: UInt64
    let pixels: NSData
    let stereo: [Int16]
    var bytes: Int { pixels.length + stereo.count * 2 }
    var video: VideoFrame? {
      guard let data = try? pixels.decompressed(using: .lz4), data.length == width * height * 4
      else { return nil }
      return VideoFrame(
        width: width, height: height, pixels: Array(data as Data), frameNumber: number)
    }
  }
  private(set) var segments: [Segment] = []
  private(set) var rate = 31440.0
  private var samples: [Int16] = []
  private var count = 0
  private var bytes = 0
  var latest: VideoFrame?
  func clear() {
    segments = []
    samples = []
    bytes = 0
    count = 0
    latest = nil
  }
  func add(_ frame: Playback.Frame, extended: Bool) {
    latest = frame.video
    rate = frame.sampleRate
    samples.append(contentsOf: frame.stereo)
    count += 1
    guard count >= Int(frame.fps / 10) else { return }
    defer {
      count = 0
      samples = []
    }
    let v = frame.video
    guard let packed = try? (Data(v.pixels) as NSData).compressed(using: .lz4) else { return }
    let segment = Segment(
      width: v.width, height: v.height, number: v.frameNumber, pixels: packed, stereo: samples)
    segments.append(segment)
    bytes += segment.bytes
    while segments.count > (extended ? 300 : 30) || bytes > 48 * 1024 * 1024 {
      bytes -= segments.removeFirst().bytes
    }
  }
}

@MainActor
final class Audition: ObservableObject {
  @Published var playing = false
  @Published var video: VideoFrame?
  @Published var wave: [Double] = []
  @Published var hot = false
  @Published var levels = [Double](repeating: 0, count: 14)
  private var output = AudioOutput()
  private var timer: Timer?
  private var index = 0
  private var processor = AudioProcessor()
  private var parts: [MediaHistory.Segment] = []
  func stop() {
    timer?.invalidate()
    timer = nil
    output.stop()
    parts = []
    video = nil
    playing = false
    processor = AudioProcessor()
  }
  func start(replay: Bool) {
    stop()
    let source = MediaHistory.shared
    parts = Array(source.segments.suffix(replay ? 300 : 30))
    guard !parts.isEmpty else { return }
    index = 0
    playing = true
    output.start(rate: source.rate)
    step(replay: replay)
    let clock = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.step(replay: replay) }
    }
    clock.fireDate = Date().addingTimeInterval(0.07)
    timer = clock
    RunLoop.main.add(clock, forMode: .common)
  }
  private func step(replay: Bool) {
    guard playing, !parts.isEmpty else { return }
    if index == parts.count {
      if replay {
        stop()
        return
      }
      index = 0
    }
    let part = parts[index]
    index += 1
    video = part.video
    let rate = MediaHistory.shared.rate
    var opt = Preferences.shared.options
    opt.speed = 1
    opt.latency = 1
    output.configure(opt)
    let mix = processor.process(
      part.stereo, rate: rate, effects: opt.audioEffects ?? AudioEffects(),
      center: opt.centerAudio != false, warm: opt.filter)
    output.monitor(mix)
    wave = stride(from: 0, to: min(mix.count, 1024), by: 2).map { Double(mix[$0]) / 32768 }
    hot = mix.contains { abs(Int($0)) >= 32440 }
    levels = AudioMeter.measure(mix, rate: rate)
  }
}

private struct Monitor: NSViewRepresentable {
  let frame: VideoFrame
  let options: Options
  func makeCoordinator() -> MetalFrameRenderer { MetalFrameRenderer() }
  func makeNSView(context: Context) -> NSView { context.coordinator.makeView() }
  func updateNSView(_ view: NSView, context: Context) {
    context.coordinator.configure(options)
    context.coordinator.display(frame: frame)
  }
}

struct MediaPreview: View {
  var audio = false
  var replay = false
  @ObservedObject var prefs = Preferences.shared
  @StateObject private var player = Audition()
  @State private var compare = false
  var body: some View {
    VStack(spacing: 8) {
      if let frame = player.video ?? MediaHistory.shared.latest {
        if !audio {
          HStack(spacing: 3) {
            if compare { Monitor(frame: frame, options: Options()).accessibilityLabel("Original") }
            Monitor(frame: frame, options: prefs.options).accessibilityLabel("Processed")
          }.frame(height: replay ? 405 : 164)
        } else {
          Canvas { context, size in
            var trace = Path()
            for (i, sample) in player.wave.enumerated() {
              let p = CGPoint(x: Double(i) * size.width / 512, y: (1 - sample) * size.height / 2)
              if i == 0 { trace.move(to: p) } else { trace.addLine(to: p) }
            }
            context.stroke(trace, with: .color(player.hot ? .orange : .cyan), lineWidth: 1)
          }.frame(height: 58).background(
            .black.opacity(0.78), in: RoundedRectangle(cornerRadius: 5)
          )
          .accessibilityLabel("Left channel waveform")
          if player.hot {
            Text("Near full scale · reduce EQ gain or peak ceiling").foregroundStyle(.orange)
          }
          HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<12, id: \.self) { i in
              RoundedRectangle(cornerRadius: 2).fill(.cyan.gradient).frame(
                height: max(2, 58 * player.levels[i]))
            }
          }.frame(height: 60).accessibilityLabel("Spectrum, low to high")
          ForEach(0..<2, id: \.self) { channel in
            HStack {
              Text(channel == 0 ? "L" : "R")
              ProgressView(value: player.levels[12 + channel])
              Text(String(format: "%.1f dB", 20 * log10(max(0.0001, player.levels[12 + channel]))))
                .monospacedDigit().frame(width: 72)
            }
          }
        }
        HStack {
          Button(player.playing ? "Stop" : replay ? "Replay" : "Audition") {
            if player.playing { player.stop() } else { player.start(replay: replay) }
          }
          .disabled(MediaHistory.shared.segments.isEmpty)
          if !audio { Toggle("Compare", isOn: $compare) }
          Spacer()
          Text("Frame \(frame.frameNumber)").font(.caption).monospacedDigit()
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
      if $0.object is InputWindow { player.stop() }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification))
    { _ in player.stop() }
    .onDisappear { player.stop() }.onAppear { if replay { player.start(replay: true) } }
  }
}
