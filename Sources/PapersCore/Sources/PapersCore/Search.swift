/* as Zotero's "All Fields & Tags" and "Everything"; the files' text is Spotlight's, so Papers keeps no index of its own */
import Foundation

public enum Search {
  /* as Spotlight, Mail and the Finder, with Zotero's and Obsidian's quotation marks */
  public static func words(_ query: String) -> [String] {
    var out: [String] = [], quoted = false, cur = ""
    for ch in fold(query) {
      if ch == "\"" || ch == "\u{201C}" || ch == "\u{201D}" {
        let t = cur.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if quoted, !t.isEmpty { out.append(t) } else if !quoted { out += cur.split(whereSeparator: \.isWhitespace).map(String.init) }
        cur = ""; quoted.toggle(); continue
      }
      cur.append(ch)
    }
    return out + cur.split(whereSeparator: \.isWhitespace).map(String.init)
  }
  public static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil) }

  public static func matches(_ p: Paper, _ query: String, also: [String] = [], inText: [String: Set<String>] = [:]) -> Bool {
    matches(p, words(query), also: also, inText: inText)
  }
  public static func matches(_ p: Paper, _ ws: [String], also: [String] = [], inText: [String: Set<String>] = [:]) -> Bool {
    if ws.isEmpty { return true }
    let own = ownText(p, also)
    return ws.allSatisfy { w in has(own, w) || inText[w]?.contains(p.key) == true }
  }
  /* the words a paper matched in its files' text and not in its own record: what to look for inside it once opened */
  public static func inTextOnly(_ p: Paper, _ ws: [String], also: [String] = [], inText: [String: Set<String>]) -> [String] {
    let own = ownText(p, also)
    return ws.filter { !has(own, $0) && inText[$0]?.contains(p.key) == true }
  }
  /// Each paper's text made and kept ahead of a search, as a search would make it (`also` as it passes): the first
  /// search after a launch made every paper's, 1.3 s at 20,000 papers before any answer, against 60 to 75 ms after.
  /// Made off the main thread.
  public static func prepare(_ papers: [Paper], also: (Paper) -> [String]) {
    for p in papers { _ = ownText(p, also(p)) }
  }
  private static func ownText(_ p: Paper, _ also: [String]) -> String {
    if let k = lock.withLock({ kept[p.key] }), k.entry == p.entry, k.also == also { return k.text }
    var t = fold(([p.title, p.key, p.venue, p.year, BibTeX.plain(p.entry["abstract"] ?? "")] + p.authors + p.tags + also).joined(separator: " "))
    t.makeContiguousUTF8()
    lock.withLock { kept[p.key] = (p.entry, also, t) }
    return t
  }
  nonisolated(unsafe) private static var kept: [String: (entry: BibEntry, also: [String], text: String)] = [:]
  private static let lock = NSLock()
  /* bytes searched: String.contains read 30 MB of abstracts at a crawl */
  public static func has(_ text: String, _ word: String) -> Bool {
    guard !word.isEmpty else { return true }
    let anywhere = word.unicodeScalars.first.map(unspaced) ?? false
    if let found = text.utf8.withContiguousStorageIfAvailable({ h in
      word.utf8.withContiguousStorageIfAvailable { w -> Bool in
        guard let hb = h.baseAddress, let wb = w.baseAddress, h.count >= w.count else { return false }
        var from = 0
        while from <= h.count - w.count, let p = memmem(hb + from, h.count - from, wb, w.count) {
          let at = hb.distance(to: p.assumingMemoryBound(to: UInt8.self))
          if anywhere || startsWord(h, at) { return true }
          from = at + 1
        }
        return false
      }
    }), let found { return found }
    return text.contains(word)
  }
  private static func startsWord(_ h: UnsafeBufferPointer<UInt8>, _ at: Int) -> Bool {
    guard at > 0 else { return true }
    let b = h[at - 1]
    if b < 0x80 { return !((b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)) }
    var i = at - 1
    while i > 0, h[i] & 0xC0 == 0x80 { i -= 1 }
    guard let s = String(bytes: Array(h[i..<at]), encoding: .utf8)?.unicodeScalars.first else { return true }
    return !CharacterSet.alphanumerics.contains(s) || unspaced(s)
  }
  /* Han, kana, Hangul */
  static func unspaced(_ s: Unicode.Scalar) -> Bool {
    let v = s.value
    return (0x3040...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0xAC00...0xD7AF).contains(v) || (0xFF66...0xFF9D).contains(v)
  }
}
