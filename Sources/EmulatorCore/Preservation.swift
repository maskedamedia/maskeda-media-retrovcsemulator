import CryptoKit
import Darwin
import Foundation

public enum PreservationError: LocalizedError {
  case invalid, disagreement, unsupported, duplicate, catalog
  public var errorDescription: String? {
    switch self {
    case .invalid: "Choose a local regular file within the size limit."
    case .disagreement:
      "The reads differ. No file was imported. Check the cartridge and read it again."
    case .unsupported: "The reader prototype accepts unbanked 2 or 4 KiB 2600 images only."
    case .duplicate: "This destination already exists. No files were changed."
    case .catalog: "No current, credited museum record matches this system and checksum."
    }
  }
}

public enum LocalInput {
  public static func bytes(_ file: URL, limit: Int) throws -> Data {
    guard file.isFileURL, (1...8_388_608).contains(limit) else { throw PreservationError.invalid }
    let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw PreservationError.invalid }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
      info.st_size <= limit,
      let data = try handle.read(upToCount: limit + 1), data.count == info.st_size
    else { throw PreservationError.invalid }
    return data
  }
}

public struct CartridgeCapture: Sendable {
  public let digest: String
  public let size: Int
  private let data: Data
  public init(first: Data, second: Data) throws {
    guard [2048, 4096].contains(first.count) else { throw PreservationError.unsupported }
    guard first == second else { throw PreservationError.disagreement }
    guard first.contains(where: { $0 != first.first }), !first.starts(with: [78, 69, 83, 26]),
      !first.dropFirst().starts(with: "ATARI7800".utf8)
    else { throw PreservationError.unsupported }
    data = first
    size = first.count
    digest = SHA256.hash(data: first).map { String(format: "%02x", $0) }.joined()
  }
  public func save(in folder: URL) throws -> URL {
    guard folder.isFileURL else { throw PreservationError.invalid }
    let url = folder.appendingPathComponent("Cartridge-" + digest + ".a26")
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    guard !fm.fileExists(atPath: url.path) else { throw PreservationError.duplicate }
    let staging = folder.appendingPathComponent("." + UUID().uuidString)
    try data.write(to: staging, options: .withoutOverwriting)
    defer { try? fm.removeItem(at: staging) }
    guard try LocalInput.bytes(staging, limit: 4096) == data else {
      throw PreservationError.disagreement
    }
    try fm.moveItem(at: staging, to: url)
    return url
  }
}

public struct MuseumPack: Decodable {
  public struct Entry: Decodable, Sendable {
    public let id, system, sha256, title, credit, rights, url: String
    public let developer, publisher, genre, peripherals, region: String?
  }
  let version: Int
  let expires: Date
  let entries: [Entry]
  let withdrawn: [String]?

  private static func validID(_ id: String) -> Bool {
    (1...96).contains(id.utf8.count)
      && id.allSatisfy {
        $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0))
      }
  }

  private func validateSnapshot() throws {
    if version == 1 && withdrawn == nil { return }
    guard version == 2, let withdrawn, withdrawn.count <= 5000,
      withdrawn.allSatisfy(Self.validID)
    else { throw PreservationError.catalog }
    var ids = Set(withdrawn)
    guard ids.count == withdrawn.count else { throw PreservationError.catalog }
    var keys = Set<String>()
    for row in entries {
      guard Self.validID(row.id), ids.insert(row.id).inserted,
        ConsoleSystem(rawValue: row.system) != nil, row.sha256.utf8.count == 64,
        row.sha256.allSatisfy({ $0.isASCII && $0.isHexDigit }),
        keys.insert(row.system + ":" + row.sha256.lowercased()).inserted,
        row.rights == "local-metadata"
      else { throw PreservationError.catalog }
    }
  }

  public static func match(_ data: Data, system: ConsoleSystem, digest: String, now: Date = Date())
    throws -> Entry
  {
    guard data.count <= 2_097_152, digest.utf8.count == 64,
      digest.allSatisfy({ $0.isASCII && $0.isHexDigit })
    else { throw PreservationError.catalog }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let pack = try decoder.decode(Self.self, from: data)
    guard pack.expires > now, pack.entries.count <= 5000 else { throw PreservationError.catalog }
    try pack.validateSnapshot()
    let matches = pack.entries.filter {
      $0.system == system.rawValue && $0.sha256.lowercased() == digest.lowercased()
    }
    guard matches.count == 1,
      let entry = matches.first, entry.rights == "local-metadata",
      let link = URL(string: entry.url), link.host == "retrogaming.maskedamedia.com",
      link.scheme == "https", link.port == nil, link.user == nil, link.password == nil
    else { throw PreservationError.catalog }
    for field in [
      entry.id, entry.credit, entry.title, entry.url, entry.developer, entry.publisher, entry.genre,
      entry.peripherals, entry.region,
    ].compactMap({ $0 }) {
      guard !field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, field.utf8.count <= 512,
        field.rangeOfCharacter(from: .controlCharacters) == nil
      else { throw PreservationError.catalog }
    }
    return entry
  }
}
