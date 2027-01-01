import Foundation

struct SelectionIntent: Codable {
  enum Picks: String, Codable { case keep, fewer, more, replace }
  enum Rejects: String, Codable { case keep, more, fewer }
  var picks: Picks = .keep
  var rejects: Rejects = .keep
  var pickTotal = -1
  var rejectTotal = -1
  var criteria = ""
  var answer = ""
  var changes: Bool { picks != .keep || rejects != .keep || pickTotal >= 0 || rejectTotal >= 0 }

  // Check explicit constraints in a proposed edit. Never turn an answer into an operation.
  func respecting(_ question: String) -> Self {
    guard changes else { return self }
    let compact = question.filter { !$0.isWhitespace }
    var result = self
    func has(_ pattern: String) -> Bool {
      compact.range(of: pattern, options: .regularExpression) != nil
    }
    func number(_ subject: String) -> Int? {
      let pattern =
        subject
        + #"(?:总数|数量)?(?:缩减到|减少到|增加到|控制在|改为|减到|降到|到|为|只留|只要|保留|留|选|前)?[0-9]{1,6}(?=张|幅|$|，|。|,)"#
      guard let range = compact.range(of: pattern, options: .regularExpression) else { return nil }
      return Int(compact[range].filter(\.isNumber))
    }
    if has(#"不要|别再|不想|不必|不用|无需|能否|[?？]"#) { return self }
    if has(#"推荐(张数|数量|数)?(保持)?不变"#) {
      result.picks = .keep
      result.pickTotal = -1
    } else if let n = number("推荐") {
      result.pickTotal = n
    } else if has(#"推荐(再|更|稍微|略)?少|少推荐|减少推荐"#) {
      result.picks = .fewer
      result.pickTotal = -1
    } else if has(#"推荐(再|更|稍微|略)?多|多推荐|增加推荐"#) {
      result.picks = .more
      result.pickTotal = -1
    }
    if has(#"淘汰(张数|数量|数)?(保持)?不变"#) {
      result.rejects = .keep
      result.rejectTotal = -1
    } else if let n = number("淘汰") {
      result.rejectTotal = n
    } else if has(#"淘汰(再|更|稍微|略)?多|多淘汰|增加淘汰"#) {
      result.rejects = .more
      result.rejectTotal = -1
    } else if has(#"淘汰(再|更|稍微|略)?少|少淘汰|减少淘汰"#) {
      result.rejects = .fewer
      result.rejectTotal = -1
    }
    return result
  }

  // Only unambiguous quantity-only follow-ups can reuse a previous visual judgement.
  // Anything about subject, style, quality or composition goes back to the model.
  static func quantityFollowUp(_ text: String, rule: String) -> Self? {
    let clean = text.filter { !$0.isWhitespace }
    let clauses = clean.split(whereSeparator: { "，,。；;！!".contains($0) })
    guard !clauses.isEmpty else { return nil }
    var intent = Self(criteria: rule)
    for clause in clauses {
      let part = String(clause)
      if part.range(
        of:
          #"^(?:请|再|把)?(?:只|就)?(?:推荐|留|保留|选|推荐数|推荐数量|淘汰数|淘汰数量|淘汰)?(?:数|总数|数量)?(?:再)?(?:少到|多到|减少到|缩减到|减到|增加到|改为|降到|到|控制在|只留|留|为|前)?[0-9]{1,6}(?:张|幅)(?:吧)?$"#,
        options: .regularExpression) != nil,
        let n = Int(part.filter(\.isNumber))
      {
        if part.contains("淘汰") { intent.rejectTotal = n } else { intent.pickTotal = n }
      } else if ["再少一点", "推荐再少一点", "再少点", "少推荐一些", "推荐更少", "推荐少一点"].contains(part) {
        intent.picks = .fewer
      } else if ["再多一点", "推荐再多一点", "再多点", "多推荐一些", "推荐更多", "推荐多一点"].contains(part) {
        intent.picks = .more
      } else if ["淘汰更多", "多淘汰一些", "多淘汰点", "淘汰再多一点"].contains(part) {
        intent.rejects = .more
      } else if ["淘汰更少", "少淘汰一些", "少淘汰点", "淘汰再少一点"].contains(part) {
        intent.rejects = .fewer
      } else if !["推荐不变", "推荐数量不变", "淘汰不变", "淘汰数量不变", "其他不变"].contains(part) {
        return nil
      }
    }
    return intent.changes ? intent : nil
  }

  static func decode(_ reply: String) throws -> Self {
    let json = try ModelReply.object(reply)
    guard
      let value = try? JSONDecoder().decode(
        Self.self, from: JSONSerialization.data(withJSONObject: json)),
      (-1...1_000_000).contains(value.pickTotal), (-1...1_000_000).contains(value.rejectTotal),
      value.criteria.count <= 400, (1...1500).contains(value.answer.count)
    else { throw StudioError("没读懂这次选片要求。可以直接说想推荐多少张。") }
    return value
  }
}

struct SelectionFrame: Equatable {
  let scope: String, folder: String
  let files: [PhotoFile]
  var marks: [String: ReviewMark]
  let fixed: Set<String>

  @MainActor init(_ s: Studio) {
    let g = s.gallery
    scope = g.view.scope
    folder = g.searchKey
    files = g.filtered
    marks = g.marks
    fixed = g.finished.union(s.batch?.photos.map(\.path) ?? [])
  }
  func reviewable(_ f: PhotoFile) -> Bool {
    let m = marks[f.path] ?? ReviewMark()
    return m.decision == .auto && !fixed.contains(f.path) && m.protection.isEmpty
  }
  func mutable(_ f: PhotoFile) -> Bool {
    guard let m = marks[f.path] else { return false }
    return m.reviewed && m.decision == .auto && !fixed.contains(f.path) && m.protection.isEmpty
  }
  var eligible: [PhotoFile] { files.filter(mutable) }
  var picks: Int { files.filter { marks[$0.path].map { $0.pick && !$0.rejected } == true }.count }
  var rejects: Int { files.filter { marks[$0.path]?.rejected == true }.count }
  var waiting: Int { files.filter { marks[$0.path]?.reviewed != true }.count }
  var stats: String { "共 \(files.count) 张，AI 推荐 \(picks) 张，淘汰 \(rejects) 张，未初审 \(waiting) 张" }
}

struct SelectionChange: Identifiable {
  let photo: PhotoFile
  let before: ReviewMark
  let after: ReviewMark
  var id: String { photo.path }
  var label: String {
    if after.rejected { return before.rejected ? "维持淘汰" : "标为淘汰" }
    if after.pick && before.pick { return "保留推荐" }
    if !before.pick && !before.rejected && !after.pick { return "留档" }
    if after.pick { return "加入推荐" }
    return before.rejected ? "恢复留档" : "移出推荐"
  }
}

struct SelectionPlan {
  let before: SelectionFrame
  let after: SelectionFrame
  let changes: [SelectionChange]
  let rule: String
  let visual: Bool
  let scores: [String: Int]
  let contextID: Int
  var cloud: CloudChanges? = nil
  var summary: String {
    "AI 推荐 \(before.picks) → \(after.picks)　淘汰 \(before.rejects) → \(after.rejects)"
  }

  // Apply follow-ups against the last preview while keeping the original for validation and undo.
  static func make(
    original: SelectionFrame, base: SelectionFrame, intent: SelectionIntent,
    scores: [String: Int], visual: Bool, contextID: Int = 0, cloud: CloudChanges? = nil
  ) throws -> Self {
    let pool = base.eligible.filter { cloud?.approved.contains($0) ?? true }
    guard !pool.isEmpty, pool.allSatisfy({ (0...100).contains(scores[$0.path] ?? -1) }) else {
      throw StudioError("没有完整的评分，已保留当前选择。")
    }
    let sorted = pool.sorted { left, right in
      let a = scores[left.path]!
      let b = scores[right.path]!
      if a != b { return a > b }
      // Prefer the existing recommendation on a tie.
      return base.marks[left.path]?.pick == true && base.marks[right.path]?.pick != true
    }
    let oldPicks = Set(pool.filter { base.marks[$0.path]!.pick && !base.marks[$0.path]!.reject })
    let oldRejects = Set(pool.filter { base.marks[$0.path]!.reject })
    let protectedPicks = cloud == nil ? base.picks - oldPicks.count : 0
    let protectedRejects = cloud == nil ? base.rejects - oldRejects.count : 0
    let eligiblePicks = sorted.filter { f in
      let m = base.marks[f.path]!
      return !m.reject && (m.keeper.isEmpty || m.keeper == f.path)
    }
    var picks = oldPicks
    var rejects = oldRejects
    if intent.picks != .keep || intent.pickTotal >= 0 {
      var n = oldPicks.count
      if intent.pickTotal >= 0 {
        n = max(0, intent.pickTotal - protectedPicks)
      } else if intent.picks == .fewer {
        n = oldPicks.count / 2
      } else if intent.picks == .more {
        n += max(1, oldPicks.count / 2)
      } else if intent.picks == .replace && n == 0 {
        n = eligiblePicks.filter { scores[$0.path]! >= 75 }.count
      }
      if intent.picks == .replace {
        picks = Set(eligiblePicks.prefix(n))
      } else if n <= oldPicks.count {
        picks = Set(sorted.filter(oldPicks.contains).prefix(n))
      } else {
        picks.formUnion(eligiblePicks.filter { !oldPicks.contains($0) }.prefix(n - oldPicks.count))
      }
    }
    if intent.rejects != .keep || intent.rejectTotal >= 0 {
      let increment = max(1, Int((Double(pool.count) * 0.1).rounded()))
      let n =
        intent.rejectTotal >= 0
        ? max(0, intent.rejectTotal - protectedRejects)
        : intent.rejects == .more ? rejects.count + increment : rejects.count / 2
      if n > rejects.count {
        let weakest = sorted.reversed().filter { f in
          let m = base.marks[f.path]!
          return !picks.contains(f) && !m.reject && m.keeper != f.path
            && (m.keeper.isEmpty || base.marks[m.keeper]?.rejected == false)
            && (intent.rejectTotal >= 0 || scores[f.path]! < 65)
        }
        rejects.formUnion(weakest.prefix(n - rejects.count))
      } else if n < rejects.count {
        let restore = sorted.filter { f in
          guard oldRejects.contains(f) else { return false }
          let m = base.marks[f.path]!
          return m.group != CullKind.identical.rawValue
        }
        rejects.subtract(restore.prefix(rejects.count - n))
      }
    }
    var result = base
    var edits = [SelectionChange]()
    for f in pool {
      guard var m = base.marks[f.path] else { continue }
      let previous = original.marks[f.path] ?? ReviewMark()
      m.pick = picks.contains(f)
      m.reject = rejects.contains(f)
      if previous != m {
        edits.append(SelectionChange(photo: f, before: previous, after: m))
      }
      result.marks[f.path] = m
    }
    return Self(
      before: original, after: result, changes: edits, rule: intent.criteria, visual: visual,
      scores: scores, contextID: contextID, cloud: cloud)
  }

  @MainActor func commit(_ s: Studio, undo: Bool = false) throws {
    let g = s.gallery
    let expected = undo ? after : before
    let target = undo ? before : after
    let conflict = StudioError("文件夹、手选或精修状态有变化。请按当前照片重新筛选。")
    guard let db = g.db, s.inGallery, !g.busy, !g.cleaning, g.confirm == nil,
      !changes.isEmpty, SelectionFrame(s) == expected,
      undo || cloud?.matches(g) != false
    else { throw conflict }
    var updated = g.marks
    try db.transaction {
      for edit in changes {
        let f = edit.photo
        let next = target.marks[f.path]
        let allowed =
          cloud.map { $0.approved.contains(f) && expected.reviewable(f) } ?? expected.mutable(f)
        guard allowed, f.valid, (next?.decision ?? .auto) == .auto,
          undo || next?.reject != true || next?.keeper != f.path,
          try db.get(ReviewMark.self, "review", f) == expected.marks[f.path],
          try db.get(Bool.self, "done", f) != true
        else { throw conflict }
        if let row = cloud?.index[f.path] {
          guard try db.searchWords(f) == (undo ? row.after : row.before) else { throw conflict }
          try db.storeWords(f, day: row.day, words: undo ? row.before : row.after)
        }
        if let next {
          try db.put(next, "review", f)
        } else if undo && cloud != nil {
          try db.run(
            "DELETE FROM desk WHERE kind='review' AND path=? AND version=?", [f.path, f.version])
        } else {
          throw conflict
        }
        updated[f.path] = next
      }
    }
    g.marks = updated
  }
}
