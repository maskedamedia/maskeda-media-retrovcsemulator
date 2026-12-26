import CryptoKit
import EmulatorCore
import Foundation
import Testing

private func fixtureATR(_ width: Int = 128, count: Int = 720) -> Data {
  let size = 384 + (count - 3) * width
  var image = Data(count: 16 + size)
  image[0] = 0x96
  image[1] = 2
  image[2] = UInt8((size >> 4) & 255)
  image[3] = UInt8((size >> 12) & 255)
  image[4] = UInt8(width & 255)
  image[5] = UInt8(width >> 8)
  image[6] = UInt8(size >> 20)
  image[399] = 9
  image[400] = 7
  return image
}

@Test(arguments: [128, 256])
func diskOverlayRoundTrip(width: Int) throws {
  let image = fixtureATR(width)
  var disk = try AtariDisk(image, allowOverlay: true)
  #expect(disk.sectorCount == 720)
  #expect(try disk.read(3).last == 9)
  #expect(try disk.read(4).first == 7)
  let boot = Data(repeating: 42, count: 128)
  let last = Data(repeating: 23, count: width)
  try disk.write(720, bytes: last)
  try disk.write(3, bytes: boot)
  let saved = disk.snapshot()
  disk.discardChanges()
  #expect(try disk.read(3).last == 9)
  try disk.restore(saved)
  #expect(try disk.read(720) == last)
  #expect(try disk.read(3) == boot)
  #expect(saved == disk.snapshot())
  try disk.write(720, bytes: Data(count: width))
  #expect(disk.changedCount == 1)
  #expect(image == fixtureATR(width))
}

@Test func diskGuardRails() throws {
  var image = fixtureATR()
  var disk = try AtariDisk(image)
  #expect(throws: AtariDisk.Failure.readOnly) { try disk.write(1, bytes: Data(count: 128)) }
  #expect(throws: AtariDisk.Failure.readOnly) { try disk.restore(Data()) }
  image[15] = 1
  var protected = try AtariDisk(image, allowOverlay: true)
  #expect(throws: AtariDisk.Failure.readOnly) { try protected.write(1, bytes: Data(count: 128)) }
  for number in [Int.min, 0, 721, Int.max] {
    #expect(throws: AtariDisk.Failure.sector) { try disk.read(number) }
  }
  for invalid in [Data(), image.dropLast(), fixtureATR(512), fixtureATR(256) + Data(count: 384)] {
    #expect(throws: AtariDisk.Failure.format) { try AtariDisk(invalid) }
  }
}

@Test func diskSnapshotRollback() throws {
  var image = fixtureATR(256)
  var disk = try AtariDisk(image, allowOverlay: true)
  #expect(throws: AtariDisk.Failure.sector) { try disk.write(4, bytes: Data(count: 128)) }
  try disk.write(4, bytes: Data(count: 256))
  let good = disk.snapshot()
  image[400] = 0
  let wrong = try AtariDisk(image).snapshot()
  var bad = good
  bad[42] ^= 1
  var partial = good.dropLast(33)
  partial.append(contentsOf: SHA256.hash(data: partial))
  for snapshot in [wrong, bad, partial, Data()] {
    #expect(throws: AtariDisk.Failure.overlay) { try disk.restore(snapshot) }
    #expect(disk.snapshot() == good)
  }
}

@Test func diskDoubledHeaderRequiresReadOnlyOptIn() throws {
  for count in [68, 132, 720, 1040] {
    var image = fixtureATR(count: count)
    image[2] = UInt8((count * 16) & 255)
    image[3] = UInt8((count * 16) >> 8)
    #expect(throws: AtariDisk.Failure.format) { try AtariDisk(image) }
    var disk = try AtariDisk(image, allowOverlay: true, inspectDoubledLength: true)
    #expect(disk.usedPhysicalLength && disk.sectorCount == count)
    #expect(try disk.read(count).count == 128)
    #expect(throws: AtariDisk.Failure.readOnly) { try disk.write(1, bytes: Data(count: 128)) }
    image[2] ^= 1
    #expect(throws: AtariDisk.Failure.format) { try AtariDisk(image, inspectDoubledLength: true) }
  }
  var flagged = fixtureATR()
  flagged[8] = 2
  var disk = try AtariDisk(flagged, allowOverlay: true)
  #expect(throws: AtariDisk.Failure.readOnly) { try disk.write(1, bytes: Data(count: 128)) }
}
