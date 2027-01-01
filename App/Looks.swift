import SwiftUI

// A look stores only the displayed global deltas, independent of the source photo,
// its references, local selections, history and AI conversation.
struct PhotoLook: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var edits: Edits
  static let builtIn: [Self] = [
    .init(
      name: "柔光人像",
      edits: Edits(
        ev: 0.10, contrast: -9, highlights: -24, shadows: 13, sat: -5, warm: 6, fade: 12,
        lowHue: 214, lowSat: 4, highHue: 36, highSat: 8)),
    .init(
      name: "蓝调夜景",
      edits: Edits(
        ev: -0.07, contrast: 15, highlights: -32, shadows: 9, sat: -11, warm: -9, fade: 6,
        lowHue: 218, lowSat: 22, highHue: 34, highSat: 11)),
    .init(
      name: "暖调胶片",
      edits: Edits(
        contrast: 6, highlights: -28, shadows: 8, sat: -10, warm: 14, fade: 28, lowHue: 175,
        lowSat: 7, highHue: 42, highSat: 15)),
    .init(
      name: "清透海岸",
      edits: Edits(
        ev: 0.12, contrast: 8, highlights: -22, shadows: 18, sat: 5, warm: -4, lowHue: 188,
        lowSat: 12, highHue: 50, highSat: 6)),
    .init(
      name: "低饱和街景",
      edits: Edits(
        contrast: 18, highlights: -16, shadows: -5, sat: -27, warm: -2, fade: 15, lowHue: 168,
        lowSat: 9, highHue: 46, highSat: 7)),
    .init(
      name: "暮色剪影",
      edits: Edits(
        ev: -0.18, contrast: 22, highlights: -10, shadows: -24, sat: 3, warm: 5, lowHue: 237,
        lowSat: 13, highHue: 26, highSat: 20)),
  ]
  var recipe: Recipe { Recipe(name: name, reason: "", edits: edits) }
  var adaptation: String {
    let values = String(decoding: (try? JSONEncoder().encode(edits)) ?? Data(), as: UTF8.self)
    return """
      以选中的模板为主风格，允许为本图重新估计曝光、白平衡和阴影。模板的增量仅作风格目标，不能和上一版相加。先检查肤色和高光，再决定保留哪些风格特征。自然版优先保留现有光线，大胆版靠近模板并避免过度处理。模板参数 \(values)
      """
  }
}

@MainActor final class LookLibrary: ObservableObject {
  @Published private(set) var mine = [PhotoLook]()
  @Published private(set) var error = ""
  private weak var db: LibraryDB?
  func open(_ db: LibraryDB?) {
    do {
      self.db = nil
      guard let db else { throw StudioError("图库暂时不可用。") }
      let existing = try db.get([PhotoLook].self, "looks") ?? []
      guard existing.allSatisfy({ $0.edits.legal }), Set(existing.map(\.id)).count == existing.count
      else { throw StudioError("个人模板数据需要检查，已保留原有记录。") }
      mine = existing
      self.db = db
      error = ""
    } catch { self.error = error.localizedDescription }
  }
  func update(_ next: [PhotoLook]) throws {
    guard let db else { throw StudioError("暂时无法写入模板。") }
    guard next.allSatisfy({ $0.edits.legal && !$0.name.isEmpty && $0.name.count <= 32 }),
      Set(next.map(\.id)).count == next.count
    else { throw StudioError("请核对模板参数和名称。") }
    let names = (next + PhotoLook.builtIn).map { $0.name.lowercased() }
    guard Set(names).count == names.count else { throw StudioError("已有同名模板。") }
    try db.put(next, "looks")
    mine = next
    error = ""
  }
  @discardableResult func store(_ edits: Edits, name: String, replacing id: UUID? = nil) throws
    -> PhotoLook
  {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !edits.isNeutral else { throw StudioError("还没有可保存的调色增量。") }
    var next = mine
    let item = PhotoLook(id: id ?? UUID(), name: title, edits: edits)
    if let id {
      guard let index = next.firstIndex(where: { $0.id == id }) else {
        throw StudioError("找不到这个模板。")
      }
      next[index] = item
    } else {
      next.insert(item, at: 0)
    }
    try update(next)
    return item
  }
}

extension Studio {
  func applyLook(_ look: PhotoLook) {
    guard ready, !isProof, !assistant.working, look.edits.legal else { return }
    mark()
    previous = preview
    // The other variant and the prior adjustments remain available via undo.
    let approved = draft.mask
    draft = Draft(Pair(gentle: look.recipe, bold: look.recipe, notes: ""), origin: "模板")
    draft.mask = approved
    comparison = .base
    render()
  }
}

struct LookPicker: View {
  @ObservedObject var s: Studio
  @ObservedObject var library: LookLibrary
  @Environment(\.dismiss) var dismiss
  @Stored var selection: PhotoLook?
  @Stored var name = ""
  @Stored var mode = ""
  @Stored var failure = ""
  @Stored var remove: PhotoLook?
  var image: some View {
    ZStack {
      Color.well
      LookPreview(photo: s.photo, edits: selection?.edits ?? s.draft.active.edits)
    }.clipShape(RoundedRectangle(cornerRadius: 5))
  }
  func grid(_ items: [PhotoLook]) -> some View {
    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 13) {
      ForEach(items) { item in
        Button {
          selection = item
          failure = ""
        } label: {
          VStack(spacing: 5) {
            StyleImage(photo: s.photo, edits: item.edits).frame(height: 70)
              .clipShape(RoundedRectangle(cornerRadius: 4))
              .overlay(
                RoundedRectangle(cornerRadius: 4).strokeBorder(
                  selection?.id == item.id ? Color.tintMint : Color.clear, lineWidth: 2))
            Text(item.name).lineLimit(1).font(.caption).foregroundStyle(
              selection?.id == item.id ? Color.tintMint : Color.primary)
          }
        }.help(item.name).contextMenu {
          if library.mine.contains(item) {
            Button("重命名…") {
              selection = item
              name = item.name
              mode = "重命名"
            }
            Button("删除模板", role: .destructive) { remove = item }
          }
        }
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("调色模板").font(.headline)
        Spacer()
        if mode.isEmpty {
          Button {
            mode = "新建"
            name = ""
            failure = ""
            selection = nil
          } label: {
            Label("保存当前调色", systemImage: "plus")
          }
          .disabled(s.draft.active.edits.isNeutral || !library.error.isEmpty)
        }
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark")
        }.keyboardShortcut(.cancelAction)
      }
      HStack(alignment: .top, spacing: 16) {
        image.frame(width: 420, height: 352)
        ScrollView {
          VStack(alignment: .leading, spacing: 11) {
            if !library.mine.isEmpty {
              Text("我的模板").font(.caption).foregroundStyle(Color.ash)
              grid(library.mine)
            }
            Text("内置").font(.caption).foregroundStyle(Color.ash)
            grid(PhotoLook.builtIn)
          }.padding(.trailing, 5)
        }.frame(width: 263, height: 352).disabled(!mode.isEmpty)
      }
      if !failure.isEmpty || !library.error.isEmpty {
        Text(failure.isEmpty ? library.error : failure).font(.caption).foregroundStyle(.orange)
      }
      if mode.isEmpty {
        HStack(spacing: 14) {
          Text(selection?.name ?? "当前版本").lineLimit(1)
          if let sel = selection, library.mine.contains(sel) {
            Button {
              name = sel.name
              mode = "重命名"
            } label: {
              Image(systemName: "pencil")
            }.help("重命名")
            Button {
              remove = sel
            } label: {
              Image(systemName: "trash")
            }.help("删除模板")
          }
          Spacer()
          Button("Qwen 本机适配") {
            guard let selection else { return }
            s.showLooks = false
            s.analyze(template: selection)
          }.buttonStyle(Tile(isOn: true)).disabled(selection == nil)
          Button("套用模板") {
            guard let selection else { return }
            s.showLooks = false
            s.applyLook(selection)
          }.buttonStyle(Tile(primary: true)).disabled(selection == nil)
        }
      } else {
        HStack {
          TextField("模板名", text: $name).textFieldStyle(.roundedBorder)
          Button("取消") {
            mode = ""
            failure = ""
          }
          Button("保存") {
            do {
              selection = try library.store(
                mode == "新建" ? s.draft.active.edits : selection!.edits, name: name,
                replacing: mode == "新建" ? nil : selection?.id)
              mode = ""
              failure = ""
            } catch { failure = error.localizedDescription }
          }.buttonStyle(Tile(primary: true)).keyboardShortcut(.defaultAction)
        }
      }
    }.frame(width: 700).padding(20).buttonStyle(.plain).background(Color.pane)
      .alert(
        "删除这个模板？", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
        presenting: remove
      ) { item in
        Button("取消", role: .cancel) {}
        Button("删除", role: .destructive) {
          do {
            try library.update(library.mine.filter { $0.id != item.id })
            if selection?.id == item.id { selection = nil }
          } catch { failure = error.localizedDescription }
        }
      } message: { item in
        Text("「\(item.name)」会从我的模板移除。已调好的照片保持不变。")
      }
  }
}

struct LookPreview: View {
  let photo: Picture, edits: Edits
  @Stored private var image: CGImage?
  @Stored var failed = false
  var body: some View {
    ZStack {
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFit()
      } else if failed {
        Text("预览暂时不可用")
      } else {
        ProgressView().controlSize(.small)
      }
    }.task(id: photo.id.uuidString + edits.numbers.description) {
      let src = photo.image
      let values = edits
      image = nil
      failed = false
      let result = await Task.detached(priority: .userInitiated) {
        try? Engine.render(Engine.dragPreview(src) ?? src, values)
      }.value
      if !Task.isCancelled {
        image = result
        failed = result == nil
      }
    }
  }
}
