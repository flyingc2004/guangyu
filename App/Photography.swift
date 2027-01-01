import Foundation

enum PhotoTask: String, Codable, CaseIterable {
  case select = "选片"
  case edit = "精修"
}

enum PhotoSkill {
  static let file = "Skills/guangyu-photography/SKILL.md"
  static let document: String = {
    let bundle = Bundle.main
    let url =
      bundle.bundleURL.pathExtension == "app"
      ? bundle.resourceURL?.appendingPathComponent(file)
      : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(file)
    guard let url else { return "" }
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }()
  static func rules(_ task: PhotoTask) -> String {
    document.components(separatedBy: "\n## ").dropFirst()
      .first(where: { $0.hasPrefix(task.rawValue + "\n") })?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }
}

struct TasteBook: Codable, Equatable {
  struct Entry: Codable, Equatable, Identifiable {
    var id = UUID()
    var task: PhotoTask
    var note: String
  }
  var entries: [Entry] = []
  var useHistory = false
}

extension LibraryDB {
  // Read the original choices on demand. Never build a second index of private photos.
  func examples(_ task: PhotoTask) throws -> [String] {
    switch task {
    case .select:
      let rows = try run(
        """
        SELECT value FROM desk d WHERE kind='review' AND json_extract(value,'$.decision')<>'auto'
        AND EXISTS(SELECT 1 FROM files f WHERE f.path=d.path AND f.version=d.version)
        ORDER BY rowid DESC LIMIT 16
        """)
      return Array(
        rows.compactMap { row -> String? in
          guard let m = try? JSONDecoder().decode(ReviewMark.self, from: Data(row[0].utf8)),
            !m.reason.isEmpty
          else { return nil }
          let action: String
          switch m.decision {
          case .include: action = "手选"
          case .exclude: action = "移出待精修"
          case .reject: action = "手动淘汰"
          case .restore: action = "恢复留档"
          case .auto: return nil
          }
          return action + "（当时初审）" + m.reason.prefix(80)
        }.prefix(8))
    case .edit:
      let rows = try run(
        """
        SELECT d.value FROM desk d JOIN desk done ON done.kind='done' AND done.value='true'
        AND d.path=done.path AND d.version=done.version WHERE d.kind='develop'
        AND EXISTS(SELECT 1 FROM files f WHERE f.path=d.path AND f.version=d.version)
        ORDER BY done.rowid DESC LIMIT 6
        """)
      return rows.compactMap { row -> String? in
        guard let r = try? JSONDecoder().decode(DevelopRecord.self, from: Data(row[0].utf8)),
          r.complete,
          let draft = r.draft?.value
        else { return nil }
        let e = draft.active.edits
        return
          "\(draft.selected == 0 ? "自然":"大胆") · 冷暖 \(Int(e.warm)) · 对比 \(Int(e.contrast)) · 饱和度 \(Int(e.sat)) · 黑位抬升 \(Int(e.fade))"
      }
    }
  }
}

@MainActor final class PhotoMemory: ObservableObject {
  @Published private(set) var book = TasteBook()
  @Published var error = ""
  private weak var database: LibraryDB?

  func open(_ db: LibraryDB?) {
    database = db
    do {
      guard let db else { throw StudioError("图库索引不可用，偏好尚未载入。") }
      book = try db.get(TasteBook.self, "taste") ?? TasteBook()
      error = ""
    } catch { self.error = error.localizedDescription }
  }

  @discardableResult
  func save(_ next: TasteBook) -> Bool {
    do {
      guard let database else { throw StudioError("本机图库索引不可用。") }
      guard next.entries.count <= 24 else { throw StudioError("已保存 24 条偏好，请先精简。") }
      guard
        next.entries.allSatisfy({
          (1...180).contains($0.note.trimmingCharacters(in: .whitespacesAndNewlines).count)
            && $0.note.count <= 180
        })
      else {
        throw StudioError("每条偏好需要 1 至 180 个字。")
      }
      try database.put(next, "taste")
      book = next
      error = ""
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func context(_ task: PhotoTask) -> String {
    var lines = [PhotoSkill.rules(task)]
    let notes = book.entries.filter { $0.task == task }.map(\.note)
    if !notes.isEmpty {
      lines.append("摄影师明确保存的\(task.rawValue)偏好，当前具体要求优先。\n" + notes.joined(separator: "\n"))
    }
    if book.useHistory, let examples = try? database?.examples(task), !examples.isEmpty {
      lines.append("近期选择仅供参考，初审理由来自模型，不代表用户观点，勿照搬数值。\n" + examples.joined(separator: "\n"))
    }
    return lines.joined(separator: "\n")
  }
}
