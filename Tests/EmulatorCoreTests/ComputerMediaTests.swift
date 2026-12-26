import Foundation
import Testing

@testable import EmulatorCore

@Test func computerProgramsRejectTruncation() throws {
  let program = Data([255, 255, 0, 6, 1, 6, 96, 96])
  #expect(try ComputerMedia(program, kind: "com").kind == "xex")
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerMedia(program.dropLast(), kind: "xex")
  }
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(program, kind: "a52") }
  let tape = Data("FUJI".utf8) + Data(count: 4) + Data("data".utf8) + Data([1, 0, 0, 0, 42])
  #expect(try ComputerMedia(tape, kind: "cas").bytes == tape)
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(tape.dropLast(), kind: "cas") }
}

@Test func computerCartridgeChecksTypeAndSum() throws {
  var cart = Data("CART".utf8) + Data([0, 0, 0, 1]) + Data(count: 8200)
  #expect(try ComputerMedia(cart, kind: "car").kind == "car")
  cart[42] = 42
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(cart, kind: "car") }
  cart[11] = 42
  cart[7] = 4
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(cart, kind: "car") }
}

@Test func computerDiskInspectionKeepsOriginal() throws {
  let disk = Data([0x96, 2, 48, 0, 128, 0]) + Data(count: 394)
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(disk, kind: "atr") }
  let media = try ComputerMedia(disk, kind: "atr", inspect: true)
  #expect(media.inspected)
  #expect(media.workingCopy()[2] == 24)
  #expect(media.bytes[2] == 48)
  #expect(try AtariDisk(media.workingCopy()).sectorCount == 3)
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(disk, kind: "xfd") }
}

@Test func computerProgramPaddingRequiresCompleteSegment() throws {
  let program = Data([255, 255, 0, 6, 1, 6, 96, 96])
  var padded = program + Data(repeating: 26, count: 120)
  #expect(try ComputerMedia(padded, kind: "com").bytes == program)
  padded[11] = 0
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(padded, kind: "com") }
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerMedia(Data([255, 255, 255, 255]), kind: "com")
  }
}

@Test func computerZIPAcceptsDoubleDensityDisk() throws {
  // Deflated zero-filled XFD. Exercise the C decompressor as well as the Swift limit.
  let encoded = """
    UEsDBBQAAAAIAAAAIQCJvu9ewgAAAIDOAgAJAAAAYmxhbmsueGZk7cEBAQAAAIIg/69uSEAB
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAfBlQSwECFAMUAAAACAAAACEAib7vXsIAAACAzgIACQAAAAAAAAAA
    AAAAgAEAAAAAYmxhbmsueGZkUEsFBgAAAAABAAEANwAAAOkAAAAAAA==
    """
  let archive = try #require(Data(base64Encoded: encoded, options: .ignoreUnknownCharacters))
  let (image, kind) = try CartridgeFile.entry(archive, computer: true)
  #expect(try ComputerMedia(image, kind: kind).bytes == Data(count: 183936))
}

@Test func exactProfilesUseOnlyVerifiedPayloads() throws {
  let blackjack = "4bff9a52edb020f92929f73e139c338585108b46fdd502971c76be72a21a37d0"
  let asteroids = "a051a443b55248d00b7c60c64ddae64e834b46f64a641333031b5654da46ff5c"
  let galactica = "3d3233a7789582a0bbb957a1a69e490929d1eddf8ac5b14fc411cecbebf5aa62"
  #expect(
    ComputerProfile.known(blackjack) == ComputerProfile(machine: .xl, pal: false, basic: true))
  for digest in [asteroids, galactica] {
    #expect(ComputerProfile.known(digest) == ComputerProfile(machine: .xl, pal: true, basic: false))
  }
  for disk in [
    "a2398e6592353adeae7bf95d3102663579873fa477601b0915c5d0dce2b1eda4",
    "88b6c3a2fbdef2e92b20cfbb603a2c210d937cc4cefbb790cda1744a126d2ce2",
    "89f588387a4389d8896b6556301683b370ea3dfcd54101a9fadccb68a1090c49",
  ] {
    #expect(ComputerProfile.known(disk) == ComputerProfile(machine: .xl, pal: false, basic: true))
  }
  #expect(ComputerProfile.known(blackjack + "0") == nil)
  let manual = ComputerProfile(machine: .xe, pal: true, basic: false)
  let disk = try ComputerMedia(Data(count: 92160), kind: "xfd")
  #expect(manual.resolved(for: disk, automatic: true) == manual)
  #expect(manual.resolved(for: disk, automatic: false) == manual)
  let program = try ComputerMedia(Data(count: 14), kind: "bas")
  #expect(manual.resolved(for: program, automatic: false).basic)
}

@Test func computerTrialInputsAreBounded() {
  let start = ComputerTrial.twoStarts
  #expect(start.input(frame: 420, left: true).buttons == 8)
  #expect(start.input(frame: 465, left: true).buttons == 0)
  #expect(start.input(frame: 485, left: true).buttons == 8)
  #expect(start.input(frame: 600, left: true).buttons & 64 != 0)
  #expect(start.input(frame: 600, left: false).buttons & 128 != 0)
  let entry = ComputerTrial.playerName
  #expect(entry.input(frame: 800, left: true).key == 49)
  #expect(entry.input(frame: 806, left: true).key == nil)
  #expect(entry.input(frame: 816, left: false).key == 13)
  #expect(entry.input(frame: 959, left: true).key == nil)
  #expect(entry.input(frame: 960, left: true).key == nil)
  #expect(ComputerTrial.cassette.input(frame: 410, left: true).key == 32)
  #expect(ComputerTrial.standard.input(frame: 410, left: true).key == nil)
  #expect(ComputerTrial.delayed.input(frame: 510, left: false).buttons == 8)
}

@Test func standardBasicTapeChecksChecksumAndEndMarker() throws {
  let program = Data([0, 0, 0, 1, 1, 1, 2, 1, 2, 1, 2, 1, 2, 1, 65, 0])
  func record(_ type: UInt8, _ payload: Data) -> Data {
    var block = Data([85, 85, type]) + payload + Data(count: 127 - payload.count)
    block.append(UInt8(payload.count))
    let sum = block.reduce(0) { $0 + Int($1) }
    block.append(UInt8((sum - 1) % 255 + 1))
    return Data("data".utf8) + Data([132, 0, 0, 0]) + block
  }
  var tape = Data("FUJI".utf8) + Data(count: 4) + record(250, program)
  #expect(try ComputerMedia(tape, kind: "cas").kind == "cas")
  let eof = record(254, Data())
  tape += eof
  let media = try ComputerMedia(tape, kind: "cas")
  #expect(media.kind == "bas")
  #expect(media.bytes == program)
  #expect(try ComputerMedia(tape + eof, kind: "cas").kind == "cas")
  let multiple = tape + tape.dropFirst(8)
  for automatic in [true, false] {
    let untouched = try ComputerMedia(multiple, kind: "cas", automatic: automatic)
    #expect(untouched.kind == "cas")
    #expect(untouched.bytes == multiple)
    #expect(untouched.companionTape == nil)
  }
  tape[24] ^= 1
  #expect(try ComputerMedia(tape, kind: "cas").kind == "cas")
}

@Test func diskCopiesPersistWithoutReplacingOriginals() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: folder) }
  var data = Data([150, 2, 24, 0, 128, 0]) + Data(count: 394)
  let media = try ComputerMedia(data, kind: "atr")
  let first = try #require(try ComputerDiskCopy(media, directory: folder))
  try first.persist(data)
  #expect(!FileManager.default.fileExists(atPath: folder.path))
  data[100] = 42
  try first.persist(data)
  let reopened = try #require(try ComputerDiskCopy(media, directory: folder))
  #expect(reopened.initial == data)
  #expect(media.bytes[100] == 0)
  data[100] = 43
  try reopened.persist(data)
  data[100] = 44
  #expect(throws: AtariDisk.Failure.overlay) { try reopened.persist(data) }
  data[15] = 1
  let protected = try ComputerMedia(data, kind: "atr")
  #expect(try ComputerDiskCopy(protected, directory: folder) == nil)
}

@Test func computerMenuTrialsReleaseKeysBetweenSelections() {
  for trial in [ComputerTrial.difficulty, .verbMenu, .lesson] {
    #expect(trial.input(frame: 1000, left: true).key == (trial == .lesson ? 32 : 49))
    #expect(trial.input(frame: 1006, left: true).key == nil)
    #expect(trial.input(frame: 1020, left: false).key == (trial == .difficulty ? 13 : nil))
    #expect(trial.input(frame: 1026, left: false).key == nil)
  }
}

@Test func computerPromptTrialsReleaseKeysAndStop() throws {
  let synthetic = Data([255, 255, 0, 6, 1, 6, 96, 96])
  let unknown = ComputerTrial(media: try ComputerMedia(synthetic, kind: "xex"))
  #expect(unknown.startupHint == nil)
  let trials: [(ComputerTrial, String)] = [
    (.bay, "baffin\r"), (.out, "out\r"), (.newGame, "g"), (.teams, "2\r"),
    (.level, "1"), (.points, "50\r"), (.east, "east\r"), (.enter, "\r"),
  ]
  for (trial, response) in trials {
    #expect(trial.startupHint != nil)
    var typed = [UInt8]()
    var prior: UInt8?
    var valid = true
    for frame in 0..<1500 {
      let input = trial.input(frame: frame, left: true)
      if input.buttons != 0 || input.key != trial.input(frame: frame, left: false).key {
        valid = false
      }
      if let key = input.key, prior == nil { typed.append(key) }
      prior = input.key
    }
    #expect(valid)
    #expect(prior == nil)
    #expect(typed == Array(response.utf8))
  }
}

@Test func expandedMemoryKeepsExistingProfileNumbers() {
  #expect(AtariMachine.allCases.map(\.rawValue) == [0, 1, 2, 3, 4])
  #expect(AtariMachine(rawValue: 3) == .xegs)
  let expanded = ComputerProfile.known(ComputerTrial.duplandDigest)
  #expect(expanded == ComputerProfile(machine: .expanded, pal: true, basic: false))
}

@Test func unknownProgramsKeepOriginalCalls() throws {
  let bytes = Data([255, 255, 0, 6, 2, 6, 0x20, 0xe2, 0xf6])
  for automatic in [false, true] {
    let media = try ComputerMedia(bytes, kind: "xex", automatic: automatic)
    #expect(media.bytes == bytes)
    #expect(media.characterSet == nil)
    #expect(ComputerTrial(media: media) == .standard)
  }
}

@Test func sessionCallTargetsCheckBoundsAndOpcodes() throws {
  let bytes = Data([0x20, 0xa4, 0xf6, 0x20, 0xdd, 0xf6])
  let mapped = try ComputerExecutable.redirect(bytes, editor: [0], keyboard: [3])
  #expect(mapped == Data([0x20, 0xbb, 0xfa, 0x20, 0x6c, 0xfe]))
  #expect(bytes[1] == 0xa4)
  for offset in [-1, 1, 3, 4, Int.max] {
    #expect(throws: ComputerMedia.Failure.invalid) {
      try ComputerExecutable.redirect(bytes, editor: [offset], keyboard: [])
    }
  }
}

@Test func embeddedBasicUsesOnlyProgramSegments() throws {
  let image = Data([255, 255, 0, 8, 0, 8, 42, 4, 8, 5, 8, 0, 128, 224, 2, 225, 2, 1, 2])
  let table = [0x700, 0x800, 0x800, 0x801, 0x802, 0x804, 0x806]
  let program = try ComputerExecutable.basic(image, table)
  #expect(program.prefix(4) == Data([0, 0, 0, 1]))
  #expect(program.dropFirst(14) == Data([42, 0, 0, 0, 0, 128]))
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerExecutable.basic(Data(image.dropLast()), table)
  }
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerExecutable.basic(Data(image.prefix(7)), table)
  }
}

@Test func lateStartupTrialsWaitAndRelease() {
  #expect(ComputerTrial.lateSpace.frameCount == 5100)
  #expect(ComputerTrial.lateSpace.input(frame: 3499, left: false).key == nil)
  #expect(ComputerTrial.lateSpace.input(frame: 3500, left: false).key == 32)
  #expect(ComputerTrial.lateSpace.input(frame: 3507, left: false).key == nil)
  #expect(ComputerTrial.arabela.input(frame: 600, left: true).buttons == 1)
  #expect(ComputerTrial.dupland.input(frame: 900, left: true).key == 13)
  for trial in [ComputerTrial.combat, .bomb, .hangman, .bulls, .dupland, .arabela] {
    let end = trial.input(frame: trial.frameCount - 1, left: true)
    #expect(end.buttons == 0 && end.key == nil)
  }
}

@Test func packedComputerProgramsBoundRunsAndRejectTruncation() throws {
  let zeros = Data(Array(repeating: [UInt8(0x9e), 0], count: 178).flatMap { $0 })
  let quiz = try ComputerExecutable.expand(zeros, quiz: true)
  #expect(quiz == Data(count: 0xb900))
  let runs = Data(Array(repeating: [UInt8(0x80), 42], count: 194).flatMap { $0 })
  let logic = try ComputerExecutable.expand(runs, quiz: false)
  #expect(logic.count == 0x6800)
  #expect(logic[0x700] == 42 && logic.last == 42)
  for (input, quiz) in [(zeros, true), (runs, false)] {
    #expect(throws: ComputerMedia.Failure.invalid) {
      try ComputerExecutable.expand(input.dropLast(), quiz: quiz)
    }
    #expect(throws: ComputerMedia.Failure.invalid) {
      try ComputerExecutable.expand(input + input, quiz: quiz)
    }
  }
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerExecutable.android(Data(count: 34192))
  }
}

@Test func phaseEightCommandsTestGameplayAndKeepIdleBaseline() {
  for trial in [ComputerTrial.testBaby, .logik, .cube, .android, .ghosts, .rockyTable] {
    #expect(trial.startupHint != nil)
    for frame in 0..<400 {
      let action = trial.input(frame: frame, left: true)
      #expect(action.buttons == 0 && action.key == nil)
    }
  }
  #expect(ComputerTrial.android.input(frame: 600, left: true).buttons == 1)
  #expect(ComputerTrial.ghosts.input(frame: 600, left: true).buttons == 64)
  #expect(ComputerTrial.logik.frameCount == 3000)
  for left in [true, false] {
    let keys = stride(from: 600, to: 900, by: 25).compactMap {
      ComputerTrial.cube.input(frame: $0, left: left).key
    }
    #expect(String(decoding: keys, as: UTF8.self) == (left ? "scramble\r" : "cross\r"))
  }
}

@Test func unrelatedDoubledDiskCannotUseEmbeddedProfile() throws {
  var disk = Data(count: 34192)
  disk.replaceSubrange(0..<6, with: [0x96, 2, 0xb0, 0x10, 128, 0])
  for automatic in [true, false] {
    #expect(throws: ComputerMedia.Failure.invalid) {
      try ComputerMedia(disk, kind: "atr", automatic: automatic)
    }
    let inspected = try ComputerMedia(disk, kind: "atr", inspect: true, automatic: automatic)
    #expect(inspected.inspected && inspected.kind == "atr" && inspected.basicMemory == nil)
  }
}

@Test func rawComputerCartridgesValidateDescriptorsAndChecksum() throws {
  for (kind, size, type) in [("bin", 8192, 1), ("rom", 16384, 2)] {
    var raw = Data(count: size)
    raw.replaceSubrange((size - 6)..<size, with: [0, 0xa0, 0, 4, 1, 0xa0])
    let cart = try ComputerMedia(raw, kind: kind)
    #expect(cart.kind == "car")
    #expect(cart.bytes[7] == UInt8(type))
    #expect(cart.bytes.dropFirst(16) == raw)
    #expect(try ComputerMedia(cart.bytes, kind: "car").bytes == cart.bytes)
    raw[size - 1] = 0xc0
    #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(raw, kind: kind) }
    #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(raw.dropLast(), kind: kind) }
  }
}

@Test func computerDiskSetOrdersMembersAndLeavesArchiveIntact() throws {
  // Synthetic 128-byte sectors, deliberately stored out of order.
  let encoded = """
    UEsDBBQAAAAIAAAAIQCk3XUiDwAAAJABAAALAAAARGlzayAxMC5hdHKbxiTB0MCAAFwM
    o2AgAQBQSwMEFAAAAAgAAAAhAG3EJZ4PAAAAkAEAAAoAAABEaXNrIDIuYXRym8YkwdDA
    gABMDKNgIAEAUEsBAhQDFAAAAAgAAAAhAKTddSIPAAAAkAEAAAsAAAAAAAAAAAAAAIAB
    AAAAAERpc2sgMTAuYXRyUEsBAhQDFAAAAAgAAAAhAG3EJZ4PAAAAkAEAAAoAAAAAAAAA
    AAAAAIABOAAAAERpc2sgMi5hdHJQSwUGAAAAAAIAAgBxAAAAbwAAAAAA
    """
  let zip = try #require(Data(base64Encoded: encoded, options: .ignoreUnknownCharacters))
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".zip")
  try zip.write(to: url, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: url) }
  let items = try ComputerMedia.collection(url, inspect: false, automatic: true)
  #expect(items.map { $0.name } == ["Disk 2.atr", "Disk 10.atr"])
  #expect(items.map { $0.media.bytes[16] } == [2, 10])
  #expect(try ComputerMedia(url: url).bytes == items.first?.media.bytes)
  #expect(throws: CartridgeFile.ArchiveError.multiple) {
    try CartridgeFile.entry(zip, computer: true)
  }
  #expect(try Data(contentsOf: url) == zip)
  for label in ["Disk 2.atr", "Disk 10.atr"] {
    var bad = zip
    let location = try #require(bad.range(of: Data(label.utf8)))
    bad[location.upperBound] ^= 0xff
    #expect(throws: CartridgeFile.ArchiveError.invalid) {
      try CartridgeFile.members(bad, computer: true)
    }
  }
}

@Test func computerHeaderOverridesRawExtensionOnlyWithValidChecksum() throws {
  var data = Data("CART".utf8) + Data([0, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0])
  data.append(Data(count: 65536))
  for kind in ["bin", "rom"] {
    #expect(try ComputerMedia(data, kind: kind).kind == "car")
    var bad = data
    bad[16] = 1
    #expect(throws: ComputerMedia.Failure.invalid) { try ComputerMedia(bad, kind: kind) }
  }
}

@Test func computerCassetteArchiveKeepsSeparateChoices() throws {
  let encoded = """
    UEsDBBQAAAAIAMsUml3FgBzjEAAAABEAAAAFAAAAQi5jYXNzC/XyZACClMSSREYgrQUA
    UEsDBBQAAAAIAMsUml3FgBzjEAAAABEAAAAFAAAAQS5jYXNzC/XyZACClMSSREYgrQUA
    UEsBAhQDFAAAAAgAyxSaXcWAHOMQAAAAEQAAAAUAAAAAAAAAAAAAAIABAAAAAEIuY2Fz
    UEsBAhQDFAAAAAgAyxSaXcWAHOMQAAAAEQAAAAUAAAAAAAAAAAAAAIABMwAAAEEuY2Fz
    UEsFBgAAAAACAAIAZgAAAGYAAAAAAA==
    """
  let zip = try #require(Data(base64Encoded: encoded, options: .ignoreUnknownCharacters))
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".zip")
  try zip.write(to: url, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: url) }
  let choices = try ComputerMedia.collection(url, inspect: false, automatic: true)
  #expect(choices.map { $0.name } == ["A.cas", "B.cas"])
  #expect(choices.allSatisfy { $0.media.kind == "cas" })
  #expect(throws: CartridgeFile.ArchiveError.multiple) {
    try CartridgeFile.entry(zip, computer: true)
  }
}

@Test func savedProgramNormalizesAndBoundsPointers() throws {
  var dump = Data([0, 7, 0, 8, 1, 8, 2, 8, 3, 8, 4, 8, 5, 8, 1, 2, 3, 4, 5])
  let plan = try ComputerExecutable.savedProgram(dump, table: 0, start: 14, trial: .savedText)
  #expect(plan.data == Data([0, 0, 0, 1, 1, 1, 2, 1, 3, 1, 4, 1, 5, 1, 1, 2, 3, 4, 5]))
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerExecutable.savedProgram(
      Data(dump.dropLast()), table: 0, start: 14, trial: .savedText)
  }
  dump[4] = 8
  #expect(throws: ComputerMedia.Failure.invalid) {
    try ComputerExecutable.savedProgram(dump, table: 0, start: 14, trial: .savedText)
  }
}

@Test func editionSpecificComputerProfiles() {
  let editions: [(String, AtariMachine, Bool, Bool)] = [
    ("dba86e8474ec58dcba1a43f1cbc1be7538ef24bee7783c8d7dc17f5fee36579f", .xl, true, false),
    ("4c5d5081a27969b8bbc0d342ab3be015e0350ab079ae1f286a78e9855f548969", .original, true, false),
    ("9ca8283d5c10b9346ca9dc86565cb95c42e2f62f1c0b9ef7dc508d9dab2465b6", .xe, true, false),
    ("05cebf53e72ec361c20887ac20f0f19623eb575dcd834ba2a4668ec479bd1008", .xl, false, true),
    ("08e258ec9a1223bf37ee3c2d91038c3a3f7bbddcc6966a206135bb125b5b558c", .original, true, false),
    ("235fb4e9e45d5e49d14b9422d2ba2dda5fd602c55e6da9ef9d57dbc1b7aa78c8", .xl, true, false),
  ]
  for (digest, model, pal, basic) in editions {
    #expect(
      ComputerProfile.known(digest) == ComputerProfile(machine: model, pal: pal, basic: basic))
    #expect(ComputerProfile.known(String(digest.dropLast())) == nil)
  }
}

@Test func keyboardAndConsoleResponses() {
  for trial in [ComputerTrial.consoleKey, .lateStart] {
    #expect(trial.frameCount == 2900)
    for frame in [1300, 2480] {
      #expect(trial.input(frame: frame - 1, left: false).buttons == 0)
      #expect(trial.input(frame: frame, left: false).buttons == 8)
      #expect(trial.input(frame: frame + 16, left: false).buttons == 0)
    }
  }
  for (trial, command) in [
    (ComputerTrial.bias, "a"), (.frenchRules, "o"), (.moveChoice, "m\r"), (.chessMove, "e2e4\r"),
  ] {
    #expect(trial.startupHint != nil)
    let keys = stride(from: 1150, to: 1280, by: 18).compactMap {
      trial.input(frame: $0, left: true).key
    }
    #expect(keys == Array(command.utf8))
  }
}

@Test func diskTrialWaitsForKnownSide() {
  #expect(ComputerTrial.titleFire.input(frame: 600, left: true).buttons == 1)
  #expect(ComputerTrial.standard.nextDiskDigest == nil)
  #expect(ComputerTrial.flip.nextDiskDigest != ComputerTrial.sideTwo.nextDiskDigest)
  for trial in [ComputerTrial.flip, .sideTwo] {
    #expect(trial.nextDiskDigest?.count == 64)
    #expect(trial.frameCount == 5100)
    #expect(trial.input(frame: 3400, left: true).key == nil)
    #expect(trial.input(frame: 3600, left: false).key == 13)
  }
  #expect(ComputerTrial.pilots.input(frame: 4200, left: true).buttons == 64)
  #expect(ComputerTrial.pilots.input(frame: 4200, left: false).buttons == 128)
  #expect(ComputerTrial.soundChoice.input(frame: 4200, left: true).key == 121)
  #expect(ComputerTrial.chooseA.input(frame: 4200, left: false).key == 97)
  #expect(ComputerTrial.landscape.input(frame: 1200, left: true).buttons == 8)
  #expect(ComputerTrial.lateReturn.input(frame: 4200, left: true).key == 13)
}

@Test func computerBootConversionsRequireExactMedia() throws {
  for size in [133136, 58128] {
    #expect(try ComputerExecutable.vectorDisk(Data(count: size)) == nil)
  }
  var program = Data(count: 6827)
  program[475] = 0x54
  program[0x10e7] = 0x4d
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerExecutable.golf(program) }
  for (index, word) in [0, 336, 405, 406, 702, 7049, 7069].enumerated() {
    program[index * 2] = UInt8(truncatingIfNeeded: word)
    program[index * 2 + 1] = UInt8(word >> 8)
  }
  let padded = Data([42]) + program
  let converted = try ComputerExecutable.golf(padded.dropFirst())
  #expect(converted.count == 6775)
  #expect(Int(converted[12]) + Int(converted[13]) * 256 == 7017)
  #expect(converted[476] == 0x9b)
  #expect(try ComputerMedia(program, kind: "bas").bytes == program)
  #expect(throws: ComputerMedia.Failure.invalid) { try ComputerExecutable.golf(program.dropLast()) }
}

@Test func computerProbesFollowPromptOrder() {
  for left in [false, true] {
    let golf = ComputerTrial.golf
    #expect(golf.input(frame: 2600, left: left).key == (left ? 97 : 98))
    #expect(golf.input(frame: 2630, left: left).key == 13)
    let vowel = ComputerTrial.vowel
    #expect(vowel.input(frame: 2450, left: left).key == 97)
    #expect(vowel.input(frame: 2480, left: left).key == 13)
    #expect(vowel.input(frame: 2980, left: left).key == (left ? 108 : 115))
    #expect(vowel.input(frame: 3010, left: left).key == 13)
    #expect(vowel.input(frame: 3020, left: left).key == nil)
  }
}

@Test func cassetteProbesWaitForMenusAndReleaseKeys() {
  let capitals = ComputerTrial.capitals
  let keys = (0..<capitals.frameCount).compactMap { frame -> UInt8? in
    guard frame >= 650, (frame - 650).isMultiple(of: 42) else { return nil }
    return capitals.input(frame: frame, left: true).key
  }
  #expect(keys == Array("texas\r".utf8))
  #expect(capitals.input(frame: 649, left: false).key == nil)
  #expect(capitals.input(frame: 660, left: false).key == nil)
  let gulp = ComputerTrial.gulp
  #expect(gulp.input(frame: 800, left: true).key == 97)
  #expect(gulp.input(frame: 800, left: false).key == 98)
  #expect(gulp.input(frame: 810, left: true).key == nil)
  #expect(gulp.input(frame: 1600, left: true).key == 97)
  #expect(ComputerTrial.arrowPattern.input(frame: 818, left: false).key == 13)
}

@Test func unrecognizedTapeCannotInstallLoaderMemory() throws {
  var tape = Data("FUJI".utf8) + Data(count: 4)
  for _ in 0..<113 {
    tape.append(Data("data".utf8) + Data([132, 0, 0, 0]) + Data(count: 132))
  }
  let media = try ComputerMedia(tape, kind: "cas", automatic: true)
  #expect(media.kind == "cas")
  #expect(media.bytes == tape)
  #expect(media.basicMemory == nil)
}

@Test func diskMenuChoicesFollowBoot() {
  #expect(ComputerTrial.jigsaw.input(frame: 2100, left: true).key == 49)
  #expect(ComputerTrial.jigsaw.input(frame: 2100, left: false).key == 50)
  let wheel = ComputerTrial.wheelDisk
  #expect(wheel.input(frame: 2099, left: true).key == nil)
  #expect(wheel.input(frame: 2100, left: true).key == 13)
  #expect(wheel.input(frame: 3800, left: true).buttons == 8)
  #expect(wheel.input(frame: 3820, left: true).buttons == 0)
}

@Test func penUsesDisplayedPixelsAndRejectsBorders() throws {
  for bounds in [
    CGRect(x: 0, y: 0, width: 1000, height: 600),
    CGRect(x: 0, y: 0, width: 800, height: 1000),
    CGRect(x: 7, y: 11, width: 751, height: 401),
  ] {
    let image = ComputerPen.image(in: bounds)
    func check(_ x: CGFloat, _ y: CGFloat, _ col: Int32, _ line: Int32) throws {
      let pixel = try #require(ComputerPen.pixel(at: CGPoint(x: x, y: y), in: bounds))
      #expect(pixel.0 == col)
      #expect(pixel.1 == line)
    }
    try check(image.minX, image.maxY - 0.1, 0, 0)
    try check(image.maxX - 0.1, image.minY, 335, 239)
    try check(image.midX, image.midY, 168, 119)
    #expect(ComputerPen.pixel(at: .zero, in: bounds) == nil)
    #expect(ComputerPen.pixel(at: CGPoint(x: image.maxX, y: image.midY), in: bounds) == nil)
  }
  #expect(ComputerPen.pixel(at: .zero, in: .zero) == nil)
  for digest in [ComputerTrial.stackPen, ComputerTrial.paintPen] {
    #expect(
      ComputerProfile.known(digest) == ComputerProfile(machine: .original, pal: false, basic: true))
    #expect(ComputerProfile.known(String(digest.dropFirst())) == nil)
  }
}

@Test func packedComputerRunsAreBounded() throws {
  let packed = Data([7, 0xb9, 2, 0xb5, 3, 9])
  #expect(try ComputerExecutable.unpackRuns(packed, limit: 6) == Data([7, 0, 0, 9, 9, 9]))
  #expect(try ComputerExecutable.unpackRuns(Data([0xb9, 0]), limit: 256).count == 256)
  for bad in [packed, Data([0xb9]), Data([0xb5, 1]), Data([0xb5, 0, 2])] {
    #expect(throws: ComputerMedia.Failure.self) { try ComputerExecutable.unpackRuns(bad, limit: 5) }
  }
  #expect(ComputerTrial.business.input(frame: 1400, left: true).buttons == 8)
  #expect(ComputerTrial.business.input(frame: 2250, left: false).key == 50)
  #expect(ComputerTrial.shiftIndex == 303)
}

@Test func pairedDisksRequireAllFourKnownSides() {
  let d = ComputerTrial.brimstone
  #expect(ComputerTrial.pairedOrder([d[1], d[3], d[2], d[0]], boot: d[0]) == [3, 2, 0, 1])
  #expect(ComputerTrial.pairedOrder(d, boot: d[2]) == nil)
  #expect(ComputerTrial.pairedOrder([d[0], d[1], d[2], d[2]], boot: d[0]) == nil)
  #expect(ComputerTrial.pairedOrder(Array(d.dropLast()), boot: d[0]) == nil)
  #expect(ComputerTrial.saturn.input(frame: 2500, left: false).buttons == 8)
  #expect(ComputerTrial.cyborg.input(frame: 1100, left: true).buttons & 64 != 0)
}

@Test func banzaiUsesPointerAndTwoDistinctClicks() {
  let trial = ComputerTrial.banzai
  #expect(trial.input(frame: 1799, left: true).buttons == 160)
  #expect(trial.input(frame: 1825, left: false).buttons == 32)
  #expect(trial.input(frame: 1861, left: true).buttons == 0)
  #expect(trial.input(frame: 2099, left: false).buttons == 1)
  #expect(trial.input(frame: 2119, left: false).buttons == 0)
  #expect(trial.input(frame: 2399, left: false).buttons == 160)
  #expect(trial.input(frame: 2549, left: true).buttons == 1)
  #expect(trial.input(frame: 2569, left: true).buttons == 0)
}

@Test func shipWaitsForMenuAndReleasesStart() {
  let trial = ComputerTrial.ship
  #expect(trial.input(frame: 1698, left: true).buttons == 0)
  #expect(trial.input(frame: 1699, left: true).buttons == 8)
  #expect(trial.input(frame: 1728, left: false).buttons == 8)
  #expect(trial.input(frame: 1729, left: false).buttons == 0)
  #expect(trial.frameCount == 3600)
}

@Test func laterIntroAndBomberInputs() {
  #expect(ComputerTrial.tapeIntro.input(frame: 1599, left: true).buttons == 0)
  #expect(ComputerTrial.tapeIntro.input(frame: 1600, left: true).buttons == 1)
  #expect(ComputerTrial.tapeIntro.input(frame: 1630, left: false).buttons == 0)
  #expect(ComputerTrial.bomber.input(frame: 1200, left: true).key == 97)
  #expect(ComputerTrial.bomber.input(frame: 1250, left: true).key == 13)
  #expect(
    ComputerProfile.known(ComputerTrial.basicBomber)
      == ComputerProfile(machine: .xl, pal: false, basic: true))
}
