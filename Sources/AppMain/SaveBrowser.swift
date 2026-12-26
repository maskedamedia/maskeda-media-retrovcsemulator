import AppKit
import EmulatorCore
import SwiftUI

struct SaveBrowser: View {
  let game: Retro7800ViewController
  @State private var revision = 0
  @State private var names =
    UserDefaults.standard.dictionary(forKey: "slot.names") as? [String: String] ?? [:]
  private func action(_ operation: () throws -> Void) {
    do {
      try operation()
      revision += 1
    } catch { NSAlert(error: error).runModal() }
  }
  private func label(_ url: URL, _ slot: Int) -> Binding<String> {
    Binding(
      get: { names[url.lastPathComponent] ?? "" },
      set: { value in
        names[url.lastPathComponent] = value
        UserDefaults.standard.set(names, forKey: "slot.names")
      })
  }
  private func row(_ slot: Int) -> some View {
    let url = game.slotURL(slot)
    let backup = url.appendingPathExtension("bak")
    let exists = FileManager.default.fileExists(atPath: url.path)
    let hasBackup = FileManager.default.fileExists(atPath: backup.path)
    return HStack(spacing: 12) {
      if let image = game.preview(slot: slot) {
        Image(nsImage: image).resizable().interpolation(.none).frame(width: 88, height: 66)
      } else {
        Image(systemName: "rectangle.dashed").frame(width: 88, height: 66)
      }
      VStack(alignment: .leading) {
        Text(slot == 0 ? "Automatic" : "Slot \(slot)").font(.headline)
        TextField("Label", text: label(url, slot))
        if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate
        {
          Text(date.formatted()).font(.caption)
        }
      }
      Button("Load") {
        if slot > 0 { Preferences.shared.options.slot = slot }
        game.loadState(automatic: slot == 0)
        NSApp.keyWindow?.performClose(nil)
      }.disabled(!exists)
      Menu("Manage") {
        Button("Export Save…") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = url.lastPathComponent
          if panel.runModal() == .OK, let to = panel.url {
            action { try game.readSave(url).write(to: to, options: .atomic) }
          }
        }.disabled(!exists)
        Button("Load Previous Version") {
          action {
            try game.restoreBackup(backup)
            NSApp.keyWindow?.performClose(nil)
          }
        }.disabled(!hasBackup)
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.disabled(
          !exists)
        Button("Move to Trash…", role: .destructive) {
          let alert = NSAlert()
          alert.messageText = "Move this save and its preview to the Trash?"
          alert.addButton(withTitle: "Move to Trash")
          alert.addButton(withTitle: "Cancel")
          if alert.runModal() == .alertFirstButtonReturn {
            action {
              try FileManager.default.trashItem(at: url, resultingItemURL: nil)
              let png = url.appendingPathExtension("png")
              if FileManager.default.fileExists(atPath: png.path) {
                try FileManager.default.trashItem(at: png, resultingItemURL: nil)
              }
            }
          }
        }.disabled(!exists)
      }.fixedSize()
    }.padding(.vertical, 6)
  }
  var body: some View {
    VStack(alignment: .leading) {
      Text("Current Game").font(.title2.bold())
      Text("Each slot keeps one previous version. Load it and save to another slot to keep both.")
        .font(.caption)
      List(0...9, id: \.self) { slot in row(slot) }.id(revision)
      Button("Show Save Folder") { NSWorkspace.shared.open(Retro7800Paths.savedDirectories().save) }
    }.padding(18).frame(width: 580, height: 540)
  }
}
