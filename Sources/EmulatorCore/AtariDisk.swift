import CryptoKit
import Foundation

/// One-based logical ATR sectors. Never takes a writable file handle.
public struct AtariDisk: Sendable {
  public enum Failure: Error { case format, sector, readOnly, overlay }

  private let original: Data
  private let width: Int
  private let writable: Bool
  private var changes: [Int: Data] = [:]
  public let sectorCount: Int
  public let usedPhysicalLength: Bool
  public var changedCount: Int { changes.count }

  public init(_ image: Data, allowOverlay: Bool = false, inspectDoubledLength: Bool = false) throws
  {
    guard (400...8 * 1024 * 1024).contains(image.count) else { throw Failure.format }
    let bytes = Data(image)
    let size = bytes.count - 16
    let paragraphs = Int(bytes[2]) + 256 * Int(bytes[3]) + 65536 * Int(bytes[6])
    let sectorSize = Int(bytes[4]) + 256 * Int(bytes[5])
    let doubled =
      inspectDoubledLength && sectorSize == 128
      && paragraphs * 16 == size * 2
    guard bytes.starts(with: [0x96, 0x02]), size == paragraphs * 16 || doubled,
      sectorSize == 128 || sectorSize == 256, (size - 384) % sectorSize == 0
    else { throw Failure.format }
    original = bytes
    width = sectorSize
    sectorCount = 3 + (size - 384) / width
    usedPhysicalLength = doubled
    // Unknown legacy header flags are never writable.
    writable = allowOverlay && !doubled && bytes[8] == 0 && bytes[15] == 0
  }

  private func bounds(_ number: Int) throws -> Range<Int> {
    guard (1...sectorCount).contains(number) else { throw Failure.sector }
    let start = number <= 3 ? 16 + (number - 1) * 128 : 400 + (number - 4) * width
    return start..<(start + (number <= 3 ? 128 : width))
  }

  public func read(_ number: Int) throws -> Data {
    let range = try bounds(number)
    return changes[number] ?? original.subdata(in: range)
  }

  public mutating func write(_ number: Int, bytes: Data) throws {
    guard writable else { throw Failure.readOnly }
    let range = try bounds(number)
    guard bytes.count == range.count else { throw Failure.sector }
    changes[number] = original[range] == bytes ? nil : Data(bytes)
  }

  public mutating func discardChanges() { changes.removeAll() }

  /// Version tag, original digest, sorted UInt16 sector IDs and bytes, then checksum.
  public func snapshot() -> Data {
    var data = Data("ATR1".utf8)
    data.append(contentsOf: SHA256.hash(data: original))
    for (number, bytes) in changes.sorted(by: { $0.key < $1.key }) {
      data.append(UInt8(number & 255))
      data.append(UInt8(number >> 8))
      data.append(bytes)
    }
    data.append(contentsOf: SHA256.hash(data: data))
    return data
  }

  public mutating func restore(_ snapshot: Data) throws {
    guard writable else { throw Failure.readOnly }
    guard (68...(68 + original.count - 16 + sectorCount * 2)).contains(snapshot.count)
    else { throw Failure.overlay }
    let data = Data(snapshot)
    let end = data.count - 32
    guard data.starts(with: "ATR1".utf8),
      data[4..<36].elementsEqual(SHA256.hash(data: original)),
      data.suffix(32).elementsEqual(SHA256.hash(data: data.prefix(end)))
    else { throw Failure.overlay }
    var pending = self
    pending.discardChanges()
    var offset = 36
    var previous = 0
    while offset < end {
      guard end - offset >= 2 else { throw Failure.overlay }
      let number = Int(data[offset]) + 256 * Int(data[offset + 1])
      offset += 2
      guard number > previous, number <= sectorCount else { throw Failure.overlay }
      let length = try bounds(number).count
      guard end - offset >= length else { throw Failure.overlay }
      try pending.write(number, bytes: data.subdata(in: offset..<(offset + length)))
      previous = number
      offset += length
    }
    self = pending
  }
}
