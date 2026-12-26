/// USB HID Generic Desktop axes and hat, plus the first sixteen Button usages.
/// The caller supplies individual element values, never a device report buffer.
public struct Joystick: Sendable {
  public private(set) var x: Float = 0
  public private(set) var y: Float = 0
  public private(set) var buttons: Set<Int> = []
  public private(set) var hat: Int?

  public init() {}

  public mutating func update(page: Int, usage: Int, value: Int, low: Int, high: Int) {
    if page == 9 && (1...16).contains(usage) {
      if value == 0 { buttons.remove(usage) } else { buttons.insert(usage) }
      return
    }
    guard page == 1 else { return }
    if usage == 57 {
      let (offset, overflow) = value.subtractingReportingOverflow(low)
      let span = Double(high) - Double(low)
      hat =
        !overflow && value <= high && (span == 3 || span == 7) && offset >= 0 && offset <= 7
        ? offset * (span == 3 ? 2 : 1) : nil
      return
    }
    guard usage == 48 || usage == 49 else { return }
    let range = Double(high) - Double(low)
    let axis: Float =
      range > 0 && value >= low && value <= high
      ? Float(2 * ((Double(value) - Double(low)) / range) - 1) : 0
    if usage == 48 { x = axis } else { y = -axis }
  }

  public func apply(
    to input: inout RuntimeInputState, analog: Bool, zone: Float, first: Int, second: Int,
    start: Int, select: Int
  ) {
    let direction = hat ?? -1
    input.left = input.left || (5...7).contains(direction) || (!analog && x < -zone)
    input.right = input.right || (1...3).contains(direction) || (!analog && x > zone)
    input.up =
      input.up || direction == 7 || direction == 0 || direction == 1 || (!analog && y > zone)
    input.down = input.down || (3...5).contains(direction) || (!analog && y < -zone)
    input.button1 = input.button1 || buttons.contains(first)
    input.button2 = input.button2 || buttons.contains(second)
    input.start1 = input.start1 || buttons.contains(start)
    input.start2 = input.start2 || buttons.contains(select)
  }
}

public struct StickTrim: Codable, Equatable, Sendable {
  public var centerX: Float = 0
  public var centerY: Float = 0
  public var travel: Float = 1
  public var reverseX = false
  public var reverseY = false
  public init() {}
  public var valid: Bool {
    abs(centerX) <= 0.35 && abs(centerY) <= 0.35 && (0.4...1).contains(travel)
  }
  public func adjusted(_ x: Float, _ y: Float) -> (Float, Float) {
    guard valid, x.isFinite, y.isFinite else { return (0, 0) }
    func axis(_ value: Float, _ center: Float, _ reverse: Bool) -> Float {
      let offset = value - center
      let span = offset < 0 ? 1 + center : 1 - center
      return min(1, max(-1, offset / (travel * span))) * (reverse ? -1 : 1)
    }
    return (axis(x, centerX, reverseX), axis(y, centerY, reverseY))
  }
}
extension Joystick {
  public mutating func calibrate(_ trim: StickTrim) { (x, y) = trim.adjusted(x, y) }
}

public enum KeypadLayer {
  /// Clockwise D-pad, four face buttons, shoulders, then right stick left/right.
  public static func key(_ buttons: [Bool]) -> Int {
    guard buttons.count == 12, let index = buttons.firstIndex(of: true),
      buttons.lastIndex(of: true) == index
    else { return -1 }
    return [1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 10, 11][index]
  }
}
