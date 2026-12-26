import AppKit
import EmulatorCore
import GameController
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Retro7800ViewController: NSViewController, RuntimeInputResponder {
  weak var gameTools: NSView?
  private var initialURL: URL?
  private var showsLibrary = true
  private var tv = false
  private var tvRow = 0
  private var didStart = false
  private let television = NSHostingView(rootView: AnyView(EmptyView()))
  private weak var desktop: NSView?
  private func refreshTV() {
    let start = max(0, min(tvRow - 2, availableROMs.count - 5))
    let rows = availableROMs.dropFirst(start).prefix(5)
    let titles = rows.map { Catalog.shared.title($0) }
    let editions = rows.map {
      [$0.shelfRegion, $0.variant].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    let favorite =
      availableROMs.indices.contains(tvRow)
      && LibraryActivity.shared.favorite(availableROMs[tvRow].path)
    television.rootView = AnyView(
      TVShelf(
        system: Preferences.shared.console, titles: titles, editions: editions, first: start,
        index: tvRow,
        count: availableROMs.count, favorite: favorite
      ) { [weak self] in self?.tvAction($0) })
  }
  @objc private func toggleTV() {
    tv.toggle()
    if tv {
      unassigned = false
      search.stringValue = ""
      libraryFilter.selectedSegment = 0
      tvRow = max(0, table.selectedRow)
    }
    filterLibrary()
    updatePresentation()
  }
  private func tvAction(_ action: Int) {
    guard showsLibrary else { return }
    if action == 5 {
      toggleTV()
      return
    }
    if abs(action) == 4 {
      let systems = ConsoleSystem.allCases
      let index = systems.firstIndex(of: Preferences.shared.console) ?? 0
      tvRow = 0
      selectConsole(systems[(index + systems.count + action.signum()) % systems.count])
      return
    }
    guard tv, !availableROMs.isEmpty else { return }
    if action >= 100 { tvRow = min(availableROMs.count - 1, action - 100) }
    if action == 2 || action >= 100 {
      loadROM(at: URL(fileURLWithPath: availableROMs[tvRow].path))
      return
    }
    if action == 3 {
      LibraryActivity.shared.toggle(availableROMs[tvRow].path)
    } else {
      tvRow = min(
        availableROMs.count - 1, max(0, tvRow + (abs(action) == 6 ? 5 * action.signum() : action)))
    }
    refreshTV()
  }
  private var paused = false { didSet { pauseBar.isHidden = !paused } }
  private let pauseBar = NSVisualEffectView()
  private var libraryTimer: Timer?
  private var lastPadAction = 0
  private var nextPadAction = 0.0
  private var checkpointAt = 60.0
  private var checkpointPending = false
  private(set) var fastForward = false
  private var rewindHeld = false
  private var nextRewind = 0.0
  private var ticks: UInt64 = 0
  private var lastInput: TimeInterval?
  private var pendingInput: TimeInterval?
  private var lateFrames = 0
  private var lastPads: [String] = []
  private var history = RewindBuffer()
  private var lastPlayTick: TimeInterval?
  private var activeSeconds = 0.0
  private let consoles = NSHostingView(rootView: AnyView(EmptyView()))
  private var groups: [ConsoleSystem?: [Retro7800Paths.ROMItem]] = [:]
  private var displayedCounts: [ConsoleSystem?: Int] = [:]
  private var displayedConsole: ConsoleSystem?
  private func regroup() {
    groups = Dictionary(grouping: allROMs, by: { $0.console })
  }
  private var unassigned = false
  private let libraryFilter = NSSegmentedControl(
    labels: ["All", "Favorites", "Recent"], trackingMode: .selectOne, target: nil, action: nil)
  private let mode = NSSegmentedControl(
    labels: ["List", "Grid"], trackingMode: .selectOne, target: nil, action: nil)
  private let scroll = NSScrollView()
  private let shelf = NSHostingView(rootView: AnyView(EmptyView()))
  private let favoriteButton = NSButton(title: "Favorite", target: nil, action: nil)
  private var sawPicture = false
  private let warningLabel = NSTextField(
    labelWithString:
      "No picture yet. Press Esc to choose another cartridge or dump.")
  private var nextFrame = 0.0
  private var interval = 1.0 / 60
  private let renderer: MetalFrameRenderer
  private let audioOutput: AudioOutput
  private let library = NSView()
  private let statusLabel = NSTextField(labelWithString: "")
  private let search = NSSearchField()
  private let table = NSTableView()
  private let play = NSButton(title: "Play", target: nil, action: nil)
  private let displayView: NSView
  private var allROMs: [Retro7800Paths.ROMItem] = []
  private var timer: Timer?
  private var held = Set<Int>()
  private var resetFrames = 0
  private var nativeFPS = 60.0
  private var region = -1
  private var currentURL: URL?
  private var lastStats = 0.0
  private var lastLog = 0.0
  private var counted = 0
  private let recordingBadge = NSTextField(labelWithString: " ● REC ")
  private let stats = NSTextField(labelWithString: "")
  private let toast = NSTextField(labelWithString: "")
  private var toastUntil = 0.0
  private var options: Options { Preferences.shared.options }
  var isPlaying: Bool { !showsLibrary }
  var isPaused: Bool { isPlaying && paused }
  private var availableROMs: [Retro7800Paths.ROMItem] = []
  init(romURL: URL?) {
    initialURL = romURL
    renderer = MetalFrameRenderer()
    displayView = renderer.makeView()
    audioOutput = AudioOutput()
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    let surface = DropSurface()
    surface.registerForDraggedTypes([.fileURL])
    surface.open = { [weak self] url in self?.loadROM(at: url) }
    view = surface
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.black.cgColor

    for child in [displayView, library] {
      child.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(child)
      NSLayoutConstraint.activate([
        child.topAnchor.constraint(equalTo: view.topAnchor),
        child.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        child.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        child.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      ])
    }
    warningLabel.translatesAutoresizingMaskIntoConstraints = false
    warningLabel.textColor = .white
    warningLabel.maximumNumberOfLines = 0
    warningLabel.lineBreakMode = .byWordWrapping
    warningLabel.alignment = .center
    warningLabel.isHidden = true
    view.addSubview(warningLabel)
    NSLayoutConstraint.activate([
      warningLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
      warningLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      warningLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
    for label in [stats, toast, recordingBadge] {
      label.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
      label.textColor = .white
      label.backgroundColor = .black.withAlphaComponent(0.78)
      label.drawsBackground = true
      label.isHidden = true
      label.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(label)
    }
    stats.maximumNumberOfLines = 2
    stats.lineBreakMode = .byClipping
    recordingBadge.textColor = .systemRed
    NSLayoutConstraint.activate([
      recordingBadge.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
      recordingBadge.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
      stats.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
      stats.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      toast.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
      toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
    ])
    configurePauseBar()
    library.wantsLayer = true
    library.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    let title = NSTextField(labelWithString: "RetroVCS Emulator")
    title.font = .systemFont(ofSize: 26, weight: .bold)
    let icon = NSImageView(image: NSApp.applicationIconImage)
    icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
    icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
    let header = NSStackView(views: [
      icon, title, NSView(),
      NSButton(title: "Settings...", target: self, action: #selector(openSettings)),
      NSButton(title: "Choose Folder...", target: self, action: #selector(chooseROMDirectory(_:))),
      NSButton(title: "Open ROM...", target: self, action: #selector(openDocument(_:))),
    ])
    if ComputerLaunch.library != nil {
      let computers = NSButton(
        title: "Atari 8-bit", target: NSApp.delegate,
        action: #selector(ApplicationDelegate.showComputers))
      computers.toolTip = "Atari 400, 800, XL, XE and XEGS (⌘8)"
      header.insertArrangedSubview(computers, at: 3)
      title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      title.lineBreakMode = .byTruncatingTail
    }
    consoles.sizingOptions = []
    let cardHeight = consoles.heightAnchor.constraint(
      equalTo: library.heightAnchor, multiplier: 0.17)
    cardHeight.priority = .defaultHigh
    NSLayoutConstraint.activate([
      consoles.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
      consoles.heightAnchor.constraint(lessThanOrEqualToConstant: 138),
    ])
    search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    Preferences.shared.consoleChanged = { [weak self] in
      self?.unassigned = false
      self?.search.stringValue = ""
      self?.filterLibrary()
    }
    search.placeholderString = "Search games, regions or folders"
    search.setAccessibilityLabel("Search games, regions or folders")
    table.setAccessibilityLabel("Game library")
    mode.setAccessibilityLabel("Library view")
    libraryFilter.setAccessibilityLabel("Filter library")
    search.delegate = self
    search.sendsSearchStringImmediately = false
    search.sendsWholeSearchString = true
    search.target = self
    search.action = #selector(submitSearch(_:))
    libraryFilter.selectedSegment = 0
    libraryFilter.target = self
    libraryFilter.action = #selector(filterChanged)
    favoriteButton.target = self
    favoriteButton.action = #selector(toggleFavorite)
    mode.selectedSegment =
      (UserDefaults.standard.object(forKey: "library.grid") as? Bool ?? true) ? 1 : 0
    mode.target = self
    mode.action = #selector(switchLibrary)
    let toolbar = NSStackView(views: [
      libraryFilter, mode, NSButton(title: "TV", target: self, action: #selector(toggleTV)), search,
      favoriteButton,
    ])
    shelf.sizingOptions = []
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    scroll.documentView = table
    table.usesAlternatingRowBackgroundColors = true
    table.rowHeight = 26
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    for (name, width) in [
      ("Title", 320.0), ("Edition", 185.0), ("Folder", 105.0), ("Played", 70.0),
    ] {
      let column = NSTableColumn(identifier: .init(name))
      column.title = name
      column.minWidth = name == "Title" ? 190 : 55
      column.width = width
      table.addTableColumn(column)
    }
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.doubleAction = #selector(loadSelectedROM(_:))
    play.target = self
    play.action = #selector(loadSelectedROM(_:))
    play.keyEquivalent = "\r"
    play.widthAnchor.constraint(equalToConstant: 90).isActive = true
    statusLabel.lineBreakMode = .byTruncatingMiddle
    statusLabel.textColor = .secondaryLabelColor
    statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let footer = NSStackView(views: [
      statusLabel, NSView(),
      NSButton(
        title: "Credits", target: NSApp.delegate, action: #selector(ApplicationDelegate.showCredits)
      ),
      NSButton(title: "Refresh", target: self, action: #selector(refreshROMDirectorySelection(_:))),
      play,
    ])
    let hint = NSTextField(
      wrappingLabelWithString:
        "Open a game to play. Esc returns to the library. Drop a cartridge here to load it."
    )
    hint.font = .systemFont(ofSize: 12)
    hint.textColor = .secondaryLabelColor
    let results = NSView()
    for child in [scroll as NSView, shelf] {
      child.translatesAutoresizingMaskIntoConstraints = false
      results.addSubview(child)
      NSLayoutConstraint.activate([
        child.topAnchor.constraint(equalTo: results.topAnchor),
        child.bottomAnchor.constraint(equalTo: results.bottomAnchor),
        child.leadingAnchor.constraint(equalTo: results.leadingAnchor),
        child.trailingAnchor.constraint(equalTo: results.trailingAnchor),
      ])
    }
    let stack = NSStackView(views: [
      header, consoles, toolbar, results, footer, hint,
    ])
    stack.orientation = .vertical
    stack.alignment = .width
    stack.spacing = 9
    stack.translatesAutoresizingMaskIntoConstraints = false
    library.addSubview(stack)
    desktop = stack
    television.sizingOptions = []
    television.translatesAutoresizingMaskIntoConstraints = false
    library.addSubview(television)
    NSLayoutConstraint.activate([
      television.leadingAnchor.constraint(equalTo: library.leadingAnchor),
      television.trailingAnchor.constraint(equalTo: library.trailingAnchor),
      television.topAnchor.constraint(equalTo: library.topAnchor),
      television.bottomAnchor.constraint(equalTo: library.bottomAnchor),
    ])
    cardHeight.isActive = true
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: library.topAnchor, constant: 18),
      stack.leadingAnchor.constraint(equalTo: library.leadingAnchor, constant: 22),
      stack.trailingAnchor.constraint(equalTo: library.trailingAnchor, constant: -22),
      stack.bottomAnchor.constraint(equalTo: library.bottomAnchor, constant: -20),
    ])
    showResults()
    refreshLibraryStatus()
    updatePresentation()
  }

  private func configurePauseBar() {
    pauseBar.material = .hudWindow
    pauseBar.blendingMode = .withinWindow
    pauseBar.state = .active
    pauseBar.wantsLayer = true
    pauseBar.layer?.cornerRadius = 12
    pauseBar.isHidden = true
    pauseBar.translatesAutoresizingMaskIntoConstraints = false
    let buttons = ["Resume", "Save", "Load", "Settings", "Library"].enumerated().map { idx, title in
      let b = NSButton(title: title, target: self, action: #selector(pauseAction(_:)))
      b.tag = idx
      return b
    }
    let stack = NSStackView(views: buttons)
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(pauseBar)
    pauseBar.addSubview(stack)
    NSLayoutConstraint.activate([
      pauseBar.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -48),
      pauseBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      stack.leadingAnchor.constraint(equalTo: pauseBar.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: pauseBar.trailingAnchor, constant: -14),
      stack.topAnchor.constraint(equalTo: pauseBar.topAnchor, constant: 10),
      stack.bottomAnchor.constraint(equalTo: pauseBar.bottomAnchor, constant: -10),
    ])
  }
  @objc private func pauseAction(_ button: NSButton) {
    switch button.tag {
    case 0: togglePause()
    case 1: save()
    case 2: loadState()
    case 3: openSettings()
    default: unloadDocument(nil)
    }
  }
  @objc private func navigateLibrary() {
    guard !USBJoysticks.shared.enabled, showsLibrary || tv, view.window?.isKeyWindow == true,
      view.window?.attachedSheet == nil,
      let pad = GCController.controllers().compactMap({ $0.extendedGamepad }).first
    else { return }
    if !showsLibrary {
      if pad.leftShoulder.isPressed && pad.rightShoulder.isPressed && pad.buttonB.isPressed {
        lastPadAction = 5
        unloadDocument(nil)
      }
      return
    }
    var action = 0
    if tv && pad.dpad.left.isPressed { action = -6 }
    if tv && pad.dpad.right.isPressed { action = 6 }
    if tv && pad.buttonB.isPressed || !tv && pad.buttonMenu.isPressed { action = 5 }
    if pad.dpad.up.isPressed || pad.leftThumbstick.yAxis.value > 0.65 { action = -1 }
    if pad.dpad.down.isPressed || pad.leftThumbstick.yAxis.value < -0.65 { action = 1 }
    if pad.leftShoulder.isPressed { action = -4 }
    if pad.rightShoulder.isPressed { action = 4 }
    if pad.buttonA.isPressed { action = 2 }
    if pad.buttonY.isPressed { action = 3 }
    let now = ProcessInfo.processInfo.systemUptime
    guard action != lastPadAction || (abs(action) == 1 && now >= nextPadAction) else { return }
    nextPadAction = now + (action == lastPadAction ? 0.12 : 0.42)
    lastPadAction = action
    if action != 0 && (tv || abs(action) == 4 || action == 5) {
      tvAction(action)
      return
    }
    guard action != 0, !availableROMs.isEmpty else { return }
    if mode.selectedSegment == 1 {
      mode.selectedSegment = 0
      showResults()
      view.window?.makeFirstResponder(table)
      return
    }
    if action == 2 {
      loadSelectedROM(nil)
      return
    }
    if action == 3 {
      toggleFavorite()
      return
    }
    let row = min(availableROMs.count - 1, max(0, table.selectedRow + action))
    table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    table.scrollRowToVisible(row)
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    if libraryTimer == nil {
      libraryTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) {
        [weak self] timer in
        guard let self else {
          timer.invalidate()
          return
        }
        MainActor.assumeIsolated { self.navigateLibrary() }
      }
    }
    view.window?.makeFirstResponder(mode.selectedSegment == 1 ? search : table)
    if !didStart {
      didStart = true
      let system = Preferences.shared.console
      if UserDefaults.standard.bool(forKey: "startup.tv." + system.rawValue) { toggleTV() }
      PowerSwitch.start(view, system: system, options: options)
    }
    if let url = initialURL {
      initialURL = nil
      loadROM(at: url)
    }
  }

  @objc private func openSettings() {
    (NSApp.delegate as? ApplicationDelegate)?.showSettings()
  }

  @objc
  func openDocument(_ sender: Any?) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [
      .zip,
      UTType(filenameExtension: "a26"),
      UTType(filenameExtension: "a52"),
      UTType(filenameExtension: "a78"),
      UTType(filenameExtension: "nes"),
      UTType(filenameExtension: "bin"),
      UTType(filenameExtension: "rom"),
      .data,
    ].compactMap { $0 }
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.directoryURL = Retro7800Paths.defaultOpenDirectoryURL()

    guard panel.runModal() == .OK, let url = panel.url else {
      Retro7800Log.info("Open ROM canceled")
      return
    }

    loadROM(at: url)
  }

  @objc private func submitSearch(_ sender: NSSearchField) {
    if sender.stringValue.isEmpty || mode.selectedSegment == 1 {
      filterLibrary()
    } else if let event = NSApp.currentEvent, event.type == .keyDown,
      event.keyCode == 36 || event.keyCode == 76
    {
      loadSelectedROM(sender)
    }
  }

  @objc
  func loadSelectedROM(_ sender: Any?) {
    guard let rom = selectedROMItem() else {
      statusLabel.stringValue = "No ROM selected"
      return
    }

    loadROM(at: URL(fileURLWithPath: rom.path))
  }

  @objc
  func refreshROMDirectorySelection(_ sender: Any?) {
    refreshLibraryStatus()
  }

  func reloadImage() {
    guard let url = currentURL, !isRecording, !filming else { return }
    loadROM(at: url, coldBoot: true)
  }
  func loadROM(at url: URL, continueSave: Bool = false, coldBoot: Bool = false) {
    let image: Data
    let selected: ConsoleSystem
    let preference = "console." + url.path
    do {
      let (data, detected) = try CartridgeFile.cartridge(url)
      image = data
      if let known = detected
        ?? ConsoleSystem(rawValue: UserDefaults.standard.string(forKey: preference) ?? "")
      {
        selected = known
      } else {
        let alert = NSAlert()
        alert.messageText = "Which console plays " + url.lastPathComponent + "?"
        alert.informativeText =
          "This Mac will remember your choice. Move the file into a numbered ROMs folder to override it."
        let systems: [ConsoleSystem] = [.proSystem, .vcs, .superSystem]
        for system in systems { alert.addButton(withTitle: "Atari " + system.rawValue) }
        alert.addButton(withTitle: "Cancel")
        let index =
          alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard systems.indices.contains(index) else { return }
        selected = systems[index]
      }
      try selected.validate(data)
    } catch {
      NSAlert(error: error).runModal()
      return
    }
    finishSession()
    unassigned = false
    Preferences.shared.select(selected)
    Preferences.shared.activate(url)
    do {
      region = selected == .proSystem ? options.region : -1
      try Playback.open(
        image, system: selected, region: region, bios: options.bios,
        paddles: options.paddles == true, picture: options.consolePicture, mix: options.consoleMix)
      Playback.monochrome = selected == .vcs && options.monochrome == true
      UserDefaults.standard.set(selected.rawValue, forKey: preference)
      if groups[nil]?.contains(where: { $0.path == url.path }) == true { regroup() }
      Playback.setPalette(options.palette)
      Playback.setLevels(options.audioEffects?.studio)
      if Playback.battery() != nil && FileManager.default.fileExists(atPath: batteryURL.path) {
        do { try Playback.restoreBattery(readSave(batteryURL)) } catch {
          Playback.close()
          throw error
        }
      }
      currentURL = url
      resetFrames = 0
      timer?.invalidate()
      Playback.keypad = -1
      held.removeAll()
      paused = false
      sawPicture = false
      lastInput = nil
      pendingInput = nil
      lateFrames = 0
      ticks = 0
      checkpointAt = 60
      lastPadAction = 2
      warningLabel.stringValue =
        Playback.notice?.message
        ?? "No picture yet. Press Esc to choose another cartridge or dump."
      var resumeError: String?
      if !coldBoot && (continueSave || options.resume) && hasSave(automatic: true) {
        do { try restore(automatic: true) } catch { resumeError = error.localizedDescription }
      }
      let first = try Playback.advance(leftB: options.leftB, rightB: options.rightB)
      nativeFPS = first.fps
      Preferences.shared.remember(url)
      showsLibrary = false
      Retro7800Paths.rememberLoadedROM(at: url)
      updatePresentation()
      view.window?.title = "RetroVCS Emulator - \(url.deletingPathExtension().lastPathComponent)"
      renderer.display(frame: first.video)
      MediaHistory.shared.add(first, extended: Preferences.shared.rewindEnabled)
      record(first.video)
      audioOutput.recordingFailed = { [weak self] error in
        self?.updateTitle()
        self?.notify("Recording stopped. " + error.localizedDescription)
      }
      audioOutput.start(rate: first.sampleRate)
      applySettings()
      audioOutput.enqueue(first)
      if let resumeError { notify(resumeError) }
      nextFrame = ProcessInfo.processInfo.systemUptime + interval
      let timer = Timer(
        timeInterval: 1.0 / 120, target: self,
        selector: #selector(tick), userInfo: nil, repeats: true)
      self.timer = timer
      RunLoop.main.add(timer, forMode: .common)
      Retro7800Log.info("Loaded \(url.lastPathComponent) at \(first.fps) fps")
      focusGameplayWindow()
    } catch {
      unloadDocument(nil)
      Preferences.shared.activate(nil)
      statusLabel.stringValue = error.localizedDescription
      Retro7800Log.error(error.localizedDescription)
    }
  }

  private func readControls(_ port: Int, pads: [GCExtendedGamepad]) -> RuntimeInputState {
    var controls = options.keyboard.input(held: held, port: port, reset: resetFrames > 0)
    let index = options.swapPads ? 1 - port : port
    var profile = PadProfile.settings(options, port)
    let usb = USBJoysticks.shared
    if !usb.enabled, pads.indices.contains(index), !Preferences.shared.customGame,
      let device = ModelBindings.shared.profile(pads[index])
    {
      profile = device
    }
    Playback.stick(port, x: 0, y: 0, deadZone: 0)
    let zone = Float(profile.deadZone ?? options.deadZone)
    let analog =
      Playback.system == .superSystem || (Playback.system == .vcs && options.paddles == true)
    if usb.enabled {
      if var stick = usb.ports[index]?.state {
        if let trim = profile.trim { stick.calibrate(trim) }
        if analog { Playback.stick(port, x: stick.x, y: stick.y, deadZone: zone) }
        stick.apply(
          to: &controls, analog: analog, zone: zone, first: profile.usbFirst ?? 1,
          second: profile.usbSecond ?? 2, start: profile.usbStart ?? 0,
          select: profile.usbSelect ?? 0)
      }
    } else if pads.indices.contains(index) {
      let pad = pads[index]
      if port == 0, Playback.system == .superSystem, profile.keypadLayer == true,
        pad.leftTrigger.isPressed
      {
        let direction = pad.rightThumbstick.xAxis.value
        let buttons = [
          pad.dpad.up, pad.dpad.right, pad.dpad.down, pad.dpad.left, pad.buttonA, pad.buttonB,
          pad.buttonX, pad.buttonY, pad.leftShoulder, pad.rightShoulder,
        ]
        Playback.keypad = KeypadLayer.key(
          buttons.map { $0.isPressed } + [direction < -0.65, direction > 0.65])
        return controls
      }
      let (x, y) = (profile.trim ?? StickTrim()).adjusted(
        pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value)
      if analog {
        Playback.stick(
          port, x: x, y: y, deadZone: zone
        )
      }
      controls.left =
        controls.left || pad.dpad.left.isPressed
        || !analog && x < -zone
      controls.right =
        controls.right || pad.dpad.right.isPressed
        || !analog && x > zone
      controls.up =
        controls.up || pad.dpad.up.isPressed || !analog && y > zone
      controls.down =
        controls.down || pad.dpad.down.isPressed
        || !analog && y < -zone
      controls.button1 = controls.button1 || profile.button(pad, profile.fire1)
      controls.button2 = controls.button2 || profile.button(pad, profile.fire2)
      controls.start1 = controls.start1 || pad.buttonMenu.isPressed
      controls.start2 = controls.start2 || pad.buttonOptions?.isPressed == true
    }
    if profile.turbo > 0 {
      let phase = (ticks &* UInt64(min(25, profile.turbo))) % UInt64(nativeFPS)
      if phase * 2 >= UInt64(nativeFPS) { controls.button1 = false }
    }
    return controls
  }

  @objc private func tick() {
    let now = ProcessInfo.processInfo.systemUptime
    if now > toastUntil { toast.isHidden = true }
    if rewindHeld && view.window?.isKeyWindow == true {
      if now >= nextRewind {
        rewind(seconds: 1)
        nextRewind = now + 0.14
      }
      lastPlayTick = nil
      nextFrame = now + interval
      return
    }
    guard !paused, view.window?.isKeyWindow == true else {
      rewindHeld = false
      Playback.keypad = -1
      held.removeAll()
      if lastPlayTick != nil { audioOutput.flush() }
      lastPlayTick = nil
      pendingInput = nil
      nextFrame = now
      lastStats = now
      counted = 0
      return
    }
    if let previous = lastPlayTick, now - previous < 0.5 {
      activeSeconds += max(0, now - previous)
    }
    lastPlayTick = now
    if options.recovery == true && activeSeconds >= checkpointAt && !checkpointPending {
      checkpointAt = activeSeconds + 60
      writeRecovery()
    }
    // Bound catch-up work after a resize, sleep or long event.
    let catchUp = max(2, Int(ceil(0.02 / interval)))
    if now - nextFrame > Double(catchUp) * interval { lateFrames += 1 }
    nextFrame = max(nextFrame, now - Double(catchUp) * interval)
    do {
      while now >= nextFrame {
        let controllers = GCController.controllers()
        let pads = controllers.compactMap { $0.extendedGamepad }
        let names =
          USBJoysticks.shared.enabled
          ? USBJoysticks.shared.ports.compactMap { $0?.name }
          : controllers.map { $0.vendorName ?? "Gamepad" }
        if names != lastPads {
          notify(
            names.count < lastPads.count
              ? "Controller disconnected" : "Connected: " + names.joined(separator: ", "))
          lastPads = names
        }
        ticks &+= 1
        let keyboardKey = Playback.keypad
        defer { Playback.keypad = keyboardKey }
        let first = readControls(0, pads: pads)
        let second = readControls(1, pads: pads)
        let frame = try Playback.advance(
          first, second: second,
          leftB: options.leftB, rightB: options.rightB)
        resetFrames = max(0, resetFrames - 1)
        if !fastForward && options.speed == 1 {
          MediaHistory.shared.add(frame, extended: Preferences.shared.rewindEnabled)
        } else {
          MediaHistory.shared.latest = frame.video
        }
        record(frame.video)
        counted += 1
        if now - lastStats >= 1 {
          let rate = Double(counted) / (now - lastStats)
          let latency =
            lastInput.map { String(format: "  |  Key to submit %.1f ms", $0 * 1000) } ?? ""
          let text =
            String(
              format: " %.1f fps  |  Frame %llu  |  Stalls %d", rate, frame.video.frameNumber,
              lateFrames) + latency
            + String(format: "  |  Output %.0f ms ", audioOutput.outputDelay * 1000)
          lateFrames = 0
          let mix = audioOutput.takeLevels()
          stats.stringValue = text + "\n " + mix
          stats.isHidden = !options.counter
          if options.debug && now - lastLog >= 5 {
            Retro7800Log.info(text + " | " + mix)
            lastLog = now
          }
          lastStats = now
          counted = 0
        }
        if !sawPicture {
          let pixels = frame.video.pixels
          sawPicture = pixels.withUnsafeBytes { bytes in
            bytes.bindMemory(to: UInt32.self).contains { $0 != 0xff00_0000 }
          }
          warningLabel.isHidden = sawPicture || frame.video.frameNumber < 360
        }
        if !fastForward { audioOutput.enqueue(frame) }
        nextFrame += interval
        if nextFrame > now {
          let prediction =
            Playback.system == .proSystem && options.runAhead == true && !fastForward
              && options.speed == 1 && !filming
              && !isRecording
            ? try Playback.predict(
              first, second: second, leftB: options.leftB, rightB: options.rightB) : nil
          renderer.display(frame: prediction ?? frame.video)
          if let start = pendingInput {
            lastInput = max(0, ProcessInfo.processInfo.systemUptime - start)
            pendingInput = nil
          }
        }
      }
    } catch {
      unloadDocument(nil)
      Preferences.shared.activate(nil)
      statusLabel.stringValue = error.localizedDescription
    }
  }

  func resetPlayTime() {
    activeSeconds = 0
    lastPlayTick = nil
  }

  var sessionEnding: (() -> Void)?

  private var batteryURL: URL {
    Retro7800Paths.savedDirectories().save.appendingPathComponent(Playback.gameID + ".srm")
  }

  func finishSession() {
    guard let currentURL else { return }
    sessionEnding?()
    if sawPicture, let frame = renderer.displayedFrame, let png = try? frame.png() {
      try? Catalog.shared.save(png, path: currentURL.path, custom: false)
    }
    MediaHistory.shared.clear()
    rewindHeld = false
    LibraryActivity.shared.add(activeSeconds, path: currentURL.path)
    resetPlayTime()
    history = RewindBuffer()
    if let data = Playback.battery() {
      do {
        try FileManager.default.createDirectory(
          at: batteryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: batteryURL, options: .atomic)
      } catch { NSAlert(error: error).runModal() }
    }
    if options.autoSave { save(automatic: true) }
    paused = false
    fastForward = false
    self.currentURL = nil
    timer?.invalidate()
    timer = nil
    audioOutput.stop()
    recordingBadge.isHidden = true
    Playback.close()
    Preferences.shared.activate(nil)
    stats.isHidden = true
    toast.isHidden = true
    showsLibrary = true
  }

  @objc func unloadDocument(_ sender: Any?) {
    finishSession()
    view.window?.title = "RetroVCS Emulator"
    held.removeAll()
    statusLabel.stringValue = ""
    filterLibrary()
    updatePresentation()
  }

  @objc
  func chooseROMDirectory(_ sender: Any?) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = Retro7800Paths.savedDirectories().roms

    guard panel.runModal() == .OK, let url = panel.url else {
      Retro7800Log.info("Choose ROM Folder canceled")
      return
    }

    Retro7800Paths.rememberROMDirectory(at: url)
    Retro7800Log.info("ROM folder set: \(url.path)")
    refreshLibraryStatus()
    focusGameplayWindow()
  }

  @objc
  func revealROMDirectory(_ sender: Any?) {
    Retro7800Log.info("Reveal ROM folder: \(Retro7800Paths.savedDirectories().roms.path)")
    NSWorkspace.shared.open(Retro7800Paths.savedDirectories().roms)
  }

  func handleKeyDown(_ event: NSEvent) -> Bool {
    if showsLibrary && tv {
      let actions: [UInt16: Int] = [
        125: 1, 126: -1, 123: -6, 124: 6, 36: 2, 76: 2, 49: 2, 3: 3, 53: 5, 33: -4, 30: 4,
      ]
      guard let action = actions[event.keyCode] else { return false }
      if !event.isARepeat || abs(action) == 1 || abs(action) == 6 { tvAction(action) }
      return true
    }
    if showsLibrary, let editor = search.currentEditor(), view.window?.firstResponder === editor,
      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    {
      if event.keyCode == 125, mode.selectedSegment == 0, table.numberOfRows > 0 {
        view.window?.makeFirstResponder(table)
        if table.selectedRow < 0 {
          table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        return true
      }
      if event.keyCode == 53 {
        search.stringValue = ""
        filterLibrary()
        if mode.selectedSegment == 0 { view.window?.makeFirstResponder(table) }
        return true
      }
    }
    if event.keyCode == 53, !showsLibrary {
      Retro7800Log.info("KeyDown Escape -> return to loader")
      unloadDocument(event)
      return true
    }
    return updateInput(for: event, isPressed: true)
  }

  func handleKeyUp(_ event: NSEvent) -> Bool {
    if event.keyCode == 53 {
      return true
    }
    return updateInput(for: event, isPressed: false)
  }

  private func updateInput(for event: NSEvent, isPressed: Bool) -> Bool {
    guard !showsLibrary else { return false }
    if event.keyCode == 51, Playback.system == .proSystem, Preferences.shared.rewindEnabled {
      if !event.isARepeat {
        rewindHeld = isPressed
        nextRewind = 0
      }
      return true
    }
    let code = Int(event.keyCode)
    if Playback.system == .superSystem,
      let key = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 27, 24].firstIndex(of: code),
      options.keyboard.action(code) == nil
    {
      if isPressed { Playback.keypad = key } else if Playback.keypad == key { Playback.keypad = -1 }
      return true
    }
    guard let action = options.keyboard.action(code) else { return false }
    if action == 14 {
      if isPressed && !event.isARepeat { togglePause() }
    } else if isPressed {
      if !event.isARepeat { pendingInput = event.timestamp }
      held.insert(code)
    } else {
      held.remove(code)
    }
    return true
  }

  func applySettings() {
    if !Preferences.shared.rewindEnabled { history = RewindBuffer() }
    held.removeAll()
    var effective = options
    if fastForward { effective.speed = 2 }
    interval = 1 / (nativeFPS * effective.speed)
    lastStats = ProcessInfo.processInfo.systemUptime
    counted = 0
    if !options.counter { stats.isHidden = true }
    renderer.configure(options)
    Playback.monochrome = Playback.system == .vcs && effective.monochrome == true
    if isPlaying {
      Playback.configureMedia(effective.consolePicture, effective.consoleMix)
      Playback.setPalette(effective.palette)
    }
    Playback.setLevels(effective.audioEffects?.studio)
    if isPlaying { audioOutput.restartIfNeeded() }
    audioOutput.configure(effective)
  }

  private func record(_ frame: VideoFrame) {
    guard Playback.system == .proSystem, Preferences.shared.rewindEnabled else { return }
    do {
      try history.capture(frame, fps: Int(nativeFPS.rounded())) { try Playback.snapshot() }
    } catch {
      history = RewindBuffer()
      Preferences.shared.rewindEnabled = false
      notify("Rewind unavailable for this game")
    }
  }

  var canRewind: Bool { Playback.system == .proSystem && history.count > 1 }

  func stepFrame() {
    guard isPlaying else { return }
    if !paused { togglePause() }
    do {
      let pads = GCController.controllers().compactMap { $0.extendedGamepad }
      let keyboardKey = Playback.keypad
      defer { Playback.keypad = keyboardKey }
      let frame = try Playback.advance(
        readControls(0, pads: pads), second: readControls(1, pads: pads),
        leftB: options.leftB, rightB: options.rightB)
      resetFrames = max(0, resetFrames - 1)
      ticks &+= 1
      renderer.display(frame: frame.video)
      MediaHistory.shared.latest = frame.video
      record(frame.video)
      notify("Frame \(frame.video.frameNumber)")
    } catch { notify(error.localizedDescription) }
  }

  func rewind(seconds: Int = 5) {
    guard let current = MediaHistory.shared.latest ?? renderer.displayedFrame, isPlaying else {
      return
    }
    do {
      guard
        let frame = try history.rewind(
          from: current.frameNumber, frames: UInt64(nativeFPS.rounded()) * UInt64(seconds),
          restore: { try Playback.restore($0) })
      else { return }
      Playback.keypad = -1
      held.removeAll()
      resetFrames = 0
      renderer.display(frame: frame)
      MediaHistory.shared.clear()
      MediaHistory.shared.latest = frame
      audioOutput.flush()
      nextFrame = ProcessInfo.processInfo.systemUptime + interval
      notify("Rewound to frame \(frame.frameNumber)")
    } catch { notify(error.localizedDescription) }
  }

  private var recoveryURL: URL {
    stateURL(automatic: true).deletingPathExtension().appendingPathExtension("recovery")
  }
  var canRecover: Bool {
    isPlaying && !checkpointPending && FileManager.default.fileExists(atPath: recoveryURL.path)
  }
  private func writeRecovery() {
    guard let bytes = try? Playback.snapshot() else { return }
    let url = recoveryURL
    checkpointPending = true
    Task { [weak self] in
      let success = await Task.detached(priority: .utility) {
        do {
          try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
          try bytes.write(to: url, options: .atomic)
          return true
        } catch { return false }
      }.value
      self?.checkpointPending = false
      if !success { self?.notify("Recovery checkpoint unavailable") }
    }
  }
  func recover() {
    guard canRecover else { return }
    do {
      try restoreBackup(recoveryURL)
      notify("Recovered checkpoint")
    } catch { NSAlert(error: error).runModal() }
  }

  func wakeAudio() {
    guard isPlaying else { return }
    held.removeAll()
    audioOutput.restartIfNeeded(force: true)
    nextFrame = ProcessInfo.processInfo.systemUptime
  }
  func checkPauseAction() throws {
    guard currentURL == nil, showsLibrary, !paused else { throw CocoaError(.coderInvalidValue) }
    currentURL = URL(fileURLWithPath: "/dev/null")
    showsLibrary = false
    defer {
      currentURL = nil
      showsLibrary = true
      paused = false
    }
    togglePause()
    let before = try Playback.snapshot()
    tick()
    guard isPaused, !pauseBar.isHidden, try Playback.snapshot() == before else {
      throw CocoaError(.coderInvalidValue)
    }
    togglePause()
    guard !isPaused, pauseBar.isHidden else { throw CocoaError(.coderInvalidValue) }
  }

  func togglePause() {
    guard currentURL != nil else { return }
    paused.toggle()
    if !paused { focusGameplayWindow() }
    if paused { audioOutput.flush() }
    updateTitle()
    notify(paused ? "Paused" : "Resumed")
  }

  func toggleFastForward() {
    guard isPlaying else { return }
    fastForward.toggle()
    applySettings()
    notify(fastForward ? "Fast forward (2×)" : "Restored playback speed")
  }

  var isRecording: Bool { audioOutput.recording != nil }
  var filming: Bool { audioOutput.movie != nil }
  func toggleMovie() {
    do {
      if filming {
        try audioOutput.stopMovie()
        updateTitle()
        notify("MP4 recording finished")
        return
      }
      guard let url = currentURL, let frame = renderer.displayedFrame, !fastForward,
        options.speed == 1
      else { return }
      let panel = NSSavePanel()
      panel.allowedContentTypes = [.mpeg4Movie]
      panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".mp4"
      guard panel.runModal() == .OK, let destination = panel.url, currentURL == url else { return }
      try audioOutput.startMovie(destination, frame: frame, fps: nativeFPS)
      updateTitle()
      notify("Recording video and game audio")
    } catch {
      updateTitle()
      NSAlert(error: error).runModal()
    }
  }

  private func updateTitle() {
    guard let currentURL else { return }
    recordingBadge.isHidden = !(isRecording || filming)
    recordingBadge.stringValue = filming ? " ● MP4 " : " ● WAV "
    view.window?.title =
      "RetroVCS Emulator - \(currentURL.deletingPathExtension().lastPathComponent)"
      + (paused ? " [Paused]" : "")
      + (isRecording || filming ? " [REC]" : "")
  }

  func toggleRecording() {
    guard let currentURL else { return }
    if let capture = audioOutput.recording {
      audioOutput.endRecording()
      updateTitle()
      notify("Saved " + capture.url.lastPathComponent)
      return
    }
    guard !fastForward, options.speed == 1 else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.wav]
    panel.nameFieldStringValue = currentURL.deletingPathExtension().lastPathComponent + ".wav"
    guard panel.runModal() == .OK, let url = panel.url, self.currentURL == currentURL else {
      return
    }
    do {
      try audioOutput.beginRecording(at: url)
      updateTitle()
      notify("Recording WAV. Use Game > Stop WAV Recording to finish.")
    } catch { NSAlert(error: error).runModal() }
  }

  func saveScreenshot(enhanced: Bool = false) {
    guard let url = currentURL, let frame = renderer.displayedFrame else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    let suffix = enhanced ? "-enhanced" : ""
    panel.nameFieldStringValue =
      "\(url.deletingPathExtension().lastPathComponent)-\(frame.frameNumber)\(suffix).png"
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    do {
      let picture = enhanced ? frame.enhanced(options.pictureEffects ?? PictureEffects()) : frame
      try picture.png().write(to: destination, options: .atomic)
      notify("Screenshot saved")
    } catch {
      notify(error.localizedDescription)
    }
  }

  func resetConsole() {
    if paused { togglePause() }
    audioOutput.flush()
    if Playback.system == .proSystem { resetFrames = 5 } else { Playback.resetModule() }
    notify("Reset")
  }

  private func notify(_ message: String) {
    toast.stringValue = "  \(message)  "
    toastUntil = ProcessInfo.processInfo.systemUptime + 2.5
    toast.isHidden = false
  }

  private func stateURL(automatic: Bool, number: Int? = nil) -> URL {
    let slot = automatic ? "auto" : "slot-\(number ?? options.slot)"
    return Retro7800Paths.savedDirectories().save
      .appendingPathComponent("\(Playback.gameID)-\(region)-\(slot).r78")
  }

  func slotURL(_ slot: Int) -> URL { stateURL(automatic: slot == 0, number: slot) }
  func readSave(_ url: URL) throws -> Data {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let data = try handle.read(upToCount: 1_048_577) ?? Data()
    guard !data.isEmpty, data.count <= 1_048_576 else { throw Playback.StateError.invalid }
    return data
  }
  func restoreBackup(_ url: URL) throws {
    try Playback.restore(readSave(url))
    history = RewindBuffer()
    MediaHistory.shared.clear()
    held.removeAll()
    resetFrames = 0
    audioOutput.flush()
    if paused { togglePause() }
    notify("Loaded previous version")
  }

  func preview(slot: Int) -> NSImage? {
    guard isPlaying else { return nil }
    let url = stateURL(automatic: slot == 0, number: slot)
    let preview = url.appendingPathExtension("png")
    guard
      let saved = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate,
      let details = try? preview.resourceValues(forKeys: [
        .contentModificationDateKey, .fileSizeKey,
      ]),
      let date = details.contentModificationDate, date >= saved,
      let size = details.fileSize, size < 1024 * 1024,
      let source = CGImageSourceCreateWithURL(preview as CFURL, nil),
      CGImageSourceGetType(source) as String? == UTType.png.identifier,
      let thumbnail = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 160,
        ] as CFDictionary)
    else { return nil }
    return NSImage(cgImage: thumbnail, size: NSSize(width: 80, height: 60))
  }

  func hasSave(automatic: Bool) -> Bool {
    currentURL != nil && FileManager.default.fileExists(atPath: stateURL(automatic: automatic).path)
  }

  func save(automatic: Bool = false) {
    guard currentURL != nil else { return }
    do {
      let url = stateURL(automatic: automatic)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let snapshot = try Playback.snapshot()
      if FileManager.default.fileExists(atPath: url.path) {
        let previous = try readSave(url)
        let legacy = url.appendingPathExtension("v1")
        if previous.starts(with: "R7800-v1-".utf8),
          !FileManager.default.fileExists(atPath: legacy.path)
        {
          try previous.write(to: legacy, options: .withoutOverwriting)
        }
        try previous.write(to: url.appendingPathExtension("bak"), options: .atomic)
      }
      try snapshot.write(to: url, options: .atomic)
      if let frame = MediaHistory.shared.latest ?? renderer.displayedFrame {
        do { try frame.png().write(to: url.appendingPathExtension("png"), options: .atomic) } catch
        { Retro7800Log.error("Preview unavailable: \(error.localizedDescription)") }
      }
      if automatic, let currentURL {
        UserDefaults.standard.set(url.lastPathComponent, forKey: "resume." + currentURL.path)
      }
      let message = automatic ? "Saved automatically" : "Saved slot \(options.slot)"
      Retro7800Log.info(message)
      notify(message)
    } catch {
      Retro7800Log.error(error.localizedDescription)
      NSAlert(error: error).runModal()
    }
  }

  private func restore(automatic: Bool) throws {
    try Playback.restore(readSave(stateURL(automatic: automatic)))
    history = RewindBuffer()
    MediaHistory.shared.clear()
    audioOutput.flush()
  }

  func loadState(automatic: Bool = false) {
    do {
      try restore(automatic: automatic)
      Playback.keypad = -1
      held.removeAll()
      resetFrames = 0
      if paused { togglePause() }
      let message = automatic ? "Loaded automatic save" : "Loaded slot \(options.slot)"
      Retro7800Log.info(message)
      notify(message)
    } catch { NSAlert(error: error).runModal() }
  }

  private func focusGameplayWindow() {
    view.window?.makeFirstResponder(view.window)
  }

  private var scan: Task<Void, Never>?

  private func refreshLibraryStatus() {
    LibraryWatch.shared.observe(Retro7800Paths.roots()) { [weak self] in
      self?.refreshLibraryStatus()
    }
    scan?.cancel()
    statusLabel.stringValue = "Looking for games…"
    scan = Task { [weak self] in
      let games = await Task.detached(priority: .userInitiated) {
        Retro7800Paths.availableROMs()
      }.value
      guard !Task.isCancelled, let self else { return }
      Catalog.shared.reloadArtwork()
      self.allROMs = games
      self.regroup()
      self.filterLibrary()
    }
  }

  func libraryCommand(_ tag: Int) {
    guard showsLibrary, let window = view.window else { return }
    if tag == 3 {
      toggleTV()
      return
    }
    if tv && tag < 3 { toggleTV() }
    if tag == 0 {
      window.makeFirstResponder(search)
      search.selectText(nil)
    } else if tag == 1 || tag == 2 {
      mode.selectedSegment = tag - 1
      switchLibrary()
      window.makeFirstResponder(tag == 1 ? table : search)
    } else if (10..<10 + ConsoleSystem.allCases.count).contains(tag) {
      selectConsole(ConsoleSystem.allCases[tag - 10])
    }
  }

  @objc private func switchLibrary() {
    UserDefaults.standard.set(mode.selectedSegment == 1, forKey: "library.grid")
    showResults()
  }

  func checkLibraryLayout() -> Bool {
    toggleTV()
    view.layoutSubtreeIfNeeded()
    let fits = !television.isHidden && television.frame.size == library.bounds.size
    toggleTV()
    guard fits else { return false }
    let original = mode.selectedSegment
    defer {
      mode.selectedSegment = original
      showResults()
    }
    for index in 0...1 {
      mode.selectedSegment = index
      showResults()
      view.layoutSubtreeIfNeeded()
      let results: NSView = index == 1 ? shelf : scroll
      if consoles.bounds.height < 76 || consoles.bounds.width < 550 || results.isHidden
        || results.bounds.height < 100 || results.bounds.width < 300
      {
        return false
      }
    }
    return true
  }

  private func showResults() {
    let grid = mode.selectedSegment == 1
    scroll.isHidden = grid
    play.isHidden = grid
    favoriteButton.isHidden = grid
    shelf.isHidden = !grid
    filterLibrary()
  }

  private func selectConsole(_ choice: ConsoleSystem?) {
    unassigned = choice == nil
    search.stringValue = ""
    if let choice, Preferences.shared.console != choice {
      Preferences.shared.select(choice)
      return
    }
    filterLibrary()
  }

  @objc private func filterChanged() { filterLibrary() }

  @objc func toggleFavorite() {
    guard let item = selectedROMItem() else { return }
    LibraryActivity.shared.toggle(item.path)
    filterLibrary()
  }

  private func refreshButtons() {
    let selected = selectedROMItem()
    play.isEnabled = selected != nil
    favoriteButton.isEnabled = selected != nil
    let marked = selected.map { LibraryActivity.shared.favorite($0.path) } ?? false
    favoriteButton.title = marked ? "Remove Favorite" : "Add Favorite"
  }

  private func filterLibrary() {
    let selectedPath = selectedROMItem()?.path
    let current = Preferences.shared.console
    if groups[nil] == nil { unassigned = false }
    let selection = unassigned ? nil : current
    let counts = groups.mapValues { $0.count }
    if displayedCounts != counts || displayedConsole != selection || counts.isEmpty {
      displayedCounts = counts
      displayedConsole = selection
      consoles.rootView = AnyView(
        ConsoleStrip(counts: counts, current: selection) { [weak self] in
          self?.selectConsole($0)
        })
    }
    let games = groups[selection] ?? []
    if tv {
      availableROMs = games
      tvRow = min(tvRow, max(0, games.count - 1))
      refreshTV()
      return
    }
    let term = search.stringValue.trimmingCharacters(in: .whitespaces)
    availableROMs =
      term.isEmpty
      ? games
      : games.filter {
        $0.relativePath.localizedCaseInsensitiveContains(term)
          || Catalog.shared.entries[$0.path]?.searchable.localizedCaseInsensitiveContains(term)
            == true
      }
    if libraryFilter.selectedSegment == 1 {
      availableROMs = availableROMs.filter { LibraryActivity.shared.favorite($0.path) }
    } else if libraryFilter.selectedSegment == 2 {
      availableROMs = GameShelf.recentItems(availableROMs)
    }
    if mode.selectedSegment == 1 {
      shelf.rootView = AnyView(
        GameShelf(
          games: availableROMs,
          select: { [weak self] path, _ in
            LibraryActivity.shared.toggle(path)
            self?.filterLibrary()
          },
          play: { [weak self] path, resume in
            self?.loadROM(at: URL(fileURLWithPath: path), continueSave: resume)
          }, refresh: { [weak self] in self?.filterLibrary() }
        ).tint(current.accent).id(selection))
    }
    if mode.selectedSegment == 0 {
      table.reloadData()
      let path =
        showsLibrary
        ? selectedPath ?? Retro7800Paths.selectedROMURL()?.path
        : Retro7800Paths.selectedROMURL()?.path
      let row = availableROMs.firstIndex { $0.path == path } ?? 0
      if !availableROMs.isEmpty {
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
      }
      refreshButtons()
    }
    let scope = unassigned ? "Unassigned" : current.displayName
    if !(UserDefaults.standard.stringArray(forKey: "library.folders") ?? []).isEmpty {
      statusLabel.stringValue =
        "\(scope) · \(availableROMs.count) cartridges across library folders"
      return
    }
    let folder = (Retro7800Paths.savedDirectories().roms.path as NSString)
      .abbreviatingWithTildeInPath
    statusLabel.stringValue = "\(scope) · \(availableROMs.count) cartridges in \(folder)"
  }

  private func selectedROMItem() -> Retro7800Paths.ROMItem? {
    availableROMs.indices.contains(table.selectedRow) ? availableROMs[table.selectedRow] : nil
  }

  private func updatePresentation() {
    gameTools?.isHidden = showsLibrary
    warningLabel.isHidden = true
    library.isHidden = !showsLibrary
    desktop?.isHidden = tv
    television.isHidden = !tv
    if tv && showsLibrary { view.window?.makeFirstResponder(nil) }
    displayView.isHidden = showsLibrary
    if showsLibrary && !tv {
      view.window?.makeFirstResponder(mode.selectedSegment == 1 ? search : table)
    }
  }
}

extension Retro7800ViewController: NSTableViewDelegate, NSTableViewDataSource, NSSearchFieldDelegate
{
  func numberOfRows(in tableView: NSTableView) -> Int { availableROMs.count }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let rom = availableROMs[row]
    let name: String
    switch tableColumn?.title {
    case "Folder": name = rom.folder
    case "Edition": name = rom.edition
    case "Played": name = LibraryActivity.shared.playTime(rom.path)
    default:
      name =
        (LibraryActivity.shared.favorite(rom.path) ? "★ " : "")
        + Catalog.shared.title(rom)
    }
    let key = NSUserInterfaceItemIdentifier(tableColumn?.title ?? "Title")
    let label =
      tableView.makeView(withIdentifier: key, owner: self) as? NSTextField
      ?? NSTextField(labelWithString: "")
    label.identifier = key
    label.stringValue = name
    label.lineBreakMode = .byTruncatingTail
    label.toolTip = rom.relativePath
    return label
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    refreshButtons()
  }

  func searchFieldDidEndSearching(_ sender: NSSearchField) { filterLibrary() }
  func controlTextDidChange(_ obj: Notification) { filterLibrary() }
}

extension Retro7800ViewController {
  func exportDiagnostics() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "RetroVCS-Emulator-diagnostics.txt"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let version =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Development"
    let report = """
      Retro7800 build \(version)
      \(ProcessInfo.processInfo.operatingSystemVersionString)
      Library files: \(allROMs.count)
      Controllers: \(GCController.controllers().count)
      Playing: \(isPlaying)
      Frame: \(renderer.displayedFrame?.frameNumber ?? 0)
      Native refresh: \(nativeFPS) Hz
      Speed: \(options.speed)
      Metal requested: \(options.display?.enabled == true)
      Metal available: \(DisplayGPU.shared != nil)
      Output presentation latency: \(audioOutput.outputDelay * 1000) ms
      Buffer selection: \(options.latency) frames
      Recent timing: \(stats.stringValue)
      """
    do { try report.write(to: url, atomically: true, encoding: .utf8) } catch {
      NSAlert(error: error).runModal()
    }
  }
}
