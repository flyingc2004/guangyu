import AppKit
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct StudioError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct Edits: Codable, Equatable {
  var ev = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, sat = 0.0
  var warm = 0.0, fade = 0.0, lowHue = 0.0, lowSat = 0.0, highHue = 0.0, highSat = 0.0
  static let keys = [
    "ev", "contrast", "highlights", "shadows", "sat", "warm", "fade", "lowHue", "lowSat", "highHue",
    "highSat",
  ]
  var numbers: [Double] {
    [ev, contrast, highlights, shadows, sat, warm, fade, lowHue, lowSat, highHue, highSat]
  }
  static let labels = [
    "曝光", "对比度", "高光", "阴影", "饱和度", "冷暖", "黑位抬升", "暗部色相", "暗部强度", "高光色相", "高光强度",
  ]
  static let ranges: [ClosedRange<Double>] = [
    -2...2, -80...80, -100...100, -100...100, -80...80, -80...80, 0...100, 0...360, 0...50,
    0...360, 0...50,
  ]
  var legal: Bool {
    return zip(numbers, Self.ranges).allSatisfy { $1.contains($0) && $0.isFinite }
  }
  var fields: [String: String] {
    Dictionary(uniqueKeysWithValues: zip(Self.keys, numbers.map { String($0) }))
  }
  var isNeutral: Bool {
    ev == 0 && contrast == 0 && highlights == 0 && shadows == 0 && sat == 0 && warm == 0
      && fade == 0 && lowSat == 0 && highSat == 0
  }
}
struct Recipe: Codable, Equatable {
  var name: String
  var reason: String
  var edits: Edits
}
struct Pair: Codable {
  var gentle: Recipe
  var bold: Recipe
  var notes: String
  var valid: Bool {
    [gentle, bold].allSatisfy {
      !$0.name.isEmpty && $0.name.count <= 36 && !$0.reason.isEmpty && $0.reason.count <= 1200
        && $0.edits.legal
    } && notes.count <= 1200
  }
  static let demonstration = Pair(
    gentle: Recipe(
      name: "暖调胶片", reason: "保留夕阳的暖意，压低高光，稍微提亮暗部。",
      edits: Edits(
        ev: 0.12, contrast: 10, highlights: -25, shadows: 16, sat: 6, warm: 18, fade: 31,
        lowHue: 205, lowSat: 6, highHue: 38, highSat: 18)),
    bold: Recipe(
      name: "冷调电影", reason: "把暗部推向青灰，压低饱和度，用暖色高光保留灯塔旁的日落。",
      edits: Edits(
        ev: -0.14, contrast: 28, highlights: -8, shadows: -3, sat: -19, warm: -28, fade: 12,
        lowHue: 202, lowSat: 33, highHue: 34, highSat: 14)), notes: "内置示例，可直接试调。点分析后会按照片重新生成两版。")
}
struct Tune: Codable, Equatable {
  var strength = 100.0, warmth = 0.0, contrast = 0.0, ev = 0.0
  func apply(_ e: Edits) -> Edits {
    let t = max(0, min(1, strength / 100))
    if t == 0 { return Edits() }
    func n(_ v: Double, _ limit: Double = 100) -> Double {
      max(-limit, min(limit, (v * t).rounded()))
    }
    return Edits(
      ev: max(-2, min(2, ((ev + e.ev) * t * 100).rounded() / 100)),
      contrast: n(contrast + e.contrast, 80), highlights: n(e.highlights), shadows: n(e.shadows),
      sat: n(e.sat), warm: n(warmth + e.warm, 80), fade: n(e.fade), lowHue: e.lowHue,
      lowSat: n(e.lowSat), highHue: e.highHue, highSat: n(e.highSat))
  }
}
struct Variant: Codable, Equatable {
  var recipe: Recipe
  var tune = Tune()
  var edits: Edits { tune.apply(recipe.edits) }
}
struct Picture: Identifiable {
  let id = UUID()
  let name: String
  let image: CGImage
  let source: URL?
  let px: String
  var size: CGSize { CGSize(width: image.width, height: image.height) }
  init(url: URL, name: String? = nil, keep: Bool = true, limit: Int = 2048) throws {
    guard
      let src = CGImageSourceCreateWithURL(
        url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { throw StudioError("无法读取照片。请确认格式和原片可用。") }
    let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    let w = p?[kCGImagePropertyPixelWidth] as? Int ?? 0
    let h = p?[kCGImagePropertyPixelHeight] as? Int ?? 0
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: limit, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
      throw StudioError("没有可用预览。RAW 请从 Lightroom 发送。")
    }
    self.image = cg
    self.name = name ?? url.lastPathComponent
    source = keep ? url : nil
    px = "\(w) × \(h)"
  }
}
struct Reference: Identifiable {
  var id = UUID()
  let photo: Picture
  var selected = true
  var part = "整体"
}
enum MatchMode: String, CaseIterable, Codable {
  case blend = "多图提炼"
  case one = "单图匹配"
  case compose = "自由组合"
}
enum Provider: String, CaseIterable {
  case local = "Qwen4 · 本地"
  case cloud = "Codex · 云端"
}
enum Engine {
  static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
  static let context = CIContext(options: [.cacheIntermediates: false, .outputColorSpace: rgb])
  static let backup = CIContext(options: [
    .useSoftwareRenderer: true, .cacheIntermediates: false, .outputColorSpace: rgb,
  ])
  static func dragPreview(_ source: CGImage) -> CGImage? {
    let scale = 1280.0 / Double(max(source.width, source.height))
    guard scale < 1,
      let ctx = CGContext(
        data: nil, width: max(1, Int(Double(source.width) * scale)),
        height: max(1, Int(Double(source.height) * scale)), bitsPerComponent: 8, bytesPerRow: 0,
        space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(source, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
    return ctx.makeImage()
  }
  static func render(_ source: CGImage, _ e: Edits) throws -> CGImage {
    if e.isNeutral { return source }
    var ci = CIImage(cgImage: source)
    if e.ev != 0 { ci = ci.applyingFilter("CIExposureAdjust", parameters: ["inputEV": e.ev]) }
    ci = ci.applyingFilter(
      "CIColorControls",
      parameters: ["inputSaturation": 1 + e.sat * 0.009, "inputContrast": 1 + e.contrast * 0.003])
    // Work in a perceptual space for the shadow and highlight controls.
    let xs = [0.0, 0.25, 0.5, 0.75, 1]
    var curve = [String: Any]()
    for (i, x) in xs.enumerated() {
      let s = e.shadows * 0.0015 * exp(-pow((x - 0.25) * 5, 2))
      let h = e.highlights * 0.00155 * exp(-pow((x - 0.8) * 5, 2))
      let f = e.fade * 0.00055 * (1 - x) * (1 - x)
      curve["inputPoint\(i)"] = CIVector(x: x, y: max(0, min(1, x + s + h + f)))
    }
    ci = ci.applyingFilter("CIToneCurve", parameters: curve)
    func tint(_ angle: Double, _ strength: Double) -> [Double] {
      (0..<3).map { cos((angle - Double($0) * 120) * Double.pi / 180) * strength * 0.002 }
    }
    let low = tint(e.lowHue, e.lowSat)
    let high = tint(e.highHue, e.highSat)
    let gain = [e.warm * 0.003, e.warm * 0.00032, -e.warm * 0.0035]
    func vector(_ n: Int) -> CIVector {
      let ratio = high[n] - low[n]
      var a = [ratio * 0.24, ratio * 0.66, ratio * 0.1]
      a[n] += 1 + gain[n]
      return CIVector(x: a[0], y: a[1], z: a[2], w: 0)
    }
    ci = ci.applyingFilter(
      "CIColorMatrix",
      parameters: [
        "inputRVector": vector(0), "inputGVector": vector(1), "inputBVector": vector(2),
        "inputBiasVector": CIVector(x: low[0] * 0.65, y: low[1] * 0.65, z: low[2] * 0.65, w: 0),
      ])
    guard
      let out = context.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: rgb)
        ?? backup.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: rgb)
    else { throw StudioError("无法渲染预览，已保留之前的画面。") }
    return out
  }
  // Rasterize into a new bitmap. Never propagate original EXIF, XMP or GPS dictionaries.
  static func jpeg(_ source: CGImage, edge: Int = 1280, quality: Double = 0.89) throws -> Data {
    let k = min(1, Double(edge) / Double(max(source.width, source.height)))
    let w = max(1, Int(Double(source.width) * k))
    let h = max(1, Int(Double(source.height) * k))
    let bytes = NSMutableData()
    guard
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let sink = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil)
    else { throw StudioError("准备 JPEG 预览失败。") }
    ctx.interpolationQuality = .high
    ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let im = ctx.makeImage() else { throw StudioError("图像解码失败。") }
    CGImageDestinationAddImage(
      sink, im, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(sink) else { throw StudioError("生成 JPEG 失败。") }
    return bytes as Data
  }
}
