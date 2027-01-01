import AppKit
import SwiftUI

@main struct LookTests {
  @MainActor static func main() async {
    do { try await run() } catch {
      print("FAIL", error)
      exit(1)
    }
  }

  @MainActor static func run() async throws {
    let ui = CommandLine.arguments.contains("--screens")
    if ui { NSApplication.shared.setActivationPolicy(.accessory) }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appendingPathComponent("portrait.jpg")
    let source = try sampleSheet()
    let image = source.cropping(to: CGRect(x: 2, y: 2, width: 380, height: 252))!
    try Engine.jpeg(image).write(to: file)
    let studio = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
    studio.start(root: dir.appendingPathComponent("test"))
    studio.timer?.invalidate()
    defer { studio.stop() }
    let db = studio.gallery.db!
    func settled() async throws {
      for _ in 0..<800 {
        if studio.ready { return }
        try await Task.sleep(nanoseconds: 100_000_000)
      }
      throw StudioError("timeout " + studio.message)
    }
    try await settled()
    let current = studio.draft
    let looks = studio.looks
    guard looks.mine.isEmpty, PhotoLook.builtIn.count == 6,
      PhotoLook.builtIn.allSatisfy({ $0.edits.legal })
    else { throw StudioError("built in templates") }
    let saved = try looks.store(studio.draft.active.edits, name: "我的海岸")
    let snapshot = try db.run("SELECT value FROM desk WHERE kind='looks'")[0][0]
    guard !snapshot.contains("prompt"), !snapshot.contains("path"), !snapshot.contains("refs")
    else { throw StudioError("privacy") }
    let check = LookLibrary()
    check.open(db)
    guard check.mine == [saved], (try? looks.store(saved.edits, name: saved.name)) == nil else {
      throw StudioError("name/persistence")
    }
    let changed = try looks.store(saved.edits, name: "海岸暖风", replacing: saved.id)
    guard changed.id == saved.id, looks.mine.count == 1 else { throw StudioError("rename") }
    studio.applyLook(PhotoLook.builtIn[1])
    try await settled()
    guard studio.draft.active.edits == PhotoLook.builtIn[1].edits, studio.previous != nil else {
      throw StudioError("apply")
    }
    studio.restore()
    try await settled()
    guard studio.draft == current else { throw StudioError("undo") }
    studio.load(try Picture(url: file), nil)
    try await settled()
    studio.applyLook(changed)
    try await settled()
    guard studio.draft.active.edits == saved.edits, studio.draft.origin == "模板" else {
      throw StudioError("reuse")
    }
    let local = studio.assistant.gradingText(studio)
    guard local.contains("主图预览亮度"), !local.contains(file.path),
      !local.contains(file.lastPathComponent)
    else { throw StudioError("photo context") }
    studio.model = .cloud
    guard !studio.assistant.gradingText(studio).contains("预览亮度") else {
      throw StudioError("cloud isolation")
    }
    studio.model = .local
    print(
      "PASS personal looks save, rename, duplicate name, re-open, direct apply, undo, reuse and context isolation"
    )
    if ui {
      func capture<V: View>(_ view: V, _ size: NSSize, _ name: String) async throws {
        let window = NSWindow(
          contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
          backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.setContentSize(size)
        try await Task.sleep(nanoseconds: 900_000_000)
        host.layoutSubtreeIfNeeded()
        window.display()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: "build/" + name + ".png"))
      }
      try await capture(
        LookPicker(s: studio, library: looks, selection: PhotoLook.builtIn[0]),
        NSSize(width: 740, height: 474), "looks-panel")
      try await capture(Workspace(s: studio), NSSize(width: 1120, height: 720), "looks-workspace")
      print("PASS offscreen previews")
    }
    if CommandLine.arguments.contains("--local-sample") {
      let matte = try SubjectMap.generate(image)
      let q = Qwen()
      try await studio.makeReady(q)
      let advice = try await q.maskAdvice(image, request: "让人像更突出，只把背景压暗一些")
      guard advice.valid, advice.target == .background, advice.ev < 0 else {
        throw StudioError("mask suggestion " + advice.reason)
      }
      let overlay = try SubjectMap.render(image, map: matte, plan: advice, overlay: true)
      let effect = try SubjectMap.render(image, map: matte, plan: advice)
      guard try Engine.jpeg(effect) != Engine.jpeg(overlay),
        try Engine.jpeg(effect) != Engine.jpeg(image)
      else { throw StudioError("mask had no effect") }
      if ui {
        try Engine.jpeg(overlay).write(to: URL(fileURLWithPath: "build/mask-zone.jpg"))
        try Engine.jpeg(effect).write(to: URL(fileURLWithPath: "build/mask-effect.jpg"))
      }
      print(
        "PASS local Vision subject matte and Qwen mask suggestion", advice.target, advice.ev,
        advice.reason)
      let detail = FrameEvidence.faceDetail(image)
      print("Fixture face detail available", detail != nil)
      let old = studio.draft
      studio.prompt = "保留风吹头发的感觉和原来的肤色"
      studio.analyze(template: PhotoLook.builtIn[1])
      try await settled()
      guard studio.draft != old, studio.draft.origin == Provider.local.rawValue,
        studio.draft.options.count == 2, studio.draft.options.allSatisfy({ $0.edits.legal })
      else { throw StudioError("template inference " + studio.message) }
      print(
        "PASS local adapted image", studio.draft.active.recipe.name,
        studio.draft.active.recipe.reason.prefix(150))
      studio.restore()
      try await settled()
      guard studio.draft == old else { throw StudioError("restore adapted") }
    }
    try looks.update([])
    check.open(db)
    guard check.mine.isEmpty, studio.draft.active.edits == saved.edits else {
      throw StudioError("deleting modified the edit")
    }
    print("PASS removal does not change existing grade")
  }
}
