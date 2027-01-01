import Foundation

// Record the exact matching versions, so incoming photos cannot join a previous selection.
struct AlbumSelection {
  var query = "" { didSet { if query != oldValue { picked.removeAll() } } }
  var category = "" { didSet { if category != oldValue { picked.removeAll() } } }
  private(set) var picked = Set<WatchRow>()
  func filtered(_ rows: [WatchRow]) -> [WatchRow] {
    guard !query.isEmpty || !category.isEmpty else { return rows }
    return rows.filter { row in
      (category.isEmpty || (row.state == "suggested" && row.album == category))
        && (query.isEmpty || row.title.localizedCaseInsensitiveContains(query))
    }
  }
  mutating func selectAll(_ rows: [WatchRow]) { picked = Set(filtered(rows)) }
  mutating func clear() { picked.removeAll() }
  mutating func toggle(_ row: WatchRow) {
    if !picked.insert(row).inserted { picked.remove(row) }
  }
  mutating func retain(_ rows: [WatchRow]) {
    if !picked.isEmpty { picked.formIntersection(filtered(rows)) }
  }
}

struct AlbumPlan: Identifiable {
  struct Entry {
    let row: WatchRow
    let album: String
  }
  let id = UUID()
  let entries: [Entry]
  let skipped: Int
  let summary: String
  init(rows: [WatchRow], destination: String? = nil) {
    entries = rows.compactMap { row in
      if destination == nil && row.state != "suggested" { return nil }
      let name = destination ?? row.album
      guard LibraryAdvice.validName(name), row.waiting || row.assigned != name else { return nil }
      return Entry(row: row, album: name)
    }
    skipped = rows.count - entries.count
    let totals = Dictionary(grouping: entries, by: \.album).mapValues(\.count)
    let labels = totals.keys.sorted().prefix(5).map { "「\($0)」\(totals[$0]!) 张" }.joined(
      separator: "、")
    summary = labels + (totals.count > 5 ? "等 \(totals.count) 个相册" : "")
  }
}
