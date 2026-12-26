import AppKit
import EmulatorCore
import SwiftUI

struct TVShelf: View {
  let system: ConsoleSystem
  let titles: [String]
  let editions: [String]
  let first, index, count: Int
  let favorite: Bool
  let action: (Int) -> Void
  var body: some View {
    GeometryReader { proxy in
      let unit = min(proxy.size.width / 36, proxy.size.height / 23)
      VStack(spacing: unit) {
        HStack {
          Button("‹  System") { action(-4) }
          Spacer()
          Text(system.displayName.uppercased()).fontWeight(.black).tracking(2).foregroundStyle(
            system.highlight)
          Spacer()
          Button("System  ›") { action(4) }
        }
        HStack(spacing: unit) {
          VStack {
            ControllerPrint(system: system, deck: true).frame(width: unit * 11, height: unit * 11)
            Text(count == 0 ? "No games" : "\(index+1) / \(count)").monospacedDigit()
              .foregroundStyle(system.highlight)
          }
          VStack(alignment: .leading, spacing: unit * 0.35) {
            if titles.isEmpty {
              Text("No games found. Choose another system or return to the desktop library.")
            }
            ForEach(titles.indices, id: \.self) { i in
              let selected = first + i == index
              Button {
                action(100 + i + first)
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 0) {
                    Text(titles[i]).lineLimit(1).truncationMode(.middle)
                    Text(editions[i]).font(.system(size: unit * 0.68, weight: .medium)).lineLimit(1)
                      .truncationMode(.middle).opacity(0.84)
                  }
                  Spacer()
                  if selected { Image(systemName: favorite ? "star.fill" : "play.fill") }
                }.padding(.horizontal, unit * 0.7).frame(height: unit * 2.25)
                  .foregroundStyle(selected ? Color.black : .white)
                  .background(
                    selected ? system.highlight : .white.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: unit * 0.36))
              }.accessibilityAddTraits(selected ? .isSelected : [])
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
        Spacer(minLength: 0)
        HStack {
          Button("A  Play") { action(2) }
          Spacer()
          Button("Y  Favorite") { action(3) }
          Spacer()
          Button("B  Desktop") { action(5) }
        }.foregroundStyle(system.highlight)
        Text("↑ ↓  Select     ← →  Page     Return  Play     F  Favorite     Esc  Back").font(
          .system(size: unit * 0.75)
        ).foregroundStyle(.secondary)
      }.font(.system(size: unit, weight: .semibold)).buttonStyle(.plain)
        .padding(unit * 1.2).frame(width: proxy.size.width, height: proxy.size.height)
        .background(Color(white: 0.055)).preferredColorScheme(.dark).foregroundStyle(.white)
    }
  }
}

@MainActor
enum PowerSwitch {
  private static var sound: NSSound?
  static func start(_ view: NSView, system: ConsoleSystem, options: Options) {
    let defaults = UserDefaults.standard
    if defaults.bool(forKey: "startup.animate." + system.rawValue),
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    {
      view.alphaValue = 0
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.28
        view.animator().alphaValue = 1
      }
    }
    guard !options.mute, options.volume > 0,
      defaults.bool(forKey: "startup.click." + system.rawValue)
    else { return }
    // Two short decaying bursts simulate a physical switch.
    var wave = Data()
    func word(_ n: Int) {
      wave.append(UInt8(truncatingIfNeeded: n))
      wave.append(UInt8(truncatingIfNeeded: n >> 8))
    }
    func number(_ n: Int) {
      word(n)
      word(n >> 16)
    }
    wave.append(contentsOf: "RIFF".utf8)
    number(36 + 3200)
    wave.append(contentsOf: "WAVEfmt ".utf8)
    number(16)
    word(1)
    word(1)
    number(24000)
    number(48000)
    word(2)
    word(16)
    wave.append(contentsOf: "data".utf8)
    number(3200)
    for i in 0..<1600 {
      let t = Double(i % 800)
      word(
        Int((i < 800 ? 5800.0 : 3100.0) * exp(-t / 100.0) * (sin(t * 0.28) + 0.65 * sin(t * 0.91))))
    }
    sound = NSSound(data: wave)
    sound?.volume = Float(options.volume)
    sound?.play()
  }
}
