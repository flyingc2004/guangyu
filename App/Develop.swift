import AppKit
import Foundation

struct HostInfo: Equatable {
  let catalog: String, plugin: String, version: String, owner: String
}
struct DeskTicket {
  let id: String, item: PhotoFile, key: String, revision: Int, kind: String, catalog: String,
    batchID: String
  let sent = Date()
}
extension Lightroom {
  var desktop: HostInfo? {
    guard current, let data = dict("desk.ready"), data["protocol"] == "4",
      let catalog = data["catalog"], catalog.hasPrefix("/"),
      let date = try? file("desk.ready").resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate,
      date.timeIntervalSinceNow > -16, let version = data["version"]
    else { return nil }
    return HostInfo(
      catalog: catalog, plugin: data["plugin"] ?? "", version: version, owner: data["owner"] ?? "")
  }
  func dispatch(
    _ item: PhotoFile, _ r: DevelopRecord, kind: String, batch: String, home: PhotoHome, day: String
  ) throws
    -> DeskTicket
  {
    guard current, !exists("desk.request"), desktop?.catalog == r.catalog,
      home.isNewCatalog(r.catalog), desktop?.owner == home.id,
      item.path.hasPrefix(home.originals.path + "/"), item.valid, let stamp = CullStamp(item.url),
      UUID(uuidString: r.key) != nil
    else { throw StudioError("目录或原片已变化，暂停交接。") }
    let id = UUID().uuidString
    let t = DeskTicket(
      id: id, item: item, key: r.key, revision: r.revision, kind: kind, catalog: r.catalog,
      batchID: batch)
    var fields = [
      "id": id, "action": kind, "key": r.key, "revision": String(r.revision), "catalog": r.catalog,
      "owner": home.id, "day": PhotoImport.validDay(day) ? day : "undated", "path": item.path,
      "version": item.version, "bytes": String(stamp.size),
      "modified": String(Double(stamp.mSec) - 978_307_200 + Double(stamp.mNS) / 1e9),
    ]
    if r.existing { fields["existing"] = "yes" }
    if !r.source.isEmpty { fields["source"] = r.source }
    if !r.copy.isEmpty { fields["copy"] = r.copy }
    if kind == "finish" {
      guard !r.copy.isEmpty, !r.source.isEmpty, r.revision == r.verified, r.draft != nil else {
        throw StudioError("请先核对当前副本的显影。")
      }
    }
    if kind == "proof" {
      guard let draft = r.draft?.value, draft.options.indices.contains(draft.selected),
        draft.active.edits.legal
      else { throw StudioError("调色草稿无效。") }
      fields.merge(draft.active.edits.fields) { $1 }
      if let plan = draft.mask {
        guard plan.valid else { throw StudioError("蒙版参数不可用。") }
        fields["mask"] = plan.target.rawValue
        fields["maskEV"] = String(plan.ev)
      }
    }
    guard fields.values.allSatisfy({ $0.rangeOfCharacter(from: .controlCharacters) == nil }) else {
      throw StudioError("文件名中含有不支持的控制字符。")
    }
    try Data(fields.map { "\($0.key)\t\($0.value)\n" }.joined().utf8).write(
      to: file("desk.request"), options: .atomic)
    return t
  }
}

@MainActor extension Studio {
  var activeRecord: DevelopRecord? { currentFile.flatMap { records[$0] } }
  var canFinish: Bool {
    guard let f = currentFile, let r = records[f] else { return false }
    return !busy && !dragging && !rendering && !draftError && !r.blocked && r.failure.isEmpty
      && r.revision == r.verified
      && proofCache.contains(f) && proof != nil && correctCatalog && host?.catalog == r.catalog
  }
  var deskCaption: String {
    if finalizing != nil { return "正在导出高清成片" }
    if let r = activeRecord, !r.failure.isEmpty { return r.blocked ? "待核对" : "待重试" }
    if let b = batch, let host, !b.catalog.isEmpty && b.catalog != host.catalog {
      return "目录已切换，等待原目录"
    }
    guard !userCatalog.isEmpty else { return "设置精修目录" }
    guard correctCatalog else { return "本地预览 · 等待 Lightroom" }
    if batch?.catalog == "" { return "待确认 Lightroom 目录" }
    if let f = currentFile, flight?.item == f {
      return flight?.kind == "proof" ? "Lightroom 正在显影" : "正在读取初修"
    }
    if canFinish { return "Lightroom 显影" }
    if dragging || activeRecord?.wantsProof == true { return "本地预览" }
    return baseCache.contains(where: { $0 == currentFile }) ? "Lightroom 初修" : "本地预览"
  }
  func restoreBatch() throws {
    guard let db = gallery.db else { return }
    userCatalog = try db.get(String.self, "target") ?? ""
    guard let stored = try db.get(EditBatch.self, "batch"), !stored.photos.isEmpty else { return }
    var saved = [PhotoFile: DevelopRecord]()
    for f in stored.photos {
      guard let r = try db.get(DevelopRecord.self, "develop", f) else {
        throw StudioError("精修记录不完整，已停止自动写入。")
      }
      saved[f] = r
    }
    batch = stored
    records = saved
  }
  func reopen(_ f: PhotoFile) {
    guard gallery.outputs[f.path]?.last != nil, f.valid else { return }
    if let b = batch {
      if b.photos.contains(f) {
        gallery.peek = nil
        openEdit(f)
        return
      }
      pendingRedo = f
      replaceBatch = true
    } else {
      beginBatch(redo: f)
    }
  }
  func beginBatch(launch: Bool = true, redo: PhotoFile? = nil) {
    guard !gallery.moving, let db = gallery.db else { return }
    if flight != nil {
      gallery.error = "正在核对上一批，请稍后再开始新批次。"
      return
    }
    let list = redo.map { [$0] } ?? gallery.items(.candidates)
    guard !list.isEmpty else { return }
    do {
      let destination = userCatalog
      let b = EditBatch(list, start: gallery.view.focus, catalog: destination)
      var next = [PhotoFile: DevelopRecord]()
      try db.transaction {
        for f in b.photos {
          var r = try db.get(DevelopRecord.self, "develop", f) ?? DevelopRecord()
          if r.catalog.isEmpty { r.catalog = destination }
          if !r.blocked { r.failure = "" }
          if r.complete && !gallery.finished.contains(f.path) { r.finished = -1 }
          next[f] = r
          try db.put(r, "develop", f)
        }
        try db.put(b, "batch")
      }
      gallery.cancel()
      gallery.peek = nil
      pendingBase = nil
      batch = b
      records = next
      baseCache = []
      proofCache = []
      retryAfter = [:]
      attemptCount = [:]
      resumeDesk(launch: launch)
    } catch { gallery.error = error.localizedDescription }
  }
  func resumeDesk(launch: Bool = true) {
    guard let b = batch else { return }
    gallery.cancel()
    let chosen = b.photos.first { $0.path == b.selected } ?? b.photos.first
    if let f = chosen {
      openEdit(f)
      if inGallery && pendingBase == nil,
        let available = b.photos.first(where: { $0 != f && $0.valid })
      {
        openEdit(available)
      }
    }
    if launch && link?.root == Lightroom.base {
      if userCatalog.isEmpty {
        showHelp = true
      } else if host == nil && home?.isNewCatalog(userCatalog) == true {
        openLightroom()
      } else if !correctCatalog {
        showHelp = true
      }
    }
  }
  func leaveDesk() {
    guard finalizing == nil else { return }
    persistEdit()
    guard !draftError else { return }
    currentFile = nil
    pendingBase = nil
    inGallery = true
    deferredBase = nil
    deferredProof = nil
    if !watch.paused { gallery.repeatReview() }
  }
  func previewFile(_ f: PhotoFile, _ kind: String) -> URL? {
    guard let record = records[f], let link else { return nil }
    return link.file(record.key + "-" + kind + ".jpg")
  }
  func openEdit(_ f: PhotoFile) {
    guard !editorBusy, let r = records[f], var b = batch, b.photos.contains(f) else { return }
    persistEdit()
    guard !draftError else { return }
    do {
      guard f.valid else { throw StudioError("「\(f.title)」已变动或离线，请检查原片。") }
      let base = baseCache.contains(f) ? previewFile(f, "base") : nil
      guard let image = try? Picture(url: base ?? f.url, name: f.title, keep: base == nil) else {
        if base == nil {
          pendingBase = f
          let msg = "等待 Lightroom 返回「" + f.title + "」的初修。"
          if inGallery { gallery.error = msg } else { message = msg }
          return
        }
        throw StudioError("无法读取 Lightroom 回传的初修。")
      }
      pendingBase = nil
      if let d = r.draft?.value {
        guard d.options.count == 2, d.options.indices.contains(d.selected), d.active.edits.legal
        else { throw StudioError("草稿不完整，已保留原始记录。") }
      }
      b.selected = f.path
      try gallery.db?.put(b, "batch")
      batch = b
      isOpening = true
      defer { isOpening = false }
      currentFile = f
      inGallery = false
      lastEdit = nil
      deferredBase = nil
      deferredProof = nil
      refFiles = [:]
      load(image, nil)
      if let saved = r.draft {
        draft = saved.value
        undo = saved.undo
        mode = saved.mode
        prompt = saved.prompt
        carriedRefs = []
        refs = saved.refs.compactMap { ref in
          guard ref.file.valid, let photo = try? Picture(url: ref.file.url, limit: 1024) else {
            carriedRefs.append(ref)
            return nil
          }
          refFiles[ref.id] = ref.file
          return Reference(id: ref.id, photo: photo, selected: ref.selected, part: ref.part)
        }
        if !carriedRefs.isEmpty { warning = "有参考图离线，已保留调色参数。" }
        previous = undo.last.flatMap { try? Engine.render(image.image, $0.active.edits) }
      } else {
        carriedRefs = []
      }
      lastEdit = captureDraft()
      render()
      applyProof(f)
    } catch {
      if inGallery {
        gallery.error = error.localizedDescription
      } else {
        message = error.localizedDescription
      }
    }
  }
  func captureDraft() -> SavedDraft {
    let names = refs.compactMap { ref -> ReferenceFile? in
      if refFiles[ref.id] == nil, let url = ref.photo.source, let v = LibrarySnapshot.signature(url)
      {
        refFiles[ref.id] = PhotoFile(path: url.path, version: v)
      }
      guard let file = refFiles[ref.id] else { return nil }
      return ReferenceFile(file: file, selected: ref.selected, part: ref.part, id: ref.id)
    }
    return SavedDraft(
      value: draft, undo: undo, mode: mode, refs: names + carriedRefs, prompt: prompt)
  }
  func persistEdit(force: Bool = false) {
    guard !isOpening, let f = currentFile, var r = records[f], let db = gallery.db else { return }
    let captured = captureDraft()
    guard force || captured != lastEdit || draftError else { return }
    let changed = force || captured.value != lastEdit?.value
    if changed {
      r.revision += 1
      proof = nil
      comparison = .base
      proofCache.remove(f)
      delayedUntil = Date().addingTimeInterval(0.25)
    }
    r.draft = captured
    do {
      try db.transaction {
        try db.put(r, "develop", f)
        if changed && gallery.outputs[f.path] == nil { try db.put(false, "done", f) }
      }
      if changed && gallery.outputs[f.path] == nil { gallery.finished.remove(f.path) }
      lastEdit = captured
      records[f] = r
      draftError = false
    } catch {
      draftError = true
      message = "草稿未能写入。请检查磁盘空间。"
    }
  }
  func applyProof(_ f: PhotoFile) {
    guard currentFile == f, proofCache.contains(f), let r = records[f], r.revision == r.verified,
      !dragging,
      let url = previewFile(f, "proof"), let pic = try? Picture(url: url, keep: false)
    else { return }
    proof = Proof(image: preview, actual: pic)
  }
  func finishEdit() {
    guard canFinish, let f = currentFile, let r = records[f], let db = gallery.db, let b = batch,
      let link
    else { return }
    guard f.valid else {
      message = "原片已离线或发生变化。"
      return
    }
    if r.complete, let previous = gallery.outputs[f.path]?.last, previous.revision == r.revision,
      previous.file.valid
    {
      let next = nextPhoto(in: b, after: f)
      do {
        if next == nil { try db.run("DELETE FROM desk WHERE kind='batch'") }
        advance(next)
      } catch { message = error.localizedDescription }
      return
    }
    finalizing = f
    if flight == nil { sendFinish(link) }
  }
  func sendFinish(_ link: Lightroom) {
    guard let f = finalizing else { return }
    do {
      guard f == currentFile, let b = batch, let r = records[f], r.verified == r.revision,
        r.draft == lastEdit, !draftError, correctCatalog, let home,
        proofCache.contains(f), proof != nil
      else { throw StudioError("当前显影已变化，请等待重新核对。") }
      flight = try link.dispatch(
        f, r, kind: "finish", batch: b.id, home: home, day: gallery.dates[f.path] ?? "")
    } catch {
      finalizing = nil
      message = error.localizedDescription
    }
  }
  private func nextPhoto(in b: EditBatch, after f: PhotoFile) -> PhotoFile? {
    let n = (b.photos.firstIndex(of: f) ?? 0) + 1
    let order = Array(b.photos.dropFirst(n)) + Array(b.photos.prefix(n))
    return order.first { $0 != f && records[$0]?.complete != true }
  }
  private func advance(_ next: PhotoFile?) {
    finalizing = nil
    if let next {
      openEdit(next)
    } else {
      batch = nil
      leaveDesk()
      gallery.shelf(.finished)
    }
  }
  private func receiveFinish(_ t: DeskTicket, _ response: [String: String], _ link: Lightroom) {
    let f = t.item
    do {
      guard f == finalizing, f == currentFile, let db = gallery.db, let b = batch,
        b.id == t.batchID,
        let home, let r = records[f], r.key == t.key, r.revision == t.revision,
        r.verified == t.revision,
        r.draft == lastEdit, !draftError, link.current, home.isNewCatalog(t.catalog),
        response["owner"] == home.id, response["catalog"] == t.catalog,
        response["kind"] == "finish",
        response["id"] == t.id, response["key"] == t.key,
        response["revision"] == String(t.revision),
        response["source"] == r.source, response["copy"] == r.copy,
        response["done"] == "yes", response["verified"] == "yes", response["full"] == "yes"
      else { throw StudioError(response["error"] ?? "高清成片与当前副本不符，未标记完成。") }
      let next = nextPhoto(in: b, after: f)
      let expected: (Int, Int)?
      if let w = Int(response["width"] ?? ""), let h = Int(response["height"] ?? "") {
        expected = (w, h)
      } else {
        expected = nil
      }
      let minEdge = proof.map { max($0.actual.image.width, $0.actual.image.height) } ?? 0
      let history = try FinishedWriter.publish(
        src: link.file(t.id + ".jpg"), home: home, day: gallery.dates[f.path] ?? "",
        f: f, r: r, minimum: minEdge, expected: expected, db: db, closeBatch: next == nil)
      records[f]?.finished = t.revision
      gallery.outputs[f.path] = history
      gallery.finished.insert(f.path)
      gallery.refreshMatches()
      message = ""
      advance(next)
    } catch {
      finalizing = nil
      message = error.localizedDescription
      if response["blocked"] == "yes" {
        records[f]?.blocked = true
        records[f]?.failure = message
        proofCache.remove(f)
        proof = nil
        if let r = records[f] { try? gallery.db?.put(r, "develop", f) }
      }
    }
  }
  func retryDesk(_ f: PhotoFile) {
    guard var r = records[f] else { return }
    r.failure = ""
    r.blocked = false
    attemptCount[f] = 0
    retryAfter[f] = nil
    do {
      try gallery.db?.put(r, "develop", f)
      records[f] = r
    } catch { message = error.localizedDescription }
  }
  func pollDesk(_ link: Lightroom) {
    let h = link.desktop
    if host != h {
      host = h
      if h != nil {
        baseCache = []
        proofCache = []
        deferredBase = nil
        deferredProof = nil
        if currentFile != nil { proof = nil }
        attemptCount = [:]
        retryAfter = [:]
      }
    }
    pollCatalog(link)
    if !dragging {
      persistEdit()
      if !editorBusy, let f = pendingBase, baseCache.contains(f) {
        pendingBase = nil
        openEdit(f)
      }
      if !editorBusy, let f = currentFile {
        if deferredBase == f, let url = previewFile(f, "base"),
          let picture = try? Picture(url: url, name: f.title, keep: false)
        {
          deferredBase = nil
          replaceBase(picture)
        }
        if deferredProof == f {
          deferredProof = nil
          applyProof(f)
        }
      }
    }
    if let t = flight {
      if let response = link.dict(t.id + ".reply") {
        defer {
          flight = nil
          try? FileManager.default.removeItem(at: link.file(t.id + ".reply"))
          try? FileManager.default.removeItem(at: link.file(t.id + ".jpg"))
        }
        receiveDesk(t, response, link)
      } else if t.sent.timeIntervalSinceNow < -90 && (!link.exists("desk.request") || host == nil) {
        if link.dict("desk.request")?["id"] == t.id {
          try? FileManager.default.removeItem(at: link.file("desk.request"))
        }
        flight = nil
        if finalizing != nil {
          finalizing = nil
          message = "Lightroom 长时间未回传，草稿已保留。请检查连接后再试。"
        }
      }
      return
    }
    if finalizing != nil {
      sendFinish(link)
      return
    }
    guard !showMask, let host, let b = batch, let db = gallery.db, !link.exists("desk.request"),
      !link.exists("busy"), !draftError
    else { return }
    guard let home, correctCatalog, !b.catalog.isEmpty, host.catalog == b.catalog else { return }
    // Prioritize the open frame. A batch is immutable even as AI suggestions arrive.
    let priority = pendingBase ?? currentFile
    let order = (priority.map { [$0] } ?? []) + b.photos.filter { $0 != priority }
    for f in order {
      guard var r = records[f], !r.blocked, (retryAfter[f] ?? .distantPast) <= Date(),
        (attemptCount[f] ?? 0) < 3
      else { continue }
      let action: String
      if r.source.isEmpty || r.status.isEmpty {
        action = "import"
      } else if !baseCache.contains(f) && (f == currentFile || f == pendingBase || r.wantsProof) {
        action = "base"
      } else if (r.wantsProof || (f == currentFile && r.complete)) && !proofCache.contains(f)
        && (!dragging || f != currentFile) && delayedUntil <= Date()
      {
        action = "proof"
      } else {
        continue
      }
      do {
        guard r.catalog == b.catalog else { throw StudioError("此照片已关联其他目录。") }
        guard f.valid else { throw StudioError("原片变化或离线，已保留草稿。") }
        flight = try link.dispatch(
          f, r, kind: action, batch: b.id, home: home, day: gallery.dates[f.path] ?? "")
      } catch {
        r.blocked = true
        r.failure = error.localizedDescription
        records[f] = r
        do { try db.put(r, "develop", f) } catch { message = error.localizedDescription }
      }
      return
    }
  }
  func receiveDesk(_ t: DeskTicket, _ response: [String: String], _ link: Lightroom) {
    if t.kind == "finish" {
      receiveFinish(t, response, link)
      return
    }
    let f = t.item
    guard let db = gallery.db, var r = records[f], r.key == t.key, batch?.id == t.batchID else {
      return
    }
    do {
      guard response["id"] == t.id, response["key"] == t.key,
        response["revision"] == String(t.revision),
        response["kind"] == t.kind, response["catalog"] == t.catalog, response["owner"] == home?.id,
        link.current, f.valid
      else {
        r.blocked = true
        throw StudioError("无法核对回图所属照片。")
      }
      if let source = response["source"], !source.isEmpty {
        guard r.source.isEmpty || r.source == source else {
          r.blocked = true
          throw StudioError("Lightroom 原片编号已变化。")
        }
        r.source = source
      }
      if let id = response["copy"] {
        guard UInt64(id) != nil, r.copy.isEmpty || r.copy == id else {
          r.blocked = true
          throw StudioError("副本编号已变化。")
        }
        r.copy = id
      }
      guard response["done"] == "yes", !r.source.isEmpty else {
        r.blocked = response["blocked"] == "yes"
        throw StudioError(response["error"] ?? "等待 Lightroom 重试。")
      }
      if t.kind == "import" {
        r.status = response["added"] == "yes" ? "已添加" : "已匹配"
      } else if t.kind == "base" || t.revision == r.revision {
        guard let dest = previewFile(f, t.kind) else { throw StudioError("预览目录失效。") }
        let src = link.file(t.id + ".jpg")
        let photo = try Picture(url: src, name: f.title, keep: false)
        try Data(contentsOf: src).write(to: dest, options: .atomic)
        if t.kind == "base" {
          baseCache.insert(f)
          if currentFile == f {
            if editorBusy || dragging { deferredBase = f } else { replaceBase(photo) }
          }
        } else {
          guard response["verified"] == "yes", !r.copy.isEmpty else { throw StudioError("副本尚未核对。") }
          if let plan = r.draft?.value.mask {
            guard response["mask"] == plan.target.rawValue,
              let value = Double(response["maskEV"] ?? ""),
              abs(value - plan.ev) < 0.005
            else {
              r.blocked = true
              throw StudioError("Lightroom 未确认局部曝光。")
            }
          }
          r.verified = t.revision
          proofCache.insert(f)
        }
      }
      r.failure = ""
      attemptCount[f] = 0
      retryAfter[f] = nil
    } catch {
      r.failure = error.localizedDescription
      attemptCount[f, default: 0] += 1
      retryAfter[f] = Date().addingTimeInterval(3)
    }
    do {
      try db.put(r, "develop", f)
      records[f] = r
      if t.kind == "proof" && t.revision == r.revision && currentFile == f && r.failure.isEmpty {
        if dragging { deferredProof = f } else { applyProof(f) }
      }
    } catch {
      message = error.localizedDescription
      draftError = true
    }
  }
  func replaceBase(_ picture: Picture) {
    photo = picture
    preview = picture.image
    previous = nil
    proof = nil
    resetRenderSource()
    render()
  }
}
