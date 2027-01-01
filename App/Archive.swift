import AppKit
import ImageIO

// There is only one managed root. The sources of an import are never registered.
struct PhotoHome: Codable, Equatable {
  let folder: URL
  let id: String
  let created: Date
  var originals: URL { folder.appendingPathComponent("原片", isDirectory: true) }
  var catalogFolder: URL { folder.appendingPathComponent("精修", isDirectory: true) }
  var catalog: URL { catalogFolder.appendingPathComponent("精修.lrcat") }
  var root: WatchRoot { WatchRoot(id: "archive", path: originals.path, name: "我的图库") }
  var valid: Bool {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent(".guangyu")),
      String(decoding: data, as: UTF8.self) == id, UUID(uuidString: id) != nil,
      folder.resolvingSymlinksInPath().path == folder.path,
      originals.resolvingSymlinksInPath().path == originals.path
    else { return false }
    return (try? originals.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
  }
  static func create(in parent: URL) throws -> PhotoHome {
    let fm = FileManager.default
    let base = parent.standardizedFileURL.resolvingSymlinksInPath()
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    for i in 1...999 {
      let url = base.appendingPathComponent(i == 1 ? "光屿" : "光屿 \(i)", isDirectory: true)
      if fm.fileExists(atPath: url.path) { continue }
      try fm.createDirectory(
        at: url, withIntermediateDirectories: false, attributes: Lightroom.privateDir)
      let home = PhotoHome(folder: url, id: UUID().uuidString, created: Date())
      try Data(home.id.utf8).write(
        to: url.appendingPathComponent(".guangyu"), options: .withoutOverwriting)
      try fm.createDirectory(
        at: home.originals, withIntermediateDirectories: false, attributes: Lightroom.privateDir)
      return home
    }
    throw StudioError("无法创建独立图库，已有文件夹保持原样。")
  }
  func isNewCatalog(_ path: String) -> Bool {
    guard valid, path == catalog.path, catalog.resolvingSymlinksInPath().path == path,
      let a = try? catalog.resourceValues(forKeys: [.isRegularFileKey, .creationDateKey]),
      a.isRegularFile == true, let born = a.creationDate, born >= created.addingTimeInterval(-1)
    else { return false }
    return true
  }
}

enum PhotoImport {
  struct Summary { var added = 0, skipped = 0, undated = 0, failed = 0, issue = "" }
  static func dateOf(_ url: URL) -> String? {
    guard
      let src = CGImageSourceCreateWithURL(
        url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
      let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
      let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any],
      let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String
    else { return nil }
    let day = String(raw.prefix(10)).replacingOccurrences(of: ":", with: "-")
    return validDay(day) ? day : nil
  }
  static func validDay(_ s: String) -> Bool {
    let a = s.split(separator: "-").compactMap { Int($0) }
    guard a.count == 3, (1800...2999).contains(a[0]),
      s == String(format: "%04d-%02d-%02d", a[0], a[1], a[2])
    else { return false }
    return DateComponents(
      calendar: Calendar(identifier: .gregorian), year: a[0], month: a[1], day: a[2]
    ).isValidDate
  }
  static func candidates(_ selection: [URL], into home: PhotoHome) throws -> [URL] {
    var files = Set<URL>()
    for item in selection {
      try Task.checkCancellation()
      let u = item.standardizedFileURL
      guard u.path != "/", u.resolvingSymlinksInPath().path == u.path,
        !home.folder.path.hasPrefix(u.path + "/"), !u.path.hasPrefix(home.folder.path + "/"),
        home.folder.path != u.path, CullScan.permitted(u)
      else {
        throw StudioError("请选择要导入的新照片，避开光屿图库及其上级文件夹。")
      }
      if try u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
        let snapshot = try LibrarySnapshot.read(WatchRoot(path: u.path, name: u.lastPathComponent))
        guard snapshot.complete else {
          throw StudioError("「\(u.lastPathComponent)」有文件无法读取，请检查访问权限。")
        }
        for p in snapshot.files.keys { files.insert(URL(fileURLWithPath: p)) }
      } else if CullScan.supported.contains(u.pathExtension.lowercased()),
        LibrarySnapshot.signature(u) != nil
      {
        files.insert(u)
      }
    }
    return files.sorted { $0.path < $1.path }
  }
  static func copy(_ file: URL, into home: PhotoHome, day: String?) throws -> Bool {
    guard home.valid, let start = LibrarySnapshot.signature(file), CullScan.permitted(file),
      CullScan.supported.contains(file.pathExtension.lowercased()),
      file.path.rangeOfCharacter(from: .controlCharacters) == nil
    else { throw StudioError("来源或图库不可用。") }
    let fm = FileManager.default
    var dest = home.originals
    let parts = day.flatMap { validDay($0) ? $0.components(separatedBy: "-") : nil } ?? ["日期待确认"]
    for part in parts {
      dest = dest.appendingPathComponent(part, isDirectory: true)
      if !fm.fileExists(atPath: dest.path) {
        try fm.createDirectory(
          at: dest, withIntermediateDirectories: false, attributes: Lightroom.privateDir)
      }
      guard dest.resolvingSymlinksInPath().path == dest.path,
        (try? dest.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      else { throw StudioError("日期目录不可用。") }
    }
    var out = dest.appendingPathComponent(file.lastPathComponent)
    var i = 1
    while fm.fileExists(atPath: out.path) {
      guard out.resolvingSymlinksInPath().path == out.path else { throw StudioError("目标路径为链接。") }
      if CullStamp(out)?.size == CullStamp(file)?.size,
        fm.contentsEqual(atPath: file.path, andPath: out.path),
        LibrarySnapshot.signature(file) == start
      {
        return false
      }
      i += 1
      out = dest.appendingPathComponent(file.deletingPathExtension().lastPathComponent + "-\(i)")
        .appendingPathExtension(file.pathExtension)
    }
    // Stage on the destination volume. Incomplete originals never appear in the gallery.
    let temp = dest.appendingPathComponent(".import-" + UUID().uuidString)
    try fm.copyItem(at: file, to: temp)
    defer { if fm.fileExists(atPath: temp.path) { try? fm.removeItem(at: temp) } }
    try Task.checkCancellation()
    guard LibrarySnapshot.signature(file) == start, CullStamp(temp)?.size == CullStamp(file)?.size,
      home.valid, dest.resolvingSymlinksInPath().path == dest.path
    else { throw StudioError("复制期间文件变化。") }
    try fm.moveItem(at: temp, to: out)
    return true
  }
  static func run(_ selection: [URL], into home: PhotoHome, progress: @Sendable (Int, Int) -> Void)
    throws -> Summary
  {
    let sources = try candidates(selection, into: home)
    guard !sources.isEmpty else { throw StudioError("没有找到可导入的照片。") }
    var result = Summary()
    for (i, url) in sources.enumerated() {
      try Task.checkCancellation()
      if i % 8 == 0 || i + 1 == sources.count { progress(i + 1, sources.count) }
      do {
        let day = autoreleasepool { dateOf(url) }
        if try copy(url, into: home, day: day) {
          result.added += 1
          if day == nil { result.undated += 1 }
        } else {
          result.skipped += 1
        }
      } catch is CancellationError { throw CancellationError() } catch {
        result.failed += 1
        if result.issue.isEmpty {
          result.issue = url.lastPathComponent + " · " + error.localizedDescription
        }
      }
    }
    return result
  }
}
@MainActor extension Studio {
  @discardableResult func prepareHome(in parent: URL? = nil) throws -> PhotoHome {
    guard let db = gallery.db else { throw StudioError("图库索引不可用。") }
    if let existing = try db.get(PhotoHome.self, "home") {
      guard existing.valid else { throw StudioError("原片目录离线或被移动，请先恢复原位置。") }
      home = existing
      return existing
    }
    guard try db.roots().isEmpty else { throw StudioError("发现其他来源，已暂停建库。") }
    let parent =
      parent ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
    let fresh = try PhotoHome.create(in: parent)
    try db.transaction {
      try db.put(fresh, "home")
      try db.add(fresh.root)
    }
    home = fresh
    publishHome()
    watch.refresh()
    gallery.select(fresh.root.id)
    return fresh
  }
  func chooseImport() {
    guard importJob == nil, !gallery.moving, !editorBusy, !assistant.working else { return }
    let d = NSOpenPanel()
    d.canChooseFiles = true
    d.canChooseDirectories = true
    d.allowsMultipleSelection = true
    d.message = "复制所选照片或文件夹内的照片，按拍摄日期归档。保留来源文件。"
    d.prompt = "导入光屿"
    guard d.runModal() == .OK else { return }
    if !inGallery {
      leaveDesk()
      guard inGallery else { return }
    }
    importPhotos(d.urls)
  }
  func importPhotos(_ files: [URL], parent: URL? = nil) {
    guard importJob == nil else { return }
    do {
      let target = try prepareHome(in: parent)
      gallery.cancel()
      gallery.stopClean()
      gallery.find("")
      gallery.error = ""
      importStatus = "正在读取照片"
      importJob = Task { [self] in
        defer {
          importJob = nil
          watch.checkNow()
          gallery.repeatReview()
        }
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
          try PhotoImport.run(files, into: target) { [weak self] i, n in
            Task { @MainActor in
              if self?.importJob != nil { self?.importStatus = "正在归档 \(i) / \(n)" }
            }
          }
        }
        do {
          let result = try await withTaskCancellationHandler(
            operation: { try await worker.value }, onCancel: { worker.cancel() })
          var report = ["已导入 \(result.added) 张"]
          if result.skipped > 0 { report.append("已跳过 \(result.skipped) 张相同文件") }
          if result.undated > 0 { report.append("\(result.undated) 张日期待确认") }
          if result.failed > 0 { gallery.error = "\(result.failed) 张未导入 · " + result.issue }
          importStatus = report.joined(separator: " · ")
        } catch {
          importStatus = ""
          gallery.error = error.localizedDescription
        }
      }
    } catch { gallery.error = error.localizedDescription }
  }
}
