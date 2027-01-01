import AppKit
import SwiftUI

struct CullThumb: View {
  let photo: CullPhoto
  var body: some View {
    if let image = NSImage(data: photo.thumb) {
      GeometryReader { geo in
        Image(nsImage: image).resizable().scaledToFill().frame(
          width: geo.size.width, height: geo.size.height
        ).clipped()
      }.clipShape(RoundedRectangle(cornerRadius: 6))
    }
  }
}

struct CullResults: View {
  @ObservedObject var s: Studio
  @ObservedObject var c: CullController
  @ObservedObject var w: LibraryWatch
  @Stored var compare = true
  var isLR: Bool { c.source?.session != nil }
  var body: some View {
    VStack(spacing: 0) {
      Divider()
      HStack(spacing: 0) {
        sidebar.frame(width: 219).background(Color.pane)
        Divider()
        if let g = c.active, let p = c.photo {
          viewer(g, p)
          Divider()
          inspector(g, p).frame(width: 267).background(Color.pane)
        } else {
          Text("这里暂时没有照片").foregroundStyle(Color.ash).frame(
            maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      Divider()
      HStack(spacing: 12) {
        let ids = c.eligibleInCategory
        let count = c.marked.intersection(ids).count
        let full = !ids.isEmpty && count == ids.count
        Button {
          c.selectCategory(!full)
        } label: {
          Label(
            full ? "取消本类全选" : "全选本类",
            systemImage: full ? "checkmark.square.fill" : count > 0 ? "minus.square" : "square")
        }.buttonStyle(Tile(isOn: full, height: 32)).disabled(!c.canChangeMarks || ids.isEmpty)
          .help("⌘A 仅勾选「" + c.kind.rawValue + "」中可处理的照片，跳过保留项和受保护的文件")
        Text("\(c.kind.rawValue)  \(count) / \(ids.count) 可选").font(
          .system(size: 12, weight: .medium)
        ).monospacedDigit()
        Divider().frame(height: 18)
        Text("共勾选 \(c.marked.count) 张").font(.headline)
        if !c.marked.isEmpty {
          Button("全部清空") { c.marked = [] }.buttonStyle(.plain).foregroundStyle(Color.tintMint)
            .disabled(c.busy)
        }
        Spacer()
        Text(isLR ? "只向 Lightroom 发送选择" : "保留项和受保护文件已排除").foregroundStyle(Color.ash).font(
          .caption)
        Button {
          c.prepare()
        } label: {
          Label("核对清单", systemImage: "list.bullet.rectangle")
        }.buttonStyle(Tile(primary: true, height: 34)).disabled(c.marked.isEmpty || c.busy)
      }.padding(.horizontal, 18).frame(height: 58).background(Color.pane)
    }.background(CategoryShortcut { c.selectCategory(true) })
  }
  var sidebar: some View {
    let groups = c.report.groups.filter { $0.kind == c.kind }
    return VStack(alignment: .leading, spacing: 4) {
      ForEach(CullKind.allCases, id: \.self) { kind in
        Button {
          c.filter(kind)
        } label: {
          HStack {
            Text(kind.rawValue)
            Spacer()
            Text("\(c.report.groups.lazy.filter{$0.kind==kind}.count) 组").font(.caption)
          }.frame(maxWidth: .infinity)
        }.buttonStyle(Tile(isOn: c.kind == kind, height: 30))
      }
      Divider().padding(.vertical, 6)
      ScrollView {
        LazyVStack(spacing: 6) {
          ForEach(groups) { g in
            Button {
              c.pick(g)
            } label: {
              HStack(spacing: 9) {
                CullThumb(photo: g.photos[0]).frame(width: 53, height: 49)
                VStack(alignment: .leading, spacing: 5) {
                  Text(g.photos[0].name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .truncationMode(.middle)
                  HStack(spacing: 4) {
                    Text("\(g.photos.count) 张")
                    if g.reviewed { Image(systemName: "sparkles").foregroundStyle(Color.tintMint) }
                    if g.photos.contains(where: { c.marked.contains($0.id) }) {
                      Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.orange)
                    }
                  }.font(.caption).foregroundStyle(Color.ash)
                }
                Spacer(minLength: 0)
              }.padding(7).background(
                g.id == c.groupID ? Color.tintMint.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 9)
              ).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }.id(c.kind)
    }.padding(12)
  }
  func viewer(_ group: CullGroup, _ p: CullPhoto) -> some View {
    VStack(spacing: 12) {
      HStack {
        Text(p.name).font(.headline).lineLimit(1).truncationMode(.middle)
        Spacer()
        if group.photos.count > 1 {
          Button {
            compare.toggle()
          } label: {
            Label("并排对比", systemImage: "rectangle.split.2x1")
          }.buttonStyle(Tile(isOn: compare, height: 27))
        }
      }
      HStack(spacing: 4) {
        if compare, let best = group.best, group.photos.count > 1 {
          panel(best, caption: group.label)
          if let other = group.photos.first(where: { $0.id != best.id }) {
            panel(p.id == best.id ? other : p, caption: p.id == best.id ? "对照" : "当前")
          }
        } else {
          panel(p, caption: group.kind.rawValue)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
      HStack {
        Text("双击放大  ·  拖动查看细节").font(.caption).foregroundStyle(Color.ash)
        Spacer()
        Text(p.px + "  ·  " + p.sizeText).font(.caption).foregroundStyle(Color.ash)
      }
      if group.photos.count > 1 {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 10) {
            ForEach(group.photos) { photo in
              Button {
                c.selected = photo.id
              } label: {
                CullThumb(photo: photo).frame(width: 85, height: 68).overlay(alignment: .topLeading)
                {
                  if group.keeper == photo.id {
                    badge("star.fill", Color.tintMint)
                  } else if photo.protection != nil {
                    badge("lock.fill", Color.white)
                  } else if c.marked.contains(photo.id) {
                    badge("checkmark.circle.fill", Color.orange)
                  }
                }.padding(3).overlay(
                  RoundedRectangle(cornerRadius: 8).stroke(
                    p.id == photo.id ? Color.tintMint : Color.clear, lineWidth: 2))
              }.buttonStyle(.plain).help(photo.name)
            }
          }.padding(2)
        }.frame(height: 78).id(group.id)
      }
    }.padding(15)
  }
  func badge(_ icon: String, _ color: Color) -> some View {
    Image(systemName: icon).font(.caption).foregroundStyle(color).padding(5).background(
      Color.black.opacity(0.7), in: Circle()
    ).padding(3)
  }
  func panel(_ p: CullPhoto, caption: String) -> some View {
    LocalPreview(url: p.url).id(p.stamp.mNS.description + p.id)
      .overlay(alignment: .topLeading) {
        Button {
          c.selected = p.id
        } label: {
          Text(caption + " · " + p.name).font(.caption).lineLimit(1).truncationMode(.middle)
            .padding(7).background(Color.black.opacity(0.67), in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).padding(8)
      }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay(
        RoundedRectangle(cornerRadius: 8).stroke(
          c.selected == p.id ? Color.tintMint.opacity(0.42) : Color.clear))
  }
  func inspector(_ g: CullGroup, _ p: CullPhoto) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          Label(
            g.reviewed ? "Qwen4 复核" : "本机初筛", systemImage: g.reviewed ? "sparkles" : "viewfinder"
          ).font(.headline).foregroundStyle(Color.tintMint)
          if g.keeper == p.id {
            Label(g.label, systemImage: "star.fill").font(.title3.bold())
          } else if g.flagged.contains(p.id) || g.kind == .suspect {
            Label("建议仔细核对", systemImage: "eye").foregroundStyle(Color.orange)
          }
          Text(g.explanation(p)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
          Button {
            c.review(s, all: false)
          } label: {
            Label("Qwen4 复核本组", systemImage: "sparkles").frame(maxWidth: .infinity)
          }.buttonStyle(Tile(isOn: true, height: 35)).disabled(
            c.busy || w.analyzing || s.assistant.working)
          Divider()
          Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }.buttonStyle(
            .plain
          ).foregroundStyle(Color.tintMint).help(p.id)
          if let lock = p.protection {
            Label("已保护 · " + lock, systemImage: "lock.fill").font(.caption).foregroundStyle(
              Color.orange
            ).fixedSize(horizontal: false, vertical: true)
          }
          if isLR { Text("磁盘原图预览，不含 Lightroom 调色。").font(.caption).foregroundStyle(Color.ash) }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      if g.photos.count > 1 {
        Button {
          c.keep(p)
        } label: {
          Label("设为保留", systemImage: "star").frame(maxWidth: .infinity)
        }.buttonStyle(Tile(height: 34)).disabled(c.busy || g.keeper == p.id)
      }
      Toggle(
        isLR ? "勾选待核对" : "勾选待移到废纸篓",
        isOn: Binding(
          get: { c.marked.contains(p.id) },
          set: { if $0 != c.marked.contains(p.id) { c.toggle(p) } })
      ).toggleStyle(.checkbox).disabled(!c.canChangeMarks || !g.canMark(p))
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
          Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }.padding(17)
  }
}

struct CullCheck: View {
  @ObservedObject var c: CullController
  let request: CullRequest
  @Stored var unmanaged = false
  var lr: Bool { request.session != nil }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("核对 \(request.items.count) 张照片  ·  \(request.bytes)").font(.title2.bold())
      Text(
        lr
          ? "只请求 Lightroom 重新选中下列照片。请在 Lightroom 核对后自行处理，光屿不会移动原片。"
          : "请逐项核对路径和保留项。确认后仅将下列文件移到 macOS 废纸篓。"
      ).foregroundStyle(Color.ash).lineSpacing(3)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(request.items) { item in
            HStack(alignment: .top, spacing: 12) {
              CullThumb(photo: item.photo).frame(width: 80, height: 72)
              VStack(alignment: .leading, spacing: 4) {
                Text(item.photo.name + " · " + item.kind.rawValue + " · " + item.photo.sizeText)
                  .font(.headline)
                Text(item.id).foregroundStyle(Color.ash).textSelection(.enabled)
                if let k = item.keep { Text("保留  " + k.id).foregroundStyle(Color.tintMint) }
                Text(item.reason).lineLimit(3).foregroundStyle(Color.ash)
              }.font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
          }
        }
      }.frame(height: 245)
      if !lr {
        Toggle("我已确认这些文件不由 Lightroom 或其他图库管理", isOn: $unmanaged).toggleStyle(.checkbox)
        Text("直接移动已入库的原片会导致目录丢失文件。已入库的照片请通过插件整理。").foregroundStyle(Color.orange).font(.caption)
      }
      HStack {
        Button("返回修改") { c.confirm = nil }.buttonStyle(Tile()).keyboardShortcut(.cancelAction)
        Spacer()
        Button {
          c.apply(request, unmanaged: unmanaged)
        } label: {
          Label(
            lr ? "在 Lightroom 选中 \(request.items.count) 张" : "确认移到废纸篓 \(request.items.count) 张",
            systemImage: lr ? "rectangle.stack" : "trash")
        }.buttonStyle(Tile(isOn: lr, height: 36)).disabled(!lr && !unmanaged)
      }
    }.padding(22).frame(width: 590).background(Color.pane)
  }
}
