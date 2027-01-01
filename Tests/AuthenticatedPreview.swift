import AppKit
import Foundation
import SwiftUI

// Needs the already-running production listener. No bridge or real user photo is touched.
@main struct AuthenticatedPreview {
  @MainActor static func main() async {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let s = Studio(sample: URL(fileURLWithPath: "Resources/coast.png"))
    func until(_ seconds: Double, _ condition: () -> Bool) async throws {
      let start = Date()
      while !condition() {
        guard -start.timeIntervalSinceNow < seconds else { throw StudioError("测试超时") }
        try await Task.sleep(nanoseconds: 100_000_000)
      }
    }
    do {
      guard LocalAccess.profile() != nil else { throw StudioError("未识别到本机服务。") }
      try await until(8) { s.ready }
      s.startServer()
      try await until(12) { !s.busy }
      guard s.localAccess == .automatic, s.apiKey.isEmpty, !s.hasService else {
        throw StudioError(s.serviceState)
      }
      print("PASS", s.localCaption, "empty manual field")
      fflush(stdout)
      let start = Date()
      s.prompt = "保留日落氛围，压住天空高光，暗部透一点。"
      s.analyze()
      try await until(180) { s.ready }
      guard
        s.message.isEmpty && s.draft.origin == Provider.local.rawValue && s.draft.options.count == 2
          && s.previous != nil && s.cloud == nil && s.ticket == nil
      else { throw StudioError(s.message) }
      print(
        "PASS", s.draft.origin, s.draft.options.map { $0.recipe.name },
        Int(-start.timeIntervalSinceNow), "s", s.preview.width, s.preview.height)
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1210, height: 784), styleMask: [.borderless],
        backing: .buffered, defer: false)
      let content = NSHostingView(rootView: Workspace(s: s).environment(\.colorScheme, .dark))
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = content
      window.setContentSize(NSSize(width: 1210, height: 784))
      try await Task.sleep(nanoseconds: 300_000_000)
      content.layoutSubtreeIfNeeded()
      window.display()
      try FileManager.default.createDirectory(atPath: "build", withIntermediateDirectories: true)
      let b = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
      content.cacheDisplay(in: content.bounds, to: b)
      try b.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/auth-preview.png"))
      s.stop()
    } catch {
      s.stop()
      print("FAIL", error.localizedDescription)
      exit(1)
    }
  }
}
