import EmulatorCore
import SwiftUI
import UniformTypeIdentifiers

enum ConsolePreset: String, CaseIterable {
  case crisp = "Crisp Default"
  case original = "Original Hardware"
  case enhanced = "Enhanced"
  case pixels = "Pixel Perfect"
  case television = "Classic CRT"
  case modern = "Modern Display"
  case headphones = "Headphones"
}

extension Options {
  static func crisp(for system: ConsoleSystem) -> Self {
    var result = Options()
    result.apply(.crisp, for: system)
    return result
  }

  mutating func apply(_ preset: ConsolePreset, for system: ConsoleSystem) {
    if preset == .crisp {
      // Keep transport, input, master volume and startup settings intact.
      applySharp(for: system)
      aspect = 0
      palette = nil
      consolePicture = ConsolePicture()
      filter = false
      centerAudio = true
      audioEffects = nil
      var mix = ConsoleMix()
      if system == .nes { mix.quality = 2 }
      consoleMix = mix
      return
    }
    var sound = ConsoleMix()
    var tone = StudioTone()
    var effects = AudioEffects()
    if preset != .headphones {
      applySharp(for: system)
      palette = nil
      var video = ConsolePicture()
      var screen = DisplayEffects()
      var picture = PictureEffects()
      if preset != .pixels {
        aspect = 0
        integer = false
      }
      switch preset {
      case .television:
        crt = true
        lines = system == .vcs ? 0.15 : 0.23
        screen.enabled = true
        screen.curve = 0.12
        screen.glow = 0.16
        screen.composite = system == .superSystem ? 0.08 : 0.24
        video.phosphor = system == .vcs
        video.artifact = system == .superSystem ? 1 : 0
        video.palette = system == .nes ? 2 : 0
      case .enhanced, .modern:
        video.phosphor = system == .vcs
        video.palette = system == .superSystem ? 2 : (system == .nes ? 3 : 0)
        screen.enabled = true
        screen.detail = system == .proSystem ? 0.4 : 0.2
        if preset == .modern {
          picture.scale = system == .vcs ? 3 : 2
          screen.crop = system == .nes ? 0.025 : 0
          video.extraSprites = system == .nes
        }
      default: break
      }
      consolePicture = video
      if screen.enabled { display = screen }
      if picture.scale > 1 { pictureEffects = picture }
    }
    filter = preset == .television
    centerAudio = preset != .original
    if preset != .original && preset != .pixels {
      switch system {
      case .vcs: effects.treble = -2
      case .superSystem: sound.soften = true
      case .proSystem: tone.tia = 0.9
      case .nes: sound.quality = preset == .modern ? 2 : 1
      }
    }
    if preset == .headphones {
      tone.crossfeed = 0.45
      tone.ceiling = 0.9
      tone.compression = 0.2
    }
    if preset == .television { effects.television = 0.3 }
    effects.studio = tone
    audioEffects = effects
    consoleMix = sound
  }
}

struct ConsoleControls: View {
  @ObservedObject var preferences = Preferences.shared
  let sound: Bool
  private var console: ConsoleSystem { preferences.console }
  private var video: Binding<ConsolePicture> {
    Binding(
      get: { preferences.options.consolePicture ?? ConsolePicture() },
      set: { preferences.options.consolePicture = $0.scoped(console) })
  }
  private var mix: Binding<ConsoleMix> {
    Binding(
      get: { (preferences.options.consoleMix ?? ConsoleMix()).scoped(console) },
      set: { preferences.options.consoleMix = $0.scoped(console) })
  }
  private var names: [String] {
    switch console {
    case .vcs: return ["TIA 1", "TIA 2"]
    case .nes: return ["Pulse 1", "Pulse 2", "Triangle", "Noise", "DMC / speech"]
    case .proSystem: return ["POKEY 1", "POKEY 2", "POKEY 3", "POKEY 4", "TIA 1", "TIA 2"]
    case .superSystem: return ["POKEY 1", "POKEY 2", "POKEY 3", "POKEY 4"]
    }
  }
  private var palettes: [String] {
    switch console {
    case .vcs: return ["Automatic", "Z26", "JOSHO", "NTSC", "PAL"]
    case .superSystem: return ["NTSC", "Warm", "Vivid"]
    case .nes: return ["Default", "RGB", "NTSC Hardware", "Wavebeam"]
    case .proSystem: return []
    }
  }
  var body: some View {
    Section(console.displayName) {
      HStack {
        presetButton(.crisp).buttonStyle(.borderedProminent)
        Text("Full 4:3 picture, sharp pixels and all channels at full level.")
          .font(.caption).foregroundStyle(.secondary)
      }
      if sound { mixer } else { picture }
    }
    Section("Picture and Sound Presets") {
      Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
        GridRow {
          presetButton(.original)
          presetButton(.pixels)
          presetButton(.enhanced)
        }
        GridRow {
          presetButton(.television)
          presetButton(.modern)
          presetButton(.headphones)
        }
      }
      Text(
        "Presets replace picture and sound for this profile. Headphones changes sound only. Volume and mute stay as set."
      )
      .font(.caption)
    }
  }
  private func presetButton(_ preset: ConsolePreset) -> some View {
    Button(preset.rawValue) {
      var options = preferences.options
      options.apply(preset, for: console)
      preferences.options = options
    }
  }
  @ViewBuilder private var picture: some View {
    if !palettes.isEmpty {
      Picker("Palette", selection: video.palette) {
        ForEach(palettes.indices, id: \.self) { i in Text(palettes[i]).tag(i) }
      }
    }
    switch console {
    case .vcs:
      Toggle("Phosphor blending", isOn: video.phosphor)
      Text(
        "NTSC and PAL change colors only. Phosphor blending reduces flicker and can leave trails."
      ).font(.caption)
    case .superSystem:
      Picker("Artifact colors", selection: video.artifact) {
        Text("Off").tag(0)
        Text("Blue / brown 1").tag(1)
        Text("Blue / brown 2").tag(2)
        Text("GTIA").tag(3)
        Text("CTIA").tag(4)
      }
    case .nes:
      Toggle("Remove eight-sprite limit", isOn: video.extraSprites)
      Text(
        "Off preserves the original sprite limit. Turning it on can reduce flicker or reveal hidden sprites."
      ).font(
        .caption)
    case .proSystem:
      Text("Enhanced adds detail to the MARIA picture. Modern Display also smooths edges at 2×.")
        .font(.caption)
    }
  }
  @ViewBuilder private var mixer: some View {
    if console == .nes {
      Picker("Audio synthesis", selection: mix.quality) {
        Text("Standard").tag(0)
        Text("High").tag(1)
        Text("Very High").tag(2)
      }
    }
    if console == .superSystem { Toggle("POKEY low-pass filter", isOn: mix.soften) }
    if console == .proSystem {
      Text(
        "POKEY controls apply to cartridges with POKEY audio. Chip levels below adjust the combined channels."
      ).font(.caption)
    }
    ForEach(names.indices, id: \.self) { i in
      LabeledContent(names[i]) {
        SettingsSlider(value: mix.gains[i], range: 0...1, step: 0.01).frame(width: 150)
        Text(mix.wrappedValue.gains[i], format: .percent.precision(.fractionLength(0)))
          .monospacedDigit().frame(width: 48)
      }
    }
    Button("Reset Channel Levels") { mix.wrappedValue.gains = ConsoleMix().gains }
    Text("Channel changes apply during play. Recent audio keeps the recorded mix.").font(.caption)
  }
}

struct StudioControls: View {
  @Binding var effects: AudioEffects
  let console: ConsoleSystem
  @State private var selected = 0
  private var studio: Binding<StudioTone> {
    Binding(get: { effects.studio ?? StudioTone() }, set: { effects.studio = $0 })
  }
  private func value<T>(_ key: WritableKeyPath<PeakBand, T>) -> Binding<T> {
    Binding(
      get: { studio.wrappedValue.bands[selected][keyPath: key] },
      set: { studio.wrappedValue.bands[selected][keyPath: key] = $0 })
  }
  private func adjust(
    _ name: String, _ amount: Binding<Double>, _ range: ClosedRange<Double> = 0...1,
    _ step: Double = 0.01, _ suffix: String = "%"
  ) -> some View {
    LabeledContent(name) {
      SettingsSlider(value: amount, range: range, step: step).frame(width: 135)
      Text(
        String(
          format: suffix == "%" ? "%.0f" : "%.1f", amount.wrappedValue * (suffix == "%" ? 100 : 1))
          + suffix
      ).monospacedDigit().frame(width: 76)
    }
  }
  var body: some View {
    Section("Parametric EQ") {
      if studio.wrappedValue.bands.count == 5 {
        Picker("Band", selection: $selected) {
          ForEach(0..<5, id: \.self) { i in Text(String(i + 1)).tag(i) }
        }.pickerStyle(.segmented)
        adjust("Frequency", value(\.hz), 30...12000, 10, " Hz")
        adjust("Gain", value(\.gain), -12...12, 0.5, " dB")
        adjust("Q", value(\.q), 0.3...8, 0.1, "")
      }
      Button("Flatten Five Bands") { studio.bands.wrappedValue = StudioTone().bands }
    }
    Section("Dynamics and Headphones") {
      Toggle(
        "Automatic level",
        isOn: Binding(
          get: { studio.wrappedValue.automaticLevel == true },
          set: { studio.wrappedValue.automaticLevel = $0 }))
      HStack {
        Button("Headphones") {
          var t = StudioTone()
          t.crossfeed = 0.45
          t.ceiling = 0.9
          studio.wrappedValue = t
        }
        Button("Small Speakers") {
          var t = StudioTone()
          t.bands[0].gain = -4
          t.bands[2].gain = 2
          t.compression = 0.35
          studio.wrappedValue = t
        }
        Button("Night") {
          var t = StudioTone()
          t.compression = 0.7
          t.ceiling = 0.48
          t.automaticLevel = true
          studio.wrappedValue = t
        }
      }
      adjust("Compression", studio.compression)
      adjust("Peak ceiling", studio.ceiling, 0.25...1)
      adjust("Warmth", studio.drive)
      adjust("Crossfeed", studio.crossfeed)
    }
    if console == .proSystem {
      Section("Cartridge Mix") {
        adjust("TIA", studio.tia)
        adjust("POKEY", studio.pokey)
        Text(
          "Chip levels affect new gameplay. Audition uses the chip mix captured during play. BupChip games keep the original mix."
        ).font(.caption)
      }
    }
  }
}

/// Presets intentionally exclude the BIOS, folders, keyboard and startup flags.
struct MediaPreset: Codable {
  var consolePicture: ConsolePicture?
  var consoleMix: ConsoleMix?
  var audio: AudioEffects?
  var tone: Bool?
  var filter: Bool
  var picture: PictureEffects?
  var display: DisplayEffects?
  var palette: Data?
  var smooth, crt, integer: Bool
  var aspect: Int
  var lines: Double
  init(_ o: Options) {
    consolePicture = o.consolePicture
    consoleMix = o.consoleMix
    audio = o.audioEffects
    tone = o.centerAudio
    filter = o.filter
    picture = o.pictureEffects
    display = o.display
    palette = o.palette
    smooth = o.smooth
    crt = o.crt
    integer = o.integer
    aspect = o.aspect
    lines = o.lines
  }
  @MainActor func apply(sound: Bool) {
    var o = Preferences.shared.options
    if sound {
      o.consoleMix = consoleMix
      o.audioEffects = audio
      o.centerAudio = tone
      o.filter = filter
    } else {
      o.consolePicture = consolePicture
      o.pictureEffects = picture
      o.display = display
      o.palette = palette
      o.smooth = smooth
      o.crt = crt
      o.integer = integer
      o.aspect = aspect
      o.lines = lines
    }
    Preferences.shared.options = o.scoped(to: Preferences.shared.console)
  }
}

struct Presets: View {
  let sound: Bool
  @State private var name = ""
  @AppStorage private var data: Data

  init(sound: Bool, console: ConsoleSystem) {
    self.sound = sound
    _data = AppStorage(wrappedValue: Data(), console.settingsKey("savedMediaPresets"))
  }
  private var saved: [String: MediaPreset] {
    (try? JSONDecoder().decode([String: MediaPreset].self, from: data)) ?? [:]
  }
  private var prefix: String { sound ? "Audio / " : "Video / " }
  private var names: [String] { saved.keys.filter { $0.hasPrefix(prefix) }.sorted() }
  private func change(_ key: String, _ preset: MediaPreset?) {
    var next = saved
    next[key] = preset
    if let encoded = try? JSONEncoder().encode(next) { data = encoded }
  }
  var body: some View {
    Section(sound ? "Audio Presets" : "Video Presets") {
      HStack {
        TextField("New preset name", text: $name)
        Button("Save") {
          change(prefix + name, MediaPreset(Preferences.shared.options))
          name = ""
        }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saved[prefix + name] != nil)
      }
      if !names.isEmpty {
        HStack {
          Menu("Apply") {
            ForEach(names, id: \.self) { key in
              Button(String(key.dropFirst(prefix.count))) { saved[key]?.apply(sound: sound) }
            }
          }
          Menu("Remove") {
            ForEach(names, id: \.self) { key in
              Button(String(key.dropFirst(prefix.count)), role: .destructive) { change(key, nil) }
            }
          }
        }
      }
    }
  }
}

struct ConfigurationTransfer: View {
  @ObservedObject private var prefs = Preferences.shared
  @AppStorage("library.appearance") private var theme = 0
  var body: some View {
    Section("Appearance and Settings") {
      Picker("Appearance", selection: $theme) {
        Text("System").tag(0)
        Text("Light").tag(1)
        Text("Dark").tag(2)
      }.onChange(of: theme) { applyAppearance() }
      HStack {
        Button("Export Settings…") {
          let panel = NSSavePanel()
          panel.allowedContentTypes = [.json]
          panel.nameFieldStringValue = "RetroVCS-Emulator-\(prefs.console.rawValue)-settings.json"
          if panel.runModal() == .OK, let url = panel.url {
            do {
              var options = prefs.options
              options.bios = ""
              options.exportedConsole = prefs.console.rawValue
              try JSONEncoder().encode(options).write(to: url, options: .atomic)
            } catch { NSAlert(error: error).runModal() }
          }
        }
        Button("Import Settings…") {
          let panel = NSOpenPanel()
          panel.allowedContentTypes = [.json]
          if panel.runModal() == .OK, let url = panel.url {
            do {
              let handle = try FileHandle(forReadingFrom: url)
              defer { try? handle.close() }
              let data = try handle.read(upToCount: 65537) ?? Data()
              guard data.count <= 65536 else { throw CocoaError(.fileReadCorruptFile) }
              var next = try JSONDecoder().decode(Options.self, from: data)
              guard next.valid else { throw CocoaError(.fileReadCorruptFile) }
              if let system = next.exportedConsole, system != prefs.console.rawValue {
                let alert = NSAlert()
                alert.messageText = "These settings belong to another console."
                alert.informativeText = "Switch to the matching system before importing."
                alert.runModal()
                return
              }
              let confirm = NSAlert()
              confirm.messageText = "Replace \(prefs.console.displayName) playback settings?"
              confirm.informativeText =
                "The current profile will change. Folders and BIOS stay the same."
              confirm.addButton(withTitle: "Import")
              confirm.addButton(withTitle: "Cancel")
              if confirm.runModal() == .alertFirstButtonReturn {
                next.bios = prefs.options.bios
                next.fullscreen = prefs.options.fullscreen
                next.reopen = prefs.options.reopen
                prefs.options = next.scoped(to: prefs.console)
              }
            } catch { NSAlert(error: error).runModal() }
          }
        }
      }
    }
  }
}

extension Options {
  var valid: Bool {
    if let consoleMix, !consoleMix.valid { return false }
    if let v = consolePicture, !(0...4).contains(v.palette) || !(0...4).contains(v.artifact) {
      return false
    }
    guard keys.count == Options().keys.count, Set(keys).count == keys.count,
      keys.allSatisfy({ code in Options.choices.contains { $0.0 == code } }),
      [0.25, 0.5, 0.75, 1, 2, 4, 8].contains(speed), (-1...1).contains(region),
      (1...9).contains(slot),
      [1, 2, 4].contains(latency), (0...2).contains(aspect), (0...1).contains(volume),
      (0...0.8).contains(deadZone),
      (0...0.8).contains(lines)
    else { return false }
    if let fx = pictureEffects {
      guard (1...4).contains(fx.scale), (-0.3...0.3).contains(fx.brightness),
        (0...2).contains(fx.saturation), (0...2).contains(fx.contrast)
      else { return false }
    }
    if let palette, palette.count != 768 { return false }
    if let f = display {
      guard
        (0...0.1).contains(f.crop ?? 0), (0...1).contains(f.detail ?? 0),
        [f.curve, f.mask, f.glow, f.persistence, f.composite, f.grid].allSatisfy({
          (0...1).contains($0)
        }), [f.red, f.green, f.blue].allSatisfy({ (0...1.5).contains($0) })
      else { return false }
    }
    if let pads = padProfiles {
      guard pads.count == 2,
        pads.allSatisfy({
          $0.usbValid && (0..<8).contains($0.fire1) && (0..<8).contains($0.fire2)
            && (0...0.8).contains($0.deadZone ?? 0) && [0, 5, 10, 15].contains($0.turbo)
        })
      else { return false }
    }
    if let a = audioEffects {
      guard [a.width, a.television].allSatisfy({ (0...1).contains($0) }),
        [a.bass, a.mids, a.treble].allSatisfy({ (-9...9).contains($0) })
      else { return false }
      if let t = a.studio {
        guard t.bands.count == 5,
          t.bands.allSatisfy({
            (30...12000).contains($0.hz) && (-12...12).contains($0.gain) && (0.3...8).contains($0.q)
          }),
          [t.tia, t.pokey, t.crossfeed, t.drive, t.compression].allSatisfy({ (0...1).contains($0) }
          ), (0.25...1).contains(t.ceiling)
        else { return false }
      }
    }
    return true
  }
}

@MainActor func applyAppearance() {
  let theme = UserDefaults.standard.integer(forKey: "library.appearance")
  NSApp.appearance =
    theme == 1 ? NSAppearance(named: .aqua) : theme == 2 ? NSAppearance(named: .darkAqua) : nil
}
