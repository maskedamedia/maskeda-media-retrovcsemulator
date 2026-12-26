import CProSystem
import CryptoKit
import Foundation

public enum ConsoleSystem: String, CaseIterable, Sendable, Codable {
  case vcs = "2600"
  case superSystem = "5200"
  case proSystem = "7800"
  case nes = "NES"

  public var manufacturer: String { self == .nes ? "Nintendo" : "Atari" }
  public var displayName: String { self == .nes ? "NES" : "Atari " + rawValue }

  /// Read ROMs/Atari/<console> and the original ROMs/<console> layout.
  public static func librarySystem(for url: URL) -> Self? {
    let parts = url.standardizedFileURL.deletingLastPathComponent().pathComponents
    for index in parts.indices.reversed() where parts[index].lowercased() == "roms" {
      var child = index + 1
      if child < parts.count && parts[child].lowercased() == "nintendo" {
        return child + 1 < parts.count && parts[child + 1].lowercased() == "nes" ? .nes : nil
      }
      if child < parts.count && parts[child].lowercased() == "atari" {
        child += 1
        if child < parts.count && parts[child].uppercased() == "NES" { return nil }
      }
      if child < parts.count, let system = Self(rawValue: parts[child]) { return system }
    }
    return nil
  }

  public static func identified(_ url: URL, member: String? = nil, header: Bool = false) -> Self? {
    if header { return .proSystem }
    switch member ?? url.pathExtension.lowercased() {
    case "nes": return .nes
    case "a26": return .vcs
    case "a52": return .superSystem
    case "a78": return .proSystem
    default: return librarySystem(for: url)
    }
  }

  public func validate(_ data: Data) throws {
    switch self {
    case .vcs:
      // Stella also detects Supercharger loads, WDSW and Pitfall II DPC images.
      let size = data.count
      guard (2048...524288).contains(size),
        size.isMultiple(of: 1024) || size.isMultiple(of: 8448) || size == 8195
          || (10240...10496).contains(size)
      else { throw Playback.Failure.invalidImage }
    case .superSystem:
      guard [4, 8, 16, 32, 40, 64, 128, 256, 512].contains(data.count / 1024),
        data.count.isMultiple(of: 1024)
      else { throw Playback.Failure.invalidImage }
    case .nes:
      // Limit this frontend to iNES cartridges. Reject truncated banks before loading the core.
      let header = Array(data.prefix(16))
      guard header.count == 16, header.starts(with: [78, 69, 83, 26]), header[4] != 0,
        header[7] & 12 != 8, data.count <= 8_388_608
      else { throw Playback.Failure.invalidImage }
      let trainer = header[6] & 4 == 0 ? 0 : 512
      let minimum = 16 + trainer + Int(header[4]) * 16384 + Int(header[5]) * 8192
      guard data.count >= minimum else { throw Playback.Failure.invalidImage }
    case .proSystem: _ = try Playback.prepare(data)
    }
  }
}

public enum CartridgeFile {
  public enum ArchiveError: LocalizedError {
    case invalid, multiple
    public var errorDescription: String? {
      switch self {
      case .invalid:
        "Choose a ZIP with one unencrypted, stored or deflated cartridge. Extract other archives first."
      case .multiple: "This ZIP contains several cartridges. Extract it to select one."
      }
    }
  }
  public static func read(_ url: URL) throws -> Data {
    try cartridge(url).data
  }

  public static func cartridge(_ url: URL) throws -> (data: Data, system: ConsoleSystem?) {
    let zip = url.pathExtension.lowercased() == "zip"
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    let data =
      try file.read(upToCount: zip || url.pathExtension.lowercased() == "nes" ? 8_388_609 : 524289)
      ?? Data()
    let (image, member) = zip ? try entry(data) : (data, url.pathExtension.lowercased())
    let system = ConsoleSystem.identified(
      url, member: member,
      header: image.dropFirst().starts(with: "ATARI7800".utf8))
    if let folder = ConsoleSystem.librarySystem(for: url), folder != system {
      throw Playback.Failure.wrongFolder
    }
    return (image, system)
  }
  public static func identity(_ url: URL) throws -> String {
    let (data, system) = try cartridge(url)
    try (system ?? .proSystem).validate(data)
    let payload = data.dropFirst().starts(with: "ATARI7800".utf8) ? data.dropFirst(128) : data[...]
    return SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
  }
  // Inspect only the ZIP directory. No archive paths are written to disk.
  static func unpack(_ data: Data) throws -> Data {
    try entry(data).0
  }
  static func entry(_ data: Data, computer: Bool = false) throws -> (Data, String) {
    let items = try members(data, computer: computer)
    guard items.count == 1, let item = items.first else { throw ArchiveError.multiple }
    return (item.bytes, item.kind)
  }

  static func members(_ data: Data, computer: Bool) throws -> [(
    name: String, bytes: Data, kind: String
  )] {
    guard data.count >= 22, data.count <= 8_388_608 else { throw ArchiveError.invalid }
    let bytes = [UInt8](data)
    func word(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    func long(_ at: Int) -> Int { word(at) | word(at + 2) << 16 }
    guard
      let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65557), by: -1).first(
        where: {
          long($0) == 0x0605_4b50 && $0 + 22 + word($0 + 20) == bytes.count
        }), long(end + 4) == 0, word(end + 10) <= 256, word(end + 8) == word(end + 10)
    else { throw ArchiveError.invalid }
    var offset = long(end + 16)
    guard offset + long(end + 12) == end else { throw ArchiveError.invalid }
    var items = [(name: String, bytes: Data, kind: String)]()
    var remaining = 8_388_608
    for _ in 0..<word(end + 10) {
      guard offset + 46 <= end, long(offset) == 0x0201_4b50 else { throw ArchiveError.invalid }
      let entry = offset
      let start = offset + 46
      let stop = start + word(entry + 28)
      offset = stop + word(entry + 30) + word(entry + 32)
      guard offset <= end else { throw ArchiveError.invalid }
      let name = String(decoding: bytes[start..<stop], as: UTF8.self)
      guard !name.hasPrefix("__MACOSX/"), !(name as NSString).lastPathComponent.hasPrefix("._"),
        (computer ? ComputerMedia.types : ["a26", "a52", "a78", "nes", "bin", "rom"]).contains(
          (name as NSString).pathExtension.lowercased())
      else { continue }
      let kind = (name as NSString).pathExtension.lowercased()
      if let first = items.first {
        let disks = ["atr", "xfd"]
        guard computer, items.count < 16,
          (disks.contains(first.kind) && disks.contains(kind))
            || (first.kind == "cas" && kind == "cas")
        else { throw ArchiveError.multiple }
      }
      let local = long(entry + 42)
      let size = long(entry + 24)
      guard size <= remaining else { throw ArchiveError.invalid }
      remaining -= size
      let packed = long(entry + 20)
      let limit =
        computer || (name as NSString).pathExtension.lowercased() == "nes" ? 8_388_608 : 524288
      guard word(entry + 8) & 1 == 0, ((computer ? 1 : 2048)...limit).contains(size), packed > 0,
        local + 30 <= end, long(local) == 0x0403_4b50, word(local + 8) == word(entry + 10)
      else { throw ArchiveError.invalid }
      let body = local + 30 + word(local + 26) + word(local + 28)
      guard body + packed <= long(end + 16) else { throw ArchiveError.invalid }
      var result = Data(count: size)
      let ok = result.withUnsafeMutableBytes { dst in
        data.withUnsafeBytes { src in
          cartridge_unpack(
            src.baseAddress?.advanced(by: body), packed, dst.baseAddress, size,
            Int32(word(entry + 10)), UInt32(long(entry + 16)))
        }
      }
      guard ok else { throw ArchiveError.invalid }
      items.append((name, result, kind))
    }
    guard offset == end, !items.isEmpty else { throw ArchiveError.invalid }
    return items
  }
}

/// Local inventories identify each copy by path. Portable lists identify only content.
public struct LibraryInventory: Sendable {
  public let files: [String: String]
  public init(_ files: [String: String]) { self.files = files }

  @MainActor public static func scan(_ paths: [String], progress: (Int) -> Void) async -> Self? {
    await withTaskGroup(of: (String, String).self) { group in
      var results = [String: String]()
      var completed = 0
      for (index, path) in paths.enumerated() {
        guard !Task.isCancelled else { return nil }
        if index >= 4, let (name, digest) = await group.next() {
          guard !Task.isCancelled else { return nil }
          results[name] = digest
          completed += 1
          progress(completed)
        }
        group.addTask(priority: .utility) {
          guard !Task.isCancelled else { return (path, "") }
          return (path, (try? CartridgeFile.identity(URL(fileURLWithPath: path))) ?? "")
        }
      }
      for await (name, digest) in group {
        guard !Task.isCancelled else { return nil }
        results[name] = digest
        completed += 1
        progress(completed)
      }
      return Self(results)
    }
  }

  public func export() throws -> String {
    guard !files.isEmpty,
      files.allSatisfy({ path, hash in
        !hash.isEmpty && !path.contains(where: { $0.isNewline })
      })
    else { throw CocoaError(.fileWriteInvalidFileName) }
    let text = files.map { $0.value + "  " + $0.key }.sorted().joined(separator: "\n")
    guard text.utf8.count <= 4_194_304 else { throw CocoaError(.fileReadTooLarge) }
    return text
  }

  public func compare(_ text: String, byPath: Bool) throws -> String {
    var expected = [String: String]()
    var hashes = Set<String>()
    for line in text.split(whereSeparator: { $0.isNewline }) {
      if line.hasPrefix("#") { continue }
      let token = line.prefix(while: { !$0.isWhitespace })
      guard token.utf8.count == 64, token.allSatisfy({ $0.isASCII && $0.isHexDigit })
      else { throw CocoaError(.fileReadCorruptFile) }
      let hash = token.lowercased()
      hashes.insert(hash)
      if byPath {
        let suffix = line.dropFirst(64)
        guard suffix.hasPrefix("  /") else { throw CocoaError(.fileReadCorruptFile) }
        let path = String(suffix.dropFirst(2))
        guard expected.updateValue(hash, forKey: path) == nil else {
          throw CocoaError(.fileReadCorruptFile)
        }
      }
    }
    guard !hashes.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var missing = Set(expected.keys)
    var changed = [String]()
    var added = [String]()
    var bad = [String]()
    var matched = 0
    for (path, hash) in files {
      missing.remove(path)
      if hash.isEmpty {
        bad.append(path)
      } else if byPath && expected[path] == nil {
        added.append(path)
      } else if byPath ? expected[path] == hash : hashes.contains(hash) {
        matched += 1
      } else {
        changed.append(path)
      }
    }
    var lines = ["\(matched) of \(files.count) current files matched."]
    func section(_ name: String, _ paths: [String]) {
      if !paths.isEmpty {
        lines.append("\n\(name) (\(paths.count))")
        lines += paths.sorted()
      }
    }
    section("Missing", Array(missing))
    if !byPath { section("Missing payloads", Array(hashes.subtracting(Set(files.values)))) }
    section(byPath ? "Changed" : "Unrecognized", changed)
    section("Added", added)
    section("Unreadable or invalid", bad)
    return lines.joined(separator: "\n")
  }
}
