import CProSystem

public struct PictureEffects: Codable, Equatable, Sendable {
  public var scale = 1
  public var brightness = 0.0
  public var contrast = 1.0
  public var saturation = 1.0
  public init() {}
}

extension VideoFrame {
  public func enhanced(_ settings: PictureEffects) -> VideoFrame {
    let scale = settings.scale
    guard settings != PictureEffects(), (1...4).contains(scale),
      (1...320).contains(width), (1...312).contains(height), pixels.count == width * height * 4
    else { return self }
    let count = pixels.count * scale * scale
    let result = [UInt8](unsafeUninitializedCapacity: count) { target, initialized in
      let valid = pixels.withUnsafeBufferPointer {
        picture_enhance(
          $0.baseAddress, $0.count, width, height, target.baseAddress, count, UInt32(scale),
          Float(settings.brightness), Float(settings.contrast), Float(settings.saturation))
      }
      initialized = valid ? count : 0
    }
    guard !result.isEmpty else { return self }
    return VideoFrame(
      width: width * scale, height: height * scale, pixels: result, frameNumber: frameNumber)
  }
}
