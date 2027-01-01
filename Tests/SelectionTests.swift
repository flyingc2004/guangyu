import AppKit
import SwiftUI

@main struct SelectionTests {
  @MainActor static func main() async {
    do { try await run() } catch {
      print("FAIL", error)
      exit(1)
    }
  }
  @MainActor static func run() async throws {
    #if MOCK_CLOUD
      let ui = CommandLine.arguments.contains("--screens")
      if ui { NSApplication.shared.setActivationPolicy(.accessory) }
      let fm = FileManager.default
      let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .resolvingSymlinksInPath()
      let bridge = root.appendingPathComponent("bridge")
      try fm.createDirectory(at: bridge, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: root) }
      let s = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
      s.start(root: bridge)
      s.timer?.invalidate()
      defer { s.stop() }
      s.inGallery = true
      let home = try s.prepareHome(in: root)
      let sheet = try sampleSheet()
      for i in 0..<14 {
        let rect = CGRect(x: (i % 4) * 384 + 2, y: (i / 4) * 256 + 2, width: 380, height: 252)
        let pic = sheet.cropping(to: rect)!
        try Engine.jpeg(pic).write(
          to: home.originals.appendingPathComponent("PRIVATE-CANARY-\(i).jpg"))
      }
      let g = s.gallery
      let a = s.assistant
      let db = g.db!
      try db.reconcile(home.root, LibrarySnapshot.read(home.root))
      g.select(home.root.id)
      let files = g.files
      precondition(files.count == 14 && s.selectionModel == .local)
      g.change([files[10]], .include)
      var locked = ReviewMark()
      locked.protection = "保护"
      g.marks[files[11].path] = locked
      try db.put(locked, "review", files[11])
      g.finished.insert(files[12].path)
      s.batch = EditBatch([files[13]], start: files[13].path, catalog: "")
      let original = SelectionFrame(s)
      a.record(PhotoTurn(question: "PRIVATE-CANARY", answer: "PRIVATE-CANARY"), s)
      s.selectionModel = .cloud
      precondition(a.history(s).isEmpty && s.model == .local)
      g.analyze(s)
      precondition(!g.analyzing)
      a.ask(s, "找几个月前拍的鲜花")
      precondition(!g.query.isEmpty && a.request == nil && !a.working)
      g.find("")
      let text = "VISIBLE-CANARY 推荐1张，优先情绪自然"
      func waitForRequest() async throws -> SelectionConsent {
        for _ in 0..<700 {
          if let item = a.request { return item }
          if !a.working { break }
          try await Task.sleep(nanoseconds: 30_000_000)
        }
        throw StudioError("请求未准备好 \(a.failure)")
      }
      func snap<Content: View>(_ content: Content, _ name: String, _ size: NSSize) async throws {
        guard ui else { return }
        let win = NSWindow(
          contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
          backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = NSHostingView(rootView: content)
        win.setContentSize(size)
        try await Task.sleep(nanoseconds: 400_000_000)
        let v = win.contentView!
        v.layoutSubtreeIfNeeded()
        win.display()
        let bitmap = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: "build/" + name + ".png"))
      }
      try await snap(Workspace(s: s), "cloud-grid", NSSize(width: 890, height: 630))
      a.ask(s, text)
      let consent = try await waitForRequest()
      precondition(
        consent.count == 2 && consent.number == 1 && consent.photos.count == 8
          && consent.pass.skipped == 4)
      precondition(
        !s.sendingSelection && consent.pass.files.count == 10 && SelectionFrame(s) == original)
      let omitted = Set(1...6)
      let chosen = try consent.prepare(omitted)
      precondition(
        chosen.files == [consent.photos[0], consent.photos[7]]
          && chosen.payload.items == [consent.previews[0], consent.previews[7]])
      precondition(
        !chosen.payload.prompt.contains("PRIVATE-CANARY")
          && chosen.payload.prompt.contains("VISIBLE-CANARY"))
      precondition(
        !chosen.payload.prompt.contains(root.path) && chosen.payload.prompt.contains("表情"))
      let empty = try? consent.prepare(Set(0...7))
      precondition(empty == nil)
      try await snap(
        SelectionReviewSheet(s: s, group: consent), "cloud-consent", NSSize(width: 674, height: 582)
      )
      a.stop()
      a.approveSelection(s, id: consent.id, omitted: [])
      precondition(!a.working && !s.sendingCloud)
      a.ask(s, text)
      let stale = try await waitForRequest()
      g.shelf(.picks)
      a.approveSelection(s, id: stale.id, omitted: [])
      precondition(!a.working && !s.sendingCloud && !a.failure.isEmpty && g.marks == original.marks)
      g.shelf(.all)
      a.failure = ""
      let ok =
        #"{"mode":"select","answer":"建议","p1":{"score":92,"decision":"pick","reason":"姿态有力","tags":"花卉"},"p2":{"score":46,"decision":"hold","reason":"背景较乱","tags":"海边"}}"#
      for bad in [
        ok.replacingOccurrences(of: "92", with: "true"),
        ok.replacingOccurrences(of: "46", with: "101"),
        ok.replacingOccurrences(of: "p2", with: "p3"), "{}",
      ] {
        let result = try? chosen.payload.decode(bad)
        precondition(result == nil)
      }
      let reply = try chosen.payload.decode(ok)
      var pass = consent.pass
      try pass.collect(reply, for: chosen.files)
      pass.offset = 8
      let next = try SelectionConsent(pass)
      precondition(next.count == 2 && next.number == 2 && next.photos.count == 2)
      try pass.collect(reply, for: next.photos)
      guard let plan = try pass.proposal(s) else { throw StudioError("缺少预览") }
      precondition(
        plan.changes.count == 4 && plan.cloud?.approved.count == 4 && plan.after.picks == 1)
      a.plan = plan
      a.ask(s, "推荐2张")
      precondition(
        a.request == nil && !a.working && a.plan?.after.picks == 2
          && a.plan?.cloud?.approved.count == 4)
      a.ask(s, "推荐1张")
      precondition(a.plan?.after.picks == 1)
      a.plan = plan
      a.open = true
      try await snap(Workspace(s: s), "cloud-proposal", NSSize(width: 1120, height: 764))
      precondition(SelectionFrame(s) == original)
      let last = plan.changes.last!.photo
      try db.put(locked, "review", last)
      do {
        try plan.commit(s)
        fatalError("stale row should be rejected")
      } catch {}
      let untouched = try db.get(ReviewMark.self, "review", plan.changes[0].photo)
      let missing = try db.matches(PhotoQuery("鲜花"))
      precondition(untouched == nil && missing.isEmpty && g.marks == original.marks)
      try db.run("DELETE FROM desk WHERE kind='review' AND path=?", [last.path])
      a.apply(s)
      let found = try db.matches(PhotoQuery("鲜花"))
      precondition(g.marks == plan.after.marks && found.count == 2 && a.lastChange != nil)
      precondition(
        g.marks[consent.photos[1].path] == nil && g.marks[files[10].path]?.decision == .include)
      a.apply(s, undo: true)
      let cleared = try db.matches(PhotoQuery("鲜花"))
      precondition(cleared.isEmpty && original == SelectionFrame(s))
      g.inspect(files[0])
      let single = try SelectionConsent(SelectionPass(s, text: "评价"))
      let packet = try single.prepare([]).payload
      let singleReply = try packet.decode(#"{"answer":"当前画面"}"#)
      precondition(single.photos == [files[0]] && singleReply.verdicts.isEmpty)
      g.peek = nil
      a.ask(s, text)
      _ = try await waitForRequest()
      let skipping = a.request!
      a.skipSelection(s, id: skipping.id)
      let skipped = try await waitForRequest()
      precondition(!s.sendingCloud && skipped.number == 2 && skipped.pass.answers.isEmpty)
      s.selectionModel = .local
      precondition(!a.working && a.request == nil && a.history(s).contains("PRIVATE-CANARY"))
      s.selectionModel = .cloud
      print(
        "PASS local-only search, consent scope, single photo, cancellation, privacy, schema, locked marks, batch cap, transaction rollback, search tags & undo"
      )
      if CommandLine.arguments.contains("--transport") {
        a.ask(s, text)
        let first = try await waitForRequest()
        a.approveSelection(s, id: first.id, omitted: omitted)
        precondition(s.sendingCloud && a.request == nil)
        let second = try await waitForRequest()
        precondition(
          !s.sendingCloud && g.marks == original.marks && second.number == 2 && a.plan == nil)
        a.approveSelection(s, id: first.id, omitted: [])
        precondition(a.request?.id == second.id && !s.sendingCloud)
        a.approveSelection(s, id: second.id, omitted: [])
        for _ in 0..<700 {
          if !a.working { break }
          try await Task.sleep(nanoseconds: 30_000_000)
        }
        guard
          a.plan?.cloud?.approved.count == 4 && !a.working && !s.sendingCloud
            && original == SelectionFrame(s)
        else { throw StudioError("未正确汇总 \(a.failure)") }
        print(
          "PASS isolated Codex CLI, two distinct approvals, first token cannot be replayed, preview only"
        )
      }
    #else
      fatalError("Compile with -D MOCK_CLOUD")
    #endif
  }
}
