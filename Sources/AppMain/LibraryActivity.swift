import Foundation

@MainActor
final class LibraryActivity {
  static let shared = LibraryActivity()
  private let defaults: UserDefaults
  private var favorites: Set<String>
  private var times: [String: Double]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    favorites = Set(defaults.stringArray(forKey: "library.favorites") ?? [])
    times = defaults.dictionary(forKey: "library.seconds") as? [String: Double] ?? [:]
  }

  func favorite(_ path: String) -> Bool { favorites.contains(path) }
  func toggle(_ path: String) {
    if !favorites.insert(path).inserted { favorites.remove(path) }
    defaults.set(Array(favorites), forKey: "library.favorites")
  }

  func add(_ seconds: Double, path: String) {
    guard seconds.isFinite, seconds > 0 else { return }
    times[path, default: 0] += seconds
    defaults.set(times, forKey: "library.seconds")
  }

  func seconds(_ path: String) -> Double { times[path] ?? 0 }
  func playTime(_ path: String) -> String {
    guard let seconds = times[path], seconds.isFinite, seconds > 0 else { return "—" }
    if seconds < 60 { return "<1 min" }
    let minutes = Int(min(seconds / 60, 100_000_000))
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)m"
  }

  func merge(favorites incoming: [String], times history: [String: Double]) {
    favorites.formUnion(incoming)
    times.merge(history.filter { $0.value.isFinite && $0.value >= 0 }) { existing, _ in existing }
    defaults.set(Array(favorites), forKey: "library.favorites")
    defaults.set(times, forKey: "library.seconds")
  }
  func clearHistory() {
    times.removeAll()
    defaults.removeObject(forKey: "library.seconds")
  }
}
