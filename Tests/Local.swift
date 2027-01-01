import AppKit
import Foundation

@main struct TryLocal {
  static func main() async throws {
    let q = Qwen(port: 18085)
    let photo = try Picture(url: URL(fileURLWithPath: "Resources/coast.png"))
    let other = try Picture(url: URL(fileURLWithPath: "Resources/peak.png"))
    var refs = [Reference(photo: other, part: "高光"), Reference(photo: photo, part: "暗部")]
    var last: Variant? = nil
    for mode in [MatchMode.one, .blend, .compose, .compose] {
      let packet = try Packet(
        photo: photo, refs: refs, mode: mode, text: last == nil ? "" : "保留夕阳暖色，暗部再淡一点", last: last)
      print(mode.rawValue, packet.captions)
      let date = Date()
      let result = try await q.analyze(packet)
      print(
        "PASS", Int(-date.timeIntervalSinceNow), "s", result.gentle.name, result.gentle.reason,
        result.bold.name, result.gentle.edits.numbers, result.bold.edits.numbers)
      if mode == .compose {
        last = Variant(recipe: result.gentle)
        refs.reverse()
      }
      fflush(stdout)
    }
  }
}
