import AppKit
import CryptoKit
import EmulatorCore
import SwiftUI
import UniformTypeIdentifiers

struct GameDetails: Codable {
  var title = "", year = "", publisher = "", genre = "", notes = "", collections = "", score = ""
  var record: GameRecord?
  var tags: [String] {
    collections.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter {
      !$0.isEmpty
    }
  }
  var searchable: String {
    let fields = [title, year, publisher, genre, notes, collections]
    guard let record else { return fields.joined(separator: " ") }
    return
      (fields + [
        record.region, record.developer, record.release, record.category, record.peripherals,
        record.status,
      ]).joined(separator: " ")
  }
}

/// Index title-based covers by system. Older flat collections belong to the 7800.
struct BoxCovers {
  private var index: [ConsoleSystem: [String: URL]] = [:]

  init() {}

  init(
    folder: URL,
    names: (URL) -> [String] = {
      (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []
    }
  ) {
    func add(_ directory: URL, to system: ConsoleSystem) {
      for name in names(directory) where name.hasSuffix(".png") {
        index[system, default: [:]][name] = directory.appendingPathComponent(
          name, isDirectory: false)
      }
    }
    add(folder, to: .proSystem)
    for system in ConsoleSystem.allCases {
      add(
        folder.appendingPathComponent(system.manufacturer, isDirectory: true)
          .appendingPathComponent(system.rawValue, isDirectory: true), to: system)
    }
  }

  func cover(for item: Retro7800Paths.ROMItem) -> URL? {
    guard let system = item.console else { return nil }
    return index[system]?[item.coverName]
  }
}

@MainActor final class Catalog: ObservableObject {
  static let shared = Catalog()
  @Published var entries: [String: GameDetails] {
    didSet {
      searchKeys.removeAll()
      packURLs.removeAll()
      packMisses.removeAll()
      if let data = try? JSONEncoder().encode(entries) {
        defaults.set(data, forKey: "catalog.details")
      }
    }
  }
  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard, artworkFolder: URL? = nil) {
    self.defaults = defaults
    hiddenCovers = Set(defaults.stringArray(forKey: "artwork.hidden") ?? [])
    entries =
      (try? JSONDecoder().decode(
        [String: GameDetails].self,
        from: defaults.data(forKey: "catalog.details") ?? Data())) ?? [:]
    if let artworkFolder {
      directory = artworkFolder
      files = Set((try? FileManager.default.contentsOfDirectory(atPath: artworkFolder.path)) ?? [])
    }
  }
  private(set) var revision = 0
  private lazy var directory = Retro7800Paths.savedDirectories().root
    .appendingPathComponent("Artwork", isDirectory: true)
  private var files = Set<String>()

  private var previews = Set<String>()
  private var boxes = BoxCovers()
  @Published private(set) var nesPack = NESCoverPack(entries: [], index: [:])
  private var packJob: Task<Void, Never>?
  private var packURLs: [String: URL] = [:]
  private var packMisses = Set<String>()

  func loadNESPack(_ folder: URL = NESCoverPack.folder, remember: Bool = false) {
    packJob?.cancel()
    packJob = Task {
      let pack = await Task.detached(priority: .utility) { NESCoverPack.scan(folder) }.value
      guard !Task.isCancelled else { return }
      if remember {
        guard !pack.entries.isEmpty else {
          let alert = NSAlert()
          alert.messageText = "No NES covers found"
          alert.informativeText = "Choose the folder containing the PNG files directly."
          alert.runModal()
          return
        }
        defaults.set(folder.path, forKey: NESCoverPack.folderKey)
      }
      packURLs.removeAll()
      packMisses.removeAll()
      revision &+= 1
      nesPack = pack
    }
  }

  func chooseNESPack() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.message =
      "Choose the folder of NES USA cover PNGs. Keep it in place for automatic matching."
    if panel.runModal() == .OK, let folder = panel.url { loadNESPack(folder, remember: true) }
  }
  private var boxFolder: URL { directory.appendingPathComponent("Boxes", isDirectory: true) }

  func details(_ item: Retro7800Paths.ROMItem) -> GameDetails {
    if let info = entries[item.path] { return info }
    var info = GameDetails()
    info.title = item.title
    info.publisher = item.publisher
    info.year = item.year
    return info
  }
  private var searchKeys: [String: String] = [:]
  func artworkKey(_ item: Retro7800Paths.ROMItem) -> String {
    if let cached = searchKeys[item.path] { return cached }
    let value = CoverListing.key(title(item))
    searchKeys[item.path] = value
    return value
  }
  private var keys: [String: String] = [:]
  private var hiddenCovers: Set<String>

  func hidden(_ item: Retro7800Paths.ROMItem) -> Bool {
    hiddenCovers.contains(key(item.path))
  }

  func toggleCover(_ item: Retro7800Paths.ROMItem) {
    let id = key(item.path)
    if !hiddenCovers.insert(id).inserted { hiddenCovers.remove(id) }
    defaults.set(Array(hiddenCovers), forKey: "artwork.hidden")
    objectWillChange.send()
  }
  @Published private(set) var progress = ""

  func generate(_ games: [Retro7800Paths.ROMItem]) {
    guard progress.isEmpty, let executable = Bundle.main.executableURL else { return }
    let paths = games.map(\.path)
    progress = "Starting…"
    Task {
      defer { progress = "" }
      for start in stride(from: 0, to: paths.count, by: 12) {
        let batch = Array(paths[start..<min(start + 12, paths.count)])
        progress = "\(start) of \(paths.count)"
        await Task.detached(priority: .utility) {
          let worker = Process()
          worker.executableURL = executable
          worker.arguments = ["--title-pictures"] + batch
          worker.qualityOfService = .utility
          do {
            try worker.run()
            worker.waitUntilExit()
          } catch { return }
        }.value
        reloadArtwork()
      }
    }
  }

  func reloadArtwork() {
    boxes = BoxCovers(folder: boxFolder)
    loadNESPack()
    previews = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: TitlePictures.directory.path)) ?? [])
    revision &+= 1
    files = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
  }

  func title(_ item: Retro7800Paths.ROMItem) -> String {
    guard let edited = entries[item.path]?.title.trimmingCharacters(in: .whitespacesAndNewlines),
      !edited.isEmpty
    else { return item.title }
    return edited
  }

  func artwork(_ path: String, custom: Bool) -> URL {
    let key = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    return directory.appendingPathComponent(key + (custom ? "-cover.png" : "-play.png"))
  }
  func assign(_ png: Data, entry: CoverListing, to item: Retro7800Paths.ROMItem) throws -> Bool {
    guard item.console == entry.system, !hidden(item), coverURL(item) == nil,
      CoverListing.key(title(item)) == entry.titleKey,
      FileManager.default.fileExists(atPath: item.path)
    else { return false }
    let url = artwork(item.path, custom: true)
    guard !FileManager.default.fileExists(atPath: url.path) else { return false }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // Publish only complete files and never replace a concurrent manual assignment.
    let staging = directory.appendingPathComponent("." + UUID().uuidString)
    try png.write(to: staging, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: staging) }
    try FileManager.default.moveItem(at: staging, to: url)
    defaults.set(entry.id, forKey: "artwork.gallery." + url.lastPathComponent)
    files.insert(url.lastPathComponent)
    // The batch refreshes the grid once per shared image.
    return true
  }

  func save(_ png: Data, path: String, custom: Bool, galleryID: Int? = nil) throws {
    let url = artwork(path, custom: custom)
    let fm = FileManager.default
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    if custom && fm.fileExists(atPath: url.path) {
      let old = directory.appendingPathComponent("Previous Covers", isDirectory: true)
      try fm.createDirectory(at: old, withIntermediateDirectories: true)
      try fm.copyItem(
        at: url, to: old.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent))
    }
    try png.write(to: url, options: .atomic)
    if custom {
      if entries[path]?.record?.media["Front cover"] != nil {
        entries[path]?.record?.media["Front cover"] = nil
      }
      if hiddenCovers.remove(key(path)) != nil {
        defaults.set(Array(hiddenCovers), forKey: "artwork.hidden")
      }
      defaults.set(galleryID, forKey: "artwork.gallery." + url.lastPathComponent)
    }
    files.insert(url.lastPathComponent)
    revision &+= 1
    objectWillChange.send()
  }

  private func key(_ path: String) -> String {
    if let key = keys[path] { return key }
    let key = TitlePictures.file(path).deletingPathExtension().lastPathComponent
    keys[path] = key
    return key
  }

  func coverURL(_ item: Retro7800Paths.ROMItem) -> URL? {
    guard !hidden(item) else { return nil }
    if let path = entries[item.path]?.record?.media["Front cover"], path.hasPrefix("/"),
      ["png", "jpg", "jpeg", "tif", "tiff", "heic"].contains(
        (path as NSString).pathExtension.lowercased()),
      FileManager.default.isReadableFile(atPath: path)
    {
      return URL(fileURLWithPath: path)
    }
    let name = key(item.path) + "-cover.png"
    if files.contains(name) { return directory.appendingPathComponent(name, isDirectory: false) }
    if let url = boxes.cover(for: item) { return url }
    guard item.console == .nes else { return nil }
    if let url = packURLs[item.path] { return url }
    guard !packMisses.contains(item.path) else { return nil }
    guard NESCoverPack.eligible(item), let url = nesPack.automatic(NESCoverPack.key(title(item)))
    else {
      packMisses.insert(item.path)
      return nil
    }
    packURLs[item.path] = url
    return url
  }

  func previewURL(_ item: Retro7800Paths.ROMItem) -> URL? {
    let id = key(item.path)
    if previews.contains(id + ".png") {
      return TitlePictures.directory.appendingPathComponent(id + ".png", isDirectory: false)
    }
    let name = id + "-play.png"
    return files.contains(name) ? directory.appendingPathComponent(name, isDirectory: false) : nil
  }

  func source(_ item: Retro7800Paths.ROMItem) -> String {
    if hidden(item) { return "Cover hidden" }
    if let url = coverURL(item) {
      if entries[item.path]?.record?.media["Front cover"] == url.path {
        return "Linked front cover"
      }
      if packURLs[item.path] == url { return "NES USA cover pack / " + url.lastPathComponent }
      if url.deletingLastPathComponent().path != directory.path {
        return "Local box folder / " + url.lastPathComponent
      }
      let id = defaults.integer(forKey: "artwork.gallery." + url.lastPathComponent)
      if id < 0 { return "Libretro box art" }
      return id > 0 ? "Arcade Artwork #\(id)" : "Locally assigned cover"
    }
    guard let url = previewURL(item) else { return "Title card" }
    return url.lastPathComponent.hasSuffix("-play.png")
      ? "Gameplay screenshot" : "Generated preview"
  }

  @discardableResult func importCover(_ path: String) -> Bool {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
    guard panel.runModal() == .OK, let url = panel.url else { return false }
    do {
      try importCover(path, from: url)
      return true
    } catch {
      NSAlert(error: error).runModal()
      return false
    }
  }

  func importCover(_ path: String, from url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 640,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileReadCorruptFile) }
    try save(data, path: path, custom: true)
  }

  func hasImportedCover(_ path: String) -> Bool {
    files.contains(artwork(path, custom: true).lastPathComponent)
  }

  func removeImportedCover(_ item: Retro7800Paths.ROMItem) throws {
    let url = artwork(item.path, custom: true)
    let previous = directory.appendingPathComponent("Previous Covers", isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: previous, withIntermediateDirectories: true)
    try fm.moveItem(
      at: url, to: previous.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent))
    files.remove(url.lastPathComponent)
    defaults.removeObject(forKey: "artwork.gallery." + url.lastPathComponent)
    revision &+= 1
    objectWillChange.send()
  }
}

// Serialize ImageIO work outside the main actor. Scrolling cancels queued cards.
private actor CoverDecoder {
  static let shared = CoverDecoder()
  private let cache = NSCache<NSString, CGImage>()

  func thumbnail(_ url: URL, revision: Int) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let key = "\(revision):\(url.path)" as NSString
    if let image = cache.object(forKey: key) { return image }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 480,
          kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { return nil }
    cache.totalCostLimit = 32 * 1024 * 1024
    cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }
}

struct Cover: View {
  let url: URL
  let revision: Int
  @State private var picture: CGImage?
  var body: some View {
    Color.clear.overlay {
      if let picture {
        Image(decorative: picture, scale: 1).resizable().scaledToFit()
      } else {
        Image(systemName: "gamecontroller.fill").foregroundStyle(.white)
      }
    }.task(id: "\(revision):\(url.path)") {
      let result = await CoverDecoder.shared.thumbnail(url, revision: revision)
      if !Task.isCancelled { picture = result }
    }
  }
}

struct GameShelf: View {
  typealias Item = Retro7800Paths.ROMItem
  let games: [Item]
  let select: (String, Bool) -> Void
  let play: (String, Bool) -> Void
  let refresh: () -> Void
  @ObservedObject private var catalog = Catalog.shared
  @State private var collection = ""
  @State private var duplicates: Set<String> = []
  @State private var scanning = false
  @State private var onlyCopies = false
  @State private var findItem: Item?
  @ObservedObject private var assignments = CoverAssignments.shared
  @State private var batch: CoverBatch?
  @State private var libretro = false
  @State private var fallback = false
  @State private var listings: [CoverListing] = []
  @State private var matching = false
  @State private var matches: Set<String>?
  @State private var onlyMatches = false
  @State private var lookupFailed = false
  @State private var editPath = ""
  @AppStorage("library.groupEditions") private var groupEditions = false
  @AppStorage("library.thumbnail") private var thumb = 155
  @AppStorage("library.recentStrip") private var showRecent = true
  @AppStorage("library.artTools") private var artTools = true
  @AppStorage("library.duplicateTools") private var duplicateTools = true
  @State private var duplicateGroups: [String: [String]] = [:]
  private var cardWidth: CGFloat { CGFloat(min(260, max(110, thumb))) }
  private func groupKey(_ item: Item) -> String { kind(item) + "|" + Edition.group(title(item)) }
  private func kind(_ item: Item) -> String {
    let value = catalog.entries[item.path]?.record?.category ?? "Automatic"
    return value == "Automatic" ? Edition.classification(item.relativePath) : value
  }
  @State private var smart = "All Games"
  @State private var order = "Library"
  private let sorts = [
    "Library", "Title", "Year", "Publisher", "Genre", "Most Played", "Recently Played",
  ]
  private let filters =
    [
      "All Games", "Unplayed", "With Scores", "Playing", "Completed", "Backlog", "Top Rated",
      "With Notes", "Needs Testing", "Missing Artwork", "NTSC", "PAL",
    ] + GameRecord.kinds
  private var tags: [String] {
    guard !catalog.entries.isEmpty else { return [] }
    return Set(games.flatMap { catalog.entries[$0.path]?.tags ?? [] }).sorted()
  }
  private func match(_ item: Item) -> Bool {
    guard let matches else { return false }
    return matches.contains(catalog.artworkKey(item))
  }

  private func checkCatalog(_ system: ConsoleSystem, useLibretro: Bool = false) {
    libretro = useLibretro
    fallback = false
    matches = nil
    onlyMatches = false
    listings = []
    matching = true
    lookupFailed = false
    Task {
      defer { matching = false }
      do {
        let list = try await CoverDirectory.shared.listings(for: system, libretro: useLibretro)
        listings = list
        matches = Set(list.map(\.titleKey))
      } catch { lookupFailed = true }
    }
  }

  private var filtered: [Item] {
    let items =
      collection.isEmpty && !onlyCopies && smart == "All Games"
      ? games
      : games.filter { item in
        guard
          (collection.isEmpty || catalog.entries[item.path]?.tags.contains(collection) == true)
            && (!onlyCopies || duplicates.contains(item.path))
        else { return false }
        switch smart {
        case "Playing", "Completed", "Backlog":
          return (catalog.entries[item.path]?.record?.status ?? "Backlog") == smart
        case "Top Rated": return (catalog.entries[item.path]?.record?.rating ?? 0) >= 4
        case "With Notes": return !(catalog.entries[item.path]?.notes ?? "").isEmpty
        case "Needs Testing":
          return (catalog.entries[item.path]?.record?.compatibility ?? "Untested") == "Untested"
        case "Unplayed": return LibraryActivity.shared.seconds(item.path) == 0
        case "With Scores": return !(catalog.entries[item.path]?.score ?? "").isEmpty
        case "Missing Artwork":
          return catalog.coverURL(item) == nil && (!onlyMatches || match(item))
        case "NTSC", "PAL": return item.relativePath.localizedCaseInsensitiveContains(smart)
        default: return smart == "All Games" || kind(item) == smart
        }
      }
    guard order != "Library" else { return items }
    if order == "Most Played" {
      return items.map { ($0, LibraryActivity.shared.seconds($0.path)) }
        .sorted { $0.1 > $1.1 }.map { $0.0 }
    }
    if order == "Recently Played" {
      let recent = Self.recentItems(items)
      let paths = Set(recent.map { $0.path })
      return recent + items.filter { !paths.contains($0.path) }
    }
    func key(_ item: Item) -> String {
      switch order {
      case "Year": return catalog.details(item).year
      case "Publisher": return catalog.details(item).publisher
      case "Genre": return catalog.details(item).genre
      default: return catalog.title(item)
      }
    }
    return items.map { ($0, key($0)) }.sorted { a, b in
      if a.1.isEmpty != b.1.isEmpty { return !a.1.isEmpty }
      return a.1.localizedStandardCompare(b.1) == .orderedAscending
    }.map { $0.0 }
  }
  private func saved(_ path: String) -> URL? {
    guard let name = UserDefaults.standard.string(forKey: "resume." + path),
      name.hasSuffix("-auto.r78"), !name.contains("/")
    else { return nil }
    let url = Retro7800Paths.savedDirectories().save.appendingPathComponent(name)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }
  static func recentItems(_ items: [Item]) -> [Item] {
    let paths = Preferences.shared.recent
    guard !paths.isEmpty else { return [] }
    let lookup = Set(paths)
    var found: [String: Item] = [:]
    for game in items where lookup.contains(game.path) {
      found[game.path] = game
      if found.count == lookup.count { break }
    }
    return paths.compactMap { found[$0] }
  }
  var body: some View {
    let filtered = self.filtered
    let recent = Self.recentItems(filtered)
    let grouped = groupEditions && !onlyCopies && smart != "Missing Artwork"
    let groups: [String: [Item]] =
      grouped ? Dictionary(grouping: filtered) { groupKey($0) } : [:]
    let visible =
      grouped
      ? filtered.filter { groups[groupKey($0)]?.first?.path == $0.path } : filtered
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Picker("Collection", selection: $collection) {
          Text("All").tag("")
          ForEach(tags, id: \.self) { Text($0).tag($0) }
        }.frame(maxWidth: 165)
        Menu {
          Picker("Sort", selection: $order) { ForEach(sorts, id: \.self) { Text($0).tag($0) } }
          Picker("Filter", selection: $smart) { ForEach(filters, id: \.self) { Text($0).tag($0) } }
          Button(catalog.progress.isEmpty ? "Generate Previews" : catalog.progress) {
            catalog.generate(filtered)
          }.disabled(!catalog.progress.isEmpty || filtered.isEmpty)
            .help(
              "Capture opening screens from the visible games locally. Custom artwork stays in place."
            )
          Divider()
          Picker("Cover size", selection: $thumb) {
            Text("Small").tag(115)
            Text("Medium").tag(155)
            Text("Large").tag(210)
            Text("Extra large").tag(255)
          }
          Toggle("Group editions", isOn: $groupEditions)
          Toggle("Recently played", isOn: $showRecent)
          Menu("Customize Toolbar") {
            Toggle("Artwork tools", isOn: $artTools)
            Toggle("Duplicate finder", isOn: $duplicateTools)
          }
          Button("Collection Report…") { CollectionReport.show(games) }
          Button("Clear Filters") {
            order = "Library"
            smart = "All Games"
            collection = ""
            onlyCopies = false
          }
        } label: {
          Label("View", systemImage: "line.3.horizontal.decrease.circle")
        }.fixedSize()
        Spacer()
        if artTools && games.first?.console == .nes {
          Menu("NES Covers") {
            Text("\(catalog.nesPack.entries.count) local covers")
            Button("Choose Cover Folder...", action: catalog.chooseNESPack)
            Button("Refresh Covers") { catalog.loadNESPack() }
            Button("Show Cover Folder") { NSWorkspace.shared.open(NESCoverPack.folder) }
            Button("Use Default Folder") {
              UserDefaults.standard.removeObject(forKey: NESCoverPack.folderKey)
              catalog.loadNESPack()
            }
          }.fixedSize()
        }
        if artTools || smart == "Missing Artwork" {
          Button(smart == "Missing Artwork" ? "Show All Games" : "Find Missing Artwork") {
            smart = smart == "Missing Artwork" ? "All Games" : "Missing Artwork"
          }.help("Show games without a front cover, including games with previews.")
        }
        if duplicateTools || onlyCopies {
          Button(scanning ? "Scanning…" : onlyCopies ? "Show All" : "Find Duplicates") {
            if onlyCopies {
              onlyCopies = false
              return
            }
            scanning = true
            let paths = games.map(\.path)
            Task {
              let sets = await Task.detached(priority: .utility) {
                var groups: [String: [String]] = [:]
                for path in paths {
                  if let id = try? CartridgeFile.identity(URL(fileURLWithPath: path)) {
                    groups[id, default: []].append(path)
                  }
                }
                return groups.values.filter { $0.count > 1 }
              }.value
              duplicates = Set(sets.flatMap { $0 })
              duplicateGroups = [:]
              for group in sets { for path in group { duplicateGroups[path] = group } }
              scanning = false
              onlyCopies = true
            }
          }.disabled(scanning)
        }
      }
      if Bundle.main.bundleIdentifier != "com.maskeda.retrovcs.rc1", smart == "Missing Artwork",
        let system = games.first?.console, system != .nes
      {
        HStack {
          if matching {
            ProgressView().controlSize(.small)
            Text("Checking Atari " + system.rawValue + " front covers...")
          } else if matches != nil {
            Button(libretro ? "Check Arcade Artwork" : "Check Libretro") {
              checkCatalog(system, useLibretro: !libretro)
            }
            Toggle("Likely matches only", isOn: $onlyMatches)
            Toggle("Allow other regions", isOn: $fallback).help(
              "Use a unique cover from another region only when no regional match exists.")
            Spacer()
            Text(
              "\(libretro ? "Libretro" : "Arcade Artwork") · \(filtered.filter(match).count) likely"
            ).foregroundStyle(.secondary)
            Button("Assign All...") {
              batch = CoverBatch(
                system: system, items: filtered, entries: listings, title: catalog.title,
                fallback: fallback,
                eligible: { !catalog.hidden($0) && catalog.coverURL($0) == nil })
            }.disabled(assignments.running || filtered.isEmpty)
          } else {
            Button("Check Arcade Artwork") { checkCatalog(system) }.disabled(filtered.isEmpty)
            Button("Check Libretro") { checkCatalog(system, useLibretro: true) }.disabled(
              filtered.isEmpty
            ).help("Request the console box art catalog from GitHub.")
            Text(
              lookupFailed
                ? "Catalog unavailable. Try again." : "Compare titles locally. No ROM list is sent."
            ).font(.caption)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      if !assignments.status.isEmpty {
        HStack {
          if assignments.running { ProgressView().controlSize(.small) }
          Text(assignments.status).lineLimit(1).truncationMode(.middle)
          Spacer()
          if assignments.running {
            Button("Stop", action: assignments.stop)
          } else {
            Button("Dismiss", action: assignments.clear)
          }
        }
      }
      ScrollView {
        if showRecent && !recent.isEmpty && !onlyCopies && smart != "Missing Artwork" {
          Text("Recently Played").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
          ScrollView(.horizontal) {
            HStack {
              ForEach(recent, id: \.path) { game in
                Button {
                  play(game.path, saved(game.path) != nil)
                } label: {
                  VStack(alignment: .leading) {
                    if let screenshot = catalog.previewURL(game) {
                      Cover(url: screenshot, revision: catalog.revision).id(screenshot).frame(
                        width: 134, height: 80
                      ).background(.black).clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                      art(game).frame(width: 134, height: 80)
                    }
                    Text((saved(game.path) == nil ? "" : "Resume · ") + title(game)).font(.caption)
                      .lineLimit(1).frame(width: 134, alignment: .leading)
                  }
                }.buttonStyle(.plain)
              }
            }
          }
        }
        if smart != "All Games" || order != "Library" {
          HStack {
            Text(
              "\(smart) · \(order) · \(filtered.count) \(filtered.count == 1 ? "game" : "games")"
            ).font(.caption)
            Button("Reset View") {
              smart = "All Games"
              order = "Library"
            }.buttonStyle(.link)
          }
        }
        if filtered.isEmpty {
          Text(
            onlyCopies
              ? "No identical cartridge data found."
              : smart == "Missing Artwork"
                ? (onlyMatches
                  ? "No likely matches. Turn off the filter to search by hand."
                  : "No missing covers in this view.")
                : "No games match this view. Clear filters, switch systems or choose another folder."
          )
          .padding()
        }
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: cardWidth, maximum: cardWidth + 55), spacing: 14)],
          spacing: 15
        ) {
          ForEach(visible, id: \.path) { item in
            card(item, editions: grouped ? groups[groupKey(item)] ?? [] : [])
          }
        }.padding(4)
      }
    }.alert(
      "Assign All", isPresented: Binding(get: { batch != nil }, set: { if !$0 { batch = nil } }),
      presenting: batch
    ) { plan in
      Button("Cancel", role: .cancel) {}
      if plan.count > 0 {
        Button("Assign All") { assignments.start(plan, catalog: catalog) }
      }
    } message: { plan in
      Text(
        plan.count == 0
          ? "No unambiguous matches in this view. Review individual covers or adjust your filters."
          : plan.summary)
    }.onChange(of: assignments.running) {
      guard !assignments.running, let system = assignments.completedSystem,
        games.first?.console == system, smart == "Missing Artwork"
      else { return }
      smart = "All Games"
    }.onChange(of: smart) { onlyMatches = false }.sheet(
      isPresented: Binding(get: { findItem != nil }, set: { if !$0 { findItem = nil } })
    ) {
      if let item = findItem, let system = item.console {
        ArtworkFinder(item: item, system: system, libretro: libretro)
      }
    }.sheet(isPresented: Binding(get: { !editPath.isEmpty }, set: { if !$0 { editPath = "" } })) {
      if let item = games.first(where: { $0.path == editPath }) {
        GamePage(item: item, done: { editPath = "" }) { details in
          if details.record?.media["Front cover"] != nil && catalog.hidden(item) {
            catalog.toggleCover(item)
          }
          catalog.entries[item.path] = details
          collection = ""
          editPath = ""
          refresh()
        }.id(item.path)
      } else {
        Button("Close") { editPath = "" }.padding()
      }
    }
  }

  private func title(_ game: Item) -> String {
    catalog.title(game)
  }
  private func art(_ item: Item) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 9).fill(
        LinearGradient(
          colors: [Color(white: 0.04), Color.black], startPoint: .topLeading,
          endPoint: .bottomTrailing))
      if let url = catalog.coverURL(item) {
        Cover(url: url, revision: catalog.revision).id(url)
      } else if let url = catalog.previewURL(item) {
        Cover(url: url, revision: catalog.revision).id(url)
          .overlay(alignment: .bottomLeading) {
            Text("Preview").font(.caption.bold()).padding(4).foregroundStyle(.white)
              .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4)).padding(4)
          }
      } else {
        GeometryReader { proxy in
          let compact = proxy.size.height < 100
          ZStack(alignment: .bottomLeading) {
            if let system = item.console {
              ControllerPrint(system: system)
                .frame(width: proxy.size.height * 1.35, height: proxy.size.height * 1.35)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topTrailing)
                .offset(x: proxy.size.height * 0.18, y: -proxy.size.height * 0.08)
                .opacity(0.55)
            }
            LinearGradient(
              colors: [.clear, .black.opacity(0.94)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
              Text(item.console?.displayName.uppercased() ?? "UNASSIGNED")
                .font(.system(size: 9, weight: .bold)).tracking(1.2)
                .foregroundStyle(item.console?.highlight ?? .white)
              Text(title(item)).font(compact ? .caption.bold() : .headline)
                .multilineTextAlignment(.leading).lineLimit(compact ? 2 : 3).minimumScaleFactor(
                  0.85)
              if !compact && !item.edition.isEmpty {
                Text(item.edition).font(.caption2).lineLimit(1).foregroundStyle(.white.opacity(0.8))
              }
            }.foregroundStyle(.white).padding(compact ? 8 : 12)
          }
        }
      }
    }.clipShape(RoundedRectangle(cornerRadius: 9))
  }
  private func card(_ item: Item, editions: [Item]) -> some View {
    let info = catalog.details(item)
    return VStack(alignment: .leading, spacing: 4) {
      Button {
        play(item.path, false)
      } label: {
        art(item).frame(height: cardWidth * 0.92).overlay(alignment: .topTrailing) {
          if LibraryActivity.shared.favorite(item.path) {
            Image(systemName: "star.fill").foregroundStyle(.yellow).padding(6).background(
              .black.opacity(0.7), in: Circle()
            ).padding(4)
          }
        }
      }.buttonStyle(.plain).accessibilityLabel("Play " + title(item))
      HStack {
        Text(title(item)).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onTapGesture { play(item.path, false) }
        Menu {
          Button("Play") { play(item.path, false) }
          if saved(item.path) != nil { Button("Resume Automatic Save") { play(item.path, true) } }
          Button("Game Details…") {
            editPath = item.path
          }
          if Bundle.main.bundleIdentifier != "com.maskeda.retrovcs.rc1" {
            Button("Find Artwork...") { findItem = item }.disabled(item.console == nil)
          }
          if catalog.hidden(item) || catalog.coverURL(item) != nil {
            Button(catalog.hidden(item) ? "Restore Hidden Cover" : "Mark Cover as Missing") {
              catalog.toggleCover(item)
            }
          }
          Button("Choose Artwork…") { catalog.importCover(item.path) }
          if catalog.hasImportedCover(item.path) {
            Button("Remove Imported Cover") {
              do { try catalog.removeImportedCover(item) } catch {
                NSAlert(error: error).runModal()
              }
            }
          }
          Button("Attach PDF Manual…") { Manuals.attach(item.path) }
          Button("Open Manual") { Manuals.open(item.path) }

          Button(LibraryActivity.shared.favorite(item.path) ? "Remove Favorite" : "Add Favorite") {
            select(item.path, true)
          }
          Button("Export Finder Preview…") { FinderCard.export(item) }
          Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
          }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Options for " + title(item))
      }
      Text(
        ([
          item.shelfRegion, item.variant, info.year, info.publisher, info.genre,
          info.score.isEmpty ? "" : "Best " + info.score,
        ]
        .filter { !$0.isEmpty } + [LibraryActivity.shared.playTime(item.path)].filter { $0 != "—" })
        .joined(
          separator: " · ")
      ).lineLimit(1).font(.caption).foregroundStyle(.secondary)
      if editions.count > 1 {
        Menu("\(editions.count) editions") {
          ForEach(editions, id: \.path) { version in
            Menu(version.relativePath) {
              Button("Play") { play(version.path, false) }
              Button("Game Details…") { editPath = version.path }
            }
          }
        }.controlSize(.small)
      }
      if onlyCopies, let copies = duplicateGroups[item.path] {
        Menu("\(copies.count) matching files") {
          ForEach(copies, id: \.self) { path in
            Button(path) {
              NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
          }
        }.controlSize(.small)
      }
      if let entry = info.record, entry.rating > 0 || entry.status != "Backlog" {
        Text(entry.status + " " + String(repeating: "★", count: min(5, max(0, entry.rating)))).font(
          .caption)
      }
      if smart == "Missing Artwork" {
        if item.console != nil {
          Button(match(item) ? "Review Match..." : "Find Cover...") { findItem = item }
        } else {
          Button("Choose Local Image...") { catalog.importCover(item.path) }
        }
      }
    }.help(item.path + "\n" + catalog.source(item) + "\n" + info.notes)
  }
}

@MainActor final class DropSurface: NSView {
  var open: ((URL) -> Void)?
  private func url(_ sender: NSDraggingInfo) -> URL? {
    guard
      let files = sender.draggingPasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      let first = files.first,
      ["a26", "a52", "a78", "nes", "bin", "rom", "zip"].contains(first.pathExtension.lowercased())
    else { return nil }
    return first
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    url(sender) == nil ? [] : .copy
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let file = url(sender) else { return false }
    open?(file)
    return true
  }
}

struct ExtraFolders: View {
  @State private var folders = UserDefaults.standard.stringArray(forKey: "library.folders") ?? []
  var body: some View {
    Section("Additional ROM Folders") {
      ForEach(folders, id: \.self) { folder in
        HStack {
          Text(folder).lineLimit(1).truncationMode(.middle)
          Spacer()
          Button("Remove") { folders.removeAll { $0 == folder } }
        }
      }
      Button("Add Folder…") {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url, !folders.contains(url.path) {
          folders.append(url.path)
        }
      }
    }.onChange(of: folders) {
      UserDefaults.standard.set(folders, forKey: "library.folders")
      Preferences.shared.foldersChanged?()
    }
  }
}

// Run only in a helper process. ProSystem has a single global machine.
enum TitlePictures {
  static let directory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(
      "Library/Caches/com.maskeda.retrogaming7800/Previews", isDirectory: true)

  static func file(_ path: String) -> URL {
    let key = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    return directory.appendingPathComponent(key + ".png")
  }

  @MainActor static func capture(_ path: String) throws {
    let source = URL(fileURLWithPath: path, isDirectory: false)
    guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      return
    }
    let (image, detected) = try CartridgeFile.cartridge(source)
    guard
      let system = detected
        ?? ConsoleSystem(rawValue: UserDefaults.standard.string(forKey: "console." + path) ?? "")
    else { return }
    try Playback.open(image, system: system)
    defer { Playback.close() }
    guard Playback.notice == nil else { return }
    var best: VideoFrame?
    var quality = 0
    for i in 1...240 {
      let frame = try Playback.advance().video
      guard i.isMultiple(of: 30) else { continue }
      // Ignore blank boot frames. Favor a contrasting early picture.
      var changes = 0
      for j in stride(from: 16, to: frame.pixels.count, by: 32) {
        if (0..<3).contains(where: { frame.pixels[j + $0] != frame.pixels[j - 16 + $0] }) {
          changes += 1
        }
      }
      if changes > quality {
        best = frame
        quality = changes
      }
      if i >= 120 && quality > 300 { break }
    }
    guard let best else { return }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try best.png().write(to: file(path), options: .atomic)
  }
}

@MainActor enum Manuals {
  static func attach(_ path: String) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    UserDefaults.standard.set(url.path, forKey: "manual." + path)
  }
  static func open(_ path: String) {
    let sibling = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("pdf")
    let url =
      UserDefaults.standard.string(forKey: "manual." + path).map { URL(fileURLWithPath: $0) }
      ?? sibling
    guard url.pathExtension.lowercased() == "pdf",
      FileManager.default.isReadableFile(atPath: url.path), NSWorkspace.shared.open(url)
    else {
      let alert = NSAlert()
      alert.messageText = "No readable manual"
      alert.informativeText = "Choose Attach PDF Manual or place a matching PDF beside the game."
      alert.runModal()
      return
    }
  }
}
