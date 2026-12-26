import Testing

@testable import EmulatorCore

private func readAudio(_ audio: GameAudio, _ frames: Int) -> (Int, [Float], [Float]) {
  var left = [Float](repeating: .nan, count: frames)
  var right = left
  let count = left.withUnsafeMutableBufferPointer { l in
    right.withUnsafeMutableBufferPointer { r in audio.render(left: l, right: r) }
  }
  return (count, left, right)
}

@Test @MainActor func audioWaitsForBufferAndPreservesStereo() throws {
  let audio = try #require(GameAudio())
  let block = Array(repeating: [Int16](arrayLiteral: 16384, -8192), count: 524).flatMap { $0 }
  #expect(audio.append(block, latency: 2, center: false, warm: false))
  let waiting = readAudio(audio, 128)
  #expect(waiting.0 == 0 && waiting.1.allSatisfy { $0 == 0 })
  #expect(audio.append(block, latency: 2, center: false, warm: false))
  let result = readAudio(audio, 1048)
  #expect(result.0 == 1048 && result.1.first == 0)
  #expect(result.1.last == 0.5 && result.2.last == -0.25)
  let gap = readAudio(audio, 128)
  #expect(gap.0 == 0 && gap.1.first == 0.5 && gap.1.last == 0)
  #expect(gap.2.first == -0.25 && gap.2.last == 0)
}

@Test @MainActor func audioFlushAndGainAreSmooth() throws {
  let audio = try #require(GameAudio())
  let block = [Int16](repeating: 16384, count: 1048)
  #expect(audio.append(block, latency: 1, center: false, warm: false))
  _ = readAudio(audio, 128)
  audio.setVolume(0.5)
  let change = readAudio(audio, 128)
  #expect(change.1[0] > 0.48 && change.1.last == 0.25)
  audio.flush()
  #expect(audio.append(block.map { -$0 }, latency: 1, center: false, warm: false))
  let next = readAudio(audio, 524)
  #expect(next.0 == 524 && next.1.first == 0.25 && next.1.last == -0.25)
  #expect(readAudio(audio, 128).0 == 0)
}

@Test @MainActor func audioRemovesOffsetAndSoftensTreble() throws {
  let audio = try #require(GameAudio())
  let constant = [Int16](repeating: 16384, count: 8192)
  #expect(audio.append(constant, latency: 1, center: true, warm: false))
  let centered = readAudio(audio, 4096)
  #expect(abs(centered.1[4095]) < 0.0001)
  let alternating = Array(repeating: [Int16](arrayLiteral: 16384, 0, -16384, 0), count: 256).flatMap
  { $0 }
  audio.flush()
  #expect(audio.append(alternating, latency: 1, center: true, warm: true))
  let soft = readAudio(audio, 512)
  #expect(abs(soft.1[511]) < 0.08)
  #expect(soft.2.last == 0)
}

@Test @MainActor func audioRingWrapsAndRejectsInvalidBlocks() throws {
  let audio = try #require(GameAudio())
  #expect(!audio.append([1], latency: 1, center: false, warm: false))
  #expect(!audio.append([1, 1], latency: 0, center: false, warm: false))
  let block = [Int16](repeating: 8192, count: 1248)
  for _ in 0..<13 {
    #expect(audio.append(block, latency: 4, center: false, warm: false))
  }
  #expect(!audio.append(block, latency: 4, center: false, warm: false))
  #expect(readAudio(audio, 7800).0 == 7800)
  #expect(audio.append(block, latency: 4, center: false, warm: false))
  let result = readAudio(audio, 936)
  #expect(result.0 == 936 && result.2.allSatisfy { $0 == 0.25 })
}

@Test func signalLevelsHandleSilenceAndSignedExtremes() {
  var meter = SignalLevels()
  #expect(meter.rms == 0)
  meter.add([0, 0])
  meter.add([-100, 100])
  #expect(meter.rms == 5000.0.squareRoot())
  #expect(meter.peak == 100)
  #expect(meter.fullScale == 0)
  meter.add([.max, .min])
  #expect(meter.peak == 32768)
  #expect(meter.fullScale == 2)
  #expect(meter.sampleCount == 6)
}
