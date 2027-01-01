import AppKit
import Foundation

struct Ticket {
  let id: String, session: String, check: Bool, snapshot: CGImage
  let date = Date()
}
struct Reply {
  let copy: String?, warning: String?, error: String?, photo: Picture?
  let saved: Bool, uncertain: Bool, blocked: Bool
}

final class Lightroom {
  static let files = FileManager.default
  static let support = files.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support")
  static let plugin = support.appendingPathComponent("Adobe/Lightroom/Modules/Guangyu.lrplugin")
  static let base = support.appendingPathComponent("GuangyuStudio/Bridge")
  static let privateDir: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
  static func install() throws {
    guard let source = Bundle.main.url(forResource: "Guangyu", withExtension: "lrplugin") else {
      throw StudioError("请从源码目录下的 Plugin 文件夹手动添加 Guangyu.lrplugin。")
    }
    if !files.fileExists(atPath: plugin.path) {
      try files.createDirectory(
        at: plugin.deletingLastPathComponent(), withIntermediateDirectories: true)
      try files.copyItem(at: source, to: plugin)
    }
    NSWorkspace.shared.activateFileViewerSelecting([plugin])
  }
  let root: URL, dir: URL, token: String
  private var active: URL { root.appendingPathComponent("active") }
  private var pulse = Date.distantPast
  init(root: URL = Lightroom.base) throws {
    self.root = root
    token = UUID().uuidString
    dir = root.appendingPathComponent(token)
    try Self.files.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: Self.privateDir)
    try Self.files.setAttributes(Self.privateDir, ofItemAtPath: root.path)
    try Data(token.utf8).write(to: active, options: .atomic)
    beat()
    // Remove expired caches belonging to this application only.
    if let folders = try? Self.files.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey])
    {
      for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil && folder != dir
      {
        if let v = try? folder.resourceValues(forKeys: [
          .contentModificationDateKey, .isSymbolicLinkKey,
        ]), v.isSymbolicLink == false, let date = v.contentModificationDate,
          date.timeIntervalSinceNow < -86400
        {
          try? Self.files.removeItem(at: folder)
        }
      }
    }
  }
  func close() {
    if current { try? Self.files.removeItem(at: active) }
    if !exists("busy") && !exists("desk.request") { try? Self.files.removeItem(at: dir) }
  }
  func file(_ key: String) -> URL { dir.appendingPathComponent(key) }
  func exists(_ key: String) -> Bool { Self.files.fileExists(atPath: file(key).path) }
  func string(_ url: URL) -> String? {
    guard
      let attrs = try? url.resourceValues(forKeys: [
        .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
      ]), attrs.isRegularFile == true, attrs.isSymbolicLink == false,
      (attrs.fileSize ?? .max) < 32768
    else { return nil }
    return try? String(contentsOf: url, encoding: .utf8)
  }
  var current: Bool { string(active) == token }
  var owner: String? { string(file("owner")) }
  func beat() {
    if pulse.timeIntervalSinceNow < -4 && current {
      pulse = Date()
      try? Data(UUID().uuidString.utf8).write(to: file("pulse"), options: .atomic)
    }
  }
  func dict(_ key: String) -> [String: String]? {
    guard let data = string(file(key)) else { return nil }
    var fields = [String: String]()
    for row in data.split(separator: "\n") {
      let two = row.split(separator: "\t", maxSplits: 1)
      if two.count == 2 { fields[String(two[0])] = String(two[1]) }
    }
    return fields
  }
  func linked(_ stamp: String) -> Bool {
    guard current, owner == stamp,
      stamp.range(of: "^[0-9]{1,22}-[0-9]{1,20}$", options: .regularExpression) != nil
    else { return false }
    let info = try? file(stamp + ".alive").resourceValues(forKeys: [.contentModificationDateKey])
    return (info?.contentModificationDate?.timeIntervalSinceNow ?? -999) > -24
  }
  func receive() throws -> (photo: Picture, stamp: String, copy: String?)? {
    guard current, let msg = dict("incoming") else { return nil }
    defer { try? Self.files.removeItem(at: file("incoming")) }
    guard let id = msg["id"], id == owner,
      id.range(of: "^[0-9]{1,22}-[0-9]{1,20}$", options: .regularExpression) != nil
    else { throw StudioError("没有匹配到当前 Lightroom 会话。请重新发送。") }
    let url = file(id + ".jpg")
    let photo = try Picture(url: url, name: msg["name"] ?? "Lightroom", keep: false)
    try? Self.files.removeItem(at: url)
    if let copy = msg["copy"], UInt64(copy) == nil { throw StudioError("无效的 Lightroom 副本编号。") }
    return (photo, id, msg["copy"])
  }
  func submit(_ stamp: String, edits: Edits, snapshot: CGImage, check: Bool, copy: String? = nil)
    throws -> Ticket
  {
    guard linked(stamp) else { throw StudioError("连接已失效。请重新从 Lightroom 发送照片，并且先检查是否已有副本。") }
    guard !exists("busy"), !exists(stamp + ".request") else {
      throw StudioError("Lightroom 仍有上次的请求，请等待并检查副本。")
    }
    guard edits.legal else { throw StudioError("有参数超出允许范围，无法保存。") }
    let t = Ticket(id: UUID().uuidString, session: stamp, check: check, snapshot: snapshot)
    var fields = edits.fields
    if let copy {
      guard UInt64(copy) != nil else { throw StudioError("副本编号无效。") }
      fields["copy"] = copy
    }
    fields["id"] = t.id
    fields["session"] = stamp
    fields["action"] = check ? "check" : "save"
    let data = fields.map { "\($0.key)\t\($0.value)\n" }.joined()
    try Data(data.utf8).write(to: file(stamp + ".request"), options: .atomic)
    return t
  }
  func response(_ ticket: Ticket, expected: String?) throws -> Reply? {
    let key = ticket.id + ".result"
    guard let result = dict(key) else { return nil }
    defer { try? Self.files.removeItem(at: file(key)) }
    let id = result["copy"]
    guard result["id"] == ticket.id, owner == ticket.session, current,
      id.map({ UInt64($0) != nil }) ?? true, expected == nil || id == expected
    else { throw StudioError("返回的照片与当前会话不一致。已暂停写入，请回到 Lightroom 核对。") }
    let saved = result["saved"] == "yes" && id != nil
    var proof: Picture?
    if saved && result["done"] == "yes" && result["blocked"] != "yes" && result["warning"] == nil {
      let url = file(ticket.id + ".jpg")
      proof = try? Picture(url: url, name: "Lightroom 显影", keep: false)
      try? Self.files.removeItem(at: url)
    }
    return Reply(
      copy: id, warning: result["warning"], error: result["error"], photo: proof, saved: saved,
      uncertain: id == nil && result["attempted"] == "yes", blocked: result["blocked"] == "yes")
  }
}
