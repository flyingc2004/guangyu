import Foundation
import SQLite3

enum Shelf: String, CaseIterable, Codable {
  case all = "全部"
  case picks = "推荐"
  case candidates = "候选"
  case rejects = "淘汰"
  case finished = "已精修"
  // Keep the persisted filter names compatible with earlier catalogs.
  var title: String {
    switch self {
    case .picks: return "AI 推荐"
    case .candidates: return "待精修"
    default: return rawValue
    }
  }
}
struct BrowserState: Codable, Equatable {
  var row: String?
  var scope = "", folder = "", focus = "", shelf = Shelf.all, even = false
}
struct PhotoFile: Codable, Hashable, Identifiable {
  let path: String, version: String
  var id: String { path }
  var url: URL { URL(fileURLWithPath: path) }
  var valid: Bool { LibrarySnapshot.signature(url) == version }
  var title: String { url.lastPathComponent }
}
struct ReviewMark: Codable, Equatable {
  enum Decision: String, Codable { case auto, include, exclude, reject, restore }
  var decision = Decision.auto
  var pick = false, reject = false, reviewed = false
  var reason = "", partner = "", group = "", keeper = "", protection = ""
  var rejected: Bool { decision == .reject || (decision == .auto && reject) }
  var candidate: Bool { decision == .include || (decision == .auto && pick && !reject) }
}
struct ReferenceFile: Codable, Equatable {
  let file: PhotoFile, selected: Bool, part: String, id: UUID
}
struct SavedDraft: Codable, Equatable {
  var value: Draft, undo: [Draft], mode: MatchMode, refs: [ReferenceFile], prompt: String
}
struct DevelopRecord: Codable, Equatable {
  var key = UUID().uuidString
  var catalog = "", source = "", copy = "", status = "", failure = ""
  var blocked = false, existing = false
  var revision = 0, verified = -1, finished = -1
  var draft: SavedDraft?
  var complete: Bool { finished == revision && verified == revision && !blocked }
  var wantsProof: Bool { revision > 0 && !complete && draft != nil }
}
struct EditBatch: Codable, Equatable {
  var id = UUID().uuidString, photos: [PhotoFile], selected: String
  var catalog: String
  init(_ input: [PhotoFile], start: String, catalog: String) {
    var seen = Set<String>()
    photos = input.filter { seen.insert($0.path).inserted }
    selected = photos.contains(where: { $0.path == start }) ? start : photos.first?.path ?? ""
    self.catalog = catalog
  }
}
extension LibraryDB {
  func transaction(_ work: () throws -> Void) throws {
    try run("BEGIN IMMEDIATE")
    do {
      try work()
      try run("COMMIT")
    } catch {
      _ = try? run("ROLLBACK")
      throw error
    }
  }
  func migrateDesk() throws {
    let version = try run("PRAGMA user_version")[0][0]
    guard version == "0" || version == "3" else { throw StudioError("图库索引版本较新，已停止写入。") }
    if version == "3" { return }
    if try !run("SELECT 1 FROM sqlite_master WHERE type='table' AND name='files'").isEmpty {
      let backup = file.deletingLastPathComponent().appendingPathComponent(
        "v2-" + UUID().uuidString + ".sqlite3")
      try run("VACUUM INTO ?", [backup.path])
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
    }
    try transaction {
      try run(
        "CREATE TABLE IF NOT EXISTS desk(kind TEXT,path TEXT,version TEXT,value TEXT NOT NULL,PRIMARY KEY(kind,path,version))"
      )
      try run("PRAGMA user_version=3")
    }
  }
  func put<T: Encodable>(_ value: T, _ kind: String, _ photo: PhotoFile? = nil) throws {
    let data = try JSONEncoder().encode(value)
    try run(
      "INSERT OR REPLACE INTO desk VALUES(?,?,?,?)",
      [kind, photo?.path ?? "", photo?.version ?? "", String(decoding: data, as: UTF8.self)])
  }
  func get<T: Decodable>(_ type: T.Type, _ kind: String, _ photo: PhotoFile? = nil) throws -> T? {
    guard
      let v = try run(
        "SELECT value FROM desk WHERE kind=? AND path=? AND version=?",
        [kind, photo?.path ?? "", photo?.version ?? ""]
      ).first
    else { return nil }
    return try JSONDecoder().decode(T.self, from: Data(v[0].utf8))
  }
  func folderItems(_ root: WatchRoot) throws -> [PhotoFile] {
    try run("SELECT path, version FROM files WHERE scope=? ORDER BY path", [root.id]).map {
      PhotoFile(path: $0[0], version: $0[1])
    }
  }
  func managed(_ item: PhotoFile) throws -> Bool {
    try !run(
      """
      SELECT 1 FROM files JOIN roots ON files.scope=roots.id WHERE files.path=? AND roots.collection<>''
      UNION SELECT 1 FROM desk WHERE kind='develop' AND path=? LIMIT 1
      """, [item.path, item.path]
    ).isEmpty
  }
  func loadMarks(_ scope: String) throws -> ([String: ReviewMark], Set<String>) {
    var marks = [String: ReviewMark]()
    var done = Set<String>()
    let rows = try run(
      """
      SELECT d.path,d.kind,d.value FROM desk d JOIN files f ON d.path=f.path AND d.version=f.version
      WHERE f.scope=? AND d.kind IN ('review','done')
      """, [scope])
    for r in rows {
      if r[1] == "review" {
        marks[r[0]] = try JSONDecoder().decode(ReviewMark.self, from: Data(r[2].utf8))
      } else if r[2] == "true" {
        done.insert(r[0])
      }
    }
    return (marks, done)
  }
}
