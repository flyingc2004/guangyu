import AppKit
import SwiftUI

struct ServiceView: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("本机 Qwen4", systemImage: "desktopcomputer").font(.title2.bold())
      Text(Qwen.model).font(.system(.body, design: .monospaced))
      Text("oMLX  ·  127.0.0.1:18084  ·  " + s.serviceState).foregroundStyle(Color.tintMint)
      Text("点击分析时会先检查已有服务。若没有运行，光屿会启动这台 Mac 上已安装的模型。退出光屿时，只会停止由光屿启动的服务。").fixedSize(
        horizontal: false, vertical: true
      ).foregroundStyle(Color.ash)
      SecureField("留空自动认证，或手动输入 oMLX 密钥", text: $s.apiKey).disabled(
        s.editorBusy || s.assistant.working || s.gallery.analyzing || s.watch.analyzing)
      Text("自动认证只使用已核对的 Qwen4Local 服务配置。手动密钥优先，仅本次运行有效。").font(.caption).foregroundStyle(Color.ash)
        .fixedSize(horizontal: false, vertical: true)
      Toggle("下次启动时使用高内存模式", isOn: $s.highMemory).disabled(
        s.hasService || s.editorBusy || s.assistant.working || s.gallery.analyzing
          || s.watch.analyzing)
      Text("仅在 oMLX 提示内存不足时启用。请先停止工作台启动的服务。采用独立配置，可能导致其他应用变慢。").font(.caption).foregroundStyle(
        Color.ash
      ).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button(s.hasService || s.localAccess != nil ? "重新检查" : "检查并启动") { s.startServer() }
          .buttonStyle(Tile()).disabled(
            s.editorBusy || s.assistant.working || s.gallery.analyzing || s.watch.analyzing)
        Button("停止本机服务") { s.stopServer() }.buttonStyle(Tile()).disabled(
          !s.hasService || s.editorBusy || s.assistant.working || s.gallery.analyzing
            || s.watch.analyzing)
        Spacer()
        Button("完成") { s.showService = false }.buttonStyle(Tile(primary: true)).keyboardShortcut(
          .cancelAction)
      }
    }.padding(22).frame(width: 468).background(Color.pane)
  }
}
struct Workspace: View {
  @ObservedObject var s: Studio
  @Stored var handoff = false
  var header: some View {
    HStack(spacing: 15) {
      Button {
        s.leaveDesk()
      } label: {
        Label("图库", systemImage: "chevron.left")
      }.disabled(s.editorBusy)
      Divider().frame(height: 16)
      Text(s.imageTitle).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(
        .middle)
      Spacer()
      if let b = s.batch, s.currentFile != nil {
        let ready = b.photos.filter { s.records[$0]?.source.isEmpty == false }.count
        Button {
          if !s.correctCatalog { s.showHelp = true } else { handoff.toggle() }
        } label: {
          HStack(spacing: 5) {
            Text(s.deskCaption).lineLimit(1).foregroundStyle(
              s.canFinish ? Color.tintMint : Color.ash)
            Text("\(ready)/\(b.photos.count)").monospacedDigit()
            Image(systemName: "chevron.down")
          }.font(.caption)
        }.popover(isPresented: $handoff) { BatchReport(s: s) }
      } else {
        Text(s.connected ? "Lightroom 已连接" : "本地预览").foregroundStyle(Color.ash).font(.caption)
      }
      if s.currentFile != nil {
        Button {
          s.showMask = true
        } label: {
          Label("蒙版", systemImage: "circle.lefthalf.filled")
        }
        .foregroundStyle(s.draft.mask == nil ? Color.primary : Color.tintMint)
        .disabled(!s.ready || s.isProof || s.assistant.working || s.flight?.item == s.currentFile)
      }
      Button {
        s.showLooks = true
      } label: {
        Label("模板", systemImage: "square.grid.2x2")
      }.disabled(!s.ready || s.isProof || s.assistant.working)
      Button {
        s.showHelp = true
      } label: {
        Image(systemName: "puzzlepiece.extension")
      }.help("Lightroom 精修目录")
      Button {
        s.chooseImport()
      } label: {
        Image(systemName: "folder")
      }.help("导入照片").disabled(s.editorBusy)
    }.buttonStyle(.plain).padding(.horizontal, 18).frame(height: 48).background(Color.pane)
  }
  @ViewBuilder var notice: some View {
    if !s.message.isEmpty || !s.partial.isEmpty || !s.warning.isEmpty {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: "info.circle").foregroundStyle(Color.tintMint)
        VStack(alignment: .leading, spacing: 4) {
          if !s.partial.isEmpty { Text(s.partial).foregroundStyle(.orange) }
          if !s.message.isEmpty { Text(s.message).textSelection(.enabled) }
          if !s.warning.isEmpty { Text(s.warning).foregroundStyle(.orange).textSelection(.enabled) }
        }.lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
        Button {
          s.message = ""
          s.partial = ""
          s.warning = ""
        } label: {
          Image(systemName: "xmark")
        }.buttonStyle(.plain).help("收起提示")
      }.font(.system(size: 12, weight: .medium)).padding(.vertical, 9).padding(.horizontal, 17)
        .background(Color.tintMint.opacity(0.08))
    }
  }
  var body: some View {
    VStack(spacing: 0) {
      if s.inGallery {
        ContactSheet(s: s, g: s.gallery, w: s.watch).disabled(s.sendingSelection)
      } else {
        header
        Divider()
        notice
        HStack(spacing: 0) {
          VStack(spacing: 0) {
            Compare(s: s).padding(.horizontal, 16).padding(.vertical, 12)
            if let batch = s.batch, let f = s.currentFile {
              Filmstrip(photos: batch.photos, active: f.path, records: s.records) { s.openEdit($0) }
                .disabled(s.editorBusy)
            }
          }.frame(minWidth: 495, maxWidth: .infinity, maxHeight: .infinity)
          Divider()
          Inspector(s: s).frame(width: 300)
        }
        AssistantDock(s: s, g: s.gallery, a: s.assistant).padding(.horizontal, 18).frame(height: 56)
          .background(Color.pane)
      }
    }.frame(minWidth: 890, minHeight: 615).background(Color.well).foregroundStyle(Color.primary)
      .overlay(alignment: .bottom) { AssistantOverlay(s: s, g: s.gallery, a: s.assistant) }
      .tint(Color.tintMint)
      .alert("开始新一批精修？", isPresented: $s.replaceBatch) {
        Button("保留原批次", role: .cancel) { s.pendingRedo = nil }
        Button("开始新批次") {
          s.beginBatch(redo: s.pendingRedo)
          s.pendingRedo = nil
        }
      } message: {
        Text(s.pendingRedo == nil ? "当前批次的草稿会保留。新批次只交接当前待精修的照片。" : "保留当前批次的草稿，重新精修选中的这一张。")
      }
      .sheet(isPresented: $s.showMask) { MaskPanel(s: s) }
      .sheet(isPresented: $s.showLooks) { LookPicker(s: s, library: s.looks) }
      .sheet(item: $s.cloud) { packet in CloudSheet(s: s, packet: packet) }
      .sheet(isPresented: $s.showService) { ServiceView(s: s) }
      .sheet(isPresented: $s.showHelp) { CatalogSetup(s: s) }
      .alert(s.copyID == nil ? "保存为一份虚拟副本？" : "更新本次的虚拟副本？", isPresented: $s.showSave) {
        Button("取消", role: .cancel) {}
        Button(s.saveTitle) { s.save(check: false) }
      } message: {
        Text(
          "「\(s.imageTitle)」 · \(s.outcome) · 强度 \(Int(s.draft.active.tune.strength))%。\n只使用当前选中的方案。保存后自动取回 Lightroom 显影。"
        )
      }
      .alert("替换当前草稿？", isPresented: $s.showReplace) {
        Button("保留草稿", role: .cancel) { s.replace(false) }
        Button("载入新照片") { s.replace(true) }
      } message: {
        Text("本机未保存的调色和参考图选择会清空。重新发送的照片将开启新的 Lightroom 会话。")
      }
  }
}

struct BatchReport: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let b = s.batch {
        Text("本批精修").font(.headline)
        Text(b.catalog.isEmpty ? "待确认目录" : b.catalog).font(.caption).textSelection(.enabled)
          .foregroundStyle(Color.ash)
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 9) {
            ForEach(b.photos) { f in
              if let r = s.records[f] {
                HStack {
                  Thumbnail(file: f, edge: 120).frame(width: 58, height: 40).clipShape(
                    RoundedRectangle(cornerRadius: 4))
                  VStack(alignment: .leading) {
                    Text(f.title).lineLimit(1)
                    Text(
                      !r.failure.isEmpty
                        ? r.failure : r.complete ? "已精修" : r.status.isEmpty ? "等待交接" : r.status
                    )
                    .font(.caption).foregroundStyle(r.failure.isEmpty ? Color.ash : .orange)
                    .textSelection(.enabled)
                  }
                  Spacer()
                  if !r.failure.isEmpty { Button("重新核对") { s.retryDesk(f) } }
                }
              }
            }
          }
        }.frame(maxHeight: 300)
      }
    }.frame(width: 390).padding(18).background(Color.pane)
  }
}
