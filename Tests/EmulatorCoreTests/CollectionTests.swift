import Darwin
import EmulatorCore
import Foundation
import Testing

@Test func editionsKeepSequelsApart() {
  #expect(Edition.group("Test Game (USA) (Rev A)") == Edition.group("Test Game (J) [!]"))
  #expect(Edition.group("Test II (E)") != Edition.group("Test (USA)"))
  #expect(Edition.group("Test (Arcade)") != Edition.group("Test"))
  #expect(Edition.classification("Demos/Test Hack.bin") == "Hack")
  #expect(Edition.classification("Retail/Moon (Proto).nes") == "Prototype")
  #expect(Edition.classification("Homebrew/Games/Test.a26") == "Homebrew")
  #expect(Edition.classification("Demolition.nes") == "Unclassified")
}
@Test func collectionIndexRoundTripAndPrune() throws {
  // Foundation preserves the /var alias. SQLite rejects any symlink in this path.
  let root = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
  defer { free(root) }
  let file = URL(fileURLWithPath: String(cString: root), isDirectory: true)
    .appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let path = "a'b 🎮.rom"
  do {
    let index = try #require(CollectionIndex(file))
    index.put(path, data: Data([1, 2, 3]))
    index.put("stale", data: Data([4]))
    #expect(index.finish(paths: [path, path]))
  }
  let reopened = try #require(CollectionIndex(file))
  #expect(reopened.get(path) == Data([1, 2, 3]))
  #expect(reopened.get("stale") == nil)
}

@Test func missingCatalogPayloadsIgnoreNamesAndDuplicates() throws {
  let a = String(repeating: "a", count: 64)
  let b = String(repeating: "b", count: 64)
  let report = try LibraryInventory(["renamed": a]).compare(
    [a, b, b].joined(separator: "\n"), byPath: false)
  #expect(report.contains("Missing payloads (1)\n" + b))
  #expect(report.contains("1 of 1 current files matched"))
}
