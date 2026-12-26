import EmulatorCore
import Foundation
import Testing

@Test func axisTrimRetainsCenterAndEndpoints() {
  var trim = StickTrim()
  trim.centerX = 0.1
  trim.centerY = -0.14
  trim.travel = 0.8
  trim.reverseY = true
  #expect(trim.valid)
  let center = trim.adjusted(0.1, -0.14)
  #expect(center.0 == 0 && center.1 == 0)
  #expect(trim.adjusted(-1, 1).0 == -1)
  #expect(trim.adjusted(1, -1).1 == 1)
  var stick = Joystick()
  stick.update(page: 1, usage: 49, value: 0, low: 0, high: 255)
  stick.calibrate(trim)
  #expect(stick.y == -1)
  trim.travel = 0
  #expect(!trim.valid)
  #expect(trim.adjusted(1, 1).0 == 0)
}
@Test func changedBytesNearPageBoundary() {
  var memory = [UInt8](repeating: 0, count: 65536)
  let old = memory
  memory[255] = 3
  memory[65535] = 1
  #expect(MemoryDelta.compare(old, memory) == [255, 65535])
  #expect(MemoryDelta.compare([], memory).isEmpty)
}
@Test func captureRejectsCorruptionAndBlankReads() {
  let a = Data((0..<2048).map { UInt8(truncatingIfNeeded: $0) })
  var b = a
  b[2047] ^= 1
  #expect(throws: PreservationError.self) { try CartridgeCapture(first: a, second: b) }
  #expect(throws: PreservationError.self) { try CartridgeCapture(first: Data(), second: Data()) }
  let blank = Data(count: 2048)
  #expect(throws: PreservationError.self) { try CartridgeCapture(first: blank, second: blank) }
}
@Test func safeCaptureRoundTrip() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let a = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0) })
  let capture = try CartridgeCapture(first: a, second: a)
  let path = try capture.save(in: root)
  #expect(try CartridgeFile.identity(path) == capture.digest)
  #expect(throws: PreservationError.self) { try capture.save(in: root) }
  #expect(throws: PreservationError.self) { try LocalInput.bytes(path, limit: 2048) }
  let link = root.appendingPathComponent("pointer")
  try FileManager.default.createSymbolicLink(at: link, withDestinationURL: path)
  #expect(throws: PreservationError.self) { try LocalInput.bytes(link, limit: 4096) }
  #expect(try Data(contentsOf: path) == a)
}
@Test func localCatalogRejectsExpiredForeignOrAmbiguousRecords() throws {
  let hash = String(repeating: "a", count: 64)
  let entry = [
    "id": "demo-1", "system": "2600", "sha256": hash, "title": "Test", "credit": "Test studio",
    "rights": "local-metadata", "url": "https://retrogaming.maskedamedia.com/test",
  ]
  func match(
    _ rows: [[String: String]], _ system: ConsoleSystem = .vcs,
    _ date: Date = Date(timeIntervalSince1970: 1)
  ) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: [
      "version": 1, "entries": rows, "expires": "2030-01-01T00:00:00Z",
    ])
    return try MuseumPack.match(data, system: system, digest: hash, now: date).id
  }
  #expect(try match([entry]) == "demo-1")
  #expect(throws: PreservationError.self) { try match([entry], .nes) }
  #expect(throws: PreservationError.self) { try match([entry, entry]) }
  #expect(throws: PreservationError.self) {
    try match([entry], .vcs, Date(timeIntervalSince1970: 2_000_000_000))
  }
  var bad = entry
  bad["url"] = "https://retrogaming.maskedamedia.com@invalid.example/"
  #expect(throws: PreservationError.self) { try match([bad]) }
  bad = entry
  bad["rights"] = "display-only"
  #expect(throws: PreservationError.self) { try match([bad]) }
}

@Test func keypadLayerRequiresOneButton() {
  let off = [Bool](repeating: false, count: 12)
  #expect(KeypadLayer.key(off) == -1)
  var keys = Set<Int>()
  for i in off.indices {
    var held = off
    held[i] = true
    keys.insert(KeypadLayer.key(held))
    held[(i + 1) % 12] = true
    #expect(KeypadLayer.key(held) == -1)
  }
  #expect(keys == Set(0...11))
}

@Test func offlineCatalogSnapshots() throws {
  let digest = String(repeating: "a", count: 64)
  let now = Date(timeIntervalSince1970: 1)
  func lookup(_ data: Data, _ system: ConsoleSystem = .vcs) throws -> String {
    try MuseumPack.match(data, system: system, digest: digest, now: now).id
  }
  let current: Data
  if let file = ProcessInfo.processInfo.environment["RETROVCS_TEST_CATALOG"] {
    current = try Data(contentsOf: URL(fileURLWithPath: file))
    let retired = try Data(contentsOf: URL(fileURLWithPath: file + ".retired"))
    #expect(throws: PreservationError.self) { try lookup(retired) }
    #expect(try lookup(retired, .nes) == "sample.b")
    let second = try Data(contentsOf: URL(fileURLWithPath: file + ".second"))
    #expect(throws: PreservationError.self) { try lookup(second) }
    #expect(throws: PreservationError.self) { try lookup(second, .nes) }
    #expect(try lookup(second, .proSystem) == "sample.d")
  } else {
    current = Data(
      """
      {"version":2,"withdrawn":[],"expires":"2030-01-01T00:00:00Z","entries":[
      {"id":"sample.a","system":"2600","sha256":"\(digest)","title":"A","credit":"Test",
      "rights":"local-metadata","url":"https://retrogaming.maskedamedia.com/a"},
      {"id":"sample.b","system":"NES","sha256":"\(digest)","title":"B","credit":"Test",
      "rights":"local-metadata","url":"https://retrogaming.maskedamedia.com/b"}]}
      """.utf8)
  }
  #expect(try lookup(current) == "sample.a")
  #expect(try lookup(current, .nes) == "sample.b")
  let object = try #require(JSONSerialization.jsonObject(with: current) as? [String: Any])
  let rows = try #require(object["entries"] as? [[String: String]])
  func altered(_ key: String, _ value: Any) throws -> Data {
    var copy = object
    copy[key] = value
    return try JSONSerialization.data(withJSONObject: copy)
  }
  for ids in [["sample.a"], ["old", "old"], ["bad id"], [String(repeating: "a", count: 97)]] {
    #expect(throws: PreservationError.self) { try lookup(altered("withdrawn", ids)) }
  }
  #expect(throws: PreservationError.self) { try lookup(altered("withdrawn", NSNull())) }
  #expect(throws: PreservationError.self) { try lookup(altered("version", 1)) }
  for (key, value) in [
    ("id", "sample.a"), ("system", "2600"), ("system", "unknown"),
    ("rights", "display-only"), ("sha256", "invalid"),
  ] {
    var changed = rows
    changed[1][key] = value
    #expect(throws: PreservationError.self) { try lookup(altered("entries", changed)) }
  }
}
