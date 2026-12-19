/* a reply's citations, [“words”](page:2), [“words”](<key>:1) or [Figure 1](page:2), found in the PDF. Claude Code's
   reader and PDFKit differ in ligatures (fi), line-end hyphens and spaces ("maximal" is "max-\nimal" on the page), so
   both sides are kept to their letters and digits, folded, each letter knowing where it was in the page's text, so a
   match is the page's own selection */
import Foundation
import PDFKit
import CommonPDF

/* words without their quote marks; paper nil, the PDF in front; page from 1 */
package struct ChatCite: Hashable {
  package let words: String
  package let quoted: Bool
  package let paper: String?
  package let page: Int
  /// a range's last page, [pp. 9–10](page:9-10)
  var to: Int? = nil
  /// a link to a page or pages, not to words on it: its text only a page reference ("p. 9", "pp. 9–10")
  package var wholePage: Bool { !quoted && words.range(of: #"^(p|pp|pages?)\.?\s*\d+(\s*[-–—]\s*\d+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil }

  private static let marks: Set<Character> = ["\"", "“", "”", "'", "‘", "’", "«", "»"]
  private static let web: Set<String> = ["http", "https", "mailto", "file", "ftp"]

  package static func from(_ url: URL, text: String) -> ChatCite? {
    let s = url.absoluteString
    guard let colon = s.firstIndex(of: ":") else { return nil }
    let scheme = String(s[..<colon]), rest = s[s.index(after: colon)...]
    let pages = rest.split(whereSeparator: { "-–—".contains($0) }).map { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard !web.contains(scheme.lowercased()), !scheme.contains("/"), pages.count == 1 || pages.count == 2, let n = pages[0], n >= 1 else { return nil }
    let to = pages.count == 2 ? pages[1].flatMap { $0 > n ? $0 : nil } : nil
    var w = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let quoted = w.first.map { marks.contains($0) } ?? false
    while let f = w.first, marks.contains(f) { w.removeFirst() }
    while let l = w.last, marks.contains(l) || l == "," || l == "." { w.removeLast() }
    guard !w.isEmpty else { return nil }
    return ChatCite(words: w, quoted: quoted, paper: scheme.lowercased() == "page" ? nil : scheme, page: n, to: to)
  }
  package init(words: String, quoted: Bool, paper: String?, page: Int, to: Int? = nil) {
    self.words = words
    self.quoted = quoted
    self.paper = paper
    self.page = page
    self.to = to
  }
}

package struct ChatCites {
  /// nil while not known (CiteChecks)
  var found: (ChatCite) -> Bool?
  package var open: (ChatCite) -> Void
  /// a link to a file on this Mac (ChatFiles): true when the app opened it, else it opens in its own app
  var file: ((URL) -> Bool)?
  package init(found: @escaping (ChatCite) -> Bool?, open: @escaping (ChatCite) -> Void, file: ((URL) -> Bool)? = nil) {
    self.found = found
    self.open = open
    self.file = file
  }
}

/* a reply's references to files on this Mac, as Codex writes them by its own instructions: a path in inline code, a
   link to a path with:line or #Lline after it, and:codex-file-citation{path="…"} on a line of its own */
package enum ChatFiles {
  private static let directive = try! NSRegularExpression(pattern: #":codex-file-citation\{([^}\n]*)\}"#)
  private static let pathField = try! NSRegularExpression(pattern: #"path="([^"]+)""#)

  /// the directives made links named by their file
  package static func directives(_ text: String) -> String {
    guard text.contains(":codex-file-citation{") else { return text }
    let s = text as NSString
    var out = text
    for m in directive.matches(in: text, range: NSRange(location: 0, length: s.length)).reversed() {
      let fields = s.substring(with: m.range(at: 1)) as NSString
      guard let p = pathField.firstMatch(in: fields as String, range: NSRange(location: 0, length: fields.length)),
            let u = file(fields.substring(with: p.range(at: 1))) else { continue }
      let link = "[\(name(u))](\(u.absoluteString))"
      out = (out as NSString).replacingCharacters(in: m.range, with: link)
    }
    return out
  }

  /// a link's address as a file: file:, or an absolute or home path, its line dropped
  package static func file(_ url: URL) -> URL? {
    if url.isFileURL { return url }
    guard url.scheme == nil, let s = url.absoluteString.removingPercentEncoding else { return nil }
    return file(s)
  }

  /// a path written out, as a link's address or the whole of inline code
  package static func file(_ written: String) -> URL? {
    var s = written.trimmingCharacters(in: .whitespaces)
    guard s.hasPrefix("/") || s.hasPrefix("~/"), !s.contains("\n"), !s.hasPrefix("//") else { return nil }
    if let r = s.range(of: #"(:\d+(:\d+)?|#L\d+(C\d+)?)$"#, options: .regularExpression) { s.removeSubrange(r) }
    guard let last = s.split(separator: "/").last, last.contains(".") || s.hasSuffix("/") else { return nil }
    return URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
  }

  static func name(_ u: URL) -> String { u.lastPathComponent }
}

/* quotes checked against their PDF off the main thread, each PDF opened once for its quotes and apart from one shown:
   checked on the main thread, a long conversation's first showing held it 2.8 s */
@MainActor package final class CiteChecks: ObservableObject {
  package static let shared = CiteChecks()
  /// changes as results come, gathered for 0.1 s so a conversation's quotes redraw it a few times, not once each
  @Published private(set) var told = 0
  private var known: [String: [ChatCite: Bool]] = [:]
  private var asked: [String: Set<ChatCite>] = [:]
  private var telling = false
  private nonisolated let queue = DispatchQueue(label: "capsule.quotes", qos: .userInitiated)

  package func found(_ c: ChatCite, in pdf: URL) -> Bool? {
    let path = pdf.path
    if let k = known[path]?[c] { return k }
    guard asked[path, default: []].insert(c).inserted else { return nil }
    queue.async {
      let ok = Self.check(c, path)
      DispatchQueue.main.async { MainActor.assumeIsolated { self.result(c, path, ok) } }
    }
    return nil
  }
  private func result(_ c: ChatCite, _ path: String, _ ok: Bool) {
    known[path, default: [:]][c] = ok
    asked[path]?.remove(c)
    guard !telling else { return }
    telling = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { self.telling = false; self.told += 1 } }
  }

  /* the queue's alone: the PDF last opened, so a conversation's quotes open it once */
  private nonisolated(unsafe) static var opened: (path: String, doc: PDFDocument)?
  private nonisolated static func check(_ c: ChatCite, _ path: String) -> Bool {
    let doc = opened?.path == path ? opened?.doc : SpaceWidths.document(at: URL(fileURLWithPath: path))
    if let doc { opened = (path, doc) }
    return doc.map { !Quotes.find(c, in: $0).isEmpty } ?? false
  }
}

package enum Quotes {
  final class Folded {
    let text: [Character]
    let at: [NSRange]
    let source: NSString
    init(_ s: String) {
      let ns = s as NSString
      var text: [Character] = [], at: [NSRange] = []
      ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byComposedCharacterSequences) { sub, r, _, _ in
        guard let sub else { return }
        for c in Quotes.fold(sub) { text.append(c); at.append(r) }
      }
      self.text = text; self.at = at; self.source = ns
    }
  }

  static func fold(_ s: String) -> [Character] {
    s.precomposedStringWithCompatibilityMapping
      .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .filter { $0.isLetter || $0.isNumber }
  }

  /* read on the main thread by a reader and off it by CiteChecks */
  private nonisolated(unsafe) static let cache = NSMapTable<PDFPage, Folded>.weakToStrongObjects()
  private static let lock = NSLock()
  static func folded(_ page: PDFPage) -> Folded {
    if let f = lock.withLock({ cache.object(forKey: page) }) { return f }
    let f = Folded(page.string ?? "")
    lock.withLock { cache.setObject(f, forKey: page) }
    return f
  }

  /* a label (Figure 1) at a line's start first: there is its caption, not a mention */
  static func find(_ words: String, on page: PDFPage, label: Bool = false) -> [PDFSelection] {
    places(words, on: page, label: label).compactMap { page.selection(for: $0.range) }
  }

  /* from and to: in the folded letters */
  package struct Place { package let range: NSRange; package let from: Int; package let to: Int }
  static func places(_ words: String, on page: PDFPage, label: Bool = false) -> [Place] {
    let q = fold(words)
    guard q.count >= 3 else { return [] }
    let f = folded(page)
    guard f.text.count >= q.count else { return [] }
    var out: [(place: Place, start: Bool)] = []
    var i = 0
    let first = q[0], last = f.text.count - q.count
    while i <= last {
      if f.text[i] == first, Array(f.text[i..<(i + q.count)]) == q {
        let a = f.at[i], b = f.at[i + q.count - 1]
        let before = a.location == 0 ? "\n" : f.source.substring(with: NSRange(location: a.location - 1, length: 1))
        out.append((Place(range: NSRange(location: a.location, length: NSMaxRange(b) - a.location), from: i, to: i + q.count), before == "\n" || before == "\r"))
        i += q.count
      } else { i += 1 }
    }
    if label { out.sort { $0.start && !$1.start } }
    return out.map(\.place)
  }

  package static func around(_ p: Place, on page: PDFPage, _ n: Int = 50) -> (before: String, after: String) {
    let f = folded(page), ns = f.source
    let start = max(0, p.range.location - n), end = min(ns.length, NSMaxRange(p.range) + n)
    func line(_ s: String) -> String { s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
    return (line(ns.substring(with: NSRange(location: start, length: p.range.location - start))),
            line(ns.substring(with: NSRange(location: NSMaxRange(p.range), length: end - NSMaxRange(p.range)))))
  }

  /* pages from 1 */
  package static func places(_ words: String, in doc: PDFDocument, page: Int? = nil, before: String? = nil, after: String? = nil) -> [(page: Int, place: Place)] {
    let b = before.map(fold) ?? [], a = after.map(fold) ?? []
    var out: [(page: Int, place: Place)] = []
    for i in page.map({ [$0 - 1] }) ?? Array(0..<doc.pageCount) {
      guard let p = doc.page(at: i) else { continue }
      let f = folded(p)
      for pl in places(words, on: p) {
        if !b.isEmpty, pl.from < b.count || Array(f.text[(pl.from - b.count)..<pl.from]) != b { continue }
        if !a.isEmpty, pl.to + a.count > f.text.count || Array(f.text[pl.to..<(pl.to + a.count)]) != a { continue }
        out.append((i + 1, pl))
      }
    }
    return out
  }

  /* the pages beside its own next: a page number off by one or two is the commonest slip */
  package static func find(_ cite: ChatCite, in doc: PDFDocument) -> [PDFSelection] {
    let n = doc.pageCount
    guard n > 0 else { return [] }
    let at = min(max(cite.page - 1, 0), n - 1)
    var order = [at]
    for d in 1...2 { order += [at - d, at + d].filter { $0 >= 0 && $0 < n } }
    order += (0..<n).filter { !order.contains($0) }
    /* the printed number on every page first: the words ("Sec. 4") may be a mention before the heading itself */
    if !cite.quoted, let printed = numbered(cite.words) {
      for i in order { if let p = doc.page(at: i), let s = printed(p) { return [s] } }
    }
    for i in order {
      guard let p = doc.page(at: i) else { continue }
      let found = find(cite.words, on: p, label: !cite.quoted)
      if !found.isEmpty { return found }
    }
    return []
  }

  /* an equation and a section do not print the words of their label: an equation its number in brackets at the line's
     end, "(3)", and a section its number at a heading's start, "3 Method" */
  private static func numbered(_ label: String) -> ((PDFPage) -> PDFSelection?)? {
    func number(_ pattern: String) -> String? {
      guard let r = label.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
      return String(label[r]).components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).joined().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
    let printed: String
    if let n = number(#"^(eq(uation)?s?|eqn)\.?\s*\(?\d+(\.\d+)?\)?$"#), !n.isEmpty {
      printed = #"\("# + NSRegularExpression.escapedPattern(for: n) + #"\)[ \t]*(\n|$)"#
    } else if let n = number(#"^(section|sec\.?|§)\s*\d+(\.\d+)*$"#), !n.isEmpty {
      printed = #"(?m)^[ \t]*"# + NSRegularExpression.escapedPattern(for: n) + #"\.?[ \t]+\p{Lu}[^\n]*"#
    } else { return nil }
    guard let re = try? NSRegularExpression(pattern: printed) else { return nil }
    return { page in
      guard let text = page.string else { return nil }
      guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
      let trimmed = (text as NSString).substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines)
      let at = (text as NSString).range(of: trimmed, range: m.range)
      return page.selection(for: at.location == NSNotFound ? m.range : at)
    }
  }
}
