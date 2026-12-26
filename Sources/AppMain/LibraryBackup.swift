import AppKit
import EmulatorCore
import Foundation

@MainActor enum LibraryBackup {
  private static func locations(_ dirs: Retro7800Paths.Directories) -> [(String, URL, String)] {
    [
      (
        "Save", dirs.save,
        #"^[0-9a-f]{64}(\.srm|--?[01]-(auto|slot-[1-9])\.(r78(\.png|\.bak|\.v1)?|recovery))$"#
      ),
      (
        "Artwork", dirs.root.appendingPathComponent("Artwork"), #"^[0-9a-f]{64}-(cover|play)\.png$"#
      ),
    ]
  }
  static func choose() {
    let panel = NSOpenPanel()
    panel.prompt = "Back Up Here"
    panel.message =
      "Create a private copy of saves, artwork, game details and settings. It includes local file paths and excludes ROMs and firmware."
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    if panel.runModal() == .OK, let destination = panel.url {
      do { NSWorkspace.shared.activateFileViewerSelecting([try create(in: destination)]) } catch {
        NSAlert(error: error).runModal()
      }
    }
  }

  static func create(in destination: URL) throws -> URL {
    let fm = FileManager.default
    let dirs = Retro7800Paths.savedDirectories()
    let backup = destination.appendingPathComponent(
      "RetroVCS Emulator Backup " + UUID().uuidString.prefix(8), isDirectory: true)
    try fm.createDirectory(at: backup, withIntermediateDirectories: false)
    let defaults = UserDefaults.standard.dictionaryRepresentation()
    let allowed = [
      "library.favorites", "library.seconds", "recentGames", "slot.names", "savedMediaPresets",
      "catalog.details", "playbackSettings.v1", "startup.reopen", "startup.fullscreen",
    ]
    let entries = defaults.filter {
      allowed.contains($0.key) || $0.key.hasPrefix("startup.") || $0.key == "library.showDecks"
        || $0.key.hasPrefix("playbackSettings.v2.")
        || $0.key.hasPrefix("savedMediaPresets.") || $0.key.hasPrefix("controller.models")
        || $0.key.hasPrefix("gameProfile.v1.") || $0.key.hasPrefix("resume.")
        || $0.key.hasPrefix("console.")
    }
    let data = try PropertyListSerialization.data(
      fromPropertyList: entries, format: .binary, options: 0)
    try data.write(to: backup.appendingPathComponent("Catalog.plist"), options: .atomic)
    for (folder, source, pattern) in locations(dirs) {
      guard fm.fileExists(atPath: source.path) else { continue }
      let target = backup.appendingPathComponent(folder, isDirectory: true)
      try fm.createDirectory(at: target, withIntermediateDirectories: false)
      for file in try fm.contentsOfDirectory(
        at: source, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      {
        guard file.lastPathComponent.range(of: pattern, options: .regularExpression) != nil else {
          continue
        }
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        if attrs.isRegularFile == true && attrs.isSymbolicLink != true {
          try fm.copyItem(at: file, to: target.appendingPathComponent(file.lastPathComponent))
        }
      }
    }
    try Data(
      "Choose File > Restore Missing Items in the library. Catalog.plist contains local paths. Restore playback preferences separately through settings import. Game files and firmware are excluded.\n"
        .utf8
    ).write(to: backup.appendingPathComponent("Restore.txt"), options: .atomic)
    return backup
  }
}

extension LibraryBackup {
  static func restoreMissing() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "Select Backup"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let alert = NSAlert()
    alert.messageText = "Restore missing library items?"
    alert.informativeText =
      "Only choose a backup you trust. Adds missing saves, artwork, game details, labels, favorites and play times. Existing files and settings stay in place."
    alert.addButton(withTitle: "Restore Missing Items")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do {
      let count = try restore(from: url, dirs: Retro7800Paths.savedDirectories())
      Preferences.shared.foldersChanged?()
      let report = NSAlert()
      report.messageText = "Library merged"
      report.informativeText = "Copied \(count) missing files. Existing entries took priority."
      report.runModal()
    } catch { NSAlert(error: error).runModal() }
  }

  static func restore(from backup: URL, dirs: Retro7800Paths.Directories) throws -> Int {
    let fm = FileManager.default
    let meta = backup.appendingPathComponent("Catalog.plist")
    let attrs = try meta.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
    ])
    guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, let size = attrs.fileSize,
      size <= 16_777_216,
      let values = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: meta), format: nil) as? [String: Any]
    else { throw CocoaError(.fileReadCorruptFile) }
    let details =
      try (values["catalog.details"] as? Data).map {
        try JSONDecoder().decode([String: GameDetails].self, from: $0)
      } ?? [:]
    var count = 0
    for (folder, target, pattern) in locations(dirs) {
      let source = backup.appendingPathComponent(folder, isDirectory: true)
      guard fm.fileExists(atPath: source.path) else { continue }
      let dir = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard dir.isDirectory == true, dir.isSymbolicLink != true else {
        throw CocoaError(.fileReadCorruptFile)
      }
      try fm.createDirectory(at: target, withIntermediateDirectories: true)
      let entries = try fm.contentsOfDirectory(
        at: source,
        includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      let originals = Set(try fm.contentsOfDirectory(atPath: target.path))
      for file in entries {
        let name = file.lastPathComponent
        guard name.range(of: pattern, options: .regularExpression) != nil else { continue }
        let output = target.appendingPathComponent(name)
        guard !fm.fileExists(atPath: output.path) else { continue }
        let attrs = try file.resourceValues(forKeys: [
          .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, let size = attrs.fileSize,
          size > 0, size <= (name.hasSuffix(".png") ? 8_388_608 : 1_048_576)
        else { continue }
        if name.hasSuffix(".r78.png")
          && originals.contains(output.deletingPathExtension().lastPathComponent)
        {
          continue
        }
        try fm.copyItem(at: file, to: output)
        count += 1
      }
    }
    let defaults = UserDefaults.standard
    for (key, item) in values where key.hasPrefix("console.") && defaults.object(forKey: key) == nil
    {
      if let system = item as? String, ConsoleSystem(rawValue: system) != nil {
        defaults.set(system, forKey: key)
      }
    }
    var names = defaults.dictionary(forKey: "slot.names") as? [String: String] ?? [:]
    names.merge(values["slot.names"] as? [String: String] ?? [:]) { existing, _ in existing }
    defaults.set(names, forKey: "slot.names")
    for (key, item) in values where key.hasPrefix("resume.") && defaults.object(forKey: key) == nil
    {
      if let name = item as? String,
        name.range(of: #"^[0-9a-f]{64}--?[01]-auto\.r78$"#, options: .regularExpression) != nil
      {
        defaults.set(name, forKey: key)
      }
    }
    Catalog.shared.entries.merge(details) { existing, _ in existing }
    LibraryActivity.shared.merge(
      favorites: values["library.favorites"] as? [String] ?? [],
      times: values["library.seconds"] as? [String: Double] ?? [:])
    return count
  }
}
