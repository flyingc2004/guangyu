import Darwin
import Foundation

// An automatically supplied token is only for the registered oMLX installation,
// never a generic OpenAI-compatible endpoint or another app that reused the port.
enum LocalAccess {
  struct AuthenticationFailure: LocalizedError {
    let errorDescription: String?
    init(_ msg: String) { errorDescription = msg }
  }
  enum Mode: String {
    case automatic = "自动认证"
    case manual = "手动认证"
    case anonymous = "本机连接"
  }
  struct Login {
    let mode: Mode
    let value: String
  }
  private struct Settings: Decodable {
    struct Auth: Decodable { let api_key: String? }
    struct Server: Decodable {
      let host: String
      let port: Int
    }
    let auth: Auth
    let server: Server
  }
  static func readKey(from url: URL) -> String? {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFREG,
      st.st_mode & 0o077 == 0, st.st_size > 0, st.st_size < 1024 * 1024,
      let data = try? file.read(upToCount: 1024 * 1024),
      let settings = try? JSONDecoder().decode(Settings.self, from: data),
      settings.server.host == "127.0.0.1", settings.server.port == 18084,
      let token = settings.auth.api_key, !token.isEmpty, !token.contains(where: \.isNewline)
    else { return nil }
    return token
  }
  private static func list(_ args: [String]) -> [String] {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    p.arguments = ["-nP", "-w", "-a"] + args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return [] }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
  }
  static func profile() -> URL? {
    let lines = list(["-u", String(getuid()), "-iTCP@127.0.0.1:18084", "-sTCP:LISTEN", "-Fpn"])
    let pids = lines.filter { $0.hasPrefix("p") }.compactMap { Int($0.dropFirst()) }
    guard pids.count == 1, lines.contains("n127.0.0.1:18084") else { return nil }
    let base = Qwen.service.deletingLastPathComponent()
    let python = base.appendingPathComponent("runtime/bin/python").resolvingSymlinksInPath().path
    let normal = base.appendingPathComponent("server")
    let high = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/GuangyuStudio/HighMemory")
    let records = Set(list(["-p", String(pids[0]), "-Fn"]))
    guard records.contains("n" + python), records.contains("n" + base.path) else { return nil }
    for folder in [normal, high] {
      if records.contains("n" + folder.appendingPathComponent("logs/server.log").path)
        || records.contains("n" + folder.appendingPathComponent("logs/crash.log").path)
      {
        return folder.appendingPathComponent("settings.json")
      }
    }
    return nil
  }
  static func login(port: Int, manual: String) -> Login {
    let entered = manual.trimmingCharacters(in: .whitespacesAndNewlines)
    if !entered.isEmpty { return Login(mode: .manual, value: entered) }
    guard port == 18084, let file = profile(), let value = readKey(from: file)
    else { return Login(mode: .anonymous, value: "") }
    return Login(mode: .automatic, value: value)
  }
}
