import CryptoKit
import Darwin
import Foundation
import ImageIO
import Vision

struct CullInput {
  var url: URL
  var lrID: String?
  var lock: String?
}

enum CullSource {
  case folders([URL])
  case lightroom(String, [CullInput], Int)
  var session: String? {
    if case .lightroom(let id, _, _) = self { return id }
    return nil
  }
  var title: String {
    switch self {
    case .folders(let urls): return urls.map(\.lastPathComponent).joined(separator: "、")
    case .lightroom(_, let items, _): return "Lightroom · 已选 \(items.count) 张"
    }
  }
}

struct CullStamp: Equatable {
  let device: dev_t, node: ino_t, size: Int64, links: nlink_t
  let mSec: Int, mNS: Int, cSec: Int, cNS: Int
  init?(_ url: URL) {
    var info = stat()
    guard url.withUnsafeFileSystemRepresentation({ lstat($0, &info) }) == 0,
      (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
      (info.st_flags & UInt32(SF_DATALESS)) == 0
    else { return nil }
    device = info.st_dev
    node = info.st_ino
    size = info.st_size
    links = info.st_nlink
    mSec = info.st_mtimespec.tv_sec
    mNS = info.st_mtimespec.tv_nsec
    cSec = info.st_ctimespec.tv_sec
    cNS = info.st_ctimespec.tv_nsec
  }
}
enum CullKind: String, CaseIterable {
  case identical = "完全重复"
  case similar = "相似连拍"
  case suspect = "疑似废片"
  case other = "其余照片"
}
struct CullPhoto: Identifiable {
  let input: CullInput, stamp: CullStamp, digest: Data?, thumb: Data, px: String
  let score: Double, concern: String?, protection: String?
  var id: String { input.url.path }
  var name: String { input.url.lastPathComponent }
  var url: URL { input.url }
  var sizeText: String { ByteCountFormatter.string(fromByteCount: stamp.size, countStyle: .file) }
  var unchanged: Bool {
    url.resolvingSymlinksInPath().path == id && CullStamp(url) == stamp
  }
  func image(edge: Int) throws -> CGImage {
    guard unchanged else { throw StudioError("文件已变化或离线，请重新扫描。") }
    let photo = try Picture(url: url, limit: edge)
    guard unchanged else { throw StudioError("文件已变化，请重新扫描。") }
    return photo.image
  }
}

struct CullGroup: Identifiable {
  let id = UUID()
  var kind: CullKind
  var photos: [CullPhoto]
  var keeper: String?
  var pinned = false
  var notes: [String: String] = [:]
  var tags: [String: String] = [:]
  var flagged = Set<String>()
  var recommended = Set<String>()
  var reviewed: Bool { !notes.isEmpty }
  var best: CullPhoto? { photos.first { $0.id == keeper } }
  var label: String { pinned ? "手动保留" : reviewed && kind != .identical ? "AI 推荐保留" : "建议保留" }
  init(_ photos: [CullPhoto], kind: CullKind) {
    self.kind = kind
    self.photos = photos
    // Keep one original in every comparison. Prefer an already protected file.
    if photos.count > 1 {
      func rank(_ photo: CullPhoto) -> (Int, Int, Double, Int) {
        let base = photo.url.deletingPathExtension().lastPathComponent.lowercased()
        let copy =
          base.contains("副本") || base.contains("拷贝") || base.contains("copy")
          || base.range(of: #"\([0-9]+\)$"#, options: .regularExpression) != nil
        return (
          photo.protection == nil ? 0 : 1, kind == .identical && copy ? 0 : 1, photo.score,
          -photo.name.count
        )
      }
      keeper = photos.max { rank($0) < rank($1) }?.id
    }
  }
  func canMark(_ photo: CullPhoto) -> Bool {
    photo.protection == nil && photo.id != keeper && (photos.count == 1 || keeper != nil)
  }
  func explanation(_ photo: CullPhoto) -> String {
    if let note = notes[photo.id] { return note }
    switch kind {
    case .identical: return "文件内容完全一致。优先保留受保护或名称更像原片的文件，请核对路径。"
    case .similar: return photo.concern ?? "画面构图和色调接近。初筛优先保留受保护或细节更清晰的照片。"
    default: return photo.concern ?? "未发现明显技术问题。可让 Qwen4 复核表情、焦点和构图。"
    }
  }
}
struct CullReport {
  var groups = [CullGroup]()
  var skipped = 0
  var count: Int { groups.reduce(0) { $0 + $1.photos.count } }
  var protected: Int { groups.reduce(0) { $0 + $1.photos.filter { $0.protection != nil }.count } }
}

// Keep the visual index in memory, and release it as soon as groups are built.
private struct VisualIndex {
  let grid: [Int], contrast: Double, aspect: Double, sharpness: Double
  let concern: String?, feature: VNFeaturePrintObservation?
  init(_ image: CGImage) throws {
    aspect = Double(image.width) / Double(image.height)
    let edge = 96
    var luma = [UInt8](repeating: 0, count: edge * edge)
    try luma.withUnsafeMutableBytes { bytes in
      guard
        let ctx = CGContext(
          data: bytes.baseAddress, width: edge, height: edge,
          bitsPerComponent: 8, bytesPerRow: edge, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: 0)
      else { throw StudioError("无法计算照片亮度。") }
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: edge, height: edge))
    }
    let pixels = luma.map(Int.init)
    let n = Double(pixels.count)
    var blocks = [Int](repeating: 0, count: 144)
    var energy = 0
    var sum = 0
    var sumSq = 0
    var black = 0
    var white = 0
    for i in pixels.indices {
      let x = i % edge
      let y = i / edge
      let v = pixels[i]
      blocks[(y / 8) * 12 + x / 8] += v
      sum += v
      sumSq += v * v
      if v < 12 { black += 1 }
      if v > 246 { white += 1 }
      if x > 0 && x < edge - 1 && y > 0 && y < edge - 1 {
        let d = v * 4 - pixels[i - 1] - pixels[i + 1] - pixels[i - edge] - pixels[i + edge]
        energy += min(d * d, 16384)
      }
    }
    grid = blocks.map { $0 / 64 }
    contrast = sqrt(max(0, Double(sumSq) / n - pow(Double(sum) / n, 2)))
    sharpness = sqrt(Double(energy) / n)
    if Double(black) / n > 0.78 {
      concern = "大面积暗部缺少细节，请确认是否有意拍摄剪影或夜景。"
    } else if Double(white) / n > 0.78 {
      concern = "大面积高光接近纯白，请确认是否有意采用高调构图。"
    } else if contrast < 5 || sharpness < 2.5 {
      concern = "预览细节偏少，可能失焦。请放大核对主体，留意柔焦和慢门效果。"
    } else {
      concern = nil
    }
    let request = VNGenerateImageFeaturePrintRequest()
    request.revision = VNGenerateImageFeaturePrintRequestRevision2
    request.imageCropAndScaleOption = .scaleFit
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    if contrast > 8, (try? handler.perform([request])) != nil {
      feature = request.results?.first as? VNFeaturePrintObservation
    } else {
      feature = nil
    }
  }
  func similar(to other: Self) -> Bool {
    guard abs(aspect / other.aspect - 1) < 0.045, min(contrast, other.contrast) > 8 else {
      return false
    }
    var sum = 0
    for i in grid.indices { sum += abs(grid[i] - other.grid[i]) }
    let difference = Double(sum) / Double(grid.count)
    guard difference < 32 else { return false }
    var distance: Float = 0
    if let feature, let b = other.feature, (try? feature.computeDistance(&distance, to: b)) != nil {
      return distance < 0.32 || (distance < 0.45 && difference < 12)
    }
    return difference < 6
  }
}

enum CullScan {
  static let raw: Set<String> = [
    "arw", "cr2", "cr3", "crw", "dng", "nef", "nrw", "raf", "orf", "rw2", "pef", "srw", "rwl",
    "3fr", "iiq", "mos", "x3f",
  ]
  static let supported = raw.union(["jpg", "jpeg", "heic", "heif", "png", "tiff", "tif", "avif"])
  static let companions = supported.union([
    "xmp", "aae", "mov", "mp4", "psd", "psb", "dop", "cos", "on1", "afphoto",
  ])
  static let packages: Set<String> = [
    "photoslibrary", "photolibrary", "aplibrary", "migratedphotolibrary", "lrdata", "lrcat-data",
    "lrlibrary", "app", "lrplugin", "bundle", "backupdb", "sparsebundle",
  ]
  static func permitted(_ url: URL) -> Bool {
    !url.pathComponents.contains {
      $0.hasPrefix(".") || packages.contains(($0 as NSString).pathExtension.lowercased())
    }
  }
  static func protection(_ input: CullInput, stamp: CullStamp) -> String? {
    if let lock = input.lock { return lock }
    if stamp.links != 1 { return "硬链接 · 多个路径共享原片" }
    let url = input.url
    let base = url.deletingPathExtension()
    if url.deletingLastPathComponent().pathComponents.contains(where: {
      let part = $0.lowercased()
      return ["export", "exports", "edited", "final", "jpg", "jpeg", "成片", "导出", "精修", "交付"]
        .contains(part)
        || ["导出", "成片", "精修", "交付"].contains(where: part.contains)
    }) {
      return "导出或成片目录"
    }
    let name = base.lastPathComponent.lowercased()
    if ["-edit", "_edit", "-final", "_final", "成片", "精修", "导出"].contains(where: name.contains) {
      return "可能为精修版本"
    }
    if (try? url.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable) == true {
      return "已锁定文件"
    }
    // Test siblings by name only. Never open or index an unselected companion.
    let ext = url.pathExtension.lowercased()
    for suffix in companions where suffix != ext {
      for spelling in [suffix, suffix.uppercased()] {
        if FileManager.default.fileExists(atPath: base.appendingPathExtension(spelling).path) {
          return "同名照片、伴随文件或实况视频"
        }
      }
    }
    if ["xmp", "XMP", "aae", "AAE"].contains(where: {
      FileManager.default.fileExists(atPath: url.appendingPathExtension($0).path)
    }) {
      return "附带编辑记录"
    }
    return nil
  }
  static func hash(_ url: URL) throws -> Data {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    while let bytes = try file.read(upToCount: 1024 * 1024), !bytes.isEmpty {
      try Task.checkCancellation()
      hash.update(data: bytes)
    }
    return Data(hash.finalize())
  }
  static func scan(_ source: CullSource, progress: @escaping @Sendable (String) -> Void = { _ in })
    throws -> CullReport
  {
    var report = CullReport()
    var files = [CullInput]()
    var seen = Set<String>()
    let fm = FileManager.default
    func add(_ input: CullInput) {
      let u = input.url
      guard supported.contains(u.pathExtension.lowercased()), permitted(u),
        u.resolvingSymlinksInPath().path == u.path
      else {
        report.skipped += 1
        return
      }
      if seen.insert(u.path).inserted { files.append(input) }
    }
    switch source {
    case .folders(let roots):
      for root in roots {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        guard permitted(base), base.path != "/",
          (try? base.resourceValues(forKeys: [.isPackageKey]).isPackage) == false,
          let walker = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [
              .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
              .isAliasFileKey,
            ], options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in
              report.skipped += 1
              return true
            })
        else {
          report.skipped += 1
          continue
        }
        for case let url as URL in walker {
          try Task.checkCancellation()
          guard
            let v = try? url.resourceValues(forKeys: [
              .isDirectoryKey, .isRegularFileKey, .isPackageKey, .isSymbolicLinkKey,
              .isAliasFileKey,
            ]), v.isSymbolicLink != true, v.isAliasFile != true, v.isPackage != true,
            !packages.contains(url.pathExtension.lowercased())
          else {
            walker.skipDescendants()
            continue
          }
          if v.isRegularFile == true && supported.contains(url.pathExtension.lowercased()) {
            add(CullInput(url: url.standardizedFileURL))
          }
        }
      }
    case .lightroom(_, let inputs, let skipped):
      report.skipped = skipped
      for input in inputs { add(input) }
    }
    try Task.checkCancellation()
    var sizes = [Int64: Int]()
    let candidates = files.sorted {
      $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
    }.compactMap { input -> (CullInput, CullStamp)? in
      guard let stamp = CullStamp(input.url) else {
        report.skipped += 1
        return nil
      }
      sizes[stamp.size, default: 0] += 1
      return (input, stamp)
    }
    var items = [(CullPhoto, VisualIndex)]()
    for (i, pair) in candidates.enumerated() {
      try Task.checkCancellation()
      if i % 5 == 0 || i + 1 == candidates.count { progress("本机初筛  \(i+1) / \(candidates.count)") }
      do {
        let item = try autoreleasepool { () throws -> (CullPhoto, VisualIndex) in
          let (input, stamp) = pair
          let url = input.url
          guard CullStamp(url) == stamp else { throw StudioError("文件已变化。") }
          let thumb = try Picture(url: url, limit: 320)
          let digest = (sizes[stamp.size] ?? 0) > 1 ? try hash(url) : nil
          let visual = try VisualIndex(thumb.image)
          let score =
            log1p(visual.sharpness) + min(visual.contrast, 50) * 0.01
            - (visual.concern == nil ? 0 : 5)
          let p = CullPhoto(
            input: input, stamp: stamp, digest: digest,
            thumb: try Engine.jpeg(thumb.image, edge: 160, quality: 0.82), px: thumb.px,
            score: score, concern: visual.concern, protection: protection(input, stamp: stamp))
          guard p.unchanged else { throw StudioError("文件已变化。") }
          return (p, visual)
        }
        items.append(item)
      } catch is CancellationError { throw CancellationError() } catch { report.skipped += 1 }
    }
    progress("正在合并重复与相似照片…")
    var hashes = [Data: [Int]]()
    for (i, item) in items.enumerated() {
      if let d = item.0.digest { hashes[d, default: []].append(i) }
    }
    var used = Set<Int>()
    for i in items.indices {
      try Task.checkCancellation()
      if let d = items[i].0.digest, let matches = hashes[d], matches.count > 1, matches.first == i {
        report.groups.append(CullGroup(matches.map { items[$0].0 }, kind: .identical))
        used.formUnion(matches)
      }
    }
    var singles = [CullGroup]()
    // Compare neighbors in natural filename order to avoid all-pairs cost on large shoots.
    for i in items.indices where !used.contains(i) {
      try Task.checkCancellation()
      let (p, v) = items[i]
      var group = [p]
      var last = i
      for j in (i + 1)..<items.count {
        if j - last > 24 { break }
        if used.contains(j) { continue }
        let (b, w) = items[j]
        guard
          raw.contains(p.url.pathExtension.lowercased())
            == raw.contains(b.url.pathExtension.lowercased()), v.similar(to: w)
        else { continue }
        group.append(b)
        used.insert(j)
        last = j
      }
      if group.count > 1 {
        report.groups.append(CullGroup(group, kind: .similar))
      } else {
        singles.append(CullGroup(group, kind: p.concern == nil ? .other : .suspect))
      }
    }
    report.groups += singles.filter { $0.kind == .suspect } + singles.filter { $0.kind == .other }
    return report
  }
}
