import AppKit
import SwiftUI

extension Color {
  private static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
      })
  }
  static let tintMint = adaptive(
    NSColor(srgbRed: 0.59, green: 0.88, blue: 0.82, alpha: 1),
    NSColor(srgbRed: 0.03, green: 0.38, blue: 0.33, alpha: 1))
  static let pane = adaptive(NSColor(white: 0.139, alpha: 1), NSColor(white: 0.985, alpha: 1))
  static let well = adaptive(NSColor(white: 0.098, alpha: 1), NSColor(white: 0.925, alpha: 1))
  static let stroke = Color.primary.opacity(0.12)
  static let ash = adaptive(NSColor(white: 0.74, alpha: 1), NSColor(white: 0.32, alpha: 1))
}
struct Tile: ButtonStyle {
  var primary = false
  var isOn = false
  var height: CGFloat = 32
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .semibold))
      .padding(.horizontal, 12).frame(height: height)
      .foregroundStyle(primary ? Color.well : (isOn ? .tintMint : .primary))
      .background(
        primary
          ? Color.tintMint : (isOn ? Color.tintMint.opacity(0.13) : Color.primary.opacity(0.045)),
        in: RoundedRectangle(cornerRadius: 6)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 6).stroke(
          isOn ? Color.tintMint.opacity(0.27) : Color.stroke, lineWidth: 0.8)
      )
      .opacity(enabled ? (configuration.isPressed ? 0.62 : 1) : 0.36)
      .contentShape(Rectangle())
  }
}
typealias Stored<T> = SwiftUI.State<T>
struct Compare: View {
  @ObservedObject var s: Studio
  @Stored var comparing = false
  @Stored var split = 0.47
  @Stored var zoom = 1.0
  @Stored var drag = CGSize.zero
  @Stored var anchor = CGSize.zero
  @Stored var scale = 1.0
  func reset() {
    drag = .zero
    anchor = .zero
    zoom = 1
    scale = 1
  }
  func tag(_ text: String) -> some View {
    Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6))
  }
  var controls: some View {
    HStack(spacing: 8) {
      ForEach(Comparison.allCases, id: \.self) { c in
        if c == .base || (c == .last && s.previous != nil)
          || (c == .proof && s.proof != nil && s.currentFile == nil)
        {
          Button(c == .proof ? c.rawValue : "对比" + c.rawValue) {
            if s.currentFile != nil { comparing = !comparing || s.comparison != c }
            s.comparison = c
          }
          .buttonStyle(
            Tile(isOn: s.comparison == c && (s.currentFile == nil || comparing), height: 26))
        }
      }
      Spacer()
      Text("\(s.photo.image.width) × \(s.photo.image.height)").font(.caption).monospacedDigit()
        .foregroundStyle(Color.ash)
      Divider().frame(height: 16)
      Button {
        reset()
      } label: {
        Image(systemName: "arrow.down.right.and.arrow.up.left")
      }.help("适合窗口")
      Button {
        zoom = max(1, zoom / 1.4)
        scale = zoom
        drag = .zero
        anchor = .zero
      } label: {
        Image(systemName: "minus.magnifyingglass")
      }.disabled(zoom <= 1)
      Text("\(Int(zoom*100))%").font(.caption).monospacedDigit().frame(width: 39)
      Button {
        zoom = min(6, zoom * 1.4)
        scale = zoom
      } label: {
        Image(systemName: "plus.magnifyingglass")
      }.disabled(zoom >= 6)
    }.buttonStyle(.plain).foregroundStyle(Color.ash)
  }
  func show(_ pic: CGImage, _ base: CGSize) -> some View {
    Image(decorative: pic, scale: 1, orientation: .up).resizable().interpolation(
      s.dragging ? .low : .high
    )
    .scaledToFit().frame(width: base.width * zoom, height: base.height * zoom).offset(drag)
    .frame(width: base.width, height: base.height).clipped()
  }
  var body: some View {
    VStack(spacing: 10) {
      controls
      GeometryReader { geo in
        let ratio = Double(s.left.width) / Double(s.left.height)
        let w = min(geo.size.width, geo.size.height * ratio)
        let h = w / ratio
        let base = CGSize(width: w, height: h)
        let showSplit = s.currentFile == nil || comparing
        let x = showSplit ? split * w : 0
        ZStack(alignment: .leading) {
          ZStack {
            show(s.left, base)
            show(s.right, base).mask(alignment: .trailing) {
              Rectangle().frame(width: max(0, w - x))
            }
          }.contentShape(Rectangle())
            .gesture(
              DragGesture(minimumDistance: 1).onChanged { g in
                if zoom > 1 {
                  let limitX = w * (zoom - 1) / 2
                  let limitY = h * (zoom - 1) / 2
                  drag = CGSize(
                    width: max(-limitX, min(limitX, anchor.width + g.translation.width)),
                    height: max(-limitY, min(limitY, anchor.height + g.translation.height)))
                } else {
                  split = max(0, min(1, g.location.x / w))
                }
              }.onEnded { _ in anchor = drag }
            )
            .simultaneousGesture(
              MagnificationGesture().onChanged { v in
                zoom = max(1, min(6, scale * v))
                drag = .zero
                anchor = .zero
              }.onEnded { _ in scale = zoom }
            )
            .onTapGesture(count: 2) {
              if zoom > 1 {
                reset()
              } else {
                zoom = 2
                scale = 2
              }
            }
          if showSplit {
            VStack {
              HStack {
                if x > 75 { tag(s.isProof ? "保存前预览" : s.comparison == .last ? "上一版" : "我的初修") }
                Spacer()
                if w - x > 75 { tag(s.isProof ? "Lightroom 显影" : s.outcome) }
              }
              Spacer()
            }.padding(12).foregroundStyle(.white).allowsHitTesting(false)
            ZStack {
              Rectangle().fill(.white.opacity(0.88)).frame(width: 1.5).shadow(radius: 1)
              HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Image(systemName: "chevron.right")
              }.font(.system(size: 10, weight: .heavy)).foregroundStyle(Color.well)
                .frame(width: 32, height: 32).background(.white, in: Circle()).shadow(
                  color: .black.opacity(0.3), radius: 4)
            }.frame(width: 36, height: h).contentShape(Rectangle()).offset(x: x - 18)
              .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("split")).onChanged { g in
                  split = max(0, min(1, g.location.x / w))
                }
              )
              .accessibilityLabel("对比分隔线")
          }
        }.frame(width: w, height: h).coordinateSpace(name: "split")
          .clipShape(RoundedRectangle(cornerRadius: 6)).frame(
            maxWidth: .infinity, maxHeight: .infinity)
      }
    }.onChange(of: s.photo.id) { _, _ in
      reset()
      comparing = false
      split = 0.47
    }
  }
}
struct RefStrip: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("参考图").font(.system(size: 12, weight: .medium))
        Spacer()
        Button {
          s.open(true)
        } label: {
          Image(systemName: "plus")
        }.buttonStyle(.plain).help("添加参考图")
      }
      if !s.refs.isEmpty {
        Picker("参考方式", selection: Binding(get: { s.mode }, set: { s.setMode($0) })) {
          ForEach(MatchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(alignment: .top, spacing: 8) {
            ForEach($s.refs) { $r in
              VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                  Button {
                    s.select(r.id)
                  } label: {
                    Image(decorative: r.photo.image, scale: 1).resizable().scaledToFill().frame(
                      width: 83, height: 57
                    ).clipped()
                      .clipShape(RoundedRectangle(cornerRadius: 5))
                      .opacity(r.selected ? 1 : 0.5)
                      .overlay(
                        RoundedRectangle(cornerRadius: 5).strokeBorder(
                          r.selected ? Color.tintMint : .clear, lineWidth: 2))
                  }.buttonStyle(.plain).help(r.photo.name)
                  Button {
                    s.refs.removeAll { $0.id == r.id }
                  } label: {
                    Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(.white)
                      .padding(4).background(
                        .black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                  }.buttonStyle(.plain).padding(3)
                }
                if s.mode == .compose {
                  Picker("提取", selection: $r.part) {
                    ForEach(["整体", "高光", "暗部", "中间调", "肤色", "对比", "色彩"], id: \.self) {
                      Text($0).tag($0)
                    }
                  }.labelsHidden().controlSize(.small).frame(width: 83)
                }
              }
            }
          }
        }
      }
    }.disabled(s.busy || s.isProof)
  }
}
