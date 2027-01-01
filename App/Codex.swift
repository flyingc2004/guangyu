import Foundation

// No user input is ever passed to a shell. Only a frozen, approved Packet enters here.
enum CloudRunner {
  static let cli =
    "/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"
  static let sandbox = "/usr/bin/sandbox-exec"
  static let flags = [
    "shell_tool", "view_image", "hooks", "apps", "plugins", "shell_snapshot", "multi_agent",
    "image_generation", "memories", "goals",
  ]
  static func analyze(_ packet: Packet) throws -> Pair {
    try Packet.decode(run(prompt: packet.prompt, items: packet.items, schema: Packet.schema))
  }
  static func run(prompt: String, items: [Data], schema: Data) throws -> String {
    let fm = FileManager.default
    guard fm.isExecutableFile(atPath: sandbox), fm.isExecutableFile(atPath: cli) else {
      throw StudioError("缺少本机 Codex CLI 或隔离工具。请使用本地模式。")
    }
    let work = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
      .appendingPathComponent("Guangyu-" + UUID().uuidString)
    try fm.createDirectory(
      at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: work) }
    let auth: String
    #if MOCK_CLOUD
      auth = work.deletingLastPathComponent().appendingPathComponent(UUID().uuidString).path
      try fm.createDirectory(atPath: auth, withIntermediateDirectories: true)
      defer { try? fm.removeItem(atPath: auth) }
      try Data("AGENTS-SENTINEL".utf8).write(to: URL(fileURLWithPath: auth + "/AGENTS.md"))
      try Data("{}".utf8).write(to: URL(fileURLWithPath: auth + "/auth.json"))
    #else
      auth = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
    #endif
    // A fresh CLI home prevents access to previous conversations, configuration and skills.
    // Only the CLI resolves the read-only login link. Never read or copy a credential here.
    let cleanHome = work.appendingPathComponent("client")
    try fm.createDirectory(at: cleanHome, withIntermediateDirectories: false)
    try fm.createSymbolicLink(
      atPath: cleanHome.appendingPathComponent("auth.json").path,
      withDestinationPath: auth + "/auth.json")
    let output = work.appendingPathComponent("out.json")
    try schema.write(to: work.appendingPathComponent("format.json"))
    try Data(prompt.utf8).write(to: work.appendingPathComponent("prompt"))
    var args = [
      "-a", "never", "exec", "--ignore-user-config", "--skip-git-repo-check", "--ephemeral",
      "--sandbox", "read-only", "--color", "never",
      "-c", "approval_policy=\"never\"", "-c", "project_doc_max_bytes=0", "-c",
      "history.persistence=\"none\"", "-c", "web_search=\"disabled\"", "-c",
      "model_reasoning_effort=\"medium\"",
    ]
    for flag in flags { args += ["--disable", flag] }
    #if MOCK_CLOUD
      args += [
        "-m", "gpt-5.4", "-c", "model_provider=\"fixture\"", "-c",
        "model_providers.fixture.name=\"fixture\"", "-c",
        "model_providers.fixture.base_url=\"http://127.0.0.1:18089/v1\"", "-c",
        "model_providers.fixture.wire_api=\"responses\"",
      ]
    #endif
    for (i, jpeg) in items.enumerated() {
      let name = "img-\(i).jpg"
      try jpeg.write(to: work.appendingPathComponent(name))
      args += ["--image", name]
    }
    args += ["--output-schema", "format.json", "--output-last-message", "out.json", "-"]
    // Deny arbitrary file contents and child programs. Only the CLI has access to its
    // existing auth file. Model tools, project instructions, memories and plugins are off.
    var profile = """
      (version 1)
      (allow default)
      (deny file-write* process-exec)
      (deny file-read-data (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp")
          (subpath "/private/var/folders") (subpath "/private/var/tmp") (subpath "/opt")
          (subpath "/Network") (subpath "/Users/Shared") (subpath "/usr/local"))
      (allow process-exec (literal (param "CLI")))
      (allow file-read-data (literal (param "CLI")) (literal (param "AUTH")))
      (allow file-read-data file-write* (subpath (param "WORK")) (literal "/dev/null") (literal "/dev/urandom"))
      """
    #if MOCK_CLOUD
      profile +=
        "\n(deny network-outbound)\n(allow network-outbound (remote ip \"localhost:18089\"))"
    #endif
    let p = Process()
    p.currentDirectoryURL = work
    p.environment = [
      "HOME": work.path, "TMPDIR": work.path, "CODEX_HOME": cleanHome.path,
      "CODEX_SQLITE_HOME": work.path,
      "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "NO_COLOR": "1",
      "NO_PROXY": "127.0.0.1,localhost",
    ]
    p.executableURL = URL(fileURLWithPath: sandbox)
    p.arguments =
      [
        "-D", "WORK=" + (work.path.hasPrefix("/var/") ? "/private" : "") + work.path, "-D",
        "AUTH=" + (auth.hasPrefix("/var/") ? "/private" : "") + auth + "/auth.json", "-D",
        "CLI=" + cli, "-p", profile, cli,
      ] + args
    let input = try FileHandle(forReadingFrom: work.appendingPathComponent("prompt"))
    defer { try? input.close() }
    p.standardInput = input
    p.standardOutput = FileHandle.nullDevice
    #if MOCK_CLOUD
      p.standardError = FileHandle.standardError
      p.standardOutput = FileHandle.standardOutput
    #else
      p.standardError = FileHandle.nullDevice
    #endif
    let finished = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in finished.signal() }
    try p.run()
    if finished.wait(timeout: .now() + 240) == .timedOut {
      if p.isRunning { p.terminate() }
      if finished.wait(timeout: .now() + 3) == .timedOut, p.isRunning {
        kill(p.processIdentifier, SIGKILL)
        p.waitUntilExit()
      }
      throw StudioError("Codex 超时，原方案已保留。下次发送仍需确认。")
    }
    #if MOCK_CLOUD
      print(
        "return:", p.terminationStatus, "why", p.terminationReason.rawValue,
        try fm.contentsOfDirectory(atPath: work.path))
    #endif
    guard p.terminationStatus == 0, let contents = try? String(contentsOf: output, encoding: .utf8)
    else {
      throw StudioError("Codex 未能完成隔离任务。请检查 CLI 登录和网络，或改用本机。不会自动重发。")
    }
    return contents
  }
}
