import AppKit
import CoreServices

@MainActor
final class LibraryWatch {
  static let shared = LibraryWatch()
  private let watcher = FolderStream()
  private var refresh: (() -> Void)?
  private var pending: Task<Void, Never>?
  func observe(_ roots: [URL], refresh: @escaping () -> Void) {
    self.refresh = refresh
    let paths = roots.map(\.path).filter { $0 != "/dev/null" && $0 != "/" }
    watcher.observe(paths)
  }
  func schedule() {
    pending?.cancel()
    pending = Task {
      do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
      refresh?()
    }
  }
}

// A file provider can block in open() during stream creation. Confine
// the entire stream lifecycle to this serial queue, including teardown.
private final class FolderStream: @unchecked Sendable {
  private let queue = DispatchQueue(label: "com.maskeda.retro.library-watch", qos: .utility)
  private var stream: FSEventStreamRef?
  private var folders = [String]()
  func observe(_ paths: [String]) {
    queue.async { self.replace(paths) }
  }
  private func replace(_ paths: [String]) {
    dispatchPrecondition(condition: .onQueue(queue))
    guard paths != folders || stream == nil else { return }
    if let stream {
      FSEventStreamStop(stream)
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
      self.stream = nil
    }
    folders = paths
    guard !paths.isEmpty,
      let next = FSEventStreamCreate(
        nil,
        { _, _, _, _, _, _ in
          DispatchQueue.main.async { LibraryWatch.shared.schedule() }
        }, nil, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.7,
        FSEventStreamCreateFlags(
          kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagIgnoreSelf))
    else { return }
    FSEventStreamSetDispatchQueue(next, queue)
    if FSEventStreamStart(next) {
      stream = next
    } else {
      FSEventStreamInvalidate(next)
      FSEventStreamRelease(next)
    }
  }
}
