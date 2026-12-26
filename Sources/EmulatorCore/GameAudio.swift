import CProSystem

/// One emulation producer and one audio callback share a preallocated ring.
/// The callback never locks, allocates, or calls back into the player.
public final class GameAudio: @unchecked Sendable {
  @MainActor private var processor = AudioProcessor()
  private let ring: OpaquePointer

  public init?() {
    guard let storage = audio_ring_create() else { return nil }
    ring = storage
  }

  deinit { audio_ring_destroy(ring) }

  @MainActor public func flush() {
    processor = AudioProcessor()
    audio_ring_flush(ring)
  }

  @MainActor public func setVolume(_ volume: Double) {
    let value = volume.isFinite ? min(max(volume, 0), 1) : 0
    audio_ring_gain(ring, UInt32((value * 100).rounded()))
  }

  @MainActor @discardableResult
  public func append(_ stereo: [Int16], latency: Int, center: Bool, warm: Bool) -> Bool {
    guard stereo.count.isMultiple(of: 2), (1...4).contains(latency) else { return false }
    let samples = processor.process(
      stereo, rate: 31440, effects: AudioEffects(), center: center, warm: warm)
    return appendMix(samples, latency: latency)
  }

  @MainActor public func appendMix(_ samples: [Int16], latency: Int) -> Bool {
    guard samples.count.isMultiple(of: 2), (1...4).contains(latency) else { return false }
    return samples.withUnsafeBufferPointer {
      audio_ring_write(ring, $0.baseAddress, $0.count / 2, UInt32(latency))
    }
  }

  @discardableResult
  public func render(
    left: UnsafeMutableBufferPointer<Float>, right: UnsafeMutableBufferPointer<Float>
  ) -> Int {
    let frames = min(left.count, right.count)
    guard frames > 0 else { return 0 }
    return audio_ring_render(ring, left.baseAddress, right.baseAddress, frames)
  }
}

/// Sample levels before device gain. Accumulate off the real-time output callback.
public struct SignalLevels {
  public init() {}
  public private(set) var peak = 0
  public private(set) var sampleCount = 0
  public private(set) var fullScale = 0
  private var power = 0.0
  public var rms: Double { sampleCount == 0 ? 0 : (power / Double(sampleCount)).squareRoot() }
  public mutating func add(_ samples: [Int16]) {
    for sample in samples {
      let value = Int(sample)
      peak = max(peak, abs(value))
      power += Double(value * value)
      if sample == .min || sample == .max { fullScale += 1 }
    }
    sampleCount += samples.count
  }
}
