import CProSystem
import CryptoKit
import Foundation

public struct ConsolePicture: Codable, Equatable, Sendable {
  public var palette = 0, artifact = 0
  public var phosphor = false, extraSprites = false
  public init() {}

  public func scoped(_ system: ConsoleSystem) -> Self {
    var p = Self()
    if system != .proSystem
      && (0...(system == .nes ? 3 : (system == .vcs ? 4 : 2))).contains(palette)
    {
      p.palette = palette
    }
    if system == .vcs { p.phosphor = phosphor }
    if system == .nes { p.extraSprites = extraSprites }
    if system == .superSystem && (0...4).contains(artifact) { p.artifact = artifact }
    return p
  }
}

public struct ConsoleMix: Codable, Equatable, Sendable {
  public var gains = Array(repeating: 1.0, count: 6)
  public var quality = 0
  public var soften = false
  public init() {}
  public var valid: Bool {
    gains.count == 6 && gains.allSatisfy { (0...1).contains($0) } && (0...2).contains(quality)
  }

  public func scoped(_ system: ConsoleSystem) -> Self {
    guard valid else { return Self() }
    var copy = self
    if system != .nes { copy.quality = 0 }
    if system != .superSystem { copy.soften = false }
    let count = system == .nes ? 5 : (system == .vcs ? 2 : (system == .proSystem ? 6 : 4))
    for i in count..<6 { copy.gains[i] = 1 }
    return copy
  }
}

/// The upstream core owns one machine and reuses its output buffers on each run.
@MainActor
public enum Playback {
  public struct Frame {
    public let video: VideoFrame
    public let stereo: [Int16]
    public let fps: Double
    public let sampleRate: Double
  }

  public enum Failure: LocalizedError {
    case invalidImage, noFrame, unsupportedConsole, wrongFolder
    public var errorDescription: String? {
      switch self {
      case .unsupportedConsole:
        "This build lacks the required console core. Open the Phase 2 app bundle."
      case .wrongFolder: "Move this cartridge to the ROMs folder matching its console."
      case .invalidImage:
        "Check the console, cartridge size and file format."
      case .noFrame: "The cartridge did not produce a video frame."
      }
    }
  }

  private static var number: UInt64 = 0

  nonisolated static func prepare(_ data: Data) throws -> Data {
    var image = data
    let header = image.dropFirst().starts(with: "ATARI7800".utf8)
    if !header {
      guard !image.starts(with: "ProSystem".utf8), image.count.isMultiple(of: 4096) else {
        throw Failure.invalidImage
      }
      image = Data(count: 128) + data
      image.replaceSubrange(1..<10, with: "ATARI7800".utf8)
      image[51] = UInt8(truncatingIfNeeded: data.count >> 8)
      image[50] = UInt8(truncatingIfNeeded: data.count >> 16)
      image[54] = data.count > 49152 ? 2 : 0
    }
    guard image.count >= 128 else { throw Failure.invalidImage }
    let size = image[49...52].reduce(0) { $0 * 256 + Int($1) }
    guard [4096, 8192, 16384, 32768, 49152, 65536, 131072, 147456].contains(size),
      [128, 136].contains(image.count - size), image[57] <= 1
    else { throw Failure.invalidImage }
    // Older dumps use other high-byte values. Let the digest database
    // override a size-based default, never select a bank outside the ROM.
    if image[53] != 0 {
      if !(image[53] == 1 && size == 65536 || image[53] == 2 && size == 131072) {
        image[53] = 0
        image[54] = size > 49152 ? 2 : 0
      }
    }
    if size < 65536 { image[54] &= 0xe1 }
    if size > 65536 && image[53] == 0 { image[54] |= 2 }
    // Nine-bank CC2 dumps can put the fixed low bank last. Only rotate
    // when the final vector is blank and bank seven has a high reset address.
    if size == 147456, image[54] & 0x0a == 0x0a {
      let end = 128 + size
      let fixed = end - 16384
      if image[end - 4] == 0, image[end - 3] == 0, image[fixed - 3] >= 0xc0 {
        return image.prefix(128) + image[fixed..<end] + image[128..<fixed]
      }
    }
    return image.prefix(128 + size)
  }

  public enum StateError: LocalizedError {
    case invalid, unavailable, bios
    public var errorDescription: String? {
      switch self {
      case .invalid: "This save is damaged or belongs to a different game or region."
      case .unavailable: "No cartridge is running."
      case .bios: "Choose a 4, 8, 12 or 16 KB BIOS file, or turn off BIOS boot."
      }
    }
  }

  public private(set) static var notice: CartridgeNotice?
  public private(set) static var header = Data()
  public private(set) static var gameID = ""
  private static var signature = Data()

  public private(set) static var system = ConsoleSystem.proSystem
  public static var monochrome = false
  public static var keypad = -1
  private static var axes = [(Int16(0), Int16(0)), (Int16(0), Int16(0))]

  public static func stick(_ port: Int, x: Float, y: Float, deadZone: Float) {
    func axis(_ value: Float) -> Int16 {
      let zone = min(0.95, max(0, deadZone))
      let travel = min(1, max(0, (abs(value) - zone) / (1 - zone)))
      return Int16(travel * (value < 0 ? -32767 : 32767))
    }
    if axes.indices.contains(port) { axes[port] = (axis(x), axis(-y)) }
  }

  public static func resetModule() { console_reset() }

  public static func open(
    _ url: URL, region: Int = -1, bios: String = "",
    choice: ConsoleSystem? = nil, paddles: Bool = false
  ) throws {
    let (data, detected) = try CartridgeFile.cartridge(url)
    try open(
      data, system: detected ?? choice ?? .proSystem, region: region, bios: bios, paddles: paddles)
  }

  public static func open(
    _ data: Data, system selected: ConsoleSystem,
    region: Int = -1, bios: String = "", paddles: Bool = false,
    picture: ConsolePicture? = nil, mix: ConsoleMix? = nil
  ) throws {
    configure(selected, picture, mix)
    if selected != .proSystem {
      try selected.validate(data)
      let vcs = selected == .vcs
      let name = selected == .nes ? "fceumm" : vcs ? "stella" : "a5200"
      guard let library = Bundle.main.privateFrameworksURL?.appendingPathComponent(name + ".dylib"),
        Bundle.main.bundleURL.pathExtension == "app",
        FileManager.default.fileExists(atPath: library.path)
      else { throw Failure.unsupportedConsole }
      close()
      guard
        data.withUnsafeBytes({
          console_open(
            library.path, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, vcs, paddles,
            selected == .nes)
        })
      else { throw Failure.invalidImage }
      system = selected
      gameID = SHA256.hash(data: Data(selected.rawValue.utf8) + data).map {
        String(format: "%02x", $0)
      }.joined()
      let revision =
        selected == .nes ? "fceumm-341f2697" : vcs ? "stella-b813fa07" : "a5200-40c6f2f1"
      signature = Data("RVCS-\(revision)-\(gameID)-".utf8)
      number = 0
      return
    }
    let image = try prepare(data)
    if !bios.isEmpty {
      let attrs = try FileManager.default.attributesOfItem(atPath: bios)
      guard let size = attrs[.size] as? Int, [4096, 8192, 12288, 16384].contains(size)
      else { throw StateError.bios }
    }
    if system != .proSystem { close() }
    guard image.withUnsafeBytes({ player_open($0.baseAddress, $0.count, Int32(region), bios) })
    else {
      throw Failure.invalidImage
    }
    header = Data(image.prefix(128))
    notice = CartridgeNotice.identify(image)
    gameID = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
    signature = Data("R7800-v2-\(gameID)-\(region)-".utf8)
    number = 0
  }

  public static var canPredict: Bool {
    system == .proSystem && player_can_predict() && notice == nil
  }
  private static var checkpoint = Data()

  /// The predicted picture may be displayed, but only committed frames feed saves and audio.
  public static func predict(
    _ first: RuntimeInputState, second: RuntimeInputState,
    leftB: Bool, rightB: Bool
  ) throws -> VideoFrame? {
    guard canPredict else { return nil }
    let size = player_state_size()
    if checkpoint.count != size { checkpoint = Data(count: size) }
    guard checkpoint.withUnsafeMutableBytes({ player_save($0.baseAddress, size) }) else {
      return nil
    }
    let original = number
    let picture = try? advance(first, second: second, leftB: leftB, rightB: rightB).video
    guard checkpoint.withUnsafeBytes({ player_restore($0.baseAddress, size) }) else {
      throw StateError.invalid
    }
    number = original
    return picture
  }

  private static func configure(
    _ selected: ConsoleSystem, _ picture: ConsolePicture?, _ mix: ConsoleMix?
  ) {
    let p = (picture ?? ConsolePicture()).scoped(selected)
    let m = (mix ?? ConsoleMix()).scoped(selected)
    let levels = m.gains.map { UInt16(($0 * 256).rounded()) }
    console_media(
      UInt32(p.palette), UInt32(p.artifact), UInt32(m.quality),
      p.phosphor, p.extraSprites, m.soften, levels)
  }

  public static func configureMedia(_ picture: ConsolePicture?, _ mix: ConsoleMix?) {
    configure(system, picture, mix)
  }

  public static func regionPalette(pal: Bool) -> Data {
    Data(bytes: player_region_colors(pal), count: 768)
  }

  public static func setPalette(_ rgb: Data?) {
    guard system == .proSystem else { return }
    guard let rgb, rgb.count == 768 else {
      player_palette(nil, 0)
      return
    }
    rgb.withUnsafeBytes { player_palette($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
  }

  public static func setLevels(_ tone: StudioTone?) {
    guard system == .proSystem else { return }
    player_levels(Float(tone?.tia ?? 1), Float(tone?.pokey ?? 1))
  }

  public static func close() {
    console_close()
    player_close()
    system = .proSystem
    keypad = -1
    axes = [(0, 0), (0, 0)]
    header = Data()
    notice = nil
    gameID = ""
    signature = Data()
  }

  public static func battery() -> Data? {
    var size = 0
    guard system == .nes, let bytes = console_battery(&size) else { return nil }
    return Data(bytes: bytes, count: size)
  }

  public static func restoreBattery(_ data: Data) throws {
    var size = 0
    guard system == .nes, let bytes = console_battery(&size), data.count == size
    else { throw StateError.invalid }
    data.copyBytes(to: bytes, count: size)
  }

  public static func snapshot() throws -> Data {
    let count = system == .proSystem ? player_state_size() : console_size()
    guard count > 0, count <= 1_048_320 else { throw StateError.unavailable }
    var payload = Data(count: count)
    guard
      payload.withUnsafeMutableBytes({
        system == .proSystem
          ? player_save($0.baseAddress, count) : console_save($0.baseAddress, count)
      })
    else { throw StateError.unavailable }
    var result = signature + withUnsafeBytes(of: number.littleEndian) { Data($0) } + payload
    result.append(contentsOf: SHA256.hash(data: result))
    return result
  }

  public static func restore(_ file: Data) throws {
    var expected = signature
    let legacy = system == .proSystem && file.starts(with: "R7800-v1-".utf8)
    let count =
      legacy ? player_legacy_size() : (system == .proSystem ? player_state_size() : console_size())
    guard count > 0, !expected.isEmpty else { throw StateError.unavailable }
    if legacy { expected.replaceSubrange(0..<9, with: "R7800-v1-".utf8) }
    let offset = expected.count
    guard file.count == offset + 8 + count + 32, file.starts(with: expected),
      file.suffix(32).elementsEqual(SHA256.hash(data: file.dropLast(32))),
      file.withUnsafeBytes({
        let bytes = $0.baseAddress?.advanced(by: offset + 8)
        return system == .proSystem ? player_restore(bytes, count) : console_restore(bytes, count)
      })
    else { throw StateError.invalid }
    number = UInt64(
      littleEndian: file.withUnsafeBytes {
        $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
      })
  }

  private static func buttons(_ input: RuntimeInputState) -> UInt16 {
    // libretro joypad IDs 0...9. Atari reset starts play, start means pause.
    let keys = [
      input.button1, false, input.start2, input.pause, input.up, input.down,
      input.left, input.right, input.button2, input.start1,
    ]
    var mask: UInt16 = 0
    for i in keys.indices where keys[i] { mask |= 1 << i }
    if system != .proSystem {
      mask &= 0xf0
      if input.start1 { mask |= 8 }
      if input.start2 || input.pause { mask |= 4 }
      if input.button1 { mask |= system == .vcs ? 1 : 256 }
      if input.button2 { mask |= system == .vcs ? 256 : 1 }
    }
    return mask
  }

  public static func advance(
    _ input: RuntimeInputState = .init(), second: RuntimeInputState = .init(),
    leftB: Bool = false, rightB: Bool = false
  ) throws -> Frame {
    let mask = buttons(input) | (leftB ? 1024 : 0) | (rightB ? 2048 : 0)
    let out: PlayerOutput
    if system == .proSystem {
      out = player_run(mask, buttons(second))
    } else {
      let switches: UInt16 =
        system == .vcs
        ? (leftB ? 4096 : 1024) | (rightB ? 8192 : 2048) | (monochrome ? 32768 : 16384) : 0
      out = console_run(
        buttons(input) | switches, buttons(second), axes[0].0, axes[0].1,
        axes[1].0, axes[1].1, system == .superSystem ? Int32(clamping: keypad) : -1)
    }
    guard let pixels = out.pixels, out.width > 0, out.height > 0 else { throw Failure.noFrame }
    number += 1
    let video = VideoFrame(
      width: Int(out.width), height: Int(out.height),
      pixels: Array(UnsafeBufferPointer(start: pixels, count: Int(out.width * out.height * 4))),
      frameNumber: number)
    return Frame(
      video: video,
      stereo: Array(UnsafeBufferPointer(start: out.stereo, count: out.samples * 2)),
      fps: out.fps, sampleRate: out.rate)
  }
}
