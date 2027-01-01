import Foundation

struct CullDecision: Identifiable {
  let photo: CullPhoto
  let keep: CullPhoto?
  let kind: CullKind
  let reason: String
  var id: String { photo.id }
}
struct CullRequest: Identifiable {
  let id = UUID()
  let session: String?
  let items: [CullDecision]
  var bytes: String {
    ByteCountFormatter.string(
      fromByteCount: items.reduce(Int64(0)) { $0 + $1.photo.stamp.size }, countStyle: .file)
  }
  init(source: CullSource, groups: [CullGroup], marked: Set<String>) throws {
    session = source.session
    var list = [CullDecision]()
    for group in groups {
      for p in group.photos where marked.contains(p.id) {
        guard group.canMark(p),
          (p.input.lrID != nil) == (source.session != nil),
          group.photos.count == 1 || (group.best != nil && !marked.contains(group.best!.id))
        else {
          throw StudioError("请保留受保护的文件，并为每组至少留下一张。")
        }
        if case .folders(let roots) = source {
          guard roots.contains(where: { p.id.hasPrefix($0.resolvingSymlinksInPath().path + "/") })
          else { throw StudioError("照片超出所选目录。") }
        }
        list.append(
          CullDecision(photo: p, keep: group.best, kind: group.kind, reason: group.explanation(p)))
      }
    }
    guard !list.isEmpty, list.count == marked.count, Set(list.map(\.id)) == marked else {
      throw StudioError("清单与选择不一致，请重新核对。")
    }
    items = list
  }
  static func verify(_ d: CullDecision) throws {
    let p = d.photo
    guard p.unchanged, CullScan.protection(p.input, stamp: p.stamp) == nil,
      d.keep?.unchanged != false
    else { throw StudioError("文件状态或关联版本发生变化，请重新扫描。") }
    if d.kind == .identical {
      guard let keep = d.keep, let digest = p.digest, keep.digest == digest,
        try CullScan.hash(p.url) == digest, try CullScan.hash(keep.url) == digest
      else { throw StudioError("重复文件已经发生变化。") }
    }
    guard p.unchanged, d.keep?.unchanged != false else { throw StudioError("文件发生变化，请重新扫描。") }
  }
  struct Result {
    var done = Set<String>()
    var failures = [String]()
  }
  func trash(
    unmanaged: Bool,
    move: (URL) throws -> Void = { url in
      try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
  ) throws -> Result {
    guard session == nil, unmanaged else { throw StudioError("请核对照片的管理方式。") }
    var result = Result()
    for d in items {
      do {
        try Self.verify(d)
        try move(d.photo.url)
        result.done.insert(d.id)
      } catch { result.failures.append(d.photo.name + " · " + error.localizedDescription) }
    }
    return result
  }
}

extension Lightroom {
  func cullIncoming() throws -> CullSource? {
    let url = file("cull-incoming")
    guard current, exists("cull-incoming") else { return nil }
    defer { try? FileManager.default.removeItem(at: url) }
    let error = StudioError("Lightroom 选片清单失效，请在插件中重新发送。")
    guard
      let attrs = try? url.resourceValues(forKeys: [
        .fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey,
      ]),
      attrs.isSymbolicLink == false, attrs.isRegularFile == true,
      (attrs.fileSize ?? .max) < 64 * 1024 * 1024,
      let content = try? String(contentsOf: url, encoding: .utf8)
    else { throw error }
    let lines = content.split(separator: "\n")
    guard let head = lines.first?.components(separatedBy: "\t"), head.count == 2,
      UInt64(head[0]) != nil,
      head[0] == string(file("cull-owner")), let skipped = Int(head[1]), skipped >= 0
    else { throw error }
    var ids = Set<String>()
    let inputs = try lines.dropFirst().map { line -> CullInput in
      let v = line.components(separatedBy: "\t")
      guard v.count == 3, UInt64(v[0]) != nil, ids.insert(v[0]).inserted, v[2].hasPrefix("/"),
        ["0", "1"].contains(v[1])
      else { throw error }
      return CullInput(
        url: URL(fileURLWithPath: v[2]), lrID: v[0],
        lock: v[1] == "1" ? "Lightroom 评分、旗标、色标、堆栈或虚拟副本" : nil)
    }
    guard !inputs.isEmpty else { throw StudioError("所选照片没有可整理的原片。") }
    return .lightroom(head[0], inputs, skipped)
  }
  func selectInLR(_ request: CullRequest) throws {
    guard let session = request.session, UInt64(session) != nil, current,
      string(file("cull-owner")) == session,
      let time = try? file("cull-" + session + ".alive").resourceValues(forKeys: [
        .contentModificationDateKey
      ]).contentModificationDate, time.timeIntervalSinceNow > -25
    else { throw StudioError("请保持 Lightroom 打开，并重新发送选片。") }
    let ids = try request.items.map { item -> String in
      guard let id = item.photo.input.lrID, UInt64(id) != nil else {
        throw StudioError("Lightroom 编号失效。")
      }
      return id
    }
    let url = file("cull-" + session + ".request")
    guard !Self.files.fileExists(atPath: url.path) else {
      throw StudioError("上一次选片还在等待 Lightroom。")
    }
    try Data(([request.id.uuidString] + ids).joined(separator: "\n").utf8).write(
      to: url, options: .atomic)
  }
}
