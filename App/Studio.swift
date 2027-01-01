import AppKit
import Foundation
import SwiftUI

struct Draft: Codable, Equatable {
  var mask: MaskPlan?
  var options: [Variant], selected = 0
  var notes: String, origin: String, refs: String
  var active: Variant {
    get { options[selected] }
    set { options[selected] = newValue }
  }
  init(_ pair: Pair, origin: String, refs: String = "") {
    options = [Variant(recipe: pair.gentle), Variant(recipe: pair.bold)]
    notes = pair.notes
    self.origin = origin
    self.refs = refs
  }
}
enum Comparison: String, CaseIterable {
  case base = "初修"
  case last = "上一版"
  case proof = "核对显影"
}
struct Proof {
  let image: CGImage, actual: Picture
}

@MainActor final class Studio: ObservableObject {
  @Published var photo: Picture
  @Published var preview: CGImage
  @Published var demo = true
  @Published var refs = [Reference]()
  @Published var mode = MatchMode.one
  @Published var model = Provider.local
  // Gallery approval and editor approval have independent, session-only choices.
  @Published var selectionModel = Provider.local {
    didSet {
      guard oldValue != selectionModel else { return }
      gallery.cancel()
      assistant.stop()
      assistant.plan = nil
      assistant.failure = ""
    }
  }
  @Published var sendingSelection = false
  @Published var prompt = ""
  @Published var apiKey = "" {
    didSet {
      if apiKey != oldValue {
        localAccess = nil
        serviceState = "等待重新检查"
      }
    }
  }
  @Published private(set) var localAccess: LocalAccess.Mode?
  var localCaption: String {
    guard let mode = localAccess else { return "本机分析" }
    return mode == .anonymous ? "本机已连接" : "本机已连接 · " + mode.rawValue
  }
  @Published var highMemory = false
  @Published var draft = Draft(.demonstration, origin: "内置示例")
  @Published var undo = [Draft]()
  @Published var previous: CGImage?
  @Published var proof: Proof?
  @Published var comparison = Comparison.base
  @Published var message = ""
  @Published var progress = ""
  @Published var partial = ""
  @Published var serviceState = "按需启动"
  @Published var rendering = false
  @Published var hasService = false
  @Published var cloud: Packet?
  @Published var showService = false
  @Published var showHelp = false
  @Published var showSave = false
  @Published var showReplace = false
  @Published var connected = false
  @Published var stamp: String?
  @Published var copyID: String?
  @Published var ticket: Ticket?
  @Published var locked = false
  @Published var savedFrame: CGImage?
  @Published var needsCheck = false
  @Published var warning = ""
  private var fastSource: CGImage?
  private var renderedFast = false
  private var fast: Bool {
    reduceDuringAdjustment && dragging && fastSource != nil && !draft.active.edits.isNeutral
  }
  private var job: Task<Void, Never>?, taskID: UUID?, server: Process?
  private var didRunDemoCheck = false
  var link: Lightroom?, timer: Timer?
  let gallery = Gallery()
  let assistant = PhotoAssistant()
  let looks = LookLibrary()
  @Published var showLooks = false
  @Published var showMask = false
  var subjectCache: (UUID, CGImage)?
  private var renderedMask: MaskPlan?
  @Published var inGallery = false
  @Published var batch: EditBatch?
  @Published var records = [PhotoFile: DevelopRecord]()
  @Published var currentFile: PhotoFile?
  @Published var host: HostInfo?
  @Published var flight: DeskTicket?
  @Published var finalizing: PhotoFile?
  var pendingRedo: PhotoFile?
  @Published var replaceBatch = false
  var deferredBase: PhotoFile?
  var deferredProof: PhotoFile?
  var delayedUntil = Date.distantPast
  var carriedRefs = [ReferenceFile]()
  var refFiles = [UUID: PhotoFile]()
  @Published var pendingBase: PhotoFile?
  var baseCache = Set<PhotoFile>()
  var proofCache = Set<PhotoFile>()
  var retryAfter = [PhotoFile: Date]()
  var attemptCount = [PhotoFile: Int]()
  var lastEdit: SavedDraft?
  var draftError = false
  @Published var userCatalog = ""
  @Published var home: PhotoHome?
  @Published var importStatus = ""
  @Published var importJob: Task<Void, Never>?
  @Published var catalogIssue = ""
  @Published var bindingID = ""

  var isOpening = false
  @Published private(set) var dragging = false
  var reduceDuringAdjustment = true
  private var renderedID: UUID?, renderedEdits: Edits?
  private var waiting: (photo: Picture, stamp: String?, copy: String?)?
  var sendingCloud: Bool { sendingSelection || (model == .cloud && taskID != nil) }
  let culler = CullController()
  let watch = LibraryWatch()
  var busy: Bool { inGallery || editorBusy }
  var editorBusy: Bool {
    finalizing != nil || showMask || showLooks || !progress.isEmpty || ticket != nil || cloud != nil
      || showSave || sendingSelection || assistant.request != nil
  }
  var isProof: Bool { comparison == .proof && proof != nil }
  var ready: Bool {
    !busy && !dragging && !renderedFast && !rendering && renderedID == photo.id
      && renderedEdits == draft.active.edits && renderedMask == draft.mask
  }
  var canSave: Bool {
    if currentFile != nil { return canFinish }
    return ready && !isProof && (stamp == nil || connected && !locked && !needsCheck)
  }
  var left: CGImage {
    if isProof { return proof!.image }
    return comparison == .last ? previous ?? photo.image : photo.image
  }
  var right: CGImage {
    isProof || (currentFile != nil && proof != nil && !dragging) ? proof!.actual.image : preview
  }
  var signature: String {
    mode.rawValue + refs.filter { $0.selected }.map { $0.id.uuidString + $0.part }.joined()
  }
  var stale: Bool { !draft.refs.isEmpty && draft.refs != signature }
  var selectedCount: Int { refs.filter { $0.selected }.count }
  var imageTitle: String { demo ? "海岸灯塔 · 示例" : photo.name }
  var saveTitle: String {
    currentFile != nil ? "完成精修" : stamp == nil ? "导出预览 JPEG" : copyID == nil ? "保存为虚拟副本" : "更新此副本"
  }
  var outcome: String {
    draft.origin == "模板" ? draft.active.recipe.name : draft.selected == 0 ? "自然精修" : "大胆方案"
  }
  var modelName: String { model == .local ? "Qwen4" : "Codex" }
  init(sample: URL? = nil) {
    let url = sample ?? Bundle.main.url(forResource: "coast", withExtension: "png")!
    let example = try! Picture(url: url, name: "海岸灯塔")
    photo = example
    preview = example.image
    if let other = try? Picture(
      url: url.deletingLastPathComponent().appendingPathComponent("peak.png"), name: "群山 · 样片",
      limit: 1024)
    {
      refs = [Reference(photo: other)]
    }
    render()
  }
  func start(root: URL = Lightroom.base) {
    guard timer == nil else { return }
    do { link = try Lightroom(root: root) } catch { message = "Lightroom 连接目录不可用。仍可打开本机照片。" }
    watch.start(
      link: nil,
      file: root == Lightroom.base
        ? LibraryDB.location : root.appendingPathComponent("test-index.sqlite3"))
    gallery.start(self)
    publishHome()
    assistant.memory.open(gallery.db)
    looks.open(gallery.db)
    culler.index = gallery.db
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.poll() }
    }
  }
  func stop() {
    persistEdit()
    importJob?.cancel()
    assistant.stop()
    gallery.cancel()
    culler.cancel()
    watch.stop()
    timer?.invalidate()
    timer = nil
    link?.close()
    link = nil
    job?.cancel()
    stopServer()
  }
  func resetRenderSource() {
    fastSource = nil
    renderedID = nil
  }
  func render() {
    if currentFile != nil && !dragging && !isOpening { persistEdit() }
    guard !rendering else { return }
    let edits = draft.active.edits
    let id = photo.id
    let mask = draft.mask
    let full = photo.image
    let cached = subjectCache?.0 == id ? subjectCache?.1 : nil
    let reduced = fast
    let source = reduced ? fastSource! : photo.image
    if renderedMask == mask && renderedEdits == edits && renderedID == id && renderedFast == reduced
    {
      return
    }
    if edits.isNeutral && mask == nil {
      renderedMask = nil
      renderedFast = false
      preview = source
      renderedID = id
      renderedEdits = edits
      return
    }
    rendering = true
    Task {
      let result = await Task.detached(priority: .userInitiated) {
        Result { () throws -> (CGImage, CGImage?) in
          let base = try Engine.render(source, edits)
          guard let mask else { return (base, nil) }
          let map = try cached ?? SubjectMap.generate(full)
          return (try SubjectMap.render(base, map: map, plan: mask), map)
        }
      }.value
      rendering = false
      if photo.id != id {
        render()
        return
      }
      switch result {
      case .success(let frame):
        let pic = frame.0
        if let map = frame.1 { subjectCache = (id, map) }
        renderedMask = mask
        renderedFast = reduced
        preview = pic
        renderedID = id
        renderedEdits = edits
      case .failure(let err):
        message = err.localizedDescription
        return
      }
      // One in-flight frame; coalesce slider input instead of queuing stale frames.
      if draft.mask != mask || draft.active.edits != edits || fast != reduced { render() }
    }
  }
  func mark() {
    undo.append(draft)
    if undo.count > 30 { undo.removeFirst() }
  }
  func restore() {
    guard !busy, let old = undo.popLast() else { return }
    draft = old
    comparison = .base
    render()
  }
  func change(_ selected: Int) {
    guard !busy else { return }
    draft.selected = selected
    render()
  }
  func reset() {
    mark()
    draft.active.tune = Tune()
    render()
  }
  func slider(_ key: WritableKeyPath<Tune, Double>) -> Binding<Double> {
    Binding(
      get: { self.draft.active.tune[keyPath: key] },
      set: { x in
        if !self.dragging { self.mark() }
        self.draft.active.tune[keyPath: key] = x
        self.render()
      })
  }
  func sliding(_ begin: Bool) {
    if begin && !dragging { mark() }
    if reduceDuringAdjustment && begin && fastSource == nil {
      fastSource = Engine.dragPreview(photo.image)
    }
    dragging = begin
    if !begin { render() }
  }
  func select(_ id: UUID) {
    guard let i = refs.firstIndex(where: { $0.id == id }) else { return }
    let enabled = !refs[i].selected
    if mode == .one { for j in refs.indices { refs[j].selected = false } }
    refs[i].selected = enabled
  }
  func setMode(_ new: MatchMode) {
    if new == .one {
      let first = refs.firstIndex(where: { $0.selected })
      for i in refs.indices { refs[i].selected = i == first }
    }
    mode = new
  }
  func open(_ reference: Bool) {
    guard !editorBusy, !gallery.moving, !reference || !inGallery else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = reference
    panel.allowedContentTypes = [.image]
    panel.prompt = reference ? "添加参考图" : "打开照片"
    guard panel.runModal() == .OK else { return }
    do {
      if reference {
        let list = try panel.urls.map { Reference(photo: try Picture(url: $0, limit: 1024)) }
        if list.isEmpty { return }
        if mode == .one && list.count > 1 { mode = .blend }
        if mode == .one { for i in refs.indices { refs[i].selected = false } }
        refs.append(contentsOf: list)
      } else if let url = panel.url {
        let image = try Picture(url: url)
        if currentFile != nil || inGallery {
          leaveDesk()
          load(image, nil)
          inGallery = false
        } else {
          accept(image, nil)
        }
      }
    } catch { message = error.localizedDescription }
  }
  func accept(_ image: Picture, _ session: String?, copy: String? = nil) {
    guard ticket == nil else { return }
    if !demo && (!refs.isEmpty || !prompt.isEmpty || !undo.isEmpty || draft.origin != "手动调色") {
      waiting = (image, session, copy)
      showReplace = true
      return
    }
    load(image, session, copy: copy)
  }
  func replace(_ yes: Bool) {
    if yes, let waiting { load(waiting.photo, waiting.stamp, copy: waiting.copy) }
    waiting = nil
    showReplace = false
  }
  func load(_ image: Picture, _ session: String?, copy: String? = nil) {
    taskID = nil
    job?.cancel()
    progress = ""
    cloud = nil
    prompt = ""
    showSave = false
    undo = []
    refs = []
    mode = .one
    model = .local
    comparison = .base
    fastSource = nil
    dragging = false
    photo = image
    preview = image.image
    demo = false
    previous = nil
    stamp = session
    copyID = copy
    locked = false
    message = ""
    partial = ""
    warning = ""
    connected = session.map { link?.linked($0) == true } ?? false
    proof = nil
    savedFrame = nil
    needsCheck = false
    draft = Draft(
      Pair(
        gentle: Recipe(name: "保留初修", reason: "可直接微调，或添加参考图后让 AI 提供两版建议。", edits: Edits()),
        bold: Recipe(
          name: "增强层次", reason: "手动起点。提亮阴影，压住高光，增加整体对比。",
          edits: Edits(contrast: 18, highlights: -16, shadows: 12, sat: 8)), notes: ""),
      origin: "手动调色")
    render()
  }
  func exportJPEG() {
    guard stamp == nil, ready else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.jpeg]
    panel.nameFieldStringValue = (imageTitle as NSString).deletingPathExtension + "-光屿.jpg"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let dest = url.resolvingSymlinksInPath()
      for pic in [photo] + refs.map(\.photo) {
        if let src = pic.source?.resolvingSymlinksInPath(),
          src.path.caseInsensitiveCompare(dest.path) == .orderedSame
            || ((try? src.resourceValues(forKeys: [.fileResourceIdentifierKey])
              .fileResourceIdentifier)?.isEqual(
                try? dest.resourceValues(forKeys: [.fileResourceIdentifierKey])
                  .fileResourceIdentifier) == true)
        {
          throw StudioError("请另选一个文件名，保留原片和参考图。")
        }
      }
      try Engine.jpeg(preview, edge: 2048, quality: 0.96).write(to: url, options: .atomic)
      message = "已导出预览 · \(url.lastPathComponent)"
    } catch { message = error.localizedDescription }
  }
  func handleSave() {
    guard canSave else { return }
    if currentFile != nil {
      finishEdit()
    } else if stamp == nil {
      exportJPEG()
    } else {
      showSave = true
    }
  }
  func save(check: Bool) {
    showSave = false
    guard let link, let stamp, ticket == nil, connected, !locked, !busy else { return }
    if check && savedFrame == nil { return }
    if !check && !canSave { return }
    do {
      ticket = try link.submit(
        stamp, edits: draft.active.edits, snapshot: check ? savedFrame! : preview, check: check,
        copy: copyID)
      message = ""
      partial = ""
    } catch { message = error.localizedDescription }
  }
  private func poll() {
    gallery.tick(self)
    watch.tick(self)
    guard let link else { return }
    link.beat()
    pollDesk(link)
    let live = stamp.map { link.linked($0) } ?? false
    if live != connected { connected = live }
    if let t = ticket {
      do {
        if let r = try link.response(t, expected: copyID) {
          ticket = nil
          copyID = r.copy ?? copyID
          if r.uncertain || r.blocked { locked = true }
          if r.blocked {
            proof = nil
            comparison = .base
            partial = "已暂停写入，当前调整仍在。"
            message = r.error ?? "请在 Lightroom 核对副本。"
            return
          }
          if r.saved {
            savedFrame = t.snapshot
            warning = r.warning.map { "以下参数与回读不一致，请核对 · " + $0 } ?? ""
            needsCheck = r.photo == nil
            if let photo = r.photo {
              proof = Proof(image: t.snapshot, actual: photo)
              comparison = .proof
              if photo.image.width != t.snapshot.width || photo.image.height != t.snapshot.height {
                warning += " 显影尺寸发生变化，请在 Lightroom 复核。"
              }
              message = "已保存并取回副本显影 · #\(r.copy ?? "")"
            } else {
              proof = nil
              comparison = .base
              partial = "已保存，尚未核对。请只重试核对。"
              message = r.error ?? ""
            }
          } else {
            if r.uncertain {
              partial = "副本创建状态不明确，已暂停写入。请回 Lightroom 检查。"
            } else if r.copy != nil {
              partial = t.check ? "无法核对。" : "副本已存在，未确认本次写入。"
            }
            message = r.error ?? "Lightroom 未完成操作。"
          }
        } else if t.date.timeIntervalSinceNow < -120 && partial.isEmpty {
          partial = "正在等待 Lightroom。请检查副本，勿重复保存。"
        }
      } catch {
        ticket = nil
        locked = true
        message = error.localizedDescription
      }
      return
    }
    if hasService && server?.isRunning == false {
      hasService = false
      localAccess = nil
      serviceState = "已停止"
    }
  }

  func stopServer() {
    if let server, server.isRunning { server.terminate() }
    server = nil
    localAccess = nil
    hasService = false
    serviceState = "按需启动"
  }
  private func verify(_ q: Qwen) async throws {
    let mode = try await q.ready()
    try Task.checkCancellation()
    if message == serviceState { message = "" }
    localAccess = mode
    serviceState = (hasService ? "工作台已连接" : "已有服务在线") + " · " + mode.rawValue
  }
  func makeReady(_ q: Qwen) async throws {
    localAccess = nil
    serviceState = "正在检查本机服务…"
    do {
      do {
        try await verify(q)
        return
      } catch let e as URLError where e.code == .cannotConnectToHost {
        try Task.checkCancellation()
        if server?.isRunning != true {
          server = try Qwen.start(high: highMemory)
          hasService = true
        }
      }
      serviceState = "正在启动…"
      for _ in 0..<60 {
        try await Task.sleep(nanoseconds: 500_000_000)
        do {
          try await verify(q)
          return
        } catch is URLError { if server?.isRunning != true { break } }
      }
      throw StudioError("本机 oMLX 未能启动。请检查 Qwen4 服务和 18084 端口。")
    } catch {
      if !Task.isCancelled { serviceState = error.localizedDescription }
      throw error
    }
  }
  func startServer() {
    guard !editorBusy, !assistant.working, !gallery.analyzing, !watch.analyzing else { return }
    message = ""
    progress = "正在检查服务"
    Task {
      defer { progress = "" }
      do { try await makeReady(Qwen(key: apiKey)) } catch {
        serviceState = error.localizedDescription
        if !showService { message = error.localizedDescription }
      }
    }
  }
  // Explicit one-shot launch diagnostic. Only the bundled samples can enter this request.
  // Never run it when importing a photo, on normal launches or against a cloud provider.
  func checkBundledSample() {
    guard !didRunDemoCheck, demo, model == .local, !busy,
      let sample = Bundle.main.url(forResource: "coast", withExtension: "png"),
      let reference = Bundle.main.url(forResource: "peak", withExtension: "png"),
      let primary = try? Picture(url: sample),
      let other = try? Picture(url: reference, limit: 1024),
      let packet = try? Packet(
        photo: primary, refs: [Reference(photo: other)], mode: .one,
        text: "保留日落暖色，轻柔地提亮暗部。", last: nil)
    else { return }
    didRunDemoCheck = true
    let id = photo.id
    let out = Lightroom.support.appendingPathComponent("GuangyuStudio/LocalCheck.txt")
    func record(_ stage: String) {
      let value = String(ProcessInfo.processInfo.processIdentifier) + " " + stage
      try? Data(value.utf8).write(to: out, options: .atomic)
    }
    record("starting")
    progress = "正在检查本机服务"
    Task {
      defer { progress = "" }
      do {
        let q = Qwen()
        try await makeReady(q)
        record(localAccess == .automatic ? "authenticated" : "connected")
        guard demo, photo.id == id, model == .local else { return }
        progress = "Qwen4 正在分析内置样片"
        let pair = try await q.analyze(packet, alreadyChecked: true)
        while rendering { try await Task.sleep(nanoseconds: 15_000_000) }
        guard demo, photo.id == id, model == .local else { return }
        previous = preview
        draft = Draft(pair, origin: Provider.local.rawValue, refs: signature)
        render()
        while rendering { try await Task.sleep(nanoseconds: 15_000_000) }
        if renderedID == id && renderedEdits == draft.active.edits && renderedMask == draft.mask
          && draft.options.count == 2
        {
          message = ""
          record(localAccess == .automatic ? "authenticated preview ready" : "preview ready")
        } else {
          record("preview failed")
        }
      } catch {
        message = error.localizedDescription
        record(
          error is LocalAccess.AuthenticationFailure
            ? "authentication failed" : (localAccess == nil ? "start failed" : "inference failed"))
      }
    }
  }
  func analyze(template: PhotoLook? = nil) {
    guard ready, !assistant.working, !isProof else { return }
    if template != nil { model = .local }
    if model == .local && (watch.analyzing || gallery.analyzing) {
      message = "Qwen4 正在为图库选片。请稍后再试，或在图库右上角暂停自动初审。"
      return
    }
    message = ""
    do {
      let previous =
        (draft.origin == "手动调色" && draft.active.edits.isNeutral)
          || (draft.origin == "内置示例" && undo.isEmpty) ? nil : draft.active
      let instruction = assistant.gradingText(self) + (template.map { "\n" + $0.adaptation } ?? "")
      let packet = try Packet(
        photo: photo, refs: refs, mode: mode, text: instruction,
        last: template == nil ? previous : nil)
      if model == .cloud { cloud = packet } else { send(packet, .local, template: template) }
    } catch { message = error.localizedDescription }
  }
  func authorize(_ id: UUID) {
    guard let packet = cloud, packet.id == id, model == .cloud else { return }
    cloud = nil
    send(packet, .cloud)
  }
  private func send(_ request: Packet, _ engine: Provider, template: PhotoLook? = nil) {
    let id = request.id
    let submitted = prompt
    let action = template.map { "适配「" + $0.name + "」" } ?? "生成两套调色方案"
    let scope = signature
    let old = preview
    let sourceID = photo.id
    taskID = id
    progress = engine == .local ? "Qwen4 正在分析" : "Codex 正在分析"
    let client = Qwen(key: apiKey)
    job = Task { [self] in
      defer {
        if taskID == id {
          progress = ""
          job = nil
          taskID = nil
        }
      }
      do {
        let result: Pair
        if engine == .local {
          try await makeReady(client)
          try Task.checkCancellation()
          result = try await client.analyze(request, alreadyChecked: true) { [weak self] count in
            if self?.taskID == id { self?.progress = "Qwen4 正在重算 " + String(count) + " 项参数" }
          }
        } else {
          result = try await Task.detached(priority: .userInitiated) {
            try CloudRunner.analyze(request)
          }.value
        }
        guard taskID == id, !Task.isCancelled, scope == signature, sourceID == photo.id else {
          return
        }
        mark()
        previous = old
        let approved = draft.mask
        draft = Draft(result, origin: engine.rawValue, refs: scope)
        draft.mask = approved
        comparison = .base
        assistant.record(
          PhotoTurn(
            question: submitted.isEmpty ? action : submitted,
            answer: result.gentle.name + " · " + result.gentle.reason + "\n" + result.bold.name
              + " · " + result.bold.reason, task: .edit, source: engine.rawValue), self)
        if submitted == prompt { prompt = "" }
        render()
      } catch {
        if taskID == id {
          if engine == .local && (error is URLError || error is LocalAccess.AuthenticationFailure) {
            localAccess = nil
            serviceState = error.localizedDescription
          }
          message = error.localizedDescription
        }
      }
    }
  }
  func cancelLocal() {
    guard model == .local && taskID != nil else { return }
    job?.cancel()
    taskID = nil
    progress = ""
    message = "已取消等待，保留当前草稿。"
  }
}
