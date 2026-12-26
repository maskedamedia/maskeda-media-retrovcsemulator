import Foundation

public struct AudioEffects: Codable, Equatable, Sendable {
  public var studio: StudioTone?
  public var bass = 0.0
  public var mids = 0.0
  public var treble = 0.0
  public var width = 0.0
  public var television = 0.0
  public init() {}
}

/// Runs only on the emulation thread. Playback and recording share this mix.
public struct AudioProcessor {
  private struct Channel {
    var offset = 0.0, warmTone = 0.0, low = 0.0, high = 0.0
    var cabinet = 0.0, cone = 0.0

    mutating func process(_ sample: Int16, _ tone: Tone) -> Double {
      var x = Double(sample) / 32768
      if tone.center {
        offset += 0.003 * (x - offset)
        x -= offset
      }
      if tone.warm {
        warmTone += 0.25 * (x - warmTone)
        x = warmTone
      }
      // Complementary bands sum back to the input at unity gain.
      low += tone.lowPass * (x - low)
      high += tone.highPass * (x - high)
      x = low * tone.bass + (high - low) * tone.mids + (x - high) * tone.treble
      if tone.tv > 0 {
        cabinet += tone.rollOff * (x - cabinet)
        cone += tone.speaker * (x - cabinet - cone)
        x += tone.tv * (tanh(1.65 * cone) * 0.78 - x)
      }
      return x
    }
  }

  private struct Tone {
    let center, warm: Bool
    let bass, mids, treble, tv, width, lowPass, highPass, rollOff, speaker: Double
    init(_ settings: AudioEffects, rate: Double, center: Bool, warm: Bool) {
      func gain(_ db: Double) -> Double { pow(10, min(9, max(-9, db)) / 20) }
      func coefficient(_ hz: Double) -> Double { 1 - exp(-2 * .pi * hz / rate) }
      self.center = center
      self.warm = warm
      bass = gain(settings.bass)
      mids = gain(settings.mids)
      treble = gain(settings.treble)
      tv = min(1, max(0, settings.television))
      width = min(1, max(0, settings.width)) * 0.42
      lowPass = coefficient(220)
      highPass = coefficient(3500)
      rollOff = coefficient(280)
      speaker = coefficient(4200)
    }
  }

  private var left = Channel(), right = Channel()
  private var delay = [Double](repeating: 0, count: 320)
  private var dynamics = Dynamics()
  private var index = 0
  public init() {}

  public mutating func process(
    _ input: [Int16], rate: Double, effects: AudioEffects, center: Bool, warm: Bool
  ) -> [Int16] {
    guard input.count.isMultiple(of: 2), rate.isFinite, rate > 0 else { return [] }
    if effects == AudioEffects(), !center, !warm { return input }
    let tone = Tone(effects, rate: rate, center: center, warm: warm)
    if let studio = effects.studio { dynamics.update(studio, rate: rate) }
    var output = input
    func pcm(_ x: Double) -> Int16 {
      Int16(min(32767, max(-32768, (x * 32768).rounded())))
    }
    for i in stride(from: 0, to: input.count, by: 2) {
      let l = left.process(input[i], tone)
      let r = right.process(input[i + 1], tone)
      // Opposite polarity on the delayed mono signal preserves the mono sum.
      let side = delay[index] * tone.width
      delay[index] = (l + r) / 2
      index = (index + 1) % delay.count
      var a = l + side
      var b = r - side
      if effects.studio != nil { dynamics.mix(&a, &b) }
      let peak = max(abs(a), abs(b))
      if peak > 0.9 {
        let trim = (0.9 + 0.099 * tanh((peak - 0.9) / 0.099)) / peak
        a *= trim
        b *= trim
      }
      output[i] = pcm(a)
      output[i + 1] = pcm(b)
    }
    return output
  }
}
