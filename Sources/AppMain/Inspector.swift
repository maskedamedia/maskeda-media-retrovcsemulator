import AppKit
import EmulatorCore
import SwiftUI

struct Inspector: View {
  let game: Retro7800ViewController
  @State private var machine = MachineView()
  @State private var baseline: [UInt8]?
  @State private var page = 0
  @State private var address = ""
  @State private var zone = 0
  @State private var pattern = 0
  @State private var palette = 0
  private func hex(_ bytes: [UInt8], _ at: Int) -> String {
    var lines = [String]()
    for start in stride(from: at, to: min(bytes.count, at + 256), by: 16) {
      let data = bytes[start..<min(start + 16, bytes.count)]
      let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
      let ascii = String(data.map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "." })
      lines.append(String(format: "%04X   ", start) + hex + "   " + ascii)
    }
    return lines.joined(separator: "\n")
  }
  private func tiles(_ m: MachineView, _ at: Int) -> NSImage? {
    var bytes = [UInt8]()
    for y in 0..<128 {
      for x in 0..<128 {
        let tile = y / 8 * 16 + x / 8
        let index =
          pattern == 0
          ? at + tile * 16 + y % 8 * 2 + x % 8 / 4 : at + tile * 2 + (y % 8) * 256 + x % 8 / 4
        let color = Int(m.ram[index & 65535] >> (6 - 2 * (x % 4))) & 3
        let reg = color == 0 ? 32 : 32 + palette * 4 + color
        let p = Int(m.ram[reg]) * 3
        bytes.append(contentsOf: m.colors[p...p + 2])
        bytes.append(255)
      }
    }
    guard let image = VideoFrame(width: 128, height: 128, pixels: bytes, frameNumber: 0).image()
    else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: 128, height: 128))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let m = machine {
        Text(m.registers).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
        Text(m.machine).foregroundStyle(.secondary)
        Picker("View", selection: $page) {
          ForEach(
            Array(
              ["CPU", "Memory", "MARIA", "Tiles", "Palette", "Header", "Changes"].enumerated()),
            id: \.offset
          ) { i, name in Text(name).tag(i) }
        }.pickerStyle(.segmented)
        let start = Int(UInt16(address, radix: 16) ?? UInt16(page == 0 ? m.pc : 0))
        HStack {
          if [0, 1, 3].contains(page) {
            Text("Address $")
            TextField(String(format: "%04X", page == 0 ? m.pc : 0), text: $address).frame(width: 80)
          }
          if page == 2 { Stepper("Zone \(zone)", value: $zone, in: 0...63) }
          if page == 3 {
            Picker("Layout", selection: $pattern) {
              Text("Linear").tag(0)
              Text("Page stride").tag(1)
            }.frame(width: 180)
            Stepper("Palette \(palette)", value: $palette, in: 0...7)
          }
          Spacer()
          if page == 6 {
            Button("Set Baseline") {
              machine = MachineView()
              baseline = machine?.ram
            }
          }
          Button("Refresh") { machine = MachineView() }
          Button("Step Frame") {
            game.stepFrame()
            machine = MachineView()
          }.keyboardShortcut(".", modifiers: .command)
        }
        ScrollView {
          switch page {
          case 0: Text(MachineView.decode(m.ram, at: start, lines: 32))
          case 1: Text(hex(m.ram, start))
          case 2: Text(m.displayList(zone: zone))
          case 3:
            if let image = tiles(m, start) {
              Image(nsImage: image).interpolation(.none).resizable().frame(width: 320, height: 320)
              Text("2-bit pixel interpretation of the selected memory range.")
            }
          case 4:
            LazyVGrid(
              columns: Array(repeating: GridItem(.fixed(35), spacing: 2), count: 16), spacing: 2
            ) {
              ForEach(0..<256, id: \.self) { i in
                Color(
                  red: Double(m.colors[i * 3]) / 255, green: Double(m.colors[i * 3 + 1]) / 255,
                  blue: Double(m.colors[i * 3 + 2]) / 255
                ).frame(height: 19).help(String(format: "$%02X", i))
              }
            }
          case 6:
            if let baseline {
              let changes = MemoryDelta.compare(baseline, m.ram)
              Text("\(changes.count) changed bytes. Showing the first 512.")
              Text(
                changes.prefix(512).map {
                  String(format: "$%04X   %02X -> %02X", $0, baseline[$0], m.ram[$0])
                }.joined(separator: "\n"))
            } else {
              Text("Set a baseline, step a frame or refresh, then compare memory.")
            }
          default:
            Text(
              "Normalized cartridge header\n\n" + hex(Array(m.header), 0) + "\n\nSHA-256\n"
                + Playback.gameID)
          }
        }.font(.system(size: 13, design: .monospaced)).textSelection(.enabled).frame(
          maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      } else {
        Text("Open a game to inspect it.")
      }
    }.padding(20).frame(width: 680, height: 555)
  }
}
