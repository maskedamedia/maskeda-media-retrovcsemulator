import EmulatorCore
import GameController
import SwiftUI

/// Snap values in the binding so macOS draws a continuous track without tick marks.
struct SettingsSlider: View {
  @Binding var value: Double
  let range: ClosedRange<Double>
  let step: Double

  func snap(_ proposed: Double) -> Double {
    let index = ((proposed - range.lowerBound) / step).rounded()
    return min(range.upperBound, max(range.lowerBound, range.lowerBound + index * step))
  }

  private func move(_ direction: Double) {
    value = snap(value + direction * step)
  }

  var body: some View {
    Slider(
      value: Binding(
        get: { value },
        set: { proposed in
          let next = snap(proposed)
          if next != value { value = next }
        }), in: range
    )
    .onKeyPress(.leftArrow) {
      move(-1)
      return .handled
    }
    .onKeyPress(.rightArrow) {
      move(1)
      return .handled
    }
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: move(1)
      case .decrement: move(-1)
      @unknown default: break
      }
    }
  }
}

extension ConsoleSystem {
  // Existing presets and controller mappings came from the original 7800 app.
  func settingsKey(_ name: String) -> String {
    self == .proSystem ? name : name + "." + rawValue
  }
}

struct Options: Codable, Equatable {
  var exportedConsole: String?

  func scoped(to system: ConsoleSystem) -> Options {
    var copy = self
    copy.exportedConsole = nil
    copy.consolePicture = consolePicture?.scoped(system)
    copy.consoleMix = consoleMix?.scoped(system)
    if system != .vcs {
      copy.paddles = nil
      copy.monochrome = nil
    }
    if system != .proSystem {
      copy.bios = ""
      copy.region = -1
      copy.palette = nil
      copy.runAhead = nil
      copy.audioEffects?.studio?.tia = 1
      copy.audioEffects?.studio?.pokey = 1
    }
    if system == .superSystem || system == .nes {
      copy.leftB = false
      copy.rightB = false
    }
    return copy
  }

  var reopen = false, fullscreen = false, integer = false, smooth = false, crt = false
  var aspect = 0, lines = 0.0
  var volume = 0.75, mute = false, filter = false, latency = 2
  var centerAudio: Bool?
  var consolePicture: ConsolePicture?
  var consoleMix: ConsoleMix?
  var audioEffects: AudioEffects?
  var display: DisplayEffects?
  var palette: Data?
  var runAhead: Bool?
  var recovery: Bool?
  var pictureEffects: PictureEffects?
  var padProfiles: [PadProfile]?
  var paddles: Bool?, monochrome: Bool?
  var region = -1, speed = 1.0, leftB = false, rightB = false, bios = ""
  var autoSave = false, resume = false, slot = 1
  var counter = false, debug = false, deadZone = 0.35, swapPads = false
  var keys = KeyboardMapping.defaults
  mutating func applySharp(for console: ConsoleSystem) {
    consolePicture?.phosphor = false
    display = nil
    pictureEffects = nil
    aspect = console == .vcs ? 0 : 1
    integer = true
    smooth = false
    crt = false
    lines = 0
  }

  var keyboard: KeyboardMapping { KeyboardMapping(keys: keys) }
  static let actions = [
    "Up", "Down", "Left", "Right", "Fire 1", "Fire 2", "Reset", "Select", "Pause",
  ]
  static let choices: [(Int, String)] = [
    (126, "↑"), (125, "↓"), (123, "←"), (124, "→"), (36, "Return"), (49, "Space"), (48, "Tab"),
    (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"),
    (38, "J"),
    (40, "K"), (37, "L"), (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"), (15, "R"),
    (1, "S"),
    (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"), (16, "Y"), (6, "Z"),
    (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"),
    (25, "9"), (29, "0"),
  ]

}

@MainActor
final class Preferences: ObservableObject {
  static let shared = Preferences()
  private static let legacyKey = "playbackSettings.v1"
  private let defaults: UserDefaults
  @Published private(set) var console: ConsoleSystem
  var consoleChanged: (() -> Void)?
  private static func key(_ console: ConsoleSystem) -> String {
    "playbackSettings.v2." + console.rawValue
  }
  private static func read(_ defaults: UserDefaults, _ system: ConsoleSystem) -> Options {
    var result = Options.crisp(for: system)
    for key in [key(system), legacyKey] {
      if let data = defaults.data(forKey: key),
        let saved = try? JSONDecoder().decode(Options.self, from: data), saved.valid
      {
        result = saved
        // Older builds saved one aspect ratio for all systems. Stella's
        // 160 samples per line were intended for a wider TV picture.
        if key == legacyKey, system == .vcs, result.aspect == 1 { result.aspect = 0 }
        break
      }
    }
    result.reopen =
      defaults.object(forKey: "startup.reopen." + system.rawValue) as? Bool ?? defaults.object(
        forKey: "startup.reopen") as? Bool ?? result.reopen
    result.fullscreen =
      defaults.object(forKey: "startup.fullscreen." + system.rawValue) as? Bool ?? defaults.object(
        forKey: "startup.fullscreen") as? Bool ?? result.fullscreen
    return result.scoped(to: system)
  }
  @Published private(set) var activeGame: String?
  @Published private(set) var customGame = false
  @Published var rewindEnabled = UserDefaults.standard.object(forKey: "rewind") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(rewindEnabled, forKey: "rewind")
      changed?()
    }
  }
  private var global = Options()
  private var profileKey: String? { activeGame.map { "gameProfile.v1." + $0 } }
  private var switching = false
  @Published var options: Options {
    didSet {
      guard !switching else { return }
      if customGame, let key = profileKey {
        if let data = try? JSONEncoder().encode(options) {
          defaults.set(data, forKey: key)
        }
        global.reopen = options.reopen
        global.fullscreen = options.fullscreen
      } else {
        global = options
      }
      if let data = try? JSONEncoder().encode(global) {
        defaults.set(data, forKey: Self.key(console))
        defaults.set(global.reopen, forKey: "startup.reopen." + console.rawValue)
        defaults.set(global.fullscreen, forKey: "startup.fullscreen." + console.rawValue)
      }
      changed?()
    }
  }
  var changed: (() -> Void)?
  var historyCleared: (() -> Void)?
  var foldersChanged: (() -> Void)?
  @Published var recent = UserDefaults.standard.stringArray(forKey: "recentGames") ?? [] {
    didSet { UserDefaults.standard.set(recent, forKey: "recentGames") }
  }
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    let system =
      ConsoleSystem(rawValue: defaults.string(forKey: "library.system") ?? "") ?? .proSystem
    console = system
    options = Self.read(defaults, system)
    global = options
  }

  func select(_ system: ConsoleSystem) {
    guard activeGame == nil, system != console else { return }
    switching = true
    console = system
    defaults.set(system.rawValue, forKey: "library.system")
    global = Self.read(defaults, system)
    options = global
    switching = false
    changed?()
    consoleChanged?()
  }
  func activate(_ url: URL?) {
    if activeGame == nil { global = options }
    switching = true
    activeGame = url?.standardizedFileURL.path
    customGame = false
    options = global
    if let key = profileKey, let data = defaults.data(forKey: key),
      var saved = try? JSONDecoder().decode(Options.self, from: data),
      saved.valid
    {
      saved.reopen = global.reopen
      saved.fullscreen = global.fullscreen
      options = saved.scoped(to: console)
      customGame = true
    }
    switching = false
    changed?()
  }

  func useProfile(_ enabled: Bool) {
    guard let key = profileKey else { return }
    customGame = enabled
    if enabled {
      if let data = try? JSONEncoder().encode(options) {
        defaults.set(data, forKey: key)
      }
    } else {
      defaults.removeObject(forKey: key)
      options = global
    }
  }

  func remember(_ url: URL) {
    recent = [url.path] + recent.filter { $0 != url.path }.prefix(9)
  }
  func folder(_ key: String, path: String?) {
    UserDefaults.standard.set(path, forKey: key)
    Retro7800Paths.ensureDefaultDirectoriesExist()
    objectWillChange.send()
    foldersChanged?()
  }
  func reset() {
    var fresh = Options.crisp(for: console)
    fresh.reopen = options.reopen
    fresh.fullscreen = options.fullscreen
    options = fresh
  }
}

@MainActor
final class SettingsWindow: NSWindow {
  override func cancelOperation(_ sender: Any?) { performClose(sender) }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown && event.keyCode == 53 && attachedSheet == nil {
      performClose(nil)
      return
    }
    super.sendEvent(event)
  }
}

struct PreferencesView: View {
  let done: () -> Void
  @AppStorage("automaticUpdates") private var automaticUpdates = false
  @ObservedObject var preferences = Preferences.shared
  @State private var section = 0
  @ObservedObject private var usb = USBJoysticks.shared
  @State private var player = 0
  @State private var confirming = false
  private let sections = [
    "General", "Video", "Audio", "Controllers", "Emulation", "Save States", "Advanced",
  ]
  private let symbols = [
    "gearshape", "display", "speaker.wave.2", "gamecontroller", "cpu", "square.and.arrow.down",
    "wrench.and.screwdriver",
  ]
  private var o: Options { preferences.options }

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
          Text("RetroVCS Emulator").font(.headline)
        }.padding(.bottom, 14)
        ForEach(sections.indices, id: \.self) { i in
          Button {
            section = i
          } label: {
            HStack {
              Image(systemName: symbols[i]).frame(width: 21).foregroundStyle(
                section == i ? Color.white : Color.accentColor)
              Text(sections[i])
              Spacer()
            }.padding(8).background(
              section == i ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7)
            )
            .foregroundStyle(section == i ? Color.white : Color.primary).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
        Spacer()
        Button("Restore Defaults...") { confirming = true }
          .alert("Restore defaults for this profile?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Restore Defaults") { preferences.reset() }
          } message: {
            Text(
              "Only the current game or console profile will reset. Shared settings stay as they are."
            )
          }
      }.padding(16).frame(width: 178).background(.bar)
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 9) {
          HStack {
            Text(sections[section]).font(.title2.bold())
            Spacer()
            if preferences.activeGame != nil {
              Label("Playing " + preferences.console.displayName, systemImage: "lock.fill").font(
                .caption)
            }
          }
          ConsoleStrip(counts: nil, current: preferences.console) { system in
            if let system { preferences.select(system) }
          }.frame(height: 60).disabled(preferences.activeGame != nil)
            .accessibilityElement(children: .contain).accessibilityLabel("Settings system")
        }.padding(.horizontal, 16).padding(.top, 14)
        Form { controls }.formStyle(.grouped).id(String(section) + preferences.console.rawValue)
        Divider()
        HStack {
          Text(
            preferences.customGame
              ? "Changes save for this game."
              : preferences.console.displayName + " settings save automatically."
          ).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Done", action: done).keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent).controlSize(.large)
        }.padding(.horizontal, 20).padding(.vertical, 12)
      }
    }.frame(width: 680, height: 540).tint(preferences.console.accent)
  }

  private func folder(_ title: String, _ key: String, _ url: URL) -> some View {
    Section(title) {
      Text(url.path).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
      HStack {
        Button("Choose Folder...") {
          let panel = NSOpenPanel()
          panel.canChooseFiles = false
          panel.canChooseDirectories = true
          panel.canCreateDirectories = true
          panel.directoryURL = url
          if panel.runModal() == .OK, let path = panel.url?.path {
            preferences.folder(key, path: path)
          }
        }
        Button("Show in Finder") { NSWorkspace.shared.open(url) }
      }
    }
  }

  private func slider(_ title: String, value: Binding<Double>, max: Double = 1) -> some View {
    LabeledContent(title) {
      SettingsSlider(value: value, range: 0...max, step: 0.01).frame(width: 170)
      Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        .frame(width: 48)
    }
  }

  private var audio: Binding<AudioEffects> {
    Binding(
      get: { preferences.options.audioEffects ?? AudioEffects() },
      set: { preferences.options.audioEffects = $0 })
  }

  private var picture: Binding<PictureEffects> {
    Binding(
      get: { preferences.options.pictureEffects ?? PictureEffects() },
      set: { preferences.options.pictureEffects = $0 })
  }

  private func band(_ title: String, _ value: Binding<Double>) -> some View {
    LabeledContent(title) {
      SettingsSlider(value: value, range: -9...9, step: 1).frame(width: 150)
      Text(String(format: "%+.0f dB", value.wrappedValue)).monospacedDigit().frame(width: 68)
    }
  }

  @ViewBuilder private var soundControls: some View {
    if preferences.activeGame != nil {
      Section {
        Toggle(
          "Use separate settings for this game",
          isOn: Binding(
            get: { preferences.customGame }, set: preferences.useProfile))
        Text("Turning this off removes the entire game profile, including video and controls.")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    StudioControls(effects: audio, console: preferences.console)
    Section("Equalizer") {
      band("Bass", audio.bass)
      band("Midrange", audio.mids)
      band("Treble", audio.treble)
    }
    Section("Effects") {
      slider("Stereo width", value: audio.width)
      slider("TV speaker", value: audio.television)
      Text(
        "Width adds space to mono sound. TV speaker narrows the frequency range and adds mild distortion."
      )
      .font(.caption).foregroundStyle(.secondary)
      Button("Reset EQ and Effects") { audio.wrappedValue = AudioEffects() }
    }
    Section("WAV Recording") {
      Text(
        "Choose Game > Start WAV Recording at normal speed. The file includes effects and ignores speaker volume and mute."
      )
      .font(.caption).foregroundStyle(.secondary)
    }
  }

  @ViewBuilder private var pictureControls: some View {
    Section("Pixel Art") {
      Picker("Edge smoothing", selection: picture.scale) {
        Text("Off").tag(1)
        Text("2×").tag(2)
        Text("3×").tag(3)
        Text("4×").tag(4)
      }.pickerStyle(.segmented)
      Text(
        "Rounds diagonal edges using nearby game colors. Turn off Smooth pixels for crisp edges."
      )
      .font(.caption).foregroundStyle(.secondary)
    }
    Section("Color") {
      LabeledContent("Brightness") {
        SettingsSlider(value: picture.brightness, range: -0.3...0.3, step: 0.01).frame(width: 170)
        Text(picture.brightness.wrappedValue, format: .percent.precision(.fractionLength(0)))
          .monospacedDigit().frame(width: 48)
      }
      slider("Contrast", value: picture.contrast, max: 2)
      slider("Saturation", value: picture.saturation, max: 2)
      Button("Reset Color and Edges") { picture.wrappedValue = PictureEffects() }
    }
  }

  private var controllerGuide: some View {
    Section {
      DisclosureGroup("Controllers and adapters for " + preferences.console.displayName) {
        Text("Original controller").bold()
        switch preferences.console {
        case .vcs:
          Text(
            "For a one-button stick, use an Atari 2600 9-pin joystick-to-USB adapter. Original paddles need explicit paddle support and a compatible analog axis. You can use the left stick instead. Enable paddles in Emulation and reopen the game."
          )
        case .superSystem:
          Text(
            "Look for a 5200-specific 15-pin USB adapter with analog X/Y and both fire buttons. A 2600 adapter will not fit. Use the left stick on a modern pad. For the keypad, use the top-row digits, minus for star and equals for # unless remapped."
          )
        case .proSystem:
          Text(
            "Choose a 9-pin Atari 7800-to-USB adapter that reads both fire buttons independently. A 2600-only adapter can lose the second button. Test both in a two-button game."
          )
        case .nes:
          Text(
            "Use an original NES 7-pin controller-to-USB adapter. NES Classic Edition controllers use a different plug. Check the D-pad, A, B, Start and Select. Keep Return and Tab handy for Start and Select."
          )
        }
        Text("Modern gamepad").bold()
        Text(
          "Pair a Mac-compatible Bluetooth gamepad, such as a supported Xbox Wireless Controller or DualSense, or use a wired pad with a USB data cable. A 2.4 GHz pad may need its matching USB receiver. For USB-A accessories on a USB-C Mac, use a data adapter or hub."
        )
        Text("Check compatibility").bold()
        Text(
          "Standard mode uses macOS extended gamepads. For a USB joystick that shows Keyboard, try USB joystick mode and check its readings. Check the adapter’s Mac mode before buying. If it sends keystrokes, use keyboard bindings instead."
        )
        Text(
          "Check the player slots under Gamepads. Test movement and each button in a game. For two players, verify that both pads appear separately. Use Swap controller ports if the order is reversed."
        )
      }
    }
  }

  @ViewBuilder private var controls: some View {
    let settings = $preferences.options
    let folders = Retro7800Paths.savedDirectories()
    switch section {
    case 0:
      if let path = preferences.activeGame {
        Section("Current Game") {
          Toggle(
            "Use separate settings for this game",
            isOn: Binding(
              get: { preferences.customGame }, set: preferences.useProfile))
          Text(URL(fileURLWithPath: path).lastPathComponent).lineLimit(1).truncationMode(.middle)
          Text(
            "Enable before editing. Turning this off removes the game's settings. Library folders and update checks are shared across systems."
          ).font(.caption)
        }
      }
      Section("Startup for " + preferences.console.displayName) {
        Toggle("Reopen the last cartridge", isOn: settings.reopen)
        Toggle("Enter full screen on launch", isOn: settings.fullscreen)
      }
      LaunchChoices(system: preferences.console).id(preferences.console)
      folder("ROM Library for All Systems", "romDirectoryPath", folders.roms)
      ExtraFolders()
      ConfigurationTransfer()
      Section("Recent Games Across All Systems") {
        Text("\(preferences.recent.count) of 10 games in File > Open Recent")
        Button("Clear History and Play Time") {
          preferences.recent = []
          LibraryActivity.shared.clearHistory()
          preferences.historyCleared?()
          preferences.foldersChanged?()
        }
      }
    case 1:
      if preferences.activeGame != nil { Section("Live Preview") { MediaPreview() } }
      ConsoleControls(sound: false)
      Presets(sound: false, console: preferences.console)
      Section("Picture") {
        HStack {
          Button("Sharp") {
            preferences.options.applySharp(for: preferences.console)
          }
          Button("Soft CRT") {
            preferences.options.aspect = 0
            preferences.options.integer = false
            preferences.options.smooth = true
            preferences.options.crt = true
            preferences.options.lines = 0.20
          }
          Button("Arcade") {
            preferences.options.aspect = 0
            preferences.options.integer = false
            preferences.options.smooth = false
            preferences.options.crt = true
            preferences.options.lines = 0.40
          }
        }
        Picker("Aspect ratio", selection: settings.aspect) {
          Text("Classic 4:3").tag(0)
          Text("Square pixels").tag(1)
          Text("Fill window").tag(2)
        }
        Toggle("Integer scaling", isOn: settings.integer).disabled(o.aspect == 2)
        Toggle("Smooth pixels", isOn: settings.smooth)
        Text(
          preferences.console == .vcs
            ? "Sharp uses Classic 4:3 for Atari 2600 games. Square pixels make the picture look narrow."
            : "Sharp keeps every pixel square. Some window sizes leave black borders."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      pictureControls
      GPUControls()
      if preferences.console == .proSystem { PaletteEditor() }
      Section("CRT") {
        Toggle("Phosphor mask and edge shading", isOn: settings.crt)
        slider("Scanlines", value: settings.lines, max: 0.8)
      }
      Text("Use Control-Command-F to switch full screen on or off.").foregroundStyle(.secondary)
    case 2:
      if preferences.activeGame != nil {
        Section("Recent Game Audio") { MediaPreview(audio: true) }
      }
      ConsoleControls(sound: true)
      Presets(sound: true, console: preferences.console)
      Section("Output") {
        OutputPicker(console: preferences.console)
        Toggle("Mute", isOn: settings.mute)
        slider("Volume", value: settings.volume)
        Picker(
          "Sound",
          selection: Binding(
            get: { o.filter ? 2 : (o.centerAudio == false ? 0 : 1) },
            set: { mode in
              var updated = preferences.options
              updated.filter = mode == 2
              updated.centerAudio = mode != 0
              preferences.options = updated
            }
          )
        ) {
          Text("Original").tag(0)
          Text("Clear").tag(1)
          Text("Warm").tag(2)
        }.pickerStyle(.segmented)
        Text(
          "Original bypasses the tone filters. Clear removes DC offset. Warm also softens treble. EQ and effects apply to all three."
        )
        .font(.caption).foregroundStyle(.secondary)
        Picker("Audio buffer", selection: settings.latency) {
          Text("Low (1 frame)").tag(1)
          Text("Balanced (2 frames)").tag(2)
          Text("Stable (4 frames)").tag(4)
        }
      }
      Text("A larger buffer can reduce crackling. Audio plays at normal speed only.")
      soundControls
    case 3:
      controllerGuide
      Section {
        Picker("Keyboard", selection: $player) {
          Text("Player 1").tag(0)
          Text("Player 2").tag(1)
          Text("Console").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        ForEach(0..<(player == 2 ? 3 : 6), id: \.self) { i in
          let index = player * 6 + i
          Picker(
            preferences.console == .nes
              ? ["Up", "Down", "Left", "Right", "A", "B", "Start", "Select", "App Pause"][
                player == 2 ? i + 6 : i]
              : player == 2 && preferences.console == .superSystem
                ? ["Start", "Pause", "App Pause"][i] : Options.actions[player == 2 ? i + 6 : i],
            selection: Binding(
              get: { o.keys[index] },
              set: { code in
                var keys = o.keys
                if let old = keys.firstIndex(of: code) { keys[old] = keys[index] }
                keys[index] = code
                preferences.options.keys = keys
              })
          ) {
            ForEach(Options.choices, id: \.0) { item in Text(item.1).tag(item.0) }
          }
        }
        if player == 0 && o.keyboard.action(49) == 4 && o.keys[4] != 49 {
          Text("Space also fires Player 1's first button.").font(.caption)
        }
        if player == 2 && preferences.console != .superSystem && preferences.console != .nes {
          Text("Reset starts some games and restarts others. Command-R always sends Reset.").font(
            .caption)
        }
        Text("Choosing a key already in use swaps the two bindings. Esc always opens the library.")
          .font(.caption)
      }
      Section {
        Toggle(
          "USB joystick mode (experimental)",
          isOn: Binding(get: { usb.enabled }, set: usb.setEnabled))
        Text(
          "For this session, use up to two USB joysticks instead of Mac gamepads across all consoles. Check the axes and button numbers below before mapping. Keyboard input stays available."
        ).font(.caption)
        if !usb.error.isEmpty { Text(usb.error) }
      }
      if player < 2 { PadEditor(port: player) }
      Section("Gamepads") {
        slider("Stick dead zone", value: settings.deadZone, max: 0.8)
        Toggle("Swap controller ports", isOn: settings.swapPads)
        TimelineView(.periodic(from: .now, by: 2)) { _ in
          let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
          ForEach(0..<2, id: \.self) { n in
            let index = o.swapPads ? 1 - n : n
            LabeledContent(
              "Player \(n+1)",
              value: usb.enabled
                ? (usb.ports[index]?.name ?? "Keyboard")
                : (pads.indices.contains(index) ? pads[index].vendorName ?? "Gamepad" : "Keyboard")
            )
          }
        }
        Text(
          usb.enabled
            ? "If an adapter is missing, reconnect it or turn USB mode off and on."
            : "Connect a USB or Bluetooth gamepad through macOS. Use the D-pad or left stick and buttons A and B."
        ).font(.caption)
      }
    case 4:
      if preferences.console == .proSystem {
        Section("Response") {
          Toggle(
            "Predict one frame (experimental)",
            isOn: Binding(get: { o.runAhead == true }, set: { preferences.options.runAhead = $0 }))
          Text(
            "Uses extra CPU at normal speed. Available for standard cartridges without BIOS or recording. Audio stays on the current frame."
          ).font(.caption)
          if preferences.activeGame != nil && !Playback.canPredict {
            Text("Unavailable for this cartridge.").font(.caption)
          }
        }
      }
      Section("Console") {
        Picker("Speed", selection: settings.speed) {
          Text("Quarter").tag(0.25)
          Text("Half").tag(0.5)
          Text("Three quarters").tag(0.75)
          Text("Normal").tag(1.0)
          Text("Double").tag(2.0)
          Text("4×").tag(4.0)
          Text("8×").tag(8.0)
        }
        if preferences.console != .superSystem && preferences.console != .nes {
          ForEach(0..<2, id: \.self) { n in
            Picker(
              n == 0 ? "Left difficulty" : "Right difficulty",
              selection: n == 0 ? settings.leftB : settings.rightB
            ) {
              Text("A").tag(false)
              Text("B").tag(true)
            }.pickerStyle(.segmented)
          }
        }
      }
      switch preferences.console {
      case .vcs:
        Section("Atari 2600") {
          Toggle(
            "Black and white",
            isOn: Binding(
              get: { o.monochrome == true }, set: { preferences.options.monochrome = $0 })
          )
          Toggle(
            "Paddles on next launch",
            isOn: Binding(get: { o.paddles == true }, set: { preferences.options.paddles = $0 }))
          Text(
            "Use the left stick for paddles. Return resets the game and Tab selects a variation."
          )
          .font(.caption)
        }
      case .nes:
        Section("Nintendo Entertainment System") {
          Text(
            "Use the D-pad and A/B buttons. Return starts, Tab selects and P pauses with the default keyboard layout."
          ).font(.caption)
        }
      case .superSystem:
        Section("Atari 5200") {
          Text(
            "Return starts play. Tab pauses the console. Use 0–9, minus (✱) and equals (#) for the keypad. Adjust stick dead zone in controller settings."
          ).font(.caption)
        }
      case .proSystem:
        Section("Atari 7800 · Next Launch") {
          Picker("Region", selection: settings.region) {
            Text("Automatic").tag(-1)
            Text("NTSC (60 Hz)").tag(0)
            Text("PAL (50 Hz)").tag(1)
          }
          LabeledContent(
            "BIOS",
            value: o.bios.isEmpty ? "Skip boot ROM" : URL(fileURLWithPath: o.bios).lastPathComponent
          )
          HStack {
            Button("Choose BIOS...") {
              let panel = NSOpenPanel()
              if panel.runModal() == .OK, let url = panel.url {
                preferences.options.bios = url.path
              }
            }
            Button("Remove") { preferences.options.bios = "" }.disabled(o.bios.isEmpty)
          }
          Text("Choose a BIOS matching the region. Change region or BIOS by reopening the game.")
            .font(.caption)
        }
      }
    case 5:
      if preferences.console == .proSystem {
        Section("Rewind") {
          Toggle("Keep the last 30 seconds in memory", isOn: $preferences.rewindEnabled)
          Text(
            "Command-[ rewinds five seconds. Hold Delete to keep rewinding. Loading a save clears rewind history."
          ).font(
            .caption)
        }
      }
      Section("Progress") {
        Toggle(
          "Keep a recovery checkpoint every minute",
          isOn: Binding(get: { o.recovery == true }, set: { preferences.options.recovery = $0 }))
        Text(
          "Game > Recover Checkpoint restores the last minute checkpoint for this game. It has a separate file from manual and automatic saves."
        ).font(.caption)
        Picker("Quick save slot", selection: settings.slot) {
          ForEach(1...9, id: \.self) { Text("Slot \($0)").tag($0) }
        }
        Toggle("Save automatically when leaving a game", isOn: settings.autoSave)
        Toggle("Resume the automatic save on launch", isOn: settings.resume)
        Text(
          "Command-S overwrites the selected slot. Command-L loads it. Automatic saves use a separate file."
        ).font(.caption)
      }
      folder("Save Folder for All Systems", "saveDirectoryPath", folders.save)
    default:
      Section("Diagnostics") {
        Toggle("Show frame timing, keyboard latency and audio levels", isOn: settings.counter)
        Toggle("Log playback statistics every five seconds", isOn: settings.debug)
        Button("Show Runtime Log") { Retro7800Log.showWindow() }
        Button("Show Logs in Finder") { NSWorkspace.shared.open(folders.logs) }
      }
      Section("Updates for All Systems") {
        Toggle("Check GitHub at launch", isOn: $automaticUpdates)
        Text(
          "Checks public releases once a day, including previews. Nothing installs automatically."
        ).font(.caption)
        Button("Check Now…") { Updates.check() }
      }
      Section("Build") {
        LabeledContent(
          "RetroVCS Emulator",
          value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Development")
        LabeledContent("Playback", value: "ProSystem 8a88014")
      }
    }
  }
}
