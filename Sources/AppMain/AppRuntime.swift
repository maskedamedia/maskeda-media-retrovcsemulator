import AppKit
import EmulatorCore
import Foundation
import SwiftUI

@MainActor
enum Retro7800Application {
  static func launch(romURL: URL?) {
    let app = NSApplication.shared
    let delegate = ApplicationDelegate(romURL: romURL)
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private var romURL: URL?
  private var panels: [String: NSWindow] = [:]
  private func showPanel<Content: View>(_ title: String, _ content: Content) {
    let panel =
      panels[title] ?? SettingsWindow(contentViewController: NSHostingController(rootView: content))
    panel.title = title
    panel.styleMask = [.titled, .closable]
    panel.isReleasedWhenClosed = false
    panel.delegate = self
    if panels[title] == nil { panel.center() }
    panels[title] = panel
    panel.makeKeyAndOrderFront(nil)
  }
  private var settingsWindow: NSWindow?
  private let recentMenu = NSMenu(title: "Open Recent")
  private let slotMenu = NSMenu(title: "Save Slot")
  private let gameMenu = NSMenu(title: "Game")
  private var game: Retro7800ViewController? {
    windowController?.window?.contentViewController as? Retro7800ViewController
  }
  private var windowController: WindowController?

  init(romURL: URL?) {
    self.romURL = romURL
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first(where: { $0.isFileURL }) else { return }
    if let game { game.loadROM(at: url) } else { romURL = url }
  }

  @objc private func mountChanged() { LibraryWatch.shared.schedule() }
  func applicationDidFinishLaunching(_ notification: Notification) {
    Retro7800Paths.ensureDefaultDirectoriesExist()
    Retro7800Log.info("Application launched")
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(mountChanged), name: name, object: nil)
    }
    installMainMenu()
    applyAppearance()
    let prefs = Preferences.shared
    let last =
      prefs.options.reopen
      ? prefs.recent.first(where: { path in
        Retro7800Paths.ROMItem(path: path, relativePath: path).console == prefs.console
          && FileManager.default.fileExists(atPath: path)
      }).map { URL(fileURLWithPath: $0) } : nil
    let controller = WindowController(romURL: romURL ?? last)
    windowController = controller
    controller.window?.delegate = self
    game?.sessionEnding = { [weak self] in self?.closeGamePanels() }
    prefs.changed = { [weak self] in self?.game?.applySettings() }
    prefs.historyCleared = { [weak self] in self?.game?.resetPlayTime() }
    prefs.foldersChanged = { [weak self] in self?.game?.refreshROMDirectorySelection(nil) }
    if let window = controller.window {
      let tools = NSTitlebarAccessoryViewController()
      tools.layoutAttribute = .right
      let buttons = [
        NSButton(title: "Library", target: self, action: #selector(unloadDocument(_:))),
        NSButton(title: "Game ▾", target: self, action: #selector(showGameMenu(_:))),
        NSButton(title: "Settings", target: self, action: #selector(showSettings)),
      ]
      for button in buttons { button.bezelStyle = .accessoryBarAction }
      let bar = NSStackView(views: buttons)
      bar.edgeInsets = NSEdgeInsets(top: 1, left: 4, bottom: 1, right: 8)
      bar.setFrameSize(bar.fittingSize)
      tools.view = bar
      window.addTitlebarAccessoryViewController(tools)
      game?.gameTools = bar
      bar.isHidden = game?.isPlaying != true
    }
    controller.showWindow(nil)
    if prefs.options.fullscreen { controller.window?.toggleFullScreen(nil) }
    NSApp.activate(ignoringOtherApps: true)
    Updates.check(automatic: true)
  }

  @objc private func showGameMenu(_ sender: NSButton) {
    gameMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
  }

  @objc private func didWake(_ notification: Notification) { game?.wakeAudio() }
  @objc private func restoreLibrary() {
    if game?.isPlaying == false { LibraryBackup.restoreMissing() }
  }
  @objc private func manual() {
    showPanel(
      "RetroVCS Emulator Guide",
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text("Play a game").font(.title)
          Text(
            "Choose Folder scans subfolders. Open ROM loads a single cartridge or a ZIP containing one game. Extract 7z archives first. Double-click a game in List or choose a cover in Grid."
          )
          Text("Default controls").font(.headline)
          Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 6) {
            GridRow {
              Text("Move")
              Text("Arrows or WASD")
            }
            GridRow {
              Text("Fire 1 / Fire 2")
              Text("Z or Space / X")
            }
            GridRow {
              Text("Select / Reset")
              Text("Tab / Return")
            }
            GridRow {
              Text("Pause / Resume")
              Text("P")
            }
            GridRow {
              Text("Return to library")
              Text("Esc")
            }
          }
          Text(
            "Some games start with Fire. Return can restart a game in progress. Change bindings in Settings."
          )
          Text("Picture and sound").font(.headline)
          Text(
            "Start with Sharp for crisp pixels. Adjust color and edges in Settings. Try Night, Headphones or Small Speakers to match your listening setup."
          )
          Text("Save and recover").font(.headline)
          Text(
            "Choose a slot in Game > Save Slot. Manage Saves lets you recover the previous copy. Turn on minute checkpoints in Save States and choose Game > Recover Checkpoint during play."
          )
          Text(
            "Back up your library before switching builds. Older versions cannot open new saves. Use File > Restore Missing Items from the library to fill gaps without replacing current files."
          )
        }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(20)
      }.frame(width: 590, height: 530))
  }
  @objc private func backupLibrary() { LibraryBackup.choose() }

  @objc private func nextDisplay() {
    guard let window = windowController?.window, let screen = window.screen,
      let index = NSScreen.screens.firstIndex(of: screen), NSScreen.screens.count > 1
    else { return }
    if window.styleMask.contains(.fullScreen) {
      NSSound.beep()
      return
    }
    let next = NSScreen.screens[(index + 1) % NSScreen.screens.count].visibleFrame
    let width = min(window.frame.width, next.width)
    let height = min(window.frame.height, next.height)
    window.setFrame(
      NSRect(x: next.midX - width / 2, y: next.midY - height / 2, width: width, height: height),
      display: true)
  }

  @objc private func checkUpdates() { Updates.check() }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  @objc
  private func openDocument(_ sender: Any?) {
    windowController?.openDocument(sender)
  }

  @objc
  private func unloadDocument(_ sender: Any?) {
    windowController?.unloadDocument(sender)
  }

  @objc
  private func chooseROMDirectory(_ sender: Any?) {
    windowController?.chooseROMDirectory(sender)
  }

  @objc
  private func revealROMDirectory(_ sender: Any?) {
    windowController?.revealROMDirectory(sender)
  }

  @objc
  private func showLogWindow(_ sender: Any?) {
    Retro7800Log.showWindow()
  }

  @objc func showCredits() {
    let title = "Credits"
    showPanel(title, CreditsView { [weak self] in self?.panels[title]?.performClose(nil) })
  }

  @objc private func showLicenses() {
    NSWorkspace.shared.activateFileViewerSelecting(CreditDocument.bundled.map(\.url))
  }

  func checkSegaMenu() -> Bool {
    installMainMenu()
    guard let sega, let executable = Bundle(url: sega)?.executableURL,
      FileManager.default.isExecutableFile(atPath: executable.path),
      let menu = NSApp.mainMenu
    else { return false }
    let items = menu.items.flatMap { $0.submenu?.items ?? [] }
    let matches = items.filter { $0.action == #selector(showSega) }
    guard matches.count == 1, let entry = matches.first else { return false }
    return entry.target === self && entry.keyEquivalent == "0"
      && entry.keyEquivalentModifierMask.contains(.command) && validateMenuItem(entry)
      && items.contains { $0.action == #selector(showHandheld) }
      && items.contains { $0.action == #selector(showComputers) }
  }

  private func installMainMenu() {
    let mainMenu = NSMenu(title: "MainMenu")

    let appMenuItem = NSMenuItem()
    mainMenu.addItem(appMenuItem)

    let appMenu = NSMenu(title: "RetroVCS Emulator")
    appMenu.addItem(
      withTitle: "About RetroVCS Emulator",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(withTitle: "Credits…", action: #selector(showCredits), keyEquivalent: "")
      .target = self
    if Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt") != nil {
      appMenu.addItem(withTitle: "Licenses…", action: #selector(showLicenses), keyEquivalent: "")
        .target = self
    }
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: ""
    ).target = self
    appMenu.addItem(withTitle: "Settings...", action: #selector(showSettings), keyEquivalent: ",")
      .target = self
    appMenu.addItem(.separator())
    let quitItem = NSMenuItem(
      title: "Quit RetroVCS Emulator",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    quitItem.keyEquivalentModifierMask = [.command]
    appMenu.addItem(quitItem)
    mainMenu.setSubmenu(appMenu, for: appMenuItem)

    let fileMenuItem = NSMenuItem()
    mainMenu.addItem(fileMenuItem)

    let fileMenu = NSMenu(title: "File")
    let openItem = NSMenuItem(
      title: "Open…",
      action: #selector(openDocument(_:)),
      keyEquivalent: "o"
    )
    openItem.keyEquivalentModifierMask = [.command]
    openItem.target = self
    fileMenu.addItem(openItem)
    if ComputerLaunch.library != nil {
      fileMenu.addItem(
        withTitle: "Atari 8-bit Computers…", action: #selector(showComputers), keyEquivalent: "8"
      ).target = self
    }
    if let handheld, FileManager.default.fileExists(atPath: handheld.path) {
      fileMenu.addItem(
        withTitle: "Game Boy and Color…", action: #selector(showHandheld), keyEquivalent: "9"
      ).target = self
    }
    if let sega, FileManager.default.fileExists(atPath: sega.path) {
      fileMenu.addItem(
        withTitle: "Sega Cartridges…", action: #selector(showSega), keyEquivalent: "0"
      ).target = self
    }
    recentMenu.delegate = self
    fileMenu.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recentMenu
    let chooseROMFolderItem = NSMenuItem(
      title: "Choose ROM Folder…",
      action: #selector(chooseROMDirectory(_:)),
      keyEquivalent: "o"
    )
    chooseROMFolderItem.keyEquivalentModifierMask = [.command, .option]
    chooseROMFolderItem.target = self
    fileMenu.addItem(chooseROMFolderItem)
    let revealROMFolderItem = NSMenuItem(
      title: "Show ROM Folder in Finder",
      action: #selector(revealROMDirectory(_:)),
      keyEquivalent: "r"
    )
    revealROMFolderItem.keyEquivalentModifierMask = [.command, .option]
    revealROMFolderItem.target = self
    fileMenu.addItem(revealROMFolderItem)
    fileMenu.addItem(.separator())
    let unloadItem = NSMenuItem(
      title: "Return to Library",
      action: #selector(unloadDocument(_:)),
      keyEquivalent: "l"
    )
    unloadItem.keyEquivalentModifierMask = [.command, .shift]
    unloadItem.target = self
    fileMenu.addItem(unloadItem)
    fileMenu.addItem(
      withTitle: "Back Up Library…", action: #selector(backupLibrary), keyEquivalent: ""
    ).target = self
    fileMenu.addItem(
      withTitle: "Restore Missing Items…", action: #selector(restoreLibrary), keyEquivalent: ""
    ).target = self
    fileMenu.addItem(
      withTitle: "Check Library…", action: #selector(checkLibrary), keyEquivalent: ""
    ).target =
      self

    mainMenu.setSubmenu(fileMenu, for: fileMenuItem)

    let editMenuItem = NSMenuItem()
    mainMenu.addItem(editMenuItem)

    let editMenu = NSMenu(title: "Edit")
    let undoItem = NSMenuItem(
      title: "Undo",
      action: Selector(("undo:")),
      keyEquivalent: "z"
    )
    undoItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(undoItem)
    let redoItem = NSMenuItem(
      title: "Redo",
      action: Selector(("redo:")),
      keyEquivalent: "Z"
    )
    redoItem.keyEquivalentModifierMask = [.command, .shift]
    editMenu.addItem(redoItem)
    editMenu.addItem(.separator())
    let cutItem = NSMenuItem(
      title: "Cut",
      action: #selector(NSText.cut(_:)),
      keyEquivalent: "x"
    )
    cutItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(cutItem)
    let copyItem = NSMenuItem(
      title: "Copy",
      action: #selector(NSText.copy(_:)),
      keyEquivalent: "c"
    )
    copyItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(copyItem)
    let pasteItem = NSMenuItem(
      title: "Paste",
      action: #selector(NSText.paste(_:)),
      keyEquivalent: "v"
    )
    pasteItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(pasteItem)
    editMenu.addItem(.separator())
    let selectAllItem = NSMenuItem(
      title: "Select All",
      action: #selector(NSResponder.selectAll(_:)),
      keyEquivalent: "a"
    )
    selectAllItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(selectAllItem)
    editMenu.addItem(.separator())
    for (tag, title, key) in [
      (0, "Find in Library", "f"), (1, "Show List", "1"), (2, "Show Grid", "2"),
      (3, "Toggle TV Mode", "t"),
    ] {
      let item = editMenu.addItem(
        withTitle: title, action: #selector(libraryCommand(_:)), keyEquivalent: key)
      item.tag = tag
      item.target = self
    }
    editMenu.addItem(.separator())
    for (i, system) in ConsoleSystem.allCases.enumerated() {
      let item = editMenu.addItem(
        withTitle: "Show " + system.displayName, action: #selector(libraryCommand(_:)),
        keyEquivalent: String(i + 1))
      item.keyEquivalentModifierMask = [.command, .option]
      item.tag = 10 + i
      item.target = self
    }
    mainMenu.setSubmenu(editMenu, for: editMenuItem)

    let gameRoot = NSMenuItem()
    mainMenu.addItem(gameRoot)
    gameRoot.submenu = gameMenu
    gameMenu.delegate = self
    func command(_ title: String, _ key: String, _ tag: Int) {
      let item = gameMenu.addItem(
        withTitle: title, action: #selector(runCommand(_:)), keyEquivalent: key)
      item.tag = tag
      item.target = self
    }
    command("Pause", "p", 1)
    command("Advance One Frame", ".", 13)
    command("Instant Replay…", "", 14)
    command("Reset", "r", 2)
    command("Save Screenshot…", "k", 8)
    command("Save Enhanced PNG…", "", 12)
    command("Start WAV Recording…", "", 11)
    command("Start MP4 Recording…", "", 15)
    command("Rewind 5 Seconds", "[", 10)
    command("Fast Forward", "d", 9)
    gameMenu.addItem(.separator())
    command("Quick Save", "s", 3)
    command("Quick Load", "l", 4)
    command("Load Automatic Save", "", 5)
    command("Manage Saves…", "", 16)
    command("Recover Checkpoint", "", 18)
    command("Live Signal Monitor...", "", 19)
    command("Reload Cartridge from Disk", "", 20)
    command("Machine Inspector…", "", 17)
    gameMenu.addItem(withTitle: "Save Slot", action: nil, keyEquivalent: "").submenu = slotMenu
    slotMenu.delegate = self
    gameMenu.addItem(.separator())
    command("Mute", "u", 6)
    command("Enter Full Screen", "f", 7)
    gameMenu.items.last?.keyEquivalentModifierMask = [.control, .command]
    let windowMenuItem = NSMenuItem()
    mainMenu.addItem(windowMenuItem)

    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(
      withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowMenu.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowMenu.addItem(.separator())
    let logItem = NSMenuItem(
      title: "Show Logs",
      action: #selector(showLogWindow(_:)),
      keyEquivalent: "y"
    )
    logItem.keyEquivalentModifierMask = [.command, .shift]
    logItem.target = self
    windowMenu.addItem(logItem)
    let move = windowMenu.addItem(
      withTitle: "Move to Next Display", action: #selector(nextDisplay), keyEquivalent: "")
    move.target = self
    mainMenu.setSubmenu(windowMenu, for: windowMenuItem)

    let help = NSMenu(title: "Help")
    let root = NSMenuItem()
    mainMenu.addItem(root)
    root.submenu = help
    help.addItem(
      withTitle: "RetroVCS Emulator Guide", action: #selector(manual), keyEquivalent: "?"
    )
    .target = self
    help.addItem(
      withTitle: "Export Diagnostics…", action: #selector(diagnostics), keyEquivalent: ""
    ).target = self
    NSApp.mainMenu = mainMenu
  }
}

extension ApplicationDelegate: NSMenuDelegate, NSMenuItemValidation, NSWindowDelegate {
  private func closeGamePanels() {
    for panel in Array(panels.values) { panel.close() }
  }

  func windowWillClose(_ notification: Notification) {
    if let window = notification.object as? NSWindow, window === windowController?.window {
      window.delegate = nil
      game?.finishSession()
      closeGamePanels()
      let settings = settingsWindow
      settingsWindow = nil
      settings?.close()
      return
    }
    if let panel = notification.object as? NSWindow, panels[panel.title] === panel {
      panels.removeValue(forKey: panel.title)
      panel.contentViewController = nil
    }
    if let window = notification.object as? NSWindow, window === settingsWindow,
      let main = windowController?.window, main.isVisible
    {
      settingsWindow = nil
      window.contentViewController = nil
      main.makeKeyAndOrderFront(nil)
    }
  }

  func applicationWillTerminate(_ notification: Notification) { game?.finishSession() }

  private var handheld: URL? {
    Bundle.main.builtInPlugInsURL?.appendingPathComponent("RetroVCS Handheld.app")
  }

  @objc func showHandheld() {
    guard let handheld else { return }
    NSWorkspace.shared.openApplication(at: handheld, configuration: .init()) { _, error in
      if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
    }
  }

  private var sega: URL? {
    Bundle.main.builtInPlugInsURL?.appendingPathComponent("RetroVCS Sega.app")
  }

  @objc func showSega() {
    guard let sega else { return }
    NSWorkspace.shared.openApplication(at: sega, configuration: .init()) { _, error in
      if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
    }
  }

  @objc func showComputers() {
    guard ComputerLaunch.library != nil else { return }
    try? FileManager.default.createDirectory(
      at: ComputerLaunch.folder, withIntermediateDirectories: true)
    showPanel("Atari 8-bit Computers", ComputerLibrary())
  }
  @objc func showSettings() {
    if settingsWindow == nil {
      let window = SettingsWindow(
        contentViewController: NSHostingController(
          rootView:
            PreferencesView { [weak self] in self?.settingsWindow?.performClose(nil) }))
      window.delegate = self
      window.styleMask = [.titled, .closable]
      window.title = "RetroVCS Emulator Settings"
      window.isReleasedWhenClosed = false
      window.collectionBehavior.insert(.fullScreenAuxiliary)
      window.center()
      settingsWindow = window
    }
    settingsWindow?.makeKeyAndOrderFront(nil)
  }

  @objc private func runCommand(_ item: NSMenuItem) {
    switch item.tag {
    case 19:
      showPanel("Live Signal Monitor", SignalScope())
      panels["Live Signal Monitor"]?.level = .floating
      windowController?.window?.makeKeyAndOrderFront(nil)
    case 20: game?.reloadImage()
    case 18: game?.recover()
    case 1: game?.togglePause()
    case 2: game?.resetConsole()
    case 3: game?.save()
    case 4: game?.loadState()
    case 5: game?.loadState(automatic: true)
    case 6: Preferences.shared.options.mute.toggle()
    case 8: game?.saveScreenshot()
    case 9: game?.toggleFastForward()
    case 13: game?.stepFrame()
    case 14: showPanel("Instant Replay", MediaPreview(replay: true).padding().frame(width: 780))
    case 10: game?.rewind()
    case 11: game?.toggleRecording()
    case 15: game?.toggleMovie()
    case 16: if let game { showPanel("Save Manager", SaveBrowser(game: game)) }
    case 17: if let game { showPanel("Machine Inspector", Inspector(game: game)) }
    case 12: game?.saveScreenshot(enhanced: true)
    case 7: windowController?.window?.toggleFullScreen(nil)
    default: break
    }
  }

  @objc private func diagnostics() { game?.exportDiagnostics() }
  @objc private func checkLibrary() { showPanel("Check Library", LibraryCheck()) }
  @objc private func libraryCommand(_ item: NSMenuItem) {
    guard windowController?.window?.isKeyWindow == true else { return }
    game?.libraryCommand(item.tag)
  }
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(libraryCommand(_:)) {
      return game?.isPlaying == false && windowController?.window?.isKeyWindow == true
    }
    if item.action == #selector(restoreLibrary) { return game?.isPlaying == false }
    if item.action == #selector(runCommand(_:)), ![6, 7].contains(item.tag) {
      guard let game, game.isPlaying else { return false }
      if item.tag == 20 { return !game.isRecording && !game.filming }
      if item.tag == 17 { return Playback.system == .proSystem }
      if item.tag == 18 { return game.canRecover }
      if item.tag == 14 { return !MediaHistory.shared.segments.isEmpty }
      if item.tag == 15 {
        return game.filming
          || (!game.isRecording && !game.fastForward && Preferences.shared.options.speed == 1)
      }
      if item.tag == 11 {
        if game.filming { return false }
        return game.isRecording || (!game.fastForward && Preferences.shared.options.speed == 1)
      }
      if item.tag == 10 { return game.canRewind }
      if item.tag == 4 || item.tag == 5 { return game.hasSave(automatic: item.tag == 5) }
    }
    return true
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let prefs = Preferences.shared
    if menu === recentMenu {
      menu.removeAllItems()
      for path in prefs.recent {
        let url = URL(fileURLWithPath: path)
        let item = menu.addItem(
          withTitle: url.deletingPathExtension().lastPathComponent,
          action: #selector(openRecent(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = url
        item.toolTip = path
      }
      if menu.items.isEmpty {
        menu.addItem(withTitle: "No Recent Games", action: nil, keyEquivalent: "")
      }
    } else if menu === slotMenu {
      menu.removeAllItems()
      for slot in 1...9 {
        let item = menu.addItem(
          withTitle: "Slot \(slot)", action: #selector(selectSlot(_:)), keyEquivalent: String(slot))
        item.tag = slot
        item.target = self
        item.image = game?.preview(slot: slot)
        item.state = slot == prefs.options.slot ? .on : .off
      }
    } else if menu === gameMenu {
      menu.item(withTag: 15)?.title =
        game?.filming == true ? "Stop MP4 Recording" : "Start MP4 Recording…"
      menu.item(withTag: 11)?.title =
        game?.isRecording == true ? "Stop WAV Recording" : "Start WAV Recording…"
      menu.item(withTag: 5)?.image = game?.preview(slot: 0)
      menu.item(withTag: 1)?.title = game?.isPaused == true ? "Resume" : "Pause"
      menu.item(withTag: 9)?.state = game?.fastForward == true ? .on : .off
      menu.item(withTag: 6)?.state = prefs.options.mute ? .on : .off
      menu.item(withTag: 7)?.title =
        windowController?.window?.styleMask.contains(.fullScreen) == true
        ? "Exit Full Screen" : "Enter Full Screen"
      slotMenu.title = "Save Slot \(prefs.options.slot)"
      menu.items.first { $0.submenu === slotMenu }?.title = slotMenu.title
    }
  }

  @objc private func selectSlot(_ item: NSMenuItem) { Preferences.shared.options.slot = item.tag }
  @objc private func openRecent(_ item: NSMenuItem) {
    if let url = item.representedObject as? URL { game?.loadROM(at: url) }
  }
}

private struct CreditDocument: Identifiable {
  let title: String
  let url: URL
  var id: String { url.lastPathComponent }

  static let bundled: [Self] = [
    ("RetroVCS Emulator · GPL v2", "LICENSE"),
    ("Third-party notices", "ThirdPartyNotices"),
    ("ProSystem", "ProSystem-License"),
    ("PokeySound and TiaSound", "LGPL-2.0"),
    ("Stella", "stella-license"),
    ("Atari800", "atari800-license"),
    ("Atari800 contributors", "atari800-credits"),
    ("Altirra computer firmware", "atari800-altirra"),
    ("a5200", "a5200-license"),
    ("Altirra 5200 OS", "Altirra"),
    ("FCEUmm", "fceumm-license"),
    ("FCE Ultra contributors", "fceumm-authors"),
    ("NES NTSC filter", "fceumm-ntsc-license"),
  ].compactMap { title, name in
    Bundle.main.url(forResource: name, withExtension: "txt").map { Self(title: title, url: $0) }
  }
}

private struct CreditsView: View {
  let close: () -> Void
  @State private var reading = false
  @State private var selection = "LICENSE.txt"
  private let files = CreditDocument.bundled

  private func includes(_ name: String) -> Bool {
    files.contains { $0.id == name }
  }

  var body: some View {
    VStack(spacing: 14) {
      HStack(spacing: 12) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text("RetroVCS Emulator").font(.title2.bold())
          Text("maskeda media and the RetroVCS contributors").foregroundStyle(.secondary)
        }
        Spacer()
      }
      Picker("View", selection: $reading) {
        Text("Credits").tag(false)
        Text("Licenses and Notices").tag(true)
      }.pickerStyle(.segmented).labelsHidden().disabled(files.isEmpty)
      if reading { notices } else { credits }
      Divider()
      HStack {
        if !files.isEmpty {
          Button("Show Files in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting(files.map(\.url))
          }
        }
        Spacer()
        Button("Done", action: close).keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 560, height: 510)
  }

  private var credits: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text("Emulation").font(.headline)
        Text(
          "**Atari 7800** · [ProSystem](https://github.com/libretro/prosystem-libretro) by Greg Stanton and the libretro contributors. Ron Fries wrote PokeySound and TiaSound. Osman Celimli created BupBoop."
        )
        if includes("stella-license.txt") {
          Text(
            "**Atari 2600** · [Stella](https://github.com/stella-emu/stella) by Bradford W. Mott, Stephen Anthony and contributors. Stella supplies the Standard, Z26 and Josho palettes."
          )
        }
        if includes("atari800-license.txt") {
          Text(
            "**Atari computers** · [Atari800](https://github.com/libretro/libretro-atari800) and its contributors. AltirraOS and Altirra BASIC by Avery Lee."
          )
        }
        if includes("a5200-license.txt") {
          Text(
            "**Atari 5200** · [a5200](https://github.com/libretro/a5200) and the Atari800 team. Avery Lee created the Altirra 5200 replacement operating system."
          )
        }
        if includes("fceumm-license.txt") {
          Text(
            "**NES** · [FCEUmm](https://github.com/libretro/libretro-fceumm) and the FCE Ultra contributors. Shay Green wrote the NTSC filter. FBX created NTSC Hardware and nakedarthur created Wavebeam."
          )
        }
        Text(
          "**Core integration** · The RetroArch team and [libretro](https://github.com/libretro/libretro-common) contributors. [zlib](https://zlib.net/) handles compressed cartridge data."
        )
        Divider()
        Text("Graphics and Artwork").font(.headline)
        Text(
          "**Console and controller illustrations** · AI-generated for maskeda media. These are interpretive renders, not product photographs or a hardware compatibility list. The manufacturers do not sponsor this app."
        )
        Text(
          "**App icon** · Original artwork by maskeda media. The interface uses Apple’s SF Symbols."
        )
        Text(
          "**Atari box art** · Thanks to the collectors and contributors at [Arcade Artwork](https://www.arcadeartwork.org/about.php) and [Libretro Thumbnails](https://github.com/libretro-thumbnails)."
        )
        if includes("fceumm-license.txt") {
          Text(
            "**NES box art** · Jolu42 and domino089 compiled the [NES Classic USA collection](https://www.reddit.com/r/emulation/comments/t6lgvq/nes_classic_complete_accurate_usa_box_art_742/) supported by the local cover importer."
          )
        }
        Text(
          "Cover collections are optional and distributed separately. Game previews come from your cartridges. Game graphics and covers belong to their respective rights holders."
        )
        .foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
        .textSelection(.enabled)
    }
  }

  @ViewBuilder private var notices: some View {
    Picker("Document", selection: $selection) {
      ForEach(files) { file in Text(file.title).tag(file.id) }
    }
    if let file = files.first(where: { $0.id == selection }) ?? files.first {
      ScrollView {
        Text(
          verbatim: (try? String(contentsOf: file.url, encoding: .utf8))
            ?? "Unable to read this document. Use Show Files in Finder to locate it."
        )
        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
      }.id(file.id)
    }
  }
}
