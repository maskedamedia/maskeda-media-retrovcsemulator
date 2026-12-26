import AVFoundation

/// Write the native-rate mix on the producer side, outside the device callback.
@MainActor
final class WaveRecording {
  private var file: AVAudioFile?
  private let buffer: AVAudioPCMBuffer
  private(set) var frames: Int64 = 0
  let url: URL

  init(url: URL, rate: Double) throws {
    self.url = url
    guard
      let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 2, interleaved: true),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)
    else { throw CocoaError(.fileWriteUnknown) }
    self.buffer = buffer
    file = try AVAudioFile(
      forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
  }

  func append(_ samples: [Int16]) throws {
    guard let file, let target = buffer.int16ChannelData?[0], samples.count.isMultiple(of: 2),
      samples.count / 2 <= Int(buffer.frameCapacity)
    else { throw CocoaError(.fileWriteUnknown) }
    let count = samples.count / 2
    guard frames + Int64(count) < 1_073_740_000 else { throw CocoaError(.fileWriteOutOfSpace) }
    buffer.frameLength = AVAudioFrameCount(count)
    samples.withUnsafeBufferPointer { source in
      if let base = source.baseAddress { target.update(from: base, count: samples.count) }
    }
    try file.write(from: buffer)
    frames += Int64(count)
  }

  func finish() { file = nil }
}
