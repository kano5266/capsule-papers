/* tags in a Markdown file's YAML head, the rest of the text left untouched; Foundation alone */
import Foundation

public nonisolated enum TagHead {
  /* `tags: [a, b/c]`, `tags: a, b`, or a list under `tags:` */
  public static func tags(_ text: String) -> [String] {
    var out: [String] = [], inList = false, first = true, yaml = false
    eachLine(text) { line in
      let t = line.trimmingCharacters(in: .whitespaces)
      if first { first = false; yaml = t == "---"; return yaml }
      if t == "---" || t == "..." { return false }
      if inList {
        if t.hasPrefix("- ") { out.append(clean(String(t.dropFirst(2)))); return true }
        if t.isEmpty { return true }
        inList = false
      }
      guard t.lowercased().hasPrefix("tags:") else { return true }
      var v = t.dropFirst(5).trimmingCharacters(in: .whitespaces)
      if v.isEmpty { inList = true; return true }
      if v.hasPrefix("[") && v.hasSuffix("]") { v = String(v.dropFirst().dropLast()) }
      out += v.split(separator: ",").map { clean(String($0)) }
      return true
    }
    guard yaml else { return [] }
    var seen = Set<String>()
    return out.filter { !$0.isEmpty && seen.insert($0).inserted }
  }
  private static func clean(_ s: String) -> String {
    var t = s.trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("#") { t.removeFirst() }
    if (t.hasPrefix("\"") && t.hasSuffix("\"") || t.hasPrefix("'") && t.hasSuffix("'")) && t.count >= 2 { t = String(t.dropFirst().dropLast()) }
    return t.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "/")
  }

  public static func adding(_ tag: String, to text: String) -> String {
    let have = tags(text)
    guard !have.contains(tag) else { return text }
    return withTags(have + [tag], text)
  }
  /* every tag nested in it too */
  public static func removing(_ tag: String, from text: String) -> String {
    let have = tags(text), kept = have.filter { !TagName.within($0, tag) }
    return kept == have ? text : withTags(kept, text)
  }
  /* every tag nested in it too; a tag the file already had kept once */
  public static func renaming(_ old: String, to new: String, in text: String) -> String {
    let have = tags(text)
    guard have.contains(where: { TagName.within($0, old) }) else { return text }
    var seen = Set<String>()
    let moved = have.map { TagName.moved($0, from: old, to: new) ?? $0 }.filter { seen.insert($0).inserted }
    return withTags(moved, text)
  }
  /* a head left with nothing in it is taken away; a file with no head is given one */
  static func withTags(_ tags: [String], _ text: String) -> String {
    let line = tags.isEmpty ? nil : "tags: [\(tags.map { $0.contains(",") || $0.contains("]") ? "\"\($0)\"" : $0 }.joined(separator: ", "))]"
    var lines = text.components(separatedBy: "\n")
    if lines.first?.trimmingCharacters(in: .whitespaces) == "---", let end = lines.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }) {
      var i = 1, at: Int? = nil, stop = end
      while i < stop {
        let t = lines[i].trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("tags:") {
          at = i; lines.remove(at: i); stop -= 1
          while i < stop, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("- ") { lines.remove(at: i); stop -= 1 }
          continue
        }
        i += 1
      }
      if let line { lines.insert(line, at: at ?? stop) }
      else if stop == 1 { lines.removeFirst(2) }
      return lines.joined(separator: "\n")
    }
    guard let line else { return text }
    return "---\n\(line)\n---\n" + text
  }

  /* until `body` returns false */
  private static func eachLine(_ text: String, _ body: (Substring) -> Bool) {
    let u = text.utf8
    var start = u.startIndex
    while true {
      let end = u[start...].firstIndex(of: 10) ?? u.endIndex
      if !body(text[start..<end]) || end == u.endIndex { return }
      start = u.index(after: end)
    }
  }
}
