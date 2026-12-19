/* The notes that cite a library's papers: the Markdown of the working directory's notes/ and notes/days/, the folder
   beside papers/. A citation is Pandoc's, as the language reads it: [@a], [@a; @b], each key with a locator after a
   comma */
import Foundation

public struct NoteCite: Codable, Equatable, Sendable {
  public let key: String
  /// The sentence the citation is in, as written, its citations among it.
  public let sentence: String
}

public struct CitingNote: Codable, Equatable, Sendable {
  /// Its path inside notes/: "name.md" or "days/name.md".
  public let file: String
  public let title: String
  public let date: Date
  public let cites: [NoteCite]
}

public enum NoteCites {
  public static func folder(beside library: URL) -> URL { library.deletingLastPathComponent().appendingPathComponent("notes") }
  /// The folders a notebook keeps its notes in, as Notes reads them, relative to notes/.
  public static let places = ["", "days"]

  /* language.js's pattern, \w as JavaScript reads it */
  public static let cite = try! NSRegularExpression(pattern: #"\[(@[A-Za-z0-9_.-]+(?:,[^;@\[\]\n]+)?(?:\s*;\s*@[A-Za-z0-9_.-]+(?:,[^;@\[\]\n]+)?)*)\]"#)
  private static let key = try! NSRegularExpression(pattern: #"@([A-Za-z0-9_.-]+)"#)

  /// The citations of a note and its title: its first heading, else its first line of words (`words`), else `name`. A
  /// YAML head and fenced listings are left out.
  public static func read(_ text: String, name: String, words: Bool = true) -> (title: String, cites: [NoteCite]) {
    var title: String?, firstWords: String?, cites: [NoteCite] = []
    var first = true, yaml = false, fence = false
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if first { first = false; if line == "---" { yaml = true; continue } }
      if yaml { if line == "---" || line == "..." { yaml = false }; continue }
      if line.hasPrefix("```") || line.hasPrefix("~~~") { fence.toggle(); continue }
      if fence || line.isEmpty { continue }
      if title == nil, line.hasPrefix("# ") { title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces); continue }
      if firstWords == nil, words { firstWords = line }
      guard line.contains("[@") else { continue }
      cites += citesIn(line)
    }
    return ((title?.isEmpty == false ? title : nil) ?? firstWords.map { String($0.prefix(80)) } ?? name, cites)
  }

  /* each key once a line, with the sentence its first citation is in */
  private static func citesIn(_ line: String) -> [NoteCite] {
    let ns = line as NSString
    var out: [NoteCite] = [], seen: Set<String> = []
    for m in cite.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
      let sentence = self.sentence(around: m.range, in: ns)
      for k in key.matches(in: line, range: m.range(at: 1)) {
        let k = ns.substring(with: k.range(at: 1))
        if seen.insert(k).inserted { out.append(NoteCite(key: k, sentence: sentence)) }
      }
    }
    return out
  }

  /* from the end of the sentence before to the end of its own: a full stop, a question or an exclamation mark followed
     by a space, or a CJK full stop; the line's start and end else. Inside a citation no stop counts ("p. 4") */
  private static func sentence(around r: NSRange, in s: NSString) -> String {
    let cites = cite.matches(in: s as String, range: NSRange(location: 0, length: s.length)).map(\.range)
    func inCite(_ i: Int) -> Bool { cites.contains { NSLocationInRange(i, $0) } }
    func stop(_ i: Int) -> Bool {
      guard i >= 0, i < s.length, !inCite(i) else { return false }
      let c = s.character(at: i)
      if c == 0x3002 || c == 0xFF0E || c == 0xFF01 || c == 0xFF1F { return true }   /* 。．！？ */
      return (c == 0x2E || c == 0x3F || c == 0x21) && (i + 1 == s.length || s.character(at: i + 1) == 0x20)
    }
    var from = r.location
    while from > 0, !stop(from - 1) { from -= 1 }
    var to = NSMaxRange(r)
    while to < s.length, !stop(to) { to += 1 }
    if to < s.length { to += 1 }
    var out = s.substring(with: NSRange(location: from, length: to - from)).trimmingCharacters(in: .whitespaces)
    if from == 0 { out = out.replacingOccurrences(of: #"^(#{1,6}|>|[-*+](\s+\[[ xX]\])?|\d+[.)])\s+"#, with: "", options: .regularExpression) }
    return out
  }
}

/// What the notes beside a library cite: kept between launches by each note's date, so a launch reads only the notes
/// changed since, and a note changed is read again alone.
public struct CitedIn: Codable, Equatable, Sendable {
  public private(set) var notes: [String: CitingNote] = [:]
  private var byKey: [String: Set<String>] = [:]

  public init() {}

  enum CodingKeys: String, CodingKey { case notes }
  public init(from decoder: Decoder) throws {
    notes = try decoder.container(keyedBy: CodingKeys.self).decode([String: CitingNote].self, forKey: .notes)
    for (f, n) in notes { for c in n.cites { byKey[c.key, default: []].insert(f) } }
  }

  /// The notes citing `key`, the latest first, each with the sentence of its first citation of it.
  public func citing(_ key: String) -> [(note: CitingNote, sentence: String)] {
    (byKey[key] ?? []).compactMap { f in notes[f].flatMap { n in n.cites.first { $0.key == key }.map { (n, $0.sentence) } } }
      .sorted { $0.note.date != $1.note.date ? $0.note.date > $1.note.date : $0.note.file < $1.note.file }
  }

  /// The notes in `folder` now, by their dates: a note kept at its date is kept, the others read again, the gone let
  /// go. Returns the files read.
  @discardableResult public mutating func reconcile(_ folder: URL) -> [String] {
    var now: [String: Date] = [:]
    for place in NoteCites.places {
      let dir = place.isEmpty ? folder : folder.appendingPathComponent(place)
      guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { continue }
      for u in items where u.pathExtension == "md" {
        now[place.isEmpty ? u.lastPathComponent : place + "/" + u.lastPathComponent] = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
      }
    }
    let changed = now.filter { notes[$0.key]?.date != $0.value }.map(\.key)
    for f in notes.keys where now[f] == nil { drop(f) }
    reread(changed, in: folder)
    return changed
  }

  /// Each file read again, or let go when it is gone: "name.md" or "days/name.md".
  public mutating func reread(_ files: [String], in folder: URL) {
    for f in files { put(f, Self.read(f, in: folder)) }
  }

  /// A note as it is on disk, nil when it is gone or no note of the notebook's; read anywhere, put in by `put`.
  public static func read(_ f: String, in folder: URL) -> CitingNote? {
    let u = folder.appendingPathComponent(f)
    guard f.hasSuffix(".md"), NoteCites.places.contains((f as NSString).deletingLastPathComponent),
          let text = try? String(contentsOf: u, encoding: .utf8) else { return nil }
    let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    let (title, cites) = NoteCites.read(text, name: (u.lastPathComponent as NSString).deletingPathExtension, words: !f.hasPrefix("days/"))   /* a day is named by its date */
    return CitingNote(file: f, title: title, date: date, cites: cites)
  }

  /// A note put in its place, or let go (nil).
  public mutating func put(_ f: String, _ note: CitingNote?) {
    drop(f)
    guard let note else { return }
    notes[f] = note
    for c in note.cites { byKey[c.key, default: []].insert(f) }
  }

  private mutating func drop(_ f: String) {
    guard let old = notes.removeValue(forKey: f) else { return }
    for c in old.cites { byKey[c.key]?.remove(f); if byKey[c.key]?.isEmpty == true { byKey[c.key] = nil } }
  }
}

extension BibEntry {
  /// Pandoc's author-date label, "König et al. 2025"; the names are the editors' for a book edited.
  public var citationLabel: String {
    let last = names.map(BibTeX.lastName)
    let who = last.count >= 3 ? "\(last[0]) et al." : last.count == 2 ? "\(last[0]) and \(last[1])" : last.first ?? key
    let year = self["year"].map(BibTeX.plain) ?? self["date"].map { String(BibTeX.plain($0).prefix(4)) }
    return year.map { "\(who) \($0)" } ?? who
  }
}
