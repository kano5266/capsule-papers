/* Foundation alone, for the iPad's and the iPhone's apps too */
import Foundation

public nonisolated enum TagName {
  /* a comma separates the tags in a .bib; a tag kept in a YAML head keeps its comma (`commas`: TagHead quotes it) */
  public static func clean(_ name: String, commas: Bool = false) -> String {
    (commas ? name : name.replacingOccurrences(of: ",", with: " ")).split(separator: "/")
      .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "/")
  }
  public static func paths(_ tag: String) -> [String] {
    let parts = tag.split(separator: "/").map(String.init)
    return parts.indices.map { parts[0...$0].joined(separator: "/") }
  }
  public static func within(_ t: String, _ tag: String) -> Bool { t == tag || t.hasPrefix(tag + "/") }
  /* nil: not within the one renamed */
  public static func moved(_ t: String, from old: String, to new: String) -> String? {
    t == old ? new : within(t, old) ? new + t.dropFirst(old.count) : nil
  }
  /* as the Finder sorts names */
  public static func order(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
  /* `all`: every tag, its parents with it */
  public static func pinnedRows(_ pinned: [String], in all: [String]) -> [(tag: String, inside: [String])] {
    let top = pinned.filter { t in !pinned.contains { $0 != t && within(t, $0) } }.sorted(by: order)
    return top.map { p in (p, Set(all).filter { $0.hasPrefix(p + "/") && !$0.dropFirst(p.count + 1).contains("/") }.sorted(by: order)) }
  }
  /* for ↑ and ↓ */
  public static func shownRows(_ rows: [(tag: String, inside: [String])], folded: Set<String>) -> [String] {
    rows.flatMap { [$0.tag] + (folded.contains($0.tag) ? [] : $0.inside) }
  }
  public static func pinnedAway(_ t: String, _ pinned: [String]) -> Bool { pinned.contains { within(t, $0) } }
  public static func chip(_ t: String, open: String?, rows: Set<String>, away: (String) -> Bool) -> Bool {
    if let o = open, t != o, within(t, o), !rows.contains(t) { return true }
    return !away(t)
  }
  /* "none" is a colour taken off, so a nested tag stays uncoloured under a coloured parent */
  public static func color(of tag: String, _ kept: (String) -> String?) -> String? {
    var t = tag
    while true {
      if let c = kept(t) { return c == "none" ? nil : c }
      guard let slash = t.lastIndex(of: "/") else { return nil }
      t = String(t[..<slash])
    }
  }
}
