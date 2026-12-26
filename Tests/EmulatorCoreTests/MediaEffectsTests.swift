import Foundation
import Testing

@testable import EmulatorCore

private func mix(_ input: [Int16], _ effects: AudioEffects) -> [Int16] {
  var processor = AudioProcessor()
  return processor.process(input, rate: 31440, effects: effects, center: false, warm: false)
}

@Test func dryMixIsExactAndWidthPreservesMono() {
  let samples = [Int16](repeating: 4000, count: 2048)
  var settings = AudioEffects()
  #expect(mix([.min, .max, 0, 3], settings) == [.min, .max, 0, 3])
  settings.width = 1
  let widened = mix(samples, settings)
  #expect(widened[640] > widened[641])
  #expect(widened[640] + widened[641] == 8000)
  #expect(mix([0], settings).isEmpty)
}

@Test func equalizerBandsAndTVAffectExpectedFrequencies() {
  func power(_ hz: Double, _ settings: AudioEffects) -> Double {
    var input: [Int16] = []
    for i in 0..<4096 {
      let sample = Int16(3000 * sin(2 * .pi * hz * Double(i) / 31440))
      input += [sample, sample]
    }
    return mix(input, settings).dropFirst(2048).reduce(0) { $0 + Double($1) * Double($1) }
  }
  let flat = AudioEffects()
  for (band, hz) in [
    (\AudioEffects.bass, 60.0), (\AudioEffects.mids, 800), (\AudioEffects.treble, 9000),
  ] {
    var settings = flat
    settings[keyPath: band] = 6
    #expect(power(hz, settings) > 2 * power(hz, flat))
    settings[keyPath: band] = -6
    #expect(power(hz, settings) < 0.65 * power(hz, flat))
  }
  var tv = flat
  tv.television = 1
  #expect(power(60, tv) < 0.2 * power(60, flat))
  #expect(power(10000, tv) < 0.5 * power(10000, flat))
}

@Test func effectsHandleMaxGainAndFrameBoundaries() {
  var processor = AudioProcessor()
  var settings = AudioEffects()
  settings.bass = 9
  settings.treble = 9
  settings.mids = 9
  settings.width = 1
  let input = [Int16](repeating: 30000, count: 1048)
  let first = processor.process(input, rate: 31440, effects: settings, center: false, warm: false)
  let second = processor.process(input, rate: 31440, effects: settings, center: false, warm: false)
  #expect(first + second == mix(input + input, settings))
  #expect(first.allSatisfy { $0 > 0 && $0 < .max })
}

@Test func edgeFiltersPreservePixelColorsAndSource() {
  let dot: [UInt8] = [255, 0, 0, 255]
  let black: [UInt8] = [0, 0, 0, 255]
  let pixels = [black, dot, black, dot, black, black, black, black, black].flatMap { $0 }
  let source = VideoFrame(width: 3, height: 3, pixels: pixels, frameNumber: 42)
  var fx = PictureEffects()
  #expect(source.enhanced(fx).pixels == pixels)
  for scale in 2...4 {
    fx.scale = scale
    let frame = source.enhanced(fx)
    #expect(frame.width == 3 * scale && frame.height == 3 * scale && frame.frameNumber == 42)
    #expect(frame.pixels[(scale * frame.width + scale) * 4] == 255)
    #expect(frame.pixels[((scale + 1) * frame.width + scale + 1) * 4] == 0)
    #expect(frame.pixels.allSatisfy { $0 == 0 || $0 == 255 })
  }
  #expect(source.pixels == pixels)
}

@Test func colorControlsPreserveAlphaAndClamp() {
  let frame = VideoFrame(width: 1, height: 1, pixels: [255, 0, 0, 255], frameNumber: 1)
  var fx = PictureEffects()
  fx.saturation = 0
  #expect(frame.enhanced(fx).pixels == [54, 54, 54, 255])
  fx.contrast = 0
  fx.brightness = 0.1
  #expect(frame.enhanced(fx).pixels == [153, 153, 153, 255])
  fx.scale = .max
  #expect(frame.enhanced(fx).pixels == frame.pixels)
}
