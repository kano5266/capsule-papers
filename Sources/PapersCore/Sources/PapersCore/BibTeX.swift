/* reads what DBLP, arXiv, publishers and Zotero write: braced or quoted values, nested braces, @string macros and #
   joins. A value is kept as BibTeX source, its braces and escapes as written; `plain` makes it text to show */
import Foundation

public struct BibField: Equatable, Sendable {
  public var name: String    /* lowercased */
  public var value: String   /* BibTeX source, without the outer braces */
  public init(name: String, value: String) { self.name = name; self.value = value }
}

public struct BibEntry: Equatable, Sendable {
  public var type: String    /* lowercased: article, inproceedings, misc, … */
  public var key: String
  public var fields: [BibField]
  public init(type: String, key: String, fields: [BibField]) { self.type = type; self.key = key; self.fields = fields }

  /* an edited book has editors and no authors */
  public var names: [String] { BibTeX.names(self["author"] ?? self["editor"] ?? "") }

  public subscript(_ name: String) -> String? {
    get { fields.first { $0.name == name }?.value }
    set {
      if let i = fields.firstIndex(where: { $0.name == name }) {
        if let v = newValue, !v.isEmpty { fields[i].value = v } else { fields.remove(at: i) }
      } else if let v = newValue, !v.isEmpty { fields.append(BibField(name: name, value: v)) }
    }
  }

  public var text: String {
    let width = fields.map(\.name.count).max() ?? 0
    let lines = fields.map { "  " + $0.name.padding(toLength: width, withPad: " ", startingAt: 0) + " = {" + $0.value + "}" }
    return "@\(type){\(key),\n" + lines.joined(separator: ",\n") + "\n}\n"
  }
}

public enum BibTeX {
  public static func parse(_ text: String) -> [BibEntry] { spans(Array(text.unicodeScalars)).compactMap(\.entry) }

  /// Text that may hold BibTeX among other lines (ids, titles), as its entries and what lies outside them, in order. An
  /// entry's text carries the @string definitions before it, which its fields may use.
  public enum Piece: Equatable { case entry(String), outside(String) }
  public static func pieces(_ text: String) -> [Piece] {
    let c = Array(text.unicodeScalars)
    func t(_ r: Range<Int>) -> String { var s = ""; s.unicodeScalars.append(contentsOf: c[r]); return s }
    var out: [Piece] = [], strings = "", at = 0
    for span in spans(c) {
      if span.from > at { out.append(.outside(t(at..<span.from))) }
      at = span.to
      if span.entry != nil { out.append(.entry(strings + t(span.from..<span.to))) }
      else if span.string { strings += t(span.from..<span.to) + "\n" }
    }
    if at < c.count { out.append(.outside(t(at..<c.count))) }
    return out
  }

  private struct Span { let from: Int, to: Int; var entry: BibEntry? = nil; var string = false }
  private static func spans(_ c: [Unicode.Scalar]) -> [Span] {
    var s = Scanner(c)
    var macros: [String: String] = ["jan": "January", "feb": "February", "mar": "March", "apr": "April", "may": "May", "jun": "June",
                                    "jul": "July", "aug": "August", "sep": "September", "oct": "October", "nov": "November", "dec": "December"]
    var out: [Span] = []
    while s.skip(to: "@") {
      let from = s.i
      s.next()
      let type = s.word().lowercased()
      s.space()
      guard let open = s.peek, open == "{" || open == "(" else { continue }
      s.next()
      let close: Unicode.Scalar = open == "{" ? "}" : ")"
      switch type {
      case "comment", "preamble":
        s.balanced(close)
        out.append(Span(from: from, to: s.i))
      case "string":
        s.space(); let name = s.word().lowercased(); s.space()
        if s.peek == "=" { s.next(); macros[name] = s.value(macros) }
        s.balanced(close)
        out.append(Span(from: from, to: s.i, string: true))
      default:
        s.space()
        let key = s.until([",", close]).trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: [BibField] = []
        while true {
          s.space()
          if s.peek == "," { s.next(); continue }
          guard let c = s.peek, c != close else { s.next(); break }
          let name = s.word().lowercased()
          s.space()
          guard !name.isEmpty, s.peek == "=" else { s.balanced(close); break }
          s.next()
          fields.append(BibField(name: name, value: s.value(macros)))
        }
        if !type.isEmpty, !key.isEmpty { out.append(Span(from: from, to: s.i, entry: BibEntry(type: type, key: key, fields: fields))) }
      }
    }
    return out
  }

  /* a letter command runs to its last letter, as in TeX: \c is the cedilla only where no letter follows, so \cdot and
     \lambda stay; the dotless \i and \j (DBLP's Mart{\'{\i}}n) take their accent as i and j */
  public static func plain(_ value: String) -> String {
    if let done = plainDone.object(forKey: value as NSString) { return done as String }
    let t = unescaped(value)
    plainDone.setObject(t as NSString, forKey: value as NSString)
    return t
  }
  /* some thirty regular expressions a value, asked for every title and venue at every redraw: a list switch took a
     second at 1,000 papers. NSCache is safe from any thread and lets go under memory pressure */
  nonisolated(unsafe) private static let plainDone = NSCache<NSString, NSString>()
  private static func unescaped(_ value: String) -> String {
    var t = value
    /* escaped characters held aside while braces and ~ are read */
    let held: [(String, String)] = [("\\textbackslash{}", "\u{E000}"), ("\\^{}", "\u{E001}"), ("\\~{}", "\u{E002}"), ("\\{", "\u{E003}"), ("\\}", "\u{E004}")]
    for (a, b) in held { t = t.replacingOccurrences(of: a, with: b) }
    t = t.replacingOccurrences(of: "\\\\(?:textit|textbf|textsc|textrm|textsf|texttt|textsubscript|textsuperscript|emph|mbox)(?![A-Za-z])\\s*",
                               with: "", options: .regularExpression)
    let word = "(?![A-Za-z])(?: (?=[A-Za-z]))?"   /* a letter command's end, and the space after it that TeX swallows */
    for (cmd, ch) in [("i", "i"), ("j", "j")] {
      t = t.replacingOccurrences(of: "\\\\\(cmd)\(word)", with: ch, options: .regularExpression)
    }
    let accents: [(String, String, Bool)] = [("\\\"", "\u{308}", false), ("\\'", "\u{301}", false), ("\\`", "\u{300}", false), ("\\^", "\u{302}", false),
                                             ("\\~", "\u{303}", false), ("\\=", "\u{304}", false), ("\\.", "\u{307}", false),
                                             ("\\c", "\u{327}", true), ("\\v", "\u{30C}", true), ("\\u", "\u{306}", true), ("\\H", "\u{30B}", true)]
    for (cmd, mark, letter) in accents {   /* {\"o}, \"{o}, \"o; \c{c}, \c c, never \cdot */
      let esc = NSRegularExpression.escapedPattern(for: cmd) + (letter ? "(?![A-Za-z])" : "")
      t = t.replacingOccurrences(of: "\\{?\(esc)\\s*\\{?([A-Za-z])\\}?\\}?", with: "$1\(mark)", options: .regularExpression)
    }
    for (a, b) in [("\\&", "&"), ("\\%", "%"), ("\\#", "#"), ("\\_", "_"), ("\\$", "$"), ("---", "\u{2014}"), ("--", "\u{2013}"), ("~", "\u{a0}")] {
      t = t.replacingOccurrences(of: a, with: b)
    }
    for (cmd, ch) in [("ss", "ß"), ("o", "ø"), ("O", "Ø"), ("aa", "å"), ("AA", "Å"), ("l", "ł"), ("L", "Ł")] {
      t = t.replacingOccurrences(of: "\\\\\(cmd)\(word)", with: ch, options: .regularExpression)
    }
    t = t.replacingOccurrences(of: "[{}]", with: "", options: .regularExpression)
    for (ch, b) in [("\\", "\u{E000}"), ("^", "\u{E001}"), ("~", "\u{E002}"), ("{", "\u{E003}"), ("}", "\u{E004}")] { t = t.replacingOccurrences(of: b, with: ch) }
    return t.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces)
  }

  /* Crossref's records and a page's meta tags hold HTML, MathML or JATS markup; arXiv's text may be TeX already. In a
     title a word with a capital past its first letter (BERT, iPhone) is braced, as DBLP writes it, so a style that
     lowercases titles keeps it */
  public static func fromWeb(_ s: String, title: Bool = false) -> String {
    let commands = ["i": "textit", "em": "textit", "b": "textbf", "strong": "textbf", "sub": "textsubscript", "sup": "textsuperscript", "sc": "textsc"]
    let tex = s.range(of: "\\\\[A-Za-z]+", options: .regularExpression) != nil
    var out = "", open: [String] = [], rest = s[...]
    while let r = rest.range(of: "<[^>]*>", options: .regularExpression) {
      out += web(String(rest[..<r.lowerBound]), tex: tex)
      let tag = rest[r].dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
      let name = String(tag.drop { $0 == "/" }.prefix { $0.isLetter || $0 == ":" }).lowercased()
      if let cmd = commands[name] {
        if tag.hasPrefix("/") { if open.last == name { open.removeLast(); out += "}" } }
        else if !tag.hasSuffix("/") { open.append(name); out += "\\\(cmd){" }
      }
      rest = rest[r.upperBound...]
    }
    out += web(String(rest), tex: tex) + String(repeating: "}", count: open.count)
    out = out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    return title ? braceCapitals(out) : out
  }

  private static func web(_ t: String, tex: Bool) -> String {
    var d = "", rest = t[...]
    while let r = rest.range(of: "&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);", options: .regularExpression) {
      d += rest[..<r.lowerBound]
      let name = rest[r].dropFirst().dropLast()
      let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "ndash": "\u{2013}", "mdash": "\u{2014}"]
      if name.hasPrefix("#") {
        let hex = name.dropFirst().hasPrefix("x") || name.dropFirst().hasPrefix("X")
        let n = hex ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
        d += n.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(rest[r])
      } else { d += named[String(name)] ?? String(rest[r]) }
      rest = rest[r.upperBound...]
    }
    d += rest
    if tex { return d }
    let parts = d.components(separatedBy: "$")
    let math = parts.count % 2 == 1 && parts.count > 1
    return parts.enumerated().map { i, p in
      if math && i % 2 == 1 { return p }
      var e = ""
      for ch in p {
        switch ch {
        case "&", "%", "#", "_", "{", "}": e += "\\\(ch)"
        case "$": e += "\\$"
        case "^": e += "\\^{}"
        case "~": e += "\\~{}"
        case "\\": e += "\\textbackslash{}"
        default: e.append(ch)
        }
      }
      return e
    }.joined(separator: math ? "$" : "\\$")
  }

  static func braceCapitals(_ s: String) -> String {
    let parts = s.components(separatedBy: "$")
    return parts.enumerated().map { i, p in
      if i % 2 == 1 && parts.count % 2 == 1 { return p }
      guard let re = try? NSRegularExpression(pattern: "(?<![\\\\A-Za-z0-9])[A-Za-z0-9]+(?![A-Za-z0-9])") else { return p }
      var out = p
      for m in re.matches(in: p, range: NSRange(p.startIndex..., in: p)).reversed() {
        let r = Range(m.range, in: p)!
        let before = p[..<r.lowerBound], after = p[r.upperBound...]
        /* already braced on its own ({BERT}), not a command's argument (\textit{BERT}) */
        let braced = before.hasSuffix("{") && after.hasPrefix("}") && before.dropLast().range(of: "\\\\[A-Za-z]+$", options: .regularExpression) == nil
        if !braced, p[r].dropFirst().contains(where: \.isUppercase) { out.replaceSubrange(r, with: "{" + p[r] + "}") }
      }
      return out
    }.joined(separator: "$")
  }

  public static func escape(_ text: String) -> String {
    var t = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    for c in ["&", "%", "#"] { t = t.replacingOccurrences(of: "(?<!\\\\)\(c)", with: "\\\\\(c)", options: .regularExpression) }
    /* BibTeX needs a value's braces balanced */
    var depth = 0, kept = ""
    for ch in t {
      if ch == "{" { depth += 1 } else if ch == "}" { if depth == 0 { continue }; depth -= 1 }
      kept.append(ch)
    }
    return kept + String(repeating: "}", count: depth)
  }

  /* a front page's marks are no part of a name: kept, they make one author two people */
  static let nameMarks: Set<Character> = ["*", "†", "‡", "§", "¶"]
  public static func unmarked(_ value: String) -> String {
    guard value.contains(where: nameMarks.contains) else { return value }
    return names(value).map { n in
      String(n.filter { !nameMarks.contains($0) }).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        .replacingOccurrences(of: " ,", with: ",")
    }.joined(separator: " and ")
  }

  public static func names(_ value: String) -> [String] {
    var out: [String] = [], cur = "", depth = 0
    let chars = Array(value)
    var i = 0
    while i < chars.count {
      let ch = chars[i]
      if ch == "{" { depth += 1 } else if ch == "}" { depth -= 1 }
      if depth == 0, ch.isWhitespace, i + 4 < chars.count, String(chars[i + 1...i + 3]).lowercased() == "and", chars[i + 4].isWhitespace {
        out.append(cur); cur = ""; i += 5; continue
      }
      cur.append(ch); i += 1
    }
    out.append(cur)
    return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  }

  /* by BibTeX's rule: a braced name is whole, and a word in lower case before the last is its von part */
  public static func lastName(_ name: String) -> String {
    let n = name.trimmingCharacters(in: .whitespaces)
    if n.hasPrefix("{") && n.hasSuffix("}") { return plain(n) }
    if let comma = n.firstIndex(of: ",") { return plain(String(n[..<comma])) }
    let words = n.split(separator: " ").map(String.init)
    guard words.count > 1 else { return plain(n) }
    let von = words.indices.dropFirst().dropLast().first { plain(words[$0]).first?.isLowercase == true }
    return plain(words[(von ?? words.count - 1)...].joined(separator: " "))
  }
}

/* ---------- the scanner ---------- */

private struct Scanner {
  public let c: [Unicode.Scalar]
  public var i = 0
  public init(_ c: [Unicode.Scalar]) { self.c = c }
  public var peek: Unicode.Scalar? { i < c.count ? c[i] : nil }
  public mutating func next() { i += 1 }
  public mutating func skip(to ch: Unicode.Scalar) -> Bool { while let p = peek, p != ch { i += 1 }; return peek != nil }
  public mutating func space() {
    while let p = peek, CharacterSet.whitespacesAndNewlines.contains(p) { i += 1 }
  }
  public mutating func word() -> String {
    var s = ""
    while let p = peek, CharacterSet.alphanumerics.contains(p) || "_-:.+/'".unicodeScalars.contains(p) { s.unicodeScalars.append(p); i += 1 }
    return s
  }
  public mutating func until(_ stops: [Unicode.Scalar]) -> String {
    var s = ""
    while let p = peek, !stops.contains(p) { s.unicodeScalars.append(p); i += 1 }
    return s
  }
  public mutating func balanced(_ close: Unicode.Scalar) {
    var depth = 0
    while let p = peek {
      i += 1
      if p == "{" { depth += 1 } else if p == "}" && depth > 0 { depth -= 1 } else if p == close && depth == 0 { return }
    }
  }
  public mutating func braced() -> String {   /* at "{" */
    var s = "", depth = 0
    while let p = peek {
      i += 1
      if p == "{" { depth += 1; if depth == 1 { continue } }
      if p == "}" { depth -= 1; if depth == 0 { return s } }
      s.unicodeScalars.append(p)
    }
    return s
  }
  public mutating func quoted() -> String {   /* at "\"": braces protect a quote */
    i += 1
    var s = "", depth = 0
    while let p = peek {
      i += 1
      if p == "{" { depth += 1 } else if p == "}" { depth -= 1 } else if p == "\"" && depth == 0 { return s }
      s.unicodeScalars.append(p)
    }
    return s
  }
  /* parts joined by # */
  public mutating func value(_ macros: [String: String]) -> String {
    var out = ""
    while true {
      space()
      guard let p = peek else { return out }
      if p == "{" { out += braced() }
      else if p == "\"" { out += quoted() }
      else {
        let w = word()
        if w.isEmpty { return out }
        out += macros[w.lowercased()] ?? w
      }
      space()
      if peek == "#" { i += 1 } else { return out }
    }
  }
}
