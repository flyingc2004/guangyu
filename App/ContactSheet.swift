import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Visible cells own the decode task. Don't decode the full folder or hold on to originals.
struct Thumbnail: View {
  let file: PhotoFile
  var edge = 480
  @Stored var image: CGImage?
  @Stored var missing = false
  var body: some View {
    GeometryReader { proxy in
      ZStack {
        Color.pane
        if let image {
          Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
        } else if missing {
          Image(systemName: "externaldrive.badge.exclamationmark").foregroundStyle(Color.ash)
        }
      }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
    }.task(id: file) {
      image = nil
      missing = false
      let f = file
      let limit = edge
      let result = await Task.detached(priority: .userInitiated) { () -> CGImage? in
        guard f.valid else { return nil }
        return try? Picture(url: f.url, limit: limit).image
      }.value
      if !Task.isCancelled {
        image = result
        missing = result == nil
      }
    }
  }
}

struct Filmstrip: View {
  let photos: [PhotoFile], active: String
  var records: [PhotoFile: DevelopRecord] = [:]
  var outputs: [String: [FinishedPhoto]] = [:]
  var choose: (PhotoFile) -> Void
  var body: some View {
    ScrollViewReader { scroll in
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 7) {
          ForEach(photos) { f in
            Button {
              choose(f)
            } label: {
              Thumbnail(file: outputs[f.path]?.last?.file ?? f, edge: 220).frame(
                width: 76, height: 55
              )
              .clipShape(RoundedRectangle(cornerRadius: 4))
              .opacity(f.path == active ? 1 : 0.74)
              .overlay(
                RoundedRectangle(cornerRadius: 4).strokeBorder(
                  f.path == active ? Color.tintMint : .clear, lineWidth: 2)
              )
              .overlay(alignment: .bottomTrailing) {
                if let r = records[f], r.complete || !r.failure.isEmpty {
                  Image(
                    systemName: r.complete
                      ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                  )
                  .foregroundStyle(r.complete ? Color.tintMint : .orange).background(
                    .black, in: Circle()
                  ).padding(4)
                }
              }
            }.buttonStyle(.plain).id(f.path).help(f.title)
          }
        }.padding(.horizontal, 18)
      }.onChange(of: active, initial: true) { _, id in scroll.scrollTo(id, anchor: .center) }
    }.frame(height: 76).background(Color.pane)
  }
}

struct ContactSheet: View {
  @ObservedObject var s: Studio
  @ObservedObject var g: Gallery
  @ObservedObject var w: LibraryWatch
  @Stored var unmanaged = false
  @Stored var searching = false
  @FocusState var searchFocus: Bool
  @Stored var scrollRow: String?
  func closeReview() {
    g.peek = nil
    g.paired = false
  }
  var source: some View {
    Button {
      s.chooseImport()
    } label: {
      Label("导入", systemImage: "plus")
    }.buttonStyle(Tile(height: 28))
      .disabled(s.importJob != nil || s.assistant.working).help("复制到光屿原片目录")
  }
  var toolbar: some View {
    HStack(spacing: 12) {
      Image(systemName: "camera.aperture").font(.system(size: 20, weight: .medium)).foregroundStyle(
        Color.tintMint)
      if g.files.isEmpty { Text("光屿").font(.headline) } else { source }
      Spacer(minLength: 0)
      if g.files.isEmpty {
        EmptyView()
      } else if g.onlyRelated {
        Button {
          g.onlyRelated = false
        } label: {
          Label("返回", systemImage: "chevron.left")
        }.buttonStyle(.plain)
        Text("重复与连拍 · \(g.visible.count)").font(.headline).foregroundStyle(Color.tintMint)
      } else {
        ForEach(Shelf.allCases, id: \.self) { shelf in
          let n = g.items(shelf).count
          if n > 0 || shelf != .finished || g.view.shelf == shelf {
            Button {
              g.shelf(shelf)
            } label: {
              HStack(spacing: 5) {
                Text(shelf.title).font(
                  .system(size: 13, weight: g.view.shelf == shelf ? .semibold : .regular))
                if n > 0 { Text("\(n)").monospacedDigit().font(.system(size: 11)).opacity(0.76) }
              }.padding(.horizontal, 4).frame(height: 54)
                .foregroundStyle(g.view.shelf == shelf ? Color.tintMint : Color.ash)
                .overlay(alignment: .bottom) {
                  if g.view.shelf == shelf { Rectangle().fill(Color.tintMint).frame(height: 2) }
                }
            }.buttonStyle(.plain).fixedSize()
              .help(
                shelf == .picks
                  ? "本机 AI 推荐的照片" : shelf == .candidates ? "AI 推荐加上你的手选，移除已排除和已精修的照片" : shelf.title)
          }
        }
      }
      Spacer(minLength: 0)
      HStack(spacing: 11) {
        if !g.files.isEmpty {
          Button {
            searching = true
            DispatchQueue.main.async { searchFocus = true }
          } label: {
            Image(systemName: "magnifyingglass")
          }.help("搜索图库").keyboardShortcut("f")
          if g.query.isEmpty {
            Button {
              g.view.even.toggle()
              g.remember()
            } label: {
              Image(systemName: g.view.even ? "rectangle.3.group" : "square.grid.3x3")
            }
            .help(g.view.even ? "放大当前照片" : "等大网格")
          }
        }
        Menu {
          if let home = s.home {
            if !g.outputs.isEmpty {
              Button("在访达中打开成片") { NSWorkspace.shared.open(home.results) }
            }
            Button("在访达中显示原片") { NSWorkspace.shared.activateFileViewerSelecting([home.originals]) }
          }
          Button("查看重复与连拍") { g.seeRelated() }.disabled(g.files.isEmpty)
          Divider()
          Button("重新检查变化") { g.repeatReview() }
          if s.selectionModel == .local {
            Button(w.paused ? "继续自动初审" : "暂停自动初审") {
              w.setPaused()
              g.cancel()
            }
          }
          Button("本机服务") { s.showService = true }
          Button("Lightroom 精修目录…") { s.showHelp = true }
        } label: {
          Image(systemName: "ellipsis")
        }.fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden)
      }.font(.system(size: 16)).buttonStyle(.plain).fixedSize()
    }.padding(.horizontal, 20).frame(height: 54).background(Color.pane).disabled(g.moving)
  }
  func cell(_ f: PhotoFile, _ width: CGFloat, _ height: CGFloat, _ large: Bool = false) -> some View
  {
    let rejected = g.marks[f.path]?.rejected == true
    let checked = g.cleaning ? g.trashMarks.contains(f.path) : g.matches(f, .candidates)
    return ZStack(alignment: .topTrailing) {
      Button {
        if !g.cleaning { g.inspect(f) }
      } label: {
        Thumbnail(file: g.rendition(f), edge: large ? 1160 : 560).frame(
          width: width, height: height
        )
        .opacity(rejected && !g.cleaning ? 0.55 : 1).contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel(f.title).help(f.title)
        .overlay(alignment: .bottomLeading) {
          if g.onlyRelated, let mark = g.marks[f.path], mark.keeper == f.path {
            Text("组内保留").font(.caption).foregroundStyle(.white).padding(5)
              .background(.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 4)).padding(6)
              .allowsHitTesting(false)
          }
        }
      if g.outputs[f.path]?.last != nil {
        if g.view.shelf != .finished {
          Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.tintMint)
            .background(.black.opacity(0.45), in: Circle()).padding(10).allowsHitTesting(false)
        }
      } else {
        Button {
          g.toggle(f)
        } label: {
          ZStack {
            RoundedRectangle(cornerRadius: 4).fill(
              checked ? (g.cleaning ? Color.orange : .tintMint) : Color.black.opacity(0.37))
            if !checked {
              RoundedRectangle(cornerRadius: 4).strokeBorder(
                Color.white.opacity(0.85), lineWidth: 1.3)
            }
            if checked || rejected {
              Image(
                systemName: checked ? "checkmark" : (g.cleaning ? "minus" : "arrow.uturn.backward")
              )
              .font(.system(size: 12, weight: .bold)).foregroundStyle(checked ? Color.well : .white)
            }
          }.frame(width: 21, height: 21).padding(10).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(g.cleaning && !g.canTrash(f)).help(
          rejected && !g.cleaning ? "恢复" : g.cleaning ? "单独勾选清理" : checked ? "移出待精修" : "加入待精修")
      }
    }.clipShape(RoundedRectangle(cornerRadius: 5)).id(f.path)
  }
  @ViewBuilder func grid(_ list: [PhotoFile]) -> some View {
    GeometryReader { proxy in
      let gap = CGFloat(7)
      let large = g.view.shelf != .rejects && !g.cleaning && !g.view.even && list.count >= 5
      let cols = proxy.size.width > 1090 ? 5 : 4
      let col = large ? min(cols, 2 + (list.count - 1) / 2) : min(cols, max(3, list.count))
      let width = floor((proxy.size.width - 36 - gap * CGFloat(col - 1)) / CGFloat(col))
      let height = min(width * 0.85, max(width * 0.62, (proxy.size.height - 48) / 3))
      let start = large ? (col - 2) * 2 + 1 : 0
      let lead =
        list.first(where: { $0.path == g.view.focus && g.marks[$0.path]?.rejected != true })
        ?? list.first(where: { g.marks[$0.path]?.rejected != true }) ?? list[0]
      let ordered = large ? [lead] + list.filter { $0 != lead } : list
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: gap) {
            if large {
              HStack(spacing: gap) {
                cell(lead, 2 * width + gap, 2 * height + gap, true)
                VStack(spacing: gap) {
                  ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: gap) {
                      ForEach(0..<(col - 2), id: \.self) { i in
                        cell(ordered[1 + row * (col - 2) + i], width, height)
                      }
                    }
                  }
                }
              }.id(lead.path + "-row")
            }
            ForEach(Array(stride(from: start, to: ordered.count, by: col)), id: \.self) { index in
              HStack(spacing: gap) {
                ForEach(Array(ordered[index..<min(index + col, ordered.count)])) { f in
                  cell(f, width, height)
                }
              }.id(ordered[index].path + "-row")
            }
          }.scrollTargetLayout().frame(maxWidth: .infinity, alignment: .leading).padding(
            .horizontal, 18
          ).padding(
            .vertical, 15)
        }.scrollPosition(id: $scrollRow, anchor: .top)
          .onChange(of: scrollRow) { _, row in
            if let row, g.view.row != row {
              g.view.row = row
              g.remember()
            }
          }.onAppear {
            if let saved = g.view.row,
              let i = ordered.firstIndex(where: { $0.path + "-row" == saved })
            {
              let key = i < start ? lead.path : ordered[start + ((i - start) / col) * col].path
              reader.scrollTo(key + "-row", anchor: .top)
            } else if !large, let i = ordered.firstIndex(where: { $0.path == g.view.focus }) {
              reader.scrollTo(ordered[i / col * col].path + "-row", anchor: .center)
            }
          }
      }
    }
  }
  var composer: some View {
    HStack(spacing: 0) {
      Spacer(minLength: 0)
      AssistantDock(s: s, g: g, a: s.assistant)
      Spacer(minLength: 0)
    }
  }
  @ViewBuilder var bottom: some View {
    HStack(spacing: 15) {
      if !g.onlyRelated && g.view.shelf == .finished && !g.cleaning {
        if let home = s.home {
          Button {
            NSWorkspace.shared.open(home.results)
          } label: {
            Label("成片文件夹", systemImage: "folder")
          }
        }
        composer
        if let b = s.batch {
          Button("继续精修 · \(b.photos.count)") { s.resumeDesk() }.buttonStyle(Tile())
        } else {
          Button("查看全部") { g.shelf(.all) }.foregroundStyle(Color.ash)
        }
      } else if !g.onlyRelated && g.view.shelf == .rejects && !g.cleaning {
        Button("勾选清理") {
          g.cleaning = true
          g.trashMarks = []
        }.disabled(g.root?.isLR == true || g.visible.isEmpty)
        composer
        Button("全部恢复") { g.change(g.visible, .restore) }.buttonStyle(Tile(primary: true)).disabled(
          g.visible.isEmpty)
      } else {
        let all = g.selectedAll
        Button(all ? (g.cleaning ? "取消全选" : "整类移出") : "全选本类") { g.bulk(select: !all) }.disabled(
          g.eligible.isEmpty)
        if g.cleaning {
          composer
          Button("取消") { g.stopClean() }
          Button("移到废纸篓 · \(g.trashMarks.count)") {
            unmanaged = false
            g.reviewTrash()
          }.buttonStyle(Tile()).disabled(g.trashMarks.isEmpty)
        } else {
          if g.analyzing || w.analyzing {
            ProgressView().controlSize(.small)
            Text(g.status.isEmpty ? w.status : g.status).foregroundStyle(Color.ash).font(.caption)
              .frame(maxWidth: 150)
              .lineLimit(1)
          } else if w.paused && s.selectionModel == .local {
            Button("继续初审") {
              w.setPaused()
              g.repeatReview()
            }
          }
          composer
          if let b = s.batch {
            Button("继续精修 · \(b.photos.count)") { s.resumeDesk() }.buttonStyle(
              Tile(primary: b.photos == g.items(.candidates)))
          }
          if !g.files.isEmpty && (s.batch == nil || s.batch?.photos != g.items(.candidates)) {
            Button {
              if s.batch != nil { s.replaceBatch = true } else { s.beginBatch() }
            } label: {
              Label("开始精修", systemImage: "arrow.right")
            }.buttonStyle(Tile(primary: true, height: 34)).disabled(g.items(.candidates).isEmpty)
          }
        }
      }
    }.buttonStyle(.plain).padding(.horizontal, 20).frame(height: 60).background(Color.pane)
      .disabled(g.moving)
  }
  @ViewBuilder func editionControls(_ f: PhotoFile, _ editions: [FinishedPhoto]) -> some View {
    let selected = g.viewed(f)
    Menu {
      Button("原片") { g.showVersion = 0 }
      Divider()
      ForEach(editions.reversed()) { v in
        Button(v.label + " · " + v.file.title) { g.showVersion = v.number }
      }
    } label: {
      Text(selected.map { "成片 · " + $0.label } ?? "原片").foregroundStyle(Color.tintMint)
    }.fixedSize().menuStyle(.borderlessButton)
    if let v = selected {
      Menu {
        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([v.file.url]) }
        Divider()
        Button("另存 JPEG…") { g.saveCopy(v, .jpeg) }
        Button("另存 PNG…") { g.saveCopy(v, .png) }
        Button("另存 TIFF…") { g.saveCopy(v, .tiff) }
      } label: {
        Label("成片", systemImage: "square.and.arrow.up")
      }.fixedSize().menuStyle(.borderlessButton)
        .disabled(!v.file.valid)
    }
    Button("重新精修") { s.reopen(f) }.buttonStyle(Tile(primary: true)).disabled(
      s.flight != nil || !f.valid || s.assistant.working
    )
    .help("从当前草稿继续，保留历史成片")
  }
  @ViewBuilder func review(_ f: PhotoFile) -> some View {
    let m = g.marks[f.path] ?? ReviewMark()
    let partner = g.files.first(where: { $0.path == m.partner })
    HStack(spacing: 16) {
      Button(action: closeReview) { Label("图库", systemImage: "chevron.left") }.keyboardShortcut(
        .cancelAction)
      Text(f.title).font(.headline).lineLimit(1)
      Spacer()
      if partner != nil {
        Button(g.paired ? "单张" : "并排比较") { g.paired.toggle() }.foregroundStyle(Color.tintMint)
      }
      if let versions = g.outputs[f.path], !versions.isEmpty {
        editionControls(f, versions)
      } else {
        if !m.rejected {
          Button("淘汰") { g.change([f], .reject) }.disabled(g.finished.contains(f.path))
        }
        Button(m.rejected ? "恢复" : g.matches(f, .candidates) ? "移出待精修" : "加入待精修") { g.toggle(f) }
          .buttonStyle(Tile(primary: true)).keyboardShortcut(.space, modifiers: [])
      }
    }.buttonStyle(.plain).frame(height: 56).padding(.horizontal, 20)
    HStack(spacing: 8) {
      Button {
        g.step(-1)
      } label: {
        Image(systemName: "chevron.left")
      }.keyboardShortcut(.leftArrow, modifiers: [])
      if let output = g.viewed(f), !output.file.valid {
        VStack(spacing: 12) {
          Text("这版成片已移动或被修改")
          Button("查看原片") { g.showVersion = 0 }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        let shown = g.viewed(f)?.file ?? f
        LocalPreview(url: shown.url).id(shown)
      }
      if g.paired, let other = partner {
        LocalPreview(url: g.rendition(other).url).id(g.rendition(other)).overlay(alignment: .bottom)
        {
          Button(other.title) { g.focus(other) }.buttonStyle(Tile()).padding()
        }
      }
      Button {
        g.step(1)
      } label: {
        Image(systemName: "chevron.right")
      }.keyboardShortcut(.rightArrow, modifiers: [])
    }.buttonStyle(.plain).padding(.horizontal, 16)
    if let v = g.viewed(f) {
      Text(v.file.title + "   ·   " + String(v.width) + " × " + String(v.height)).font(.callout)
        .foregroundStyle(Color.ash).padding(.vertical, 10)
    } else {
      let suggestion =
        s.assistant.resumePlan ? s.assistant.plan?.changes.first { $0.photo == f } : nil
      Text(suggestion.map { "\($0.label) · \($0.after.reason)" } ?? m.reason).lineLimit(2)
        .textSelection(.enabled).foregroundStyle(Color.ash).padding(
          .horizontal, 18
        ).padding(.vertical, 12)
    }
    Filmstrip(photos: g.reviewOrder, active: f.path, outputs: g.outputs) { g.focus($0) }
  }
  @ViewBuilder var empty: some View {
    Spacer()
    VStack(spacing: 18) {
      Image(systemName: "photo.on.rectangle.angled").font(.system(size: 37, weight: .light))
        .foregroundStyle(Color.ash)
      if g.onlyRelated {
        Text(g.analyzing ? "正在检查重复与连拍" : "没有找到重复或连拍照片").foregroundStyle(Color.ash)
        Button("返回图库") { g.onlyRelated = false }.buttonStyle(.plain)
      } else if g.files.isEmpty {
        if s.importJob != nil {
          ProgressView().controlSize(.small)
        } else {
          Button {
            s.chooseImport()
          } label: {
            Label("导入照片", systemImage: "plus")
          }.buttonStyle(Tile(primary: true, height: 36))
          Text("按拍摄日期归档，来源文件留在原处").font(.callout).foregroundStyle(Color.ash)
        }
      } else if !g.query.isEmpty && g.filtered.isEmpty {
        Text(
          g.files.contains(where: { g.marks[$0.path]?.reviewed != true })
            ? "暂时没找到，还有照片未完成初审" : "没有符合条件的照片"
        ).foregroundStyle(Color.ash)
        Button("返回图库") {
          g.find("")
          searching = false
        }.buttonStyle(Tile())
      } else {
        Text(g.view.shelf == .candidates ? "还没选中照片" : "这里暂时没有照片").foregroundStyle(Color.ash)
        Button("查看全部") { g.shelf(.all) }.buttonStyle(Tile())
      }
    }
    Spacer()
  }
  func confirmation(_ request: CullRequest) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("将 \(request.items.count) 张照片移到废纸篓？").font(.title2.bold())
      ScrollView {
        LazyVStack(alignment: .leading) {
          ForEach(request.items) { d in
            HStack {
              Thumbnail(
                file: PhotoFile(path: d.id, version: LibrarySnapshot.signature(d.photo.url) ?? ""),
                edge: 150
              ).frame(width: 76, height: 52)
              VStack(alignment: .leading) {
                Text(d.photo.name).lineLimit(1)
                if let keep = d.keep {
                  Text("保留 " + keep.name).foregroundStyle(Color.ash).lineLimit(1)
                }
              }
            }
          }
        }
      }.frame(height: 210)
      Toggle("这些原片未由 Lightroom 或其他图库管理", isOn: $unmanaged)
      HStack {
        Button("取消") { g.confirm = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("确认移入", role: .destructive) { g.trash(request) }.disabled(!unmanaged)
      }
    }.padding(24).frame(width: 490)
  }
  var body: some View {
    VStack(spacing: 0) {
      if let f = g.peek {
        review(f)
        composer.frame(height: 56).background(Color.pane)
      } else {
        toolbar
        if searching || !g.query.isEmpty { searchBar }
        if !s.importStatus.isEmpty {
          HStack(spacing: 10) {
            Text(s.importStatus).font(.caption).foregroundStyle(Color.ash)
            Spacer()
            if s.importJob == nil {
              Button {
                s.importStatus = ""
              } label: {
                Image(systemName: "xmark")
              }.buttonStyle(.plain)
            }
          }.padding(.horizontal, 20).frame(height: 30)
        }
        if let msg = [g.error, w.warning, w.disconnected.first ?? ""].first(where: { !$0.isEmpty })
        {
          HStack {
            Text(msg).lineLimit(2)
            Spacer()
            Button("重新检查") {
              w.warning = ""
              g.repeatReview()
            }
            Button {
              g.error = ""
              w.warning = ""
            } label: {
              Image(systemName: "xmark")
            }
          }.padding(.horizontal, 18).padding(.vertical, 9).foregroundStyle(.orange).buttonStyle(
            .plain)
        }
        let list = g.visible
        if list.isEmpty {
          empty
        } else if !g.query.isEmpty && !g.onlyRelated {
          results(list)
        } else {
          grid(list)
        }
        if !g.files.isEmpty || s.batch != nil {
          bottom
        } else {
          composer.frame(height: 56).background(Color.pane)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        CategoryShortcut {
          if g.peek == nil && !g.moving && !s.sendingSelection && s.assistant.request == nil {
            g.bulk(select: true)
          }
        }
      )
      .sheet(item: $g.confirm) { confirmation($0) }
  }
}
