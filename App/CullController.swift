import AppKit
import SwiftUI

@MainActor final class CullController: ObservableObject {
  @Published var source: CullSource?
  @Published var report = CullReport()
  @Published var groupID: UUID?
  @Published var selected: String?
  @Published var kind = CullKind.identical
  @Published var marked = Set<String>()
  @Published var message = ""
  @Published var status = ""
  @Published var confirm: CullRequest?
  @Published var incoming: CullSource?
  @Published var registration = [WatchRoot]()
  @Published var details = false
  @Published var applying = false
  enum Panel { case inbox, comparison }
  @Published var panel = Panel.inbox
  @Published var scanned = false
  private var task: Task<Void, Never>?
  private var reply: (UUID, Date)?
  private weak var lr: Lightroom?
  weak var index: LibraryDB?
  var busy: Bool { task != nil || applying || !status.isEmpty }
  var active: CullGroup? { report.groups.first { $0.id == groupID } }
  var photo: CullPhoto? { active?.photos.first { $0.id == selected } }
  func cancel() { if !applying { task?.cancel() } }
  func pick(_ g: CullGroup) {
    kind = g.kind
    groupID = g.id
    selected = g.photos.first?.id
  }
  func filter(_ k: CullKind) {
    kind = k
    if let g = report.groups.first(where: { $0.kind == k }) {
      pick(g)
    } else {
      groupID = nil
      selected = nil
    }
  }
  func keep(_ photo: CullPhoto) {
    guard !busy, let i = report.groups.firstIndex(where: { $0.id == groupID }),
      report.groups[i].photos.contains(where: { $0.id == photo.id })
    else { return }
    report.groups[i].pinned = true
    report.groups[i].keeper = photo.id
    marked.remove(photo.id)
  }
  var canChangeMarks: Bool {
    !busy && confirm == nil && incoming == nil && !details && registration.isEmpty
  }
  var eligibleInCategory: Set<String> {
    var ids = Set<String>()
    for g in report.groups where g.kind == kind {
      for p in g.photos where g.canMark(p) { ids.insert(p.id) }
    }
    return ids
  }
  func selectCategory(_ select: Bool) {
    guard canChangeMarks else { return }
    let ids = eligibleInCategory
    if select { marked.formUnion(ids) } else { marked.subtract(ids) }
  }
  func toggle(_ photo: CullPhoto) {
    guard canChangeMarks, let g = active,
      let current = g.photos.first(where: { $0.id == photo.id }), g.canMark(current)
    else { return }
    if !marked.insert(photo.id).inserted { marked.remove(photo.id) }
  }
  @discardableResult func choose() -> Bool {
    guard !busy else { return false }
    let p = NSOpenPanel()
    p.canChooseFiles = false
    p.canChooseDirectories = true
    p.allowsMultipleSelection = true
    p.message = "只读扫描所选文件夹及子文件夹。Lightroom 管理的照片请从插件发送。"
    p.prompt = "跨文件夹查重"
    guard p.runModal() == .OK else { return false }
    stage(.folders(p.urls))
    return true
  }
  func stage(_ new: CullSource) {
    if !marked.isEmpty || new.session != nil { incoming = new } else { scan(new) }
  }
  func scan(_ new: CullSource) {
    guard !busy else { return }
    incoming = nil
    message = ""
    status = "正在读取文件清单…"
    task = Task { [self] in
      defer {
        status = ""
        task = nil
      }
      let worker = Task.detached(priority: .userInitiated) { [weak self] in
        try CullScan.scan(new) { [weak self] value in
          Task { @MainActor in
            if self?.task != nil && self?.applying == false { self?.status = value }
          }
        }
      }
      do {
        let data = try await withTaskCancellationHandler(
          operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        source = new
        report = data
        marked = []
        scanned = true
        selected = nil
        groupID = nil
        if let first = report.groups.first {
          pick(first)
        } else {
          message = "没有读到可用照片。请确认文件在本机可用，且格式可预览。"
        }
      } catch { message = Task.isCancelled ? "已停止扫描，原有选择未变。" : error.localizedDescription }
    }
  }
  func review(_ studio: Studio, all: Bool) {
    guard !busy, !studio.watch.analyzing, !studio.assistant.working else { return }
    let indices = report.groups.indices.filter { i in
      let g = report.groups[i]
      return all ? (!g.reviewed && g.kind != .identical) : g.id == groupID
    }
    if indices.isEmpty {
      message = "已完成本轮复核。完全重复组按文件内容核对，可单独复核。"
      return
    }
    status = "正在连接本机 Qwen4…"
    message = ""
    let q = Qwen(key: studio.apiKey)
    task = Task {
      defer {
        task = nil
        status = ""
      }
      do {
        try await studio.makeReady(q)
        for (n, i) in indices.enumerated() {
          try Task.checkCancellation()
          status = "Qwen4 复核  \(n+1) / \(indices.count)"
          let result = try await q.review(
            report.groups[i], pending: marked, preference: studio.assistant.memory.context(.select))
          try Task.checkCancellation()
          report.groups[i] = result
          if groupID == result.id { kind = result.kind }
        }
        message = "Qwen4 已复核 \(indices.count) 组，勾选清单没有变化。"
      } catch { message = Task.isCancelled ? "已停止，完成的建议已保留。" : error.localizedDescription }
    }
  }
  func prepare() {
    guard !busy, let source else { return }
    do { confirm = try CullRequest(source: source, groups: report.groups, marked: marked) } catch {
      message = error.localizedDescription
    }
  }
  func apply(_ request: CullRequest, unmanaged: Bool) {
    guard !busy, confirm?.id == request.id, Set(request.items.map(\.id)) == marked else { return }
    if request.session == nil, let index {
      for d in request.items {
        let file = PhotoFile(path: d.id, version: LibrarySnapshot.signature(d.photo.url) ?? "")
        if (try? index.managed(file)) != false {
          message = "「" + d.photo.name + "」关联 Lightroom，已保留。"
          confirm = nil
          return
        }
      }
    }
    confirm = nil
    applying = true
    status = "正在核对文件状态…"
    message = ""
    task = Task {
      defer {
        task = nil
        if reply == nil {
          applying = false
          status = ""
        }
      }
      do {
        if request.session != nil {
          guard let lr else { throw StudioError("未连接 Lightroom。") }
          try await Task.detached { for d in request.items { try CullRequest.verify(d) } }.value
          try lr.selectInLR(request)
          reply = (request.id, Date())
          status = "正在等待 Lightroom 选中照片…"
        } else {
          let result = try await Task.detached { try request.trash(unmanaged: unmanaged) }.value
          marked.subtract(result.done)
          report.groups = report.groups.compactMap { g in
            let rest = g.photos.filter { !result.done.contains($0.id) }
            if rest.isEmpty { return nil }
            if rest.count == g.photos.count { return g }
            if rest.count == 1 { return CullGroup(rest, kind: .other) }
            var adjusted = g
            adjusted.photos = rest
            return adjusted
          }
          if let g = active ?? report.groups.first { pick(g) }
          message = "已移到废纸篓 \(result.done.count) 张。可在访达废纸篓中还原。"
          if let failure = result.failures.first {
            message += " 另有 \(result.failures.count) 张未移动。" + failure
          }
        }
      } catch { message = error.localizedDescription }
    }
  }
  func poll(_ link: Lightroom, watch: LibraryWatch) -> Bool {
    lr = link
    if let (id, start) = reply {
      let file = link.file("cull-" + id.uuidString + ".result")
      if let value = link.string(file) {
        try? FileManager.default.removeItem(at: file)
        if value == "ok" {
          message = "Lightroom 已核对并选中 \(marked.count) 张，尚未删除。请在 Lightroom 复查选片，再使用「删除照片」。"
          marked = []
        } else {
          message = "Lightroom 选片不一致，请勿删除。检查目录和筛选后重新发送。"
        }
      } else if start.timeIntervalSinceNow < -30 {
        message = "尚未确认 Lightroom 选片，未删除任何照片。请回到 Lightroom 核对。"
      } else {
        return false
      }
      reply = nil
      applying = false
      status = ""
      return false
    }
    guard !busy, confirm == nil, incoming == nil, registration.isEmpty, !details else {
      return false
    }
    let roots = watch.receive()
    if !roots.isEmpty {
      panel = .inbox
      watch.selectedAlbum = ""
      registration = roots
      return true
    }
    do {
      guard let item = try link.cullIncoming() else { return false }
      panel = .comparison
      stage(item)
      return true
    } catch {
      message = error.localizedDescription
      panel = .comparison
      return true
    }
  }
}
