import Foundation

@main struct ModelReplyTests {
  static func main() throws {
    let good = Pair.demonstration
    func json(_ p: Pair) throws -> String {
      String(decoding: try JSONEncoder().encode(p), as: UTF8.self)
    }
    let standard = try json(good)
    let pair = try Packet.decode("Here\n" + standard + "\nEnd")
    precondition(pair.gentle == good.gentle && pair.bold == good.bold)
    var wrong = good
    wrong.bold.edits.ev = -10
    let bad = try json(wrong)
    precondition((try? Packet.decode(bad)) == nil)
    let r = try ModelReply(bad)
    precondition(r.issues.map(\.id) == ["bold_ev"])
    precondition(!r.repairPrompt.contains("data:image/"))
    precondition((try? r.resolved(with: "{\"bold_ev\":-3}")) == nil)
    precondition((try? r.resolved(with: "{\"bold_ev\":true}")) == nil)
    precondition((try? r.resolved(with: "{\"bold_ev\":null}")) == nil)
    let fixed = try r.resolved(with: "{\"bold_ev\":-0.33,\"gentle_ev\":2,\"bold_contrast\":-77}")
    var expected = good.bold
    expected.edits.ev = -0.33
    precondition(fixed.gentle == good.gentle && fixed.bold == expected && fixed.notes == good.notes)
    let quoted = try Packet.decode(standard.replacingOccurrences(of: "0.12", with: "\"+0.12 EV\""))
    precondition(quoted.gentle == good.gentle)
    var missing = try ModelReply.object(standard)
    var gentle = missing["gentle"] as! [String: Any]
    var edits = gentle["edits"] as! [String: Any]
    edits.removeValue(forKey: "shadows")
    edits["highSat"] = 51
    edits["lowSat"] = false
    gentle["edits"] = edits
    missing["gentle"] = gentle
    let partial = try ModelReply(
      String(decoding: JSONSerialization.data(withJSONObject: missing), as: UTF8.self))
    precondition(
      partial.issues.count == 3 && (try? partial.resolved(with: "{\"gentle_highSat\":9}")) == nil)
    let repaired = try partial.resolved(
      with: "{\"gentle_shadows\":16, \"gentle_highSat\":18,\"gentle_lowSat\":6}")
    precondition(repaired.gentle == good.gentle && repaired.bold == good.bold)
    precondition((try? ModelReply("{\"gentle\":")) == nil)
    precondition((try? ModelReply("{}")) == nil)
    precondition((try? ModelReply(String(repeating: "{", count: 34500))) == nil)
    precondition(Edits.keys.count == Edits.ranges.count && Edits.ranges.count == Edits.labels.count)
    for (i, span) in Edits.ranges.enumerated() {
      let schema = ModelReply.fieldSchema(i)
      precondition(
        schema["minimum"] as? Int == Int(span.lowerBound)
          && schema["maximum"] as? Int == Int(span.upperBound))
    }
    print(
      "PASS both plans, bounds, booleans, missing fields, typed numeric strings, truncated data, targeted repair and no overwrite"
    )
  }
}
