import AppKit
import Foundation

@main struct CullTests {
  @MainActor static func main() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let src = root.appendingPathComponent("Test")
    let bin = root.appendingPathComponent("MockTrash")
    for directory in [src, bin] {
      try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }
    let image = try Picture(url: URL(fileURLWithPath: "Resources/coast.png"))
    let sample = try Engine.jpeg(image.image, edge: 600)
    let url = { (name: String) in src.appendingPathComponent(name) }
    try sample.write(to: url("01.jpg"))
    try sample.write(to: url("02.jpg"))
    try Engine.jpeg(image.image, edge: 530).write(to: url("03.jpg"))
    try Engine.jpeg(image.image, edge: 500).write(to: url("04.jpg"))
    let peak = try Picture(url: URL(fileURLWithPath: "Resources/peak.png"))
    let another = try Engine.jpeg(peak.image, edge: 520)
    try another.write(to: url("05.jpg"))
    try another.write(to: url("06.jpg"))
    try Data("test".utf8).write(to: url("05.ARW"))
    try Data("sidecar".utf8).write(to: url("06.xmp"))
    try fm.createSymbolicLink(at: url("07.jpg"), withDestinationURL: url("01.jpg"))
    let blank = CGContext(
      data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    blank.setFillColor(CGColor(gray: 0, alpha: 1))
    blank.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    try Engine.jpeg(blank.makeImage()!).write(to: url("08.jpg"))
    try fm.createDirectory(at: url("Archive.photoslibrary"), withIntermediateDirectories: true)
    try sample.write(to: url("Archive.photoslibrary/fake.jpg"))
    let source = CullSource.folders([src, src])
    let report = try CullScan.scan(source)
    print(
      "Scan", report.count, report.groups.map { ($0.kind.rawValue, $0.photos.map(\.name)) },
      report.protected, report.skipped)
    fflush(stdout)
    precondition(report.count == 7 && report.protected == 2)
    let identical = report.groups.first { $0.kind == .identical && $0.photos[0].name == "01.jpg" }!
    let similar = report.groups.first { $0.kind == .similar }!
    let suspect = report.groups.first { $0.kind == .suspect }!
    precondition(similar.photos.count == 2 && suspect.photos.first?.name == "08.jpg")
    let c = CullController()
    c.source = source
    c.report = report
    c.pick(identical)
    precondition(c.marked.isEmpty)
    let keep = identical.best!
    let other = identical.photos.first { $0.id != keep.id }!
    c.selectCategory(true)
    precondition(c.marked == [other.id] && c.confirm == nil)
    c.filter(.similar)
    c.selectCategory(true)
    let alternative = similar.photos.first { $0.id != similar.keeper }!
    precondition(c.marked == [other.id, alternative.id])
    c.selectCategory(true)
    c.filter(.suspect)
    c.selectCategory(true)
    precondition(c.marked == [other.id, alternative.id, suspect.photos[0].id])
    c.selectCategory(false)
    c.filter(.similar)
    c.selectCategory(false)
    precondition(c.marked == [other.id])
    c.pick(identical)
    c.prepare()
    c.selectCategory(false)
    precondition(c.confirm?.items.count == 1 && c.marked == [other.id])
    c.confirm = nil
    c.selectCategory(false)
    c.toggle(keep)
    precondition(c.marked.isEmpty)
    c.toggle(other)
    c.keep(other)
    precondition(c.marked.isEmpty)
    c.selectCategory(true)
    precondition(c.marked == [keep.id])
    c.selectCategory(false)
    var multi = report
    multi.groups.append(CullGroup(similar.photos, kind: .identical))
    multi.groups.removeAll { $0.kind == .similar }
    c.report = multi
    c.selectCategory(true)
    precondition(c.marked == [other.id, alternative.id])
    c.selectCategory(false)
    c.report = report
    print(
      "PASS whole category across groups, protections, keeper changes, other categories, frozen review"
    )
    let protected = report.groups.first { $0.photos.first?.name == "05.jpg" }!
    c.pick(protected)
    for p in protected.photos { c.toggle(p) }
    precondition(c.marked.isEmpty)
    precondition(
      (try? CullRequest(source: source, groups: report.groups, marked: [other.id, keep.id])) == nil)
    let request = try CullRequest(source: source, groups: report.groups, marked: [other.id])
    let mover = { (u: URL) in
      try fm.moveItem(at: u, to: bin.appendingPathComponent(u.lastPathComponent))
    }
    precondition((try? request.trash(unmanaged: false, move: mover)) == nil)
    let companion = other.url.deletingPathExtension().appendingPathExtension("xmp")
    try Data([1]).write(to: companion)
    let refused = try request.trash(unmanaged: true, move: mover)
    precondition(refused.done.isEmpty && other.unchanged)
    try fm.removeItem(at: companion)
    let moved = try request.trash(unmanaged: true, move: mover)
    precondition(moved.done == [other.id] && keep.unchanged)
    let dark = suspect.photos[0]
    let changed = try CullRequest(source: source, groups: report.groups, marked: [dark.id])
    try sample.write(to: dark.url, options: .atomic)
    let skipped = try changed.trash(unmanaged: true, move: mover)
    precondition(skipped.done.isEmpty)
    let link = try Lightroom(root: root.appendingPathComponent("Bridge"))
    defer { link.close() }
    try Data("115".utf8).write(to: link.file("cull-owner"))
    try Data("115\t1\n2\t0\t\(keep.id)\n3\t1\t\(dark.id)".utf8).write(
      to: link.file("cull-incoming"))
    try Data([1]).write(to: link.file("cull-115.alive"))
    let fromLR = try link.cullIncoming()!
    let lrReport = try CullScan.scan(fromLR)
    precondition(lrReport.count == 2 && lrReport.protected == 1)
    let lr = try CullRequest(source: fromLR, groups: lrReport.groups, marked: [keep.id])
    precondition((try? lr.trash(unmanaged: true, move: mover)) == nil)
    try link.selectInLR(lr)
    precondition(link.string(link.file("cull-115.request")) == lr.id.uuidString + "\n2")
    print(
      "PASS scan, companions, changed file, keeper, manual checks, mock Trash and Lightroom isolation"
    )
    let dbfile = root.appendingPathComponent("index/Library.sqlite3")
    let base = root.appendingPathComponent("Watch")
    let folder = base.appendingPathComponent("海边")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try sample.write(to: folder.appendingPathComponent("old.jpg"))
    let scope = WatchRoot(path: base.path, name: "拍摄")
    do {
      let db = try LibraryDB(file: dbfile)
      try db.add(scope)
      try db.reconcile(scope, try LibrarySnapshot.read(scope))
      let empty = try db.rows()
      let albums = try db.albums()
      precondition(empty.isEmpty && albums.contains("海边"))
    }
    let added = base.appendingPathComponent("insert.jpg")
    try sample.write(to: added)
    let db = try LibraryDB(file: dbfile)
    try db.reconcile(scope, try LibrarySnapshot.read(scope))
    let first = try db.rows()
    precondition(first.count == 1 && first[0].state == "waiting" && first[0].title == "insert.jpg")
    let matches = try db.possibleCopies(first[0])
    precondition(matches.count == 1 && matches[0].0.lastPathComponent == "old.jpg")
    try db.set(first[0], "suggested", album: "海边", note: "海面和灯塔")
    try db.reconcile(scope, try LibrarySnapshot.read(scope))
    let waiting = try db.rows()
    precondition(waiting.count == 1 && waiting[0].state == "suggested")
    try db.set(waiting[0], "filed", album: "海边")
    let filed = try db.rows("海边")
    precondition(filed.count == 2 && fm.fileExists(atPath: added.path))
    try another.write(to: added, options: .atomic)
    precondition((try? db.set(filed.first { $0.path == added.path }!, "filed", album: "旧")) == nil)
    try db.reconcile(scope, try LibrarySnapshot.read(scope))
    let modified = try db.rows()
    precondition(modified.count == 1 && modified[0].state == "waiting")
    let preserved = try db.rows("海边")
    precondition(preserved.count == 2 && modified[0].assigned == "海边")
    try db.set(modified[0], "ignored")
    let ignored = try db.rows()
    precondition(ignored.isEmpty)
    try fm.moveItem(at: added, to: bin.appendingPathComponent("insert.jpg"))
    try db.reconcile(scope, try LibrarySnapshot.read(scope))
    let removed = try db.rows()
    precondition(removed.isEmpty)
    for n in 1...22 { try sample.write(to: base.appendingPathComponent("IMG-\(n).jpg")) }
    try db.reconcile(scope, try LibrarySnapshot.read(scope))
    let fresh = try db.rows()
    precondition(fresh.count == 22)
    for (i, row) in fresh.prefix(21).enumerated() {
      try db.set(row, "suggested", album: i < 19 ? "海边" : "人像", note: "测试")
    }
    let pending = try db.rows()
    var selection = AlbumSelection()
    selection.category = "海边"
    selection.selectAll(pending)
    precondition(selection.picked.count == 19 && selection.picked.allSatisfy { $0.album == "海边" })
    let picked = selection.picked.first!
    selection.toggle(picked)
    precondition(selection.picked.count == 18)
    selection.toggle(picked)
    selection.query = picked.title
    precondition(selection.picked.isEmpty)
    selection.selectAll(pending)
    precondition(selection.picked == [picked])
    selection.query = ""
    selection.category = "人像"
    selection.selectAll(pending)
    precondition(selection.picked.count == 2)
    let portraits = selection.filtered(pending)
    let snapshot = AlbumPlan(rows: portraits)
    try db.set(portraits[1], "suggested", album: "人像修订")
    precondition((try? db.fileSelection(snapshot)) == nil)
    let unchanged = try db.rows("人像")
    precondition(unchanged.isEmpty)
    let newRows = try db.rows()
    selection.retain(newRows)
    precondition(selection.picked.count == 1)
    let plan = AlbumPlan(rows: newRows)
    precondition(plan.skipped == 1 && plan.entries.count == 21)
    try db.fileSelection(plan)
    let ocean = try db.rows("海边")
    precondition(ocean.count == 20)
    let stale = AlbumPlan(rows: ocean, destination: "风景")
    try db.fileSelection(AlbumPlan(rows: [ocean.last!], destination: "新分组"))
    precondition((try? db.fileSelection(stale)) == nil)
    let rolledBack = try db.rows("风景")
    precondition(rolledBack.isEmpty)
    let albumRows = try db.rows("海边")
    try db.fileSelection(AlbumPlan(rows: albumRows, destination: "风景"))
    let updated = try db.rows("风景")
    precondition(updated.count == 19 && updated.allSatisfy { $0.current })
    print(
      "PASS AI category selection (19/22), filename filtering, partial deselection, bulk filing, rollback on changed records"
    )
    let collection = WatchRoot(path: "/Mock/Test.lrcat", name: "风景", collection: "22")
    let list = link.file(collection.id + ".watch")
    try Data("22\t/Mock/Test.lrcat\n\(keep.id)\nend".utf8).write(to: list)
    let lrData = try LibrarySnapshot.read(collection, manifest: list)
    precondition(lrData.files.count == 1)
    try db.add(collection)
    try db.reconcile(collection, lrData)
    try db.remove(collection)
    try db.remove(scope)
    let emptyCount = try db.count()
    precondition(emptyCount == 0 && keep.unchanged)
    print(
      "PASS SQLite initial snapshot, relaunch, add, confirm, modify, stale suggestion, remove, LR membership, stop watching"
    )
    precondition(
      (try? LibraryAdvice.parse(
        #"{"album":"new","newName":"../文件夹","reason":"x","quality":"review"}"#, choices: [])) == nil
    )
    precondition((try? Qwen.decodeReview(#"{"best":"999"}"#, photos: similar.photos)) == nil)
    if CommandLine.arguments.contains("--local") {
      let s = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
      defer { s.stop() }
      let q = Qwen()
      do {
        try await s.makeReady(q)
        let review = try await q.review(similar, pending: [])
        precondition(review.reviewed && review.notes.count == 2 && review.best != nil)
        print("PASS Qwen4", review.best!.name, review.notes.values.joined(separator: " | "))
        fflush(stdout)
        let advice = try await q.classify(sample, choices: ["海边", "人像", "室内静物"])
        print("PASS Qwen4 album", advice.category, advice.reason)
      } catch {
        print("FAIL local", error.localizedDescription)
        s.stop()
        exit(1)
      }
    }
  }
}
