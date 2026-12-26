import CProSystem
import Foundation

/// Mnemonics and addressing modes follow the bundled Sally instruction switch.
public struct MachineView {
  private static let codes = """
    BRK ORAp . . . ORAz ASLz . PHP ORAm ASLs . . ORAa ASLa .
    BPLr ORAq . . . ORAu ASLu . CLC ORAy . . . ORAx ASLx .
    JSRa ANDp . . BITz ANDz ROLz . PLP ANDm ROLs . BITa ANDa ROLa .
    BMIr ANDq . . . ANDu ROLu . SEC ANDy . . . ANDx ROLx .
    RTI EORp . . . EORz LSRz . PHA EORm LSRs . JMPa EORa LSRa .
    BVCr EORq . . . EORu LSRu . CLI EORy . . . EORx LSRx .
    RTS ADCp . . . ADCz RORz . PLA ADCm RORs . JMPi ADCa RORa .
    BVSr ADCq . . . ADCu RORu . SEI ADCy . . . ADCx RORx .
    . STAp . . STYz STAz STXz . DEY . TXA . STYa STAa STXa .
    BCCr STAq . . STYu STAu STXv . TYA STAy TXS . . STAx . .
    LDYm LDAp LDXm . LDYz LDAz LDXz . TAY LDAm TAX . LDYa LDAa LDXa .
    BCSr LDAq . . LDYu LDAu LDXv . CLV LDAy TSX . LDYx LDAx LDXy .
    CPYm CMPp . . CPYz CMPz DECz . INY CMPm DEX . CPYa CMPa DECa .
    BNEr CMPq . . . CMPu DECu . CLD CMPy . . . CMPx DECx .
    CPXm SBCp . . CPXz SBCz INCz . INX SBCm NOP . CPXa SBCa INCa .
    BEQr SBCq . . . SBCu INCu . SED SBCy . . . SBCx INCx .
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init)
  public let ram: [UInt8]
  public let colors: [UInt8]
  public let pc: Int
  public let registers: String
  public let machine: String
  public let header: Data
  @MainActor public init?() {
    let info = player_inspect()
    guard let base = info.ram, let palette = player_colors() else { return nil }
    ram = Array(UnsafeBufferPointer(start: base, count: 65536))
    colors = Array(UnsafeBufferPointer(start: palette, count: 768))
    pc = Int(info.pc)
    registers = String(
      format: "PC %04X    A %02X    X %02X    Y %02X    S %02X    P %02X", info.pc, info.a, info.x,
      info.y, info.s, info.p)
    machine = String(
      format: "%@   Mapper %d   Bank %d   POKEY %@   Scanline %d",
      info.region == 0 ? "NTSC" : "PAL", info.type, info.bank,
      info.pokey == 0 ? "off" : String(format: "$%04X", info.pokey), info.scanline)
    header = Playback.header
  }
  public static func decode(_ ram: [UInt8], at address: Int, lines: Int = 16) -> String {
    guard ram.count == 65536 else { return "" }
    var cursor = address & 65535
    var output = [String]()
    for _ in 0..<max(0, min(lines, 64)) {
      let op = ram[cursor]
      let a = Int(ram[(cursor + 1) & 65535])
      let b = Int(ram[(cursor + 2) & 65535])
      let code = codes[Int(op)]
      let mode = String(code.dropFirst(3))
      let operand = String(format: "$%02X", a)
      let full = String(format: "$%04X", a + b * 256)
      var size = 1
      var arg = ""
      switch mode {
      case "a", "x", "y", "i":
        size = 3
        arg = mode == "i" ? "(" + full + ")" : full + (mode == "a" ? "" : "," + mode.uppercased())
      case "z", "u", "v":
        size = 2
        arg = operand + (mode == "z" ? "" : mode == "u" ? ",X" : ",Y")
      case "m":
        size = 2
        arg = "#" + operand
      case "p":
        size = 2
        arg = "(" + operand + ",X)"
      case "q":
        size = 2
        arg = "(" + operand + "),Y"
      case "s": arg = "A"
      case "r":
        size = 2
        arg = String(format: "$%04X", (cursor + 2 + Int(Int8(bitPattern: UInt8(a)))) & 65535)
      default: break
      }
      let text =
        code == "." ? String(format: ".byte $%02X", op) : String(code.prefix(3)) + " " + arg
      output.append(String(format: "%04X  %02X    ", cursor, op) + text)
      cursor = (cursor + size) & 65535
    }
    return output.joined(separator: "\n")
  }
  public func displayList(zone: Int) -> String {
    let base = Int(ram[44]) * 256 + Int(ram[48])
    let offset = (base + max(0, min(zone, 63)) * 3) & 65535
    func read(_ i: Int) -> Int { Int(ram[i & 65535]) }
    var cursor = read(offset + 1) * 256 + read(offset + 2)
    var result = [
      String(
        format: "DLL $%04X   DL $%04X   CTRL $%02X   CHARBASE $%02X", base, cursor, ram[60], ram[52]
      ), "Object  Source    X   Bytes   Palette   Mode",
    ]
    for _ in 0..<32 {
      let mode = read(cursor + 1)
      if mode & 0x5f == 0 { break }
      let extended = mode & 31 == 0
      let attr = read(cursor + (extended ? 3 : 1))
      let source = read(cursor) + read(cursor + 2) * 256
      let pos = read(cursor + (extended ? 4 : 3))
      let indirect = extended && mode & 32 != 0
      result.append(
        String(
          format: "$%04X   $%04X   %3d     %2d      %d       ", cursor & 65535, source, pos,
          32 - (attr & 31), attr >> 5) + (indirect ? "Indirect" : "Direct"))
      cursor += extended ? 5 : 4
    }
    return result.joined(separator: "\n")
  }
}

public enum MemoryDelta {
  public static func compare(_ a: [UInt8], _ b: [UInt8]) -> [Int] {
    (0..<min(a.count, b.count)).filter { a[$0] != b[$0] }
  }
}
