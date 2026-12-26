import EmulatorCore
import SwiftUI

@MainActor final class SignalTap {
  static let shared = SignalTap()
  var active = false
  var samples = [Int16]()
  var sampleRate = 0.0
  var dimensions = ""
  var target = 0.0
  var gaps = [Double]()
  private var previous: Double?
  func reset() {
    sampleRate = 0
    samples = []
    gaps = []
    previous = nil
    dimensions = ""
    target = 0
  }
  func record(_ values: [Int16], _ frame: Playback.Frame) {
    guard active else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if let previous, now - previous < 0.25 {
      gaps.append((now - previous) * 1000)
      if gaps.count > 120 { gaps.removeFirst() }
    } else {
      gaps = []
    }
    previous = now
    samples = values
    sampleRate = frame.sampleRate
    dimensions = "\(frame.video.width) × \(frame.video.height)"
    target = 1000 / max(1, frame.fps)
  }
}

struct SignalScope: View {
  private let tap = SignalTap.shared
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
      let samples = tap.samples
      let bands = AudioMeter.measure(samples, rate: tap.sampleRate)
      let gaps = tap.gaps
      VStack(alignment: .leading, spacing: 12) {
        Text("Stereo mix").font(.title2.bold())
        Text("After effects, before speaker volume. Keep the game window active.").foregroundStyle(
          .secondary)
        if samples.count < 4 { Text("Waiting for normal-speed audio. Check mute and pause.") }
        Canvas { context, size in
          for channel in 0...1 {
            var trace = Path()
            let count = samples.count / 2
            for i in 0..<count {
              let point = CGPoint(
                x: Double(i) * size.width / Double(max(1, count - 1)),
                y: size.height
                  * (0.25 + 0.5 * Double(channel) - 0.23 * Double(samples[2 * i + channel]) / 32768)
              )
              if i == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
            }
            context.stroke(trace, with: .color(channel == 0 ? .cyan : .orange), lineWidth: 1.4)
          }
        }.frame(height: 120).background(.black, in: RoundedRectangle(cornerRadius: 6))
          .accessibilityLabel("Left and right audio waveforms")
        Text(
          String(
            format: "L %.1f dBFS    R %.1f dBFS    %.0f Hz", 20 * log10(max(0.0001, bands[12])),
            20 * log10(max(0.0001, bands[13])), tap.sampleRate)
        ).monospacedDigit()
        HStack(alignment: .bottom) {
          ForEach(0..<12, id: \.self) { i in
            Rectangle().fill(Color.accentColor).frame(height: max(2, bands[i] * 55))
              .accessibilityLabel("Frequency band \(i+1)").accessibilityValue(
                "\(Int(bands[i]*100)) percent")
          }
        }.frame(height: 55, alignment: .bottom)
        Text("Audio delivery  ·  " + tap.dimensions).font(.headline)
        if !gaps.isEmpty {
          let sorted = gaps.sorted()
          Text(
            String(
              format: "Target %.2f ms    Median %.2f ms    P95 %.2f ms", tap.target,
              sorted[sorted.count / 2], sorted[(sorted.count - 1) * 95 / 100])
          ).monospacedDigit()
        } else {
          Text("Waiting for frames")
        }
        Text("Last 120 audio submissions. Pauses over 250 ms reset the timing window.").font(
          .caption)
      }.padding(20).frame(width: 540, height: 445)
    }.onAppear {
      tap.reset()
      tap.active = true
    }.onDisappear {
      tap.active = false
      tap.reset()
    }
  }
}
