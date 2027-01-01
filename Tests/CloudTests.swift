import Foundation

@main struct TestCLI {
  static func main() {
    #if MOCK_CLOUD
      do {
        let photo = try Picture(url: URL(fileURLWithPath: "Resources/coast.png"))
        let other = try Picture(url: URL(fileURLWithPath: "Resources/peak.png"))
        let packet = try Packet(
          photo: photo,
          refs: [
            Reference(photo: other, part: "高光"),
            Reference(photo: photo, selected: false, part: "PRIVATE-CANARY"),
          ], mode: .compose, text: "VISIBLE-CANARY", last: nil)
        let result = try CloudRunner.analyze(packet)
        precondition(result.gentle.name == "fixture")
        print("PASS CLI with sandbox, local stub, decoded reply")
      } catch {
        print(error)
        exit(1)
      }
    #else
      fatalError("mock only")
    #endif
  }
}
