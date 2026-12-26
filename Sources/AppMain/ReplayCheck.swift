import CryptoKit
import EmulatorCore
import Foundation

@MainActor enum ReplayCheck {
  struct Fingerprint {
    let picture, sound: SHA256.Digest
    let width, height, samples: Int
    let rate, fps: Double
    init(_ frame: Playback.Frame) {
      picture = SHA256.hash(data: Data(frame.video.pixels))
      sound = frame.stereo.withUnsafeBytes { SHA256.hash(data: Data($0)) }
      width = frame.video.width
      height = frame.video.height
      samples = frame.stereo.count
      rate = frame.sampleRate
      fps = frame.fps
    }
  }
  enum Failure: LocalizedError {
    case mismatch
    var errorDescription: String? {
      "Audio or video differed after restoring the checkpoint. See the frame counts."
    }
  }
  static func run(_ url: URL, length: Int) throws {
    guard (1...18000).contains(length) else { throw Playback.Failure.invalidImage }
    try Playback.open(url)
    defer { Playback.close() }
    for _ in 0..<180 { _ = try Playback.advance() }
    let state = try Playback.snapshot()
    func advance(_ i: Int) throws -> Fingerprint {
      let phase = i % 240
      return Fingerprint(
        try Playback.advance(
          RuntimeInputState(right: phase > 100, button1: phase % 20 < 8, start1: phase < 6),
          second: RuntimeInputState(left: phase > 130, button2: phase % 30 < 7)))
    }
    let start = ProcessInfo.processInfo.systemUptime
    let baseline = try (0..<length).map(advance)
    try Playback.restore(state)
    var video = [Int]()
    var audio = [Int]()
    for i in baseline.indices {
      let a = baseline[i]
      let b = try advance(i)
      if a.width != b.width || a.height != b.height || a.picture != b.picture || a.fps != b.fps {
        video.append(i + 1)
      }
      if a.samples != b.samples || a.rate != b.rate || a.sound != b.sound { audio.append(i + 1) }
    }
    print(
      "system=\(Playback.system.rawValue) framesPerPass=\(length) stateBytes=\(state.count) videoMatch=\(video.isEmpty) audioMatch=\(audio.isEmpty) videoDifferences=\(video.count) audioDifferences=\(audio.count) firstVideoDifference=\(video.first ?? 0) firstAudioDifference=\(audio.first ?? 0) elapsed=\(ProcessInfo.processInfo.systemUptime-start)"
    )
    guard video.isEmpty && audio.isEmpty else { throw Failure.mismatch }
  }
}
