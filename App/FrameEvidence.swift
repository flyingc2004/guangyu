import CoreGraphics
import Foundation
import Vision

// All measurements are made on the displayed sRGB render. They are deliberately
// not described as RAW exposure measurements. No path or EXIF enters a prompt.
enum FrameEvidence {
  static func sample(_ image: CGImage, label: String) -> String {
    let n = 96
    let total = n * n
    guard
      let ctx = CGContext(
        data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: Engine.rgb,
        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return "" }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
    guard let src = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return "" }
    var hist = [Int](repeating: 0, count: 256)
    var dark = [Int](repeating: 0, count: 4)
    var bright = dark
    for i in 0..<total {
      let r = Int(src[i * 4])
      let g = Int(src[i * 4 + 1])
      let b = Int(src[i * 4 + 2])
      let lum = (54 * r + 183 * g + 19 * b) / 256
      hist[lum] += 1
      if lum < 70 {
        dark[0] += r
        dark[1] += g
        dark[2] += b
        dark[3] += 1
      }
      if lum > 184 {
        bright[0] += r
        bright[1] += g
        bright[2] += b
        bright[3] += 1
      }
    }
    func percentile(_ percent: Int) -> Int {
      var count = 0
      for i in hist.indices {
        count += hist[i]
        if count * 100 >= total * percent { return i }
      }
      return 255
    }
    func rgb(_ values: [Int]) -> String {
      guard values[3] > total / 100 else { return "样本少" }
      return values.prefix(3).map { String($0 / values[3]) }.joined(separator: "/")
    }
    return
      "\(label)预览亮度 5/50/95 分位（0–255）为 \(percentile(5))/\(percentile(50))/\(percentile(95))，暗部与亮部均色 RGB 为 \(rgb(dark))、\(rgb(bright))。"
  }

  @MainActor static func comparison(_ s: Studio) -> String {
    let selected = s.refs.filter(\.selected)
    let used = s.mode == .one ? Array(selected.prefix(1)) : selected
    var facts = [sample(s.photo.image, label: "主图")]
    for (i, ref) in used.enumerated() {
      facts.append(sample(ref.photo.image, label: "参考图\(i+1)"))
    }
    return facts.joined(separator: "\n") + "\n采样是预览的辅助依据，均色受主体颜色影响，不能单独判断白平衡或原片过曝。"
  }

  // Increase the detail available for a portrait question without training,
  // identifying the person, or adding a second model to oMLX.
  static func faceDetail(_ image: CGImage) -> (Data, String)? {
    let detection = VNDetectFaceRectanglesRequest()
    guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([detection])) != nil,
      let face = detection.results?.max(by: {
        $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
      }),
      face.confidence > 0.5
    else { return nil }
    let box = face.boundingBox
    let w = CGFloat(image.width)
    let h = CGFloat(image.height)
    let rect = CGRect(
      x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h
    )
    .insetBy(dx: -box.width * w * 0.35, dy: -box.height * h * 0.35).integral.intersection(
      CGRect(x: 0, y: 0, width: w, height: h))
    guard rect.width >= 80, rect.height >= 80, let crop = image.cropping(to: rect),
      let jpeg = try? Engine.jpeg(crop, edge: 640)
    else { return nil }
    return (
      jpeg,
      "第 2 张仅为同一画面最大人脸的局部裁切，供看眼神和肤色。脸部中心约在画面从左 \(Int(box.midX*100))%、从上 \(Int((1-box.midY)*100))%，构图以第 1 张全图为准。"
    )
  }
}
