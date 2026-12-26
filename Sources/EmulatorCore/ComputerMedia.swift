import CryptoKit
import Foundation

public enum ComputerPen {
  public static func image(in bounds: CGRect) -> CGRect {
    let unit = min(bounds.width / 4, bounds.height / 3)
    return CGRect(
      x: bounds.midX - unit * 2, y: bounds.midY - unit * 1.5,
      width: 4 * unit, height: 3 * unit
    ).integral
  }

  // AppKit coordinates run upwards. ANTIC counts scanlines from the top.
  public static func pixel(at point: CGPoint, in bounds: CGRect) -> (Int32, Int32)? {
    let rect = image(in: bounds)
    guard !rect.isEmpty, rect.contains(point) else { return nil }
    let x = Int32((point.x - rect.minX) * 336 / rect.width)
    let y = Int32((point.y - rect.minY) * 240 / rect.height)
    return (min(335, x), 239 - min(239, y))
  }
}

public enum AtariMachine: Int, CaseIterable, Sendable {
  case xl, original, xe, xegs, expanded
  public var title: String {
    switch self {
    case .xl: "800XL · 64K"
    case .original: "400 / 800 · 48K"
    case .xe: "130XE · 128K"
    case .xegs: "XEGS · 64K"
    case .expanded: "XL/XE · 320K"
    }
  }
}

public struct ComputerMedia: Sendable {
  public static let types = ["atr", "xex", "com", "cas", "car", "bas", "xfd", "bin", "rom"]
  public let bytes: Data
  public let kind: String
  public let inspected: Bool
  fileprivate let launchTrial: ComputerTrial?
  public let companionTape: Data?
  public let characterSet: Data?
  public let basicMemory: Data?

  public enum Failure: LocalizedError {
    case invalid, archive, core
    public var errorDescription: String? {
      switch self {
      case .invalid:
        "Unsupported or incomplete Atari computer media. Choose a supported disk, program, tape or cartridge. Raw BIN and ROM cartridges must be standard 8 or 16 KiB images."
      case .archive:
        "Choose one computer program or a set of up to 16 disks (ATR/XFD) or 16 tapes (CAS) in a ZIP."
      case .core: "This build could not start Atari800. Use the private computer preview."
      }
    }
  }

  public init(url: URL, inspect: Bool = false, automatic: Bool = true) throws {
    guard let first = try Self.collection(url, inspect: inspect, automatic: automatic).first else {
      throw Failure.archive
    }
    self = first.media
  }

  public typealias Member = (name: String, media: ComputerMedia)

  public static func collection(_ url: URL, inspect: Bool, automatic: Bool) throws -> [Member] {
    let data = try LocalInput.bytes(url, limit: 8_388_608)
    let ext = url.pathExtension.lowercased()
    guard ext == "zip" else {
      return [
        (url.lastPathComponent, try Self(data, kind: ext, inspect: inspect, automatic: automatic))
      ]
    }
    guard let items = try? CartridgeFile.members(data, computer: true) else {
      throw Failure.archive
    }
    var names = Set<String>()
    return try items.sorted {
      ($0.name as NSString).lastPathComponent.compare(
        ($1.name as NSString).lastPathComponent, options: [.numeric, .caseInsensitive])
        == .orderedAscending
    }.map { item in
      let name = (item.name as NSString).lastPathComponent
      if items.count > 1 {
        guard name.utf8.count <= 255, name.rangeOfCharacter(from: .controlCharacters) == nil,
          names.insert(name.lowercased()).inserted
        else { throw Failure.archive }
      }
      let member = try Self(
        item.bytes, kind: item.kind, inspect: inspect,
        automatic: automatic
          && (items.count == 1 || item.kind == "cas" || item.bytes.count == 133136))
      return (items.count == 1 ? url.lastPathComponent : name, member)
    }
  }

  public init(_ data: Data, kind: String, inspect: Bool = false, automatic: Bool = true) throws {
    guard (4...8_388_608).contains(data.count) else { throw Failure.invalid }
    let image = Data(data)
    func word(_ i: Int) -> Int { Int(image[i]) + 256 * Int(image[i + 1]) }
    var recovered = false
    var payload = image
    var type = kind
    var trial: ComputerTrial?
    var companion: Data?
    var memory: Data?
    if kind == "bin" || kind == "rom", image.starts(with: "CART".utf8),
      image.count % 1024 == 16
    {
      type = "car"
    }
    switch type {
    case "atr":
      if automatic, let boot = try ComputerExecutable.vectorDisk(image) {
        payload = boot.data
        trial = boot.trial
      }
      // Two boot disks call a private OS entry. Load the exact saved
      // program after the boot sectors without executing either loader.
      if automatic, image.count == 6160 || image.count == 8464 {
        let disk = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        if disk == "60ff3e0a2296c88cc466ccd4edd428d078ab0a6472e173fd83ce47e7876c1384"
          || disk == "33b0ddcfaeb27b5ca011e341371aedf8266577c4d4637ee5b10f99968693b680"
        {
          payload = image.subdata(in: 258..<(258 + word(270) - 242))
          type = "bas"
          trial = image.count == 6160 ? .frenchRules : .savedJoystick
          break
        }
      }
      if automatic, image.count == 133136,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "8f46aa46a3b5509afb4bcdfd6f9e5f3e6e31433355b9e9c73d84fa20ac238395"
      {
        trial = .nord
      }
      if automatic, image.count == 133136,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "fa60af98d120dd0e63eae9f3e916619957c565fbb54f6a31f300f024ed3adfdb"
      {
        trial = .ship
      }
      if automatic, image.count == 133136,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "58ded97f69e6c431e363c9f7b0028cc57c7308fa78cf13a0f29af8818a526fc6"
      {
        trial = .banzai
      }
      if automatic, image.count == 65552,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "9628890a90e2ab33c4b20b0fede6916d271f18ea46b16e049335175d365f98a0"
      {
        trial = .replugged
      }
      if automatic, image.count == 6928,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "dafb0e064e60445353768d1b53085748ed0d4a3467494bbf00cbc8a3ed271111"
      {
        payload = image.subdata(in: 0x102..<(0x102 + 6637))
        trial = .cave
        type = "bas"
        break
      }
      // One exact disk contains a complete embedded program but doubles
      // its header length. Extract only the program, never mount this disk.
      if automatic, image.count == 34192,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "2eb6d8e5eb3abb63ef5469dad7fab6685208216a3a2deaefe84a33c644d1acbd"
      {
        let plan = try ComputerExecutable.android(image)
        trial = plan.trial
        type = plan.kind
        payload = plan.data
        memory = plan.memory
      } else {
        guard let disk = try? AtariDisk(image, inspectDoubledLength: inspect) else {
          throw Failure.invalid
        }
        recovered = disk.usedPhysicalLength
        if automatic, recovered, image.count == 19088,
          SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
            == "4539fb2c81524826f227e05875d19fdb40ddceadb08a12a7faa21e015b4af517"
        {
          // This runtime implements multiply via private math-pack offsets.
          // Tail-call the standard FMUL entry with the same FR0/FR1 arguments.
          guard
            image[2354..<2365].elementsEqual([
              0xa5, 0xd4, 0xf0, 0x5d, 0xa5, 0xe0, 0xf0, 0x56, 0x20, 0xcf, 0xdc,
            ])
          else { throw Failure.invalid }
          payload.replaceSubrange(2354..<2357, with: [0x4c, 0xdb, 0xda])
          trial = .bomber
        }
        if automatic, recovered, image.count == 33040,
          SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
            == "f3f0fbc0c34f0fec9c73a567307bcd1bb2922ada9b706465649cc6b559f7fee8"
        {
          trial = .saturn
        }
      }
    case "xfd":
      guard [92160, 133120, 183936].contains(image.count) else { throw Failure.invalid }
    case "com", "xex":
      guard word(0) == 65535 else { throw Failure.invalid }
      var cursor = 2
      var segments = 0
      while cursor < image.count {
        if kind == "com", segments > 0, image.count.isMultiple(of: 128),
          image.count - cursor < 128, image[cursor...].allSatisfy({ $0 == 0x1a })
        {
          payload = image.prefix(cursor)
          break
        }
        guard cursor + 4 <= image.count else { throw Failure.invalid }
        let start = word(cursor)
        if start == 65535 {
          cursor += 2
          continue
        }
        let end = word(cursor + 2)
        guard end >= start else { throw Failure.invalid }
        segments += 1
        cursor += 5 + end - start
        guard cursor <= image.count else { throw Failure.invalid }
      }
      guard segments > 0 else { throw Failure.invalid }
      if automatic, let plan = try ComputerExecutable.resolve(payload) {
        trial = plan.trial
        type = plan.kind
        payload = plan.data
        memory = plan.memory
      }
    case "bin", "rom":
      // Standard unbanked Atari computer cartridges end in a six-byte
      // descriptor. Both the initialization and optional start must be in ROM.
      let size = image.count
      guard size == 8192 || size == 16384 else { throw Failure.invalid }
      let mapped = (0xc000 - size)..<0xc000
      let start = word(size - 6)
      guard image[size - 4] == 0, mapped.contains(word(size - 2)),
        start == 0 || mapped.contains(start)
      else { throw Failure.invalid }
      let sum = image.reduce(UInt32(0)) { $0 &+ UInt32($1) }
      var header = Data("CART".utf8)
      for value in [UInt32(size / 8192), sum, 0] {
        withUnsafeBytes(of: value.bigEndian) { header.append(contentsOf: $0) }
      }
      payload = header + image
      type = "car"
    case "car":
      guard image.starts(with: "CART".utf8), image.count > 16 else { throw Failure.invalid }
      let type = image[4..<8].reduce(0) { $0 * 256 + Int($1) }
      let sizes = [
        1: 8, 2: 16, 3: 16, 8: 64, 9: 64, 10: 64, 11: 64, 12: 32, 13: 64, 14: 128, 15: 16,
      ]
      guard let kb = sizes[type], image.count == 16 + kb * 1024 else { throw Failure.invalid }
      let checksum = image[8..<12].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
      guard image.dropFirst(16).reduce(UInt32(0), { $0 &+ UInt32($1) }) == checksum else {
        throw Failure.invalid
      }
    case "cas":
      guard image.starts(with: "FUJI".utf8) else { throw Failure.invalid }
      var cursor = 0
      var content = false
      var tape = BasicTape()
      let plan = automatic ? TapePlan(image) : nil
      var record = 0
      var headerEnd = 0
      var selected: Data?
      var loader = BasicTape()
      while cursor < image.count {
        guard cursor + 8 <= image.count else { throw Failure.invalid }
        let size = word(cursor + 4)
        if size > 0 && image[cursor..<cursor + 4].elementsEqual("data".utf8) { content = true }
        guard size <= image.count - cursor - 8 else { throw Failure.invalid }
        let tag = String(decoding: image[cursor..<cursor + 4], as: UTF8.self)
        if tag == "data" {
          let end = cursor + 8 + size
          if record == 0 { headerEnd = cursor }
          if let plan {
            if plan.trial == .gulp && record < 47 {
              loader.append(image.subdata(in: cursor + 8..<end))
            }
            if plan.records.contains(record) {
              tape.append(image.subdata(in: cursor + 8..<end))
              if record == plan.records.upperBound {
                selected = tape.program
                if plan.usesTail && end < image.count {
                  companion = image.prefix(headerEnd) + image.suffix(from: end)
                }
              }
            }
          } else {
            tape.append(image.subdata(in: cursor + 8..<end))
          }
          record += 1
        } else if tag != "baud" && cursor != 0 {
          tape.valid = false
        }
        cursor += 8 + size
      }
      guard content, cursor == image.count else { throw Failure.invalid }
      if let program = plan == nil ? tape.program : selected {
        if plan?.trial == .gulp {
          memory = try loader.gulpMemory()
        }
        trial = plan?.trial
        type = "bas"
        payload = program
      }
    case "bas":
      if automatic, image.count == 6827,
        SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined()
          == "a023907170fcdeb37105bf74daecd775b4641644cbb2d4a5e6992896efb1764f"
      {
        payload = try ComputerExecutable.golf(image)
        trial = .golf
      }
      guard image.count >= 14, image.count <= 65536, word(0) == 0 else { throw Failure.invalid }
    default: throw Failure.invalid
    }
    basicMemory = memory
    switch trial {
    case .tapeIntro: characterSet = image.subdata(in: 0x1106..<0x1506)
    case .arabela: characterSet = image.subdata(in: 0x5d06..<0x6106)
    case .consoleKey: characterSet = image.subdata(in: 0x3106..<0x3506)
    default: characterSet = nil
    }
    launchTrial = trial
    companionTape = type == "bas" ? companion : nil
    inspected = recovered
    self.kind = type == "com" ? "xex" : type
    bytes = payload
  }

  public var payloadDigest: String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }

  public func workingCopy() -> Data {
    var copy = bytes
    if inspected {
      let paragraphs = (bytes.count - 16) / 16
      copy[2] = UInt8(truncatingIfNeeded: paragraphs)
      copy[3] = UInt8(truncatingIfNeeded: paragraphs >> 8)
      copy[6] = UInt8(truncatingIfNeeded: paragraphs >> 16)
    }
    return copy
  }
}

public struct ComputerProfile: Equatable, Sendable {
  public let machine: AtariMachine
  public let pal: Bool
  public let basic: Bool

  public init(machine: AtariMachine, pal: Bool, basic: Bool) {
    self.machine = machine
    self.pal = pal
    self.basic = basic
  }

  public func resolved(for media: ComputerMedia, automatic: Bool) -> Self {
    if automatic {
      if media.launchTrial == .tapeIntro { return Self(machine: .xl, pal: true, basic: true) }
      if media.launchTrial == .cyborg { return Self(machine: .original, pal: true, basic: false) }
      if media.launchTrial == .saturn || media.launchTrial == .ship || media.launchTrial == .banzai
      {
        return Self(machine: .xl, pal: true, basic: false)
      }
      if media.launchTrial == .nord { return Self(machine: .xl, pal: true, basic: true) }
      if let trial = media.launchTrial, trial.requiresXL {
        return Self(
          machine: .xl,
          pal: [
            .cave, .castle, .replugged, .microx, .managers, .golf, .lateStart, .consoleKey,
            .savedText, .password,
            .secondStick, .playerCount,
            .savedJoystick,
          ].contains(trial),
          basic: media.kind == "bas")
      }
      let digest = media.payloadDigest
      if let match = Self.known(digest) { return match }
    }
    return Self(machine: machine, pal: pal, basic: basic || media.kind == "bas")
  }

  static func known(_ digest: String) -> Self? {
    switch digest {
    case ComputerTrial.basicBomber: Self(machine: .xl, pal: false, basic: true)
    case ComputerTrial.stackPen, ComputerTrial.paintPen:
      Self(machine: .original, pal: false, basic: true)
    case "e1a99400065049ef6f4b27ca30f12a0eaafe6fb2e4c6d7efd781bed715e5034c":
      Self(machine: .xl, pal: false, basic: true)
    case "fde8364e1c9ccdbaa6aceddf0ba35915c2f01f9db6913d561088749fc1a840d3":
      Self(machine: .xl, pal: false, basic: true)
    case "5f6c8533fefcafd5ecd32bb0809077861b3c05eb5c00f04de9d33c7cf98d9bfb":
      Self(machine: .original, pal: true, basic: true)
    case "8bf10e6f30b7af6f5806958978036c2ff718e6f7d9488ea1221c77f5bb56166a":
      Self(machine: .xl, pal: false, basic: true)
    case "f67eed1f95fca75493484612569255eea9614891a62f1efc787f0d047b644e85":
      Self(machine: .xl, pal: false, basic: true)
    case "3ca5821fc83d02d0403af29d6c0018c759fb154be347fb15956660e75547c9ce":
      Self(machine: .xl, pal: false, basic: true)
    case "25d99493fa79a4dc9e93f07d86ebafd775071fa798622780753904755b63b05f":
      Self(machine: .xl, pal: false, basic: true)
    case "f34fc868dfd118814c331654e27bb8f246e4b7cc27985b0729e543b86d3c41cc":
      Self(machine: .xl, pal: false, basic: true)
    case "dba86e8474ec58dcba1a43f1cbc1be7538ef24bee7783c8d7dc17f5fee36579f":
      Self(machine: .xl, pal: true, basic: false)
    case "4c5d5081a27969b8bbc0d342ab3be015e0350ab079ae1f286a78e9855f548969":
      Self(machine: .original, pal: true, basic: false)
    case "9ca8283d5c10b9346ca9dc86565cb95c42e2f62f1c0b9ef7dc508d9dab2465b6":
      Self(machine: .xe, pal: true, basic: false)
    case "05cebf53e72ec361c20887ac20f0f19623eb575dcd834ba2a4668ec479bd1008":
      Self(machine: .xl, pal: false, basic: true)
    case "08e258ec9a1223bf37ee3c2d91038c3a3f7bbddcc6966a206135bb125b5b558c":
      Self(machine: .original, pal: true, basic: false)
    case "235fb4e9e45d5e49d14b9422d2ba2dda5fd602c55e6da9ef9d57dbc1b7aa78c8":
      Self(machine: .xl, pal: true, basic: false)
    case "9b7a00157c39956553dd7ea05b81b1fa568c1eeda926ac3d7fb2586ed93a577b":
      Self(machine: .xl, pal: true, basic: true)
    // PAL startup checks for the ten editions listed in COMPATIBILITY.md.
    case "6bb9273497aaccd9be633a56895fecdae15ed4920595810e41d964db7eb104d4":
      Self(machine: .xl, pal: true, basic: true)
    case "830eb54a7dcfc4826f6b7456e1c89484164956c37c1a02570acb8e041e3ab9e1":
      Self(machine: .original, pal: true, basic: false)
    case "97715c53a6d17393a3209b7c6c89ba641555d21c3ec1f18604b2ac84437a29a2":
      Self(machine: .xl, pal: true, basic: true)
    case "e356d2d3513d4881b58a4bd8e5a30beae9ba187c716d21702715637dbb6b4b47":
      Self(machine: .xl, pal: true, basic: true)
    case "2c265d06e7892975b4320da45cd394cc8db0cfabd3389522c58219ac1780b8ec":
      Self(machine: .xl, pal: true, basic: false)
    case "ce63b62bcbd4c2f2d2b82ef41478bd496cdd206236b27b61de0714ea9a0dd1cf":
      Self(machine: .xl, pal: true, basic: true)
    case "aae088b9ecfba613398abfb5357a0cd06b107fba0701792978c2235a998ff1d2":
      Self(machine: .xl, pal: true, basic: true)
    case "aafd521c49c0397f70ebff25aaf185bfd6b276a56baec93c30a8cbdfbbc6f863":
      Self(machine: .xl, pal: true, basic: true)
    case "4474b8aa069417248ef7b757864682cee94c2c6f5a7d0aefba501cd05389268f":
      Self(machine: .xl, pal: true, basic: true)
    case "06930668925905d966c4150a97036760ed424325e04685e8c3f1b6134ddd7aab":
      Self(machine: .xl, pal: true, basic: true)
    case ComputerTrial.duplandDigest:
      Self(machine: .expanded, pal: true, basic: false)
    // These editions of 21 Blackjack, Sumer, Games Pack I and The Felton
    // Project boot to DOS without BASIC.
    case ComputerTrial.blackjack,
      "fa8703c4182cf6ab73cf311cf779186c6fdc7015f741acc02cf816fe54f66770",
      "750e55ffbadcf8695a3ac7abd26a9084bfbbb41f42d9ef749bc49afa5cee7803",
      "ae7093d0ea5ad7ebb5b5197db6eb743e4d0c67623ae99de949e6e3276713e917",

      "a2398e6592353adeae7bf95d3102663579873fa477601b0915c5d0dce2b1eda4",
      "88b6c3a2fbdef2e92b20cfbb603a2c210d937cc4cefbb790cda1744a126d2ce2",
      "89f588387a4389d8896b6556301683b370ea3dfcd54101a9fadccb68a1090c49":
      Self(machine: .xl, pal: false, basic: true)
    // Kampfstern Galactica and Asteroids M4 reached play with PAL timing.
    case "a440108ef6923bf4d7967692fcd8a8a63f5e74f49657075076c533e876b34e5f",
      ComputerTrial.galactica, ComputerTrial.asteroids:
      Self(machine: .xl, pal: true, basic: false)
    default: nil
    }
  }
}

/// Only the headless probes supply these inputs. Normal play always uses live input.
public enum ComputerTrial: Sendable {
  static let stackPen = "fddd42f62e9c4a254aa62dd897ae8d461da7178a2357bc402a9a3526ce61610b"
  static let paintPen = "8c32f73b2a880dcf9afa662b797c5432fb8fa2c3e436e283ad5ae15f3f2d4bc6"
  case tapeIntro, lightPen, shiftStart, business, twoDrives, cyborg, saturn, bomber, ship, banzai

  static let brimstone = [
    "98f94d96f46aa11a67cfa43e7c5c87efcbc2cc7308c7a98a471795d3f01c62e7",
    "ef7c281333ee30d499ad8d4379e1a406043ae6fe45a850f2988dbcf4dc6bc8a9",
    "e400c4b06fb57a2183ca54007ccfeeac583fffaf06caad9df90b589f26f3d081",
    "b90b27e0672758cee12384471c26d2fe2fa1ca35a0c78e7a0fefc688cc244be9",
  ]

  public static func pairedOrder(_ digests: [String], boot: String) -> [Int]? {
    guard boot == brimstone[0], digests.count == 4, Set(digests) == Set(brimstone) else {
      return nil
    }
    return [0, 2, 1, 3].compactMap { digests.firstIndex(of: brimstone[$0]) }
  }

  // The pinned core polls RETROK_RSHIFT for both shift keys.
  public static let shiftIndex = 303
  static let basicBomber = "f3db0782f857aeba936006c3a21f4ef05bf14c3a8098faf757bb4cf17a030734"
  static let klocki = "2d61a33c9c09b3eeb5e8f6a3bb1f145a739a9823cc53be7cfc35597d4f89d2ef"
  static let duplandDigest = "9e220f1be700bf7582e191fcf05a6f209c76d6bd665174d9f9eaf15ee95fb990"
  static let blackjack = "4bff9a52edb020f92929f73e139c338585108b46fdd502971c76be72a21a37d0"
  static let galactica = "3d3233a7789582a0bbb957a1a69e490929d1eddf8ac5b14fc411cecbebf5aa62"
  static let asteroids = "a051a443b55248d00b7c60c64ddae64e834b46f64a641333031b5654da46ff5c"
  static let centipede = "b2a44392ebc04b4a5985d7dbbd7710159cd03c97521c17fa848bb1e90c0da521"
  private static let entry = Array("1\r   test\r".utf8)
  case standard, twoStarts, playerName, delayed, cassette, difficulty, verbMenu, lesson

  case out, bay, level, teams, first, look, east, newGame, yes, space, points, enter, easy,
    instructions
  case testName, earth, joystick, moveChoice, chessMove, lateStart, frenchRules, bias
  case savedText, password, secondStick, playerCount, savedJoystick
  case consoleKey, castle, door, replugged, nord
  case cave, taxi, speed, crib, fireCount, gobang, funhouse, kinder, wari, island
  case testBaby, android, logik, cube, ghosts, rockyTable
  case arrowPattern, gulp, capitals, jigsaw, wheelDisk
  case microx, managers, golf, adventurer, midas, restoreChoice, category, vowel, pilotRank, tractor
  case titleFire, sideTwo, flip, pilots, landscape, soundChoice, lateReturn, chooseA
  case combat, bomb, hangman, bulls, lateSpace, arabela, dupland

  fileprivate var requiresXL: Bool {
    switch self {
    case .bomber, .business, .microx, .managers, .golf, .arrowPattern, .gulp, .capitals: true
    case .consoleKey, .frenchRules, .bias, .savedText, .password, .secondStick, .playerCount,
      .savedJoystick, .lateStart:
      true
    case .replugged, .castle, .door, .cave, .taxi, .funhouse, .kinder, .wari, .gobang: true
    case .testBaby, .android, .logik, .cube, .ghosts, .rockyTable: true
    case .combat, .bomb, .hangman, .bulls, .arabela: true
    default: false
    }
  }

  public var nextDiskDigest: String? {
    switch self {
    case .flip: "95f765893fa310bf562dcb5382a9f827cc4f4ff26de01efc806bb17308a04326"
    case .sideTwo: "1a36b32f65e59b875e21494e5750a0a92cadf045590efb3ab8c1fe9ccaebc037"
    default: nil
    }
  }

  public var frameCount: Int {
    switch self {
    case .replugged, .castle, .cave, .speed: 5200
    case .bomber, .cyborg, .saturn, .ship, .banzai: 3600
    case .twoDrives: 5400
    case .business, .lightPen, .island, .crib, .fireCount, .taxi: 3500
    case .nord: 8500
    case .jigsaw, .wheelDisk: 5100
    case .restoreChoice, .category, .vowel, .pilotRank: 3500
    case .microx, .managers, .golf, .adventurer, .midas, .tractor: 5100
    case .titleFire, .sideTwo, .flip, .pilots, .landscape, .soundChoice, .lateReturn, .chooseA,
      .lateSpace:
      5100
    case .consoleKey, .lateStart: 2900
    case .tapeIntro, .arabela, .dupland, .logik, .arrowPattern, .gulp, .capitals: 3000
    default: 1500
    }
  }

  // Use decoded payloads so repacking or renaming an archive preserves its trial.
  private static let prompts: [String: ComputerTrial] = [
    "180d42eb7283e6f34996e31f762a2d4f70a3f8e4a5ea0a36c5759b94bdc3dc36": .jigsaw,
    "fce3a77a8f20220456bea14bc59afc8922c263cf3a1011c2f5a732865613fece": .wheelDisk,
    "e1a99400065049ef6f4b27ca30f12a0eaafe6fb2e4c6d7efd781bed715e5034c": .restoreChoice,
    "fde8364e1c9ccdbaa6aceddf0ba35915c2f01f9db6913d561088749fc1a840d3": .category,
    "5f6c8533fefcafd5ecd32bb0809077861b3c05eb5c00f04de9d33c7cf98d9bfb": .vowel,
    "8bf10e6f30b7af6f5806958978036c2ff718e6f7d9488ea1221c77f5bb56166a": .lateReturn,
    "f67eed1f95fca75493484612569255eea9614891a62f1efc787f0d047b644e85": .pilotRank,
    "3ca5821fc83d02d0403af29d6c0018c759fb154be347fb15956660e75547c9ce": .tractor,
    "25d99493fa79a4dc9e93f07d86ebafd775071fa798622780753904755b63b05f": .adventurer,
    "f34fc868dfd118814c331654e27bb8f246e4b7cc27985b0729e543b86d3c41cc": .midas,
    "dba86e8474ec58dcba1a43f1cbc1be7538ef24bee7783c8d7dc17f5fee36579f": .titleFire,
    "4c5d5081a27969b8bbc0d342ab3be015e0350ab079ae1f286a78e9855f548969": .lateReturn,
    "9ca8283d5c10b9346ca9dc86565cb95c42e2f62f1c0b9ef7dc508d9dab2465b6": .flip,
    "3150c086b66cd21397ca1a18bc959617b4b3d8bb2c0e264c92ff314f8c7690d2": .sideTwo,
    "364f056c63fde17a0cc4331f5b4be707c5583d91980d03cd197bc296709b063b": .pilots,
    "fec490cd1eb40132b818d1bf4b64e09b356eda5fdae541343322043fad22ac58": .landscape,
    "aaead466147fcab10838e323f54d316219e37a7c54cabb28867a93b2350767b6": .soundChoice,
    "e1d95d56f6f2da816e30bba0c3041430ad6c1bc027be4d81b36ee87cdb14d6a3": .lateReturn,
    "2dbea8ce1c410893348a24edcf8a3fc82c85821e933cf50c1c194c97f073dfae": .lateSpace,
    "e67e5dad63cb6b06f9f84b4253066174fbb1fbccf6e4d70824a9072a8ec7ac62": .chooseA,
    "2e3af70b2469679e0718c26642f14427e6b74ed0ffa421c70a65c7647f2810bf": .lateSpace,
    "e8ff23567b219f614a307a309e42929957facb9b9ff838cc8ff91789eace44ab": .lateStart,
    "82248df4e9fab83c370a34765aaca40953d298f2d53a2bd99da46b7e101f5a31": .lateSpace,
    "3738eb5355588089303a9f20ec31858a046f49000cea6432e3ef3a3b3b34cf79": .first,
    "1ff80d51dd45ad7fe2d98bcffa318bf6119ed282a82d3e04bfae646ce609ed98": .first,
    "d3249fc026dfafc251237a827cfc1f566698308b937f0a7c8000970f356a2ed2": .first,
    "e44cf289c94e40985ca05c5fb8724c734f28b48e6615100c414f5b2fa4b73eb9": .first,
    "9a58cccfd733084a2895f2c9f26821065ae10362f65b94e3fa0d8ff8260cdd46": .first,
    "11f345afa4ecb9adc5597a5c1930ed5086c1953c82cd8d7ae7dde8e836fa44ed": .testName,
    "dfdb96bdb271def0c32e7d0524789df069c086885664e158c65399c29b44b7ca": .instructions,
    "55c8ea05d658f7e3b695ad9f48420471f539389e6d5a4c1e8a33582248d359ba": .instructions,
    "bc71545b00f75bb68ce89703c1f1a017cdae6bd35f927d7a45e71342e56e8a81": .instructions,
    "a6567609505e739c317d19b01dca09a9cf006812e4a5bce0fcc963128ea8364a": .instructions,
    "d5291cd7083301bf8203660a5450b68517dbe1e892a0df36aad3b57587f128b8": .instructions,
    "f82a256b68a633a4c629a3dc41594cb41c5a927cdda2067e93a1e8c83374dd7c": .look,
    "16a038157282fe4acb21109907945efe0472a4574c7704d02f1606e7e238177b": .look,
    "34a38457aefbfc7a2a8958a016c69b190c444b651578eea7294daaa4701841ac": .enter,
    "11c2a795f819ae22fee1e8bd7525838841ca48f78e32ae1d91bbc573ce20d610": .enter,
    "7f52daeec0c4b9e668040fc394872116edd1ea6fde3ebbcdf4debb6670956842": .enter,
    "05cebf53e72ec361c20887ac20f0f19623eb575dcd834ba2a4668ec479bd1008": .space,
    "01805634cc135205c98fa75c9a0a8cd09abed9eeab28b29ad820e3b735a08d93": .space,
    "8e9e1c4992dd0b760d0c4054818dbac0fca252ec83e0693cb1faacae6681fa1a": .space,
    "1912618cf26a87cd0457b4d88ec95766c44730e4def720ec759b97c86c1e165f": .lateSpace,
    "3beada6a1d4725e1d95644c738bda52c6694499c43af3a9a1098e78ab2fae49d": .space,
    "20db7d04ad08bebd7b830a5ebbfbf31d9783ce605b521f88ae3a97de75c6c5f1": .space,
    "53a3783af78c1d0d001e09be8aee61b91968cd27728206107be144822b702b52": .space,
    "a2680cf0f08c3961fa0436e037cd6259514cf4f4693ec009f6e1857939e7af72": .space,
    "a6690aaf044137a3509c862b6f046fb51e08a572276f3e43db6fd09b9bf091c7": .space,
    "f58a043cf5ad3358abd7d441231fefd70598888c3759fa55e98cf939e1e16262": .space,
    "eefcb5031214cab8f41fa1f7aa18b68690f8e8639cc0170749447c679cef6cfe": .space,
    "01ea81326d0fc9dcda7d2f31a62c6ca16b903c15935c49a3201718dc240a983e": .moveChoice,
    "36f9a320ca7a0d2f7b198585bf88f5a38d4efcb489f5310e505d414db89c95c3": .chessMove,
    "7ebbaa685d8868d7732ce08851540a87f93e8d3e9e7139b7e8cef1df8140027f": .lateStart,
    "fa8703c4182cf6ab73cf311cf779186c6fdc7015f741acc02cf816fe54f66770": .speed,
    "85d068c33995c7eca880ed4e49f3b759229177209b61e01543b49f510586bcbf": .funhouse,
    "750e55ffbadcf8695a3ac7abd26a9084bfbbb41f42d9ef749bc49afa5cee7803": .crib,
    "ae7093d0ea5ad7ebb5b5197db6eb743e4d0c67623ae99de949e6e3276713e917": .fireCount,
    "156e281a23e273a4a947fcff14e027c652762063477462cab9e982bd23aedea9": .gobang,
    "1967431e84596845d023085692df2c3717b9d6a10fa048874eded036364f3024": .kinder,
    "a440108ef6923bf4d7967692fcd8a8a63f5e74f49657075076c533e876b34e5f": .island,
    "bf8b74f6c34282b9047e6270001ebf0989a2f404fd5a75772eb8437681e9fda2": .wari,
    // The KGB Kill
    "9c7e73db1c9e621dcb3d5a0aa9a7be95aac919b8946c25311aa9f42dd7a7c2c0": .out,
    // Atlas of Canada
    "487610aa1bc7cc4a47ba425b3246c98b5e76d8f1ec121b69f820e103dc3ef22c": .bay,
    // Lunar Lander Electronic Fun
    "26715cbcfd1461d694439adb2313e252382bd44240c5d1e13a4abfb0a52ecc71": .level,
    // Sumer
    "a2398e6592353adeae7bf95d3102663579873fa477601b0915c5d0dce2b1eda4": .teams,
    // Games Pack I
    "88b6c3a2fbdef2e92b20cfbb603a2c210d937cc4cefbb790cda1744a126d2ce2": .first,
    // Programa Tutor BASIC
    "daa28732d63264b52361b4eb7e8d967ac736a9af4994da32104fc19cc81ea769": .first,
    // Forest Fire! Two
    "520bc08821e300965806c986e53c2ef029991c60c1cf3fbe7252b73c07e59258": .first,
    // Morse Code Tutor
    "e6c0e120c56b688fa523598ed6b5f73e92182cde96372f091be19f6f60231c0d": .first,
    // Astrostorm
    "885eef59a2c2e4a55295b44ce9d3480093d2300e5be61d83107c3183f06ce0ba": .first,
    // Spanish Study Guide
    "d5f154184f1ff0d14eb5cf1bd82882bf31b426eb80d8397a38911de3cfca531c": .first,
    // Agent CIO
    "a359b0774c63373b1395e44650f70fd1aa9fb6f29dc0d33d0790603ea5c0ee37": .look,
    // Adventure of the Dancing Dragon
    "960dda8ad9d9741f1110b9a28ebe9f4ce077970a91056487e7a8d3d0f98eb80d": .look,
    // Overheard!
    "2571c9dc712899dcd7bf25bfaa858effa1875d2133211396f1db7f79835eaa34": .east,
    // Sargon II (1982)(Hayden Book)[k-file]
    "b69ce4816ecd14bcfee48f0759156080aaa07bcc0d1a1e3294c758a688e6caaf": .newGame,
    // Homonimos
    "524cb8ebc27976012508684dfa65c57985663fbe056626c8fb82ed79ed150fec": .yes,
    // Escape from Traam
    "4bffe186afaed8303c5dac63a24c9ed1e86f13df86c9067b5a228ef66e4cf264": .space,
    // White Barrows
    "ab91ecc343a733a4246a8d26598561b0b455862203c06b13557651ba75ec08cd": .space,
    // States and Capitals Softswap 1983
    "206ea91064a638cd0437e15309c04430a52739502824dafdd973ad9555ad59a4": .space,
    // Boyles Law
    "3ba8c5c6d30663202e770715df5ac435a595b5db0e4a3cc0c125f50c07988bd5": .space,
    // Roundup Wayne County Intermediate Schools
    "7139815528797ca033e74e61a1738c4e641e4d2fae345258974eb4ee851baf8e": .lateSpace,
    // Shavasan Meditation
    "54abdb830a0639c12a29db9948456bc5070ce8c8f2a66160a666a50ee47b1bb5": .space,
    // Biorhythms
    "3d9f8c758162118302404bd4d130125e10816297961d74e1281a741083e9eb95": .space,
    // Computer Solution
    "8ce0b0980e24b08e831562c93e84910933176e17b3ba37a69f591144688d0ba4": .space,
    // Mansbie Quest
    "c37c6869e27e5ca5cfe024d12c9c0c9c61c23c6ee09f3e54cc9191a52b3c1b23": .space,
    // Hearts 1.5 Artworx
    "dc5f024cae35e1ab01d677800b074d278115b7c00bdc2b9cb893680f237d7af0": .points,
    // Sleepwalker
    "3b71653298a890a65e014d1e447cdcb68a646ffaa9a9c10981020ce31c781b02": .enter,
    // Fluid-Kha
    "86238aea3d9b7062d42b2f49c21a9fc336dd0d5c6f41fc0fd811b296030119ed": .lateSpace,
    // Monte Carlo
    "10faebbe153b141e0a71ebac61a64b2d8eb8b59fc96c15649612cfa146def358": .easy,
    // Super Car III
    "9e5791ffaab4eaf95c6fa438d662d04e52f92a04cc987ceac8b2e23b8d23956d": .instructions,
    // Multiplying Fractions
    "a0ce4efd3bbb65147b90dd046061394fe3c5051fad3e37a55a1198f8ad05595b": .testName,
    // Ally Attack
    "843a31a6cac667a637c3b1f5b4e8babd46955a3a8ec9bda50e5ecc95073658e0": .testName,
    // Planet Lander I
    "44d93926cbb5be745130ff37c2fba147afb294a16eb647e714dd450f8c055254": .earth,
    // Guardian Master
    "82f0a3359976061863cc2f41800d5aac5c1fbfe9686a299b1a4de06f2ba14d32": .joystick,
  ]

  public var startupHint: String? {
    switch self {
    case .bomber: "At the first prompt, type A and press Return for alternate targets."
    case .cyborg: "Wait for the landscape. Press Control to fire and move with the arrows."
    case .banzai: "Move the pointer with the arrows. Press Control on START GRY, then on the board."
    case .ship: "Wait for the ship. F4 starts the game. F3 opens the Polish instructions."
    case .saturn: "Wait for the SOS title. Press F4 (Start), then use the arrows and Control."
    case .twoDrives:
      "Both drives are read-only. Press a key to continue. Swap Disk changes both sides."
    case .business: "Press F4 (Start), then enter a player count and press Return."
    case .shiftStart: "Hold Shift until the first piece appears."
    case .lightPen: "Use 400 / 800. Click the target, then click or drag in the picture."
    case .nord:
      "Wait for the room, press F4 (Start), then type a command. Use Swap Disk when prompted."
    case .replugged: "Press Control (Fire) at the title, then use the arrows."
    case .savedText: "Type a command and press Return."
    case .password: "This sequel asks for the password from the first game."
    case .secondStick: "The arrows and Control use joystick port 2 for this edition."
    case .playerCount: "Enter the number of players and press Return."
    case .savedJoystick: "Use the arrows and Control to play."
    case .castle: "Press F4 (Start), then Return after the story. Type INV for inventory."
    case .door: "Press Fire to start, then guide the marker with the arrow keys."
    case .cave: "Press F4 (Start) to fly."
    case .taxi: "Enter a Czech command and press Return."
    case .speed: "Select a speed with the joystick, then press Control to start."
    case .crib: "Use the arrows to choose a level and Control to confirm."
    case .fireCount: "Enter the number of fire sources, then press Return."
    case .gobang: "Enter a move as X,Y and press Return."
    case .funhouse: "Press Space to open the activity menu."
    case .kinder: "Choose an activity with 1–6. Press Return to come back."
    case .wari: "Press U for unlimited or L for limited. Then choose C or P."
    case .island: "Use the arrows to move and Control to jump."
    case .testBaby: "Choose a quiz with 1–5, then answer with 1–3."
    case .logik: "Wait for the prompt, choose 3–5 digits, then type your guesses."
    case .android: "Press Control (Fire) to start, then use the arrows."
    case .cube: "Type SCRAMBLE or CROSS and press Return. U+ turns the upper face."
    case .ghosts: "Move with arrows, fire with Control. Reopen after BASIC exit."
    case .rockyTable:
      "Scrolling table preview. This file shows the table without playable controls."
    case .tapeIntro:
      "Introduction only. Tap Control to turn the page. Tape continuation is unavailable."
    case .arabela: "Press Control (Fire) to advance."
    case .dupland: "Press Return to confirm the memory setup."
    case .combat: "Press 1–5 for options or 0 to start."
    case .bomb: "Press Return to start, then type the first letter of a color."
    case .hangman: "Type A or N and press Return."
    case .bulls: "Use Select for options and Start to play."
    case .jigsaw: "Choose 1 or 2 at Game Option."
    case .wheelDisk: "Press Return at the data disk prompt, then Start at player selection."
    case .arrowPattern: "Enter a name and initials. Press Return after each."
    case .gulp: "Choose A or B for the operation, difficulty and speed."
    case .capitals: "Type the state or capital and press Return."
    case .microx: "Press Start for training or Control for Fire."
    case .managers: "Use the arrows to move the pointer. Try Control to select."
    case .golf: "Type a club letter (A through D) and press Return."
    case .adventurer: "Press Start after the title."
    case .midas: "Press Space, then enter a name and press Return."
    case .restoreChoice: "Choose a new or saved character at the prompt."
    case .category: "Choose a trivia category with 1 through 6."
    case .vowel: "Enter the missing vowel first, then L for long or S for short."
    case .pilotRank: "Choose a skill level from 0 to 3."
    case .tractor: "Select a level from 1 to 5."
    case .titleFire: "Press Control (Fire) at the title to continue."
    case .sideTwo: "Use Swap Disk to insert side 2, then press Return."
    case .flip: "When asked to flip the disk, use Swap Disk and press a key."
    case .pilots: "Use the arrows to choose an entry, then press Return."
    case .landscape: "Wait for the instructions, then press Start."
    case .soundChoice: "At the sound prompt, press Y or N."
    case .lateReturn: "Wait for the menu, then press Return."
    case .chooseA: "Press A to select the first entry."
    case .lateSpace: "Wait for the opening screen, then press Space."
    case .moveChoice: "Type M to move or S to shoot, then press Return."
    case .chessMove: "Type your move using the board coordinates."
    case .consoleKey, .lateStart: "Wait for the title, then press Start."
    case .frenchRules: "Press O for instructions or N to skip."
    case .bias: "Choose A, B or C."
    case .teams: "Type the number of teams and press Return."
    case .out, .east, .look: "Type a command and press Return."
    case .bay: "Type the missing place name and press Return."
    case .level: "Choose a skill level with 1 or 2."
    case .first, .difficulty: "Type a number and press Return."
    case .newGame: "Press G to start a new game."
    case .yes: "Press S to see the rules."
    case .space, .lesson: "Press Space to continue."
    case .points: "Enter a target score and press Return."
    case .enter: "Press Return to begin."
    case .easy: "Press E for easy, M for medium or H for hard."
    case .instructions: "Press Y for instructions."
    case .testName: "Type a name and press Return."
    case .earth: "Type a planet code and press Return."
    case .joystick: "Press J for joystick or K for keyboard."
    case .twoStarts: "Press Start twice, about a second apart."
    case .verbMenu: "Press 1 to open the exercise menu."
    case .playerName: "Enter the player count, then a name."
    default: nil
    }
  }

  private var response: String {
    switch self {
    case .frenchRules: "o"
    case .bias: "a"
    case .moveChoice: "m\r"
    case .chessMove: "e2e4\r"
    case .out: "out\r"
    case .bay: "baffin\r"
    case .level: "1"
    case .teams: "2\r"
    case .first: "1\r"
    case .look: "look\r"
    case .east: "east\r"
    case .newGame: "g"
    case .yes: "s"
    case .space: " "
    case .points: "50\r"
    case .enter: "\r"
    case .easy: "e"
    case .instructions: "y"
    case .testName: "test\r"
    case .earth: "e\r"
    case .joystick: "j"
    default: ""
    }
  }

  public init(media: ComputerMedia) {
    if let trial = media.launchTrial {
      self = trial
      return
    }
    let digest = media.payloadDigest
    if let prompt = Self.prompts[digest] {
      self = prompt
      return
    }
    switch digest {
    case Self.basicBomber: self = .bomber
    case Self.klocki: self = .shiftStart
    case Self.stackPen, Self.paintPen: self = .lightPen
    case Self.duplandDigest: self = .dupland
    case Self.centipede: self = .twoStarts
    case Self.blackjack: self = .playerName
    case Self.asteroids, Self.galactica: self = .delayed
    default: self = media.kind == "cas" ? .cassette : .standard
    }
  }

  public func input(frame: Int, left: Bool) -> (buttons: UInt32, key: UInt8?) {
    let direction: UInt32 = left ? 64 : 128
    switch self {
    case .out, .bay, .level, .teams, .first, .look, .east, .newGame, .yes, .space, .points, .enter,
      .easy,
      .instructions, .testName, .earth, .joystick, .moveChoice, .chessMove, .frenchRules, .bias:
      let start = self == .out ? 1330 : 1150
      guard (start..<(start + 130)).contains(frame) else { return (0, nil) }
      let step = frame - start
      guard step % 18 < 8 else { return (0, nil) }
      return (0, response.utf8.dropFirst(step / 18).first)
    case .consoleKey, .lateStart:
      if (1300..<1316).contains(frame) || (2480..<2496).contains(frame) { return (8, nil) }
    case .nord:
      if (4800..<4830).contains(frame) || (5600..<5630).contains(frame) { return (8, nil) }
    case .replugged:
      if (1800..<1820).contains(frame) { return (1, nil) }
      if (2600..<2900).contains(frame) { return (direction, nil) }
    case .castle:
      if (600..<630).contains(frame) { return (8, nil) }
      if (1500..<1510).contains(frame) { return (0, 13) }
      if (2300..<2310).contains(frame) { return (0, 105) }
      if (2340..<2350).contains(frame) { return (0, 110) }
      if (2380..<2390).contains(frame) { return (0, 118) }
      if (2450..<2460).contains(frame) { return (0, 13) }
      if (3100..<3110).contains(frame) { return (0, left ? 115 : 122) }
      if (3200..<3210).contains(frame) { return (0, 13) }
    case .door:
      if (600..<612).contains(frame) { return (1, nil) }
      if (612..<660).contains(frame) { return (direction, nil) }
    case .funhouse, .kinder, .wari, .gobang, .taxi, .fireCount:
      if self == .wari && (1100..<1109).contains(frame) { return (0, left ? 112 : 99) }
      let command: String
      switch self {
      case .funhouse: command = " "
      case .kinder: command = left ? "1" : "2"
      case .wari: command = "u"
      case .gobang: command = left ? "8,8\r" : "9,9\r"
      case .taxi: command = "s\r"
      default: command = left ? "1\r" : "2\r"
      }
      let step = frame - (frameCount > 1500 ? 2350 : 920)
      if step >= 0 && step % 22 < 7 { return (0, command.utf8.dropFirst(step / 22).first) }
    case .speed, .cave, .crib, .island:
      if frame >= 600 && frame % 300 < 30 { return (self == .cave ? 8 : 1, nil) }
      if frame > 1800 { return (direction, nil) }
    case .cube:
      let command = left ? "scramble\r" : "cross\r"
      if frame >= 600 && (frame - 600) % 25 < 6 {
        return (0, command.utf8.dropFirst((frame - 600) / 25).first)
      }
    case .testBaby, .logik:
      let key: UInt8
      switch self {
      case .logik: key = left ? 51 : 52
      default: key = left ? 49 : 50
      }
      if frame >= 600 && frame % 300 < 10 { return (0, key) }
    case .ghosts:
      if frame >= 600 && frame % 300 < 30 { return (direction, nil) }
    case .android:
      if (600..<630).contains(frame) { return (1, nil) }
      if (800..<1320).contains(frame) { return (direction | (frame % 60 < 12 ? 1 : 0), nil) }
    case .arabela:
      if (600..<2900).contains(frame) && frame % 300 < 30 { return (1, nil) }
    case .dupland:
      if (900..<910).contains(frame) { return (0, 13) }
    case .jigsaw:
      if (2100..<2110).contains(frame) { return (0, left ? 49 : 50) }
    case .wheelDisk:
      if (2100..<2110).contains(frame) { return (0, 13) }
      if (3800..<3820).contains(frame) { return (8, nil) }
    case .arrowPattern, .capitals:
      let elapsed = frame - 650
      let answer = self == .arrowPattern ? "alex\raaa\ra\r" : "texas\r"
      if elapsed >= 0 && elapsed % 42 < 10 && elapsed / 42 < answer.utf8.count {
        return (0, Array(answer.utf8)[elapsed / 42])
      }
    case .gulp:
      if (800..<810).contains(frame) { return (0, left ? 97 : 98) }
      if (1200..<1210).contains(frame) || (1600..<1610).contains(frame) { return (0, 97) }
    case .microx, .managers:
      if self == .microx && (1200..<1220).contains(frame) { return (1, nil) }
      if (1650..<1750).contains(frame) { return (direction, nil) }
      if (2250..<2262).contains(frame) { return (0, 13) }
    case .golf:
      if (2600..<2610).contains(frame) { return (0, left ? 97 : 98) }
      if (2630..<2640).contains(frame) { return (0, 13) }
    case .adventurer, .midas, .tractor:
      if frame >= 1200 && frame % 300 < 12 {
        if self == .adventurer { return (8, nil) }
        return (0, self == .midas ? 32 : (left ? 49 : 50))
      }
    case .restoreChoice, .category, .vowel, .pilotRank:
      if (2450..<2458).contains(frame) {
        if self == .vowel { return (0, 97) }
        return (0, left ? 49 : 50)
      }
      if self == .vowel {
        if (2480..<2488).contains(frame) || (3010..<3018).contains(frame) { return (0, 13) }
        if (2980..<2988).contains(frame) { return (0, left ? 108 : 115) }
      }
    case .titleFire:
      if frame >= 600 && frame < 5000 && frame % 300 < 30 { return (1, nil) }
    case .sideTwo, .flip:
      if (3600..<3610).contains(frame) { return (0, 13) }
    case .pilots:
      if (4200..<4230).contains(frame) { return (direction, nil) }
    case .landscape:
      if frame >= 900 && frame % 600 < 20 { return (8, nil) }
    case .soundChoice, .lateReturn, .chooseA:
      if (4200..<4208).contains(frame) {
        if self == .soundChoice { return (0, left ? 121 : 110) }
        return (0, self == .chooseA ? 97 : 13)
      }
    case .lateSpace:
      if (3500..<3507).contains(frame) { return (0, 32) }
    case .combat:
      if (500..<508).contains(frame) { return (0, 49) }
      if (650..<658).contains(frame) { return (0, 48) }
    case .bomb:
      if (950..<958).contains(frame) { return (0, 13) }
      if (1150..<1158).contains(frame) { return (0, 103) }
    case .hangman:
      if (1050..<1058).contains(frame) { return (0, 110) }
      if (1080..<1088).contains(frame) { return (0, 13) }
    case .bulls:
      if (950..<964).contains(frame) { return (4, nil) }
      if (1160..<1174).contains(frame) { return (4, nil) }
    case .difficulty, .verbMenu, .lesson:
      if (1000..<1006).contains(frame) { return (0, self == .lesson ? 32 : 49) }
      if self == .difficulty && (1020..<1026).contains(frame) { return (0, 13) }
    case .playerName:
      guard (800..<960).contains(frame) else { return (0, nil) }
      let step = frame - 800
      return (0, step % 16 < 6 ? Self.entry[step / 16] : nil)
    case .delayed:
      if (500..<517).contains(frame) { return (8, nil) }
      if (790..<809).contains(frame) { return (1, nil) }
      if frame > 950 { return (direction | (frame % 30 < 8 ? 1 : 0), nil) }
    case .twoStarts:
      if (420..<430).contains(frame) || (485..<495).contains(frame) { return (8, nil) }
      if frame > 510 { return (direction | (frame % 16 < 8 ? 1 : 0), nil) }
    case .savedText, .password, .playerCount:
      if (1100..<1108).contains(frame) { return (0, self == .playerCount ? 49 : 115) }
      if self != .password && (1130..<1138).contains(frame) { return (0, 13) }
    case .tapeIntro:
      if frame >= 1600 && frame % 400 < 30 { return (1, nil) }
    case .bomber:
      if (1199..<1207).contains(frame) { return (0, 97) }
      if (1249..<1257).contains(frame) { return (0, 13) }
    case .banzai:
      let tick = frame + 1
      if (1800..<1826).contains(tick) { return (160, nil) }
      if (1826..<1862).contains(tick) { return (32, nil) }
      if (2100..<2120).contains(tick) || (2550..<2570).contains(tick) { return (1, nil) }
      if (2400..<2440).contains(tick) { return (160, nil) }
    case .ship:
      if (1699..<1729).contains(frame) { return (8, nil) }
    case .cyborg, .saturn:
      let tick = frame + 1
      if self == .saturn && (2500..<2520).contains(tick) { return (8, nil) }
      let movement = self == .saturn ? 2650..<3450 : 1100..<2600
      if movement.contains(tick) { return (direction | (tick % 32 < 16 ? 1 : 0), nil) }
    case .twoDrives:
      if (2299..<2309).contains(frame) { return (0, 13) }
      if (3099..<3109).contains(frame) { return (0, 32) }
    case .business:
      if (1399..<1419).contains(frame) { return (8, nil) }
      if (2249..<2257).contains(frame) { return (0, 50) }
      if (2279..<2287).contains(frame) { return (0, 13) }
    case .lightPen, .shiftStart: break
    case .cassette, .standard, .rockyTable, .secondStick, .savedJoystick:
      if self == .cassette && (410..<420).contains(frame) { return (0, 32) }
      if (420..<432).contains(frame) || (680..<692).contains(frame) { return (8, nil) }
      if (530..<540).contains(frame) { return (1, nil) }
      if (800..<1290).contains(frame) { return (direction | (frame % 24 < 8 ? 1 : 0), nil) }
    }
    return (0, nil)
  }
}

/// Only unwrap one complete standard C:SAVE stream. Keep other tape layouts
/// intact for the core, including boot programs and multi-file recordings.
private struct BasicTape {
  var valid = true
  private var partial = false
  private var ended = false
  private var bytes = Data()

  mutating func append(_ record: Data) {
    guard valid, !ended, record.count == 132, record.starts(with: [0x55, 0x55]),
      bytes.count < 65536
    else {
      valid = false
      return
    }
    let sum = record.prefix(131).reduce(0) { $0 + Int($1) }
    guard (sum - 1) % 255 + 1 == Int(record[131]) else {
      valid = false
      return
    }
    switch record[2] {
    case 0xfc where !partial: bytes.append(record[3..<131])
    case 0xfa where !partial && record[130] < 128:
      partial = true
      bytes.append(record[3..<(3 + Int(record[130]))])
    case 0xfe: ended = true
    default: valid = false
    }
  }

  // The first 47 complete sectors load at $23f0. The cassette loader
  // copies a VBI routine to page six before starting the BASIC program.
  func gulpMemory() throws -> Data {
    guard valid, bytes.count == 6016 else { throw ComputerMedia.Failure.invalid }
    var image = Data(count: 0x23f0)
    image.append(bytes)
    image.replaceSubrange(0x600..<0x6c2, with: bytes[0x1e5..<0x2a7])
    return image
  }

  var program: Data? {
    guard valid, ended, (14...65536).contains(bytes.count) else { return nil }
    let table = stride(from: 0, to: 14, by: 2).map { Int(bytes[$0]) + Int(bytes[$0 + 1]) * 256 }
    guard table[0] == 0, table[1] >= 256, table[2] + 1 == table[3],
      table == table.sorted(), table[6] - 256 + 14 == bytes.count
    else { return nil }
    return bytes
  }
}

/// A persistent full working copy keyed by the original ATR payload.
/// Session I/O always goes to scratch. Only verified, changed copies persist.
public struct ComputerDiskCopy {
  private let saved: URL
  public let initial: Data
  private let previous: Data?

  public init?(_ media: ComputerMedia, directory: URL) throws {
    guard media.kind == "atr", !media.inspected, media.bytes[8] == 0,
      media.bytes[15] == 0
    else { return nil }
    let file = directory.appendingPathComponent(media.payloadDigest + ".disk-copy")
    saved = file
    if FileManager.default.fileExists(atPath: file.path) {
      let data = try LocalInput.bytes(file, limit: media.bytes.count)
      guard data.count == media.bytes.count, data.prefix(16) == media.bytes.prefix(16)
      else { throw AtariDisk.Failure.overlay }
      initial = data
      previous = data
    } else {
      initial = media.bytes
      previous = nil
    }
  }

  public func persist(_ data: Data) throws {
    guard data != initial else { return }
    guard data.count == initial.count, data.prefix(16) == initial.prefix(16) else {
      throw AtariDisk.Failure.overlay
    }
    try FileManager.default.createDirectory(
      at: saved.deletingLastPathComponent(),
      withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if let previous {
      guard try LocalInput.bytes(saved, limit: initial.count) == previous else {
        throw AtariDisk.Failure.overlay
      }
      try data.write(to: saved, options: .atomic)
    } else {
      try data.write(to: saved, options: .withoutOverwriting)
    }
  }
}

/// Only these exact recordings have verified secondary program boundaries.
/// Never infer a boot program from an arbitrary multi-file tape.
private struct TapePlan {
  let records: ClosedRange<Int>
  let trial: ComputerTrial
  var usesTail: Bool { trial == .lesson }
  init?(_ data: Data) {
    switch SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() {
    case "30ea293c671a4a2e8bbcc6bfc54a846dbbece1c2d66d8fcf2bee7af25872095e":
      records = 27...85
      trial = .arrowPattern
    case "dc14cd7d7eda6ef768045ad0311950fe28fa83974b42111bf6cc0cd9ddf3a47e":
      records = 48...112
      trial = .gulp
    case "f291279a98f70ed4d0dba6c6f758ec337d232d44391923e6fbe44e21f0a7f3a2":
      records = 9...55
      trial = .capitals
    case "930433ac9724811d051bd7618a15236ed1349f8d35e5f06e5ed3bdc97975726d":
      records = 42...88
      trial = .capitals
    case "031e898dc73609c274d2d96a3bf51ea48e790f95c8d58dd53a689c33e139b169":
      records = 9...91  // Energy Czar, after its loading screen.
      trial = .bias
    case "11df8cc31a64b5bd392d10193398366837e0295bc8c91b1624b7896ece5f7117":
      records = 36...75  // Number Series, after the incomplete introduction.
      trial = .difficulty
    case "ab421ffa421f4f80ae0aa9c0143ffafdcd08a477c6c11f705f16dd5f6afbfba4":
      records = 3...61  // English Irregular Verbs.
      trial = .verbMenu
    case "df0366201d370fd58c6d11480448dd8afd81100c255c6843b02d3dbc44c54c10":
      records = 3...120  // Probability lessons, followed by character data.
      trial = .lesson
    default: return nil
    }
  }
}

/// Adapt only verified XEX editions. Never write to the archive or original executable.
struct ComputerExecutable {
  let data: Data
  let kind: String
  let trial: ComputerTrial
  var memory: Data?

  // Only these disk editions restore hard-coded OS vectors. Use the
  // pinned Altirra XL handlers in the working image. Saves use its own
  // digest, keeping the original disk and earlier overlays separate.
  static func vectorDisk(_ image: Data) throws -> Self? {
    guard image.count == 133136 || image.count == 58128 else { return nil }
    let id = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
    var disk = image
    switch id {
    case "77766322f067f56080ddad98d13a2ec0e6a8c0366da7f092c5a5a03c56579dbf":
      let exits = [
        0x2fe, 0xd37, 0x155d, 0x15e9, 0x1922, 0x19e8, 0x1eb1, 0x3297, 0x42ac, 0x42f6,
        0x4391, 0x4aaa, 0x4e42, 0x52f2, 0x530a, 0x531f, 0x6584, 0x65a3, 0x6761, 0x6773,
        0x67ad, 0x6820, 0x7662, 0x8d58, 0x8d60,
      ]
      for offset in exits + [0x2fb, 0xdde, 0xdf3, 0x333f, 0x768a, 0x81d4] {
        let exit = exits.contains(offset)
        guard disk[offset] == 0x4c, disk[offset + 1] == (exit ? 0x8a : 0xe2),
          disk[offset + 2] == (exit ? 0xc2 : 0xc0)
        else { throw ComputerMedia.Failure.invalid }
        disk[offset + 1] = exit ? 0x62 : 0x5f
        disk[offset + 2] = 0xe4
      }
      return Self(data: disk, kind: "atr", trial: .microx)
    case "98e4017ff1e9782bd90abdad9140093db717cd393443f3a26a4e64275294be3e":
      // Interrupt table for the selected AltirraOS XL revision.
      let vectors: [UInt16] = [
        0xc055, 0xc054, 0xc054, 0xc054, 0xfedb, 0xea4d, 0xea96, 0xeacf, 0xc054, 0xc054, 0xc054,
        0xc1de,
      ]
      for (index, vector) in vectors.enumerated() {
        disk[0x6247 + 2 * index] = UInt8(truncatingIfNeeded: vector)
        disk[0x6248 + 2 * index] = UInt8(vector >> 8)
      }
      disk.replaceSubrange(0x6263..<0x6267, with: [0x5f, 0xe4, 0x62, 0xe4])
      return Self(data: disk, kind: "atr", trial: .managers)
    default: return nil
    }
  }

  // Translate one Turbo BASIC listing separator and its frame delay.
  // Only the exact Golf edition reaches this converter.
  static func golf(_ image: Data) throws -> Data {
    let image = Data(image)
    guard image.count == 6827, image[475] == 0x54, image[0x10e7] == 0x4d else {
      throw ComputerMedia.Failure.invalid
    }
    // USR pops the argument count and a 16-bit tick count, then waits
    // for the low byte of the guest clock to change once per tick.
    let wait: [UInt8] = [
      0x68, 0x68, 0x68, 0xaa, 0xf0, 9, 0xa5, 0x14, 0xc5, 0x14, 0xf0, 0xfc, 0xca, 0xd0, 0xf7, 0x60,
    ]
    var line: [UInt8] = [
      78, 4, 46, 42, 0x36, 0xa2, 0x2d, 0x3f, 0x3a, 0x43, 0x3a, 0x0f, UInt8(wait.count),
    ]
    line += wait + [0x2c, 0x12]
    line += image[0x10e8..<0x10f1]
    line += [0x2c, 0x14, 46, 9, 0xa0, 0x16]
    var result = Data(image.dropLast(80))
    result.replaceSubrange(0x10e3..<0x10f6, with: line)
    result.replaceSubrange(471..<476, with: [5, 0, 6, 6, 0, 0x9b])
    for offset in stride(from: 2, to: 14, by: 2) {
      let old = Int(image[offset]) + 256 * Int(image[offset + 1])
      let adjusted = old - 80 + (offset >= 10 ? result.count - 6747 : 0)
      guard let value = UInt16(exactly: adjusted) else { throw ComputerMedia.Failure.invalid }
      result[offset] = UInt8(truncatingIfNeeded: value)
      result[offset + 1] = UInt8(value >> 8)
    }
    return result
  }

  static func resolve(_ image: Data) throws -> Self? {
    switch SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined() {
    case "08e258ec9a1223bf37ee3c2d91038c3a3f7bbddcc6966a206135bb125b5b558c":
      // Restore the idle DLI using the 400/800 AltirraOS RTI at $E766.
      var copy = image
      guard copy[13673..<13683].elementsEqual([0xa2, 0xce, 0xa0, 0xc0, 0x8e, 0, 2, 0x8c, 1, 2])
      else { throw ComputerMedia.Failure.invalid }
      copy[13674] = 0x66
      copy[13676] = 0xe7
      return Self(data: copy, kind: "xex", trial: .cyborg)
    case "c8952422ae90b4428150c4f01a65d61a801e7550d5ad9b94e2c63b9ab6a6232b":
      return try savedProgram(image, table: 248, start: 262, trial: .tapeIntro)
    case "8a1d1c05fc15659c85da5cb7e0f6ae1c6622a0abf3a7d8277c07dd5a2d298025":
      return try business(image)
    case "33898bda848a636ddcb69053d997c6b3d077c48817675919b4d24cf79c961576":
      return try savedProgram(image, table: 248, start: 262, trial: .consoleKey)
    case "79f494a9d906aa833e685d0185ff6a22a14060f1789d7f199f5867fe22c9df2e":
      return try savedProgram(image, table: 646, start: 774, trial: .lateStart)
    case "b6a8eea32a0913650b930ac719beb655686da71a7b359fde8790224538d6b538":
      return try savedProgram(image, table: 248, start: 262, trial: .password)
    case "90853e0087cf1e0299ae3ba9a1776d0599c4da0720f247e8124a22c2a5b5799e":
      return try savedProgram(image, table: 248, start: 262, trial: .secondStick)
    case "343d0f3ba9331ed820db44e2913dabc213facc8183add53fd80ed88b97c2cc54":
      return try savedProgram(image, table: 134, start: 262, trial: .playerCount)
    case "263038f230bfa0a532db2129a1af4b7625dc8e3eba1e4fb53439276d7f1d0873":
      return try savedProgram(image, table: 248, start: 262, trial: .savedText)
    case "883b5db8feeed3454fff15ce7bfcdbce1dc6f138446569bc8d3ab9fa37a44144":
      return try savedProgram(image, table: 134, start: 262, trial: .savedJoystick)
    case "1611282c1414e02d22c3bd931beecb56aced4893e914b10120c73d738b24e9e5":
      return try savedProgram(image, table: 134, start: 262, trial: .savedJoystick)
    case "10700194de4884dd7f8cc49fa7a36298bb6a46f29504b4052cbc7290370956fb":
      let pointers = [0x700, 0x800, 0x84f, 0x850, 0x9b8, 0x7a66, 0x7a6c]
      return Self(data: try basic(image, pointers), kind: "bas", trial: .taxi)
    case "239fdbc30b087f5e3ca78c371e04fe60113fdb749cd93833fe820de9499cceae": return try door(image)
    case "f9a946b5e8341e4090d571e486bc5ed97ad6fdbd6ec5823f3128b3925967bccf":
      return try castle(image)
    case "38f702caeaab1b9c86c94e89dbe625cb0c9ddfe5eaec22882e1128c7ca8e29d9":
      return try packed(image, quiz: true)
    case "135e499aac8d6ccb116bad374199d227b8ff2be8cf9a1061dfc3afebf048130f":
      return try packed(image, quiz: false)
    case "cfa430bd24203770251bfc53478f3addd09d40c50bac194c22b631534c915525":
      return Self(data: image, kind: "xex", trial: .rockyTable)
    case "2a5c2f4439b13a2db034177683b11c4fee44ccb98e422b0948e107c234ab0dcd":
      // Load the saved Forth memory directly. Use CIOV instead of an OS-internal address.
      var body = Data(image.dropFirst(0x195))
      for site in [0x354, 0x373, 0x3a5, 0x3d4, 0x1d13] {
        let offset = site - 0x195
        guard body[offset..<(offset + 3)] == Data([0x20, 0xc4, 0xe4]) else {
          throw ComputerMedia.Failure.invalid
        }
        body[offset + 1] = 0x56
      }
      let program = Data([255, 255, 0x80, 4, 0, 0x6d]) + body + Data([0xe0, 2, 0xe1, 2, 0x10, 6])
      return Self(data: program, kind: "xex", trial: .cube)
    case "85d9058db59401482370b44c8b4a62484fd414c75f6c35eb7e0bfe6c80fa571c":
      // The compiled multiply helper calls private math ROM addresses. Use FMUL.
      var program = image
      program.replaceSubrange(0x8ea..<0x8ed, with: [0x4c, 0xdb, 0xda])
      return Self(data: program, kind: "xex", trial: .ghosts)
    case "be0245f40b82055ab8c15890bb042329e97eeba3f4406e824f781951e89b2fda":
      let pointers = [0x700, 0x800, 0x87c, 0x87d, 0xa5d, 0x60f5, 0x60fb]
      return Self(data: try basic(image, pointers), kind: "bas", trial: .arabela)
    case "435b5c83894a861950f4ea6e6396e03d95ac6163b074ba4e53fcd9c16c09a22a":
      let data = try redirect(
        image, editor: [35, 64, 521, 1045, 1056, 2262, 2321],
        keyboard: [78, 2330])
      return Self(data: data, kind: "xex", trial: .combat)
    case "0f2fc33481e33789d2665abab7fd5d1edd27f70663beccd95a52ff72eb1a8341":
      let data = try redirect(image, editor: [], keyboard: [842, 1512, 1667])
      return Self(data: data, kind: "xex", trial: .bomb)
    case "3aa3e59da45feb4861fcf12a1cdab71efbb90a35e1edad94f1c5900232876801":
      let pointers = [0x700, 0x800, 0x840, 0x841, 0x939, 0x2551, 0x2557]
      return Self(data: try basic(image, pointers), kind: "bas", trial: .hangman)
    case "cc370ec7f1f3036eb8a82af15a52145b48607d13a704ad8eeed0b1c461181cb7":
      let pointers = [0x3f00, 0x4000, 0x408b, 0x408c, 0x4214, 0x6204, 0x620f]
      return Self(data: try basic(image, pointers), kind: "bas", trial: .bulls)
    default: return nil
    }
  }

  // Reproduce the original loader's two run types in a bounded buffer.
  static func unpackRuns(_ input: Data, limit: Int) throws -> Data {
    var bytes = input.makeIterator()
    var output = Data()
    while let token = bytes.next() {
      var value = token
      var count = 1
      if token == 0xb9 || token == 0xb5 {
        guard let length = bytes.next() else { throw ComputerMedia.Failure.invalid }
        count = length == 0 ? 256 : Int(length)
        value = 0
        if token == 0xb5 {
          guard let byte = bytes.next() else { throw ComputerMedia.Failure.invalid }
          value = byte
        }
      }
      guard count <= limit - output.count else { throw ComputerMedia.Failure.invalid }
      output.append(Data(repeating: value, count: count))
    }
    return output
  }

  private static func business(_ image: Data) throws -> Self {
    let packed = image.subdata(in: 0x92..<0x444a)
    let memory = try unpackRuns(packed, limit: 23868)
    guard memory.count == 23868 else { throw ComputerMedia.Failure.invalid }
    let saved = memory.subdata(in: 0x8e..<0x9c) + memory.dropFirst(60)
    let program = try savedProgram(saved, table: 0, start: 14, trial: .business)
    var bytes = program.data
    // Line 4030 restores a ROM-specific idle display interrupt. Point the
    // scratch program at Altirra XL's RTI ($C055) instead of $C0CE.
    let low = 9880..<9887
    guard bytes.count == 20207,
      bytes[low].elementsEqual([14, 0x41, 2, 6, 0, 0, 0])
    else { throw ComputerMedia.Failure.invalid }
    bytes.replaceSubrange(low, with: [14, 0x40, 0x85, 0, 0, 0, 0])
    return Self(data: bytes, kind: "bas", trial: .business)
  }

  // Targets come from the pinned Altirra XL E:PUT and K:GET handler tables.
  static func redirect(_ data: Data, editor: [Int], keyboard: [Int]) throws -> Data {
    var output = Data(data)
    for (sites, target) in [(editor, 0xfabb), (keyboard, 0xfe6c)] {
      for i in sites {
        guard i >= 0, i <= output.count - 3, output[i] == 0x20,
          output[i + 2] == 0xf6,
          target == 0xfabb ? output[i + 1] == 0xa4 : [0xe2, 0xdd].contains(output[i + 1])
        else { throw ComputerMedia.Failure.invalid }
        output[i + 1] = UInt8(truncatingIfNeeded: target)
        output[i + 2] = UInt8(target >> 8)
      }
    }
    return output
  }

  // Normalize saved BASIC pointers and omit the private OS loader. Some
  // editions store the relative pointer table before the program page.
  static func savedProgram(_ image: Data, table: Int, start: Int, trial: ComputerTrial) throws
    -> Self
  {
    guard table >= 0, start >= 14, start <= image.count, table <= start - 14 else {
      throw ComputerMedia.Failure.invalid
    }
    let words = stride(from: table, to: table + 14, by: 2).map {
      Int(image[$0]) + 256 * Int(image[$0 + 1])
    }
    let offsets = words.map { $0 - words[0] }
    guard offsets == offsets.sorted(), offsets[1] == 256, offsets[3] == offsets[2] + 1,
      offsets[6] > offsets[4], offsets[6] - 256 <= image.count - start
    else { throw ComputerMedia.Failure.invalid }
    var bytes = Data()
    for value in offsets {
      bytes.append(UInt8(truncatingIfNeeded: value))
      bytes.append(UInt8(value >> 8))
    }
    bytes.append(image[start..<(start + offsets[6] - 256)])
    return Self(data: bytes, kind: "bas", trial: trial)
  }

  // Reassemble the program area from validated load segments, including sparse
  // variable tables. Leave loader code and INIT/RUN vectors out of BASIC.
  static func basic(_ image: Data, _ pointers: [Int]) throws -> Data {
    guard pointers.count == 7, pointers == pointers.sorted(), pointers[0] >= 0,
      pointers[6] <= 65536, pointers[1] - pointers[0] == 256,
      pointers[3] - pointers[2] == 1, pointers[6] > pointers[4]
    else { throw ComputerMedia.Failure.invalid }
    var result = Data()
    for pointer in pointers {
      let offset = pointer - pointers[0]
      result.append(UInt8(truncatingIfNeeded: offset))
      result.append(UInt8(truncatingIfNeeded: offset >> 8))
    }
    let start = pointers[1]
    result.append(Data(count: pointers[6] - start))
    var i = 0
    while i < image.count {
      guard i + 2 <= image.count else { throw ComputerMedia.Failure.invalid }
      let lo = Int(image[i]) + 256 * Int(image[i + 1])
      i += 2
      if lo == 65535 { continue }
      guard i + 2 <= image.count else { throw ComputerMedia.Failure.invalid }
      let end = Int(image[i]) + 256 * Int(image[i + 1]) + 1
      i += 2
      guard end > lo, end - lo <= image.count - i else { throw ComputerMedia.Failure.invalid }
      let a = max(lo, start)
      let b = min(end, pointers[6])
      if a < b {
        result.replaceSubrange(
          (14 + a - start)..<(14 + b - start), with: image[(i + a - lo)..<(i + b - lo)])
      }
      i += end - lo
    }
    let immediate = 14 + pointers[5] - start
    guard immediate + 2 <= result.count, result[immediate] == 0,
      result[immediate + 1] == 128
    else { throw ComputerMedia.Failure.invalid }
    return result
  }
}

extension ComputerExecutable {
  // Map the original XL screen routines to IOCB 6 via the OS CIO vector.
  // Each stub sets command, zero-length character I/O, AUX and color.
  static func door(_ image: Data) throws -> Self {
    guard image.count == 1190 else { throw ComputerMedia.Failure.invalid }
    var program = image
    var code = Data()
    for (offset, command) in [(0x1dd, 11), (0x1e8, 17), (0x1f3, 7)] {
      program[offset + 1] = UInt8(code.count)
      program[offset + 2] = 0x90
      code.append(contentsOf: [
        0xa2, 0x60, 0xa9, UInt8(command), 0x8d, 0xa2, 3,
        0xa9, 0, 0x8d, 0xa8, 3, 0x8d, 0xa9, 3, 0x8d, 0xab, 3,
        0xa9, 12, 0x8d, 0xaa, 3, 0xad, 0xfb, 2, 0x4c, 0x56, 0xe4,
      ])
    }
    // Clear the graphics area using the OS screen pointer and 80 rows of 40 bytes.
    program[0x2f9] = UInt8(code.count)
    program[0x2fa] = 0x90
    code.append(contentsOf: [
      0xa5, 0x58, 0x85, 0xcb, 0xa5, 0x59, 0x85, 0xcc,
      0xa0, 0, 0xa2, 12, 0xa9, 0, 0x91, 0xcb, 0xc8, 0xd0, 0xfb,
      0xe6, 0xcc, 0xca, 0xd0, 0xf6, 0x91, 0xcb, 0xc8, 0x10, 0xfb, 0x60,
    ])
    program.append(contentsOf: [0, 0x90, UInt8(code.count - 1), 0x90])
    program.append(code)
    return Self(data: program, kind: "xex", trial: .door)
  }

  static func castle(_ image: Data) throws -> Self {
    guard image.count == 31307 else { throw ComputerMedia.Failure.invalid }
    var memory = try expand(image[0x92..<(0x9b00 - 0x20c1 + 6)], quiz: true, castle: true)
    // Leave one clock tick visible to the replacement OS during the title scroll.
    guard memory[0x630] == 1 else { throw ComputerMedia.Failure.invalid }
    memory[0x630] = 2
    // Line 100 pokes the original BASIC DATA cursor to skip the description.
    // Restore the next line explicitly and branch to 130. Keep the old line
    // length so the saved BASIC pointers and following code stay in place.
    let cursor = 0x800 + 0x8f0 - 14
    guard memory[cursor] == 0x5a, memory[cursor + 5] == 0x1f else {
      throw ComputerMedia.Failure.invalid
    }
    memory.replaceSubrange(
      cursor..<(cursor + 22),
      with: [
        0x62, 0x23, 0x88, 0x25, 0x0e, 0x40, 1, 0, 0, 0, 0, 0x14,
        0x6c, 0x0a, 0x0e, 0x41, 1, 0x30, 0, 0, 0, 0x14,
      ])
    return try saved(memory, base: 0x700, table: 0x6e0, trial: .castle)
  }

  static func android(_ image: Data) throws -> Self {
    guard image.count == 34192 else { throw ComputerMedia.Failure.invalid }
    var memory = Data(count: 0x1771)
    memory.append(image[0x196..<(0x196 + 0x9b62 - 0x1771)])
    return try saved(memory, base: 0x1771, table: 0x17b0, trial: .android)
  }

  static func packed(_ image: Data, quiz: Bool) throws -> Self {
    let start = quiz ? 0x92 : 0x106
    let end = quiz ? 0x8fc3 : 0x38f6
    guard image.count >= end else { throw ComputerMedia.Failure.invalid }
    var memory = try expand(Data(image[start..<end]), quiz: quiz)
    // Route deferred and immediate vertical blanks through the public OS vectors.
    for site in quiz ? [0x9424] : [0x306f, 0x316f, 0x326f, 0x618c] {
      guard memory[site..<(site + 3)] == Data(quiz ? [0x4c, 0x8a, 0xc2] : [0x4c, 0xe2, 0xc0]) else {
        throw ComputerMedia.Failure.invalid
      }
      memory[site + 1] = quiz ? 0x62 : 0x5f
      memory[site + 2] = 0xe4
    }
    return try saved(memory, base: 0x700, table: 0x780, trial: quiz ? .testBaby : .logik)
  }

  // Bound each loader to the original destination range.
  static func expand(_ input: Data, quiz: Bool, castle: Bool = false) throws -> Data {
    var memory = Data(count: castle ? 0x600 : 0x700)
    let limit = castle ? 0x9b00 : quiz ? 0xb900 : 0x6800
    let zeros: UInt8 = castle ? 0xeb : 0x9e
    let run: UInt8 = castle ? 0xdf : 0x96
    var cursor = input.startIndex
    func byte() throws -> UInt8 {
      guard cursor < input.endIndex else { throw ComputerMedia.Failure.invalid }
      defer { cursor += 1 }
      return input[cursor]
    }
    while cursor < input.endIndex {
      let token = try byte()
      if quiz {
        if token == zeros || token == run {
          let count = Int(try byte())
          let value: UInt8 = token == run ? try byte() : 0
          memory.append(Data(repeating: value, count: count == 0 ? 256 : count))
        } else {
          memory.append(token)
        }
      } else {
        let count = token & 127 == 0 ? 128 : Int(token & 127)
        if token >= 128 {
          memory.append(Data(repeating: try byte(), count: count))
        } else {
          for _ in 0..<count { memory.append(try byte() ^ 0x5f) }
        }
      }
      guard memory.count <= limit else { throw ComputerMedia.Failure.invalid }
    }
    guard memory.count == limit else { throw ComputerMedia.Failure.invalid }
    return memory
  }

  private static func saved(_ memory: Data, base: Int, table: Int, trial: ComputerTrial) throws
    -> Self
  {
    var program = Data()
    var last = 0
    for i in stride(from: table, to: table + 14, by: 2) {
      let raw = Int(memory[i]) + 256 * Int(memory[i + 1])
      let offset = trial == .android || trial == .castle ? raw - base : raw
      guard offset >= last, offset + base <= memory.count else {
        throw ComputerMedia.Failure.invalid
      }
      last = offset
      program.append(UInt8(truncatingIfNeeded: offset))
      program.append(UInt8(offset >> 8))
    }
    guard program.prefix(4) == Data([0, 0, 0, 1]), last > 256 else {
      throw ComputerMedia.Failure.invalid
    }
    program.append(memory[(base + 256)..<(base + last)])
    return Self(data: program, kind: "bas", trial: trial, memory: memory)
  }
}
