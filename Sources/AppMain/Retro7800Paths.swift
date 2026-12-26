import EmulatorCore
import Foundation

enum Retro7800Paths {
  struct ROMItem: Hashable, Codable, Sendable {
    let path: String
    let relativePath: String
    let detected: ConsoleSystem?
    var console: ConsoleSystem? {
      detected
        ?? ConsoleSystem(rawValue: UserDefaults.standard.string(forKey: "console." + path) ?? "")
    }

    let name: String
    let title: String
    let edition, variant, shelfRegion: String
    let folder: String
    let year, publisher, coverName: String

    init(path: String, relativePath: String) {
      self.path = path
      detected = ConsoleSystem.identified(URL(fileURLWithPath: path, isDirectory: false))
      self.relativePath = relativePath
      let file = path as NSString
      name = file.lastPathComponent
      folder = (file.deletingLastPathComponent as NSString).lastPathComponent
      let stem = (name as NSString).deletingPathExtension
      let suffix = stem.range(
        of: #" (?:\((?:[12][0-9xX]{3}|Prototype|PAL|NTSC|CC2 Hack)[^)]*\)|\[[^\]]+\])"#,
        options: .regularExpression)
      if let suffix, suffix.lowerBound != stem.startIndex {
        title = String(stem[..<suffix.lowerBound])
        edition = String(stem[suffix.lowerBound...].dropFirst())
      } else {
        title = stem.isEmpty ? name : stem
        edition = ""
      }
      let fields = edition.split(separator: "(").compactMap {
        $0.split(separator: ")").first.map(String.init)
      }
      year = fields.first.flatMap { $0.count == 4 && Int($0) != nil ? $0 : nil } ?? ""
      publisher =
        !year.isEmpty && fields.count > 1
          && !["Prototype", "PAL", "NTSC", "Demo", "Hack"].contains(fields[1]) ? fields[1] : ""
      shelfRegion = ["NTSCVideo": "NTSC", "PALVideo": "PAL"][folder] ?? folder
      var tags = edition
      for field in [year, publisher, shelfRegion] where !field.isEmpty {
        tags = tags.replacingOccurrences(of: "(\(field))", with: "")
      }
      variant = tags.replacingOccurrences(of: "[!]", with: "")
        .replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        .split(separator: " ").joined(separator: " ")
      let slug = title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(
        separator: "-")
      let aliases = [
        "mean-18-golf": "mean-18-ultimate-golf",
        "pole-position-ii": "pole-position-ii-b",
        "tomcat-the-f-14": "tomcat-the-f-14-fighter-simulator",
      ]
      let canonical = slug == "mario-brothers" ? "mario-bros" : slug
      coverName = (detected == .proSystem ? aliases[slug] ?? canonical : canonical) + ".png"
    }
  }

  private enum DefaultsKey: String {
    case romDirectoryPath
    case systemDirectoryPath
    case saveDirectoryPath
    case logDirectoryPath
    case selectedROMPath
  }

  struct Directories {
    let root: URL
    let roms: URL
    let system: URL
    let save: URL
    let logs: URL
  }

  static func ensureDefaultDirectoriesExist() {
    let fileManager = FileManager.default
    let directories = savedDirectories()
    let standard = defaultDirectories().roms
    if directories.roms.standardizedFileURL == standard.standardizedFileURL {
      for system in ConsoleSystem.allCases {
        try? fileManager.createDirectory(
          at: standard.appendingPathComponent(system.manufacturer, isDirectory: true)
            .appendingPathComponent(system.rawValue, isDirectory: true),
          withIntermediateDirectories: true)
      }
    } else {
      try? fileManager.createDirectory(at: directories.roms, withIntermediateDirectories: true)
    }
    try? fileManager.createDirectory(
      at: directories.system,
      withIntermediateDirectories: true
    )
    try? fileManager.createDirectory(
      at: directories.save,
      withIntermediateDirectories: true
    )
    try? fileManager.createDirectory(
      at: directories.logs,
      withIntermediateDirectories: true
    )
  }

  static func savedDirectories() -> Directories {
    let defaults = UserDefaults.standard
    let fallback = defaultDirectories()
    return Directories(
      root: fallback.root,
      roms: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.romDirectoryPath.rawValue)
          ?? fallback.roms.path,
        isDirectory: true
      ),
      system: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.systemDirectoryPath.rawValue)
          ?? fallback.system.path,
        isDirectory: true
      ),
      save: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.saveDirectoryPath.rawValue)
          ?? fallback.save.path,
        isDirectory: true
      ),
      logs: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.logDirectoryPath.rawValue)
          ?? fallback.logs.path,
        isDirectory: true
      )
    )
  }

  static func defaultOpenDirectoryURL() -> URL {
    let defaults = UserDefaults.standard
    if let selectedROMPath = defaults.string(forKey: DefaultsKey.selectedROMPath.rawValue),
      selectedROMPath.isEmpty == false
    {
      let selectedURL = URL(fileURLWithPath: selectedROMPath)
      let directoryURL = selectedURL.deletingLastPathComponent()
      if FileManager.default.fileExists(atPath: directoryURL.path) {
        return directoryURL
      }
    }

    return savedDirectories().roms
  }

  static func selectedROMURL() -> URL? {
    guard
      let selectedROMPath = UserDefaults.standard.string(
        forKey: DefaultsKey.selectedROMPath.rawValue),
      selectedROMPath.isEmpty == false
    else {
      return nil
    }

    let url = URL(fileURLWithPath: selectedROMPath)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  static func roots() -> [URL] {
    let extra = UserDefaults.standard.stringArray(forKey: "library.folders") ?? []
    return [savedDirectories().roms] + extra.map { URL(fileURLWithPath: $0, isDirectory: true) }
  }
  static func availableROMs() -> [ROMItem] {
    let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("com.maskeda.retrovcs")
    if let dir {
      try? FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let index =
      roots().first?.path == "/dev/null"
      ? nil : dir.flatMap { CollectionIndex($0.appendingPathComponent("library-v1.sqlite")) }
    var seen = Set<String>()
    let games = roots()
      .flatMap { recursiveROMItems(rootURL: $0, index: index) }
      .filter { seen.insert($0.path).inserted }
      .sorted {
        if $0.name == $1.name { return $0.relativePath < $1.relativePath }
        return $0.name.localizedStandardCompare($1.name) == .orderedAscending
      }
    index?.finish(paths: games.map { $0.path })
    return games
  }

  static func rememberLoadedROM(at url: URL) {
    let defaults = UserDefaults.standard
    defaults.set(url.path, forKey: DefaultsKey.selectedROMPath.rawValue)
  }

  static func rememberROMDirectory(at url: URL) {
    UserDefaults.standard.set(url.path, forKey: DefaultsKey.romDirectoryPath.rawValue)
  }

  private static func defaultDirectories() -> Directories {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let documents = home.appendingPathComponent("Documents", isDirectory: true)
    let current = documents.appendingPathComponent("RetroVCS Emulator", isDirectory: true)
    let legacy = documents.appendingPathComponent("Retro7800", isDirectory: true)
    // Keep an existing library intact until its path-based data has been migrated.
    let files = FileManager.default
    let root =
      !files.fileExists(atPath: current.path) && files.fileExists(atPath: legacy.path)
      ? legacy : current
    return Directories(
      root: root,
      roms: root.appendingPathComponent("ROMs", isDirectory: true),
      system: root.appendingPathComponent("System", isDirectory: true),
      save: root.appendingPathComponent("Save", isDirectory: true),
      logs: root.appendingPathComponent("Logs", isDirectory: true)
    )
  }

  private static let supportedROMExtensions: Set<String> = [
    "a26", "a52", "a78", "nes", "bin", "rom", "zip",
  ]

  private static func recursiveROMItems(rootURL: URL, index: CollectionIndex?) -> [ROMItem] {
    let fileManager = FileManager.default
    guard
      let enumerator = fileManager.enumerator(
        at: rootURL,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }

    var roms: [ROMItem] = []
    for case let url as URL in enumerator {
      if url.lastPathComponent == "8-bit",
        url.deletingLastPathComponent().lastPathComponent == "Atari"
      {
        enumerator.skipDescendants()
        continue
      }
      guard supportedROMExtensions.contains(url.pathExtension.lowercased()),
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      else {
        continue
      }

      let relativePath = url.path.replacingOccurrences(of: rootURL.path + "/", with: "")
      if let data = index?.get(url.path),
        let item = try? JSONDecoder().decode(ROMItem.self, from: data),
        item.path == url.path, item.relativePath == relativePath,
        item.detected == ConsoleSystem.identified(url),
        !item.coverName.contains("/"), item.coverName.hasSuffix(".png")
      {
        roms.append(item)
      } else {
        let item = ROMItem(path: url.path, relativePath: relativePath)
        if let index, let data = try? JSONEncoder().encode(item) { index.put(url.path, data: data) }
        roms.append(item)
      }
    }
    return roms
  }
}
