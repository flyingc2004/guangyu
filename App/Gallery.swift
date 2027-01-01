import AppKit
import SwiftUI

@MainActor final class Gallery: ObservableObject {
  weak var studio: Studio?
  private(set) var db: LibraryDB?
  @Published var view = BrowserState()
  @Published var roots = [WatchRoot]()
  @Published var folders = [String]()
  @Published var files = [PhotoFile]()
  @Published var marks = [String: ReviewMark]()
  @Published var finished = Set<String>()
  @Published var outputs = [String: [FinishedPhoto]]()
  @Published var showVersion: Int?
  @Published var peek: PhotoFile?
  @Published var paired = false
  @Published var onlyRelated = false
  @Published var status = ""
  @Published var query = ""
  @Published var filterText = ""
  @Published var dates = [String: String]()
  @Published var hits = Set<String>()
  var filtered: [PhotoFile] { query.isEmpty ? files : files.filter { hits.contains($0.path) } }
  var searchKey: String { query.isEmpty ? view.folder : view.folder + "\n" + query }
  func find(_ input: String) {
    guard !moving else { return }
    stopClean()
    onlyRelated = false
    peek = nil
    let q = PhotoQuery(input)
    let finishedOnly = q.onlyFinished
    filterText = q.text
    query = q.text
    view.shelf = finishedOnly ? .finished : .all
    view.row = nil
    refreshMatches()
  }
  func refreshMatches() {
    if query.isEmpty {
      hits = []
      return
    }
    do { hits = try db?.matches(PhotoQuery(query)) ?? [] } catch {
      hits = []
      self.error = error.localizedDescription
    }
  }

  @Published var error = ""
  @Published var analyzing = false
  @Published var cleaning = false
  @Published var trashMarks = Set<String>()
  @Published var confirm: CullRequest?
  @Published var moving = false
  var root: WatchRoot? { roots.first { $0.id == view.scope } }
  var name: String {
    view.folder.isEmpty
      ? root?.title ?? "打开图库" : URL(fileURLWithPath: view.folder).lastPathComponent
  }
  var reviewOrder = [PhotoFile]()
  var checkTask: Task<Void, Never>?
  private var generation = -1, epoch = UUID()
  private var retry = true
  private var seenAt = [PhotoFile: Date]()
  private var needsStable = Set<PhotoFile>()
  var busy: Bool { checkTask != nil || moving }
  func start(_ s: Studio) {
    studio = s
    s.watch.opened = { [weak self] id in self?.select(id) }
    db = s.watch.database()
    do {
      s.home = try db?.get(PhotoHome.self, "home")
      view = try db?.get(BrowserState.self, "view") ?? BrowserState()
      try s.restoreBatch()
      try refresh()
    } catch { self.error = error.localizedDescription }
  }
  func remember() {
    do { try db?.put(view, "view") } catch { self.error = error.localizedDescription }
  }
  func select(_ id: String, _ folder: String = "") {
    cancel()
    onlyRelated = false
    view = BrowserState(scope: id, folder: folder, even: view.even)
    peek = nil
    paired = false
    stopClean()
    files = []
    folders = []
    error = ""
    marks = [:]
    finished = []
    outputs = [:]
    remember()
    do { try refresh() } catch { self.error = error.localizedDescription }
  }
  func refresh() throws {
    guard let db else { return }
    roots = try db.roots()
    if root == nil { view = BrowserState(scope: roots.first?.id ?? "", even: view.even) }
    guard let root else {
      files = []
      folders = []
      cancel()
      return
    }
    let all = try db.folderItems(root)
    let dirs =
      root.isLR || root.isArchive
      ? [] : Array(Set(all.map { $0.url.deletingLastPathComponent().path })).sorted()
    if dirs != folders { folders = dirs }
    if !root.isLR && !dirs.isEmpty {
      if view.folder.isEmpty || !dirs.contains(view.folder) {
        view.folder = dirs.contains(root.path) ? root.path : dirs[0]
      }
    }
    let folder = view.folder
    if root.isArchive {
      let d = try db.dates()
      if d != dates { dates = d }
    }
    let list =
      (root.isLR || root.isArchive
      ? all : all.filter { $0.url.deletingLastPathComponent().path == folder })
      .sorted {
        let a = dates[$0.path] ?? ""
        let b = dates[$1.path] ?? ""
        if a != b { return a > b }
        return $0.title.localizedStandardCompare($1.title) == .orderedAscending
      }
    if files != list {
      let previous = Set(files)
      let current = Set(list)
      seenAt = seenAt.filter { current.contains($0.key) }
      needsStable.formIntersection(current)
      cancel()
      stopClean()
      files = list
      refreshMatches()
      if let peek, !list.contains(peek) {
        self.peek = nil
        paired = false
      }
      if !previous.isEmpty {
        for f in list where !previous.contains(f) {
          needsStable.insert(f)
          seenAt[f] = Date()
        }
      }
      (marks, finished) = try db.loadMarks(root.id)
      outputs = try db.editions(root.id)
      if !list.contains(where: { $0.path == view.focus }) { view.focus = list.first?.path ?? "" }
      remember()
    }
  }
  func matches(_ f: PhotoFile, _ shelf: Shelf) -> Bool {
    let m = marks[f.path] ?? ReviewMark()
    switch shelf {
    case .all: return true
    case .picks: return m.pick && !m.rejected
    case .rejects: return m.rejected
    case .candidates: return m.candidate && !finished.contains(f.path)
    case .finished: return finished.contains(f.path)
    }
  }
  func items(_ shelf: Shelf) -> [PhotoFile] { filtered.filter { matches($0, shelf) } }
  var related: [PhotoFile] {
    let known = Set(files.map(\.path))
    return filtered.filter { f in
      guard let m = marks[f.path], known.contains(m.partner) else { return false }
      return m.group == CullKind.identical.rawValue || m.group == CullKind.similar.rawValue
    }.sorted {
      let left = marks[$0.path]?.keeper ?? ""
      let right = marks[$1.path]?.keeper ?? ""
      if left != right { return left < right }
      if $0.path == left { return $1.path != left }
      if $1.path == right { return false }
      return $0.title.localizedStandardCompare($1.title) == .orderedAscending
    }
  }
  func seeRelated() {
    stopClean()
    onlyRelated = true
    view.row = nil
  }
  var visible: [PhotoFile] { onlyRelated ? related : items(view.shelf) }
  func shelf(_ shelf: Shelf) {
    onlyRelated = false
    stopClean()
    view.row = nil
    view.shelf = shelf
    remember()
  }
  func inspect(_ f: PhotoFile) {
    reviewOrder = visible
    focus(f)
    paired = onlyRelated
  }
  func focus(_ f: PhotoFile) {
    showVersion = nil
    view.row = nil
    view.focus = f.path
    peek = f
    remember()
  }
  func step(_ delta: Int) {
    guard let peek, let i = reviewOrder.firstIndex(of: peek),
      reviewOrder.indices.contains(i + delta)
    else { return }
    paired = false
    focus(reviewOrder[i + delta])
  }
  func change(_ input: [PhotoFile], _ decision: ReviewMark.Decision) {
    let list = input.filter { outputs[$0.path]?.isEmpty != false }
    guard let db, !moving else { return }
    var updated = marks
    do {
      try db.transaction {
        for f in list {
          var row = updated[f.path] ?? ReviewMark()
          row.decision = decision
          try db.put(row, "review", f)
          updated[f.path] = row
          if decision == .include || decision == .reject {
            try db.put(false, "done", f)
          }
        }
      }
      if decision == .include || decision == .reject { finished.subtract(list.map(\.path)) }
      marks = updated
    } catch { self.error = error.localizedDescription }
  }
  func toggle(_ f: PhotoFile) {
    if cleaning {
      if !trashMarks.insert(f.path).inserted { trashMarks.remove(f.path) }
      return
    }
    if marks[f.path]?.rejected == true {
      change([f], .restore)
    } else {
      change([f], matches(f, .candidates) ? .exclude : .include)
    }
  }
  var eligible: [PhotoFile] {
    visible.filter {
      cleaning ? canTrash($0) : marks[$0.path]?.rejected != true && !finished.contains($0.path)
    }
  }
  var selectedAll: Bool {
    !eligible.isEmpty
      && eligible.allSatisfy { cleaning ? trashMarks.contains($0.path) : matches($0, .candidates) }
  }
  func bulk(select: Bool) {
    if cleaning {
      trashMarks = select ? Set(eligible.map(\.path)) : []
      return
    }
    if !onlyRelated && view.shelf == .rejects { return }
    change(eligible, select ? .include : .exclude)
  }
  func cancel() {
    epoch = UUID()
    checkTask?.cancel()
    checkTask = nil
    status = ""
    analyzing = false
    retry = true
  }
  func tick(_ s: Studio) {
    let w = s.watch
    if !moving && (generation != w.generation || roots != w.scopes) {
      generation = w.generation
      do { try refresh() } catch { self.error = error.localizedDescription }
    }
    guard s.selectionModel == .local, s.importJob == nil, !w.paused, s.inGallery, !s.replaceBatch,
      !s.showService, !s.showHelp, !s.editorBusy, !s.assistant.working, !s.assistant.pending(in: s),
      !w.analyzing, !s.culler.busy, !busy,
      generation > 0, retry, !files.isEmpty, let root,
      !w.disconnected.contains(where: { $0.hasPrefix(root.title + " ·") }),
      !cleaning, files.contains(where: { marks[$0.path]?.reviewed != true })
    else { return }
    guard
      files.allSatisfy({ !needsStable.contains($0) || (seenAt[$0]?.timeIntervalSinceNow ?? 0) < -6 }
      )
    else { return }
    analyze(s)
  }
  func analyze(_ s: Studio) {
    guard s.selectionModel == .local else { return }
    let id = UUID()
    epoch = id
    let pendingDays = Set(
      files.lazy.filter { self.marks[$0.path]?.reviewed != true }.map { self.dates[$0.path] ?? "" })
    let list =
      root?.isArchive == true ? files.filter { pendingDays.contains(dates[$0.path] ?? "") } : files
    let inputs = list.map { CullInput(url: $0.url) }
    let byPath = Dictionary(uniqueKeysWithValues: list.map { ($0.path, $0) })
    let q = Qwen(key: s.apiKey)
    status = "检查重复与连拍"
    retry = false
    analyzing = true
    checkTask = Task {
      defer {
        if epoch == id {
          status = ""
          analyzing = false
          checkTask = nil
        }
      }
      do {
        let worker = Task.detached(priority: .utility) {
          try CullScan.scan(.lightroom("", inputs, 0))
        }
        let scan = try await withTaskCancellationHandler(
          operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        guard epoch == id else { return }
        try record(scan.groups, byPath, ai: false)
        let groups = scan.groups.compactMap { g -> CullGroup? in
          let new = g.photos.filter { marks[$0.id]?.reviewed != true }
          if new.isEmpty { return nil }
          if new.count == g.photos.count { return g }
          return CullGroup(new, kind: g.kind)
        }
        guard !groups.isEmpty else { return }
        status = "连接本机 Qwen4"
        try await s.makeReady(q)
        for group in groups {
          try Task.checkCancellation()
          guard epoch == id else { return }
          status = "初审 \(files.filter{marks[$0.path]?.reviewed==true}.count) / \(files.count)"
          let result = try await q.review(
            group, pending: [], preference: s.assistant.memory.context(.select))
          try Task.checkCancellation()
          guard epoch == id else { return }
          try record([result], byPath, ai: true)
        }
        if scan.skipped > 0 { self.error = "有 \(scan.skipped) 张暂时无法读取，可重试初审。" }
      } catch { if epoch == id && !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  private func record(_ groups: [CullGroup], _ photos: [String: PhotoFile], ai: Bool) throws {
    guard let db else { return }
    var updated = marks
    try db.transaction {
      for g in groups {
        for p in g.photos {
          guard let f = photos[p.id], p.unchanged, f.valid else { continue }
          var m = updated[p.id] ?? ReviewMark()
          if !ai || g.photos.count > 1 {
            m.partner = g.photos.first(where: { $0.id != p.id })?.id ?? ""
            m.group = g.kind.rawValue
            m.keeper = g.keeper ?? ""
            m.protection = p.protection ?? ""
          }
          if !m.reviewed {
            m.reason = g.explanation(p)
            let twin =
              m.group == CullKind.identical.rawValue && !m.keeper.isEmpty && m.keeper != p.id
            m.reject = twin || (ai && g.flagged.contains(p.id))
            m.pick =
              ai && !m.reject
              && (g.recommended.contains(p.id) || (g.kind == .identical && !g.recommended.isEmpty))
              && (m.keeper.isEmpty || m.keeper == p.id)
            m.reviewed = ai
            if ai, root?.isArchive == true {
              let labels = g.tags[p.id] ?? ""
              try db.indexPhoto(f, day: dates[p.id] ?? "", tags: labels.isEmpty ? m.reason : labels)
            }
          }
          if m.group == CullKind.identical.rawValue && !m.keeper.isEmpty && m.keeper != p.id {
            m.reject = true
            m.pick = false
          }
          if updated[p.id] != m {
            try db.put(m, "review", f)
            updated[p.id] = m
          }
        }
      }
    }
    marks = updated
    if ai && !query.isEmpty { refreshMatches() }
  }
  func repeatReview() {
    guard !moving else { return }
    error = ""
    cancel()
    studio?.watch.checkNow()
  }
  func stopClean() {
    cleaning = false
    trashMarks = []
    confirm = nil
  }
  func canTrash(_ f: PhotoFile) -> Bool {
    guard let m = marks[f.path], m.rejected, m.protection.isEmpty, m.keeper != f.path,
      m.keeper.isEmpty
        || files.contains(where: { $0.path == m.keeper && marks[$0.path]?.rejected != true }),
      root?.isLR == false
    else { return false }
    return true
  }
  func reviewTrash() {
    guard let db, let root, !root.isLR, !trashMarks.isEmpty, !moving else { return }
    let chosen = trashMarks
    let list = files
    let photos = list.filter { chosen.contains($0.path) }
    guard photos.count == chosen.count, photos.allSatisfy(canTrash) else {
      error = "保留组内至少一张。"
      return
    }
    do {
      for p in photos {
        if try db.managed(p) { throw StudioError("「\(p.title)」关联了 Lightroom，已保留。") }
        guard p.valid else { throw StudioError("原片已变化，请重新检查。") }
      }
      moving = true
      checkTask = Task {
        defer {
          moving = false
          checkTask = nil
        }
        do {
          let source = CullSource.folders([URL(fileURLWithPath: root.path)])
          let result = try await Task.detached(priority: .userInitiated) {
            try CullScan.scan(.lightroom("", list.map { CullInput(url: $0.url) }, 0))
          }.value
          guard chosen == trashMarks, list == files else { return }
          var groups = result.groups
          for i in groups.indices where groups[i].photos.count > 1 {
            groups[i].keeper =
              groups[i].photos.first(where: {
                !chosen.contains($0.id) && marks[$0.id]?.rejected != true
              })?.id
          }
          confirm = try CullRequest(source: source, groups: groups, marked: chosen)
        } catch { self.error = error.localizedDescription }
      }
    } catch { self.error = error.localizedDescription }
  }
  func trash(_ request: CullRequest) {
    guard confirm?.id == request.id, !moving, Set(request.items.map(\.id)) == trashMarks, let db
    else { return }
    for d in request.items {
      guard let f = files.first(where: { $0.path == d.id }), f.valid, canTrash(f),
        (try? db.managed(f)) == false
      else {
        error = "文件已变化或受图库管理，未移动。"
        confirm = nil
        return
      }
    }
    confirm = nil
    moving = true
    Task {
      defer {
        moving = false
        stopClean()
        studio?.watch.checkNow()
      }
      do {
        let result = try await Task.detached { try request.trash(unmanaged: true) }.value
        error = result.failures.joined(separator: " · ")
      } catch { self.error = error.localizedDescription }
    }
  }
}
