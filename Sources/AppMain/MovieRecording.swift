import AVFoundation
import EmulatorCore

/// Offline emulation timestamps exclude pauses and nonstandard speeds.
@MainActor
final class MovieRecording {
  private enum CaptureError: LocalizedError {
    case empty
    var errorDescription: String? {
      "No video was saved. Resume normal playback before stopping the recording."
    }
  }
  private let writer: AVAssetWriter
  private let video: AVAssetWriterInput
  private let audio: AVAssetWriterInput
  private let pixels: AVAssetWriterInputPixelBufferAdaptor
  private let destination: URL
  private let staging: URL
  private var count: Int64 = 0
  private var samples: Int64 = 0
  private let width, height: Int
  private let fps: Int32
  private let rate: Int32
  private let format: CMAudioFormatDescription

  init(url: URL, frame: VideoFrame, fps: Double, rate: Double) throws {
    self.fps = Int32(fps)
    self.rate = Int32(rate)
    width = frame.width * 2
    height = frame.height * 2
    destination = url
    staging = url.deletingLastPathComponent().appendingPathComponent(
      "." + UUID().uuidString + ".mp4")
    guard
      let pcm = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 2, interleaved: true)
    else { throw CocoaError(.fileWriteUnknown) }
    format = pcm.formatDescription
    writer = try AVAssetWriter(outputURL: staging, fileType: .mp4)
    video = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: 4_000_000, AVVideoAllowFrameReorderingKey: false,
        ],
      ])
    audio = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 160000,
      ], sourceFormatHint: format)
    pixels = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: video,
      sourcePixelBufferAttributes: [
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      ])
    video.expectsMediaDataInRealTime = true
    audio.expectsMediaDataInRealTime = true
    guard writer.canAdd(video), writer.canAdd(audio) else { throw CocoaError(.fileWriteUnknown) }
    writer.add(video)
    writer.add(audio)
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
  }

  func append(_ frame: VideoFrame, stereo: [Int16]) throws {
    let fail = writer.error ?? CocoaError(.fileWriteUnknown)
    guard writer.status == .writing, let pool = pixels.pixelBufferPool, let image = frame.image()
    else { throw fail }
    var buffer: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer
    else { throw fail }
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw fail }
    do {
      defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
      guard
        let context = CGContext(
          data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
          bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
            | CGImageAlphaInfo.premultipliedFirst.rawValue)
      else { throw fail }
      context.interpolationQuality = .none
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    let bytes = stereo.count * 2
    var block: CMBlockBuffer?
    guard
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
        customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block
      ) == noErr, let block
    else { throw fail }
    try stereo.withUnsafeBytes { data in
      guard let ptr = data.baseAddress,
        CMBlockBufferReplaceDataBytes(
          with: ptr, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr
      else { throw fail }
    }
    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: rate),
      presentationTimeStamp: CMTime(value: samples, timescale: rate), decodeTimeStamp: .invalid)
    var size = 4
    var pcm: CMSampleBuffer?
    guard
      CMSampleBufferCreateReady(
        allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: stereo.count / 2,
        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
        sampleSizeArray: &size, sampleBufferOut: &pcm) == noErr, let pcm
    else { throw fail }
    guard video.isReadyForMoreMediaData, audio.isReadyForMoreMediaData,
      pixels.append(buffer, withPresentationTime: CMTime(value: count, timescale: fps)),
      audio.append(pcm)
    else { throw writer.error ?? fail }
    count += 1
    samples += Int64(stereo.count / 2)
  }

  func finish() throws {
    guard count > 0 else {
      writer.cancelWriting()
      try? FileManager.default.removeItem(at: staging)
      throw CaptureError.empty
    }
    writer.endSession(atSourceTime: CMTime(value: count, timescale: fps))
    video.markAsFinished()
    audio.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    guard done.wait(timeout: .now() + 10) == .success, writer.status == .completed else {
      throw writer.error ?? CocoaError(.fileWriteUnknown)
    }
    if FileManager.default.fileExists(atPath: destination.path) {
      _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
    } else {
      try FileManager.default.moveItem(at: staging, to: destination)
    }
  }
}
