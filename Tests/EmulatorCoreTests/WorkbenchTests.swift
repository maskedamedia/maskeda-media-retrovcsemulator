import Foundation
import Testing

@testable import EmulatorCore

@Test func zipEnforcesSizeChecksAndCRC() throws {
  // Synthetic 4 KiB zero-filled ROM, stored in a single deflated ZIP member.
  let data = try #require(
    Data(
      base64Encoded:
        "UEsDBBQAAAAIAHCmjl0RABzHFAAAAAAQAAAIAAAAZGVtby5yb23twQENAAAAwqD3T20PBxQAAADwblBLAQIUAxQAAAAIAHCmjl0RABzHFAAAAAAQAAAIAAAAAAAAAAAAAACAAQAAAABkZW1vLnJvbVBLBQYAAAAAAQABADYAAAA6AAAAAAA="
    ))
  #expect(try CartridgeFile.unpack(data) == Data(count: 4096))
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let folder = root.appendingPathComponent("ROMs/7800")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  for (ext, system) in [("a26", ConsoleSystem.vcs), ("a52", .superSystem)] {
    var archive = data
    while let range = archive.range(of: Data("demo.rom".utf8)) {
      archive.replaceSubrange(range, with: Data(("demo." + ext).utf8))
    }
    let file = root.appendingPathComponent("test.zip")
    try archive.write(to: file)
    #expect(try CartridgeFile.cartridge(file).system == system)
    let conflict = folder.appendingPathComponent("test.zip")
    try archive.write(to: conflict)
    #expect(throws: Playback.Failure.wrongFolder) { try CartridgeFile.cartridge(conflict) }
  }
  for end in 0..<data.count {
    #expect(throws: CartridgeFile.ArchiveError.self) {
      try CartridgeFile.unpack(Data(data.prefix(end)))
    }
  }
  var invalid = data
  invalid[invalid.count - 22 - 46 - 8 + 16] ^= 1
  #expect(throws: CartridgeFile.ArchiveError.self) { try CartridgeFile.unpack(invalid) }
  invalid = data
  invalid[invalid.count - 22 - 46 - 8 + 22] = 255
  #expect(throws: CartridgeFile.ArchiveError.self) { try CartridgeFile.unpack(invalid) }
}

@Test func disassemblyWrapsAndBranches() {
  var ram = [UInt8](repeating: 0, count: 65536)
  ram[65535] = 0xa9
  ram[0] = 0x34
  ram[1] = 0xd0
  ram[2] = 0xfc
  ram[3] = 0x20
  ram[4] = 0xcd
  ram[5] = 0xab
  let output = MachineView.decode(ram, at: 65535, lines: 3)
  #expect(output.contains("LDA #$34"))
  #expect(output.contains("BNE $FFFF"))
  #expect(output.contains("JSR $ABCD"))
  #expect(MachineView.decode([], at: 0).isEmpty)
}

@Test func studioFiltersAndMeter() throws {
  let tone = (0..<2048).flatMap { i -> [Int16] in
    [Int16(sin(2 * Double.pi * 1000 * Double(i) / 31440) * 8000), 0]
  }
  let meter = AudioMeter.measure(tone, rate: 31440)
  #expect(meter[12] > 0.2 && meter[13] == 0)
  #expect(meter[6] > meter[0])
  var effects = AudioEffects()
  var studio = StudioTone()
  studio.bands[2].gain = 9
  effects.studio = studio
  var processor = AudioProcessor()
  let boosted = processor.process(tone, rate: 31440, effects: effects, center: false, warm: false)
  #expect(try #require(boosted.max()) > 14000)
  studio.crossfeed = 1
  studio.compression = 1
  studio.drive = 0.6
  studio.ceiling = 0.25
  effects.studio = studio
  let result = processor.process(tone, rate: 31440, effects: effects, center: false, warm: false)
  #expect(result.allSatisfy { abs(Int($0)) <= 8192 })
  #expect(stride(from: 1, to: result.count, by: 2).contains { result[$0] != 0 })
  let original = try JSONDecoder().decode(
    AudioEffects.self, from: Data(#"{"bass":1,"mids":0,"treble":0,"width":0,"television":0}"#.utf8))
  #expect(original.studio == nil)
}

@Test @MainActor func inspectionLeavesPlaybackUnchanged() throws {
  var raw = Data(repeating: 0xea, count: 16384)
  raw.replaceSubrange(0..<3, with: [0x4c, 0, 0xc0])
  raw[16380] = 0
  raw[16381] = 0xc0
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer {
    Playback.close()
    try? FileManager.default.removeItem(at: file)
  }
  try raw.write(to: file)
  try Playback.open(file)
  _ = try Playback.advance()
  let state = try Playback.snapshot()
  let inspection = try #require(MachineView())
  #expect(inspection.ram.count == 65536 && inspection.colors.count == 768)
  #expect(inspection.header.count == 128)
  #expect(inspection.displayList(zone: 0).contains("DLL"))
  #expect(try Playback.snapshot() == state)
}

@Test func libraryInventoryTracksCopiesAndChanges() throws {
  let a = String(repeating: "a", count: 64)
  let b = String(repeating: "b", count: 64)
  let reference = try LibraryInventory(["/Game A": a, "/Game B": b, "/Copy": a, "/Invalid": b])
    .export()
  let current = LibraryInventory(["/Game A": b, "/Game B": a, "/Added": a, "/Invalid": ""])
  let report = try current.compare(reference, byPath: true)
  #expect(report.contains("Changed (2)\n/Game A\n/Game B"))
  #expect(report.contains("Missing (1)\n/Copy"))
  #expect(report.contains("Added (1)\n/Added"))
  #expect(report.contains("Unreadable or invalid (1)\n/Invalid"))
  #expect(try current.compare(reference, byPath: false).contains("3 of 4"))
  #expect(try current.compare(a.uppercased() + "\r\n" + b, byPath: false).contains("3 of 4"))
  for bad in ["", a, reference + "\n" + reference, "wrong  /file"] {
    #expect(throws: CocoaError.self) { try current.compare(bad, byPath: true) }
  }
  #expect(throws: CocoaError.self) { try current.export() }
  #expect(throws: CocoaError.self) { try LibraryInventory(["/name\nother": b]).export() }
}

@Test func cartridgeInventoryRejectsPartialFiles() throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: url) }
  for count in [0, 128, 147593, 180000] {
    try Data(count: count).write(to: url)
    #expect(throws: Playback.Failure.self) { try CartridgeFile.identity(url) }
  }
  try Data(count: 4096).write(to: url)
  #expect(try CartridgeFile.identity(url).count == 64)
}

@Test @MainActor func inventoryScanReportsProgressAndCancellation() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: root) }
  let paths = try (1...9).map { index in
    let url = root.appendingPathComponent("Game \(index).a78")
    if index < 9 { try Data(count: 4096).write(to: url) }
    return url.path
  }
  var counts = [Int]()
  let scan = await LibraryInventory.scan(paths) { counts.append($0) }
  #expect(counts == Array(1...9))
  #expect(scan?.files.count == 9)
  #expect(scan?.files[paths[8]] == "")
  let job = Task { @MainActor in
    await LibraryInventory.scan(paths) { _ in Issue.record("Cancelled scan delivered results") }
  }
  job.cancel()
  #expect(await job.value == nil)
}

@Test func consoleRoutingUsesExplicitFormatsAndNumberedFolders() throws {
  for (path, system): (String, ConsoleSystem?) in [
    ("/ROMs/Atari/2600/NTSC/a.bin", .vcs), ("/roms/ATARI/5200/demo.zip", .superSystem),
    ("/ROMs/Atari/7800/PALVideo/demo.rom", .proSystem), ("/ROMs/Other/2600/a.bin", nil),
    ("/ROMs/Atari/2600", nil), ("/ROMs/Atari/7800/2600/a.bin", .proSystem),
    ("/ROMs/2600/a.bin", .vcs), ("/roms/5200/demo/game.zip", .superSystem),
    ("/games/test.A26", .vcs), ("/games/game.A52", .superSystem),
    ("/ROMs/7800/PALVideo/a.a78", .proSystem), ("/other/2600/a.rom", nil),
    ("/ROMs/7800/5200/a.bin", .proSystem), ("/ROMs/52001/a.zip", nil),
  ] {
    #expect(ConsoleSystem.identified(URL(fileURLWithPath: path)) == system)
  }
  for size in [2048, 8195, 8448, 25344, 33792, 10495] {
    try ConsoleSystem.vcs.validate(Data(count: size))
  }
  #expect(throws: Playback.Failure.invalidImage) {
    try ConsoleSystem.vcs.validate(Data(count: 8449))
  }
  try ConsoleSystem.superSystem.validate(Data(count: 32768))
  #expect(throws: Playback.Failure.invalidImage) {
    try ConsoleSystem.superSystem.validate(Data(count: 2048))
  }
  #expect(throws: Playback.Failure.invalidImage) {
    try ConsoleSystem.vcs.validate(Data(count: 524289))
  }
}

@Test func nesRoutingAndBankBounds() throws {
  let url = URL(fileURLWithPath: "/ROMs/Nintendo/NES/Europe/Test.zip")
  #expect(ConsoleSystem.identified(url) == .nes)
  #expect(ConsoleSystem.identified(URL(fileURLWithPath: "/games/Test.NES")) == .nes)
  #expect(ConsoleSystem.identified(URL(fileURLWithPath: "/ROMs/Atari/NES/Test.zip")) == nil)
  var image = Data(count: 16 + 16384 + 8192)
  image.replaceSubrange(0..<6, with: [78, 69, 83, 26, 1, 1])
  try ConsoleSystem.nes.validate(image)
  image[6] = 4
  #expect(throws: Playback.Failure.invalidImage) { try ConsoleSystem.nes.validate(image) }
  image.append(Data(count: 512))
  try ConsoleSystem.nes.validate(image)
  image[7] = 8
  #expect(throws: Playback.Failure.invalidImage) { try ConsoleSystem.nes.validate(image) }
  image[7] = 0
  image[0] = 0
  #expect(throws: Playback.Failure.invalidImage) { try ConsoleSystem.nes.validate(image) }
  #expect(throws: Playback.Failure.invalidImage) { try ConsoleSystem.nes.validate(Data()) }
}
