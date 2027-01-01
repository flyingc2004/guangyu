import SwiftUI

// Share the composer across the contact sheet, loupe and editor. Keep the transcript
// off the canvas until requested. Discussion and actual grading use separate drafts.
struct AssistantDock: View {
  @ObservedObject var s: Studio
  @ObservedObject var g: Gallery
  @ObservedObject var a: PhotoAssistant
  @FocusState private var focused: Bool
  var cloud: Bool { a.cloudEnabled(s) }
  var editor: Bool { !s.inGallery }
  var grade: Bool { editor && !a.asking }
  var input: Binding<String> {
    if grade { return $s.prompt }
    let key = a.key(s)
    return Binding(get: { a.drafts[key] ?? "" }, set: { a.drafts[key] = $0 })
  }
  var hint: String {
    if a.working { return a.status }
    if grade { return "保留夕阳暖色，暗部再淡一点" }
    if g.cleaning { return "询问本机摄影助手" }
    if cloud { return g.peek == nil ? "按本次要求选片，发送前可逐张勾选" : "问问 Codex 这张照片" }
    if a.pending(in: s) { return "还可以继续调整这次筛选" }
    if a.folder(s) && !g.files.isEmpty { return "找几个月前拍的鲜花，或让 AI 少推荐一些" }
    if g.peek != nil || editor { return "问问 AI 这张照片" }
    return "问摄影助手"
  }
  var ready: Bool {
    if a.working { return false }
    if cloud {
      return !s.editorBusy && s.importJob == nil
        && (g.peek != nil || !g.visible.isEmpty || PhotoQuery.intent(input.wrappedValue))
    }
    return grade
      ? s.ready && !s.isProof
      : !input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  func submit() {
    guard ready else { return }
    let text = input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if let note = a.savedIntent(text) {
      a.showMemory(note)
      input.wrappedValue = ""
      return
    }
    if grade {
      a.open = false
      s.analyze()
    } else {
      a.ask(
        s, text.isEmpty ? (g.peek == nil ? SelectionPayload.defaultText : "评价当前画面，给出建议。") : text)
    }
  }
  var body: some View {
    HStack(spacing: 10) {
      Button {
        a.open.toggle()
      } label: {
        Image(
          systemName: a.open
            ? "chevron.down" : a.pending(in: s) ? "text.bubble.fill" : "text.bubble"
        )
        .font(.system(size: 15, weight: .medium)).foregroundStyle(Color.tintMint)
        .frame(width: 22, height: 26).contentShape(Rectangle())
      }.help(a.open ? "收起对话" : "对话与选片选项")
      if editor {
        Picker("摄影助手", selection: $a.asking) {
          Text("调色").tag(false)
          Text("问图").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 108).disabled(
          a.working || s.editorBusy)
      } else if !g.cleaning {
        Menu {
          Picker("图库助手", selection: $s.selectionModel) {
            ForEach(Provider.allCases, id: \.self) { provider in
              Text(provider.rawValue).tag(provider)
            }
          }
        } label: {
          Text(cloud ? "Codex · 云端" : "Qwen4").font(.system(size: 12, weight: .medium))
        }.menuStyle(.borderlessButton).fixedSize().disabled(a.working || s.editorBusy)
          .help(cloud ? "云端选片，每组发送前确认" : "本机选片，切换图库助手")
        Divider().frame(height: 15)
      }
      TextField(hint, text: input)
        .textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
        .onSubmit(submit).disabled(a.working || (grade && s.editorBusy))
        .accessibilityLabel(grade ? "调色要求" : cloud ? "Codex 选片要求" : "本机摄影助手")
      Button {
        a.showMemory()
      } label: {
        Image(systemName: "slider.horizontal.3").frame(width: 24, height: 26).contentShape(
          Rectangle())
      }.foregroundStyle(Color.ash).help("摄影偏好与本机记忆")
      if s.sendingSelection {
        ProgressView().controlSize(.small)
      } else if a.working {
        Button {
          a.stop()
        } label: {
          Image(systemName: "stop.fill").foregroundStyle(Color.tintMint).frame(width: 23)
        }.help("停止")
      } else if grade {
        Button(
          s.model == .cloud ? "检查发送内容" : s.draft.refs.isEmpty || s.stale ? "生成方案" : "继续精修",
          action: submit
        )
        .buttonStyle(Tile(isOn: true, height: 28)).disabled(!ready)
      } else if cloud {
        Button(
          PhotoQuery.intent(input.wrappedValue) && g.peek == nil
            ? "本机搜索" : a.quantityAdjustment(s, input.wrappedValue) == nil ? "检查发送" : "本机重排",
          action: submit
        )
        .buttonStyle(Tile(isOn: true, height: 28)).disabled(!ready).fixedSize()
      } else {
        Button(action: submit) {
          Image(systemName: "arrow.up.circle.fill").font(.system(size: 20)).foregroundStyle(
            ready ? Color.tintMint : Color.ash)
        }.disabled(!ready).help("发送到本机 Qwen4")
      }
    }.buttonStyle(.plain).padding(.horizontal, 10)
      .frame(minWidth: 240, maxWidth: editor ? .infinity : 620).frame(height: 37)
      .background(Color.well, in: RoundedRectangle(cornerRadius: 6))
      .overlay(
        RoundedRectangle(cornerRadius: 6).stroke(
          focused ? Color.tintMint.opacity(0.65) : Color.stroke))
  }
}

struct AssistantOverlay: View {
  @ObservedObject var s: Studio
  @ObservedObject var g: Gallery
  @ObservedObject var a: PhotoAssistant
  @Stored var contentHeight: CGFloat = 70
  var current: [PhotoTurn] { a.threads[a.key(s)] ?? [] }
  var choice: SelectionPlan? { a.pending(in: s) && !g.cleaning ? a.plan : nil }
  var task: PhotoTask { s.inGallery ? .select : .edit }
  var body: some View {
    Group {
      if a.open {
        VStack(alignment: .leading, spacing: 12) {
          header
          if !current.isEmpty || a.working || !a.failure.isEmpty { transcript } else { examples }
          if let p = choice, !a.working {
            selection(p)
          } else if a.belongs(a.lastChange, s), !a.working, !g.cleaning {
            Button("撤销上次筛选") { a.apply(s, undo: true) }.foregroundStyle(Color.tintMint)
          }
        }.padding(16).frame(width: 555, alignment: .leading)
          .background(Color.pane, in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.stroke))
          .shadow(color: .black.opacity(0.22), radius: 10, y: 3)
          .buttonStyle(.plain)
          .padding(.bottom, 56)
      } else {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
      }
    }
    .onChange(of: a.key(s)) { old, new in
      if a.working && !s.sendingSelection { a.stop() }
      a.open = a.resumePlan && a.pending(in: s)
      if g.peek == nil { a.resumePlan = false }
      a.failure = ""
      a.inspectImages = false
      if let p = a.plan, p.before.scope != g.view.scope || p.before.folder != g.searchKey {
        a.plan = nil
      }
    }
    .onChange(of: g.view.shelf) { _, _ in if a.plan?.cloud != nil { a.plan = nil } }
    .onChange(of: g.onlyRelated) { _, _ in if a.plan?.cloud != nil { a.plan = nil } }
    .sheet(item: $a.request) { group in
      SelectionReviewSheet(s: s, group: group).id(group.id)
    }
    .sheet(isPresented: $a.memorySheet) {
      TasteSheet(memory: a.memory, initial: task, seed: a.seed)
    }
  }
  var header: some View {
    HStack(spacing: 14) {
      Text(a.cloudEnabled(s) ? "Codex · 云端" : "本机 Qwen4").font(.headline)
      if a.folder(s), !g.files.isEmpty {
        Text(g.name).font(.caption).foregroundStyle(Color.ash).lineLimit(1).truncationMode(.middle)
      }
      Spacer()
      if a.folder(s), !g.files.isEmpty, !g.cleaning, !a.cloudEnabled(s) {
        Toggle("重新看图评分", isOn: $a.inspectImages).toggleStyle(.checkbox).controlSize(.small)
          .disabled(a.working).help("勾选后，重新筛选时会查看当前范围内的照片预览。关闭时按初审理由评分。")
      }
      if !a.working { Button("偏好") { a.showMemory() } }
      if !current.isEmpty && !a.working && choice == nil {
        Button {
          a.clear(s)
        } label: {
          Image(systemName: "eraser")
        }.help("清空本次对话")
      }
      Button {
        a.open = false
      } label: {
        Image(systemName: "xmark")
      }.help("收起对话")
    }.foregroundStyle(Color.ash).font(.system(size: 12))
  }
  var examples: some View {
    HStack(spacing: 10) {
      let samples =
        a.folder(s) && !g.files.isEmpty && !g.cleaning
        ? ["推荐更少，淘汰更多", "优先有故事感的瞬间"]
        : (s.inGallery && g.peek == nil)
          ? ["怎样筛选一组人像？", "如何保存选片偏好？"] : ["这张的视觉中心清楚吗？", "建议怎么调色？"]
      ForEach(samples, id: \.self) { sample in
        Button(sample) {
          if task == .edit { a.asking = true }
          a.drafts[a.key(s)] = sample
        }.buttonStyle(Tile(height: 28))
      }
    }
  }
  var transcript: some View {
    ScrollViewReader { reader in
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(current) { t in
            VStack(alignment: .leading, spacing: 7) {
              if !t.question.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                  Text(t.question).foregroundStyle(Color.tintMint).textSelection(.enabled)
                  Button {
                    a.showMemory(t.question)
                  } label: {
                    Image(systemName: "bookmark").foregroundStyle(Color.ash)
                  }.help("保存为摄影偏好")
                }
              }
              Text(t.answer).lineSpacing(3).textSelection(.enabled).fixedSize(
                horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }
          if a.working {
            Text(a.pendingQuestion).foregroundStyle(Color.tintMint).textSelection(.enabled)
            HStack {
              ProgressView().controlSize(.small)
              Text(a.status).foregroundStyle(Color.ash)
            }
          }
          if !a.failure.isEmpty { Text(a.failure).foregroundStyle(.orange).textSelection(.enabled) }
          Color.clear.frame(height: 1).id("end")
        }.font(.system(size: 13))
          .background(
            GeometryReader { geometry in
              Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                contentHeight = height
              }
            })
      }.frame(height: min(choice == nil ? 186 : 108, max(contentHeight, 32)))
        .onAppear { reader.scrollTo("end", anchor: .bottom) }
        .onChange(of: current.last?.id) { reader.scrollTo("end", anchor: .bottom) }
        .onChange(of: a.status) { reader.scrollTo("end", anchor: .bottom) }
        .onChange(of: a.failure) { reader.scrollTo("end", anchor: .bottom) }
    }
  }
  func selection(_ p: SelectionPlan) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Divider()
      HStack {
        Text(p.summary).font(.system(size: 14, weight: .semibold)).monospacedDigit()
        Spacer()
        Text(p.cloud.map { "Codex 看过 \($0.approved.count) 张" } ?? (p.visual ? "已看照片预览" : "依据初审记录"))
          .font(.caption).foregroundStyle(Color.ash)
      }
      ScrollView(.horizontal, showsIndicators: true) {
        LazyHStack(spacing: 8) {
          ForEach(p.changes) { change in
            Button {
              a.resumePlan = true
              g.inspect(change.photo)
              g.reviewOrder = p.changes.map(\.photo)
              a.open = false
            } label: {
              VStack(spacing: 5) {
                Thumbnail(file: change.photo, edge: 210).frame(width: 94, height: 64).clipShape(
                  RoundedRectangle(cornerRadius: 4))
                Text(change.label).font(.caption).foregroundStyle(
                  change.after.rejected ? Color.orange : Color.ash)
              }
            }.help(change.photo.title + "\n" + change.after.reason)
          }
        }.padding(.bottom, 6)
      }.frame(height: 100)
      HStack {
        Text("仅标记，原片保留").font(.caption).foregroundStyle(Color.ash)
        Spacer()
        Button("放弃") { a.discard(s) }
        Button("应用 \(p.changes.count) 项调整") { a.apply(s) }.buttonStyle(
          Tile(primary: true, height: 31)
        ).disabled(g.busy || g.cleaning)
      }
    }
  }
}

struct TasteSheet: View {
  @ObservedObject var memory: PhotoMemory
  @Environment(\.dismiss) var dismiss
  @Stored private var task: PhotoTask
  @Stored private var text: String
  @Stored private var editing: UUID?
  @Stored private var entries: TasteBook
  init(memory: PhotoMemory, initial: PhotoTask, seed: String) {
    self.memory = memory
    _task = Stored(initialValue: initial)
    _text = Stored(initialValue: seed)
    _entries = Stored(initialValue: memory.book)
  }
  var note: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  var matching: [TasteBook.Entry] { entries.entries.filter { $0.task == task } }
  func add() {
    guard !note.isEmpty else { return }
    if let editing, let i = entries.entries.firstIndex(where: { $0.id == editing }) {
      entries.entries[i].note = note
    } else if !matching.contains(where: { $0.note == note }) {
      entries.entries.append(.init(task: task, note: note))
    }
    editing = nil
    text = ""
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("摄影偏好").font(.system(size: 17, weight: .semibold))
        Spacer()
        Label("仅本机", systemImage: "lock").font(.caption).foregroundStyle(Color.ash)
      }
      Picker("偏好类别", selection: $task) {
        ForEach(PhotoTask.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.labelsHidden().pickerStyle(.segmented).frame(width: 164).disabled(editing != nil)
      HStack(alignment: .center, spacing: 12) {
        TextField(
          task == .select ? "例如  连拍优先保留眼神自然的一张" : "例如  保持自然肤色，暗部稍冷", text: $text, axis: .vertical
        )
        .lineLimit(1...4).textFieldStyle(.plain).padding(10).background(
          Color.well, in: RoundedRectangle(cornerRadius: 5))
        Button(editing == nil ? "添加" : "更新", action: add).disabled(note.isEmpty || note.count > 180)
      }
      if note.count > 180 { Text("每条最多 180 字").font(.caption).foregroundStyle(.orange) }
      if !matching.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            ForEach(matching) { entry in
              HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.note).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                  editing = entry.id
                  text = entry.note
                } label: {
                  Image(systemName: "pencil")
                }.help("编辑").disabled(!note.isEmpty)
                Button {
                  entries.entries.removeAll { $0.id == entry.id }
                  if editing == entry.id {
                    text = ""
                    editing = nil
                  }
                } label: {
                  Image(systemName: "trash")
                }.help("移除偏好")
              }
            }
          }
        }.frame(height: min(174, CGFloat(matching.count) * 43))
      }
      Divider()
      Toggle("参考近期手选和已完成的调色", isOn: $entries.useHistory).toggleStyle(.checkbox)
      Text("记录只供本机 Qwen4 参考。对话和偏好不会自动发给 Codex。")
        .font(.caption).foregroundStyle(Color.ash).fixedSize(horizontal: false, vertical: true)
      if !memory.error.isEmpty { Text(memory.error).font(.caption).foregroundStyle(.orange) }
      HStack {
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("保存") {
          add()
          if memory.save(entries) { dismiss() }
        }
        .buttonStyle(Tile(primary: true)).keyboardShortcut(.defaultAction).disabled(
          note.count > 180)
      }
    }.buttonStyle(.plain).padding(24).frame(width: 474).background(Color.pane)
  }
}

struct SelectionReviewSheet: View {
  @ObservedObject var s: Studio
  let group: SelectionConsent
  @Stored private var omitted = Set<Int>()
  @Stored private var finish = false
  var count: Int { group.photos.count - omitted.count }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("发送给 Codex", systemImage: "lock.shield").font(.title2.bold())
        Spacer()
        if group.count > 1 {
          Text("第 \(group.number) / \(group.count) 组").monospacedDigit().foregroundStyle(Color.ash)
        }
      }
      Text(group.pass.text).font(.body).lineLimit(2).textSelection(.enabled)
      LazyVGrid(
        columns: Array(
          repeating: GridItem(.flexible(), spacing: 10), count: min(4, group.photos.count)),
        spacing: 10
      ) {
        ForEach(group.previews.indices, id: \.self) { i in
          let include = !omitted.contains(i)
          Button {
            if include { omitted.insert(i) } else { omitted.remove(i) }
          } label: {
            ZStack(alignment: .topTrailing) {
              Color.well
              if let image = NSImage(data: group.previews[i]) {
                Image(nsImage: image).resizable().scaledToFit().frame(
                  maxWidth: .infinity, maxHeight: .infinity
                )
                .opacity(include ? 1 : 0.35)
              }
              Image(systemName: include ? "checkmark.square.fill" : "square")
                .font(.system(size: 17, weight: .medium)).foregroundStyle(
                  include ? Color.tintMint : Color.white
                )
                .padding(3).background(
                  Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4)
                ).padding(5)
            }.frame(height: group.photos.count <= 2 ? 192 : 107).clipShape(
              RoundedRectangle(cornerRadius: 5)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 5).stroke(include ? Color.tintMint : Color.stroke)
            )
            .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityLabel("预览 \(i+1)，\(include ? "已勾选" : "不发送")")
        }
      }
      HStack(spacing: 8) {
        Text("已选 \(count) 张").monospacedDigit()
        if group.pass.skipped > 0 { Text("已跳过 \(group.pass.skipped) 张锁定或不可用照片") }
        Spacer()
        if group.number < group.count {
          Toggle("本组后结束", isOn: $finish).toggleStyle(.checkbox)
        }
      }.font(.callout).foregroundStyle(Color.ash)
      ScrollView {
        Text((try? group.prepare(omitted).payload.prompt) ?? "未选择照片").textSelection(.enabled)
          .font(.callout).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).padding(10)
      }.frame(height: 106).background(Color.well, in: RoundedRectangle(cornerRadius: 5))
      Text("仅提交勾选的 JPEG 预览（长边最多 768 像素）、上方文字及返回格式。去除原文件名和拍摄信息，画面中的人脸与文字仍可见。每组单独确认，客户端可能发起多次请求。")
        .font(.caption).foregroundStyle(Color.ash).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button(group.number > 1 ? "取消剩余并放弃本轮" : "取消") { s.assistant.stop() }
          .buttonStyle(Tile()).keyboardShortcut(.cancelAction)
        Spacer()
        if group.count > 1 {
          Button(
            group.number < group.count ? "跳过本组" : group.pass.answers.isEmpty ? "跳过本组" : "只用前面结果"
          ) {
            s.assistant.skipSelection(s, id: group.id)
          }.buttonStyle(Tile())
        }
        Button("确认发送 \(count) 张") {
          s.assistant.approveSelection(s, id: group.id, omitted: omitted, finish: finish)
        }
        .buttonStyle(Tile(primary: true)).disabled(count == 0)
      }
    }.padding(22).frame(width: 674).background(Color.pane).tint(Color.tintMint)
      .interactiveDismissDisabled()
  }
}
