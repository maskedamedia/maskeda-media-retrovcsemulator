import Foundation

public enum AudioMeter {
  public static func measure(_ stereo: [Int16], rate: Double) -> [Double] {
    var values = [Double](repeating: 0, count: 14)
    guard rate > 0, rate.isFinite, stereo.count >= 4, stereo.count.isMultiple(of: 2) else {
      return values
    }
    for (i, x) in stereo.enumerated() {
      values[12 + i % 2] = max(values[12 + i % 2], abs(Double(x)) / 32768)
    }
    let count = min(2048, stereo.count / 2)
    for k in 0..<12 {
      let coef = 2 * cos(2 * Double.pi * 60 * pow(2, Double(k) * 0.67) / rate)
      var a = 0.0
      var b = 0.0
      for i in 0..<count {
        let x = (Double(stereo[i * 2]) + Double(stereo[i * 2 + 1])) / 65536
        let next = x + coef * a - b
        b = a
        a = next
      }
      let power = max(0, a * a + b * b - coef * a * b)
      values[k] = min(1, max(0, 1 + 20 * log10(max(1e-6, 2 * sqrt(power) / Double(count))) / 65))
    }
    return values
  }
}
