import Foundation
import Testing

@testable import EmulatorCore

private func picture(_ number: UInt64) -> VideoFrame {
  VideoFrame(width: 1, height: 1, pixels: [1, 2, 3, 255], frameNumber: number)
}

@Test func rewindSkipsIntermediateFramesAndDropsFuture() {
  var history = RewindBuffer()
  var captures = 0
  for i in 1...2101 {
    history.capture(picture(UInt64(i)), fps: 60) {
      captures += 1
      return Data([UInt8(captures)])
    }
  }
  #expect(captures == 36)
  #expect(history.count == 31)
  var restored = Data()
  let frame = history.rewind(from: 2101, frames: 300) { restored = $0 }
  #expect(frame?.frameNumber == 1801)
  #expect(restored == Data([31]))
  #expect(history.count == 26)
  #expect(history.bytes == 130)
  history.capture(picture(1861), fps: 60) { Data([99]) }
  #expect(history.count == 27)
}

@Test func rewindBoundsAndFailure() {
  var history = RewindBuffer(limit: 10)
  for i in 1...4 { history.capture(picture(UInt64(i)), fps: 1) { Data([0]) } }
  #expect(history.count == 2)
  #expect(throws: CocoaError.self) {
    _ = try history.rewind(from: 4, frames: 5) { _ in throw CocoaError(.fileReadCorruptFile) }
  }
  #expect(history.count == 2)
  #expect(history.rewind(from: 4, frames: 5) { _ in }?.frameNumber == 3)
  #expect(history.rewind(from: 3, frames: 5) { _ in } == nil)
  history.capture(picture(8), fps: 1) { Data(count: 128) }
  #expect(history.bytes == 5)
}

@Test func updatesUsePublishedNumericTagsOnly() throws {
  let data = Data(
    """
    [{"tag_name":"20261214194044","draft":false},
     {"tag_name":"20261215220000","draft":true},
     {"tag_name":"20261213220804","draft":false},
     {"tag_name":"not-a-release","draft":false}]
    """.utf8)
  #expect(try ReleaseVersion.latest(in: data) == "20261214194044")
  #expect(try ReleaseVersion.latest(in: Data("[]".utf8)) == nil)
}

@Test func sharpUsesWholeBackingPixels() {
  let ntsc = CGSize(width: 320, height: 223)
  let standard = CGRect(x: 0, y: 0, width: 900, height: 700)
  let retina = CGRect(x: 0, y: 0, width: 1800, height: 1400)
  #expect(
    fittedPicture(ntsc, in: standard, integer: true)
      == CGRect(x: 130, y: 127, width: 640, height: 446))
  #expect(
    fittedPicture(ntsc, in: retina, integer: true)
      == CGRect(x: 100, y: 142, width: 1600, height: 1115))
  let pal = CGSize(width: 320, height: 272)
  let wide = CGRect(x: 0, y: 0, width: 1920, height: 1080)
  #expect(fittedPicture(pal, in: wide, integer: true).size == CGSize(width: 960, height: 816))
  #expect(
    fittedPicture(CGSize(width: 320, height: 240), in: wide, integer: false).size
      == CGSize(width: 1440, height: 1080))
}

@Test func sharpFitsSmallWindowsWithoutCropping() {
  let source = CGSize(width: 320, height: 223)
  let tiny = CGRect(x: 0, y: 0, width: 160, height: 120)
  #expect(
    fittedPicture(source, in: tiny, integer: true) == CGRect(x: 0, y: 4, width: 160, height: 112))
  #expect(fittedPicture(source, in: .zero, integer: true) == .zero)
}
