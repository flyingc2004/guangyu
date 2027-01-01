import Foundation
import NaturalLanguage

// Dates are camera-local calendar days. A missing EXIF value is never inferred from the import time.
struct PhotoQuery {
  let text: String
  var from = "", until = ""
  var terms = [String]()
  var onlyFinished: Bool { text.contains("已精修") || text.contains("成片") }
  var rangeLabel: String { from.isEmpty ? "" : from + " 至 " + until }
  static func intent(_ text: String) -> Bool {
    text.hasPrefix("只看已精修") || text.hasPrefix("只搜") || text.hasPrefix("只看成片")
      || text.range(
        of:
          #"^(?:请|可以|能不能|能|麻烦|给我|帮我|我想|我记得|我想起来|帮忙|\s)*(?:找|搜|查找|查一下|看看|翻出|调出|看一下|看下|看一看|看那|看去|看上|查询)"#,
        options: .regularExpression) != nil
      || (text.contains("拍的")
        && text.range(of: #"(月前|上月|个月|上周|去年|今年|昨天|[0-9]月)"#, options: .regularExpression) != nil)
  }
  static func normalize(_ s: String) -> String {
    var a = s.lowercased()
    let groups = [
      [
        "鲜花", "鲜花", "花卉", "花朵", "花束", "花丛", "花海", "花瓣", "玫瑰", "牡丹", "野花", "向日葵", "樱花", "月季", "荷花",
        "郁金香", "花园", "flowers", "flower",
      ],
      ["日落", "夕阳", "晚霞", "落日", "黄昏", "日落", "傍晚"],
      ["海边", "海岸", "海滩", "大海", "海面", "沙滩", "海景"],
      ["人像", "人物", "肖像", " portrait"], ["夜景", "夜晚", "夜色", "夜间"],
    ]
    for group in groups where group.dropFirst().contains(where: { a.contains($0) }) {
      a += " " + group[0]
    }
    return a
  }
  static func grams(_ s: String) -> Set<String> {
    var out = Set<String>()
    for word in s.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }) {
      let chars = Array(word)
      if chars.count > 1 { for i in 1..<chars.count { out.insert(String(chars[(i - 1)...i])) } }
      for ch in chars { out.insert(String(ch)) }
    }
    return out
  }
  init(_ text: String, now: Date = Date()) {
    self.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
    var rest = self.text.lowercased()
    let cal = Calendar(identifier: .gregorian)
    let year = cal.component(.year, from: now)
    func stamp(_ date: Date) -> String {
      let d = cal.dateComponents([.year, .month, .day], from: date)
      return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }
    func month(_ delta: Int) -> Date {
      let base = cal.date(from: cal.dateComponents([.year, .month], from: now))!
      return cal.date(byAdding: .month, value: delta, to: base)!
    }
    func prior(_ start: Date) -> Date { cal.date(byAdding: .day, value: -1, to: start)! }
    let numbers = [
      "零": 0, "一": 1, "两": 2, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
      "十": 10, "十一": 11, "十二": 12,
    ]
    func take(_ pattern: String) -> [String]? {
      guard let re = try? NSRegularExpression(pattern: pattern),
        let m = re.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest))
      else { return nil }
      let values = (0..<m.numberOfRanges).map { i in
        Range(m.range(at: i), in: rest).map { String(rest[$0]) } ?? ""
      }
      rest = rest.replacingOccurrences(of: values[0], with: " ")
      return values
    }
    if let m = take(#"([0-9]{4})[-/.]([0-9]{1,2})(?:[-/.]([0-9]{1,2}))?"#),
      let y = Int(m[1]), let mm = Int(m[2]), (1...12).contains(mm)
    {
      let d = Int(m[3]) ?? 1
      if let start = cal.date(from: DateComponents(year: y, month: mm, day: d)) {
        from = stamp(start)
        until = m[3].isEmpty ? stamp(prior(cal.date(byAdding: .month, value: 1, to: start)!)) : from
      }
    } else if take(#"几个月[之以]?前|数月前"#) != nil {
      from = stamp(month(-6))
      until = stamp(prior(month(-1)))
    } else if let m = take(#"(最近|近|过去)?([0-9]{1,2}|十一|十二|[一二三四五六七八九十两])个?月(前|之前|以来|内)?"#),
      let n = Int(m[2]) ?? numbers[m[2]], n > 0
    {
      if !m[1].isEmpty || ["以来", "内"].contains(m[3]) {
        from = stamp(cal.date(byAdding: .month, value: -n, to: now)!)
        until = stamp(now)
      } else if !m[3].isEmpty {
        from = stamp(month(-n))
        until = stamp(prior(month(1 - n)))
      } else if n <= 12 {
        let v = take(#"([0-9]{4}年|去年|今年|前年)"#)?.first
        let y =
          v == "去年"
          ? year - 1
          : v == "前年"
            ? year - 2
            : (Int(v?.prefix(4) ?? "")
              ?? (v == nil && n > cal.component(.month, from: now) ? year - 1 : year))
        let start = cal.date(from: DateComponents(year: y, month: n, day: 1))!
        from = stamp(start)
        until = stamp(prior(cal.date(byAdding: .month, value: 1, to: start)!))
        if let m = take(#"([0-9]{1,2})[日号]"#), let d = Int(m[1]), (1...31).contains(d) {
          from = String(from.prefix(8)) + String(format: "%02d", d)
          until = from
        }
      }
    } else if let m = take(#"上上个?月|上个?月|本月|这个月"#) {
      let n = m[0].hasPrefix("上上") ? -2 : m[0].hasPrefix("上") ? -1 : 0
      from = stamp(month(n))
      until = stamp(prior(month(n + 1)))
    } else if let m = take(#"去年|前年|今年|[12]\d{3}年"#) {
      let y = m[0] == "去年" ? year - 1 : m[0] == "前年" ? year - 2 : (Int(m[0].prefix(4)) ?? year)
      from = "\(y)-01-01"
      until = "\(y)-12-31"
    } else if let m = take(#"昨天|今天|前天|上周|上星期|本周|这周"#) {
      if m[0].contains("天") {
        from = stamp(
          cal.date(byAdding: .day, value: m[0] == "昨天" ? -1 : m[0] == "前天" ? -2 : 0, to: now)!)
        until = from
      } else {
        let offset = (cal.component(.weekday, from: now) + 5) % 7 + (m[0].hasPrefix("上") ? 7 : 0)
        from = stamp(cal.date(byAdding: .day, value: -offset, to: now)!)
        until = stamp(cal.date(byAdding: .day, value: 6 - offset, to: now)!)
      }
    }
    for filler in [
      "只搜索", "只搜", "只看", "已精修", "精修过", "成片", "我想起来", "能不能", "帮我", "给我", "找一下", "找一找", "找找", "找出",
      "找到", "搜一下", "搜一搜", "搜搜", "搜索", "查找", "查一下", "查询", "看看", "看一下", "看下", "我记得", "我想", "有没有",
      "拍摄", "那一组", "那组", "一组", "一批", "一些", "几张", "那张", "那次", "照片", "图片", "相片", "所有", "有关", "关于",
      "里面", "调出", "翻出", "请", "麻烦", "找", "搜", "拍", "的", "过", "了", "是", "有", "吗", "吧", "中", "和", "在",
    ] {
      rest = rest.replacingOccurrences(of: filler, with: " ")
    }
    var words = [String]()
    for chunk in rest.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }) {
      let raw = String(chunk)
      if raw == "花" || ["花朵", "花卉", "flower", "flowers"].contains(raw) {
        words.append("鲜花")
        continue
      }
      if raw.count <= 3 || raw.allSatisfy({ $0.isASCII }) {
        words.append(raw)
        continue
      }
      let tokenizer = NLTokenizer(unit: .word)
      tokenizer.string = raw
      tokenizer.enumerateTokens(in: raw.startIndex..<raw.endIndex) { r, _ in
        let term = String(raw[r])
        if term != "色" { words.append(term == "花" ? "鲜花" : term) }
        return true
      }
    }
    let aliases = [
      "夕阳": "日落", "晚霞": "日落", "落日": "日落", "大海": "海边", "海景": "海边", "肖像": "人像", "夜间": "夜景",
      "花束": "鲜花",
    ]
    terms = Array(words.prefix(10).map { aliases[$0] ?? $0 })
  }
}

extension LibraryDB {
  func setupSearch() throws {
    try run(
      "CREATE TABLE IF NOT EXISTS shots(path TEXT PRIMARY KEY,version TEXT NOT NULL,day TEXT NOT NULL,words TEXT NOT NULL)"
    )
    try run("CREATE INDEX IF NOT EXISTS shot_days ON shots(day,path)")
    try run(
      "CREATE TABLE IF NOT EXISTS terms(term TEXT,path TEXT REFERENCES shots(path) ON DELETE CASCADE,PRIMARY KEY(term,path)) WITHOUT ROWID"
    )
    try run("CREATE INDEX IF NOT EXISTS terms_path ON terms(path)")
  }
  func indexPhoto(_ f: PhotoFile, day: String, tags: String = "") throws {
    let words = PhotoQuery.normalize(f.title + " " + String(tags.prefix(280)))
    try storeWords(f, day: day, words: words)
  }
  func searchWords(_ f: PhotoFile) throws -> String? {
    try run("SELECT words FROM shots WHERE path=? AND version=?", [f.path, f.version]).first?.first
  }
  func storeWords(_ f: PhotoFile, day: String, words: String) throws {
    try run("INSERT OR REPLACE INTO shots VALUES(?,?,?,?)", [f.path, f.version, day, words])
    for key in PhotoQuery.grams(words) {
      try run("INSERT OR IGNORE INTO terms VALUES(?,?)", [key, f.path])
    }
  }
  func dates() throws -> [String: String] {
    Dictionary(uniqueKeysWithValues: try run("SELECT path,day FROM shots").map { ($0[0], $0[1]) })
  }
  func matches(_ query: PhotoQuery) throws -> Set<String> {
    var filters = [String]()
    var values = [String]()
    if !query.from.isEmpty {
      filters.append("s.day BETWEEN ? AND ?")
      values += [query.from, query.until]
    }
    for term in query.terms {
      filters.append("s.path IN (SELECT path FROM terms WHERE term=?) AND instr(s.words,?)>0")
      values += [String(term.prefix(2)), term]
    }
    if query.onlyFinished {
      filters.append(
        "EXISTS(SELECT 1 FROM desk d WHERE d.kind='editions' AND d.path=s.path AND d.version=s.version)"
      )
    }
    if filters.isEmpty {
      return []
    }
    return Set(
      try run(
        "SELECT s.path FROM shots s JOIN files f ON f.path=s.path AND f.version=s.version WHERE "
          + filters.joined(separator: " AND "), values
      ).map { $0[0] })
  }
}
