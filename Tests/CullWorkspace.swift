import AppKit
import ImageIO
import SwiftUI

@main struct ArchiveTests {
  @MainActor static func main() async {
    do { try await test() } catch {
      print("FAIL", error)
      exit(1)
    }
  }
  @MainActor static func test() async throws {
    let fm = FileManager.default
    let ui = CommandLine.arguments.contains("--screens")
    if ui { NSApplication.shared.setActivationPolicy(.accessory) }
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    let old = tmp.appendingPathComponent("光屿")
    let source = tmp.appendingPathComponent("input")
    let bridge = tmp.appendingPathComponent("test")
    for dir in [old, source, bridge] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: tmp) }
    let sample = URL(fileURLWithPath: "Resources/coast.png")
    let legacy = old.appendingPathComponent("before.jpg")
    try fm.copyItem(at: sample, to: legacy)
    let full = try sampleSheet()
    let cal = Calendar(identifier: .gregorian)
    let prior = cal.date(byAdding: .month, value: -3, to: Date())!
    let y = cal.component(.year, from: prior)
    let m = cal.component(.month, from: prior)
    func make(_ url: URL, _ i: Int, _ day: Int) throws {
      let box = CGRect(x: (i % 4) * 384 + 2, y: (i / 4) * 256 + 2, width: 380, height: 252)
      let writer = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
      let date = String(format: "%04d:%02d:%02d 12:34:56", y, m, day)
      let props = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]]
      CGImageDestinationAddImage(writer, full.cropping(to: box)!, props as CFDictionary)
      guard CGImageDestinationFinalize(writer) else { throw StudioError("fixture") }
    }
    var s = Studio(sample: sample)
    s.start(root: bridge)
    s.timer?.invalidate()
    s.inGallery = true
    defer { s.stop() }
    func snap(_ name: String) async throws {
      if !ui { return }
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1120, height: 725), styleMask: [.borderless],
        backing: .buffered, defer: false)
      w.appearance = NSAppearance(named: .darkAqua)
      w.contentView = NSHostingView(rootView: Workspace(s: s))
      let v = w.contentView!
      try await Task.sleep(nanoseconds: 350_000_000)
      v.layoutSubtreeIfNeeded()
      w.display()
      let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
      v.cacheDisplay(in: v.bounds, to: r)
      try r.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/\(name).png"))
    }
    guard s.home == nil, s.gallery.files.isEmpty, s.userCatalog.isEmpty else {
      throw StudioError("no old state")
    }
    try await snap("new-empty")
    let home = try s.prepareHome(in: tmp)
    guard home.folder.lastPathComponent == "光屿 2", home.valid else {
      throw StudioError("legacy collision")
    }
    for i in 0...6 { try make(source.appendingPathComponent("frame\(i).jpg"), i, i < 4 ? 14 : 15) }
    try fm.copyItem(at: sample, to: source.appendingPathComponent("no-date.png"))
    let other = tmp.appendingPathComponent("frame1.jpg")
    try make(other, 11, 14)
    let files = [source, other]
    let a = try PhotoImport.run(files, into: home) { _, _ in }
    let b = try PhotoImport.run(files, into: home) { _, _ in }
    guard a.added == 9, a.undated == 1, b.skipped == 9, b.failed == 0,
      fm.fileExists(atPath: other.path), fm.fileExists(atPath: legacy.path)
    else { throw StudioError("import \(a) \(b)") }
    guard (try? PhotoImport.candidates([tmp], into: home)) == nil else {
      throw StudioError("ancestor accepted")
    }
    let db = s.gallery.db!
    s.watch.tick(s)
    while s.watch.busy { try await Task.sleep(nanoseconds: 20_000_000) }
    s.watch.paused = true
    s.gallery.tick(s)
    guard s.gallery.files.count == 9,
      s.gallery.files.allSatisfy({ $0.path.hasPrefix(home.originals.path + "/") }),
      s.gallery.files.contains(where: { $0.title == "frame1-2.jpg" }),
      s.gallery.files.contains(where: { $0.path.contains("日期待确认") })
    else { throw StudioError("one home \(s.gallery.files.count) \(s.gallery.error)") }
    let query = "帮我找几个月前拍的一组鲜花"
    let hits = PhotoQuery(query)
    guard hits.terms == ["鲜花"], hits.from.count == 10 else {
      throw StudioError("parse \(hits.terms)")
    }
    for (i, f) in s.gallery.files.enumerated() {
      let day = s.gallery.dates[f.path] ?? ""
      let tags = i == 0 ? "烟花,城市,暗调" : i == 1 ? "日落,海岸" : "玫瑰,花卉,逆光,红色"
      try db.indexPhoto(f, day: day, tags: tags)
      var m = ReviewMark()
      m.reviewed = true
      m.pick = i == 1 || i == 4
      m.reject = i == 2
      try db.put(m, "review", f)
      s.gallery.marks[f.path] = m
    }
    guard try db.matches(hits).count == 6, try db.matches(PhotoQuery("鲜花")).count == 7,
      try db.matches(PhotoQuery("三个月前的夕阳")).count == 1,
      try db.matches(PhotoQuery("上个月")).isEmpty
    else { throw StudioError("search \(try db.matches(hits).count)") }
    try await snap("new-gallery")
    s.assistant.ask(s, query)
    guard s.gallery.filtered.count == 6, s.gallery.query == query, !s.assistant.working else {
      throw StudioError("chat search")
    }
    try await snap("new-search")
    guard s.flight == nil, s.batch == nil, !s.link!.exists("desk.request") else {
      throw StudioError("search started handoff")
    }
    let expected = s.gallery.items(.candidates)
    guard expected.count == 1 else { throw StudioError("selection leaked") }
    s.beginBatch(launch: false)
    guard s.batch?.photos == expected, s.flight == nil else { throw StudioError("wrong subset") }
    s.stop()
    s = Studio(sample: sample)
    s.start(root: bridge)
    s.timer?.invalidate()
    s.inGallery = true
    s.gallery.find(query)
    guard s.home == home, s.batch?.photos == expected, s.gallery.filtered.count == 6 else {
      throw StudioError("restart")
    }
    let gone = try s.gallery.filtered.first.map { f in
      try fm.moveItem(at: f.url, to: tmp.appendingPathComponent("offline.jpg"))
      return f
    }
    try db.reconcile(home.root, LibrarySnapshot.read(home.root))
    guard let gone, try !db.matches(hits).contains(gone.path) else {
      throw StudioError("stale result")
    }
    print(
      "PASS clean start, same-name collision, EXIF and unknown day, dedup import, no old images, search by chat and month, persistent hits, isolated candidate handoff, invalidation"
    )
    if CommandLine.arguments.contains("--local-sample") {
      let q = Qwen()
      try await s.makeReady(q)
      let report = try CullScan.scan(.folders([source]))
      let group = try await q.review(
        CullGroup([report.groups[0].photos[0]], kind: .other), pending: [])
      guard let tags = group.tags.first?.value, !tags.isEmpty else {
        throw StudioError("no Qwen tags")
      }
      print("PASS local Qwen generated keywords in review", tags)
    }
  }
}
