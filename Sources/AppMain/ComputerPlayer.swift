import AppKit
import CProSystem
import CryptoKit
import EmulatorCore
import GameController

@MainActor
final class ComputerPlayer: NSObject, NSWindowDelegate {
  private let display = ComputerDisplay()
  private let audio = AudioOutput()
  private var timer: Timer?
  private var paused = false
  private var muted = false
  private var pulse: UInt32 = 0
  private var until = 0.0
  private var fps = 60.0
  private var window: NSWindow?
  private var current: URL?
  private var mounted = [String: URL]()
  private var disks = [ComputerMedia.Member]()
  private var diskIndex = 0
  private var pairs = [URL]()
  private var side = 0
  private var secondStick = false
  private var automatic = true
  private var scratch = FileManager.default.temporaryDirectory
  private let label = NSTextField(labelWithString: "")
  private var model = ""
  private var fourPorts = false
  private let hint = NSTextField(labelWithString: "")
  private var disk = false
  private var copies = [URL: ComputerDiskCopy]()
  private var keep = false
  private var testDirectory: URL?
  private var inspect = false

  static func run(_ args: [String]) throws {
    guard args.count == 6 || ((7...9).contains(args.count) && args.first == "--computer"),
      let number = Int(args[1]), let profile = AtariMachine(rawValue: number),
      let library = ComputerLaunch.library
    else { throw ComputerMedia.Failure.core }
    _ = NSApplication.shared
    let player = ComputerPlayer()
    let fm = FileManager.default
    let session =
      args[0] == "--computer"
        && UUID(uuidString: URL(fileURLWithPath: fm.currentDirectoryPath).lastPathComponent) != nil
      ? URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true) : fm.temporaryDirectory
    let base = session.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(
      at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer {
      _ = fm.changeCurrentDirectoryPath(session.path)
      try? fm.removeItem(at: base)
    }
    player.scratch = base
    player.keep = args.count >= 7 && args[6] == "keep"
    if args[0] == "--check-disk-write" {
      player.keep = true
      player.testDirectory = URL(fileURLWithPath: args[5]).deletingLastPathComponent()
        .appendingPathComponent("copies")
    }
    player.inspect = args[4] == "inspect"
    guard fm.changeCurrentDirectoryPath(base.path) else { throw ComputerMedia.Failure.core }
    var trial = ComputerTrial.standard
    var characterSet: Data?
    var basicMemory: Data?
    var settings = ComputerProfile(
      machine: profile, pal: args[2] == "pal", basic: args[3] == "basic" || args[5].isEmpty)
    if !args[5].isEmpty {
      let file = URL(fileURLWithPath: args[5])
      player.automatic = args.count < 8 || args[7] == "auto"
      let items = try ComputerMedia.collection(
        file, inspect: player.inspect, automatic: player.automatic)
      let index = args.count == 9 ? (Int(args[8]) ?? -1) : 0
      guard items.indices.contains(index) else { throw ComputerMedia.Failure.archive }
      let first = items[index]
      player.diskIndex = index
      let media = first.media
      trial = ComputerTrial(media: media)
      if player.automatic, items.count == 4,
        items.allSatisfy({ $0.media.kind == "atr" && !$0.media.inspected }),
        let order = ComputerTrial.pairedOrder(
          items.map { $0.media.payloadDigest }, boot: media.payloadDigest)
      {
        player.keep = false
        player.pairs = try order.map { try player.prepare(items[$0].media, readOnly: true) }
        trial = .twoDrives
      }
      player.secondStick = trial == .secondStick
      if probes.contains(args[0]) || args[0] == "--computer" {
        player.hint.stringValue = trial.startupHint ?? ""
      }
      characterSet = media.characterSet
      basicMemory = media.basicMemory
      player.current = try player.pairs.first ?? player.prepare(media)
      if ["atr", "xfd"].contains(media.kind) {
        player.disks = items
        player.mounted[media.payloadDigest] = player.current
      }
      player.disk = ["atr", "xfd"].contains(media.kind)
      settings = settings.resolved(for: media, automatic: args[3] == "auto")
      player.label.stringValue =
        first.name + (media.inspected ? " · read-only inspection" : "")
    } else {
      player.label.stringValue = "Altirra BASIC"
    }
    player.fourPorts = settings.machine == .original
    player.model = settings.machine.title + (settings.pal ? " · PAL" : " · NTSC")
    if settings.basic { player.label.stringValue += " · BASIC" }
    guard
      computer_open(
        library.path, player.current?.lastPathComponent ?? "", UInt32(settings.machine.rawValue),
        settings.pal, settings.basic)
    else { throw ComputerMedia.Failure.core }
    defer { computer_close() }
    if !player.pairs.isEmpty {
      guard player.insertPair(0) else { throw ComputerMedia.Failure.core }
      player.label.stringValue += " · Side 1"
    }
    if trial.interrupt != ComputerNormal && !computer_set_interrupt_profile(trial.interrupt) {
      throw ComputerMedia.Failure.core
    }
    if let basicMemory {
      let installed = basicMemory.withUnsafeBytes {
        computer_set_basic_memory($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
      }
      guard installed else { throw ComputerMedia.Failure.core }
    }
    if let characterSet {
      let installed = characterSet.withUnsafeBytes {
        computer_set_charset(
          $0.bindMemory(to: UInt8.self).baseAddress, $0.count, trial == .tapeIntro)
      }
      guard installed else { throw ComputerMedia.Failure.core }
    }
    if probes.contains(args[0]) {
      try player.probe(args[0], settings, trial)
      return
    }
    if args[0] == "--check-disk-write" {
      guard player.copies.count == 1 else { throw ComputerMedia.Failure.invalid }
      for _ in 0..<600 { _ = computer_step(0, nil, 0) }
      try player.flushCopies()
      return
    }
    if args[0] == "--check-computer" {
      try player.check()
      return
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    player.show()
    app.activate(ignoringOtherApps: true)
    withExtendedLifetime(player) { app.run() }
    player.audio.stop()
  }

  private func prepare(_ media: ComputerMedia, readOnly: Bool = false) throws -> URL {
    let name = media.companionTape == nil ? UUID().uuidString + "." + media.kind : "program.bas"
    let file = scratch.appendingPathComponent(name)
    if let data = media.companionTape {
      let tape = scratch.appendingPathComponent("companion.cas")
      try data.write(to: tape, options: .withoutOverwriting)
      try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: tape.path)
    }
    if keep,
      let disk = try ComputerDiskCopy(
        media,
        directory: testDirectory
          ?? FileManager.default
          .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
          .appendingPathComponent("RetroVCS Emulator/Computer Disks", isDirectory: true))
    {
      try disk.initial.write(to: file, options: .withoutOverwriting)
      copies[file] = disk
    } else {
      try media.workingCopy().write(to: file, options: .withoutOverwriting)
    }
    if readOnly || media.inspected || media.kind != "atr" || media.bytes[8] != 0
      || media.bytes[15] != 0
    {
      try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
    }
    return file
  }

  static let probes: Set<String> = ["--probe-left", "--probe-right", "--probe-idle"]

  private func probe(_ mode: String, _ settings: ComputerProfile, _ trial: ComputerTrial)
    throws
  {
    var hashes = [String]()
    var peak = 0
    var clipped = 0
    var total = 0
    var keys = [UInt8](repeating: 0, count: 512)
    for i in 0..<trial.frameCount {
      if computer_tape_boundary() {
        print("INTRO-END")
        break
      }
      // Switch the same verified side in idle and input runs. Only the
      // key that follows can count as a response. Live play stays manual.
      if i == 3400, let digest = trial.nextDiskDigest {
        guard
          let member = disks.first(where: {
            $0.media.kind == "atr" && $0.media.payloadDigest == digest
          })
        else { throw ComputerMedia.Failure.invalid }
        let next = try prepare(member.media)
        guard computer_swap(next.lastPathComponent) else { throw ComputerMedia.Failure.core }
      }
      let action = trial.input(frame: i, left: mode == "--probe-left")
      let idle = mode == "--probe-idle"
      if trial == .shiftStart && !idle {
        keys[ComputerTrial.shiftIndex] = (600..<720).contains(i) ? 1 : 0
      }
      if trial == .lightPen && !idle {
        // Identical calibration, then two different contacts with equal duration.
        switch i {
        case 1199: computer_pen(160, 114)
        case 1899: computer_pen(mode == "--probe-left" ? 64 : 224, 88)
        case 1249, 1949: computer_pen(-1, -1)
        default: break
        }
      }
      if !idle, let key = action.key { keys[Int(key)] = 1 }
      let frame = computer_step(
        idle ? 0 : (trial == .secondStick ? action.buttons << 16 : action.buttons), keys, keys.count
      )
      if let key = action.key { keys[Int(key)] = 0 }
      guard let pixels = frame.pixels, frame.width > 0, frame.height > 0,
        let audio = frame.stereo, frame.fps > 45, frame.fps < 65
      else { throw ComputerMedia.Failure.core }
      if i % 25 == 24 {
        let data = Data(bytes: pixels, count: Int(frame.width * frame.height) * 4)
        hashes.append(SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined())
      }
      total += frame.samples
      if i >= trial.frameCount - 700 {
        for sample in UnsafeBufferPointer(start: audio, count: frame.samples * 2) {
          peak = max(peak, abs(Int(sample)))
          if sample == .min || sample == .max { clipped += 1 }
        }
      }
    }
    guard total > 0 else { throw ComputerMedia.Failure.core }
    let timing = settings.pal ? "PAL" : "NTSC"
    print(
      "PROBE \(trial) \(settings.machine.rawValue) \(timing) \(settings.basic) \(peak) \(clipped) \(hashes.joined(separator: ","))"
    )
  }

  private func check() throws {
    if !pairs.isEmpty {
      guard insertPair(1), insertPair(0) else { throw ComputerMedia.Failure.core }
    } else if disk, let current {
      let replacement: URL
      if disks.count > 1 {
        replacement = try prepare(disks[1].media)
      } else {
        replacement = scratch.appendingPathComponent("swap." + current.pathExtension)
        try FileManager.default.copyItem(at: current, to: replacement)
      }
      guard computer_swap(replacement.lastPathComponent), computer_swap(current.lastPathComponent)
      else { throw ComputerMedia.Failure.core }
    }
    let penWindow =
      fourPorts && current == nil
      ? NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: .borderless,
        backing: .buffered, defer: false) : nil
    if let penWindow {
      display.acceptsPenContact = true
      penWindow.contentView = display
    }
    var last = Data()
    var changes = 0
    var peak = 0
    var sound = 0
    var keys = [UInt8](repeating: 0, count: 512)
    for i in 0..<360 {
      if let penWindow {
        try display.exercisePen(frame: i, window: penWindow)
        display.samplePen()
      }
      keys[97] = (240..<248).contains(i) ? 1 : 0
      let f = computer_step((180..<190).contains(i) ? 8 : 0, keys, keys.count)
      guard let pixels = f.pixels, let samples = f.stereo, f.width > 0, f.height > 0 else {
        throw ComputerMedia.Failure.core
      }
      let data = Data(bytes: pixels, count: Int(f.width * f.height) * 4)
      if i > 0 && data != last { changes += 1 }
      last = data
      sound += f.samples
      for sample in UnsafeBufferPointer(start: samples, count: f.samples * 2) {
        peak = max(peak, abs(Int(sample)))
      }
      if fourPorts && current == nil {
        if (i == 289 && !computer_pen_sample(72, 5, 11))
          || (i == 299 && !computer_pen_sample(239, 123, 11))
          || (i == 309 && !computer_pen_sample(239, 123, 15))
          || (i == 319 && !computer_pen_sample(239, 123, 15))
          || (i == 329 && !computer_pen_sample(156, 64, 11))
          || (i == 339 && !computer_pen_sample(156, 64, 15))
          || (i == 349 && !computer_pen_sample(156, 64, 15))
        {
          throw ComputerMedia.Failure.core
        }
      }
      if i == 359 {
        guard f.fps > 45, f.fps < 65, sound > 0 else { throw ComputerMedia.Failure.core }
        print(
          "A8 \(model) \(f.width)x\(f.height) fps=\(f.fps) changes=\(changes) samples=\(sound) peak=\(peak)"
        )
      }
    }
  }

  private func show() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 854, height: 700),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window = w
    w.delegate = self
    w.title = "Atari " + model
    w.isReleasedWhenClosed = false
    w.minSize = NSSize(width: 800, height: 540)
    w.backgroundColor = .black
    let menu = NSMenu()
    let item = NSMenuItem()
    menu.addItem(item)
    let commands = NSMenu(title: "Computer")
    item.submenu = commands
    for (name, key) in [("Close Computer", "w"), ("Quit Computer", "q")] {
      let close = commands.addItem(
        withTitle: name, action: #selector(closeComputer), keyEquivalent: key)
      close.target = self
    }
    NSApp.mainMenu = menu
    let bar = NSStackView()
    bar.spacing = 5
    for (i, name) in [
      "Start", "Select", "Option", "Keyboard", "Pause", "Mute", "Reset", "Swap Disk", "Save Copy",
    ].enumerated() {
      let button = NSButton(title: name, target: self, action: #selector(control(_:)))
      button.tag = i
      button.isEnabled = i < 7 || disk
      button.focusRingType = .none
      bar.addArrangedSubview(button)
    }
    label.lineBreakMode = .byTruncatingMiddle
    label.textColor = .white
    display.acceptsPenContact = fourPorts
    let help = NSTextField(
      labelWithString:
        fourPorts
        ? "Arrows move · Control fires · F2 Option · F3 Select · F4 Start · Click/drag pen · ⌘W Close"
        : "Arrows move  ·  Control fires  ·  Space types  ·  F2 Option  ·  F3 Select  ·  F4 Start  ·  ⌘W Close"
    )
    help.textColor = .lightGray
    hint.textColor = .white
    hint.isHidden = hint.stringValue.isEmpty
    let stack = NSStackView(views: [label, display, bar, hint, help])
    stack.orientation = .vertical
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
    w.contentView = stack
    display.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
    label.widthAnchor.constraint(lessThanOrEqualTo: display.widthAnchor).isActive = true
    w.center()
    w.makeKeyAndOrderFront(nil)
    w.makeFirstResponder(display)
    audio.start(rate: 44100)
    fps = model.hasSuffix("PAL") ? 49.86 : 59.92
    let clock = Timer(
      timeInterval: 1 / fps, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    timer = clock
    RunLoop.main.add(clock, forMode: .common)
  }

  @objc private func closeComputer() { window?.performClose(nil) }
  private func flushCopies() throws {
    if let current, copies[current] != nil, !computer_swap(current.lastPathComponent) {
      throw ComputerMedia.Failure.core
    }
    for url in Array(copies.keys) {
      try copies[url]?.persist(LocalInput.bytes(url, limit: 8_388_608))
      copies.removeValue(forKey: url)
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard !copies.isEmpty else { return true }
    do {
      try flushCopies()
      return true
    } catch {
      let alert = NSAlert(error: error)
      alert.messageText = "Could not keep a disk change"
      alert.informativeText = "Use Save Copy to preserve the current disk before closing."
      alert.addButton(withTitle: "Stay Open")
      alert.addButton(withTitle: "Discard Unsaved Changes")
      return alert.runModal() == .alertSecondButtonReturn
    }
  }

  func windowWillClose(_ notification: Notification) {
    timer?.invalidate()
    timer = nil
    NSApp.stop(nil)
    if let event = NSEvent.otherEvent(
      with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil, subtype: 0, data1: 0, data2: 0)
    {
      NSApp.postEvent(event, atStart: false)
    }
  }
  func windowDidResignKey(_ notification: Notification) {
    display.clear()
    pulse = 0
    audio.flush()
  }
  private func insertPair(_ index: Int) -> Bool {
    guard pairs.count == 4, (0...1).contains(index) else { return false }
    return computer_pair(pairs[index * 2].lastPathComponent, pairs[index * 2 + 1].lastPathComponent)
  }

  private func swapDisk() throws {
    if !pairs.isEmpty {
      let prompt = NSAlert()
      let next = 1 - side
      prompt.messageText = "Switch both drives to side \(next + 1)?"
      prompt.addButton(withTitle: "Switch")
      prompt.addButton(withTitle: "Cancel")
      guard prompt.runModal() == .alertFirstButtonReturn else { return }
      guard insertPair(next) else {
        if !insertPair(side) { closeComputer() }
        throw ComputerMedia.Failure.core
      }
      side = next
      current = pairs[side * 2]
      label.stringValue = disks[diskIndex].name + " · Side \(side + 1)"
      return
    }
    var items = disks
    var index = 0
    var browse = items.count < 2
    if !browse {
      let alert = NSAlert()
      alert.messageText = "Choose a disk for drive 1"
      let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 28))
      picker.addItems(withTitles: items.map { $0.name })
      picker.selectItem(at: (diskIndex + 1) % items.count)
      alert.accessoryView = picker
      alert.addButton(withTitle: "Insert")
      alert.addButton(withTitle: "Cancel")
      alert.addButton(withTitle: "Other File…")
      switch alert.runModal() {
      case .alertFirstButtonReturn: index = picker.indexOfSelectedItem
      case .alertThirdButtonReturn: browse = true
      default: return
      }
    }
    if browse {
      guard let file = ComputerLaunch.choose(disk: true) else { return }
      items = try ComputerMedia.collection(file, inspect: inspect, automatic: automatic)
    }
    guard items.indices.contains(index) else { throw ComputerMedia.Failure.archive }
    let (name, media) = items[index]
    guard ["atr", "xfd"].contains(media.kind) else { throw ComputerMedia.Failure.invalid }
    let digest = media.payloadDigest
    let copy = try mounted[digest] ?? prepare(media)
    mounted[digest] = copy
    if copy != current, !computer_swap(copy.lastPathComponent) { throw ComputerMedia.Failure.core }
    let next = ComputerTrial(media: media)
    guard computer_set_interrupt_profile(next.interrupt) else {
      throw ComputerMedia.Failure.core
    }
    disks = items
    diskIndex = index
    current = copy
    hint.stringValue = ComputerTrial(media: media).startupHint ?? ""
    hint.isHidden = hint.stringValue.isEmpty
    label.stringValue = name + (media.inspected ? " · read-only inspection" : "")
  }

  @objc private func control(_ sender: NSButton) {
    defer { window?.makeFirstResponder(display) }
    do {
      switch sender.tag {
      case 0...3:
        pulse = [8, 4, 1024, 16384][sender.tag]
        until = ProcessInfo.processInfo.systemUptime + 0.18
      case 4:
        display.clear()
        paused.toggle()
        sender.title = paused ? "Resume" : "Pause"
        audio.flush()
      case 5:
        muted.toggle()
        sender.title = muted ? "Unmute" : "Mute"
        audio.flush()
      case 6:
        display.clear()
        if computer_tape_boundary() { hint.stringValue = ComputerTrial.tapeIntro.startupHint ?? "" }
        computer_reset()
        audio.flush()
      case 7:
        try swapDisk()
      case 8:
        guard let current else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Disk copy." + current.pathExtension
        if panel.runModal() == .OK, let destination = panel.url {
          guard computer_swap(current.lastPathComponent) else { throw ComputerMedia.Failure.core }
          let media = try ComputerMedia(url: current)
          try media.bytes.write(to: destination, options: .withoutOverwriting)
        }
      default: break
      }
    } catch { NSAlert(error: error).runModal() }
  }
  @objc private func tick() {
    guard !paused, window?.isKeyWindow == true else { return }
    if computer_tape_boundary() {
      hint.stringValue =
        "End of introduction. The next tape is unavailable. Use Command-W to close."
      return
    }
    if ProcessInfo.processInfo.systemUptime > until { pulse = 0 }
    var pad = display.pad | pulse
    if let gamepad = (GCController.current ?? GCController.controllers().first)?.extendedGamepad {
      let stick = gamepad.leftThumbstick
      for (i, down) in [
        gamepad.buttonA.isPressed, gamepad.buttonX.isPressed,
        gamepad.buttonOptions?.isPressed == true, gamepad.buttonMenu.isPressed,
        gamepad.dpad.up.isPressed || stick.yAxis.value > 0.5,
        gamepad.dpad.down.isPressed || stick.yAxis.value < -0.5,
        gamepad.dpad.left.isPressed || stick.xAxis.value < -0.5,
        gamepad.dpad.right.isPressed || stick.xAxis.value > 0.5,
      ].enumerated() where down { pad |= 1 << i }
    }
    display.samplePen()
    let frame = computer_step(secondStick ? pad << 16 : pad, display.keys, display.keys.count)
    display.show(frame)
    if !muted, let samples = frame.stereo, frame.samples > 0 {
      audio.monitor(Array(UnsafeBufferPointer(start: samples, count: frame.samples * 2)))
    }
  }
}

private final class ComputerDisplay: NSView {
  var keys = [UInt8](repeating: 0, count: 512)
  var pad: UInt32 = 0
  private var picture: CGImage?
  override var acceptsFirstResponder: Bool { true }
  func clear() {
    keys = Array(repeating: 0, count: 512)
    pad = 0
    pen = nil
    pendingTap = nil
    computer_pen(-1, -1)
  }
  var acceptsPenContact = false
  private var pen: CGPoint?
  private var pendingTap: CGPoint?

  // Drive the same view handlers without posting events to the user's desktop.
  func exercisePen(frame: Int, window: NSWindow) throws {
    func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
      guard
        let result = NSEvent.mouseEvent(
          with: type, location: NSPoint(x: x, y: y),
          modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
          eventNumber: 0, clickCount: 1, pressure: 1)
      else { throw ComputerMedia.Failure.core }
      return result
    }
    switch frame {
    case 280: mouseDown(with: try event(.leftMouseDown, 101, 599))
    case 290: mouseDragged(with: try event(.leftMouseDragged, 899, 1))
    case 300: mouseDragged(with: try event(.leftMouseDragged, 950, 100))
    case 310: mouseUp(with: try event(.leftMouseUp, 950, 100))
    case 320:
      window.setContentSize(NSSize(width: 800, height: 800))
      mouseDown(with: try event(.leftMouseDown, 400, 400))
    case 330: mouseUp(with: try event(.leftMouseUp, 400, 400))
    case 340:
      mouseDown(with: try event(.leftMouseDown, 200, 300))
      clear()
    default: break
    }
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    if acceptsPenContact { addCursorRect(ComputerPen.image(in: bounds), cursor: .crosshair) }
  }
  override func mouseDown(with event: NSEvent) {
    guard acceptsPenContact else { return }
    window?.makeFirstResponder(self)
    pen = event.locationInWindow
    pendingTap = pen
  }
  override func mouseDragged(with event: NSEvent) {
    guard pen != nil else { return }
    pen = event.locationInWindow
  }
  override func mouseUp(with event: NSEvent) { pen = nil }

  func samplePen() {
    guard acceptsPenContact else { return }
    defer { pendingTap = nil }
    guard let location = pendingTap ?? pen,
      let (x, y) = ComputerPen.pixel(at: convert(location, from: nil), in: bounds)
    else {
      computer_pen(-1, -1)
      return
    }
    computer_pen(x, y)
  }
  override func keyDown(with event: NSEvent) { key(event, true) }
  override func keyUp(with event: NSEvent) { key(event, false) }
  override func flagsChanged(with event: NSEvent) {
    keys[ComputerTrial.shiftIndex] = event.modifierFlags.contains(.shift) ? 1 : 0
    keys[306] = event.modifierFlags.contains(.control) ? 1 : 0
    pad = (pad & ~1) | UInt32(keys[306])
  }
  private func key(_ event: NSEvent, _ down: Bool) {
    let code = Int(event.keyCode)
    if let direction = [123: 6, 124: 7, 125: 5, 126: 4][code] {
      if down { pad |= 1 << direction } else { pad &= ~(1 << direction) }
      return
    }
    if code == 97 && acceptsPenContact {
      keys[287] = down ? 1 : 0
      return
    }
    let special = [36: 13, 76: 13, 48: 9, 51: 8, 53: 27, 120: 283, 99: 284, 118: 285, 117: 127]
    if let value = special[code]
      ?? event.charactersIgnoringModifiers?.lowercased().utf8.first.map(Int.init), value < 512
    {
      keys[value] = down ? 1 : 0
    }
  }
  func show(_ output: PlayerOutput) {
    let width = Int(output.width)
    let height = Int(output.height)
    guard let pixels = output.pixels,
      let provider = CGDataProvider(data: Data(bytes: pixels, count: width * height * 4) as CFData)
    else { return }
    picture = CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let picture, let context = NSGraphicsContext.current?.cgContext else { return }
    context.setFillColor(NSColor.black.cgColor)
    context.fill(bounds)
    context.interpolationQuality = .none
    context.draw(picture, in: ComputerPen.image(in: bounds))
  }
}

extension ComputerTrial {
  fileprivate var interrupt: ComputerInterrupt {
    switch self {
    case .replugged: ComputerMaze
    case .nord: ComputerAdventure
    case .saturn: ComputerSaturn
    case .ship: ComputerShip
    case .banzai: ComputerBoard
    default: ComputerNormal
    }
  }
}
