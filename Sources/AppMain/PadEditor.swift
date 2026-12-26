import EmulatorCore
import GameController
import SwiftUI

struct PadProfile: Codable, Equatable {
  var fire1 = 0, fire2 = 1, turbo = 0
  var deadZone: Double?
  var trim: StickTrim?
  var keypadLayer: Bool?
  var usbFirst: Int?
  var usbSecond: Int?
  var usbStart: Int?
  var usbSelect: Int?
  var usbValid: Bool {
    (trim?.valid ?? true)
      && [usbFirst, usbSecond, usbStart, usbSelect].allSatisfy { (0...16).contains($0 ?? 0) }
  }
  static let labels = ["A", "B", "X", "Y", "L1", "R1", "L2", "R2"]
  static func settings(_ options: Options, _ port: Int) -> Self {
    guard let profiles = options.padProfiles, profiles.indices.contains(port) else { return Self() }
    return profiles[port]
  }
  func button(_ pad: GCExtendedGamepad, _ index: Int) -> Bool {
    let buttons = [
      pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY, pad.leftShoulder, pad.rightShoulder,
      pad.leftTrigger, pad.rightTrigger,
    ]
    return buttons.indices.contains(index) && buttons[index].isPressed
  }
}

@MainActor final class ModelBindings {
  private static var tables: [ConsoleSystem: ModelBindings] = [:]
  static var shared: ModelBindings {
    let system = Preferences.shared.console
    if let table = tables[system] { return table }
    let table = ModelBindings(console: system)
    tables[system] = table
    return table
  }
  private let key: String
  private var mappings: [String: PadProfile] = [:]
  private let defaults: UserDefaults
  init(console: ConsoleSystem, defaults: UserDefaults = .standard) {
    self.defaults = defaults
    key = console.settingsKey("controller.models")
    if let data = defaults.data(forKey: key),
      let saved = try? JSONDecoder().decode([String: PadProfile].self, from: data)
    {
      mappings = saved.filter { _, profile in
        var options = Options()
        options.padProfiles = [profile, profile]
        return options.valid
      }
    }
  }
  func name(_ pad: GCExtendedGamepad) -> String? {
    guard let controller = pad.controller else { return nil }
    return (controller.vendorName ?? "Controller") + " · " + controller.productCategory
  }
  func profile(_ pad: GCExtendedGamepad) -> PadProfile? {
    mappings.isEmpty ? nil : profile(model: name(pad))
  }
  func set(_ profile: PadProfile?, for pad: GCExtendedGamepad) {
    guard let id = name(pad) else { return }
    set(profile, model: id)
  }
  func profile(model: String?) -> PadProfile? {
    model.flatMap { mappings[$0] }
  }
  func set(_ profile: PadProfile?, model id: String) {
    mappings[id] = profile
    if let data = try? JSONEncoder().encode(mappings) {
      defaults.set(data, forKey: key)
    }
  }
}

struct PadEditor: View {
  let port: Int
  @ObservedObject private var usb = USBJoysticks.shared
  private func mapping(_ label: String, _ binding: Binding<Int?>, _ fallback: Int) -> some View {
    Picker(
      label,
      selection: Binding(
        get: { binding.wrappedValue ?? fallback }, set: { binding.wrappedValue = $0 })
    ) {
      Text("Off").tag(0)
      ForEach(1...16, id: \.self) { Text("Button \($0)").tag($0) }
    }
  }
  @ObservedObject private var prefs = Preferences.shared
  @State private var stage = 0
  private var selected: Binding<PadProfile> {
    Binding(
      get: { PadProfile.settings(prefs.options, port) },
      set: { value in
        var profiles = (0...1).map { PadProfile.settings(prefs.options, $0) }
        profiles[port] = value
        prefs.options.padProfiles = profiles
      })
  }
  var body: some View {
    Section("Player \(port+1) Gamepad") {
      if usb.enabled {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
          if let port = usb.ports[prefs.options.swapPads ? 1 - port : port] {
            let stick = port.state
            Text(port.name).lineLimit(1)
            Text(String(format: "X %+.2f    Y %+.2f", stick.x, stick.y)).monospacedDigit()
            Text("Hat: " + (stick.hat.map { ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"][$0] } ?? "—"))
            Text(
              "Buttons: "
                + (stick.buttons.isEmpty
                  ? "—" : stick.buttons.sorted().map(String.init).joined(separator: ", ")))
          } else {
            Text("No USB joystick on this port. Keyboard controls remain available.")
          }
        }
        mapping(prefs.console == .nes ? "A" : "Fire 1", selected.usbFirst, 1)
        mapping(prefs.console == .nes ? "B" : "Fire 2", selected.usbSecond, 2)
        let atari = prefs.console == .vcs || prefs.console == .proSystem
        mapping(atari ? "Reset" : "Start", selected.usbStart, 0)
        mapping(prefs.console == .superSystem ? "Pause" : "Select", selected.usbSelect, 0)
      } else {
        TimelineView(.periodic(from: .now, by: 0.08)) { _ in
          let pads = GCController.controllers().compactMap { $0.extendedGamepad }
          let index = prefs.options.swapPads ? 1 - port : port
          if pads.indices.contains(index) {
            let pad = pads[index]
            Text(
              String(
                format: "Stick %+.2f / %+.2f    D-pad %+.0f / %+.0f",
                pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value,
                pad.dpad.xAxis.value, pad.dpad.yAxis.value)
            ).font(.caption.monospacedDigit())
          }
          if pads.indices.contains(index), let name = ModelBindings.shared.name(pads[index]) {
            let pad = pads[index]
            let stored = ModelBindings.shared.profile(pad)
            Text(name).font(.caption)
            HStack {
              Button("Save for Model") { ModelBindings.shared.set(selected.wrappedValue, for: pad) }
              Button("Use Mapping") { if let stored { selected.wrappedValue = stored } }.disabled(
                stored == nil)
              Button("Forget Model") { ModelBindings.shared.set(nil, for: pad) }.disabled(
                stored == nil)
            }
            Text(
              "Saved mappings follow the controller model between ports. Game profiles take priority. Save again after edits."
            ).font(.caption)
          }
          HStack {
            ForEach(0..<8, id: \.self) { i in
              let pressed =
                pads.indices.contains(index) && selected.wrappedValue.button(pads[index], i)
              Button(PadProfile.labels[i]) {
                if stage == 2 {
                  selected.fire2.wrappedValue = i
                  stage = 0
                } else {
                  selected.fire1.wrappedValue = i
                  stage = 2
                }
              }.buttonStyle(.borderedProminent).tint(pressed ? Color.orange : Color.secondary)
                .disabled(stage == 0).controlSize(.small)
            }
          }
        }
        Button(stage == 0 ? "Map Fire Buttons" : "Cancel Mapping") { stage = stage == 0 ? 1 : 0 }
        if stage != 0 {
          Text("Click the button above for Fire \(stage). Press a gamepad button to identify it.")
            .font(.caption)
        }
        ForEach(1...2, id: \.self) { n in
          Picker("Fire \(n)", selection: n == 1 ? selected.fire1 : selected.fire2) {
            ForEach(0..<8, id: \.self) { i in Text(PadProfile.labels[i]).tag(i) }
          }
        }
      }
      Picker("Turbo Fire 1", selection: selected.turbo) {
        Text("Off").tag(0)
        ForEach([5, 10, 15], id: \.self) { hz in Text("\(hz) per second").tag(hz) }
      }
      if prefs.console == .superSystem && port == 0 && !usb.enabled {
        Toggle(
          "Hold L2 for the 5200 keypad",
          isOn: Binding(
            get: { selected.wrappedValue.keypadLayer ?? false },
            set: { selected.wrappedValue.keypadLayer = $0 }))
        if selected.wrappedValue.keypadLayer == true {
          Text(
            "While holding L2, use D-pad up, right, down, left for 1-4. A, B, X, Y send 5-8. L1 and R1 send 9 and 0. Push the right stick left for star or right for #. Release L2 for normal controls."
          ).font(.caption)
        }
      }
      StickEditor(profile: selected, port: port)
      Picker("Stick response", selection: selected.deadZone) {
        Text("Shared").tag(nil as Double?)
        Text("Sensitive").tag(Optional(0.18))
        Text("Standard").tag(Optional(0.35))
        Text("Firm").tag(Optional(0.60))
      }
      Button("Reset Player \(port+1)") {
        selected.wrappedValue = PadProfile()
        stage = 0
      }
    }.onChange(of: port) { stage = 0 }
  }
}

struct StickEditor: View {
  @Binding var profile: PadProfile
  let port: Int
  @ObservedObject private var prefs = Preferences.shared
  @ObservedObject private var usb = USBJoysticks.shared
  private var trim: Binding<StickTrim> {
    Binding(get: { profile.trim ?? StickTrim() }, set: { profile.trim = $0 })
  }
  private var raw: (Float, Float)? {
    let index = prefs.options.swapPads ? 1 - port : port
    if usb.enabled {
      guard let input = usb.ports[index]?.state else { return nil }
      return (input.x, input.y)
    }
    let pads = GCController.controllers().compactMap { $0.extendedGamepad }
    guard pads.indices.contains(index) else { return nil }
    let stick = pads[index].leftThumbstick
    return (stick.xAxis.value, stick.yAxis.value)
  }
  var body: some View {
    DisclosureGroup("Calibrate axes") {
      Text(
        "Release the stick or center the paddle. Set Center, then move to both ends. Reduce travel if the preview cannot reach full scale."
      ).font(.caption)
      TimelineView(.periodic(from: .now, by: 0.1)) { _ in
        if let (x, y) = raw {
          let (a, b) = trim.wrappedValue.adjusted(x, y)
          HStack {
            ZStack {
              Circle().stroke(.secondary)
              Circle().fill(Color.accentColor).frame(width: 9, height: 9).offset(
                x: CGFloat(a) * 26, y: CGFloat(-b) * 26)
            }.frame(width: 62, height: 62)
            Text(String(format: "X %+.2f  Y %+.2f", a, b)).monospacedDigit()
            Spacer()
            Button("Set Center") {
              trim.wrappedValue.centerX = x
              trim.wrappedValue.centerY = y
            }.disabled(abs(x) > 0.35 || abs(y) > 0.35)
          }
        } else {
          Text("Connect a controller to preview this player.")
        }
      }
      HStack {
        Text("Travel")
        Slider(value: trim.travel, in: 0.4...1)
        Text("\(Int(trim.wrappedValue.travel*100))%").monospacedDigit()
      }
      Toggle("Reverse horizontal", isOn: trim.reverseX)
      Toggle("Reverse vertical", isOn: trim.reverseY)
      Button("Clear Calibration") { profile.trim = nil }
    }
  }
}
