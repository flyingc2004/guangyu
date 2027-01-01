import AppKit
import SwiftUI

@MainActor final class LibraryWatch: ObservableObject {
  @Published private(set) var scopes = [WatchRoot]()
  @Published private(set) var inbox = [WatchRow]()
  @Published private(set) var albums = [String]()
  @Published private(set) var filed = [WatchRow]()
  @Published var selectedAlbum = "" { didSet { if oldValue != selectedAlbum { refresh() } } }
  @Published private(set) var total = 0
  @Published var status = ""
  @Published var warning = ""
  @Published var paused = false
  @Published var analyzing = false
  @Published var disconnected = [String]()
  private(set) var store: LibraryDB?
  @Published private(set) var generation = 0
  var opened: ((String) -> Void)?
  func database() -> LibraryDB? {
    initialize()
    return store
  }
  private weak var link: Lightroom?
  private var next = Date.distantPast
  private var stable = [String: (String, Date)]()
  private var task: Task<Void, Never>?
  private var online = Set<String>()
  private var initialized = false
  var busy: Bool { task != nil }
  var activeRows: [WatchRow] { selectedAlbum.isEmpty ? inbox : filed }
  func start(link: Lightroom?, file: URL) {
    guard !initialized else { return }
    self.link = link
    initialized = true
    guard FileManager.default.fileExists(atPath: file.path) else {
      location = file
      return
    }
    location = file
    initialize()
  }
  private var location: URL?
  private func initialize() {
    guard store == nil else { return }
    do {
      store = try LibraryDB(file: location ?? LibraryDB.location)
      refresh()
      try sendRegistration()
    } catch { warning = error.localizedDescription }
  }
  func stop() {
    task?.cancel()
    task = nil
    initialized = false
  }
  func refresh() {
    guard let store else { return }
    do {
      let newRoots = try store.roots()
      let newInbox = try store.rows()
      let newAlbums = try store.albums()
      let n = try store.count()
      if newRoots != scopes { scopes = newRoots }
      if newInbox != inbox { inbox = newInbox }
      if newAlbums != albums { albums = newAlbums }
      if n != total { total = n }
      if !selectedAlbum.isEmpty && !albums.contains(selectedAlbum) {
        selectedAlbum = ""
        return
      }
      let saved = selectedAlbum.isEmpty ? [] : try store.rows(selectedAlbum)
      if filed != saved { filed = saved }
    } catch { warning = error.localizedDescription }
  }
  func choose() {
    let dialog = NSOpenPanel()
    dialog.canChooseFiles = false
    dialog.canChooseDirectories = true
    dialog.allowsMultipleSelection = true
    dialog.message = "登记目录及子文件夹。只初审当前文件夹，新增照片在本机分析。"
    dialog.prompt = "打开图库"
    if dialog.runModal() == .OK {
      for url in dialog.urls {
        let folder = url.standardizedFileURL.resolvingSymlinksInPath()
        guard CullScan.permitted(folder), folder.path != "/",
          (try? folder.resourceValues(forKeys: [.isPackageKey]).isPackage) == false
        else {
          warning = "请选择普通照片文件夹。"
          continue
        }
        if let known = scopes.first(where: { !$0.isLR && $0.path == folder.path }) {
          opened?(known.id)
          checkNow()
        } else {
          add(WatchRoot(path: folder.path, name: folder.lastPathComponent))
        }
      }
    }
  }
  func add(_ root: WatchRoot) {
    initialize()
    guard let store else { return }
    do {
      try store.add(root)
      refresh()
      opened?(root.id)
      paused = false
      try sendRegistration()
      next = .distantPast
    } catch { warning = error.localizedDescription }
  }
  func remove(_ root: WatchRoot) {
    do {
      try store?.remove(root)
      refresh()
      try sendRegistration()
      if scopes.isEmpty {
        status = ""
        stable.removeAll()
        disconnected = []
      }
    } catch { warning = error.localizedDescription }
  }
  func change(_ row: WatchRow, to state: String, album: String = "") {
    do {
      try store?.set(
        row, state, album: album, note: state == "filed" ? row.note : "", review: row.review)
      refresh()
      if state == "waiting" {
        stable[row.id] = nil
        next = .distantPast
      }
    } catch { warning = error.localizedDescription }
  }
  func fileSelection(_ plan: AlbumPlan) -> Bool {
    guard let store else { return false }
    do {
      try store.fileSelection(plan)
      refresh()
      warning = "已归类 \(plan.entries.count) 张，原文件位置未变。"
      return true
    } catch {
      refresh()
      warning = "本次批量归类未写入。" + error.localizedDescription
      return false
    }
  }
  func checkNow() {
    if paused {
      paused = false
      do { try sendRegistration() } catch { warning = error.localizedDescription }
    }
    next = .distantPast
  }
  func setPaused() {
    paused.toggle()
    if paused { task?.cancel() } else { checkNow() }
    do { try sendRegistration() } catch { warning = error.localizedDescription }
  }
  private func sendRegistration() throws {
    guard let link, link.current else { return }
    let lines =
      paused
      ? [] : scopes.filter(\.isLR).map { [$0.id, $0.collection, $0.path].joined(separator: "\t") }
    let file = link.file("watch.tsv")
    if lines.isEmpty && !link.exists("watch.tsv") { return }
    try Data(lines.joined(separator: "\n").utf8).write(to: file, options: .atomic)
  }
  // Only Lightroom's explicit "关注当前收藏夹" menu can propose new collections.
  func receive() -> [WatchRoot] {
    guard let link, link.current, let text = link.string(link.file("watch-add.tsv")) else {
      return []
    }
    try? FileManager.default.removeItem(at: link.file("watch-add.tsv"))
    return text.split(separator: "\n").compactMap { row in
      let fields = row.components(separatedBy: "\t")
      guard fields.count == 3, UInt64(fields[0]) != nil, fields[1].hasPrefix("/"),
        LibraryAdvice.validName(fields[2])
      else { return nil }
      return WatchRoot(path: fields[1], name: fields[2], collection: fields[0])
    }
  }
  func tick(_ studio: Studio) {
    guard initialized, studio.importJob == nil, !paused, task == nil, !scopes.isEmpty, let store
    else { return }
    if next <= Date() {
      let roots = scopes
      task = Task {
        defer {
          task = nil
          status = ""
          next = Date().addingTimeInterval(12)
        }
        var offline = [String]()
        var available = Set<String>()
        for root in roots {
          if Task.isCancelled { return }
          status = "检查变化 · " + root.title
          let manifest = link?.file(root.id + ".watch")
          if root.isArchive && studio.home?.valid != true {
            offline.append("图库离线 · 请检查光屿原片目录")
            continue
          }
          let known =
            root.isArchive
            ? Dictionary(
              uniqueKeysWithValues: ((try? store.folderItems(root)) ?? []).map {
                ($0.path, $0.version)
              }) : [:]
          let worker = Task.detached(priority: .utility) {
            try LibrarySnapshot.read(root, manifest: manifest, known: known)
          }
          do {
            let data = try await withTaskCancellationHandler(
              operation: { try await worker.value }, onCancel: { worker.cancel() })
            try Task.checkCancellation()
            try store.reconcile(root, data)
            available.insert(root.id)
            if !data.complete { offline.append(root.title + " · 部分文件离线") }
          } catch is CancellationError { return } catch {
            offline.append(root.title + " · " + error.localizedDescription)
          }
        }
        online = available
        disconnected = offline
        refresh()
        generation += 1
        noteStable()
      }
      return
    }
    guard !scopes.contains(where: { $0.isArchive }), !studio.gallery.analyzing,
      !studio.assistant.working, !studio.editorBusy,
      !studio.culler.busy, !studio.showService,
      !studio.showSave,
      !studio.showReplace, let row = readyForAI()
    else { return }
    let q = Qwen(key: studio.apiKey)
    analyzing = true
    status = "Qwen4 正在归类 · " + row.title
    let names = Array(
      ([row.assigned].filter { !$0.isEmpty } + albums.filter { $0 != row.assigned }).prefix(100))
    let possible = (try? store.possibleCopies(row)) ?? []
    task = Task {
      defer {
        task = nil
        analyzing = false
        status = ""
        stable[row.id] = nil
      }
      do {
        let (jpg, duplicate) = try await Task.detached(priority: .utility) {
          () throws -> (Data, String?) in
          guard row.current else { throw StudioError("等待文件稳定。") }
          let jpeg = try Engine.jpeg(Picture(url: row.url, limit: 768).image, edge: 768)
          if !possible.isEmpty, let digest = try? CullScan.hash(row.url) {
            for (url, signature) in possible where LibrarySnapshot.signature(url) == signature {
              if (try? CullScan.hash(url)) == digest && LibrarySnapshot.signature(url) == signature
              {
                return (jpeg, url.lastPathComponent)
              }
            }
          }
          return (jpeg, nil)
        }.value
        try Task.checkCancellation()
        try await studio.makeReady(q)
        try Task.checkCancellation()
        let suggestion = try await q.classify(jpg, choices: names)
        try Task.checkCancellation()
        let note = (duplicate.map { "发现相同文件「" + $0 + "」，请在查重与选片中核对。\n" } ?? "") + suggestion.reason
        try store.set(
          row, "suggested", album: suggestion.category, note: note,
          review: suggestion.review || duplicate != nil)
      } catch {
        if !Task.isCancelled && row.current {
          try? store.set(row, "failed", note: error.localizedDescription)
        }
      }
      refresh()
    }
  }
  func noteStable(now: Date = Date()) {
    var records = [String: (String, Date)]()
    for row in inbox where row.state == "waiting" && online.contains(row.scope) {
      if let prior = stable[row.id], prior.0 == row.version {
        records[row.id] = prior
      } else {
        records[row.id] = (row.version, now)
      }
    }
    stable = records
  }
  func readyForAI(now: Date = Date()) -> WatchRow? {
    inbox.first { row in
      guard row.state == "waiting", online.contains(row.scope), let (version, at) = stable[row.id],
        version == row.version, now.timeIntervalSince(at) >= 6
      else { return false }
      return row.current
    }
  }
}
