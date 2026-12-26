import Foundation

/// Retain the exact displayed pixels so rewind can also work while paused.
public struct RewindBuffer {
  private struct Checkpoint {
    let video: VideoFrame
    let state: Data
    var bytes: Int { video.pixels.count + state.count }
  }

  private var points: [Checkpoint] = []
  private let limit: Int
  public private(set) var bytes = 0
  public var count: Int { points.count }

  public init(limit: Int = 16 * 1024 * 1024) { self.limit = max(0, limit) }

  public mutating func capture(_ video: VideoFrame, fps: Int, state: () throws -> Data) rethrows {
    guard fps > 0 else { return }
    if let last = points.last {
      guard video.frameNumber > last.video.frameNumber,
        video.frameNumber - last.video.frameNumber >= UInt64(fps)
      else { return }
    }
    let point = Checkpoint(video: video, state: try state())
    guard point.bytes <= limit else { return }
    while points.count >= 31 || bytes > limit - point.bytes {
      bytes -= points.removeFirst().bytes
    }
    points.append(point)
    bytes += point.bytes
  }

  public mutating func rewind(from current: UInt64, frames: UInt64, restore: (Data) throws -> Void)
    rethrows -> VideoFrame?
  {
    guard let first = points.first, first.video.frameNumber < current, frames > 0 else {
      return nil
    }
    let target = current > frames ? current - frames : 0
    // Round forward to the nearest available second, never jump into the future.
    let index =
      points.firstIndex { $0.video.frameNumber >= target && $0.video.frameNumber < current }
      ?? points.lastIndex { $0.video.frameNumber < current } ?? 0
    let point = points[index]
    try restore(point.state)
    while points.count > index + 1 { bytes -= points.removeLast().bytes }
    return point.video
  }
}
