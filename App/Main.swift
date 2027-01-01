import AppKit
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  weak var studio: Studio?
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if studio?.culler.applying == true || studio?.gallery.moving == true { return .terminateCancel }
    if studio?.finalizing != nil {
      let alert = NSAlert()
      alert.messageText = "正在等待高清成片"
      alert.informativeText = "现在退出会中断本次导出，已保存的草稿和历史成片会保留。"
      alert.addButton(withTitle: "继续等待")
      alert.addButton(withTitle: "退出")
      if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
    }
    studio?.persistEdit()
    if studio?.draftError == true {
      let alert = NSAlert()
      alert.messageText = "当前草稿尚未写入磁盘"
      alert.informativeText = "退出会失去上次成功保存之后的调整。"
      alert.addButton(withTitle: "继续编辑")
      alert.addButton(withTitle: "放弃未保存的调整并退出")
      if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
    }
    if studio?.sendingCloud == true {
      let alert = NSAlert()
      alert.messageText = "请等待当前 Codex 任务结束"
      alert.informativeText = "结束后光屿会清理本次临时预览。"
      alert.runModal()
      return .terminateCancel
    }
    if let s = studio, s.ticket != nil {
      let alert = NSAlert()
      alert.messageText = "正在等待 Lightroom 返回"
      alert.informativeText = "现在退出可能无法确认副本是否写入。请先在 Lightroom 核对，避免重复创建。"
      alert.addButton(withTitle: "继续等待")
      alert.addButton(withTitle: "退出")
      if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
    }
    return .terminateNow
  }
  func applicationWillTerminate(_ notification: Notification) { studio?.stop() }
}
@main struct GuangyuApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var studio = Studio()
  var body: some Scene {
    Window("光屿", id: "editor") {
      Workspace(s: studio).onAppear {
        delegate.studio = studio
        studio.inGallery =
          !CommandLine.arguments.contains("--check-local-demo")
          && !CommandLine.arguments.contains("--check-local")
        studio.start()
        if CommandLine.arguments.contains("--check-local-demo") {
          studio.checkBundledSample()
        } else if CommandLine.arguments.contains("--check-local") {
          studio.startServer()
        }
      }
    }.defaultSize(width: 1220, height: 790).windowResizability(.contentMinSize)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button("返回图库") { studio.leaveDesk() }.keyboardShortcut(
            "l", modifiers: [.command, .shift]
          ).disabled(studio.editorBusy)
          Button("导入照片…") { studio.chooseImport() }.keyboardShortcut("o").disabled(
            studio.editorBusy)
          Button("添加参考图…") { studio.open(true) }.keyboardShortcut(
            "r", modifiers: [.command, .shift]
          ).disabled(studio.busy || studio.isProof)
          Button(studio.saveTitle) { studio.handleSave() }.keyboardShortcut("s").disabled(
            !studio.canSave)
        }
        CommandMenu("调色") {
          Button("撤销上次调色") { studio.restore() }.keyboardShortcut(
            "z", modifiers: [.command, .option]
          ).disabled(studio.undo.isEmpty || studio.busy)
          Button("本机服务") { studio.showService = true }
          Button("Lightroom 精修目录") { studio.showHelp = true }
        }
      }
  }
}
