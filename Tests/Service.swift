import Foundation

@main struct ServiceTests {
  static func main() async {
    var server: Process?
    func stop() {
      if let s = server, s.isRunning {
        s.terminate()
        s.waitUntilExit()
      }
    }
    do {
      let q = Qwen()
      precondition(LocalAccess.login(port: 18085, manual: "").mode == .anonymous)
      precondition(LocalAccess.login(port: 18084, manual: " test-only ").mode == .manual)
      let probeOnly = CommandLine.arguments.contains("--check")
      if !probeOnly {
        do { try await q.ready() } catch let e as URLError where e.code == .cannotConnectToHost {
          server = try Qwen.start()
          for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 500_000_000)
            guard server?.isRunning == true else { throw StudioError("oMLX 未启动") }
            if LocalAccess.profile() != nil { break }
          }
        }
      }
      print("Expected service identified:", LocalAccess.profile() != nil)
      let start = Date()
      let mode = try await q.ready()
      print("GET models:", mode.rawValue, Qwen.model)
      guard mode == .automatic else { throw StudioError("没有使用现有服务的认证。") }
      fflush(stdout)
      if !probeOnly {
        let photo = try Picture(url: URL(fileURLWithPath: "Resources/coast.png"))
        let ref = Reference(photo: try Picture(url: URL(fileURLWithPath: "Resources/peak.png")))
        let request = try Packet(
          photo: photo, refs: [ref], mode: .one, text: "柔化暗部，保留暖色夕阳。", last: nil)
        let output = try await q.analyze(request)
        print(
          "PASS 本机看图", output.valid, output.gentle.name, output.bold.name,
          Int(-start.timeIntervalSinceNow), "s")
      }
      stop()
    } catch {
      print("FAIL", error.localizedDescription)
      stop()
      exit(1)
    }
  }
}
