import Foundation
import SQLite3

struct WatchRoot: Identifiable, Equatable {
  let id: String, path: String, name: String, collection: String
  var isArchive: Bool { id == "archive" }
  var isLR: Bool { !collection.isEmpty }
  var title: String { (isLR ? "Lightroom · " : "") + name }
  init(id: String = UUID().uuidString, path: String, name: String, collection: String = "") {
    self.id = id
    self.path = path
    self.name = name
    self.collection = collection
  }
}
struct WatchRow: Identifiable, Hashable {
  let scope: String, path: String, version: String, state: String, album: String, note: String
  let review: Bool, assigned: String
  var id: String { scope + "|" + path }
  var url: URL { URL(fileURLWithPath: path) }
  var waiting: Bool { state == "waiting" || state == "failed" || state == "suggested" }
  var title: String { url.lastPathComponent }
  var current: Bool { LibrarySnapshot.signature(url) == version }
}

struct LibrarySnapshot {
  var files = [String: String]()
  var albums = Set<String>()
  var complete = true
  var days = [String: String]()
  static func signature(_ url: URL) -> String? {
    guard let s = CullStamp(url), url.resolvingSymlinksInPath().path == url.path else { return nil }
    return "\(s.node)-\(s.size)-\(s.mSec)-\(s.mNS)"
  }
  static func read(_ root: WatchRoot, manifest: URL? = nil, known: [String: String] = [:]) throws
    -> Self
  {
    var result = Self()
    func add(_ url: URL) {
      guard CullScan.supported.contains(url.pathExtension.lowercased()), CullScan.permitted(url)
      else { return }
      if let sig = signature(url) {
        result.files[url.path] = sig
        if root.isArchive && known[url.path] != sig {
          result.days[url.path] = autoreleasepool { PhotoImport.dateOf(url) } ?? ""
        }
      } else {
        result.complete = false
      }
    }
    if root.isLR {
      guard let manifest,
        let attrs = try? manifest.resourceValues(forKeys: [
          .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
        ]),
        attrs.isRegularFile == true, attrs.isSymbolicLink != true,
        (attrs.fileSize ?? .max) < 64 * 1024 * 1024,
        (attrs.contentModificationDate?.timeIntervalSinceNow ?? -500) > -60,
        let data = try? String(contentsOf: manifest, encoding: .utf8)
      else { throw StudioError("等待 Lightroom 同步收藏夹") }
      let lines = data.split(separator: "\n")
      guard lines.first.map(String.init) == root.collection + "\t" + root.path, lines.last == "end"
      else { throw StudioError("等待 Lightroom 完整清单") }
      for path in lines.dropFirst().dropLast() {
        try Task.checkCancellation()
        if path.hasPrefix("/") { add(URL(fileURLWithPath: String(path))) }
      }
      return result
    }
    let base = URL(fileURLWithPath: root.path, isDirectory: true)
    let keys: [URLResourceKey] = [
      .isDirectoryKey, .isRegularFileKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
    ]
    guard base.path != "/", base.resolvingSymlinksInPath().path == root.path,
      CullScan.permitted(base),
      (try? base.resourceValues(forKeys: [.isPackageKey]).isPackage) == false,
      let walker = FileManager.default.enumerator(
        at: base, includingPropertiesForKeys: keys,
        options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { _, _ in
          result.complete = false
          return true
        })
    else { throw StudioError("目录无法访问") }
    for case let url as URL in walker {
      try Task.checkCancellation()
      guard let v = try? url.resourceValues(forKeys: Set(keys)) else {
        result.complete = false
        walker.skipDescendants()
        continue
      }
      if v.isAliasFile == true || v.isPackage == true || v.isSymbolicLink == true
        || CullScan.packages.contains(url.pathExtension.lowercased())
      {
        walker.skipDescendants()
        continue
      }
      if v.isDirectory == true && LibraryAdvice.validName(url.lastPathComponent) {
        result.albums.insert(url.lastPathComponent)
      }
      if v.isRegularFile == true { add(url.standardizedFileURL) }
    }
    return result
  }
}

// The app owns one SQLite connection. Only changed rows are written in a scan.
@MainActor final class LibraryDB {
  private var db: OpaquePointer?
  let file: URL
  static let location = Lightroom.support.appendingPathComponent(
    "GuangyuStudio/Library/Guangyu.sqlite3")
  init(file: URL) throws {
    self.file = file
    let parent = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: parent, withIntermediateDirectories: true, attributes: Lightroom.privateDir)
    guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw StudioError("无法打开本机图库索引。") }
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    sqlite3_busy_timeout(db, 2500)
    try run("PRAGMA foreign_keys=ON")
    try migrateDesk()
    try setupSearch()
    try run(
      "CREATE TABLE IF NOT EXISTS roots(id TEXT PRIMARY KEY,path TEXT,name TEXT,collection TEXT,ready INTEGER DEFAULT 0,UNIQUE(path,collection))"
    )
    try run(
      "CREATE TABLE IF NOT EXISTS files(scope TEXT REFERENCES roots(id) ON DELETE CASCADE,path TEXT,version TEXT,state TEXT,album TEXT,note TEXT,review INTEGER DEFAULT 0,assigned TEXT DEFAULT '',bytes INTEGER DEFAULT 0,PRIMARY KEY(scope,path))"
    )
    try run(
      "CREATE TABLE IF NOT EXISTS choices(scope TEXT REFERENCES roots(id) ON DELETE CASCADE,name TEXT,PRIMARY KEY(scope,name))"
    )
    try run("CREATE INDEX IF NOT EXISTS bySize ON files(scope,bytes)")
    try run("CREATE INDEX IF NOT EXISTS byStatus ON files(state,album)")
  }
  deinit { sqlite3_close(db) }
  @discardableResult func run(_ sql: String, _ args: [String] = []) throws -> [[String]] {
    var stmt: OpaquePointer?
    let error = StudioError("无法更新光屿的本地索引。请检查空间和写入权限。")
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw error }
    defer { sqlite3_finalize(stmt) }
    for (i, x) in args.enumerated() {
      guard
        sqlite3_bind_text(
          stmt, Int32(i + 1), x, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
          == SQLITE_OK
      else { throw error }
    }
    var result = [[String]]()
    while true {
      let status = sqlite3_step(stmt)
      if status == SQLITE_DONE { return result }
      guard status == SQLITE_ROW else { throw error }
      result.append(
        (0..<sqlite3_column_count(stmt)).map {
          sqlite3_column_text(stmt, $0).map { String(cString: $0) } ?? ""
        })
    }
  }
  func roots() throws -> [WatchRoot] {
    try run("SELECT id,path,name,collection FROM roots ORDER BY rowid").map {
      WatchRoot(id: $0[0], path: $0[1], name: $0[2], collection: $0[3])
    }
  }
  func add(_ r: WatchRoot) throws {
    guard !r.path.isEmpty, r.path.hasPrefix("/"), r.path != "/", !r.path.contains("\n"),
      !r.path.contains("\t"),
      !r.isLR || UInt64(r.collection) != nil
    else { throw StudioError("无法登记这个来源。") }
    for old in try roots() where !old.isLR && !r.isLR {
      if old.path == r.path || old.path.hasPrefix(r.path + "/") || r.path.hasPrefix(old.path + "/")
      {
        throw StudioError("这个文件夹已在关注范围内，或与现有目录重叠。")
      }
    }
    try run(
      "INSERT OR IGNORE INTO roots(id,path,name,collection) VALUES(?,?,?,?)",
      [r.id, r.path, r.name, r.collection])
  }
  func remove(_ r: WatchRoot) throws { try run("DELETE FROM roots WHERE id=?", [r.id]) }
  func albums() throws -> [String] {
    try run(
      "SELECT name FROM choices UNION SELECT name FROM roots UNION SELECT assigned FROM files WHERE assigned<>'' ORDER BY 1"
    ).map { $0[0] }.filter(LibraryAdvice.validName)
  }
  func rows(_ album: String? = nil) throws -> [WatchRow] {
    let sql = "SELECT scope,path,version,state,album,note,review,assigned FROM files WHERE "
    let data =
      try album.map { try run(sql + "assigned=? ORDER BY path", [$0]) }
      ?? run(
        sql
          + "state IN ('suggested','failed','waiting') ORDER BY CASE state WHEN 'suggested' THEN 0 WHEN 'failed' THEN 1 ELSE 2 END, rowid"
      )
    return data.map {
      WatchRow(
        scope: $0[0], path: $0[1], version: $0[2], state: $0[3], album: $0[4], note: $0[5],
        review: $0[6] == "1", assigned: $0[7])
    }
  }
  func possibleCopies(_ row: WatchRow) throws -> [(URL, String)] {
    try run(
      """
      SELECT path,version FROM files WHERE scope=? AND path<>?
        AND bytes=(SELECT bytes FROM files WHERE scope=? AND path=?) ORDER BY path
      """, [row.scope, row.path, row.scope, row.path]
    ).map { (URL(fileURLWithPath: $0[0]), $0[1]) }
  }
  func count() throws -> Int { Int(try run("SELECT COUNT(*) FROM files")[0][0]) ?? 0 }
  func reconcile(_ root: WatchRoot, _ snapshot: LibrarySnapshot) throws {
    guard let ready = try run("SELECT ready FROM roots WHERE id=?", [root.id]).first?.first else {
      return
    }
    let previous = try run("SELECT path,version FROM files WHERE scope=?", [root.id])
    var old = Dictionary(uniqueKeysWithValues: previous.map { ($0[0], $0[1]) })
    var changed = [(String, String)]()
    for (path, sig) in snapshot.files where old.removeValue(forKey: path) != sig {
      changed.append((path, sig))
    }
    let existing = Set(try run("SELECT name FROM choices WHERE scope=?", [root.id]).map { $0[0] })
    guard
      ready == "0" || !changed.isEmpty || (!old.isEmpty && snapshot.complete)
        || existing != snapshot.albums
    else { return }
    try run("BEGIN")
    do {
      for (path, sig) in changed {
        if root.isArchive {
          try indexPhoto(PhotoFile(path: path, version: sig), day: snapshot.days[path] ?? "")
        }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
        let baseline = ready == "0" || root.isArchive
        let album =
          baseline ? (root.isLR || !LibraryAdvice.validName(folder) ? root.name : folder) : ""
        try run(
          """
          INSERT INTO files(scope,path,version,state,album,note,assigned,bytes) VALUES(?,?,?,?,?,'',?,?)
          ON CONFLICT(scope,path) DO UPDATE SET version=excluded.version,state='waiting',album='',note='',review=0,bytes=excluded.bytes
          """,
          [
            root.id, path, sig, baseline ? "filed" : "waiting", album, album,
            String(sig.split(separator: "-").dropFirst().first ?? "0"),
          ])
      }
      if snapshot.complete {
        for path in old.keys {
          if root.isArchive { try run("DELETE FROM shots WHERE path=?", [path]) }
          try run("DELETE FROM files WHERE scope=? AND path=?", [root.id, path])
        }
        for name in existing.subtracting(snapshot.albums) {
          try run("DELETE FROM choices WHERE scope=? AND name=?", [root.id, name])
        }
      }
      for name in snapshot.albums.subtracting(existing) {
        try run("INSERT INTO choices(scope,name) VALUES(?,?)", [root.id, name])
      }
      if ready == "0" { try run("UPDATE roots SET ready=1 WHERE id=?", [root.id]) }
      try run("COMMIT")
    } catch {
      _ = try? run("ROLLBACK")
      throw error
    }
  }
  // Apply a frozen selection atomically. A changed photo or suggestion cancels the batch.
  func fileSelection(_ plan: AlbumPlan) throws {
    guard !plan.entries.isEmpty else { throw StudioError("没有可确认的分类。") }
    try run("BEGIN IMMEDIATE")
    do {
      for entry in plan.entries {
        let row = entry.row
        try set(row, "filed", album: entry.album, note: row.note, review: row.review)
      }
      try run("COMMIT")
    } catch {
      _ = try? run("ROLLBACK")
      throw error
    }
  }
  func set(
    _ row: WatchRow, _ state: String, album: String = "", note: String = "", review: Bool = false
  ) throws {
    guard ["filed", "suggested", "ignored", "failed", "waiting"].contains(state),
      !["filed", "suggested"].contains(state) || LibraryAdvice.validName(album),
      row.current
    else { throw StudioError("文件已变化或离线，等待下次检查。") }
    let restore = state == "ignored" && !row.assigned.isEmpty
    let target = restore ? row.assigned : album
    try run(
      "UPDATE files SET state=?,album=?,note=?,review=?,assigned=? WHERE scope=? AND path=? AND version=? AND state=? AND album=? AND assigned=?",
      [
        restore ? "filed" : state, target, note, review ? "1" : "0",
        state == "filed" ? album : row.assigned, row.scope, row.path, row.version, row.state,
        row.album, row.assigned,
      ])
    guard sqlite3_changes(db) == 1 else { throw StudioError("这条记录已更新，请重新核对。") }
  }
}
