import EmulatorCore
import SwiftUI

extension ConsoleSystem {
  var accent: Color {
    switch self {
    case .vcs: .orange
    case .superSystem: .blue
    case .proSystem: .indigo
    case .nes: .red
    }
  }
  var highlight: Color {
    switch self {
    case .vcs: Color(red: 1, green: 0.64, blue: 0.32)
    case .superSystem: Color(red: 0.63, green: 0.86, blue: 1)
    case .proSystem: Color(red: 0.89, green: 0.87, blue: 0.81)
    case .nes: Color(red: 1, green: 0.34, blue: 0.28)
    }
  }
}

/// Decode the original sheet once. Keep the artwork separate from user cover files.
struct ControllerPrint: View {
  let system: ConsoleSystem
  var deck = false
  private static let artwork = load("ConsoleHardware")
  private static let consoles = load("ConsoleDecks")
  private static func load(_ name: String) -> [ConsoleSystem: CGImage] {
    var url = Bundle.main.url(forResource: name, withExtension: "png")
    #if DEBUG
      if url == nil && Bundle.main.bundleURL.pathExtension != "app" {
        url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
          .deletingLastPathComponent().deletingLastPathComponent()
          .appendingPathComponent("Resources/AppBundle/" + name + ".png")
      }
    #endif
    guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return [:] }
    let w = sheet.width / 2
    let h = sheet.height / 2
    var result: [ConsoleSystem: CGImage] = [:]
    for (index, system) in [ConsoleSystem.vcs, .superSystem, .proSystem, .nes].enumerated() {
      result[system] = sheet.cropping(
        to: CGRect(x: index % 2 * w, y: index / 2 * h, width: w, height: h))
    }
    return result
  }
  static var complete: Bool {
    artwork.count == ConsoleSystem.allCases.count && consoles.count == artwork.count
  }
  var body: some View {
    if let art = (deck ? Self.consoles : Self.artwork)[system] {
      Image(decorative: art, scale: 1).resizable().interpolation(.high).scaledToFit()
    } else {
      Image(systemName: "gamecontroller.fill").foregroundStyle(system.highlight)
        .accessibilityHidden(true)
    }
  }
}

struct ConsoleStrip: View {
  let counts: [ConsoleSystem?: Int]?
  let current: ConsoleSystem?
  let choose: (ConsoleSystem?) -> Void
  @AppStorage("library.showDecks") private var showDecks = true
  @State private var hover: ConsoleSystem?
  private func plate(_ system: ConsoleSystem) -> some View {
    let active = current == system
    let count = counts?[system] ?? 0
    let total = count == 1 ? "1 game" : "\(count) games"
    let outline = RoundedRectangle(cornerRadius: 7)
    return Button {
      choose(system)
    } label: {
      GeometryReader { proxy in
        let wide = proxy.size.width >= 172
        let size = min(proxy.size.width * (system == .nes ? 0.51 : 0.48), proxy.size.height - 6)
        HStack(spacing: wide ? 5 : 2) {
          ControllerPrint(system: system, deck: counts != nil && showDecks)
            .frame(width: size, height: size)
            .padding(.leading, wide ? 5 : 2)
          VStack(alignment: .leading, spacing: wide ? 3 : 2) {
            Text(system.manufacturer.uppercased())
              .font(.system(size: wide ? 10 : 8, weight: .semibold))
              .tracking(wide ? 1.8 : 0.8)
              .foregroundStyle(Color(white: 0.82))
            Text(system.rawValue)
              .font(
                .system(
                  size: wide ? 31 : (proxy.size.width < 120 ? 17 : 21),
                  weight: system == .nes ? .black : .heavy,
                  design: system == .vcs ? .rounded : .default)
              )
              .fontWidth(
                system == .proSystem
                  ? .condensed : system == .superSystem && wide ? .expanded : .standard
              )
              .italic(system == .proSystem)
              .tracking(system == .nes ? -0.6 : 0)
              .foregroundStyle(system.highlight)
            if counts != nil {
              Text(total).font(.system(size: wide ? 12 : 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.83))
            }
          }.lineLimit(1).minimumScaleFactor(0.68).padding(.trailing, 5)
          Spacer(minLength: 0)
        }
        .frame(width: proxy.size.width, height: proxy.size.height)
        .background(Color(red: 0.04, green: 0.043, blue: 0.047))
        .overlay(alignment: .topLeading) {
          if active {
            Image(systemName: "checkmark").font(.system(size: wide ? 10 : 8, weight: .bold))
              .foregroundStyle(system.highlight).padding(wide ? 7 : 4)
          }
        }
        .clipShape(outline)
        .overlay(
          outline.strokeBorder(
            active ? system.highlight : .white.opacity(hover == system ? 0.62 : 0.16),
            lineWidth: active ? 2 : 1)
        )
        .contentShape(Rectangle())
      }
    }.buttonStyle(.plain)
      .onHover { hover = $0 ? system : nil }
      .accessibilityLabel(system.displayName)
      .accessibilityValue(counts == nil ? "" : total)
      .accessibilityAddTraits(active ? .isSelected : [])
      .help("Show " + system.displayName + (counts == nil ? " settings" : " games"))
  }
  var body: some View {
    HStack(spacing: 6) {
      ForEach(ConsoleSystem.allCases, id: \.self) { system in plate(system) }
      if let count = counts?[nil], count > 0 {
        Button {
          choose(nil)
        } label: {
          VStack {
            Image(systemName: current == nil ? "checkmark" : "tray.full")
            Text("Unassigned")
            Text("\(count)")
          }.font(.caption).frame(width: 76).frame(maxHeight: .infinity).background(
            current == nil ? Color.accentColor.opacity(0.25) : .secondary.opacity(0.1),
            in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityAddTraits(current == nil ? .isSelected : [])
      }
    }
  }
}

struct LaunchChoices: View {
  let system: ConsoleSystem
  @AppStorage("library.showDecks") private var decks = true
  @AppStorage private var tv: Bool
  @AppStorage private var animate: Bool
  @AppStorage private var click: Bool
  init(system: ConsoleSystem) {
    self.system = system
    _tv = AppStorage(wrappedValue: false, "startup.tv." + system.rawValue)
    _animate = AppStorage(wrappedValue: false, "startup.animate." + system.rawValue)
    _click = AppStorage(wrappedValue: false, "startup.click." + system.rawValue)
  }
  var body: some View {
    Toggle("Start in TV mode", isOn: $tv)
    Toggle("Fade in on power up", isOn: $animate)
    Toggle("Play power switch sound", isOn: $click)
    Toggle("Show consoles instead of controllers in the library (all systems)", isOn: $decks)
  }
}
