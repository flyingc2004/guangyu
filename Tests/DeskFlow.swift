import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Uses a private index, generated contact sheet and an isolated file-based reply stub.
// Neither production Lightroom nor any cloud client is started in this suite.
@main struct DeskFlow {
  @MainActor static func main() async {
    do { try await run() } catch {
      print("FAIL", error)
      exit(1)
    }
  }
  @MainActor static func run() async throws {
    let ui = CommandLine.arguments.contains("--screens")
    if ui { NSApplication.shared.setActivationPolicy(.accessory) }
    let fm = FileManager.default
    let top = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    let home = try PhotoHome.create(in: top)
    let src = home.originals
    try fm.createDirectory(at: home.catalogFolder, withIntermediateDirectories: false)
    try Data("stub".utf8).write(to: home.catalog)
    let other = top.appendingPathComponent("东京夜景")
    let bridge = top.appendingPathComponent("bridge")
    for dir in [src, other, bridge] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: top) }
    let sheet = try sampleSheet()
    for i in 0..<13 {
      let box = CGRect(x: (i % 4) * 384 + 2, y: (i / 4) * 256 + 2, width: 380, height: 252)
      let pic = sheet.cropping(to: box)!
      try Engine.jpeg(pic).write(
        to: (i == 12 ? other : src).appendingPathComponent("coast\(i).jpg"))
    }
    let sample = URL(fileURLWithPath: "Resources/coast.png")
    if CommandLine.arguments.contains("--local-sample") {
      let s = Studio(sample: sample)
      defer { s.stop() }
      let report = try CullScan.scan(.folders([other]))
      let q = Qwen()
      try await s.makeReady(q)
      let group = try await q.review(report.groups[0], pending: [])
      guard group.reviewed else { throw StudioError("未得到初审结果") }
      print(
        "PASS real local Qwen4, one generated sample, reviewed", group.notes.count, "recommended",
        group.recommended.count)
      return
    }
    let file = bridge.appendingPathComponent("test-index.sqlite3")
    let root = WatchRoot(path: src.path, name: "湘南海岸")
    let second = WatchRoot(path: other.path, name: "东京夜景")
    do {
      let before = try LibraryDB(file: file)
      try before.add(root)
      try before.add(second)
      try before.reconcile(root, LibrarySnapshot.read(root))
      try before.reconcile(second, LibrarySnapshot.read(second))
      try before.run("DROP TABLE desk")
      try before.run("PRAGMA user_version=0")
    }
    var s = Studio(sample: sample)
    s.start(root: bridge)
    s.timer?.invalidate()
    defer { s.stop() }
    let g = s.gallery
    let db = g.db!
    guard g.files.count == 12, try db.count() == 13, g.roots.count == 2,
      try fm.contentsOfDirectory(atPath: bridge.path).contains(where: { $0.hasPrefix("v2-") })
    else { throw StudioError("升级失败") }
    s.home = home
    try db.put(home, "home")
    let files = g.files
    for (i, f) in files.enumerated() {
      var m = ReviewMark()
      m.pick = [0, 2, 4, 6, 7].contains(i)
      m.reject = i > 9
      m.reviewed = true
      m.reason = "侧光勾出人物的轮廓，海面亮部仍有层次。"
      if i < 2 { m.partner = files[1 - i].path }
      g.marks[f.path] = m
      try db.put(m, "review", f)
    }
    s.inGallery = true
    let win =
      ui
      ? NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1210, height: 784), styleMask: [.borderless],
        backing: .buffered, defer: false) : nil
    if let win {
      win.contentView = NSHostingView(rootView: Workspace(s: s))
      win.appearance = NSAppearance(named: .darkAqua)
    }
    func snap(_ name: String, light: Bool = false) async throws {
      guard let win, let view = win.contentView else { return }
      win.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
      win.setContentSize(light ? NSSize(width: 890, height: 620) : NSSize(width: 1210, height: 784))
      try await Task.sleep(nanoseconds: 500_000_000)
      view.layoutSubtreeIfNeeded()
      win.display()
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/desk-" + name + ".png"))
    }
    try await snap("grid")
    if ui {
      let a = s.assistant
      let start = SelectionFrame(s)
      let scores = Dictionary(
        uniqueKeysWithValues: files.enumerated().map { ($0.element.path, 96 - $0.offset * 8) })
      a.plan = try SelectionPlan.make(
        original: start, base: start,
        intent: .init(picks: .fewer, rejects: .more, criteria: "优先人物的情绪和动作瞬间。"), scores: scores,
        visual: false)
      a.record(PhotoTurn(question: "推荐少一点，多淘汰一些，保留有情绪的瞬间。", answer: "优先人物的情绪和动作瞬间。"), s)
      a.open = true
      try await snap("chat")
      a.clear(s)
      a.open = false
      let pref = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 474, height: 340), styleMask: [.borderless],
        backing: .buffered, defer: false)
      pref.appearance = NSAppearance(named: .darkAqua)
      let view = NSHostingView(
        rootView: TasteSheet(memory: a.memory, initial: .select, seed: "人像优先选表情自然的，连拍只留最有情绪的一张"))
      pref.contentView = view
      pref.setContentSize(view.fittingSize)
      try await Task.sleep(nanoseconds: 200_000_000)
      view.layoutSubtreeIfNeeded()
      pref.display()
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: bitmap)
      try bitmap.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/desk-taste.png"))
    }
    g.view.even = true
    try await snap("day", light: true)
    g.view.even = false
    g.inspect(files[0])
    g.paired = true
    try await snap("pair")
    g.peek = nil
    guard g.items(.candidates).count == 5 else { throw StudioError("初审数量") }
    g.toggle(files[2])
    g.toggle(files[6])
    g.toggle(files[1])
    guard g.items(.candidates).count == 4 else { throw StudioError("手选") }
    g.shelf(.picks)
    g.bulk(select: true)
    guard g.items(.candidates).count == 6 else { throw StudioError("整类") }
    g.toggle(files[2])
    g.toggle(files[6])
    g.shelf(.all)
    let more = src.appendingPathComponent("added.jpg")
    try fm.copyItem(at: other.appendingPathComponent("coast12.jpg"), to: more)
    try db.reconcile(root, LibrarySnapshot.read(root))
    try g.refresh()
    guard g.files.count == 13, g.items(.candidates).count == 4,
      g.marks[files[2].path]?.decision == .exclude
    else { throw StudioError("重扫后手选") }
    print(
      "PASS migration, persisted roots, 5 - 2 + 1 = 4, entire shelf, new file preserved decisions.")
    let first = files[0]
    let next = files[1]
    s.beginBatch(launch: false)
    guard s.batch?.photos.count == 4, s.currentFile == first else {
      throw StudioError("冻结候选 " + g.error)
    }
    g.toggle(files[3])
    guard s.batch?.photos.count == 4 else { throw StudioError("批次被改写") }
    s.draft = Draft(.demonstration, origin: "本机样片测试")
    s.render()
    try await Task.sleep(nanoseconds: 250_000_000)
    try await snap("edit")
    try await snap("compact", light: true)
    s.change(1)
    s.slider(\Tune.ev).wrappedValue = 0.4
    s.change(0)
    guard s.draft.active.tune.ev == 0 && s.draft.options[1].tune.ev == 0.4 else {
      throw StudioError("两版调色")
    }
    s.refs = [Reference(photo: try Picture(url: next.url))]
    s.prompt = "调整暗部"
    s.sliding(true)
    for i in 1...10 { s.slider(\Tune.ev).wrappedValue = Double(i) / 100 }
    s.sliding(false)
    let goal = s.draft.active.edits
    s.openEdit(next)
    s.openEdit(first)
    guard s.prompt == "调整暗部", s.draft.active.edits == goal, s.refs.count == 1 else {
      throw StudioError("切图恢复")
    }
    s.stop()
    s = Studio(sample: sample)
    s.start(root: bridge)
    s.timer?.invalidate()
    s.inGallery = true
    guard s.gallery.items(.candidates).count == 5, s.batch?.photos.count == 4 else {
      throw StudioError("重启")
    }
    s.resumeDesk(launch: false)
    guard s.currentFile == first, s.draft.active.edits == goal, !s.canFinish else {
      throw StudioError("草稿恢复")
    }
    print(
      "PASS frozen batch, separate adjustments, offline edit, switch and restart including reference."
    )
    let link = s.link!
    func put(_ key: String, _ str: String) throws {
      try Data(str.utf8).write(to: link.file(key), options: .atomic)
    }
    func online(_ owner: String = home.id) throws {
      try put(
        "desk.ready",
        "catalog\t\(home.catalog.path)\nprotocol\t4\nversion\t0.5.0\nowner\t\(owner)\n")
    }
    try put("desk.ready", "catalog\t/old.lrcat\nprotocol\t4\nversion\t0.5.0\n")
    s.pollDesk(link)
    s.approveTarget()
    guard !link.exists("catalog.request"), s.flight == nil else { throw StudioError("旧目录不可绑定") }
    try online("")
    s.pollDesk(link)
    guard s.userCatalog.isEmpty, s.flight == nil else { throw StudioError("目录确认") }
    s.approveTarget()
    guard let binding = link.dict("catalog.request"), binding["owner"] == home.id else {
      throw StudioError("binding request " + s.catalogIssue)
    }
    try fm.removeItem(at: link.file("catalog.request"))
    try put(
      s.bindingID + ".reply",
      "id\t\(s.bindingID)\ndone\tyes\ncatalog\t\(home.catalog.path)\nowner\t\(home.id)\n")
    s.pollDesk(link)
    guard s.flight == nil, s.userCatalog == home.catalog.path else {
      throw StudioError("no transfer without marker")
    }
    try online()
    let scale = CGContext(
      data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0, space: Engine.rgb,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

    func service(_ t: DeskTicket, block: Bool = false, short: Bool = false) throws {
      let req = link.dict("desk.request")!
      guard req["id"] == t.id, req["path"] == t.item.path, req["catalog"] == home.catalog.path,
        req["owner"] == home.id
      else { throw StudioError("请求错配") }
      var msg =
        "id\t\(t.id)\nkey\t\(t.key)\nkind\t\(t.kind)\nrevision\t\(t.revision)\ncatalog\t\(t.catalog)\nowner\t\(home.id)\nsource\t\(t.key)\n"
      if t.kind == "finish" {
        guard req["copy"] != nil, req["ev"] == nil else {
          throw StudioError("finish should not edit")
        }
        if short {
          try fm.copyItem(at: t.item.url, to: link.file(t.id + ".jpg"))
        } else {
          scale.draw(
            try Picture(url: t.item.url).image, in: CGRect(x: 0, y: 0, width: 3000, height: 2000))
          let rendered = try Engine.jpeg(scale.makeImage()!, edge: 3000)
          try rendered.write(to: link.file(t.id + ".jpg"))
        }
        msg += "copy\t\(req["copy"]!)\nverified\tyes\nfull\tyes\nwidth\t3000\nheight\t2000\n"
      } else if t.kind != "import" {
        try fm.copyItem(at: t.item.url, to: link.file(t.id + ".jpg"))
      }
      if t.kind == "proof" { msg += "copy\t\(files.firstIndex(of:t.item)!+10)\nverified\tyes\n" }
      msg += block ? "blocked\tyes\nerror\t对比度发生变化\n" : "done\tyes\n"
      try fm.removeItem(at: link.file("desk.request"))
      try put(t.id + ".reply", msg)
    }
    s.delayedUntil = .distantPast
    for kind in ["import", "base", "proof"] {
      s.pollDesk(link)
      guard let t = s.flight, t.kind == kind, t.item == first else {
        throw StudioError("请求顺序 " + kind + " " + s.deskCaption)
      }
      if kind == "proof" {
        s.slider(\Tune.ev).wrappedValue = 0.7
        s.openEdit(next)
      }
      try service(t)
      s.pollDesk(link)
    }
    guard s.proof == nil, s.currentFile == next, !s.proofCache.contains(first) else {
      throw StudioError("过期显影")
    }
    s.openEdit(first)
    s.delayedUntil = .distantPast
    s.pollDesk(link)
    guard let last = s.flight, last.kind == "proof", last.item == first,
      let ev = link.dict("desk.request")?["ev"], Double(ev) == s.draft.active.edits.ev,
      link.dict("desk.request")?["copy"] == "10"
    else { throw StudioError("更新副本") }
    try service(last)
    s.pollDesk(link)
    try await Task.sleep(nanoseconds: 300_000_000)
    guard s.canFinish else { throw StudioError("最新显影 " + s.deskCaption) }
    s.gallery.dates[first.path] = "2026-10-20"
    s.finishEdit()
    guard let cut = s.flight, cut.kind == "finish", s.finalizing == first, s.currentFile == first,
      !s.canFinish
    else { throw StudioError("early finish " + s.message) }
    try service(cut, short: true)
    s.pollDesk(link)
    guard s.currentFile == first, !s.gallery.finished.contains(first.path), s.canFinish,
      s.finalizing == nil
    else { throw StudioError("preview leaked into final") }
    s.finishEdit()
    guard let export1 = s.flight else { throw StudioError("retry " + s.message) }
    try service(export1)
    s.pollDesk(link)
    guard let v1 = s.gallery.outputs[first.path]?.first, v1.file.valid, v1.width == 3000,
      v1.height == 2000,
      v1.file.path.hasSuffix("成片/2026/10/20/coast0.jpg"), first.valid,
      s.gallery.rendition(first) == v1.file
    else { throw StudioError("missing final " + s.message) }
    guard s.currentFile == next, s.gallery.finished.contains(first.path) else {
      throw StudioError("自动下一张")
    }
    s.slider(\Tune.ev).wrappedValue = 0.5
    s.delayedUntil = .distantPast
    for kind in ["import", "base", "proof"] {
      s.pollDesk(link)
      guard let t = s.flight, t.kind == kind else { throw StudioError("第二张待核对") }
      try service(t, block: kind == "proof")
      s.pollDesk(link)
    }
    guard !s.canFinish, s.activeRecord?.blocked == true, s.draft.active.tune.ev == 0.5 else {
      throw StudioError("手调冲突")
    }
    print(
      "PASS catalog approval, stale proof ignored, latest only, correct copy, finish-next and blocked edit."
    )
    s.retryDesk(next)
    try put("desk.ready", "catalog\t/wrong.lrcat\nprotocol\t4\nversion\t0.5.0\n")
    s.pollDesk(link)
    guard s.flight == nil, !s.canFinish else { throw StudioError("目录切换保护") }
    try online()
    // Simulate the host's current copy matching the previous approved state again.
    for _ in 0..<40 {
      s.delayedUntil = .distantPast
      s.pollDesk(link)
      if let ticket = s.flight {
        try service(ticket)
        s.pollDesk(link)
      }
      if let r = s.activeRecord, r.revision == 0 { s.persistEdit(force: true) }
      if s.canFinish { s.finishEdit() }
      if s.batch == nil { break }
      try await Task.sleep(nanoseconds: 75_000_000)
    }
    guard s.batch == nil, s.inGallery, s.gallery.finished.count == 4,
      s.gallery.view.shelf == .finished
    else { throw StudioError("整批回到已精修 " + s.deskCaption) }
    print("PASS wrong catalog blocked, recheck, all four finished, returns to finished shelf.")
    let homeDB = s.gallery.db!
    for file in s.gallery.files { try homeDB.indexPhoto(file, day: "2026-10-20", tags: "海岸") }
    s.assistant.ask(s, "只搜索已精修的海边照片")
    guard s.gallery.filtered.count == 4, s.gallery.view.shelf == .finished else {
      throw StudioError("finished search")
    }
    s.gallery.find("")
    s.gallery.shelf(.finished)
    if ui { win?.contentView = NSHostingView(rootView: Workspace(s: s)) }
    try await snap("completed")
    s.gallery.inspect(first)
    try await snap("edition")
    s.gallery.showVersion = 0
    guard s.gallery.viewed(first) == nil else { throw StudioError("original hidden") }
    s.gallery.peek = nil
    s.beginBatch(launch: false, redo: first)
    guard s.batch?.photos == [first], s.currentFile == first else {
      throw StudioError("redo subset")
    }
    s.slider(\Tune.ev).wrappedValue = 0.25
    for _ in 0..<22 {
      s.delayedUntil = .distantPast
      s.pollDesk(link)
      if let ticket = s.flight {
        try service(ticket)
        s.pollDesk(link)
      }
      if s.canFinish { s.finishEdit() }
      if s.batch == nil { break }
      try await Task.sleep(nanoseconds: 90_000_000)
    }
    guard s.batch == nil, let versions = s.gallery.outputs[first.path], versions.count == 2,
      let v2 = versions.last, v2.file.title == "coast0-v02.jpg", v1.file.valid, v2.file.valid,
      v2.revision > v1.revision, v2.settings != v1.settings, s.gallery.rendition(first) == v2.file,
      try s.gallery.db!.editions(root.id)[first.path] == versions
    else { throw StudioError("version history " + s.message) }
    for type in [UTType.png, .tiff] {
      let bytes = try FinishedWriter.encode(v2, format: type)
      guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
        CGImageSourceGetType(src) as String? == type.identifier
      else { throw StudioError("format") }
    }
    s.stop()
    s = Studio(sample: sample)
    s.start(root: bridge)
    s.timer?.invalidate()
    guard s.gallery.outputs[first.path] == versions, s.gallery.files.count == 13,
      s.gallery.rendition(first) == v2.file
    else { throw StudioError("history restore") }
    print(
      "PASS reject undersized export, retry, 3000x2000 JPEG, re-edit v02, retain v01, original switch, separate TIFF and PNG, restart, no duplicate gallery rows."
    )
  }
}
