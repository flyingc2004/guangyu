import AppKit
import ImageIO
import UniformTypeIdentifiers

// A revision identifies a render of the live virtual copy. Only a successful
// full-size export creates an edition. Old JPEGs never become library originals.
struct FinishedPhoto: Codable, Equatable, Identifiable {
  let number: Int, revision: Int, width: Int, height: Int
  let file: PhotoFile
  let settings: Draft
  let created: Date
  var id: Int { number }
  var label: String { String(format: "v%02d", number) }
}
extension PhotoHome {
  var results: URL { folder.appendingPathComponent("成片", isDirectory: true) }
  func outputDirectory(_ day: String) throws -> URL {
    guard valid else { throw StudioError("图库离线，尚未保存成片。") }
    var dest = folder
    let components = PhotoImport.validDay(day) ? day.components(separatedBy: "-") : ["日期待确认"]
    for name in ["成片"] + components {
      dest = dest.appendingPathComponent(name, isDirectory: true)
      if !FileManager.default.fileExists(atPath: dest.path) {
        try FileManager.default.createDirectory(
          at: dest, withIntermediateDirectories: false, attributes: Lightroom.privateDir)
      }
      guard dest.resolvingSymlinksInPath().path == dest.path,
        (try? dest.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      else {
        throw StudioError("成片文件夹已被替换，暂停保存。")
      }
    }
    return dest
  }
}

enum FinishedWriter {
  static func dimensions(_ src: URL, minimum: Int, expected: (Int, Int)?) throws -> (Int, Int) {
    guard LibrarySnapshot.signature(src) != nil,
      let input = CGImageSourceCreateWithURL(
        src as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetType(input) as String? == UTType.jpeg.identifier,
      CGImageSourceGetStatus(input) == .statusComplete,
      let info = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any],
      let w = info[kCGImagePropertyPixelWidth] as? Int,
      let h = info[kCGImagePropertyPixelHeight] as? Int,
      min(w, h) > 0, max(w, h) + 1 >= minimum,
      (try? Picture(url: src, limit: 360)) != nil
    else { throw StudioError("未收到完整的高清 JPEG，请重新导出。") }
    let file = try FileHandle(forReadingFrom: src)
    defer { try? file.close() }
    let size = try file.seekToEnd()
    guard size > 2 else { throw StudioError("成片为空。") }
    try file.seek(toOffset: size - 2)
    guard try file.read(upToCount: 2) == Data([255, 217]) else { throw StudioError("成片传输中断。") }
    guard let (x, y) = expected, x > 0, y > 0 else {
      throw StudioError("Lightroom 未回传裁切尺寸，请重新核对显影。")
    }
    if abs(max(w, h) - max(x, y)) > 2 || abs(min(w, h) - min(x, y)) > 2 {
      throw StudioError("成片与 Lightroom 裁切后的像素尺寸不符，已保留草稿。")
    }
    return (w, h)
  }
  static func nextURL(_ dir: URL, original: PhotoFile, prior: [FinishedPhoto], number: Int) throws
    -> URL
  {
    let stem = original.url.deletingPathExtension().lastPathComponent
    let fallback = String(stem.prefix(68))
    let proposed =
      prior.first?.file.url.deletingPathExtension().lastPathComponent
      ?? (stem.utf8.count > 210 ? fallback : stem)
    let suffix = number == 1 ? "" : String(format: "-v%02d", number)
    for i in 1...9999 {
      let candidate = dir.appendingPathComponent(
        proposed + suffix + (i == 1 ? "" : "-\(i)") + ".jpg")
      if !FileManager.default.fileExists(atPath: candidate.path),
        !prior.contains(where: { $0.file.path == candidate.path })
      {
        return candidate
      }
    }
    throw StudioError("无法为成片分配独立文件名。")
  }
  @MainActor static func publish(
    src: URL, home: PhotoHome, day: String, f: PhotoFile, r: DevelopRecord,
    minimum: Int, expected: (Int, Int)?, db: LibraryDB, closeBatch: Bool
  ) throws -> [FinishedPhoto] {
    guard let settings = r.draft?.value, f.valid, r.verified == r.revision, !r.copy.isEmpty,
      f.path.hasPrefix(home.originals.path + "/"), r.catalog == home.catalog.path,
      let actual = try db.get(DevelopRecord.self, "develop", f), actual == r
    else {
      throw StudioError("照片或草稿已变化，暂停定稿。")
    }
    let fm = FileManager.default
    var list = try db.get([FinishedPhoto].self, "editions", f) ?? []
    let dir = try home.outputDirectory(day)
    let stage = dir.appendingPathComponent(".gy-" + UUID().uuidString)
    // Stage on the same volume as the final pathname, without ever replacing a file.
    let (width, height) = try dimensions(src, minimum: minimum, expected: expected)
    let number = (list.last?.number ?? 0) + 1
    let dest = try nextURL(dir, original: f, prior: list, number: number)
    try fm.copyItem(at: src, to: stage)
    defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
    guard home.valid, f.valid, dir.resolvingSymlinksInPath().path == dir.path,
      CullStamp(stage)?.size == CullStamp(src)?.size
    else { throw StudioError("成片复制未完成。") }
    try fm.moveItem(at: stage, to: dest)
    guard let version = LibrarySnapshot.signature(dest) else { throw StudioError("无法核对已导出的成片。") }
    let saved = PhotoFile(path: dest.path, version: version)
    list.append(
      FinishedPhoto(
        number: number, revision: r.revision, width: width, height: height, file: saved,
        settings: settings, created: Date()))
    do {
      try db.transaction {
        guard f.valid, saved.valid else { throw StudioError("归档时文件发生变化。") }
        var done = r
        done.finished = done.revision
        try db.put(list, "editions", f)
        try db.put(done, "develop", f)
        try db.put(true, "done", f)
        if closeBatch { try db.run("DELETE FROM desk WHERE kind='batch'") }
      }
    } catch {
      // Only roll back the output just created here. Older versions and originals are untouched.
      if saved.valid { try? fm.removeItem(at: dest) }
      throw error
    }
    return list
  }
  static func encode(_ edition: FinishedPhoto, format: UTType) throws -> Data {
    guard edition.file.valid, [UTType.png, .tiff, .jpeg].contains(format) else {
      throw StudioError("成片已移动或被修改，请核对原位置。")
    }
    if format == .jpeg { return try Data(contentsOf: edition.file.url) }
    let data = NSMutableData()
    guard let source = CGImageSourceCreateWithURL(edition.file.url as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let out = CGImageDestinationCreateWithData(data, format.identifier as CFString, 1, nil)
    else { throw StudioError("无法读取成片。") }
    CGImageDestinationAddImage(out, img, nil)
    guard CGImageDestinationFinalize(out) else { throw StudioError("另存失败，请检查磁盘空间。") }
    return data as Data
  }
}
extension LibraryDB {
  func editions(_ scope: String) throws -> [String: [FinishedPhoto]] {
    var out = [String: [FinishedPhoto]]()
    let rows = try run(
      """
      SELECT d.path,d.value FROM desk d JOIN files f ON d.path=f.path AND d.version=f.version
      WHERE f.scope=? AND d.kind='editions'
      """, [scope])
    for row in rows {
      out[row[0]] = try JSONDecoder().decode([FinishedPhoto].self, from: Data(row[1].utf8))
    }
    return out
  }
}

extension Gallery {
  func rendition(_ f: PhotoFile) -> PhotoFile { outputs[f.path]?.last?.file ?? f }
  func viewed(_ f: PhotoFile) -> FinishedPhoto? {
    if let version = showVersion {
      return outputs[f.path]?.first(where: { $0.number == version })
    }
    return outputs[f.path]?.last
  }
  func saveCopy(_ result: FinishedPhoto, _ type: UTType) {
    let dialog = NSSavePanel()
    dialog.allowedContentTypes = [type]
    dialog.nameFieldStringValue =
      result.file.url.deletingPathExtension().lastPathComponent + "."
      + (type.preferredFilenameExtension ?? "jpg")
    guard dialog.runModal() == .OK, let dest = dialog.url else { return }
    do {
      let path = dest.resolvingSymlinksInPath().path
      if let home = studio?.home, path.hasPrefix(home.folder.path + "/") {
        throw StudioError("请将副本另存到光屿图库外，避免重复归档。")
      }
      try FinishedWriter.encode(result, format: type).write(to: dest, options: .atomic)
    } catch {
      let alert = NSAlert(error: error)
      alert.runModal()
    }
  }
}
