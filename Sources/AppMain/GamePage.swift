import AppKit
import EmulatorCore
import SwiftUI
import UniformTypeIdentifiers

struct GameRecord: Codable {
  var developer = "", release = "", region = "", players = "", peripherals = "",
    compatibility = "Untested"
  var format = "", category = "Automatic", status = "Backlog", rating = 0, museum = "", credit = ""
  var media: [String: String] = [:]
  static let kinds = ["Retail", "Prototype", "Homebrew", "Hack", "Demo", "Unclassified"]
  static let artwork = [
    "Front cover", "Back cover", "Cartridge", "Screenshot", "Controller overlay", "Promotion",
    "Historical photo", "Manual", "Recording",
  ]
  static func validLink(_ value: String) -> URL? {
    guard let url = URL(string: value), url.scheme == "https",
      url.host == "retrogaming.maskedamedia.com", url.user == nil, url.password == nil,
      url.port == nil
    else { return nil }
    return url
  }
}

struct GamePage: View {
  typealias Item = Retro7800Paths.ROMItem
  let item: Item
  let done: () -> Void
  let save: (GameDetails) -> Void
  @State private var info: GameDetails
  @State private var record: GameRecord
  @State private var medium = "Front cover"
  @State private var digest = "Checking…"
  @State private var tab = 0
  @ObservedObject private var catalog = Catalog.shared

  init(item: Item, done: @escaping () -> Void, save: @escaping (GameDetails) -> Void) {
    self.item = item
    self.done = done
    self.save = save
    var data = Catalog.shared.details(item)
    data.title = Catalog.shared.title(item)
    _info = State(initialValue: data)
    var extra = data.record ?? GameRecord()
    if extra.region.isEmpty { extra.region = item.shelfRegion }
    if extra.format.isEmpty { extra.format = (item.path as NSString).pathExtension.uppercased() }
    _record = State(initialValue: extra)
  }
  private var file: URL? {
    if let path = record.media[medium], path.hasPrefix("/") {
      let url = URL(fileURLWithPath: path)
      if allowed.contains(url.pathExtension.lowercased()) { return url }
    }
    if medium == "Front cover" { return catalog.coverURL(item) }
    if medium == "Screenshot" { return catalog.previewURL(item) }
    if medium == "Manual" {
      let path =
        UserDefaults.standard.string(forKey: "manual." + item.path)
        ?? ((item.path as NSString).deletingPathExtension + ".pdf")
      if path.hasPrefix("/") && path.lowercased().hasSuffix(".pdf")
        && FileManager.default.fileExists(atPath: path)
      {
        return URL(fileURLWithPath: path)
      }
    }
    return nil
  }
  private var allowed: [String] {
    switch medium {
    case "Manual": return ["pdf"]
    case "Recording": return ["mov", "mp4", "m4v", "wav"]
    default: return ["png", "jpg", "jpeg", "heic", "tif", "tiff"]
    }
  }
  private func attach() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = allowed.compactMap { UTType(filenameExtension: $0) }
    guard panel.runModal() == .OK, let url = panel.url,
      allowed.contains(url.pathExtension.lowercased())
    else { return }
    record.media[medium] = url.path
  }
  private var gallery: some View {
    VStack(alignment: .leading, spacing: 10) {
      Picker("Media", selection: $medium) { ForEach(GameRecord.artwork, id: \.self) { Text($0) } }
        .labelsHidden().accessibilityLabel("Media")
      ZStack {
        Color.black
        if let file, medium != "Manual" && medium != "Recording" {
          Cover(url: file, revision: catalog.revision).id(file)
        } else if let system = item.console {
          ControllerPrint(system: system, deck: true).padding(8)
        }
      }.frame(height: 166).clipShape(RoundedRectangle(cornerRadius: 7))
      Text(file?.lastPathComponent ?? "No local file").lineLimit(1).truncationMode(.middle).font(
        .caption)
      HStack {
        Button("Link…", action: attach)
        if let file { Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        if record.media[medium] != nil { Button("Unlink") { record.media[medium] = nil } }
      }.controlSize(.small)
      Text("Links stay on this Mac. Unlinking keeps the file.").font(.caption).foregroundStyle(
        .secondary)
      Text(catalog.source(item)).font(.caption).lineLimit(2)
      Spacer()
      Text("Payload SHA-256").font(.caption.bold())
      Text(digest).font(.system(size: 9, design: .monospaced)).textSelection(.enabled).fixedSize(
        horizontal: false, vertical: true)
    }.frame(width: 178)
  }
  private var metadata: some View {
    Form {
      TextField("Title", text: $info.title)
      TextField("Developer", text: $record.developer)
      TextField("Publisher", text: $info.publisher)
      TextField("Release date", text: $record.release)
      TextField("Year", text: $info.year)
      TextField("Genre", text: $info.genre)
      TextField("Region", text: $record.region)
      TextField("Players", text: $record.players)
      TextField("Accessories", text: $record.peripherals)
      TextField("Format / board", text: $record.format)
      Picker("Edition", selection: $record.category) {
        ForEach(["Automatic"] + GameRecord.kinds, id: \.self) { Text($0) }
      }
    }.formStyle(.grouped)
  }
  private func museum() {
    guard let system = item.console else { return }
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.json]
    guard picker.runModal() == .OK, let url = picker.url else { return }
    do {
      let entry = try MuseumPack.match(
        LocalInput.bytes(url, limit: 2_097_152), system: system, digest: digest)
      let prompt = NSAlert()
      prompt.messageText = "Use this local catalog entry?"
      prompt.informativeText =
        ([
          entry.title, entry.id, entry.credit, entry.url, entry.developer, entry.publisher,
          entry.genre, entry.region, entry.peripherals,
        ].compactMap { $0 }).joined(separator: "\n")
        + "\n\nFill empty fields only. Save the game page to keep changes. Verify permission with the provider."
      prompt.addButton(withTitle: "Fill Empty Fields")
      prompt.addButton(withTitle: "Cancel")
      guard prompt.runModal() == .alertFirstButtonReturn else { return }
      if info.title.isEmpty { info.title = entry.title }
      if info.genre.isEmpty { info.genre = entry.genre ?? "" }
      if info.publisher.isEmpty { info.publisher = entry.publisher ?? "" }
      if record.region.isEmpty { record.region = entry.region ?? "" }
      if record.developer.isEmpty { record.developer = entry.developer ?? "" }
      if record.peripherals.isEmpty { record.peripherals = entry.peripherals ?? "" }
      if record.museum.isEmpty { record.museum = entry.url }
      let source = entry.id + " · " + entry.credit
      if !record.credit.split(separator: "\n").contains(Substring(source)) {
        record.credit += (record.credit.isEmpty ? "" : "\n") + source
      }
    } catch { NSAlert(error: error).runModal() }
  }
  private var personal: some View {
    Form {
      Picker("Status", selection: $record.status) {
        ForEach(["Backlog", "Playing", "Completed"], id: \.self) { Text($0) }
      }
      Picker("Rating", selection: $record.rating) {
        Text("Unrated").tag(0)
        ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
      }
      TextField("Personal best", text: $info.score)
      TextField("Collections", text: $info.collections, prompt: Text("Arcade, Two Players"))
      Picker("Compatibility", selection: $record.compatibility) {
        ForEach(
          ["Untested", "Starts", "Playable", "Verified", "Issues", "Unsupported"], id: \.self
        ) { Text($0) }
      }
      TextField("Notes", text: $info.notes, axis: .vertical).lineLimit(3...6)
      TextField("Media credits and permissions", text: $record.credit, axis: .vertical).lineLimit(
        2...4)
      Button("Load Offline Catalog...", action: museum).disabled(
        digest.count != 64 || item.console == nil)
      TextField("Museum URL", text: $record.museum)
      if let link = GameRecord.validLink(record.museum) {
        Link("Open museum entry", destination: link)
      } else if !record.museum.isEmpty {
        Text("Use an HTTPS link on retrogaming.maskedamedia.com.").foregroundStyle(.secondary)
      } else if let console = item.console, console != .nes,
        let link = URL(
          string: "https://retrogaming.maskedamedia.com/atari/games.html?platform=Atari+"
            + console.rawValue)
      {
        Link("Browse " + console.displayName + " at the museum", destination: link)
      }
    }.formStyle(.grouped)
  }
  var body: some View {
    VStack(alignment: .leading) {
      Text(info.title).font(.title2.bold()).lineLimit(1)
      Text(item.name).font(.caption).textSelection(.enabled).lineLimit(1)
      HStack(alignment: .top) {
        gallery
        VStack {
          Picker("Details", selection: $tab) {
            Text("Game").tag(0)
            Text("My collection").tag(1)
          }.pickerStyle(.segmented).labelsHidden()
          if tab == 0 { metadata } else { personal }
        }
      }
      HStack {
        Button("Cancel", action: done).keyboardShortcut(.cancelAction)
        Spacer()
        Button("Save") {
          info.record = record
          save(info)
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(16).frame(width: 606, height: 480)
      .task(id: item.path) {
        let url = URL(fileURLWithPath: item.path)
        digest = await Task.detached { (try? CartridgeFile.identity(url)) ?? "Unavailable" }.value
      }
  }
}

@MainActor enum CollectionReport {
  static func show(_ games: [Retro7800Paths.ROMItem]) {
    let catalog = Catalog.shared
    let activity = LibraryActivity.shared
    let missing = games.filter { catalog.coverURL($0) == nil }
    var lines = [
      "Local collection • " + (games.first?.console?.displayName ?? "Library"),
      "\(games.count) files • \(missing.count) missing covers",
      "\(games.filter {activity.favorite($0.path)}.count) favorites • \(games.filter {activity.seconds($0.path)>0}.count) played",
      "\(Int(min(games.reduce(0.0){$0+activity.seconds($1.path)}/60,100_000_000))) minutes played",
    ]
    let byStatus = Dictionary(grouping: games) {
      catalog.entries[$0.path]?.record?.status ?? "Backlog"
    }
    for key in byStatus.keys.sorted() { lines.append("\(key) • \(byStatus[key]?.count ?? 0)") }
    lines.append("Use File > Check Library with a trusted list for missing games.")
    lines.append("\nMissing front covers")
    lines += missing.map { $0.relativePath }
    let text = lines.joined(separator: "\n")
    let view = NSHostingController(rootView: ReportView(text: text))
    let window = NSWindow(contentViewController: view)
    window.title = "Collection Report"
    window.isReleasedWhenClosed = false
    window.center()
    panel = window
    window.makeKeyAndOrderFront(nil)
  }
  private static var panel: NSWindow?
  struct ReportView: View {
    let text: String
    var body: some View {
      VStack(alignment: .leading) {
        ScrollView {
          Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        Button("Save Private Report…") {
          let panel = NSSavePanel()
          panel.allowedContentTypes = [.plainText]
          panel.nameFieldStringValue = "RetroVCS collection.txt"
          if panel.runModal() == .OK, let url = panel.url {
            do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
              NSAlert(error: error).runModal()
            }
          }
        }
      }.padding().frame(width: 500, height: 380)
    }
  }
}

@MainActor
enum FinderCard {
  static func pdf(_ item: Retro7800Paths.ROMItem) -> Data {
    let catalog = Catalog.shared
    let info = catalog.details(item)
    let record = info.record ?? GameRecord()
    let system = item.console
    let lines = [
      record.release.isEmpty ? info.year : record.release, info.publisher, record.developer,
      info.genre, record.region.isEmpty ? item.shelfRegion : record.region, record.players,
      record.peripherals,
    ].filter { !$0.isEmpty }
    let card = VStack(alignment: .leading, spacing: 14) {
      HStack {
        VStack(alignment: .leading, spacing: 10) {
          Text("RETROVCS EMULATOR").font(.headline).tracking(2)
          Text(system?.displayName ?? "Unassigned").font(.largeTitle.bold())
        }
        Spacer()
        if let system { ControllerPrint(system: system, deck: true).frame(width: 170, height: 170) }
      }
      Divider()
      Text(catalog.title(item)).font(.system(size: 32, weight: .heavy)).lineLimit(3)
      Text(lines.joined(separator: " · ")).font(.title2).lineLimit(6)
      Text("Compatibility • " + record.compatibility).font(.headline)
      Spacer()
      Text(item.name).font(.system(.body, design: .monospaced)).lineLimit(3)
    }.padding(36).frame(width: 540, height: 640).foregroundStyle(.black).background(.white)
      .environment(\.colorScheme, .light)
    let data = NSMutableData()
    var bounds = CGRect(x: 0, y: 0, width: 540, height: 640)
    guard let sink = CGDataConsumer(data: data),
      let pdf = CGContext(consumer: sink, mediaBox: &bounds, nil)
    else { return Data() }
    pdf.beginPDFPage(nil)
    ImageRenderer(content: card).render(rasterizationScale: 2) { _, draw in draw(pdf) }
    pdf.endPDFPage()
    pdf.closePDF()
    return data as Data
  }
  static func export(_ item: Retro7800Paths.ROMItem) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.pdf]
    panel.nameFieldStringValue = item.name + " — Game Card.pdf"
    guard panel.runModal() == (.OK), let url = panel.url, url.pathExtension.lowercased() == "pdf"
    else { return }
    do {
      let card = pdf(item)
      guard !card.isEmpty else { throw CocoaError(.fileWriteUnknown) }
      try card.write(to: url, options: .atomic)
      NSWorkspace.shared.activateFileViewerSelecting([url])
    } catch { NSAlert(error: error).runModal() }
  }
}
