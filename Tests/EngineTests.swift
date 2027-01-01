import AppKit
import Foundation
import ImageIO

@main struct Tests {
  static func main() throws {
    let photo = try Picture(url: URL(fileURLWithPath: "Resources/coast.png"))
    var tune = Tune(strength: 0, warmth: 40, contrast: 30, ev: 0.12)
    let fixed = Pair.demonstration.bold.edits
    let neutral = try Engine.render(photo.image, tune.apply(fixed))
    precondition(neutral === photo.image)
    tune = Tune(strength: 60)
    let t = tune.apply(Edits(ev: -0.50, contrast: 20, lowHue: 330, lowSat: 25))
    precondition(t.ev == -0.30 && t.contrast == 12 && t.lowHue == 330 && t.lowSat == 15)
    precondition(Tune().apply(fixed) == fixed)
    let size = CGSize(width: 2048, height: 1365)
    let context = CGContext(
      data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
      bytesPerRow: 0, space: Engine.rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(photo.image, in: CGRect(origin: .zero, size: size))
    let source = context.makeImage()!
    let final = try Engine.render(source, tune.apply(fixed))
    let jpeg = try Engine.jpeg(final)
    let src = CGImageSourceCreateWithData(jpeg as CFData, nil)!
    let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)! as NSDictionary
    precondition(
      info[kCGImagePropertyGPSDictionary] == nil && info[kCGImagePropertyPixelWidth] as? Int == 1280
        && info[kCGImagePropertyIPTCDictionary] == nil)
    let ref = Reference(photo: photo, part: "高光")
    let hidden = Reference(photo: photo, selected: false, part: "隐藏标记")
    let packet = try Packet(
      photo: photo, refs: [hidden, ref], mode: .compose, text: "x", last: nil)
    precondition(
      packet.items.count == 2 && packet.prompt.contains("高光") && !packet.prompt.contains("隐藏标记")
        && !packet.prompt.contains("coast.png"))
    let invalid = String(decoding: try JSONEncoder().encode(Pair.demonstration), as: UTF8.self)
      .replacingOccurrences(of: "0.12", with: "42")
    precondition((try? Packet.decode(invalid)) == nil)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let lr = try Lightroom(root: root)
    let stamp = "42-1230000"
    func put(_ path: String, _ str: String) throws {
      try Data(str.utf8).write(to: lr.file(path), options: .atomic)
    }
    try put("owner", stamp)
    try put(stamp + ".alive", "yes")
    try jpeg.write(to: lr.file(stamp + ".jpg"))
    try put(
      "incoming", "id\t" + stamp + "\nname\tSample\r\n".replacingOccurrences(of: "\r", with: ""))
    let got = try lr.receive()
    precondition(got?.stamp == stamp && got?.photo.name == "Sample")
    let ticket = try lr.submit(stamp, edits: t, snapshot: final, check: false)
    precondition(lr.dict(stamp + ".request")?["ev"] == "-0.3")
    precondition((try? lr.submit(stamp, edits: t, snapshot: final, check: false)) == nil)
    try FileManager.default.removeItem(at: lr.file(stamp + ".request"))
    try put(ticket.id + ".result", "id\t\(ticket.id)\ncopy\t99\nsaved\tyes\nerror\tFailed\n")
    let r = try lr.response(ticket, expected: nil)!
    precondition(r.copy == "99" && r.saved && r.photo == nil)
    let recheck = try lr.submit(stamp, edits: t, snapshot: final, check: true)
    precondition(lr.dict(stamp + ".request")?["action"] == "check")
    try jpeg.write(to: lr.file(recheck.id + ".jpg"))
    try put(recheck.id + ".result", "id\t\(recheck.id)\ncopy\t99\nsaved\tyes\ndone\tyes\n")
    let again = try lr.response(recheck, expected: "99")
    precondition(again?.photo != nil)
    lr.close()
    print(
      "PASS 0/60/100, JPEG, packet, range, bridge including saved but proof missing, check-only, duplicate guard."
    )
    var times = [Double]()
    let start = CFAbsoluteTimeGetCurrent()
    var index = 0
    while CFAbsoluteTimeGetCurrent() - start < 10 {
      let a = CFAbsoluteTimeGetCurrent()
      tune.strength = Double(1 + index % 100)
      try autoreleasepool {
        let im = try Engine.render(source, tune.apply(fixed))
        context.draw(im, in: CGRect(origin: .zero, size: size))
      }
      let ms = (CFAbsoluteTimeGetCurrent() - a) * 1000
      times.append(ms)
      index += 1
      if ms < 16 { Thread.sleep(forTimeInterval: (16 - ms) / 1000) }
    }
    times.sort()
    print(
      "2048 x 1365, 10s, Core Image and bitmap draw, count", times.count, "median",
      times[times.count / 2], "p95", times[times.count * 95 / 100], "ms")
  }
}
