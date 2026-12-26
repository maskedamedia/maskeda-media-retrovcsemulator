import AppKit
import EmulatorCore
import SwiftUI

/// A user-selected folder of USA box fronts. Resolve matches without copying over a game's art.
struct NESCoverPack: Sendable {
  static let folderKey = "nes.artwork.folder"
  static var folder: URL {
    if let path = UserDefaults.standard.string(forKey: folderKey) {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(
        "Library/Application Support/RetroVCS Emulator/Cover Packs/Nintendo/NES", isDirectory: true)
  }

  let entries: [CoverListing]
  let index: [String: [CoverListing]]

  // Known cartridge and box titles. Never guess by dropping a sequel or subtitle.
  private static let aliases: [String: String] = {
    let titles: [(String, String)] = [
      ("Boy and His Blob - Trouble on Blobolonia, A", "A Boy and His Blob"),
      ("Nightmare On Elm Street, A", "A Nightmare on Elm Street"),
      ("Hudson's Adventure Island", "Adventure Island"),
      ("Hudson's Adventure Island 2", "Adventure Island 2"),
      ("Hudson's Adventure Island 3", "Adventure Island 3"),
      ("Gilligan's Island", "Adventures of Gilligan's Island, The"),
      (
        "Adventures of Rocky and Bullwinkle and Friends, The",
        "Adventures of Rocky and Bullwinkle, The"
      ),
      ("Bard's Tale - Tales of the Unknown, The", "Bard's Tale, The"),
      ("Battle Tank", "Battletank, Garry Kitchen's"),
      ("Break Time", "Break Time - The National Pool Tour"),
      ("Gold Medal Challenge '92", "Capcom's Gold Medal Challenge '92"),
      ("Evert & Lendl Top Player's Tennis", "Chris Evert & Ivan Lendl in Top Players' Tennis"),
      ("Digger - The Legend of the Lost City", "Digger T. Rock"),
      ("Dungeon Magic - Sword of the Elements", "Dungeon Magic"),
      ("Dynowarz - Destruction of Spondylus", "Dynowarz"),
      ("Faria", "Faria - A World of Mystery & Danger!"),
      ("Firehouse Rescue", "Fisher-Price - Firehouse Rescue"),
      ("I Can Remember", "Fisher-Price - I Can Remember"),
      ("Perfect Fit", "Fisher-Price - Perfect Fit"),
      (
        "Flintstones 2 - The Surprise at Dinosaur Peak!, The",
        "Flintstones, The - The Surprise at Dinosaur Peak!"
      ),
      ("Flying Dragon - The Secret Scroll", "Flying Dragon"),
      ("Peter Pan & The Pirates", "Fox's Peter Pan and the Pirates"),
      ("GI Joe", "G.I. Joe - A Real American Hero"),
      ("Gargoyle's Quest 2 - The Demon Darkness", "Gargoyle's Quest II"),
      ("Legend of the Ghost Lion", "Ghost Lion"),
      ("Godzilla - Monster of Monsters!", "Godzilla"),
      ("Godzilla 2 - War of the Monsters", "Godzilla 2"),
      ("Gotcha!", "Gotcha! The Sport!"),
      ("Gremlins 2 - The New Batch", "Gremlins 2"),
      ("Home Alone 2 - Lost in New York", "Home Alone 2"),
      ("Ikari Warriors 2 - Victory Road", "Ikari Warriors II"),
      ("Ikari 3 - The Rescue", "Ikari Warriors III"),
      (
        "Jack Nicklaus' Greatest 18 Holes of Champ. Golf",
        "Jack Nicklaus' Greatest 18 Holes of Major Championship Golf"
      ),
      ("Jordan Vs Bird - One On One", "Jordan vs. Bird"),
      ("Little Nemo - The Dream Master", "Little Nemo - Dream Master"),
      ("Metal Mech", "MetalMech - Man & Machine"),
      ("Michael Andretti's World Grand Prix", "Michael Andretti's World GP"),
      ("Mickey's Adventures in Numberland", "Mickey's Adventure in Numberland"),
      ("Might and Magic", "Might & Magic - Secret of the Inner Sanctum"),
      ("NFL Football", "NFL"),
      ("Nigel Mansell's World Championship Challenge", "Nigel Mansell's World Championship Racing"),
      ("Ninja Gaiden 2 - The Dark Sword of Chaos", "Ninja Gaiden II"),
      ("Ninja Gaiden 3 - The Ancient Ship of Doom", "Ninja Gaiden III"),
      ("POW - Prisoners of War", "P.O.W."),
      ("Princess Tomato in Salad Kingdom", "Princess Tomato in the Salad Kingdom"),
      ("Rainbow Islands - The Story of Bubble Bobble 2", "Rainbow Islands"),
      ("Ren & Stimpy Show, The", "Ren & Stimpy Show, The - Buckeroos!"),
      ("SCAT - Special Cybernetic Attack Team", "S.C.A.T."),
      ("Sesame Street ABC - 123", "Sesame Street ABC & 123"),
      ("Big Bird's Hide and Speak", "Sesame Street Big Bird's Hide & Speak"),
      ("Silver Surfer", "Silver Sufer"),
      ("Skate or Die 2 - The Search for Double Trouble", "Skate or Die 2"),
      ("Smash TV", "Smash T.V."),
      ("Snow Bros", "Snow Brothers"),
      ("Solar Jetman - Hunt for the Golden Warpship", "Solar Jetman - Hunt for the Golden Warship"),
      ("Spot", "Spot - The Video Game"),
      ("Ivan Ironman Stewart's Super Offroad", "Super Off Road"),
      ("Terminator 2 - Judgement Day", "Terminator 2 - Judgment Day"),
      ("Tiny Toon Adventures 2 - Trouble in Wackyland", "Tiny Toon Adventures 2"),
      ("T&C 2 - Thrilla's Surfari", "Town & Country Surf Designs - Thrilla's Surfari"),
      ("T&C Surf Design", "Town & Country Surf Designs - Wood & Water Rage"),
      ("Marvel's X-Men", "Uncanny X-Men, The"),
      ("WWF Steel Cage Challenge", "WWF Wrestlemania - Steel Cage Challenge"),
      ("Werewolf - The Last Warrior", "Werewolf"),
      ("Wheel of Fortune - Starring Vanna White", "Wheel of Fortune Featuring Vanna White"),
      ("Wizardry - The Knight of Diamonds", "Wizardry - Knight of Diamonds"),
      ("Ironsword - Wizards & Warriors 2", "Wizards & Warriors II - Ironsword"),
      ("Wizards & Warriors 3", "Wizards & Warriors III - Kuros...Visions of Power"),
    ]
    return Dictionary(uniqueKeysWithValues: titles.map { (baseKey($0.0), baseKey($0.1)) })
  }()

  static func key(_ title: String) -> String {
    let value = baseKey(title)
    return aliases[value] ?? value
  }

  private static func baseKey(_ title: String) -> String {
    let stem = title.components(separatedBy: " (")[0].components(separatedBy: " [")[0]
      .folding(
        options: [.diacriticInsensitive, .caseInsensitive],
        locale: Locale(identifier: "en_US_POSIX")
      )
      .replacingOccurrences(of: "&", with: " and ")
      .replacingOccurrences(of: ", the - ", with: " - ")
    var words = CoverListing.normalize(stem).split(separator: " ").map(String.init)
    if words.count > 1 && words.last == "the" { words.removeLast() }
    if words.count > 1 && words.first == "the" { words.removeFirst() }
    let numbers = ["ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "jr": "junior"]
    let compact = words.map { numbers[$0] ?? $0 }.joined()
    if compact.hasPrefix("adandd") { return "advanceddandd" + compact.dropFirst(6) }
    switch compact {
    case "720": return "720degrees"
    case "3dbattlesofworldrunner": return "3dworldrunner"
    case "batmanthevideogame": return "batman"
    case "backtothefuturepart2and3": return "backtothefuture2and3"
    case "archrivalsabasketbrawl": return "archrivals"
    case "basewarscyberstadiumseries": return "basewars"
    case "blackbassusa": return "blackbass"
    case "castlevania2simonsquest": return "castlevania2"
    case "castlevania3draculascurse": return "castlevania3"
    case "digdug2troubleinparadise": return "digdug2"
    case "doubledragon2therevenge": return "doubledragon2"
    case "doubledragon3thesacredstones": return "doubledragon3"
    case "dragonspiritthenewlegend": return "dragonspirit"
    default: return compact
    }
  }

  static func eligible(_ item: Retro7800Paths.ROMItem) -> Bool {
    guard item.console == .nes else { return false }
    let parts = item.relativePath.lowercased().split(separator: "/").dropLast()
    let name = item.name.lowercased()
    guard
      ![
        "hack", "(unl", "(tengen", "prototype", "(proto", "(pal)", "(e)", "(j)", "(europe)",
        "(japan)", "[p", "[t",
        "[h",
      ].contains(where: name.contains),
      !parts.contains(where: {
        [
          "hacks", "pirate", "pc10", "versus", "europe", "translated", "unclassified",
          "trained hacks", "unlicensed", "pd",
        ].contains($0)
      })
    else { return false }
    return parts.contains("usa")
      || ["(usa)", "(u)", "(ju)", "(ue)", "(jue)", "(world)"].contains(where: name.contains)
  }

  static func validFile(_ url: URL) -> Bool {
    guard url.isFileURL, url.pathExtension.lowercased() == "png",
      let attrs = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey,
      ]),
      attrs.isRegularFile == true, attrs.isSymbolicLink != true,
      (1...5_000_000).contains(attrs.fileSize ?? 0),
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetType(source) as String? == "public.png",
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let w = props[kCGImagePropertyPixelWidth] as? Int,
      let h = props[kCGImagePropertyPixelHeight] as? Int,
      (1...8192).contains(w), (1...8192).contains(h), w * h <= 24_000_000
    else { return false }
    return true
  }

  static func scan(_ folder: URL) -> Self {
    let urls =
      (try? FileManager.default.contentsOfDirectory(
        at: folder,
        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles])) ?? []
    let list = urls.filter(validFile).sorted { $0.lastPathComponent < $1.lastPathComponent }
      .enumerated().map { n, url in
        let name = url.deletingPathExtension().lastPathComponent
        return CoverListing(
          id: n + 1, name: name, preview: url, system: .nes, words: CoverListing.normalize(name))
      }
    return Self(entries: list, index: Dictionary(grouping: list, by: \.titleKey))
  }

  func automatic(_ key: String) -> URL? {
    guard !key.isEmpty, let candidates = index[key] else { return nil }
    let originals = candidates.filter { $0.name.lowercased().hasSuffix(" (usa)") }
    return originals.count == 1 ? originals.first?.preview : nil
  }
}

struct CoverListing: Identifiable, Sendable {
  let id: Int
  let name: String
  let preview: URL
  let system: ConsoleSystem
  let words: String

  static func normalize(_ text: String) -> String {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }

  static func query(_ title: String) -> String {
    var base = title.components(separatedBy: " (").first ?? title
    if base.lowercased() == "2 pak special", let marker = title.range(of: ") - ") {
      base += " " + String(title[marker.upperBound...]).components(separatedBy: " (")[0]
    }
    return base.lowercased() == "mario brothers" ? "Mario Bros" : base
  }

  static func key(_ title: String) -> String {
    var words = normalize(query(title)).split(separator: " ").map(String.init)
    if words.count > 1 && words.last == "the" { words.removeLast() }
    if words.count > 1 && words.first == "the" { words.removeFirst() }
    if words.last == "jr" { words[words.count - 1] = "junior" }
    let compact = words.joined()
    switch compact {
    case "pitfallpitfallharrysjungleadventure": return "pitfall"
    case "davidcranespitfalliilostcaverns", "pitfalliithelostcaverns": return "pitfalliilostcaverns"
    case "carolshawsriverraid": return "riverraid"
    default: return compact
    }
  }

  var libretro: Bool { id < 0 }
  var titleKey: String {
    if system == .nes { return NESCoverPack.key(name) }
    if libretro { return Self.key(name.components(separatedBy: " [")[0]) }
    // Double hyphens also encode punctuation inside titles like Mr. Do's Castle.
    let stem = name.components(separatedBy: "--").prefix {
      !["usa", "europe", "mexico", "japan", "world", "1987", "1992"].contains(
        Self.normalize($0).split(separator: " ").first.map(String.init) ?? "")
    }.joined(separator: " ")
    return Self.key(stem)
  }

  static func libretroCatalog(_ data: Data, for system: ConsoleSystem) throws -> [Self] {
    struct Tree: Decodable {
      struct File: Decodable { let path, type, sha: String }
      let truncated: Bool
      let tree: [File]
    }
    let result = try JSONDecoder().decode(Tree.self, from: data)
    guard !result.truncated,
      let root = URL(
        string:
          "https://raw.githubusercontent.com/libretro-thumbnails/Atari_-_\(system.rawValue)/master/Named_Boxarts/"
      )
    else { throw URLError(.cannotParseResponse) }
    var images: [Self] = []
    var blobs: [String: Int] = [:]
    for file in result.tree where file.type == "blob" && file.path.hasPrefix("Named_Boxarts/") {
      let leaf = String(file.path.dropFirst("Named_Boxarts/".count))
      guard leaf.count <= 256, leaf.hasSuffix(".png"), !leaf.contains("/"), !leaf.contains("\\"),
        !leaf.contains("%"), file.sha.count == 40, file.sha.allSatisfy({ $0.isHexDigit })
      else { continue }
      let url = root.appendingPathComponent(leaf, isDirectory: false)
      guard url.deletingLastPathComponent().path == root.path, url.lastPathComponent == leaf else {
        continue
      }
      let title = String(leaf.dropLast(4))
      let blob = blobs[file.sha] ?? -(images.count + 1)
      blobs[file.sha] = blob
      let tags = Set(normalize(title).split(separator: " "))
      var words = normalize(title)
      if !tags.isDisjoint(with: ["pal", "europe", "australia"]) { words += " europe" }
      if !tags.isDisjoint(with: ["ntsc", "usa"]) { words += " usa" }
      images.append(
        Self(
          id: -(images.count + 1), name: title, preview: url, system: system, words: words,
          blobID: blob))
    }
    guard !images.isEmpty else { throw URLError(.cannotParseResponse) }
    return images
  }

  var blobID: Int? = nil
  var imageID: Int { blobID ?? id }

  static func gallery(_ system: ConsoleSystem) -> (category: Int, folder: String)? {
    switch system {
    case .nes: nil
    case .vcs: (709, "a26002dfront")
    case .superSystem: (315, "Atari-5200--Boxes-")
    case .proSystem: (369, "Atari-7800--Boxes-")
    }
  }

  static func parse(_ data: Data, for system: ConsoleSystem, page: Int) throws -> ([Self], Bool) {
    struct Response: Decodable {
      struct Result: Decodable {
        struct Paging: Decodable {
          let page: Int
          let totalCount: String
          enum CodingKeys: String, CodingKey {
            case page
            case totalCount = "total_count"
          }
        }
        struct Entry: Decodable {
          struct Category: Decodable { let id: Int }
          struct Size: Decodable { let url: String }
          let id: Int
          let name: String
          let categories: [Category]
          let derivatives: [String: Size]
        }
        let images: [Entry]
        let paging: Paging
      }
      let result: Result
    }
    let result = try JSONDecoder().decode(Response.self, from: data).result
    guard result.paging.page == page, let total = Int(result.paging.totalCount),
      !result.images.isEmpty, result.images.count <= 500
    else { throw URLError(.cannotParseResponse) }
    guard let gallery = gallery(system) else { throw URLError(.unsupportedURL) }
    let entries = result.images.compactMap { entry -> Self? in
      guard entry.id > 0, entry.name.count <= 256,
        entry.categories.contains(where: { $0.id == gallery.category }),
        let value = entry.derivatives["medium"]?.url,
        let url = URL(string: value), url.scheme == "https", url.host == "www.arcadeartwork.org",
        url.user == nil, url.password == nil, url.port == nil, url.query == nil,
        url.fragment == nil,
        url.deletingLastPathComponent().path == "/_data/i/galleries/" + gallery.folder,
        ["jpg", "jpeg", "png"].contains(url.pathExtension.lowercased())
      else { return nil }
      let words = normalize(entry.name)
      return Self(id: entry.id, name: entry.name, preview: url, system: system, words: words)
    }
    guard !entries.isEmpty else { throw URLError(.cannotParseResponse) }
    return (entries, (page + 1) * 500 < total)
  }

  static func matches(_ entries: [Self], query: String, region: String) -> [Self] {
    let term = normalize(query)
    let tokens = term.split(separator: " ")
    let key = entries.first?.system == .nes ? NESCoverPack.key(query) : Self.key(query)
    let wanted = region.uppercased()
    func rank(_ entry: Self) -> Int {
      let canonical = entry.titleKey == key
      let exact = entry.words.hasPrefix(term + " ") || entry.words == term
      let regional =
        (wanted.contains("PAL") && entry.words.contains("europe"))
        || (wanted.contains("NTSC") && entry.words.contains("usa"))
      return (canonical ? -2 : exact ? 0 : 2) + (regional ? 0 : 1)
    }
    if tokens.isEmpty { return entries }
    return entries.filter { entry in
      entry.titleKey == key || tokens.allSatisfy { entry.words.contains($0) }
    }
    .sorted { rank($0) < rank($1) }
  }
}

private final class NoCoverRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}

actor CoverDirectory {
  static let shared = CoverDirectory()
  private var catalogs: [ConsoleSystem: [CoverListing]] = [:]
  private let previews = NSCache<NSURL, NSData>()
  private var otherCatalogs: [ConsoleSystem: [CoverListing]] = [:]
  private var lastRequest: [String: ContinuousClock.Instant] = [:]
  private let session = URLSession(
    configuration: .ephemeral, delegate: NoCoverRedirect(), delegateQueue: nil)

  private func fetch(_ url: URL, limit: Int) async throws -> Data {
    guard Bundle.main.bundleIdentifier != "com.maskeda.retrovcs.rc1" else {
      throw URLError(.unsupportedURL)
    }
    // Respect the gallery's ten-second crawl delay, including cancelled searches.
    let source = url.host == "www.arcadeartwork.org" ? "arcade" : "github"
    let interval = Duration.seconds(source == "arcade" ? 10 : 1)
    while let last = lastRequest[source], last.duration(to: .now) < interval {
      try await Task.sleep(until: last.advanced(by: interval), clock: .continuous)
    }
    try Task.checkCancellation()
    lastRequest[source] = .now
    let (bytes, response) = try await session.bytes(for: URLRequest(url: url, timeoutInterval: 25))
    defer { bytes.task.cancel() }
    guard (response as? HTTPURLResponse)?.statusCode == 200,
      response.expectedContentLength <= limit
    else { throw URLError(.badServerResponse) }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
      data.append(byte)
    }
    return data
  }

  func listings(for system: ConsoleSystem, libretro: Bool = false) async throws -> [CoverListing] {
    guard system != .nes else { throw URLError(.unsupportedURL) }
    if libretro {
      if let list = otherCatalogs[system] { return list }
      guard
        let url = URL(
          string:
            "https://api.github.com/repos/libretro-thumbnails/Atari_-_\(system.rawValue)/git/trees/master?recursive=1"
        )
      else { throw URLError(.badURL) }
      let data = try await fetch(url, limit: 5_000_000)
      let list = try CoverListing.libretroCatalog(data, for: system)
      otherCatalogs[system] = list
      return list
    }
    if let list = catalogs[system] { return list }
    guard let id = CoverListing.gallery(system)?.category else { throw URLError(.unsupportedURL) }
    var entries: [CoverListing] = []
    for page in 0..<4 {
      guard
        let url = URL(
          string:
            "https://www.arcadeartwork.org/ws.php?format=json&method=pwg.categories.getImages&cat_id=\(id)&per_page=500&page=\(page)"
        )
      else { throw URLError(.badURL) }
      let data = try await fetch(url, limit: 3_000_000)
      let (batch, more) = try CoverListing.parse(data, for: system, page: page)
      entries += batch
      if !more {
        var ids = Set<Int>()
        let unique = entries.filter { ids.insert($0.id).inserted }
        catalogs[system] = unique
        return unique
      }
    }
    throw URLError(.cannotParseResponse)
  }

  func preview(_ entry: CoverListing) async throws -> Data {
    try Task.checkCancellation()
    if entry.system != .nes, let cached = previews.object(forKey: entry.preview as NSURL) {
      return cached as Data
    }
    let bytes: Data
    if entry.system == .nes {
      guard NESCoverPack.validFile(entry.preview) else { throw CocoaError(.fileReadCorruptFile) }
      let handle = try FileHandle(forReadingFrom: entry.preview)
      defer { try? handle.close() }
      bytes = try handle.read(upToCount: 5_000_001) ?? Data()
      guard bytes.count <= 5_000_000 else { throw CocoaError(.fileReadTooLarge) }
    } else {
      bytes = try await fetch(entry.preview, limit: 5_000_000)
    }
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let type = CGImageSourceGetType(source) as String?,
      ["public.jpeg", "public.png"].contains(type),
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let w = props[kCGImagePropertyPixelWidth] as? Int,
      let h = props[kCGImagePropertyPixelHeight] as? Int,
      (1...8192).contains(w), (1...8192).contains(h), w * h <= 24_000_000,
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 800,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw URLError(.cannotDecodeContentData) }
    previews.totalCostLimit = 32 * 1024 * 1024
    previews.setObject(png as NSData, forKey: entry.preview as NSURL, cost: png.count)
    return png
  }
}

struct ArtworkFinder: View {
  let item: Retro7800Paths.ROMItem
  let system: ConsoleSystem
  @State var libretro: Bool
  @State private var pinned: CoverListing?
  @State private var pinnedData: Data?
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var catalog = Catalog.shared
  @State private var query = ""
  @State private var entries: [CoverListing] = []
  @State private var selected: CoverListing?
  @State private var png: Data?
  @State private var loading = false
  @State private var message = ""
  @State private var job: Task<Void, Never>?
  @State private var confirm = false

  private func search() {
    if system == .nes {
      entries = catalog.nesPack.entries
      message = entries.isEmpty ? "Choose a folder of NES PNG covers in Grid." : ""
      return
    }
    loading = true
    message = ""
    job = Task {
      defer { loading = false }
      do {
        entries = try await CoverDirectory.shared.listings(for: system, libretro: libretro)
      } catch {
        message = "Could not load the catalog. Check your connection or choose a local image."
      }
    }
  }

  private func preview(_ entry: CoverListing) {
    selected = entry
    png = nil
    loading = true
    message = ""
    job = Task {
      defer { loading = false }
      do {
        let image = try await CoverDirectory.shared.preview(entry)
        if !Task.isCancelled { png = image }
      } catch { message = "Preview unavailable. Try another edition or choose a local image." }
    }
  }

  private func save() {
    guard let png, let selected, item.console == selected.system else { return }
    do {
      try catalog.save(
        png, path: item.path, custom: true, galleryID: system == .nes ? nil : selected.id)
      dismiss()
    } catch { message = "Could not save artwork. " + error.localizedDescription }
  }

  var body: some View {
    let results = CoverListing.matches(entries, query: query, region: item.relativePath)
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Find Artwork · " + system.displayName).font(.title2.bold())
        Spacer()
        if system == .nes {
          Text("Local NES covers").foregroundStyle(.secondary)
        } else {
          Picker("Source", selection: $libretro) {
            Text("Arcade Artwork").tag(false)
            Text("Libretro").tag(true)
          }.labelsHidden().pickerStyle(.segmented).frame(width: 230).disabled(loading)
            .onChange(of: libretro) {
              selected = nil
              png = nil
              entries = []
              search()
            }
        }
      }
      Text(item.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
      Text("Current image: " + catalog.source(item)).font(.callout)
      HStack(alignment: .top, spacing: 18) {
        VStack(alignment: .leading) {
          TextField("Search front covers", text: $query).textFieldStyle(.roundedBorder)
            .disabled(loading).onChange(of: query) {
              selected = nil
              png = nil
            }
          if entries.isEmpty && !loading {
            Button("Retry Catalog", action: search)
          } else if results.isEmpty && !loading {
            Text("No matches. Shorten the title or clear the search to browse all covers.")
            Button("Show All Covers") { query = "" }
          } else {
            List(results) { entry in
              Button {
                preview(entry)
              } label: {
                HStack {
                  Image(systemName: selected?.id == entry.id ? "checkmark.circle.fill" : "photo")
                  Text(
                    entry.name.replacingOccurrences(of: "-", with: " ").split(separator: " ")
                      .joined(separator: " ")
                  )
                  .lineLimit(3)
                  Spacer()
                }.contentShape(Rectangle())
              }.buttonStyle(.plain)
            }.disabled(loading)
          }
          Spacer(minLength: 0)
          if !entries.isEmpty {
            Text("\(results.count) of \(entries.count) front covers").font(.caption)
          }
        }
        if let pinned, let pinnedData, let image = NSImage(data: pinnedData) {
          VStack {
            Image(nsImage: image).resizable().scaledToFit()
            Text(pinned.name).font(.caption).lineLimit(2)
            Button("Swap Covers") {
              let other = selected
              let data = png
              selected = pinned
              png = pinnedData
              self.pinned = other
              self.pinnedData = data
            }.disabled(loading || png == nil)
          }.frame(width: 170)
        }
        VStack {
          ZStack {
            RoundedRectangle(cornerRadius: 10).fill(.quaternary)
            if loading {
              ProgressView(entries.isEmpty ? "Loading catalog..." : "Loading preview...")
            } else if let png, let image = NSImage(data: png) {
              Image(nsImage: image).resizable().scaledToFit().padding(6)
            } else {
              Text("Select an edition to preview its cover.").foregroundStyle(.secondary).padding()
            }
          }
          if let selected { Text(selected.name).font(.caption).lineLimit(2) }
          Button(pinned == nil ? "Pin to Compare" : "Clear Comparison") {
            if pinned == nil {
              pinned = selected
              pinnedData = png
              selected = nil
              png = nil
            } else {
              pinned = nil
              pinnedData = nil
            }
          }.disabled(pinned == nil && png == nil)
        }.frame(width: 180)
      }.frame(height: 238)
      if !message.isEmpty { Text(message).foregroundStyle(.red).font(.callout) }
      Text(
        system == .nes
          ? "Local previews only. Check the edition before saving a cover."
          : libretro
            ? "GitHub receives Libretro catalog and preview requests. Your game list stays on this Mac."
            : "Arcade Artwork receives catalog and preview requests, spaced 10 seconds apart. Your game list stays on this Mac."
      )
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Choose Local Image...") { if catalog.importCover(item.path) { dismiss() } }
        Spacer()
        Button(pinned == nil ? "Use Cover" : "Use Right Cover") {
          if catalog.coverURL(item) == nil && !catalog.hidden(item) {
            save()
          } else {
            confirm = true
          }
        }.disabled(png == nil || loading).keyboardShortcut(.defaultAction)
      }
    }
    .frame(width: pinned == nil ? 550 : 730).padding(20)
    .onAppear {
      query = CoverListing.query(catalog.title(item)).components(separatedBy: " [")[0]
      search()
    }
    .onDisappear { job?.cancel() }
    .alert("Replace this game's cover?", isPresented: $confirm) {
      Button("Cancel", role: .cancel) {}
      Button("Replace Cover", action: save)
    } message: {
      Text("The change applies only to this cartridge. The original file stays on disk.")
    }
  }
}

/// Snapshot the filtered games once. A console switch cannot retarget an active batch.
struct CoverBatch {
  typealias Item = Retro7800Paths.ROMItem
  struct Group {
    let entry: CoverListing
    var items: [Item]
  }
  let system: ConsoleSystem
  let considered: Int
  let substitutions: Int
  var libretro: Bool { groups.first?.entry.libretro == true }
  var interval: Int { libretro ? 1 : 10 }
  let groups: [Group]
  var count: Int { groups.reduce(0) { $0 + $1.items.count } }

  static func pick(
    _ candidates: [CoverListing], system: ConsoleSystem, hints: String, fallback: Bool = false
  )
    -> CoverListing?
  {
    let tags = Set(CoverListing.normalize(hints).split(separator: " ").map(String.init))
    let pal = !tags.isDisjoint(with: ["pal", "palvideo", "europe"])
    let ntsc = !tags.isDisjoint(with: ["ntsc", "ntscvideo", "usa"])
    guard !(pal && ntsc) else { return nil }
    let same = candidates.filter { $0.system == system }
    let region = same.filter { entry in
      let parts = entry.words.split(separator: " ")
      return (pal && parts.contains("europe")) || (ntsc && parts.contains("usa"))
    }
    if !region.isEmpty { return Set(region.map(\.imageID)).count == 1 ? region.first : nil }
    guard Set(same.map(\.imageID)).count == 1, let one = same.first else { return nil }
    // A neutral version of the same image does not need a regional override.
    if let neutral = same.first(where: { entry in
      let tags = entry.words.split(separator: " ")
      return !tags.contains("usa") && !tags.contains("europe")
    }) {
      return neutral
    }
    let parts = one.words.split(separator: " ")
    if (pal && parts.contains("usa")) || (ntsc && parts.contains("europe")) {
      return fallback ? one : nil
    }
    return one
  }

  init(
    system: ConsoleSystem, items: [Item], entries: [CoverListing], title: (Item) -> String,
    fallback: Bool = false, eligible: (Item) -> Bool
  ) {
    self.system = system
    considered = items.count
    let index = Dictionary(grouping: entries, by: \.titleKey)
    var jobs: [Group] = []
    var alternate = 0
    var position: [String: Int] = [:]
    var seen = Set<String>()
    for item in items
    where item.console == system && seen.insert(item.path).inserted && eligible(item) {
      let key = CoverListing.key(title(item))
      guard !key.isEmpty, let candidates = index[key],
        let entry = Self.pick(
          candidates, system: system, hints: item.relativePath, fallback: fallback)
      else { continue }
      if fallback && Self.pick(candidates, system: system, hints: item.relativePath) == nil {
        alternate += 1
      }
      let groupKey = key + ":" + String(entry.imageID)
      if let previous = position[groupKey] {
        jobs[previous].items.append(item)
      } else {
        position[groupKey] = jobs.count
        jobs.append(Group(entry: entry, items: [item]))
      }
    }
    // A single request can fill many cartridges. Keep library order for ties.
    substitutions = alternate
    groups = jobs.sorted { $0.items.count > $1.items.count }
  }

  var summary: String {
    let seconds = groups.count * interval
    let estimate = seconds < 60 ? "under a minute" : "about \((seconds+59)/60) min"
    return """
      Atari \(system.rawValue) · \(count) of \(considered) selected for artwork
      Other-region covers · \(substitutions) games
      \(libretro ? "Libretro via GitHub" : "Arcade Artwork") downloads · \(groups.count) · \(estimate)

      Covers shared by the most games go first. Only unique title matches or a single matching region qualify. Existing and hidden covers stay untouched. Review special editions individually if needed.

      You can stop at any time. Completed assignments stay saved.
      """
  }
}

@MainActor final class CoverAssignments: ObservableObject {
  static let shared = CoverAssignments()
  @Published private(set) var status = ""
  @Published private(set) var running = false
  private(set) var completedSystem: ConsoleSystem?
  private var task: Task<Void, Never>?

  func stop() { task?.cancel() }
  func clear() { if !running { status = "" } }

  func start(
    _ batch: CoverBatch, catalog: Catalog
  ) {
    guard !running, !batch.groups.isEmpty else { return }
    completedSystem = nil
    running = true
    let prefix = "Atari " + batch.system.rawValue
    status = prefix + " · Starting..."
    task = Task {
      var saved = 0
      var failed = 0
      var skipped = 0
      var consecutiveFailures = 0
      let total = batch.count
      for (index, group) in batch.groups.enumerated() {
        if Task.isCancelled { break }
        let remaining = batch.groups.count - index
        let seconds = remaining * batch.interval
        let eta = seconds < 60 ? "<1 min" : "~\((seconds+59)/60) min"
        status =
          "\(prefix) · \(saved)/\(total) assigned · Cover \(index+1)/\(batch.groups.count) · \(eta) left · \(group.entry.name)"
        let data: Data
        do {
          data = try await CoverDirectory.shared.preview(group.entry)
          try Task.checkCancellation()
          consecutiveFailures = 0
        } catch {
          if Task.isCancelled { break }
          failed += group.items.count
          consecutiveFailures += 1
          if consecutiveFailures >= 3 { break }
          continue
        }
        let previous = saved
        for item in group.items {
          if Task.isCancelled { break }
          do {
            if try catalog.assign(data, entry: group.entry, to: item) {
              saved += 1
            } else {
              skipped += 1
            }
          } catch { failed += 1 }
          await Task.yield()
        }
        if saved != previous { catalog.objectWillChange.send() }
      }
      let stopped = Task.isCancelled || consecutiveFailures >= 3
      if !stopped && saved > 0 { completedSystem = batch.system }
      let label = stopped ? "Stopped" : "Done"
      status =
        "\(prefix) · \(label) · \(saved) assigned · \(failed) failed · \(total - saved - failed) skipped"
      running = false
      task = nil
    }
  }
}
