import Foundation

public struct PeakBand: Codable, Equatable, Sendable {
  public var hz: Double
  public var gain = 0.0, q = 1.0
  public init(hz: Double) { self.hz = hz }
}
public struct StudioTone: Codable, Equatable, Sendable {
  public var bands = [90.0, 320, 1000, 3300, 8200].map { PeakBand(hz: $0) }
  public var automaticLevel: Bool?
  public var compression = 0.0, crossfeed = 0.0, drive = 0.0, ceiling = 1.0, tia = 1.0, pokey = 1.0
  public init() {}
}
struct PeakFilter {
  var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
  var z1 = SIMD2<Double>.zero, z2 = SIMD2<Double>.zero
  init(_ band: PeakBand, rate: Double) {
    let a = pow(10, min(12, max(-12, band.gain)) / 40)
    let w = 2 * Double.pi * min(rate * 0.45, max(30, band.hz)) / rate
    let alpha = sin(w) / (2 * min(8, max(0.3, band.q)))
    let scale = 1 / (1 + alpha / a)
    b0 = (1 + alpha * a) * scale
    a1 = -2 * cos(w) * scale
    b1 = a1
    b2 = (1 - alpha * a) * scale
    a2 = (1 - alpha / a) * scale
  }
  mutating func run(_ x: SIMD2<Double>) -> SIMD2<Double> {
    let y = x * b0 + z1
    z1 = x * b1 - y * a1 + z2
    z2 = x * b2 - y * a2
    return y
  }
}

struct Dynamics {
  private var filters: [PeakFilter] = []
  private var tone = StudioTone()
  private var rate = 0.0
  private var envelope = 0.0
  private var cross = 0.0
  private var gain = 1.0
  mutating func update(_ value: StudioTone, rate: Double) {
    if value.bands != tone.bands || self.rate != rate {
      filters = value.bands.prefix(5).filter { $0.gain != 0 }.map { PeakFilter($0, rate: rate) }
      self.rate = rate
    }
    tone = value
  }
  mutating func mix(_ l: inout Double, _ r: inout Double) {
    var pair = SIMD2(l, r)
    for i in filters.indices { pair = filters[i].run(pair) }
    let blend = min(1, max(0, tone.crossfeed))
    cross += 0.14 * ((pair.x - pair.y) * 0.36 * blend - cross)
    l = pair.x - cross
    r = pair.y + cross
    let drive = min(1, max(0, tone.drive))
    if drive > 0 {
      l += drive * (tanh(l * 2) * 0.7 - l)
      r += drive * (tanh(r * 2) * 0.7 - r)
    }
    let peak = max(abs(l), abs(r))
    envelope += (peak - envelope) * (peak > envelope ? 0.012 : 0.00035)
    if tone.automaticLevel == true {
      let target = envelope < 0.004 ? 1 : min(2, max(0.4, 0.42 / envelope))
      gain += (target - gain) * (target < gain ? 0.0015 : 0.000045)
      l *= gain
      r *= gain
    } else {
      gain = 1
    }
    let amount = min(1, max(0, tone.compression))
    if amount > 0 && envelope > 0.18 {
      let gain = pow(0.18 / envelope, 0.75 * amount)
      l *= gain
      r *= gain
    }
    let ceiling = min(1, max(0.25, tone.ceiling))
    let scale = ceiling / max(ceiling, abs(l), abs(r))
    l *= scale
    r *= scale
  }
}
