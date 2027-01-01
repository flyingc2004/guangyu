import AppKit
import Foundation
import SwiftUI

@main struct WorkspaceTests {
  @MainActor static func main() async throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let s = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    s.start(root: root)
    defer {
      s.stop()
      try? FileManager.default.removeItem(at: root)
    }
    let content = NSHostingView(rootView: Workspace(s: s).environment(\.colorScheme, .dark))
    let frame = NSRect(x: 0, y: 0, width: 1210, height: 784)
    let win = NSWindow(
      contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    win.appearance = NSAppearance(named: .darkAqua)
    win.contentView = content
    win.setContentSize(frame.size)
    func wait(_ ms: Int = 100) async throws {
      try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
    }
    func capture(_ name: String) throws {
      try FileManager.default.createDirectory(atPath: "build", withIntermediateDirectories: true)
      content.layoutSubtreeIfNeeded()
      win.display()
      let bounds = content.bounds
      let bitmap = content.bitmapImageRepForCachingDisplay(in: bounds)!
      content.cacheDisplay(in: bounds, to: bitmap)
      try bitmap.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/" + name + ".png"))
    }
    try await wait(450)
    precondition(s.ready && s.demo && s.model == .local)
    try capture("workspace")
    s.sliding(true)
    s.slider(\Tune.strength).wrappedValue = 60
    s.sliding(false)
    try await wait()
    precondition(s.draft.active.edits.ev == 0.07)
    s.change(1)
    try await wait()
    precondition(s.draft.active.tune.strength == 100)
    s.sliding(true)
    s.slider(\Tune.warmth).wrappedValue = 9
    s.sliding(false)
    try await wait()
    s.restore()
    precondition(s.draft.active.tune.warmth == 0)
    s.change(0)
    try await wait()
    precondition(s.draft.active.tune.strength == 60)
    let privatePrefs = TasteBook(entries: [.init(task: .edit, note: "LOCAL-PREF-ONLY")])
    precondition(s.assistant.memory.save(privatePrefs))
    s.assistant.record(PhotoTurn(question: "LOCAL-CHAT-ONLY", answer: "KEEP-LOCAL", task: .edit), s)
    precondition(s.assistant.gradingText(s).contains("LOCAL-CHAT-ONLY"))
    s.model = .cloud
    s.refs.append(Reference(photo: s.photo, selected: false, part: "NEVER-SEND"))
    s.setMode(.compose)
    s.analyze()
    let old = s.cloud!.id
    precondition(
      !s.cloud!.prompt.contains("LOCAL-PREF-ONLY") && !s.cloud!.prompt.contains("LOCAL-CHAT-ONLY"))
    print("PASS excluded preference and conversation from Codex prompt")
    precondition(s.cloud!.items.count == 2 && !s.cloud!.prompt.contains("NEVER-SEND"))
    s.cloud = nil
    s.authorize(old)
    precondition(!s.busy)
    s.prompt = "NEW-REQUEST"
    s.analyze()
    precondition(s.cloud!.id != old && s.cloud!.prompt.contains("NEW-REQUEST"))
    s.authorize(old)
    precondition(s.cloud != nil && s.progress.isEmpty)
    s.cloud = nil
    let id = try String(contentsOf: root.appendingPathComponent("active"), encoding: .utf8)
    let dir = root.appendingPathComponent(id)
    let stamp = "7-67894562000"
    func write(_ key: String, _ value: String) throws {
      try Data(value.utf8).write(to: dir.appendingPathComponent(key), options: .atomic)
    }
    try write("owner", stamp)
    try write(stamp + ".alive", "yes")
    let jpeg = try Engine.jpeg(s.photo.image)
    try jpeg.write(to: dir.appendingPathComponent(stamp + ".jpg"))
    try write("incoming", "id\t\(stamp)\nname\t测试初修.jpg\n")
    try await wait(800)
    precondition(
      s.stamp == stamp && s.connected && s.model == .local && !s.demo && s.prompt.isEmpty
        && s.refs.isEmpty)
    s.handleSave()
    s.showSave = false
    precondition(
      !FileManager.default.fileExists(atPath: dir.appendingPathComponent(stamp + ".request").path))
    s.change(1)
    s.slider(\Tune.strength).wrappedValue = 60
    try await wait()
    s.handleSave()
    s.save(check: false)
    let req = s.ticket!
    precondition(tryContents(dir, stamp + ".request").contains("contrast\t11.0"))
    try FileManager.default.removeItem(at: dir.appendingPathComponent(stamp + ".request"))
    try write(req.id + ".result", "id\t\(req.id)\ncopy\t890\nsaved\tyes\nerror\tproof failed\n")
    try await wait(700)
    precondition(s.copyID == "890" && s.needsCheck && !s.canSave)
    s.save(check: true)
    let second = s.ticket!
    precondition(tryContents(dir, stamp + ".request").contains("action\tcheck"))
    try jpeg.write(to: dir.appendingPathComponent(second.id + ".jpg"))
    try write(second.id + ".result", "id\t\(second.id)\ncopy\t890\nsaved\tyes\ndone\tyes\n")
    try await wait(700)
    precondition(s.isProof && !s.needsCheck && s.saveTitle == "更新此副本")
    try capture("proof")
    if CommandLine.arguments.contains("--measure") {
      let bench = "Tests/Fixtures/bench.png"
      let image = FileManager.default.fileExists(atPath: bench) ? bench : "Resources/coast.png"
      s.load(try Picture(url: URL(fileURLWithPath: image)), nil)
      s.draft = Draft(.demonstration, origin: "内置示例")
      s.render()
      try await wait(500)
      let binding = s.slider(\Tune.strength)
      let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
      for reduced in [false, true] {
        s.reduceDuringAdjustment = reduced
        let begin = CFAbsoluteTimeGetCurrent()
        var samples = [Double]()
        var drawn = [Double]()
        s.sliding(true)
        while CFAbsoluteTimeGetCurrent() - begin < 10 {
          let now = CFAbsoluteTimeGetCurrent()
          binding.wrappedValue = Double(1 + samples.count % 99)
          while s.rendering { try await Task.sleep(nanoseconds: 400_000) }
          autoreleasepool {
            content.layoutSubtreeIfNeeded()
            win.display()
            drawn.append((CFAbsoluteTimeGetCurrent() - now) * 1000)
            content.cacheDisplay(in: content.bounds, to: bitmap)
          }
          let ms = (CFAbsoluteTimeGetCurrent() - now) * 1000
          samples.append(ms)
          if ms < 16 { try await wait(Int(16 - ms)) }
        }
        drawn.sort()
        print(
          "Input to window display, before capture", s.preview.width, "p95",
          drawn[drawn.count * 95 / 100], "ms")
        s.sliding(false)
        try await wait(100)
        precondition(s.ready && s.preview.width == 2048)
        samples.sort()
        print(
          "Window bitmap test", s.preview.width, s.preview.height, "count", samples.count, "p95",
          samples[samples.count * 95 / 100], "median", samples[samples.count / 2], "ms")
      }
    }
    print(
      "PASS SwiftUI workspace, independent variants, undo, cancel, stale authorization, local defaults, confirmed save, recheck, proof switch."
    )
  }
  static func tryContents(_ url: URL, _ file: String) -> String {
    (try? String(contentsOf: url.appendingPathComponent(file), encoding: .utf8)) ?? ""
  }
}
