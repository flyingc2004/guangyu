import AppKit
import Foundation
import SwiftUI

@main struct RoundTrip {
  @MainActor static func main() async {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let s = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = home.appendingPathComponent("Library/Application Support/GuangyuStudio/Bridge")
    let p = Process()
    func run() async throws {
      s.start(root: root)
      defer {
        s.stop()
        if p.isRunning {
          p.terminate()
          p.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: home)
      }
      let sample = home.appendingPathComponent("example.jpg")
      try Engine.jpeg(s.photo.image).write(to: sample)
      let reference = s.refs[0]
      p.executableURL = URL(fileURLWithPath: "build/lua-5.1.5/src/lua").standardizedFileURL
      p.arguments = ["Tests/FakeLightroom.lua", home.path, sample.path]
      try p.run()
      func wait(_ seconds: Double, _ predicate: () -> Bool) async throws {
        let start = Date()
        while !predicate() {
          if -start.timeIntervalSinceNow > seconds || !p.isRunning {
            throw StudioError("流程等待超时。" + s.message)
          }
          try await Task.sleep(nanoseconds: 100_000_000)
        }
      }
      try await wait(6) { s.connected && s.ready }
      s.refs = [reference]
      s.prompt = "保留夕阳暖色，暗部再淡一点"
      s.highMemory = true
      s.analyze()
      try await wait(180) { s.ready }
      guard s.draft.origin == Provider.local.rawValue else { throw StudioError(s.message) }
      print("Qwen preview", s.imageTitle, s.draft.active.recipe.name, s.draft.active.edits.numbers)
      let view = NSHostingView(rootView: Workspace(s: s).environment(\.colorScheme, .dark))
      let frame = NSRect(x: 0, y: 0, width: 1210, height: 784)
      let win = NSWindow(
        contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
      win.appearance = NSAppearance(named: .darkAqua)
      win.contentView = view
      win.setContentSize(frame.size)
      for n in [0, 1] {
        s.comparison = .base
        s.change(n)
        s.slider(\Tune.strength).wrappedValue = 60
        try await wait(2) { s.ready }
        let e = s.draft.active.edits
        if n == 0 {
          print("Rendering", s.preview.width, s.preview.height, e.numbers)
          fflush(stdout)
        }
        s.handleSave()
        guard s.showSave else { throw StudioError("未显示确认") }
        s.save(check: false)
        try await wait(10) { s.ticket == nil }
        guard s.copyID == "2", s.isProof else { throw StudioError(s.message + s.partial) }
        let stats = try String(contentsOf: home.appendingPathComponent("stats"), encoding: .utf8)
          .split(separator: ",").compactMap { Double($0) }
        print("MOCK copy count, writes, EV, contrast, highlights, shadows", stats)
        guard stats.count == 6, stats[0] == 1, stats[1] == Double(n + 1),
          abs(stats[2] - 0.3 - e.ev) < 0.001, stats[3] == e.contrast + 5,
          stats[4] == e.highlights + 2, stats[5] == e.shadows
        else { throw StudioError("参数与画面不一致") }
      }
      print(
        "PASS actual Qwen → Studio → production Send.lua + mocked host → Studio. Synthetic proof pixels only."
      )
    }
    do { try await run() } catch {
      print("FAIL", error)
      exit(1)
    }
  }
}
