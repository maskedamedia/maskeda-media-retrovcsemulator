import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension VideoFrame {
  public func image() -> CGImage? {
    guard width > 0, height > 0, width <= pixels.count / 4,
      pixels.count.isMultiple(of: width * 4), pixels.count / (width * 4) == height,
      let provider = CGDataProvider(data: Data(pixels) as CFData)
    else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  public func png() throws -> Data {
    let buffer = NSMutableData()
    guard let image = image(),
      let writer = CGImageDestinationCreateWithData(
        buffer, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
    return buffer as Data
  }
}

/// Both rectangles use backing pixels. Keep the extra pixel on the far edge
/// when an odd margin cannot be split evenly.
public func fittedPicture(_ source: CGSize, in bounds: CGRect, integer: Bool) -> CGRect {
  guard source.width > 0, source.height > 0, bounds.width > 0, bounds.height > 0 else {
    return .zero
  }
  let fit = min(bounds.width / source.width, bounds.height / source.height)
  let scale = integer && fit >= 1 ? floor(fit) : fit
  let width = min(bounds.width, max(1, (source.width * scale).rounded()))
  let height = min(bounds.height, max(1, (source.height * scale).rounded()))
  return CGRect(
    x: floor(bounds.midX - width / 2), y: floor(bounds.midY - height / 2),
    width: width, height: height)
}
