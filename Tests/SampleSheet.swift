import CoreGraphics
import Foundation

// Keep optional local test photos out of the repository. Each offline test crops
// 380 × 252 tiles from a 4 × 4 sheet of distinct views of the two demo drawings.
func sampleSheet() throws -> CGImage {
  let local = URL(fileURLWithPath: "Tests/Fixtures/contact.webp")
  if CommandLine.arguments.contains("--local-sample"),
     FileManager.default.fileExists(atPath: local.path) {
    return try Picture(url: local).image
  }
  let images = try ["coast", "peak"].map {
    try Picture(url: URL(fileURLWithPath: "Resources/\($0).png")).image
  }
  guard let canvas = CGContext(data: nil, width: 1536, height: 1024, bitsPerComponent: 8,
    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else { throw StudioError("创建测试画布失败") }
  for i in 0..<16 {
    let crop = CGRect(x: (i % 4) * 240, y: (i / 4) * 90, width: 480, height: 320)
    guard let tile = images[(i + i / 4) % 2].cropping(to: crop)
    else { throw StudioError("裁切测试图失败") }
    canvas.draw(tile, in: CGRect(x: (i % 4) * 384, y: (i / 4) * 256, width: 384, height: 256))
  }
  guard let sheet = canvas.makeImage() else { throw StudioError("绘制测试图失败") }
  return sheet
}
