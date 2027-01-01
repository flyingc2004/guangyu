import AppKit
import SwiftUI

extension Studio {
  var correctCatalog: Bool {
    guard let home, let host else { return false }
    return host.catalog == home.catalog.path && userCatalog == host.catalog && host.owner == home.id
  }
  func publishHome() {
    guard let home, let link, link.current, home.valid else { return }
    do {
      try Data("catalog\t\(home.catalog.path)\nowner\t\(home.id)\n".utf8)
        .write(to: link.file("desk.target"), options: .atomic)
    } catch { catalogIssue = error.localizedDescription }
  }
  func openLightroom() {
    guard let home, home.valid else {
      catalogIssue = "光屿原片目录离线。"
      return
    }
    let app = URL(
      fileURLWithPath: "/Applications/Adobe Lightroom Classic/Adobe Lightroom Classic.app")
    let conf = NSWorkspace.OpenConfiguration()
    let done: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
      if let error { Task { @MainActor in self?.catalogIssue = error.localizedDescription } }
    }
    if home.isNewCatalog(home.catalog.path) {
      NSWorkspace.shared.open(
        [home.catalog], withApplicationAt: app, configuration: conf, completionHandler: done)
    } else if !userCatalog.isEmpty
      || FileManager.default.fileExists(atPath: home.catalogFolder.path)
    {
      catalogIssue = "精修目录不可用，请检查原位置。不会改用其他目录。"
    } else {
      NSWorkspace.shared.openApplication(at: app, configuration: conf, completionHandler: done)
    }
  }
  func approveTarget() {
    guard let home, let h = host, let link, link.current, bindingID.isEmpty,
      home.isNewCatalog(h.catalog), userCatalog.isEmpty,
      h.owner.isEmpty || h.owner == home.id
    else {
      catalogIssue = "只能连接光屿为本次图库准备的新目录。"
      return
    }
    do {
      publishHome()
      let id = UUID().uuidString
      try Data("id\t\(id)\ncatalog\t\(home.catalog.path)\nowner\t\(home.id)\n".utf8)
        .write(to: link.file("catalog.request"), options: .atomic)
      bindingID = id
      catalogIssue = ""
    } catch { catalogIssue = error.localizedDescription }
  }
  func pollCatalog(_ link: Lightroom) {
    guard !bindingID.isEmpty, let reply = link.dict(bindingID + ".reply") else { return }
    defer {
      try? FileManager.default.removeItem(at: link.file(bindingID + ".reply"))
      bindingID = ""
    }
    guard let home, let db = gallery.db, reply["id"] == bindingID, reply["done"] == "yes",
      reply["owner"] == home.id, reply["catalog"] == home.catalog.path,
      home.isNewCatalog(home.catalog.path),
      host?.catalog == home.catalog.path
    else {
      catalogIssue = reply["error"] ?? "尚未核对新目录，未交接任何照片。"
      return
    }
    do {
      let path = home.catalog.path
      var updated = records
      var b = batch
      try db.transaction {
        if var active = b {
          guard active.catalog.isEmpty || active.catalog == path else {
            throw StudioError("本批次属于其他目录。")
          }
          active.catalog = path
          for f in active.photos {
            guard var r = records[f], r.catalog.isEmpty || r.catalog == path else {
              throw StudioError("照片所属目录不符。")
            }
            r.catalog = path
            updated[f] = r
            try db.put(r, "develop", f)
          }
          try db.put(active, "batch")
          b = active
        }
        try db.put(path, "target")
      }
      userCatalog = path
      records = updated
      batch = b
      catalogIssue = ""
      showHelp = false
    } catch { catalogIssue = error.localizedDescription }
  }
}

struct CatalogSetup: View {
  @ObservedObject var s: Studio
  @Stored private var copied = false
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Lightroom 精修目录").font(.title2.weight(.semibold))
        Spacer()
        if s.correctCatalog {
          Label("已连接", systemImage: "checkmark").foregroundStyle(Color.tintMint)
        }
      }
      if let home = s.home {
        if s.userCatalog.isEmpty {
          Text("在 Lightroom Classic 选「文件 → 新建目录」，存到下面的文件夹，命名为「精修」。").fixedSize(
            horizontal: false, vertical: true)
          HStack {
            Text(home.folder.path).textSelection(.enabled).lineLimit(2)
            Spacer()
            Button(copied ? "已复制" : "复制位置") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(home.folder.path, forType: .string)
              copied = true
            }
          }.padding(10).background(Color.well, in: RoundedRectangle(cornerRadius: 5))
          Text("在保存窗口按 ⇧⌘G 粘贴位置。创建后回到光屿，无需在 Lightroom 导入照片。").font(.callout).foregroundStyle(
            Color.ash)
          if let h = s.host, h.catalog != home.catalog.path {
            Text("当前打开的是其他目录，光屿不会向它添加照片。").foregroundStyle(Color.ash)
          }
        } else {
          Text(s.userCatalog).textSelection(.enabled)
          if !s.correctCatalog {
            Text("未连接到本图库的精修目录，照片和草稿仍留在光屿。").foregroundStyle(Color.ash)
          }
        }
        if let host = s.host {
          Text("光屿插件 " + host.version).font(.caption).foregroundStyle(Color.ash)
        }
        if s.host == nil {
          Text("等待光屿插件 0.5.0。若已打开 Lightroom，请在增效工具管理器中启用或重新载入。").font(.caption).foregroundStyle(
            Color.ash)
        }
        if !s.catalogIssue.isEmpty {
          Text(s.catalogIssue).foregroundStyle(.orange).textSelection(.enabled)
        }
        HStack {
          Button("定位插件") {
            do { try Lightroom.install() } catch { s.catalogIssue = error.localizedDescription }
          }.buttonStyle(.plain).foregroundStyle(Color.ash)
          Spacer()
          Button(s.correctCatalog ? "完成" : "稍后") { s.showHelp = false }.keyboardShortcut(
            .cancelAction)
          if !s.correctCatalog {
            if s.host?.catalog == home.catalog.path && s.userCatalog.isEmpty {
              Button(s.bindingID.isEmpty ? "核对并绑定" : "正在核对") { s.approveTarget() }
                .disabled(!s.bindingID.isEmpty).buttonStyle(Tile(primary: true))
            } else {
              Button(s.userCatalog.isEmpty ? "打开 Lightroom" : "打开精修目录") { s.openLightroom() }
                .buttonStyle(Tile(primary: true))
            }
          }
        }
      } else {
        Text(s.catalogIssue).foregroundStyle(.orange)
        Button("返回") { s.showHelp = false }
      }
    }.lineSpacing(3).padding(24).frame(width: 484).fixedSize(horizontal: false, vertical: true)
      .background(Color.pane)
      .onAppear {
        do {
          _ = try s.prepareHome()
          s.publishHome()
        } catch { s.catalogIssue = error.localizedDescription }
      }
  }
}
