import AppKit
import EmulatorCore

@MainActor
enum Updates {
  private static var checking = false
  static func check(automatic: Bool = false) {
    guard !checking,
      let endpoint = URL(
        string:
          "https://api.github.com/repos/maskedamedia/maskeda-media-retrovcsemulator/releases?per_page=20"
      ),
      let page = URL(
        string: "https://github.com/maskedamedia/maskeda-media-retrovcsemulator/releases")
    else { return }
    let defaults = UserDefaults.standard
    if automatic {
      guard defaults.bool(forKey: "automaticUpdates"),
        Date().timeIntervalSince1970 - defaults.double(forKey: "lastReleaseCheck") >= 86400
      else { return }
    }
    checking = true
    Task {
      defer { checking = false }
      let alert = NSAlert()
      do {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(
          for: URLRequest(url: endpoint, timeoutInterval: 12))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000,
          let latest = try ReleaseVersion.latest(in: data)
        else { throw URLError(.badServerResponse) }
        defaults.set(Date().timeIntervalSince1970, forKey: "lastReleaseCheck")
        let installed = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        if ReleaseVersion.isBuild(installed), installed >= latest {
          if automatic { return }
          alert.messageText = "No newer release found"
        } else {
          alert.messageText = "RetroVCS Emulator \(latest) is available"
        }
        alert.informativeText =
          "GitHub releases include public previews. Review the release notes before installing."
        alert.addButton(withTitle: "View Releases")
        alert.addButton(withTitle: "Close")
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
      } catch {
        if automatic { return }
        alert.messageText = "Could not check GitHub for updates"
        alert.informativeText = error.localizedDescription
        alert.runModal()
      }
    }
  }
}
