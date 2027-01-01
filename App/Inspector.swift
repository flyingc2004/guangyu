import AppKit
import SwiftUI

struct Inspector: View {
  @ObservedObject var s: Studio
  @Stored var details = false
  func slider(
    _ title: String, _ key: WritableKeyPath<Tune, Double>, _ range: ClosedRange<Double>,
    _ step: Double = 1
  ) -> some View {
    let v = s.draft.active.tune[keyPath: key]
    let show =
      key == \Tune.ev
      ? String(format: "%+.2f EV", v)
      : key == \Tune.strength ? "\(Int(v))%" : String(format: "%+.0f", v)
    return VStack(spacing: 1) {
      HStack {
        Text(title)
        Spacer()
        Text(show).monospacedDigit().foregroundStyle(Color.tintMint)
      }
      Slider(
        value: Binding(
          get: { s.draft.active.tune[keyPath: key] },
          set: { s.slider(key).wrappedValue = ($0 / step).rounded() * step }), in: range,
        onEditingChanged: s.sliding
      ).controlSize(.small)
    }.font(.system(size: 12, weight: .medium))
  }
  var model: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label(
          s.model == .local ? "本机" : "每次发送前确认", systemImage: s.model == .local ? "lock" : "cloud"
        ).font(.caption).foregroundStyle(Color.ash)
        Spacer()
        if s.model == .local {
          Button("本机服务") { s.showService = true }.buttonStyle(.plain).font(.caption)
            .foregroundStyle(Color.ash)
        }
      }
      Picker("模型", selection: $s.model) {
        ForEach(Provider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
      RefStrip(s: s)
      if s.stale { Text("参考图已调整。当前画面仍使用上一版方案。").font(.caption).foregroundStyle(.orange) }
    }
  }
  func tab(_ n: Int) -> some View {
    Button {
      s.change(n)
    } label: {
      VStack(spacing: 6) {
        StyleImage(photo: s.photo, edits: s.draft.options[n].edits)
          .frame(height: 74).clipShape(RoundedRectangle(cornerRadius: 5))
          .overlay(
            RoundedRectangle(cornerRadius: 5).strokeBorder(
              s.draft.selected == n ? Color.tintMint : .clear, lineWidth: 2))
        Text(n == 0 ? "自然精修" : "大胆方案").font(.caption).foregroundStyle(
          s.draft.selected == n ? Color.tintMint : Color.ash)
      }.frame(maxWidth: .infinity)
    }.buttonStyle(.plain)
  }
  var plans: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 7) {
        tab(0)
        tab(1)
      }
      if s.draft.origin != "手动调色" {
        HStack(alignment: .firstTextBaseline) {
          Text(s.draft.active.recipe.name).font(.system(size: 16, weight: .semibold)).lineLimit(2)
          Spacer()
          Text(s.draft.origin).font(.system(size: 11)).foregroundStyle(Color.ash).fixedSize()
        }
        Text(s.draft.active.recipe.reason).font(.system(size: 12)).lineSpacing(3).fixedSize(
          horizontal: false, vertical: true
        ).foregroundStyle(Color.ash).textSelection(.enabled)
      }
      if !s.draft.notes.isEmpty && s.draft.origin != "内置示例" {
        Text("手动建议 · " + s.draft.notes).font(.system(size: 11.5)).lineSpacing(2).foregroundStyle(
          Color.ash
        ).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
  var tuning: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("微调").font(.headline)
        Spacer()
        Button {
          s.restore()
        } label: {
          Label("撤销", systemImage: "arrow.uturn.backward")
        }.disabled(s.undo.isEmpty)
        Button("重置") { s.reset() }.disabled(s.draft.active.tune == Tune())
      }.buttonStyle(.plain).foregroundStyle(Color.ash).font(.caption)
      slider("风格强度", \Tune.strength, 0...100)
      slider("冷暖微调", \Tune.warmth, -60...60)
      slider("对比微调", \Tune.contrast, -60...60)
      slider("曝光微调", \Tune.ev, -2...2, 0.05)
      DisclosureGroup("查看当前参数增量", isExpanded: $details) {
        let e = s.draft.active.edits
        let labels = [
          "曝光 EV", "对比度", "高光", "阴影", "饱和度", "冷暖", "黑位抬升", "暗部色相", "暗部强度", "高光色相", "高光强度",
        ]
        VStack(spacing: 5) {
          ForEach(0..<Edits.keys.count, id: \.self) { i in
            HStack {
              Text(labels[i])
              Spacer()
              Text(String(format: i == 0 ? "%+.2f" : "%.0f", e.numbers[i])).monospacedDigit()
            }
          }
        }.padding(.vertical, 6)
      }.font(.caption).foregroundStyle(Color.ash)
    }
  }
  var footer: some View {
    VStack(alignment: .leading, spacing: 9) {
      if let ticket = s.ticket {
        HStack {
          ProgressView().controlSize(.small)
          Text(ticket.check ? "正在重新核对副本" : "正在保存并自动核对…")
        }
      } else if !s.progress.isEmpty {
        HStack {
          ProgressView().controlSize(.small)
          Text(s.progress)
          Spacer()
          if s.model == .local { Button("取消等待") { s.cancelLocal() }.buttonStyle(.plain) }
        }
      } else if s.finalizing != nil {
        HStack {
          ProgressView().controlSize(.small)
          Text("正在导出高清成片")
          Spacer()
        }
      } else if let f = s.currentFile {
        if let r = s.records[f], !r.failure.isEmpty {
          Text(r.failure).foregroundStyle(.orange).lineLimit(3).font(.caption)
          Button("重新核对") { s.retryDesk(f) }
        } else if s.batch?.catalog == "" {
          Button("设置精修目录") {
            s.showHelp = true
          }.buttonStyle(Tile())
        } else if !s.correctCatalog {
          Button("保存草稿并返回图库") { s.leaveDesk() }.buttonStyle(Tile())
        } else if let r = s.activeRecord, r.revision == 0 {
          Button("显影当前版本") { s.persistEdit(force: true) }.buttonStyle(Tile()).disabled(!s.ready)
        }
        Button {
          s.finishEdit()
        } label: {
          Text(
            s.activeRecord?.complete == true && s.gallery.outputs[f.path]?.last?.file.valid == true
              ? "返回已精修" : "完成精修"
          ).frame(maxWidth: .infinity)
        }
        .buttonStyle(Tile(primary: true, height: 38)).disabled(!s.canFinish)
      } else if s.needsCheck {
        Button {
          s.save(check: true)
        } label: {
          Label("重新核对副本", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
        }.buttonStyle(Tile(primary: true, height: 40)).disabled(!s.connected || s.locked)
      } else if s.isProof {
        Button {
          s.comparison = .base
        } label: {
          Text("继续微调").frame(maxWidth: .infinity)
        }.buttonStyle(Tile(primary: true, height: 40))
        Text("再次保存会更新本次的同一份虚拟副本。").font(.caption).foregroundStyle(Color.ash)
      } else {
        Button {
          s.handleSave()
        } label: {
          Label(
            s.saveTitle, systemImage: s.stamp == nil ? "square.and.arrow.up" : "square.on.square"
          ).frame(maxWidth: .infinity)
        }.buttonStyle(Tile(primary: true, height: 40)).disabled(!s.canSave)
        Text(
          s.stamp == nil
            ? "长边最多 2,048 px。要导出高清成片，请从图库进入精修。"
            : s.connected ? "当前为光屿预览。确认后才写入副本并核对 LR 显影。" : "Lightroom 连接已断开，请检查插件后重新发送。"
        )
        .font(.caption).lineSpacing(2).foregroundStyle(Color.ash).fixedSize(
          horizontal: false, vertical: true)
      }
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
  }
  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          model
          if s.draft.origin == "模板" {
            Text(s.draft.active.recipe.name).font(.headline).foregroundStyle(Color.tintMint)
              .frame(maxWidth: .infinity, alignment: .leading)
          } else if s.draft.origin != "手动调色" {
            Divider()
            plans
          }
          Divider()
          tuning
        }.padding(17).disabled(s.busy || s.isProof)
      }
      Divider()
      footer
    }.background(Color.pane)
  }
}
struct CloudSheet: View {
  @ObservedObject var s: Studio
  let packet: Packet
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      Label("这次发送给 Codex 的内容", systemImage: "lock.shield").font(.title2.bold())
      Text(
        "将提交以下 \(packet.items.count) 张压缩预览、下方文字和参数格式。一次确认仅授权本次任务，Codex 可能执行多次底层请求。画面中的人脸和文字仍然可见。"
      ).foregroundStyle(Color.ash).fixedSize(horizontal: false, vertical: true)
      ScrollView(.horizontal) {
        HStack(spacing: 14) {
          ForEach(packet.items.indices, id: \.self) { i in
            VStack(alignment: .leading) {
              if let pic = NSImage(data: packet.items[i]) {
                Image(nsImage: pic).resizable().scaledToFit().frame(width: 180, height: 115)
                  .background(Color.well).clipShape(RoundedRectangle(cornerRadius: 6))
              }
              Text(packet.captions[i]).font(.callout.bold())
              Text("\(packet.items[i].count/1024) KB · JPEG").foregroundStyle(Color.ash).font(
                .caption)
            }
          }
        }
      }.frame(height: 170)
      ScrollView {
        Text(packet.prompt).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          .font(.callout).lineSpacing(3).padding(12)
      }.background(Color.well, in: RoundedRectangle(cornerRadius: 9))
      Text("使用本机 Codex CLI 登录。应用会重编码预览，去掉原文件名、路径和拍摄元数据。不会附带其他对话或整本图库。").font(.caption)
        .foregroundStyle(Color.ash).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("取消，不发送") { s.cloud = nil }.keyboardShortcut(.cancelAction).buttonStyle(Tile())
        Spacer()
        Button("仅确认本次发送") { s.authorize(packet.id) }.buttonStyle(Tile(primary: true))
      }
    }.padding(22).frame(width: 650, height: 600).background(Color.pane)
  }
}

struct StyleImage: View {
  var photo: Picture, edits: Edits
  @Stored var image: CGImage?
  var body: some View {
    GeometryReader { proxy in
      Image(decorative: image ?? photo.image, scale: 1).resizable().scaledToFill()
        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
    }.task(id: photo.id.uuidString + edits.numbers.description) {
      let source = photo.image
      let e = edits
      try? await Task.sleep(nanoseconds: 85_000_000)
      guard !Task.isCancelled else { return }
      let result = await Task.detached(priority: .utility) {
        try? Engine.render(Engine.dragPreview(source) ?? source, e)
      }.value
      if !Task.isCancelled { image = result }
    }
  }
}
