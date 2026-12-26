import EmulatorCore
import SwiftUI

struct LibraryCheck: View {
  @State private var byPath = true
  @State private var report = ""
  @State private var scan = 0
  @State private var checked = 0
  @State private var total = 0
  @State private var pending = true
  @State private var result: [String: String] = [:]
  var body: some View {
    VStack(alignment: .leading) {
      Text("Cartridge integrity").font(.title2.bold())
      Text(
        "Compare the SHA-256 of each game payload with a list you trust. Headers are excluded. Reports include local file names."
      )
      if pending {
        if total > 0 {
          ProgressView(
            "Checked \(checked) of \(total) files", value: Double(checked), total: Double(total))
        } else {
          ProgressView("Finding local files…")
        }
      } else {
        ScrollView {
          Text(report).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).font(
            .caption.monospaced())
        }
        Toggle("Check paths against a previous RetroVCS Emulator export", isOn: $byPath)
        Text(
          byPath
            ? "Detect missing, added and changed files in the same folders."
            : "Match hashes only. Use this after moving your library."
        ).font(.caption)
        HStack {
          Button("Rescan") {
            pending = true
            scan += 1
          }
          Button("Compare SHA-256 List…") {
            let panel = NSOpenPanel()
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
              let f = try FileHandle(forReadingFrom: url)
              defer { try? f.close() }
              guard let d = try f.read(upToCount: 4_194_305), d.count <= 4_194_304,
                let text = String(data: d, encoding: .utf8)
              else { throw CocoaError(.fileReadCorruptFile) }
              report = try LibraryInventory(result).compare(text, byPath: byPath)
            } catch { NSAlert(error: error).runModal() }
          }
          Button("Export SHA-256 List…") {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "RetroVCS-Emulator-SHA256.txt"
            if panel.runModal() == .OK, let url = panel.url {
              do {
                try LibraryInventory(result).export().write(
                  to: url, atomically: true, encoding: .utf8)
              } catch { NSAlert(error: error).runModal() }
            }
          }.disabled(result.isEmpty || result.values.contains(""))
        }
      }
      Spacer()
    }.padding(18).frame(width: 580, height: 400).task(id: scan) {
      pending = true
      checked = 0
      total = 0
      let paths = await Task.detached(priority: .utility) {
        Retro7800Paths.availableROMs().map { $0.path }
      }.value
      guard !Task.isCancelled else { return }
      total = paths.count
      guard let scanned = await LibraryInventory.scan(paths, progress: { checked = $0 }),
        !Task.isCancelled
      else { return }
      result = scanned.files
      let unreadable = result.filter { $0.value.isEmpty }.keys.sorted()
      let unique = Set(result.values.filter { !$0.isEmpty })
      report =
        "\(result.count) files, \(unique.count) unique payloads, \(unreadable.count) invalid or unreadable.\n"
        + (unreadable.isEmpty ? "" : "Resolve these files before exporting.\n")
        + unreadable.joined(separator: "\n")
      pending = false
    }
  }
}
