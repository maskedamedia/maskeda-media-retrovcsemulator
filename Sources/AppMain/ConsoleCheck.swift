import CProSystem
import EmulatorCore
import Foundation

/// In-memory 6502 diagnostics use no user files.
@MainActor
enum ConsoleCheck {
  private static func cartridge(_ system: ConsoleSystem) -> Data {
    if system == .nes {
      // NROM diagnostic. Pulse APU channel 1, poll joypad A and change the backdrop each vblank.
      var rom = Data(count: 16 + 16384 + 8192)
      rom.replaceSubrange(0..<6, with: [78, 69, 83, 26, 1, 1])
      let code: [UInt8] = [
        0x78, 0xd8, 0xa9, 1, 0x8d, 0x15, 0x40, 0xa9, 0xbf, 0x8d, 0, 0x40,
        0xa9, 0xfd, 0x8d, 2, 0x40, 0xa9, 0x08, 0x8d, 3, 0x40,
        0x2c, 2, 0x20, 0x10, 0xfb, 0xe6, 0, 0xa9, 1, 0x8d, 0x16, 0x40, 0xa9, 0, 0x8d, 0x16, 0x40,
        0xa9, 0x3f, 0x8d, 6, 0x20, 0xa9, 0, 0x8d, 6, 0x20, 0xad, 0x16, 0x40, 0x29, 1, 0x0a, 0x0a,
        0x0a,
        0x45, 0, 0x29, 0x3f, 0x8d, 7, 0x20, 0xa9, 0, 0x8d, 6, 0x20, 0x8d, 6, 0x20, 0x4c, 0x16, 0x80,
      ]
      rom.replaceSubrange(16..<(16 + code.count), with: code)
      rom.replaceSubrange((16 + 16384 - 6)..<(16 + 16384), with: [0, 128, 0, 128, 0, 128])
      return rom
    }
    var bytes = Data(count: system == .vcs ? 4096 : 32768)
    let program: [UInt8]
    if system == .vcs {
      // Drive VSYNC and WSYNC. Mix INPT4 into the background color.
      program = [
        0x78, 0xd8, 0xa2, 0xff, 0x9a, 0xa9, 2, 0x85, 0, 0x85, 2, 0x85, 2, 0x85, 2,
        0xa9, 0, 0x85, 0, 0x85, 1, 0xe6, 0x80, 0xa2, 0xff, 0xa5, 0x0c, 0x29, 0x80, 0x45, 0x80, 0x85,
        9,
        0x85, 2, 0xca, 0xd0, 0xf3, 0x4c, 5, 0xf0,
      ]
      bytes.replaceSubrange(4090..., with: [0, 240, 0, 240, 0, 240])
    } else {
      // Mix TRIG0 into GTIA COLBK and wait for ANTIC on each scan line.
      program = [
        0x78, 0xd8, 0xe6, 0x80, 0xad, 0x10, 0xc0, 0x4a, 0x6a, 0x45, 0x80, 0x8d, 0x1a, 0xc0, 0x8d,
        10, 0xd4, 0x4c, 2, 0x40,
      ]
      bytes.replaceSubrange(32765..., with: [255, 0, 64])
    }
    bytes.replaceSubrange(0..<program.count, with: program)
    return bytes
  }

  // Use only generated media. Exercise the same pause action and state
  // envelope used by the window while the host owns the frame clock.
  static func releaseCheck(_ host: Retro7800ViewController) throws {
    defer { Playback.close() }
    for system in [ConsoleSystem.vcs, .superSystem, .nes, .proSystem] {
      var image = cartridge(system)
      switch system {
      case .vcs:
        // Initialize the TIA tone once, then run the existing video loop.
        image.replaceSubrange(
          256..<271,
          with: [0xa9, 4, 0x85, 21, 0xa9, 8, 0x85, 23, 0xa9, 12, 0x85, 25, 0x4c, 0, 0xf0])
        image[4093] = 0xf1
      case .superSystem:
        image.replaceSubrange(
          256..<269, with: [0xa9, 32, 0x8d, 0, 0xe8, 0xa9, 0xaf, 0x8d, 1, 0xe8, 0x4c, 0, 0x40])
        image[32767] = 0x41
      case .proSystem:
        image = Data(repeating: 0xea, count: 16384)
        let program: [UInt8] = [
          0xa9, 4, 0x85, 21, 0xa9, 8, 0x85, 23, 0xa9, 12, 0x85, 25,
          0xad, 0x80, 2, 0x8d, 0, 0x18, 0x85, 0x20, 0x4c, 12, 0xc0,
        ]
        image.replaceSubrange(0..<program.count, with: program)
        image[16380] = 0
        image[16381] = 0xc0
      case .nes: break
      }
      let original = image
      try Playback.open(image, system: system)
      var peak = 0
      for _ in 0..<120 {
        let out = try Playback.advance()
        for sample in out.stereo { peak = max(peak, abs(Int(sample))) }
      }
      print("Diagnostic", system.rawValue, "peak", peak)
      guard peak > 0 else { throw CocoaError(.coderInvalidValue) }
      try host.checkPauseAction()
      let saved = try Playback.snapshot()
      var idle = try Playback.advance()
      for _ in 0..<5 { idle = try Playback.advance() }
      let neutral = system == .proSystem ? player_inspect().ram[0x1800] : 0
      try Playback.restore(saved)
      var active = try Playback.advance(.init(right: true, button1: true))
      for _ in 0..<5 { active = try Playback.advance(.init(right: true, button1: true)) }
      let changed =
        system == .proSystem
        ? player_inspect().ram[0x1800] != neutral : idle.video.pixels != active.video.pixels
      try Playback.restore(saved)
      var replay = try Playback.advance()
      for _ in 0..<5 { replay = try Playback.advance() }
      guard changed, replay.video.frameNumber == idle.video.frameNumber,
        replay.video.pixels == idle.video.pixels, original == image
      else { throw CocoaError(.coderInvalidValue) }
      try checkLevels(system)
      print(system.rawValue, "input, audio, pause, replay and media passed")
    }
  }

  private static func checkLevels(_ system: ConsoleSystem) throws {
    var mix = ConsoleMix()
    var picture = ConsolePicture()
    picture.palette = 1
    func measure() throws -> (Int, VideoFrame, [VideoFrame]) {
      var samples: [VideoFrame] = []
      var frame = try Playback.advance()
      var level = 0
      for index in 0..<36 {
        frame = try Playback.advance()
        if index >= 30 {
          samples.append(frame.video)
          level = max(level, frame.stereo.map { abs(Int($0)) }.max() ?? 0)
        }
      }
      return (level, frame.video, samples)
    }
    let saved = try Playback.snapshot()
    mix.gains = Array(repeating: 0, count: 6)
    Playback.configureMedia(picture, mix)
    Playback.setPalette(Data(repeating: 127, count: 768))
    let quiet = try measure()
    try Playback.restore(saved)
    Playback.configureMedia(nil, nil)
    Playback.setPalette(nil)
    let normal = try measure()
    let different = zip(quiet.2, normal.2).contains { $0.pixels != $1.pixels }
    print(
      "Live mix", system.rawValue, quiet.0, normal.0, "palette changed",
      different)
    guard quiet.0 < 25, normal.0 > 100, quiet.1.frameNumber == normal.1.frameNumber,
      different
    else { throw CocoaError(.coderInvalidValue) }
  }

  private static func checkProfiles() throws {
    let suite = "RetroVCS.check." + UUID().uuidString
    guard let store = UserDefaults(suiteName: suite) else { throw CocoaError(.fileReadUnknown) }
    defer { store.removePersistentDomain(forName: suite) }
    let clean = Preferences(defaults: store)
    for system in ConsoleSystem.allCases {
      clean.select(system)
      let o = clean.options
      guard o == Options.crisp(for: system), o.integer, o.aspect == 0,
        !o.crt, !o.smooth, o.lines == 0, o.display == nil, o.pictureEffects == nil,
        o.palette == nil, o.consolePicture == ConsolePicture(),
        o.consoleMix?.quality == (system == .nes ? 2 : 0),
        o.consoleMix?.gains == ConsoleMix().gains, o.consoleMix?.soften == false,
        o.centerAudio == true, !o.filter, o.audioEffects == nil
      else { throw CocoaError(.coderInvalidValue) }
      clean.options.apply(.television, for: system)
      clean.options.volume = 0.39
      clean.options.mute = true
      clean.options.slot = 4
      clean.options.apply(.crisp, for: system)
      guard clean.options.volume == 0.39, clean.options.mute, clean.options.slot == 4,
        !clean.options.crt, clean.options.display == nil
      else { throw CocoaError(.coderInvalidValue) }
      clean.reset()
      guard clean.options == o else { throw CocoaError(.coderInvalidValue) }
    }
    print("Crisp defaults passed")
    store.removePersistentDomain(forName: suite)
    var legacy = Options()
    legacy.volume = 0.37
    legacy.aspect = 1
    legacy.integer = true
    legacy.paddles = true
    legacy.monochrome = true
    legacy.leftB = true
    legacy.rightB = true
    legacy.bios = "test.rom"
    legacy.palette = Data(count: 768)
    legacy.region = 1
    legacy.runAhead = true
    legacy.audioEffects = AudioEffects()
    legacy.audioEffects?.studio = StudioTone()
    legacy.audioEffects?.studio?.tia = 0.5
    for category in ["controller.models", "sound.output", "savedMediaPresets"] {
      guard Set(ConsoleSystem.allCases.map { $0.settingsKey(category) }).count == 4,
        ConsoleSystem.proSystem.settingsKey(category) == category
      else { throw CocoaError(.coderInvalidValue) }
    }
    store.set(try JSONEncoder().encode(legacy), forKey: "playbackSettings.v1")
    let prefs = Preferences(defaults: store)
    let old = try JSONDecoder().decode(
      GameDetails.self,
      from: Data(
        #"{"title":"Game","year":"","publisher":"","genre":"","notes":"","collections":"","score":""}"#
          .utf8))
    guard old.record == nil,
      GameRecord.validLink("https://retrogaming.maskedamedia.com/game") != nil,
      GameRecord.validLink("https://retrogaming.maskedamedia.com@invalid.example/") == nil
    else { throw CocoaError(.coderInvalidValue) }
    for system in ConsoleSystem.allCases {
      prefs.select(system)
      prefs.options.reopen = system == .nes
      prefs.options.fullscreen = system == .vcs
    }
    for system in ConsoleSystem.allCases {
      prefs.select(system)
      guard prefs.options.reopen == (system == .nes), prefs.options.fullscreen == (system == .vcs)
      else { throw CocoaError(.coderInvalidValue) }
    }
    let game = URL(fileURLWithPath: "/ROMs/Atari/5200/Example.bin")
    for (index, system) in ConsoleSystem.allCases.enumerated() {
      prefs.select(system)
      guard prefs.options.volume == legacy.volume else { throw CocoaError(.coderInvalidValue) }
      let selected = prefs.options
      let is7800 = system == .proSystem
      guard selected.paddles == (system == .vcs ? true : nil),
        selected.monochrome == (system == .vcs ? true : nil),
        selected.leftB == (system != .superSystem && system != .nes),
        selected.rightB == selected.leftB,
        selected.region == (is7800 ? 1 : -1), selected.bios == (is7800 ? legacy.bios : ""),
        selected.palette == (is7800 ? legacy.palette : nil),
        selected.runAhead == (is7800 ? true : nil),
        selected.audioEffects?.studio?.tia == (is7800 ? 0.5 : 1)
      else { throw CocoaError(.coderInvalidValue) }
      let expected = system == .vcs ? 0 : 1
      var sharp = Options()
      sharp.applySharp(for: system)
      guard prefs.options.aspect == expected, sharp.aspect == expected, sharp.integer, !sharp.smooth
      else { throw CocoaError(.coderInvalidValue) }
      if system == .vcs {
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
        for height in [228, 274] {
          let source = CGSize(width: 160, height: height)
          for options in [prefs.options, sharp] {
            guard
              options.pictureRect(source: source, in: bounds)
                == CGRect(x: 160, y: 0, width: 960, height: 720)
            else { throw CocoaError(.coderInvalidValue) }
          }
        }
        // Explicit square pixels must still survive the next launch.
        prefs.options.aspect = 1
      }
      prefs.options.volume = Double(index + 1) / 4
      var mix = ConsoleMix()
      mix.gains[0] = Double(index) / 4
      prefs.options.consoleMix = mix
      prefs.options.slot = index + 1
      prefs.options.fullscreen = true
    }
    prefs.select(.superSystem)
    prefs.activate(game)
    prefs.useProfile(true)
    prefs.options.volume = 0.11
    prefs.select(.vcs)
    guard prefs.console == .superSystem else { throw CocoaError(.coderInvalidValue) }
    prefs.activate(nil)
    let saved = Preferences(defaults: store)
    guard saved.console == .superSystem else { throw CocoaError(.coderInvalidValue) }
    for (index, system) in ConsoleSystem.allCases.enumerated() {
      saved.select(system)
      guard saved.options.consoleMix?.gains[0] == Double(index) / 4,
        saved.options.aspect == 1, saved.options.slot == index + 1,
        saved.options.volume == Double(index + 1) / 4,
        saved.options.fullscreen
      else { throw CocoaError(.coderInvalidValue) }
    }
    saved.select(.superSystem)
    saved.activate(game)
    guard saved.customGame, saved.options.volume == 0.11 else {
      throw CocoaError(.coderInvalidValue)
    }
    saved.useProfile(false)
    guard saved.options.volume == 0.5 else { throw CocoaError(.coderInvalidValue) }
    saved.activate(nil)
    saved.reset()
    saved.select(.vcs)
    guard saved.options.volume == 0.25 else { throw CocoaError(.coderInvalidValue) }
    print("Console profiles passed")
  }

  private static func checkCovers() throws {
    let root = URL(fileURLWithPath: "/Artwork/Boxes", isDirectory: true)
    func item(_ path: String) -> Retro7800Paths.ROMItem {
      Retro7800Paths.ROMItem(path: "/ROMs/Atari/" + path, relativePath: path)
    }
    let legacy = BoxCovers(folder: root) { $0 == root ? ["centipede.png"] : [] }
    let separated = BoxCovers(folder: root) { _ in ["centipede.png"] }
    for system in ConsoleSystem.allCases {
      let game =
        system == .nes
        ? Retro7800Paths.ROMItem(
          path: "/ROMs/Nintendo/NES/Centipede.nes", relativePath: "Nintendo/NES/Centipede.nes")
        : item(system.rawValue + "/Centipede (1982).bin")
      let expected = root.appendingPathComponent(
        system.manufacturer + "/" + system.rawValue + "/centipede.png", isDirectory: false)
      guard separated.cover(for: game) == expected,
        (legacy.cover(for: game) != nil) == (system == .proSystem)
      else { throw CocoaError(.coderInvalidValue) }
    }
    let one = BoxCovers(folder: root) { $0.lastPathComponent == "5200" ? ["centipede.png"] : [] }
    guard one.cover(for: item("2600/Centipede.bin")) == nil,
      one.cover(for: item("7800/Centipede.a78")) == nil,
      one.cover(for: item("5200/Centipede.a52")) != nil,
      separated.cover(for: item("Centipede.bin")) == nil
    else { throw CocoaError(.coderInvalidValue) }
    let sample = """
      {"result":{"paging":{"page":0,"total_count":"501"},"images":[
      {"id":1,"name":"Example--USA-","categories":[{"id":315}],
      "derivatives":{"medium":{"url":"https://www.arcadeartwork.org/_data/i/galleries/Atari-5200--Boxes-/Example.jpg"}}},
      {"id":2,"name":"Example--Europe-","categories":[{"id":315}],
      "derivatives":{"medium":{"url":"https://www.arcadeartwork.org/_data/i/galleries/Atari-5200--Boxes-/Europe.png"}}},
      {"id":3,"name":"Example","categories":[{"id":315}],
      "derivatives":{"medium":{"url":"https://example.org/_data/i/galleries/Atari-5200--Boxes-/Other.jpg"}}},
      {"id":4,"name":"Example","categories":[{"id":369}],
      "derivatives":{"medium":{"url":"https://www.arcadeartwork.org/_data/i/galleries/Atari-5200--Boxes-/Bad.jpg"}}}
      ]}}
      """
    let (entries, more) = try CoverListing.parse(Data(sample.utf8), for: .superSystem, page: 0)
    guard more, entries.count == 2, entries.first?.titleKey == "example",
      CoverListing.matches(entries, query: "Example!", region: "PAL").first?.id == 2,
      CoverListing.matches(entries, query: "Example", region: "NTSC").first?.id == 1,
      CoverListing.matches(entries, query: "Missing", region: "").isEmpty,
      (try? CoverListing.parse(Data(sample.utf8), for: .proSystem, page: 0)) == nil
    else { throw CocoaError(.coderInvalidValue) }
    let pal = item("5200/Example (1982) (PAL).a52")
    let plan = CoverBatch(
      system: .superSystem,
      items: [
        item("5200/Example (1984) (NTSC).a52"), pal, pal,
        item("5200/Example (1983) (PAL).a52"), item("5200/Example.a52"),
        item("2600/Example.a26"), item("5200/Other.a52"), item("5200/Example (1985) (PAL).a52"),
      ],
      entries: entries, title: { $0.title }, eligible: { !$0.name.contains("1985") })
    guard plan.count == 3, plan.groups.count == 2, plan.groups.first?.items.count == 2,
      plan.groups.first?.entry.id == 2, plan.groups.last?.entry.id == 1,
      CoverBatch.pick([entries[0]], system: .superSystem, hints: "PAL") == nil,
      CoverBatch.pick(entries, system: .superSystem, hints: "PAL NTSC") == nil
    else { throw CocoaError(.coderInvalidValue) }
    let tree = """
      {"truncated":false,"tree":[
      {"type":"blob","sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","path":"Named_Boxarts/Example (USA).png"},
      {"type":"blob","sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","path":"Named_Boxarts/Example (NTSC).png"},
      {"type":"blob","sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","path":"Named_Boxarts/../Bad.png"},
      {"type":"blob","sha":"cccccccccccccccccccccccccccccccccccccccc","path":"Named_Snaps/Example.png"}
      ]}
      """
    let lib = try CoverListing.libretroCatalog(Data(tree.utf8), for: .superSystem)
    let other = CoverBatch(
      system: .superSystem, items: [pal], entries: lib, title: { $0.title }, fallback: true,
      eligible: { _ in true })
    guard lib.count == 2, lib[0].preview.host == "raw.githubusercontent.com",
      lib[0].preview.path.contains("/Atari_-_5200/master/Named_Boxarts/"),
      CoverBatch.pick(lib, system: .superSystem, hints: "PAL") == nil,
      other.count == 1, other.substitutions == 1,
      CoverBatch.pick(lib, system: .vcs, hints: "PAL", fallback: true) == nil,
      CoverBatch.pick(entries, system: .superSystem, hints: "", fallback: true) == nil,
      CoverBatch.pick(entries, system: .superSystem, hints: "PAL", fallback: true)?.id == 2,
      CoverListing.key("Donkey Kong Jr.") == CoverListing.key("Donkey Kong Junior"),
      CoverListing.key("The Challenge of Nexar") == CoverListing.key("Challenge of Nexar, The"),
      CoverListing.key("H.E.R.O.") == CoverListing.key("Hero"),
      CoverListing.key("2 Pak Special (Blue) - A _ B (PAL)")
        == CoverListing.key("2 Pak Special - A, B"),
      CoverListing.key("River Raid II") != CoverListing.key("River Raid")
    else { throw CocoaError(.coderInvalidValue) }
    func local(_ name: String) -> CoverListing {
      CoverListing(
        id: 1, name: name, preview: root.appendingPathComponent(name + ".png"),
        system: .nes, words: CoverListing.normalize(name))
    }
    let standard = local("Example (USA)")
    let border = local("Example (USA) (Bordered)")
    func automatic(_ list: [CoverListing]) -> URL? {
      NESCoverPack(entries: list, index: Dictionary(grouping: list, by: \.titleKey)).automatic(
        "example")
    }
    guard automatic([standard, border]) == standard.preview,
      automatic([border]) == nil, automatic([standard, local("The Example (USA)")]) == nil,
      NESCoverPack.key("AD&D") == NESCoverPack.key("Advanced D&D"),
      NESCoverPack.key("720") == NESCoverPack.key("720 Degrees"),
      NESCoverPack.key("Ninja Gaiden 2 - The Dark Sword of Chaos (U)")
        == NESCoverPack.key("Ninja Gaiden II (USA)"),
      NESCoverPack.key("Adventure Island II") != NESCoverPack.key("Adventure Island III"),
      NESCoverPack.eligible(item("Nintendo/NES/USA/Example.nes")),
      NESCoverPack.eligible(item("Nintendo/NES/World/Example (JU).nes")),
      !NESCoverPack.eligible(item("Nintendo/NES/Hacks/Example (U).nes")),
      !NESCoverPack.eligible(item("Nintendo/NES/USA/Example (Prototype).nes")),
      !NESCoverPack.eligible(item("Nintendo/NES/USA/Example (J).nes")),
      !NESCoverPack.eligible(item("2600/Example (U).a26"))
    else { throw CocoaError(.coderInvalidValue) }
    print("Console artwork passed")
  }

  private static func checkMedia() throws {
    guard Playback.regionPalette(pal: true) != Playback.regionPalette(pal: false) else {
      throw CocoaError(.coderInvalidValue)
    }
    for system in ConsoleSystem.allCases {
      for preset in ConsolePreset.allCases {
        var o = Options()
        o.volume = 0.37
        o.apply(preset, for: system)
        let copy = try JSONDecoder().decode(Options.self, from: JSONEncoder().encode(o))
        guard copy.valid, copy == o, copy.scoped(to: system) == o, copy.volume == 0.37
        else { throw CocoaError(.coderInvalidValue) }
      }
    }
    var invalid = Options()
    invalid.consoleMix = ConsoleMix()
    invalid.consoleMix?.gains = [1]
    guard !invalid.valid else { throw CocoaError(.coderInvalidValue) }

    // The diagnostic cartridge plays only pulse 1. Check the actual samples after
    // the filter settles, including a live change back to the unmodified mix.
    try Playback.open(cartridge(.nes), system: .nes)
    defer { Playback.close() }
    func peak() throws -> Int {
      var peak = 0
      for i in 0..<24 {
        let frame = try Playback.advance()
        if i > 18 { peak = max(peak, frame.stereo.map { abs(Int($0)) }.max() ?? 0) }
      }
      return peak
    }
    for quality in 0...2 {
      var mix = ConsoleMix()
      mix.quality = quality
      mix.gains[0] = 0
      Playback.configureMedia(nil, mix)
      let silent = try peak()
      mix.gains[0] = 1
      Playback.configureMedia(nil, mix)
      let active = try peak()
      print("Pulse check quality=\(quality) muted=\(silent) active=\(active)")
      guard silent < 20, active > 100 else { throw CocoaError(.coderInvalidValue) }
    }
    print("Console media passed")
  }

  static func run() throws {
    try checkCovers()
    try checkProfiles()
    var input = Options()
    var usb = PadProfile()
    usb.usbFirst = 16
    usb.usbStart = 0
    input.padProfiles = [usb, PadProfile()]
    let data = try JSONEncoder().encode(input)
    let decoded = try JSONDecoder().decode(Options.self, from: data)
    guard decoded.valid, decoded.padProfiles?.first == usb else {
      throw CocoaError(.coderInvalidValue)
    }
    usb.usbFirst = 17
    input.padProfiles = [usb, PadProfile()]
    guard !input.valid else { throw CocoaError(.coderInvalidValue) }
    try checkMedia()
    // A raw 32 KiB cartridge can resemble an Atari BASIC file.
    var raw = cartridge(.superSystem)
    raw.replaceSubrange(0..<4, with: [0, 0, 32, 0])
    try Playback.open(raw, system: .superSystem)
    Playback.close()
    defer { Playback.close() }
    var prior = Data()
    var ids = Set<String>()
    for system in [ConsoleSystem.vcs, .superSystem, .vcs, .superSystem, .nes] {
      let image = cartridge(system)
      let paddles = ids.count == 2 && system == .vcs
      try Playback.open(image, system: system, paddles: paddles)
      ids.insert(Playback.gameID)
      if !prior.isEmpty {
        do {
          try Playback.restore(prior)
          throw CocoaError(.coderInvalidValue)
        } catch Playback.StateError.invalid {}
      }
      var last = try Playback.advance()
      var changes = 0
      var samples = 0
      for index in 0..<180 {
        Playback.keypad = index / 10 < 12 ? index / 10 : -1
        Playback.stick(0, x: 0.5, y: -0.5, deadZone: 0.1)
        let next = try Playback.advance(
          .init(right: index < 20, button1: index < 40, button2: index < 60))
        if next.video.pixels != last.video.pixels { changes += 1 }
        samples += next.stereo.count / 2
        last = next
      }
      prior = try Playback.snapshot()
      let expected = try Playback.advance()
      Playback.resetModule()
      _ = try Playback.advance()
      try Playback.restore(prior)
      let restored = try Playback.advance()
      print(
        "System \(system.rawValue) changes=\(changes) samples=\(samples) state=\(prior.count) replay=\(restored.video.pixels == expected.video.pixels)"
      )
      guard changes > 5, samples > 0, expected.video.frameNumber == restored.video.frameNumber,
        expected.video.pixels == restored.video.pixels
      else {
        throw CocoaError(.coderInvalidValue)
      }
      if !paddles {
        for _ in 0..<4 { _ = try Playback.advance() }
        let idle = try Playback.advance()
        try Playback.restore(prior)
        for _ in 0..<5 { _ = try Playback.advance(.init(button1: true)) }
        let firing = try Playback.advance(.init(button1: true))
        guard firing.video.pixels != idle.video.pixels else { throw CocoaError(.coderInvalidValue) }
        print("Fire input passed")
      }
      var other = image
      other[512] = 1
      try Playback.open(other, system: system)
      do {
        try Playback.restore(prior)
        throw CocoaError(.coderInvalidValue)
      } catch Playback.StateError.invalid {}
    }
    var batteryROM = cartridge(.nes)
    batteryROM[6] = 2
    try Playback.open(batteryROM, system: .nes)
    guard var bytes = Playback.battery(), !bytes.isEmpty else {
      throw CocoaError(.coderInvalidValue)
    }
    bytes[0] = 17
    try Playback.restoreBattery(bytes)
    guard Playback.battery() == bytes else { throw CocoaError(.coderInvalidValue) }
    print("NES battery passed")
    var loop = Data(repeating: 0xea, count: 16384)
    loop.replaceSubrange(0..<3, with: [0x4c, 0, 0xc0])
    loop[16380] = 0
    loop[16381] = 0xc0
    for region in [0, 1] {
      try Playback.open(loop, system: .proSystem, region: region)
      let frame = try Playback.advance()
      guard frame.fps == (region == 0 ? 60 : 50) else { throw CocoaError(.coderInvalidValue) }
      print("7800 timing passed", frame.fps)
    }
    guard ids.count == 3 else { throw CocoaError(.coderInvalidValue) }
  }
}
