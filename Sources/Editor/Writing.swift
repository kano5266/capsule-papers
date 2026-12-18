/* the writing helpers in the live view, a port of the desk's source pane's. Offsets are UTF-16, as the view counts */
import AppKit
import Carbon

package enum Writing {
  /// `range` in the text as it was, nil for a caret moved alone; `selection` in the text as it is then.
  package struct Change { package var range: NSRange?; package var text = ""; package var selection: [NSRange] }
  package enum Outcome { case pass, spent, change(Change) }
  package enum Kind { case bold, italic, highlight; package var mark: String { self == .bold ? "**" : self == .italic ? "*" : "==" } }

  /// The pairs and the wraps act only then, never on what an input method (Japanese) is about to turn into its own
  /// characters.
  package nonisolated(unsafe) static var romanTyping: () -> Bool = {
    guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return true }
    return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
  }

  private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
  private static let fence = re("^\\s*(`{3,}|~{3,})")
  private static let opening = re("^(\\s*)(`{3,}|~{3,})[\\w+-]*\\s*$")
  private static let item = re("^(\\s*)([-*+]|(\\d+)([.)]))(\\s+)(\\[[ xX]\\]\\s+)?")
  private static let quote = re("^(\\s*(?:>\\s?)+)")
  private static let wraps: [String: (String, String)] = ["*": ("*", "*"), "_": ("_", "_"), "`": ("`", "`"), "=": ("==", "=="),
                                                           "$": ("$", "$"), "~": ("~~", "~~"), "[": ("[", "]"), "(": ("(", ")")]
  private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "`": "`"]

  /* nil where a group took no part */
  private static func groups(_ r: NSRegularExpression, _ s: String) -> [String?]? {
    let ns = s as NSString
    guard let m = r.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) }
  }
  private static func len(_ s: String?) -> Int { ((s ?? "") as NSString).length }

  /* `to`: where its words end, its newline not counted */
  private struct Line { let from: Int, to: Int, text: String }
  private static func line(_ t: NSString, at i: Int) -> Line {
    var start = 0, end = 0, contents = 0
    t.getLineStart(&start, end: &end, contentsEnd: &contents, for: NSRange(location: min(i, t.length), length: 0))
    return Line(from: start, to: contents, text: t.substring(with: NSRange(location: start, length: contents - start)))
  }
  /* up to the line starting at `until`, not included */
  private static func lines(_ t: NSString, until: Int = .max) -> [Line] {
    var out: [Line] = [], at = 0
    while at < until {
      let l = line(t, at: at); out.append(l)
      var end = 0; t.getLineStart(nil, end: &end, contentsEnd: nil, for: NSRange(location: l.from, length: 0))
      if end <= l.from || end > t.length || (end == t.length && l.to == t.length) { break }
      at = end
    }
    return out
  }
  private static func isFence(_ s: String) -> Bool {
    guard let c = s.first(where: { !$0.isWhitespace }), c == "`" || c == "~" else { return false }   /* most lines, at a glance */
    return groups(fence, s) != nil
  }
  private static func inListing(_ t: NSString, _ from: Int) -> Bool {
    lines(t, until: from).filter { $0.from < from && isFence($0.text) }.count % 2 == 1
  }
  private static func slice(_ t: NSString, _ a: Int, _ b: Int) -> String {
    let a = max(0, min(a, t.length)), b = max(a, min(b, t.length))
    return t.substring(with: NSRange(location: a, length: b - a))
  }

  /* `edits` each in the text as it was, in order */
  private static func joined(_ t: NSString, _ edits: [(NSRange, String)], _ selection: [NSRange]) -> Change {
    guard let first = edits.first, let last = edits.last else { return Change(range: nil, selection: selection) }
    var text = "", at = first.0.location
    for (r, s) in edits { text += slice(t, at, r.location) + s; at = NSMaxRange(r) }
    return Change(range: NSRange(location: first.0.location, length: NSMaxRange(last.0) - first.0.location), text: text, selection: selection)
  }

  /// `key` the characters a key types ("\r" Return, "\t" Tab, "\u{7f}" Backspace). Pass: the key is the view's own.
  package static func key(_ t: NSString, _ selection: [NSRange], key: String, shift: Bool) -> Outcome {
    guard let main = selection.first else { return .pass }
    let l = line(t, at: NSMaxRange(main)), out = helped(t, selection, key: key, shift: shift)
    /* asked only of a key that would be helped: it reads every line above */
    if case .pass = out { return out }
    return inListing(t, l.from) && !(key == "\r" && isFence(l.text)) ? .pass : out
  }
  private static func helped(_ t: NSString, _ selection: [NSRange], key: String, shift: Bool) -> Outcome {
    guard let main = selection.first else { return .pass }
    let head = NSMaxRange(main), l = line(t, at: head)
    let enter = key == "\r", tab = key == "\t" || key == "\u{19}", back = key == "\u{7f}"
    if let (a, b) = wraps[key], romanTyping(), selection.contains(where: { $0.length > 0 }) {
      var edits: [(NSRange, String)] = [], out: [NSRange] = [], shift = 0
      for r in selection.sorted(by: { $0.location < $1.location }) {
        if r.length == 0 { out.append(NSRange(location: r.location + shift, length: 0)); continue }
        edits.append((NSRange(location: r.location, length: 0), a)); edits.append((NSRange(location: NSMaxRange(r), length: 0), b))
        out.append(NSRange(location: r.location + shift + len(a), length: r.length)); shift += len(a) + len(b)
      }
      return .change(joined(t, edits, out))
    }
    guard selection.count == 1, main.length == 0 else { return .pass }
    let next = slice(t, head, head + 1), prev = slice(t, head - 1, head)
    func put(_ from: Int, _ to: Int, _ text: String, _ caret: Int) -> Outcome {
      .change(Change(range: NSRange(location: from, length: to - from), text: text, selection: [NSRange(location: caret, length: 0)]))
    }
    if enter && !shift {
      if let fm = groups(opening, l.text) {
        if head != l.to || inListing(t, l.from) { return .pass }
        let indent = fm[1] ?? "", count = lines(t).filter { isFence($0.text) }.count
        return count % 2 == 1 ? put(head, head, "\n\(indent)\n\(indent)\(fm[2] ?? "```")", head + 1 + len(indent)) : .pass
      }
      let m = groups(item, l.text), q = m == nil ? groups(quote, l.text) : nil
      let pre = m.map { len($0[0]) } ?? q.map { len($0[0]) } ?? 0
      if pre == 0 || head < l.from + pre { return .pass }
      if slice(t, l.from + pre, l.to).trimmingCharacters(in: .whitespaces).isEmpty { return put(l.from, l.to, "", l.from) }
      let mark: String
      if let m {
        let number = m[3].flatMap { Int($0) }.map { "\($0 + 1)\(m[4] ?? ".")" }
        mark = (m[1] ?? "") + (number ?? m[2] ?? "-") + (m[5] ?? " ") + (m[6] != nil ? "[ ] " : "")
      } else {
        var marks = q?[0] ?? ">"; while marks.last?.isWhitespace == true { marks.removeLast() }
        mark = marks + " "
      }
      return put(head, head, "\n" + mark, head + 1 + len(mark))
    }
    if tab {
      guard let m = groups(item, l.text) else { return .pass }
      let cur = len(m[1]), out = shift || key == "\u{19}"
      var to: Int? = nil
      for above in lines(t, until: l.from).filter({ $0.from < l.from }).reversed() {
        if above.text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
        guard let p = groups(item, above.text) else { if above.text.first?.isWhitespace == true { continue }; break }
        let ind = len(p[1])
        if !out && ind == cur { to = ind + len(p[2]) + len(p[5]); break }
        if ind < cur { if out { to = ind }; break }
      }
      if out && to == nil && cur > 0 { to = 0 }
      guard let to else { return .spent }
      return put(l.from, l.from + cur, String(repeating: " ", count: to), head + (to - cur))
    }
    if back { return !next.isEmpty && pairs[prev] == next ? put(head - 1, head + 1, "", head - 1) : .pass }
    guard romanTyping() else { return .pass }
    if pairs.values.contains(key) && next == key {
      return .change(Change(range: nil, selection: [NSRange(location: head + 1, length: 0)]))
    }
    if let closer = pairs[key], next.isEmpty || next.range(of: "^[\\s)\\]}.,;:!?]", options: .regularExpression) != nil,
       !(key == "`" && prev == "`") {
      return put(head, head, key + closer, head + 1)
    }
    return .pass
  }

  /* ---------- emphasis by key, each a toggle ---------- `word` (vim's normal mode): an empty range is the word under
     it, and stays a cursor on the same letter */
  private static func run(_ s: String, _ c: Character, back: Bool) -> Int {
    let chars = back ? Array(s.reversed()) : Array(s)
    var n = 0; while n < chars.count && chars[n] == c { n += 1 }
    return n
  }
  /* `inside`: the marks inside from..to, else just outside it */
  private static func around(_ t: NSString, _ from: Int, _ to: Int, _ c: Character) -> (n: Int, inside: Bool) {
    let s = slice(t, from, to), l = run(s, c, back: false), r = run(s, c, back: true)
    if !s.isEmpty && l < s.count && min(l, r) > 0 { return (min(l, r), true) }
    return (min(run(slice(t, from - 3, from), c, back: true), run(slice(t, to, to + 3), c, back: false)), false)
  }
  /* the opening's and the closing's ranges; nil when from..to is not so marked */
  private static func marked(_ t: NSString, _ from: Int, _ to: Int, _ kind: Kind) -> (NSRange, NSRange)? {
    func r(_ a: Int, _ b: Int) -> NSRange { NSRange(location: a, length: b - a) }
    func span(_ w: (n: Int, inside: Bool), _ k: Int) -> (NSRange, NSRange) {
      w.inside ? (r(from, from + k), r(to - k, to)) : (r(from - k, from), r(to, to + k))
    }
    if kind == .highlight {
      let s = slice(t, from, to) as NSString
      if s.length >= 4, s.hasPrefix("=="),
         let end = Writing.re("==(\\{[^}\\n]*\\})?$").firstMatch(in: s as String, range: NSRange(location: 0, length: s.length)), end.range.location >= 2 {
        return (r(from, from + 2), r(from + end.range.location, to))
      }
      let after = slice(t, to, to + 200) as NSString
      if slice(t, from - 2, from) == "==", let m = Writing.re("^==(\\{[^}\\n]*\\})?").firstMatch(in: after as String, range: NSRange(location: 0, length: after.length)) {
        return (r(from - 2, from), r(to, to + m.range.length))
      }
      return nil
    }
    let w = around(t, from, to, "*")
    if kind == .bold { return w.n >= 2 ? span(w, 2) : nil }
    if w.n % 2 == 1 { return span(w, 1) }
    let u = around(t, from, to, "_")
    return u.n == 1 ? span(u, 1) : nil
  }
  private static func isWord(_ s: String) -> Bool { s.unicodeScalars.first.map { CharacterSet.alphanumerics.contains($0) } ?? false }
  /// vim's normal mode, where the cursor covers a character.
  package static func word(_ t: NSString, at i: Int) -> NSRange? {
    guard isWord(slice(t, i, i + 1)) else { return nil }
    let l = line(t, at: i)
    var a = i, b = i + 1
    while a > l.from && isWord(slice(t, a - 1, a)) { a -= 1 }
    while b < l.to && isWord(slice(t, b, b + 1)) { b += 1 }
    return NSRange(location: a, length: b - a)
  }
  package static func emphasize(_ t: NSString, _ selection: [NSRange], _ kind: Kind, word byWord: Bool = false) -> Outcome {
    if selection.contains(where: { inListing(t, line(t, at: $0.location).from) }) { return .spent }
    let m = kind.mark, ml = len(m)
    var edits: [(NSRange, String)] = [], out: [NSRange] = [], shift = 0
    for r in selection.sorted(by: { $0.location < $1.location }) {
      let w = byWord && r.length == 0 ? word(t, at: r.location) : nil
      let from = w?.location ?? r.location, to = w.map(NSMaxRange) ?? NSMaxRange(r)
      var a: Int, b: Int
      if let (open, close) = marked(t, from, to, kind) {
        edits.append((open, "")); edits.append((close, ""))
        let lead = NSMaxRange(open) <= from ? open.length : 0, cut = open.length + (NSMaxRange(close) <= to ? close.length : 0)
        a = from - lead; b = to - cut
        a += shift; b += shift; shift -= open.length + close.length
      } else {
        edits.append((NSRange(location: from, length: 0), m)); edits.append((NSRange(location: to, length: 0), m))
        a = from + ml + shift; b = to + ml + shift; shift += 2 * ml
      }
      out.append(w != nil ? NSRange(location: a + r.location - from, length: 0) : NSRange(location: a, length: b - a))
    }
    return .change(joined(t, edits.sorted { $0.0.location < $1.0.location }, out))
  }
}
