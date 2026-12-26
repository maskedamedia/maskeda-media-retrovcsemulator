import AppKit
import EmulatorCore

@MainActor
enum LibraryAcceptance {
  private static func settings(_ system: ConsoleSystem, _ index: Int) -> Options {
    var value = Options.crisp(for: system)
    value.volume = 0.2 + Double(index) / 10
    value.consoleMix?.gains[0] = value.volume
    value.consolePicture?.palette = 1
    value.display = DisplayEffects(enabled: true, detail: value.volume)
    switch system {
    case .proSystem: value.palette = Playback.regionPalette(pal: true)
    case .superSystem:
      value.consolePicture?.artifact = 2
      value.consoleMix?.soften = true
    case .nes:
      value.consolePicture?.extraSprites = true
      value.consoleMix?.quality = 1
    case .vcs: value.consolePicture?.phosphor = true
    }
    value.keys[4] = 18 + index
    value.padProfiles = [PadProfile(fire1: index + 2, usbFirst: index + 1), PadProfile()]
    return value.scoped(to: system)
  }

  private static func fixture(_ color: UInt8) throws -> Data {
    guard
      let image = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 16,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { throw CocoaError(.coderInvalidValue) }
    guard let pixels = image.bitmapData else { throw CocoaError(.coderInvalidValue) }
    for y in 0..<16 {
      for x in 0..<12 {
        let offset = y * image.bytesPerRow + x * 4
        pixels[offset] = color
        pixels[offset + 1] = 20
        pixels[offset + 2] = 50
        pixels[offset + 3] = 255
      }
    }
    guard let bytes = image.representation(using: .png, properties: [:]) else {
      throw CocoaError(.coderInvalidValue)
    }
    return bytes
  }

  static func check(_ id: UUID, phase: String) throws {
    let suite = "RetroVCS.accept." + id.uuidString
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(suite)
    let writing = phase == "write"
    guard let defaults = UserDefaults(suiteName: suite) else {
      throw CocoaError(.coderInvalidValue)
    }
    if writing { try fm.createDirectory(at: root, withIntermediateDirectories: false) }
    defer {
      if writing {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
      }
    }
    let library = Catalog(defaults: defaults, artworkFolder: root)
    let prefs = Preferences(defaults: defaults)
    let model = "Diagnostic pad"
    var remove: [Retro7800Paths.ROMItem] = []
    for (i, console) in ConsoleSystem.allCases.enumerated() {
      let file = "Probe." + ["a26", "a52", "a78", "nes"][i]
      let url = root.appendingPathComponent(file)
      let source = root.appendingPathComponent(file + ".png")
      let item = Retro7800Paths.ROMItem(path: url.path, relativePath: file)
      let expected = settings(console, i)
      let pad = PadProfile.settings(expected, 0)
      let bindings = ModelBindings(console: console, defaults: defaults)
      let data = Data([UInt8(i)])
      if writing {
        try data.write(to: url)
        let original = try fixture(255)
        let edit = try fixture(UInt8(30 + i * 40))
        try edit.write(to: source)
        let entry = CoverListing(
          id: i + 1, name: item.title, preview: source, system: console,
          words: CoverListing.normalize(item.title))
        guard try library.assign(original, entry: entry, to: item),
          try !library.assign(original, entry: entry, to: item)
        else { throw CocoaError(.fileWriteUnknown) }
        library.toggleCover(item)
        guard library.coverURL(item) == nil else { throw CocoaError(.fileReadUnknown) }
        try library.importCover(item.path, from: source)
        library.entries[item.path] = GameDetails(title: console.rawValue)
        prefs.select(console)
        prefs.options = expected
        bindings.set(pad, model: model)
        remove.append(item)
      } else {
        guard let saved = defaults.data(forKey: "playbackSettings.v2." + console.rawValue),
          try JSONDecoder().decode(Options.self, from: saved) == expected,
          bindings.profile(model: model) == pad, bindings.profile(model: nil) == nil,
          bindings.profile(model: "Other") == nil, bindings.profile(model: model) == pad,
          library.title(item) == console.rawValue, try Data(contentsOf: url) == data,
          try Data(contentsOf: source) == fixture(UInt8(30 + i * 40))
        else { throw CocoaError(.coderInvalidValue) }
        prefs.select(console)
        let value = prefs.options
        guard value == expected, value.keyboard.input(held: [18 + i], port: 0).button1,
          !value.keyboard.input(held: [6], port: 0).button1, PadProfile.settings(value, 0) == pad,
          PadProfile.settings(value, 1) == PadProfile()
        else { throw CocoaError(.coderInvalidValue) }
        if phase == "assigned" {
          guard let cover = library.coverURL(item),
            let decoded = NSBitmapImageRep(data: try Data(contentsOf: cover)),
            let reference = NSBitmapImageRep(data: try Data(contentsOf: source)),
            let sample = decoded.colorAt(x: 0, y: 0), let target = reference.colorAt(x: 0, y: 0),
            abs(sample.redComponent - target.redComponent) < 0.025
          else { throw CocoaError(.fileReadCorruptFile) }
        } else if library.coverURL(item) != nil {
          throw CocoaError(.fileWriteUnknown)
        }
        print(
          console.rawValue, phase, "relaunch, settings, model lookup, keyboard and artwork passed")
      }
    }
    if writing {
      guard let executable = Bundle.main.executableURL, defaults.synchronize() else {
        throw CocoaError(.fileWriteUnknown)
      }
      for stage in ["assigned", "removed"] {
        if stage == "removed" {
          for item in remove { try library.removeImportedCover(item) }
          guard
            try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Previous Covers").path)
              .count == 8,
            defaults.synchronize()
          else { throw CocoaError(.fileWriteUnknown) }
        }
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--verify-library", id.uuidString, stage]
        try child.run()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else { throw CocoaError(.coderInvalidValue) }
      }
    }
  }
}
