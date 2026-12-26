import Foundation
import SQLite3

public enum Edition {
  public static func group(_ name: String) -> String {
    let pattern =
      #"(?i)(?:\s*(?:\((?:USA|U|J|E|W|JU|UE|Europe|Australia|Japan|World|Canada|France|Germany|Spain|Italy|UK|Korea|Asia|PAL|NTSC|Rev(?:ision)? [a-z0-9.]+|v[0-9.]+|PRG[0-9]+|[UJEA](?:,[UJEA])+)\)|\[(?:!|a\d+|b\d+|o\d+|h\d+)\]))+$"#
    let base = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    return (base.isEmpty ? name : base).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  public static func classification(_ path: String) -> String {
    let tokens = Set(path.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
    if !tokens.isDisjoint(with: ["hack", "hacks", "patched", "mod"]) { return "Hack" }
    if !tokens.isDisjoint(with: ["proto", "prototype", "prototypes", "beta"]) {
      return "Prototype"
    }
    if !tokens.isDisjoint(with: ["demo", "demos", "sample"]) { return "Demo" }
    if !tokens.isDisjoint(with: ["homebrew", "homebrews"]) { return "Homebrew" }
    return "Unclassified"
  }
}

/// Disposable metadata cache. Only the live directory scan can add playable paths.
public final class CollectionIndex {
  private var db: OpaquePointer?
  private var read: OpaquePointer?
  private var write: OpaquePointer?
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  public init?(_ url: URL) {
    guard url.isFileURL,
      sqlite3_open_v2(
        url.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        == SQLITE_OK
    else { return nil }
    guard
      sqlite3_exec(
        db,
        "PRAGMA trusted_schema=OFF; CREATE TABLE IF NOT EXISTS items(path TEXT PRIMARY KEY, info BLOB NOT NULL); CREATE TEMP TABLE seen(path TEXT PRIMARY KEY); BEGIN IMMEDIATE;",
        nil, nil, nil) == SQLITE_OK,
      sqlite3_prepare_v2(db, "SELECT info FROM items WHERE path=?", -1, &read, nil) == SQLITE_OK,
      sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO items VALUES(?,?)", -1, &write, nil)
        == SQLITE_OK
    else { return nil }
  }
  deinit {
    sqlite3_finalize(read)
    sqlite3_finalize(write)
    sqlite3_close(db)
  }
  public func get(_ path: String) -> Data? {
    sqlite3_reset(read)
    guard sqlite3_bind_text(read, 1, path, -1, transient) == SQLITE_OK,
      sqlite3_step(read) == SQLITE_ROW
    else { return nil }
    defer { sqlite3_reset(read) }
    let size = Int(sqlite3_column_bytes(read, 0))
    guard size > 0, size <= 65536, let ptr = sqlite3_column_blob(read, 0) else { return nil }
    return Data(bytes: ptr, count: size)
  }
  public func put(_ path: String, data: Data) {
    sqlite3_reset(write)
    guard data.count <= 65536, sqlite3_bind_text(write, 1, path, -1, transient) == SQLITE_OK else {
      return
    }
    data.withUnsafeBytes { raw in
      if sqlite3_bind_blob(write, 2, raw.baseAddress, Int32(data.count), transient) == SQLITE_OK {
        sqlite3_step(write)
      }
    }
  }
  @discardableResult public func finish(paths: [String]) -> Bool {
    var insert: OpaquePointer?
    defer { sqlite3_finalize(insert) }
    guard
      sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO seen VALUES(?)", -1, &insert, nil) == SQLITE_OK
    else { return false }
    for path in paths {
      sqlite3_reset(insert)
      guard sqlite3_bind_text(insert, 1, path, -1, transient) == SQLITE_OK,
        sqlite3_step(insert) == SQLITE_DONE
      else { return false }
    }
    return sqlite3_exec(
      db, "DELETE FROM items WHERE path NOT IN (SELECT path FROM seen); COMMIT;", nil, nil, nil)
      == SQLITE_OK
  }
}
