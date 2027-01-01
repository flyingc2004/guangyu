import Foundation

@main struct AssistantTests {
  @MainActor static func main() async {
    do { try await run() } catch {
      print("FAIL", error)
      exit(1)
    }
  }
  @MainActor static func run() async throws {
    let fm = FileManager.default
    let top = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    let src = top.appendingPathComponent("samples")
    let bridge = top.appendingPathComponent("bridge")
    for path in [src, bridge] {
      try fm.createDirectory(at: path, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: top) }
    let sheet = try sampleSheet()
    let reasons = [
      "人物回望，眼神有张力，背景干净", "表情与上一帧相近，闭眼且主体严重失焦", "运动跃起的顶点，主体清晰，留白简洁", "大面积遮挡面部，表情过渡，构图凌乱",
      "人物与海岸有呼应，构图层次鲜明", "普通游客记录，光线平淡", "背影与波浪形成剪影，构图独特", "路人挡住主体，画面严重倾斜", "前景干扰，构图拥挤",
      "与前一张重复且更弱，神态僵硬", "海浪与人物轮廓", "纪实场景",
    ]
    let large = CommandLine.arguments.contains("--folder-sample")
    for i in reasons.indices {
      let box = CGRect(x: (i % 4) * 384 + 2, y: (i / 4) * 256 + 2, width: 380, height: 252)
      try Engine.jpeg(sheet.cropping(to: box)!).write(
        to: src.appendingPathComponent("test\(i).jpg"))
    }
    if large {
      for i in reasons.count..<175 {
        try fm.copyItem(
          at: src.appendingPathComponent("test\(i % 12).jpg"),
          to: src.appendingPathComponent("test\(i).jpg"))
      }
    }
    let s = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
    s.start(root: bridge)
    s.timer?.invalidate()
    defer { s.stop() }
    s.inGallery = true
    let g = s.gallery
    let a = s.assistant
    let db = g.db!
    let root = WatchRoot(path: src.path, name: "test")
    try db.add(root)
    try db.reconcile(root, LibrarySnapshot.read(root))
    g.select(root.id)
    let files = g.files
    precondition(files.count == (large ? 175 : reasons.count))
    for (i, f) in files.enumerated() {
      var mark = ReviewMark()
      mark.reviewed = true
      mark.pick = i < (large ? 109 : 8)
      mark.reject = large && i == 174
      mark.reason = reasons[i % reasons.count]
      if large {
        g.marks[f.path] = mark
        try db.put(mark, "review", f)
        continue
      }
      if i == 8 { mark.decision = .include }
      if i == 9 { mark.decision = .exclude }
      g.marks[f.path] = mark
      try db.put(mark, "review", f)
    }
    if large {
      let initial = SelectionFrame(s)
      let start = Date()
      a.ask(s, "我觉得还是整体筛选过多，推荐更少，淘汰更多。只推荐 30 张，优先有情绪的瞬间。")
      for _ in 0..<1800 {
        if !a.working { break }
        try await Task.sleep(nanoseconds: 200_000_000)
      }
      guard !a.working, let p = a.plan, p.after.picks == 30, p.after.rejects > 1,
        SelectionFrame(s) == initial
      else { throw StudioError("175 simulation \(a.failure) \(a.plan?.summary ?? "no preview")") }
      let again = Date()
      a.ask(s, "再少到 20 张，淘汰数量不变")
      guard !a.working, let refined = a.plan, refined.after.picks == 20,
        refined.after.rejects == p.after.rejects,
        refined.scores == p.scores, SelectionFrame(s) == initial
      else { throw StudioError("score reuse") }
      print(
        "PASS quantity follow-up with existing scores", refined.summary,
        Int(Date().timeIntervalSince(again) * 1000), "ms")
      a.apply(s)
      guard g.items(.picks).count == 20 else { throw StudioError("large apply") }
      a.apply(s, undo: true)
      guard SelectionFrame(s) == initial else { throw StudioError("large undo") }
      print(
        "PASS 175 synthetic review entries", p.summary, "seconds",
        Int(Date().timeIntervalSince(start)))
      return
    }
    g.finished.insert(files[10].path)
    try db.put(true, "done", files[10])
    s.batch = EditBatch([files[11]], start: files[11].path, catalog: "")
    let original = SelectionFrame(s)
    precondition(original.eligible.count == 8)
    precondition(
      PhotoSkill.rules(.select).contains("决定性瞬间") && PhotoSkill.rules(.edit).contains("肤色"))
    precondition(!PhotoSkill.rules(.select).contains("肤色"))
    var finished = DevelopRecord()
    finished.draft = SavedDraft(
      value: Draft(.demonstration, origin: "private test"), undo: [], mode: .one, refs: [],
      prompt: "PRIVATE PROMPT")
    finished.finished = 1
    finished.verified = 1
    finished.revision = 1
    try db.put(finished, "develop", files[10])
    let book = TasteBook(
      entries: [.init(task: .select, note: "更关注决定性瞬间"), .init(task: .edit, note: "私有调色偏好测试")],
      useHistory: true)
    precondition(a.memory.save(book))
    let loaded = PhotoMemory()
    loaded.open(db)
    precondition(
      loaded.book == book && loaded.context(.select).contains("手选（当时初审）")
        && !loaded.context(.select).contains("私有调色"))
    precondition(a.gradingText(s).contains("私有调色"))
    precondition(a.gradingText(s).contains("冷暖 18") && !a.gradingText(s).contains("PRIVATE PROMPT"))
    s.model = .cloud
    s.prompt = "只发这个"
    precondition(a.gradingText(s) == s.prompt)
    s.model = .local
    print("PASS skill scopes, explicit memory round trip, decision context, cloud isolation")
    if CommandLine.arguments.contains("--local-sample") {
      func waitForAnswer() async throws {
        for _ in 0..<1200 {
          if !a.working { break }
          try await Task.sleep(nanoseconds: 200_000_000)
        }
        if a.working || !a.failure.isEmpty { throw StudioError("local test " + a.failure) }
        print("Qwen", a.threads[a.key(s)]?.last?.answer ?? "")
      }
      a.ask(s, "整体筛选过多，可以推荐更少，淘汰更多，优先保留有情绪的瞬间。")
      try await waitForAnswer()
      guard let p = a.plan, p.after.picks < 8, p.after.rejects > 0, SelectionFrame(s) == original
      else { throw StudioError("收紧标准失败") }
      a.ask(s, "再少一点，只推荐 2 张，淘汰数量不变")
      try await waitForAnswer()
      guard let p2 = a.plan, p2.after.picks == 2, p2.after.rejects == p.after.rejects else {
        throw StudioError("追问失败")
      }
      a.apply(s)
      guard g.items(.picks).count == 2, g.items(.candidates).contains(files[8]) else {
        throw StudioError("应用失败")
      }
      a.apply(s, undo: true)
      guard SelectionFrame(s) == original else { throw StudioError("撤销失败") }
      a.ask(s, "AI 推荐和待精修有什么区别？")
      try await waitForAnswer()
      guard a.plan == nil else { throw StudioError("问答触发筛选") }
      g.inspect(files[0])
      a.ask(s, "你怎么看这张照片的构图？")
      try await waitForAnswer()
      let values = try await Qwen().rank(
        Array(files.prefix(4)), frame: original, criteria: "关注画面情绪",
        context: PhotoSkill.rules(.select), visual: true)
      s.inGallery = false
      s.prompt = "保留暖色，暗部稍微淡一点"
      let packet = try Packet(
        photo: s.photo, refs: [], mode: .one, text: a.gradingText(s), last: nil)
      let pair = try await Qwen().analyze(packet, alreadyChecked: true)
      guard pair.valid else { throw StudioError("local grading with memory failed") }
      print("PASS two valid local grades with user preferences and previous choices")
      print(
        "PASS local conversation, follow-up, apply and undo, discussion and visual ranking", values)
      return
    }
    let scores = Dictionary(
      uniqueKeysWithValues: files.enumerated().map { ($0.element.path, 100 - $0.offset * 12) })
    precondition(SelectionIntent.quantityFollowUp("再少到 20 张，淘汰数量不变", rule: "")?.pickTotal == 20)
    precondition(SelectionIntent.quantityFollowUp("只推荐20张，优先有故事感的", rule: "") == nil)
    precondition(SelectionIntent.quantityFollowUp("不要淘汰更多", rule: "") == nil)
    let choice = SelectionIntent(picks: .fewer, rejects: .more)
    let both = SelectionIntent(picks: .fewer, rejectTotal: 0).respecting("推荐更少，淘汰更多")
    precondition(both.rejects == .more && both.rejectTotal == -1)
    let specific = choice.respecting("只推荐 12 张，淘汰数量不变")
    precondition(
      specific.pickTotal == 12 && specific.rejects == .keep && specific.rejectTotal == -1)
    precondition(!SelectionIntent().respecting("推荐更少，淘汰更多是什么意思").changes)
    let proposal = try SelectionPlan.make(
      original: original, base: original, intent: choice, scores: scores, visual: false)
    precondition(
      proposal.after.picks == 4 && proposal.after.rejects == 1 && SelectionFrame(s) == original)
    let followup = try SelectionPlan.make(
      original: original, base: proposal.after, intent: .init(picks: .fewer, pickTotal: 2),
      scores: scores, visual: false)
    precondition(followup.after.picks == 2 && followup.after.rejects == 1)
    a.plan = followup
    a.apply(s)
    precondition(
      g.items(.picks).count == 2 && g.items(.candidates).count == 3 && g.items(.rejects).count == 1)
    a.apply(s, undo: true)
    precondition(SelectionFrame(s) == original && a.failure.isEmpty)
    let before = try db.get(ReviewMark.self, "review", files[4])
    let stale = followup.changes.last!.photo
    var external = g.marks[stale.path]!
    external.decision = .include
    try db.put(external, "review", stale)
    do {
      try followup.commit(s)
      throw StudioError("unexpected stale write")
    } catch let e as StudioError where e.message.contains("手选") {}
    let after = try db.get(ReviewMark.self, "review", files[4])
    precondition(before == after && SelectionFrame(s) == original)
    g.change([files[0]], .exclude)
    a.plan = proposal
    a.apply(s)
    precondition(!a.failure.isEmpty && g.marks[files[0].path]?.decision == .exclude)
    precondition((try? Qwen.readScores(#"{"p1":true}"#, count: 1)) == nil)
    precondition((try? Qwen.readScores(#"{"p1":101}"#, count: 1)) == nil)
    precondition((try? Qwen.readScores(#"{"p1":89}"#, count: 2)) == nil)
    precondition(a.memory.save(TasteBook()))
    loaded.open(db)
    precondition(loaded.book.entries.isEmpty && !loaded.book.useHistory)
    print(
      "PASS preview, refinement, protected hand picks, batch, finished, apply, undo, stale rollback, invalid scores and forget"
    )
  }
}
