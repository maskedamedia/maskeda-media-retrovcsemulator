import AppKit
import EmulatorCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum ComputerLaunch {
  static var library: URL? {
    guard let file = Bundle.main.privateFrameworksURL?.appendingPathComponent("atari800.dylib"),
      FileManager.default.fileExists(atPath: file.path)
    else { return nil }
    return file
  }
  static var folder: URL {
    Retro7800Paths.savedDirectories().root.appendingPathComponent(
      "ROMs/Atari/8-bit", isDirectory: true)
  }
  static var lastFolder: URL {
    guard let path = UserDefaults.standard.string(forKey: "a8.folder"), path.hasPrefix("/"),
      FileManager.default.fileExists(atPath: path)
    else { return folder }
    return URL(fileURLWithPath: path, isDirectory: true)
  }
  static func choose(disk: Bool = false) -> URL? {
    let panel = NSOpenPanel()
    panel.directoryURL = lastFolder
    panel.allowedContentTypes = ((disk ? ["atr", "xfd"] : ComputerMedia.types) + ["zip"]).compactMap
    { UTType(filenameExtension: $0) }
    return panel.runModal() == .OK ? panel.url : nil
  }
  nonisolated static func scan(_ folder: URL) -> [URL] {
    let types = Set(ComputerMedia.types + ["zip"])
    guard
      let walker = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else { return [] }
    var rows = [URL]()
    for case let url as URL in walker {
      if Task.isCancelled { return [] }
      guard types.contains(url.pathExtension.lowercased()),
        let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
        attrs.isRegularFile == true, attrs.isSymbolicLink == false
      else { continue }
      rows.append(url)
      if rows.count == 50000 { break }
    }
    return rows.sorted {
      $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
    }
  }
}

struct ComputerLibrary: View {
  @AppStorage("a8.machine") private var model = 0
  @AppStorage("a8.pal") private var pal = false
  @AppStorage("a8.basic") private var basic = false
  @AppStorage("a8.automatic") private var automatic = true
  @AppStorage("a8.keepCopies") private var keepCopies = false
  @State private var inspect = false
  @State private var folder = ComputerLaunch.lastFolder
  @State private var files = [URL]()
  @State private var selected: URL?
  @State private var search = ""
  @State private var status = ""
  @State private var revision = 0
  @State private var busy = false
  @State private var running = false
  private var visible: [URL] {
    search.isEmpty
      ? files : files.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(search) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Atari 8-bit computers").font(.title2.bold())
        Spacer()
        Button("Open File…") { if let file = ComputerLaunch.choose() { play(file) } }.disabled(
          running)
        Button("Start BASIC") { play(nil) }.disabled(running)
        Button("Done") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut(.cancelAction)
      }
      Picker("Computer", selection: $model) {
        ForEach(AtariMachine.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
      }.pickerStyle(.segmented).disabled(running)
      HStack {
        Toggle("Auto profiles", isOn: $automatic)
          .help(
            "Apply tested settings and startup fixes for exact matches. Turn off for original loading."
          )
        Toggle("PAL", isOn: $pal)
        Toggle("Enable BASIC", isOn: $basic)
        Toggle("Inspect doubled ATR lengths", isOn: $inspect)
          .help("Use only complete 128-byte sectors in a read-only temporary copy.")
      }.disabled(running)
      Divider()
      HStack {
        TextField("Search this folder", text: $search).textFieldStyle(.roundedBorder)
        Button("Choose Folder…") {
          let panel = NSOpenPanel()
          panel.canChooseDirectories = true
          panel.canChooseFiles = false
          if panel.runModal() == .OK, let url = panel.url {
            folder = url
            UserDefaults.standard.set(url.path, forKey: "a8.folder")
            search = ""
            revision += 1
          }
        }
        Button("Default") {
          folder = ComputerLaunch.folder
          UserDefaults.standard.removeObject(forKey: "a8.folder")
          search = ""
          revision += 1
        }
        Button("Refresh") { revision += 1 }
      }
      Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(
        .middle)
      List(visible, id: \.self, selection: $selected) { url in
        HStack {
          Text(url.deletingPathExtension().lastPathComponent).lineLimit(1)
          Spacer()
          Text(url.pathExtension.uppercased()).font(.caption.monospaced()).foregroundStyle(
            .secondary)
        }.contentShape(Rectangle()).help(url.path).onTapGesture(count: 2) {
          selected = url
          play(url)
        }.onTapGesture { selected = url }.tag(url)
      }.overlay {
        if busy {
          ProgressView()
        } else if visible.isEmpty {
          Text(
            files.isEmpty
              ? "Open a disk, cassette, program or cartridge, or start BASIC." : "No matching files"
          ).foregroundStyle(.secondary)
        }
      }
      HStack {
        Text(
          running
            ? "Computer running in its own window"
            : visible.count == 1 ? "1 file" : "\(visible.count) files"
        )
        .foregroundStyle(.secondary)
        Spacer()
        Toggle("Keep ATR changes", isOn: $keepCopies).disabled(running)
          .help("Save changes to writable disks on close. Turn off to start from originals.")
        Button("Show Folder") { NSWorkspace.shared.open(folder) }
        Button("Start") { if let selected { play(selected) } }.keyboardShortcut(.defaultAction)
          .disabled(running || selected == nil || busy)
      }
      Text(
        status.isEmpty
          ? "Open a program, a disk set or a choice of tapes. Use Swap Disk for disk sets."
          : status
      )
      .font(.callout).foregroundStyle(status.isEmpty ? Color.secondary : Color.orange).fixedSize(
        horizontal: false, vertical: true)
    }.padding(20).frame(width: 720, height: 530)
      .onChange(of: search) { selected = nil }
      .task(id: revision) {
        busy = true
        selected = nil
        let target = folder
        let work = Task.detached(priority: .userInitiated) { ComputerLaunch.scan(target) }
        let result = await withTaskCancellationHandler {
          await work.value
        } onCancel: {
          work.cancel()
        }
        if !Task.isCancelled {
          files = result
          busy = false
        }
      }
  }

  private func play(_ url: URL?) {
    guard !running, let executable = Bundle.main.executableURL else { return }
    do {
      var settings = ComputerProfile(
        machine: AtariMachine(rawValue: model) ?? .xl, pal: pal, basic: basic)
      var selection = 0
      if let url {
        let items = try ComputerMedia.collection(url, inspect: inspect, automatic: automatic)
        guard let first = items.first else { throw ComputerMedia.Failure.archive }
        if items.count > 1 && !["atr", "xfd"].contains(first.media.kind) {
          let alert = NSAlert()
          alert.messageText = "Choose a cassette"
          let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
          picker.addItems(withTitles: items.map { $0.name })
          alert.accessoryView = picker
          alert.addButton(withTitle: "Start")
          alert.addButton(withTitle: "Cancel")
          guard alert.runModal() == .alertFirstButtonReturn else { return }
          selection = picker.indexOfSelectedItem
        }
        guard items.indices.contains(selection) else { throw ComputerMedia.Failure.archive }
        settings = settings.resolved(
          for: items[selection].media,
          automatic: automatic)
      }
      let process = Process()
      process.executableURL = executable
      process.arguments = [
        "--computer", String(settings.machine.rawValue), settings.pal ? "pal" : "ntsc",
        settings.basic ? "basic" : "off",
        inspect ? "inspect" : "strict", url?.path ?? "", keepCopies ? "keep" : "session",
        automatic ? "auto" : "manual", String(selection),
      ]
      let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(
        at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      process.currentDirectoryURL = scratch
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      process.terminationHandler = { child in
        try? FileManager.default.removeItem(at: scratch)
        Task { @MainActor in
          running = false
          status =
            child.terminationStatus == 0
            ? "" : "Session stopped unexpectedly. Try a different machine or BASIC setting."
        }
      }
      status = ""
      running = true
      do { try process.run() } catch {
        running = false
        try? FileManager.default.removeItem(at: scratch)
        throw error
      }
    } catch { status = error.localizedDescription }
  }
}
