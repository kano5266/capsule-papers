/* the CodeMirror 5 editor vim.js is written against (CM5EditorInterface), ported from adapter.js method for method. The
   text is mirrored in UTF-16 with its line starts, changed where each change was: a whole string made each edit was 2.7
   ms of a keystroke at 165,000 characters, against JavaScript's 1.0. The selection is kept here as anchors and heads,
   as a text view knows ranges but not which end is the head. */
import Foundation

// MARK: the host

/// Offsets in UTF-16 units; coordinates the view's own, top-left origin.
package protocol VimHost: AnyObject {
  func text() -> String
  /// The view reports the change back (Editor.applyChange) before it returns.
  func replace(_ from: Int, _ to: Int, _ text: String)
  /// Anchor and head pairs.
  func setSelections(_ flat: [Int], _ primary: Int)
  func coords(_ offset: Int) -> (left: Double, top: Double, bottom: Double)
  func offsetAt(_ x: Double, _ y: Double) -> Int
  func defaultLineHeight() -> Double
  /// left, top, width, height, clientWidth, clientHeight.
  func scrollInfo() -> [Double]
  /// nil leaves that axis where it is.
  func scrollTo(_ x: Double?, _ y: Double?)
  func scrollToOffset(_ offset: Int, _ margin: Double)
  /// false when there was no step to undo.
  func undoChange() -> Bool
  /// false when there was no step to redo.
  func redoChange() -> Bool
  /// The search's matches as [location, length] pairs.
  func highlight(_ flat: [Int])
  func openPrompt(prefix: String, value: String, description: String)
  func setPromptValue(_ value: String)
  func closePrompt()
  /// A message: shown for `duration` milliseconds, until replaced when -1, cleared when 0.
  func message(_ text: String, _ duration: Double)
  /// style: bar, block, half or underline.
  func status(mode: String, keys: String, cursor: Int, style: String)
  /// nil leaves that dimension as it is.
  func setSize(_ width: Double?, _ height: Double?)
  func save()
  func focus()
}

/// An editor's host once its view is gone.
package final class GoneHost: VimHost {
  package static let shared = GoneHost()
  package func text() -> String { "" }
  package func replace(_ from: Int, _ to: Int, _ text: String) {}
  package func setSelections(_ flat: [Int], _ primary: Int) {}
  package func coords(_ offset: Int) -> (left: Double, top: Double, bottom: Double) { (0, 0, 0) }
  package func offsetAt(_ x: Double, _ y: Double) -> Int { 0 }
  package func defaultLineHeight() -> Double { 1 }
  package func scrollInfo() -> [Double] { [0, 0, 0, 0, 0, 0] }
  package func scrollTo(_ x: Double?, _ y: Double?) {}
  package func scrollToOffset(_ offset: Int, _ margin: Double) {}
  package func undoChange() -> Bool { false }
  package func redoChange() -> Bool { false }
  package func highlight(_ flat: [Int]) {}
  package func openPrompt(prefix: String, value: String, description: String) {}
  package func setPromptValue(_ value: String) {}
  package func closePrompt() {}
  package func message(_ text: String, _ duration: Double) {}
  package func status(mode: String, keys: String, cursor: Int, style: String) {}
  package func setSize(_ width: Double?, _ height: Double?) {}
  package func save() {}
  package func focus() {}
}

/// vim's + register, reached without an editor; set once by the host.
package enum VimClipboard {
  package static var write: (String) -> Void = { _ in }
  package static var read: () -> String = { "" }
}

// MARK: positions, ranges, marks

/// A column in UTF-16 units. A class, as in JavaScript: the engine changes a place it was handed and relies on whoever
/// shares it seeing the change.
package final class Pos: CustomStringConvertible {
  package var line: Int
  package var ch: Int
  package var sticky: String?
  /// Set by findPosV when a move ran into the text's top or bottom.
  package var hitSide = false
  package init(_ line: Int, _ ch: Int, _ sticky: String? = nil) { self.line = line; self.ch = ch; self.sticky = sticky }
  package var description: String { "Pos(\(line), \(ch))" }
}

package final class CMRange {
  package var anchor: Pos
  package var head: Pos
  package init(anchor: Pos, head: Pos) { self.anchor = anchor; self.head = head }
}

package struct ORange: Equatable { package var anchor: Int; package var head: Int }
private func rFrom(_ r: ORange) -> Int { min(r.anchor, r.head) }
private func rTo(_ r: ORange) -> Int { max(r.anchor, r.head) }

/// `removed` units at `from` replaced by `ins` units.
package struct ChangeDesc { package let from: Int, removed: Int, ins: Int }

private let SIMPLE = 0, TRACK_DEL = 1, TRACK_AFTER = 2
/* as CodeMirror 6's ChangeDesc.mapPos; assoc is the side of an insertion at the offset it keeps to */
private func mapPos(_ pos: Int, _ c: ChangeDesc, _ assoc: Int, _ mode: Int) -> Int? {
  let to = c.from + c.removed
  if pos < c.from { return pos }
  if pos > to { return pos + c.ins - c.removed }
  if mode == TRACK_DEL && c.from < pos && pos < to { return nil }
  if mode == TRACK_AFTER && pos < to { return nil }
  if pos < to { return (pos == c.from || assoc < 0) ? c.from : c.from + c.ins }
  if c.removed == 0 && assoc < 0 { return c.from }
  return c.from + c.ins
}
private func mapRange(_ r: ORange, _ c: ChangeDesc) -> ORange {
  if r.anchor == r.head { let p = mapPos(r.head, c, -1, SIMPLE)!; return ORange(anchor: p, head: p) }
  let fwd = r.anchor < r.head, from = mapPos(min(r.anchor, r.head), c, 1, SIMPLE)!
  let to = max(from, mapPos(max(r.anchor, r.head), c, -1, SIMPLE)!)
  return fwd ? ORange(anchor: from, head: to) : ORange(anchor: to, head: from)
}
/* as CodeMirror 6's EditorSelection.create */
private func normalize(_ input: [ORange], _ mainIndex: Int) -> (ranges: [ORange], main: Int) {
  guard !input.isEmpty else { return ([], 0) }   /* as adapter.js keeps it (selectForInsert of no lines) */
  let mainRange = input.indices.contains(mainIndex) ? input[mainIndex] : input[0]
  var tagged = input.enumerated().map { ($0.offset, $0.element) }
  tagged.sort { rFrom($0.1) < rFrom($1.1) || (rFrom($0.1) == rFrom($1.1) && $0.0 < $1.0) }
  let mainOriginal = input.indices.contains(mainIndex) ? mainIndex : 0
  var ranges = tagged.map(\.1)
  var main = tagged.firstIndex { $0.0 == mainOriginal } ?? ranges.firstIndex(of: mainRange) ?? 0
  var i = 1
  while i < ranges.count {
    let r = ranges[i], prev = ranges[i - 1]
    if r.anchor == r.head ? rFrom(r) <= rTo(prev) : rFrom(r) < rTo(prev) {
      let f = min(rFrom(prev), rFrom(r)), t = max(rTo(r), rTo(prev))
      if i <= main { main -= 1 }
      i -= 1
      ranges.replaceSubrange(i...(i + 1), with: [r.anchor > r.head ? ORange(anchor: t, head: f) : ORange(anchor: f, head: t)])
    }
    i += 1
  }
  return (ranges, max(0, main))
}

/// Lost when the text around it is deleted.
package final class Marker {
  package weak var cm: Editor?
  package let id: Int
  package var offset: Int?
  package let assoc: Int
  package init(_ cm: Editor, _ offset: Int, _ assoc: Int) {
    self.cm = cm
    id = cm.mid
    cm.mid += 1
    self.offset = offset
    self.assoc = assoc
    cm.marks[id] = self
  }
  package func clear() { cm?.marks[id] = nil }
  package func find() -> Pos? { offset.flatMap { cm?.posFromIndex($0) } }
  package func update(_ c: ChangeDesc) { if let o = offset { offset = mapPos(o, c, assoc, TRACK_DEL) } }
}

/// Lost when its line is. Its offset is the editor's `handleOffsets[slot]`::g makes one a matching line, and every
/// change moves them all.
package final class LineHandle {
  package let row: Int
  package let slot: Int
  package init(row: Int, slot: Int) { self.row = row; self.slot = slot }
}

/// As CodeMirror's change event: origin "+input" for typing; next, the change after it in the same operation.
package final class Change {
  package var text: [String]
  package var origin: String?
  package var next: Change?
  package init(text: [String], origin: String?) { self.text = text; self.origin = origin }
}

package final class Operation {
  package var depth = 0
  package var isVimOp = false
  package var cursorActivityHandlers: [Listener]?
  package var cursorActivity = false
  package var lastChange: Change?
  package var change: Change?
  package var changeHandlers: [Listener]?
  package var changeStart: Int?
  /// The last scrollIntoView asked for inside the operation, made at its end, as CodeMirror makes it.
  package var scroll: (pos: Pos?, margin: Double)?
}

package final class EditorState {
  package var vim: VimState?
  package var dialog: Elt?
  package var currentNotificationClose: (() -> Void)?
  package var closeVimNotification: (() -> Void)?
  package var keyMap: String?
  package var overwrite = false
}

package enum OptionValue: Equatable, CustomStringConvertible {
  case bool(Bool)
  case number(Double)
  case string(String)
  /// What vim.js's setOption and getOption return for a name they do not know: an Error, with its message.
  case error(String)

  /// JavaScript's truthiness: false, 0, NaN and "" are false.
  package var truthy: Bool {
    switch self {
    case .bool(let b): return b
    case .number(let n): return n != 0 && !n.isNaN
    case .string(let s): return !s.isEmpty
    case .error: return true
    }
  }
  package var number: Double? {
    switch self {
    case .number(let n): return n
    case .bool(let b): return b ? 1 : 0
    case .string(let s): let n = jsNumber(s); return n.isNaN ? nil : n
    case .error: return nil
    }
  }
  package var int: Int? { number.flatMap { $0.isFinite ? jsInt($0) : nil } }
  package var string: String? { if case .string(let s) = self { return s }; return nil }
  package var isError: Bool { if case .error = self { return true }; return false }
  /// String(value), as JavaScript writes it.
  package var description: String {
    switch self {
    case .bool(let b): return b ? "true" : "false"
    case .number(let n): return jsString(n)
    case .string(let s): return s
    case .error(let m): return "Error: " + m
    }
  }
}

/// CodeMirror's openDialog options.
package struct DialogOptions {
  /// Before the dialog's own handling; true when it took the key.
  package var onKeyDown: ((KeyEvent, String, @escaping (String?) -> Void) -> Bool)?
  package var onKeyUp: ((KeyEvent, String, @escaping (String?) -> Void) -> Void)?
  package var onClose: ((Elt) -> Void)?
  package var closeOnEnter: Bool?
  package var bottom = false
  package var selectValueOnOpen = false
  package var value: String?
  package init(onKeyDown: ((KeyEvent, String, @escaping (String?) -> Void) -> Bool)? = nil,
              onKeyUp: ((KeyEvent, String, @escaping (String?) -> Void) -> Void)? = nil,
              onClose: ((Elt) -> Void)? = nil, closeOnEnter: Bool? = nil, bottom: Bool = false,
              selectValueOnOpen: Bool = false, value: String? = nil) {
    self.onKeyDown = onKeyDown; self.onKeyUp = onKeyUp; self.onClose = onClose; self.closeOnEnter = closeOnEnter
    self.bottom = bottom; self.selectValueOnOpen = selectValueOnOpen; self.value = value
  }
}

package final class Dialog {
  package let template: Elt, input: Elt
  package let callback: ((String) -> Void)?
  package let options: DialogOptions
  package var closed = false
  package var close: (String?) -> Void = { _ in }
  package init(template: Elt, input: Elt, callback: ((String) -> Void)?, options: DialogOptions) {
    self.template = template; self.input = input; self.callback = callback; self.options = options
  }
}

private let wordChar = try! NSRegularExpression(pattern: "[\\w\\p{Alphabetic}\\p{Number}_]")

// MARK: the editor

package final class Editor {
  /* the view owns the host, and an engine timer (the search's highlight, a message's close) can outlive both */
  private weak var liveHost: VimHost?
  package var host: VimHost { liveHost ?? GoneHost.shared }
  package let state = EditorState()
  package var marks: [Int: Marker] = [:]
  package var mid = 0
  package var curOp: Operation?
  package var options: [String: OptionValue] = [:]
  package var handlers: [String: [Listener]] = [:]
  package var lastChangeEndOffset = 0
  package var virtualSelection: (ranges: [ORange?], main: Int)?
  /// Each line handle's offset, -1 once its line is gone; nil while there are none.
  private var handleOffsets: [Int]?
  private let mirror: NSMutableString
  /// The text as it is now, for a search that must not copy it (getValue copies it after every change).
  package var buffer: NSString { mirror }
  private var starts: [Int] = [0]
  private var snapshot: String?
  package var textValue: String {
    if let snapshot { return snapshot }
    let s = (mirror.copy() as! NSString) as String
    snapshot = s
    return s
  }
  package var ranges: [ORange] = [ORange(anchor: 0, head: 0)]
  package var mainIndex = 0
  /// A cursor at the start while there is none, where JavaScript would read undefined (vim.js sets one before reading).
  package var mainRange: ORange { ranges.indices.contains(mainIndex) ? ranges[mainIndex] : ORange(anchor: 0, head: 0) }
  private var selDirty = false
  private var overlay: RegExp?
  private var overlayDirty = false
  private var dialog: Dialog?
  private var message: Elt?
  private var sticky: Elt?
  private var modeName = "normal"
  /// The field vim listens on for keydown (to record Backspace in insert mode) and paste.
  package let input = Elt("textarea")
  package let wrapper = Elt("div")
  package let vimEngine: Vim

  package init(host: VimHost, vim: Vim = .shared) {
    liveHost = host
    vimEngine = vim
    mirror = NSMutableString(string: host.text())
    wrapper.appendChild(input)
    starts = Editor.lineStarts(of: mirror)
    on("vim-mode-change", Listener { [weak self] args in
      guard let self, let e = args.first as? ModeChange else { return }
      self.modeName = e.mode + ((e.subMode ?? "").isEmpty ? "" : (e.subMode == "linewise" ? " line" : " block"))
      self.state.vim?.status = ""
      self.refresh()
    })
    on("vim-command-done", Listener { [weak self] _ in
      self?.state.vim?.status = ""
      self?.refresh()
    })
  }

  /// As adapter.js's CodeMirror.$make.
  package static func make(host: VimHost, options: [String: OptionValue] = [:], vim: Vim = .shared) -> Editor {
    let cm = Editor(host: host, vim: vim)
    for (k, v) in options { cm.options[k] = v }
    vim.enterVimMode(cm)
    cm.refresh()
    return cm
  }

  /* ---------- the mirror ---------- */
  private func lineStarts() -> [Int] { starts }
  private func lineEnd(_ n: Int, _ s: [Int]) -> Int { n + 1 < s.count ? s[n + 1] - 1 : mirror.length }
  private static func lineStarts(of text: NSString) -> [Int] {
    let n = text.length
    var units = [unichar](repeating: 0, count: n)
    text.getCharacters(&units, range: NSRange(location: 0, length: n))
    var s = [0]
    for i in 0..<n where units[i] == 0x0A { s.append(i + 1) }
    return s
  }
  /* 0 out of range */
  private func unit(_ i: Int) -> unichar { i >= 0 && i < mirror.length ? mirror.character(at: i) : 0 }
  private func substring(_ a: Int, _ b: Int) -> String { mirror.substring(with: NSRange(location: a, length: max(0, b - a))) }

  package func on(_ type: String, _ f: Listener) { addListener(&handlers, type, f) }
  package func off(_ type: String, _ f: Listener) { removeListener(&handlers, type, f) }
  package func signal(_ type: String, _ args: Any?...) {
    guard let list = handlers[type] else { return }
    for h in list { h.fn(args) }
  }

  package func indexFromPos(_ pos: Pos) -> Int {
    let s = lineStarts()
    var line = pos.line, ch = pos.ch
    if line < 0 { line = 0; ch = 0 }
    if line >= s.count { line = s.count - 1; ch = Int.max / 2 }
    return min(s[line] + max(0, ch), lineEnd(line, s))
  }
  package func posFromIndex(_ offset: Int) -> Pos {
    let s = lineStarts(), o = max(0, min(offset, mirror.length))
    var lo = 0, hi = s.count - 1
    while lo < hi { let mid = (lo + hi + 1) >> 1; if s[mid] <= o { lo = mid } else { hi = mid - 1 } }
    return Pos(lo, o - s[lo])
  }
  package func foldCode(_ pos: Pos) {}
  package func firstLine() -> Int { 0 }
  package func lastLine() -> Int { lineStarts().count - 1 }
  package func lineCount() -> Int { lineStarts().count }

  /* ---------- the selection ---------- */
  package func setCursor(_ line: Int, _ ch: Int = 0) {
    let offset = indexFromPos(Pos(line, ch)), outside = curOp == nil
    setRanges([ORange(anchor: offset, head: offset)], 0)
    if let op = curOp, !op.isVimOp, op.depth == 0 { onBeforeEndOperation() }
    /* as CodeMirror 6's setCursor */
    if outside { scrollIntoView() }
  }
  package func setCursor(_ pos: Pos) { setCursor(pos.line, pos.ch) }
  package func getCursor(_ p: String = "head") -> Pos {
    let r = mainRange
    switch p {
    case "anchor": return posFromIndex(r.anchor)
    case "start": return posFromIndex(rFrom(r))
    case "end": return posFromIndex(rTo(r))
    default: return posFromIndex(r.head)
    }
  }
  package func listSelections() -> [CMRange] {
    ranges.map { CMRange(anchor: posFromIndex($0.anchor), head: posFromIndex($0.head)) }
  }
  package func setSelections(_ p: [CMRange], _ primIndex: Int? = nil) {
    setRanges(p.map { ORange(anchor: indexFromPos($0.anchor), head: indexFromPos($0.head)) }, primIndex ?? 0)
    if let op = curOp, !op.isVimOp, op.depth == 0 { onBeforeEndOperation() }
  }
  package func setSelection(_ anchor: Pos, _ head: Pos? = nil, origin: String? = nil) {
    setSelections([CMRange(anchor: anchor, head: head ?? anchor)], 0)
    if origin == "*mouse" { onBeforeEndOperation() }
  }
  package func setRanges(_ r: [ORange], _ main: Int) {
    let n = normalize(r, main)
    ranges = n.ranges
    mainIndex = n.main
    selDirty = true
    onSelectionChange()
  }
  private func syncSelection() {
    guard selDirty else { return }
    selDirty = false
    host.setSelections(ranges.flatMap { [$0.anchor, $0.head] }, mainIndex)
  }

  package func getLine(_ row: Int) -> String {
    let s = lineStarts()
    guard row >= 0, row < s.count else { return "" }
    return substring(s[row], lineEnd(row, s))
  }
  package func getLineHandle(_ row: Int) -> LineHandle {
    if handleOffsets == nil { handleOffsets = [] }
    handleOffsets!.append(indexFromPos(Pos(row, 0)))
    return LineHandle(row: row, slot: handleOffsets!.count - 1)
  }
  package func getLineNumber(_ handle: LineHandle) -> Int? {
    guard let offsets = handleOffsets, handle.slot < offsets.count, offsets[handle.slot] >= 0 else { return nil }
    let pos = posFromIndex(offsets[handle.slot])
    return pos.ch == 0 ? pos.line : nil
  }
  package func releaseLineHandles() { handleOffsets = nil }

  package func getRange(_ s: Pos, _ e: Pos) -> String {
    let a = indexFromPos(s), b = indexFromPos(e)
    return substring(min(a, b), max(a, b))
  }
  /* the host's report (applyChange) updates the mirror, the marks and the selection before host.replace returns */
  private var editing = 0
  private func replace(_ from: Int, _ to: Int, _ text: String) {
    editing += 1
    host.replace(from, to, text)
    editing -= 1
    if let op = curOp, !op.isVimOp, op.depth == 0 { onBeforeEndOperation() }
  }
  package func replaceRange(_ text: String, _ s: Pos, _ e: Pos? = nil, _ origin: String? = nil) {
    let a = indexFromPos(s), b = indexFromPos(e ?? s)
    replace(min(a, b), max(a, b), text)
  }
  package func replaceSelections(_ replacements: [String]) {
    var order = ranges.enumerated().map { (from: rFrom($0.element), to: rTo($0.element), text: $0.offset < replacements.count ? replacements[$0.offset] : "") }
    order.sort { $0.from > $1.from }
    operation { for c in order { replace(c.from, c.to, c.text) } }
  }
  /// As CodeMirror 6's replaceSelection.
  package func replaceSelection(_ text: String) {
    let rs = ranges.map { (from: rFrom($0), to: rTo($0)) }, main = mainIndex
    operation {
      for r in rs.reversed() { replace(r.from, r.to, text) }
      var shift = 0
      setRanges(rs.map { r in
        let end = r.from + shift + text.length
        shift += text.length - (r.to - r.from)
        return ORange(anchor: end, head: end)
      }, main)
    }
  }
  package func getSelection() -> String { getSelections().joined(separator: "\n") }
  package func getSelections() -> [String] { ranges.map { substring(rFrom($0), rTo($0)) } }
  package func somethingSelected() -> Bool { ranges.contains { $0.anchor != $0.head } }
  package func getInputField() -> Elt { input }
  package func clipPos(_ p: Pos) -> Pos {
    let s = lineStarts()
    var line = p.line, ch = p.ch
    if line < 0 { line = 0; ch = 0 }
    if line >= s.count { line = s.count - 1; ch = Int.max / 2 }
    ch = min(max(0, ch), lineEnd(line, s) - s[line])
    return Pos(line, ch)
  }
  package func getValue() -> String { textValue }
  package func setValue(_ text: String) {
    replace(0, mirror.length, text)
    setRanges([ORange(anchor: 0, head: 0)], 0)
    syncSelection()
  }
  package private(set) var focused = false
  package func focus() { focused = true; host.focus() }
  package func blur() { focused = false }
  package func defaultTextHeight() -> Double { host.defaultLineHeight() }

  /* ---------- brackets, by scanning the text: there is no syntax tree to ask ---------- */
  private static let matching: [String: String] = ["(": ")>", ")": "(<", "[": "]>", "]": "[<", "{": "}>", "}": "{<", "<": ">>", ">": "<<"]
  package func findMatchingBracket(_ pos: Pos, bracketRegex: RegExp? = nil) -> Pos? {
    let line = getLine(pos.line), ch = line.charAt(pos.ch)
    let re = bracketRegex ?? RegExp(lit: "[(){}[\\]]")
    guard let match = Editor.matching[ch], re.test(ch) else { return nil }
    let forward = match.charAt(1) == ">"
    let found = scanForBracket(Pos(pos.line, pos.ch + (forward ? 1 : 0)), forward ? 1 : -1, bracketRegex: re)
    if case .found(let p, let c)? = found, c == match.charAt(0) { return p }
    return nil
  }
  package enum BracketScan { case found(Pos, String), outOfRange }
  /// The bracket that closes the run from `where` in direction `dir`; nil when the text ends first,.outOfRange when the
  /// scan stopped at its line limit (JavaScript's false and null, the other way round).
  package func scanForBracket(_ where_: Pos, _ dir: Int, maxScanLineLength: Int = 10000, maxScanLines: Int = 1000, bracketRegex: RegExp? = nil) -> BracketScan? {
    var stack: [String] = []
    let re = bracketRegex ?? RegExp(lit: "[(){}[\\]]")
    let lineEnd = dir > 0 ? min(where_.line + maxScanLines, lastLine() + 1) : max(firstLine() - 1, where_.line - maxScanLines)
    var lineNo = where_.line
    while lineNo != lineEnd {
      defer { lineNo += dir }
      let line = getLine(lineNo)
      if line.isEmpty { continue }
      var pos = dir > 0 ? 0 : line.length - 1
      let end = dir > 0 ? line.length : -1
      if line.length > maxScanLineLength { continue }
      if lineNo == where_.line { pos = where_.ch - (dir < 0 ? 1 : 0) }
      while pos != end {
        let ch = line.charAt(pos)
        if re.test(ch) {
          let match = Editor.matching[ch]
          if let match, (match.charAt(1) == ">") == (dir > 0) { stack.append(ch) }
          else if stack.isEmpty { return .found(Pos(lineNo, pos), ch) }
          else { stack.removeLast() }
        }
        pos += dir
      }
    }
    return lineNo - dir == (dir > 0 ? lastLine() : firstLine()) ? nil : .outOfRange
  }
  /// By its whitespace alone; an empty line left as vim leaves it.
  package func indentLine(_ line: Int, _ more: Bool) {
    let text = getLine(line), ws = RegExp(lit: "^[ \\t]*").exec(text)?[0] ?? ""
    if more && ws.length == text.length { return }
    let tab = getOption("tabSize")?.int ?? 4, unit = getOption("indentUnit")?.int ?? 2
    var col = 0
    for i in 0..<ws.length { col = ws.charAt(i) == "\t" ? col + tab - (col % tab) : col + 1 }
    col = more ? col + unit : max(0, col - unit)
    let next = getOption("indentWithTabs")?.truthy == true
      ? String(repeating: "\t", count: col / tab) + String(repeating: " ", count: col % tab)
      : String(repeating: " ", count: col)
    if next != ws {
      let start = indexFromPos(Pos(line, 0))
      replace(start, start + ws.length, next)
    }
  }
  package func execCommand(_ name: String) {
    if let command = Editor.commands[name] { command(self) }
    else if name == "goLineLeft" || name == "goLineRight" {
      /* the start or end of the line as it is displayed, wrapped */
      let head = mainRange.head, c = host.coords(head)
      var offset = host.offsetAt(name == "goLineLeft" ? 0 : 1e7, (c.top + c.bottom) / 2)
      if name == "goLineRight" && offset > 0 && offset < mirror.length && unit(offset) != 0x0A { offset -= 1 }
      setRanges([ORange(anchor: offset, head: offset)], 0)
    }
  }
  package func setBookmark(_ cursor: Pos, insertLeft: Bool = false) -> Marker {
    Marker(self, indexFromPos(cursor), insertLeft ? 1 : -1)
  }

  /* ---------- the search's highlight ---------- */
  package func addOverlay(_ o: SearchOverlay) {
    overlay = o.query
    highlight()
  }
  package func removeOverlay(_ o: SearchOverlay? = nil) {
    guard overlay != nil else { return }
    overlay = nil
    highlight()
  }
  private func highlight() {
    overlayDirty = false
    var flat: [Int] = []
    if let query = overlay {
      let re = query.with(flags: query.flags.replacingOccurrences(of: "g", with: "") + "g")
      while flat.count < 40000, let m = re.exec(textValue) {
        if (m[0] ?? "").isEmpty { re.lastIndex += 1; if re.lastIndex > textValue.length { break }; continue }
        flat.append(m.index); flat.append(m[0]!.length)
      }
    }
    host.highlight(flat)
  }

  /// Matches over the mirror; backwards, the last match ending before the place, as CodeMirror 6's cursor.
  package func getSearchCursor(_ query: RegExp, _ pos: Pos) -> SearchCursor {
    SearchCursor(self, query, indexFromPos(pos))
  }
  package func getSearchCursor(_ text: String, _ pos: Pos) -> SearchCursor {
    getSearchCursor(RegExp(lit: escapeForRegExp(text)), pos)
  }
  /// The search cursor from a line's end (JavaScript's {line, ch: undefined}).
  package func getSearchCursor(_ query: RegExp, line: Int) -> SearchCursor {
    SearchCursor(self, query, indexFromPos(Pos(line, Int.max / 2)))
  }

  /* ---------- geometry, asked of the view ---------- */
  package func findPosV(_ start: Pos, _ amount: Int, _ unit: String, _ goalColumn: Double? = nil) -> Pos {
    let offset = indexFromPos(start), len = mirror.length, c = host.coords(offset)
    let x = goalColumn ?? c.left, lineHeight = (c.bottom - c.top) > 0 ? c.bottom - c.top : defaultTextHeight()
    var y = (c.top + c.bottom) / 2
    let step = unit == "page" ? getScrollInfo().clientHeight : lineHeight
    let count = abs(amount), dir = amount > 0 ? 1.0 : -1.0
    let top = host.coords(0).top, bottom = host.coords(len).bottom   /* the text's, inside the view's inset */
    var res: Int
    if unit == "page" {
      for _ in 0..<count { y += dir * step; if y < top || y > bottom { break } }   /* as CodeMirror's stops outside */
      res = y < top ? 0 : y > bottom ? len : host.offsetAt(x, y)
    } else {
      /* from the edge of the line in hand: a step of a tall line's height passed over a short line under it */
      var at = offset
      for _ in 0..<count {
        let cc = host.coords(at), yy = dir > 0 ? cc.bottom + 1 : cc.top - 1
        if yy < top { at = 0; break }
        if yy > bottom { at = len; break }
        at = host.offsetAt(x, yy)
      }
      res = at
    }
    let pos = posFromIndex(res)
    if (amount < 0 && res == 0 && goalColumn != 0 && start.line == 0 && start.ch != 0) ||
       (amount > 0 && res == len && Double(pos.ch) != goalColumn && start.line == pos.line) { pos.hitSide = true }
    return pos
  }
  package func charCoords(_ pos: Pos, _ mode: String = "page") -> (left: Double, top: Double, bottom: Double) {
    host.coords(indexFromPos(pos))
  }
  package func coordsChar(left: Double, top: Double, _ mode: String = "page") -> Pos { posFromIndex(host.offsetAt(left, top)) }
  package struct ScrollInfo { package let left, top, width, height, clientWidth, clientHeight: Double }
  package func getScrollInfo() -> ScrollInfo {
    let s = host.scrollInfo()
    return ScrollInfo(left: s[0], top: s[1], width: s[2], height: s[3], clientWidth: s[4], clientHeight: s[5])
  }
  package func scrollTo(_ x: Double?, _ y: Double?) { host.scrollTo(x, y) }
  package func scrollIntoView(_ pos: Pos? = nil, _ margin: Double = 0) {
    if let op = curOp { op.scroll = (pos.map { Pos($0.line, $0.ch) }, margin); return }
    host.scrollToOffset(pos.map(indexFromPos) ?? mainRange.head, margin)
  }
  package func getWrapperElement() -> Elt { wrapper }
  package func getMode() -> String? { getOption("mode")?.description }
  package func setSize(_ w: Double?, _ h: Double?) { host.setSize(w, h) }
  package func refreshView() {}
  package func destroy() { removeOverlay() }
  package func getLastEditEnd() -> Pos { posFromIndex(lastChangeEndOffset) }

  /* ---------- what the view did ---------- */

  /// Every change to the host's text, the engine's own included. origin: "+input" typing, "*compose" an input method
  /// composing (not recorded for the dot repeat), nil the engine's own.
  package func applyChange(_ fromIn: Int, _ removedIn: Int, _ textIn: String, _ origin: String?) {
    /* the text storage widens what it reports to whole paragraphs (h typed before a line's end is "\n" becoming "h\n"):
       the ends alike are taken off, so that vim records what was typed */
    let new = textIn as NSString, newLength = new.length
    let oldFrom = max(0, min(fromIn, mirror.length)), oldLength = max(0, min(removedIn, mirror.length - oldFrom))
    var end = 0
    while end < oldLength && end < newLength && mirror.character(at: oldFrom + oldLength - 1 - end) == new.character(at: newLength - 1 - end) { end += 1 }
    var start = 0
    while start < oldLength - end && start < newLength - end && mirror.character(at: oldFrom + start) == new.character(at: start) { start += 1 }
    let from = oldFrom + start, removed = oldLength - start - end
    let inserted = new.substring(with: NSRange(location: start, length: newLength - end - start)) as NSString
    if removed == 0 && inserted.length == 0 { return }
    let text = inserted as String
    mirror.replaceCharacters(in: NSRange(location: from, length: removed), with: text)
    snapshot = nil
    var lo = 0, hi = starts.count
    while lo < hi { let m = (lo + hi) / 2; if starts[m] <= from { lo = m + 1 } else { hi = m } }
    var past = lo
    while past < starts.count && starts[past] <= from + removed { past += 1 }
    var added: [Int] = []
    for i in 0..<inserted.length where inserted.character(at: i) == 0x0A { added.append(from + i + 1) }
    starts.replaceSubrange(lo..<past, with: added)
    let delta = inserted.length - removed
    /* each change moves every line after it, and:g makes a change a line: over raw buffers, as each step through a
       class's array checks its access and each handle object was retained, at 20,000 lines 4 s of a:g */
    if delta != 0 {
      let first = lo + added.count
      starts.withUnsafeMutableBufferPointer { b in for k in first..<b.count { b[k] += delta } }
    }
    let c = ChangeDesc(from: from, removed: removed, ins: inserted.length)
    for (_, m) in marks { m.update(c) }
    /* mapPos(o, c, 1, TRACK_AFTER), unrolled */
    handleOffsets?.withUnsafeMutableBufferPointer { b in
      let to = from + removed, end = from + inserted.length
      for k in b.indices where b[k] >= from {
        b[k] = b[k] > to ? b[k] + delta : b[k] < to ? -1 : end
      }
    }
    ranges = ranges.map { mapRange($0, c) }
    selDirty = true
    if let v = virtualSelection { virtualSelection = (v.ranges.map { $0.map { mapRange($0, c) } }, v.main) }
    let op = curOp ?? Operation()
    curOp = op
    if op.changeStart == nil || op.changeStart! > from { op.changeStart = from }
    lastChangeEndOffset = from + inserted.length
    let change = Change(text: text.split("\n"), origin: origin)
    if op.lastChange == nil { op.lastChange = change; op.change = change } else { op.lastChange!.next = change; op.lastChange = change }
    if op.changeHandlers == nil { op.changeHandlers = handlers["change"] }
    if overlay != nil { overlayDirty = true }
  }
  /// The text holds it already, reported as composing, which vim does not record: only the engine hears it.
  package func commit(_ text: String) {
    guard !text.isEmpty else { return }
    let op = curOp ?? Operation()
    curOp = op
    let change = Change(text: text.split("\n"), origin: "+input")
    if op.lastChange == nil { op.lastChange = change; op.change = change } else { op.lastChange!.next = change; op.lastChange = change }
    if op.changeHandlers == nil { op.changeHandlers = handlers["change"] }
  }
  /// [location, length] pairs; a range the same as one kept keeps its direction.
  package func nativeSelection(_ flat: [Int]) {
    let old = ranges
    var rs: [ORange] = []
    var i = 0
    while i + 1 < flat.count {
      let from = flat[i], to = flat[i] + flat[i + 1], k = i / 2
      if k < old.count, rFrom(old[k]) == from, rTo(old[k]) == to { rs.append(old[k]) } else { rs.append(ORange(anchor: from, head: to)) }
      i += 2
    }
    guard !rs.isEmpty else { return }
    let n = normalize(rs, 0)
    ranges = n.ranges
    mainIndex = n.main
    onSelectionChange()
  }
  /// Called by the host once the event is over.
  package func flush() {
    if let op = curOp, !op.isVimOp { onBeforeEndOperation() }
    syncSelection()
    if overlayDirty { highlight() }
    refresh()
  }

  package func onSelectionChange() {
    let op = curOp ?? Operation()
    curOp = op
    if op.cursorActivityHandlers == nil { op.cursorActivityHandlers = handlers["cursorActivity"] }
    op.cursorActivity = true
  }
  @discardableResult
  package func operation<T>(_ fn: () throws -> T) rethrows -> T {
    if curOp == nil { curOp = Operation() }
    curOp!.depth += 1
    defer {
      if let op = curOp {
        op.depth -= 1
        if op.depth == 0 { onBeforeEndOperation() }
      }
    }
    return try fn()
  }
  package func onBeforeEndOperation() {
    var scroll = false
    var asked: (pos: Pos?, margin: Double)?
    if let op = curOp {
      if let change = op.change { op.changeHandlers?.forEach { $0.fn([self, change]) } }
      if op.cursorActivity {
        op.cursorActivityHandlers?.forEach { $0.fn([self, nil]) }
        if op.isVimOp { scroll = true }
      }
      asked = op.scroll
      curOp = nil
    }
    syncSelection()
    if overlayDirty { highlight() }
    if let asked { scrollIntoView(asked.pos.map { clipPos($0) }, asked.margin) }
    if scroll { scrollIntoView() }
  }
  package func moveH(_ increment: Int, _ unit: String) {
    if unit == "char" { let cur = getCursor(); setCursor(cur.line, cur.ch + increment) }
  }
  package func setOption(_ name: String, _ val: OptionValue?) {
    options[name] = val
    if name == "keyMap" { state.keyMap = val?.string }
  }
  package func getOption(_ name: String) -> OptionValue? {
    switch name {
    case "firstLineNumber": return .number(1)
    case "tabSize": return options["tabSize"].flatMap { $0.truthy ? $0 : nil } ?? .number(4)
    case "indentUnit": return options["indentUnit"].flatMap { $0.truthy ? $0 : nil } ?? .number(2)
    case "indentWithTabs": return .bool(options["indentWithTabs"]?.truthy ?? false)
    case "readOnly": return .bool(options["readOnly"]?.truthy ?? false)
    case "keyMap": return .string(state.keyMap ?? "vim")
    default: return options[name]
    }
  }
  package func toggleOverwrite(_ on: Bool) { state.overwrite = on; refresh() }
  package func getTokenTypeAt(_ pos: Pos) -> String { "" }
  package func overWriteSelection(_ text: String) {
    setRanges(ranges.map { r in
      if r.anchor == r.head && r.head < mirror.length && unit(r.head) != 0x0A { return ORange(anchor: r.head, head: r.head + 1) }
      return r
    }, mainIndex)
    replaceSelection(text)
  }

  /* ---------- several selections, as visual block makes ---------- */
  package func isInMultiSelectMode() -> Bool { ranges.count > 1 }
  package func virtualSelectionMode() -> Bool { virtualSelection != nil }
  package func forEachSelection(_ command: () -> Void) {
    virtualSelection = (ranges.map { Optional($0) }, mainIndex)
    var i = 0
    while i < virtualSelection!.ranges.count {
      if let range = virtualSelection!.ranges[i] {
        setRanges([range], 0)
        command()
        virtualSelection!.ranges[i] = ranges.first ?? ORange(anchor: 0, head: 0)
      }
      i += 1
    }
    let v = virtualSelection!
    virtualSelection = nil
    setRanges(v.ranges.compactMap { $0 }, v.main)
  }
  @discardableResult
  package func hardWrap(from: Int, to: Int, column: Int? = nil, allowMerge: Bool = true) -> Int {
    /* tw=1e999 wraps nothing, as in adapter.js */
    let width = getOption("textwidth")?.number ?? 0
    let max = column ?? (width > 0 ? Int(Swift.min(width, Double(Int.max / 2))) : 80)
    var row = min(from, to), endRow = Swift.max(from, to)
    func findSpace(_ line: String, _ max: Int, _ min: Int) -> (start: Int, end: Int)? {
      if line.length < max { return nil }
      let before = line.slice(0, max), after = line.slice(max)
      let spaceAfter = RegExp(lit: "^(?:(\\s+)|(\\S+)(\\s+))").exec(after), spaceBefore = RegExp(lit: "(?:(\\s+)|(\\s+)(\\S+))$").exec(before)
      var start = 0, end = 0
      if let sb = spaceBefore, sb[2] == nil { start = max - sb[1]!.length; end = max }
      if let sa = spaceAfter, sa[2] == nil { if start == 0 { start = max }; end = max + sa[1]!.length }
      if start != 0 { return (start, end) }
      if let sb = spaceBefore, let g = sb[2], sb.index > min { return (sb.index, sb.index + g.length) }
      if let sa = spaceAfter, let g = sa[2] { start = max + g.length; return (start, start + sa[3]!.length) }
      return nil
    }
    while row <= endRow {
      /* past the text (a count's range, vim.js too) a row is empty and nothing happens but the count: skip to its end */
      if row > lastLine() { row = endRow + 1; break }
      let line = getLine(row)
      if line.length > max {
        let indentation = RegExp(lit: "^\\s*").exec(line)?[0] ?? ""
        /* a break inside the indentation would recur for ever: such a line is left long, as vim leaves it */
        if let space = findSpace(line, max, 5), space.end > indentation.length {
          replaceRange("\n" + indentation, Pos(row, space.start), Pos(row, space.end))
        }
        endRow += 1
      } else if allowMerge && RegExp(lit: "\\S").test(line) && row != endRow {
        let nextLine = getLine(row + 1)
        if !nextLine.isEmpty && RegExp(lit: "\\S").test(nextLine) {
          let trimmedLine = line.replace(RegExp(lit: "\\s+$"), ""), trimmedNextLine = nextLine.replace(RegExp(lit: "^\\s+"), "")
          let mergedLine = trimmedLine + " " + trimmedNextLine
          let space = findSpace(mergedLine, max, 5)
          if (space.map { $0.start > trimmedLine.length } ?? false) || mergedLine.length < max {
            replaceRange(" ", Pos(row, trimmedLine.length), Pos(row + 1, nextLine.length - trimmedNextLine.length))
            row -= 1; endRow -= 1
          } else if trimmedLine.length < line.length {
            replaceRange("", Pos(row, trimmedLine.length), Pos(row, line.length))
          }
        }
      }
      row += 1
    }
    return row
  }

  /* ---------- what the host calls ---------- */

  /// As the CodeMirror 6 plugin's handleKey; false sends the key on to the view.
  package func handleKey(_ e: KeyEvent) -> Bool {
    input.listeners["keydown"]?.forEach { $0.fn([e]) }
    guard var vim = state.vim else { return false }
    guard let key = vimEngine.vimKeyFromEvent(e, vim) else { return false }
    if key == "<Esc>" && !vim.insertMode && !vim.visualMode && overlay != nil, let searchState = vim.searchState_ {
      removeOverlay()
      searchState.setOverlay(nil)
    }
    vim.status += key
    var result = vimEngine.multiSelectHandleKey(self, key, "user") ?? false
    vim = vimEngine.maybeInitVimState(self)
    if !result && vim.insertMode && state.overwrite {
      if e.key.length == 1 && e.key != "\n" { result = true; overWriteSelection(e.key) }
      else if e.key == "Backspace" { result = true; Editor.commands["cursorCharLeft"]!(self) }
    }
    /* a view types at one caret: at several (an insert from visual block) the typing is done here */
    if !result && vim.insertMode && ranges.count > 1 && !e.ctrlKey && !e.metaKey {
      if e.key.length == 1 { result = true; replaceSelection(e.key) }
      else if e.key == "Enter" { result = true; replaceSelection("\n") }
      else if e.key == "Tab" { result = true; replaceSelection("\t") }
      else if e.key == "Backspace" || e.key == "Delete" { result = true; Editor.keys[e.key]!(self) }
    }
    if result { signal("vim-keypress", key) }
    flush()
    return result
  }
  /// As the CodeMirror 6 adapter's dialog; true when vim stopped the key.
  package func promptKey(_ type: String, _ e: KeyEvent, _ value: String) -> Bool {
    guard let d = dialog else { return false }
    e.keyCode = e.key == "Enter" ? 13 : e.key == "Escape" ? 27 : 0
    d.input.value = value
    d.input.selectionStart = value.length; d.input.selectionEnd = value.length
    e.target = d.input
    if type == "keydown" {
      if !(d.options.onKeyDown?(e, d.input.value, d.close) ?? false) {
        if e.keyCode == 13 { d.callback?(d.input.value) }
        if e.keyCode == 27 || (d.options.closeOnEnter != false && e.keyCode == 13) { d.close(nil) }
      }
    } else { d.options.onKeyUp?(e, d.input.value, d.close) }
    flush()
    return e.defaultPrevented
  }
  package func refresh() {
    let vim = state.vim, r = mainRange
    var head = r.head, style = "bar"
    if let vim, !vim.insertMode || state.overwrite {
      style = state.overwrite ? "underline" : !vim.status.isEmpty ? "half" : "block"
      if r.anchor < head && (head >= mirror.length || unit(head) != 0x0A) { head -= 1 }
    }
    let status = vim.map { !$0.insertMode ? $0.status : "" } ?? ""
    host.status(mode: modeName, keys: status, cursor: head, style: style)
  }
  package var isPromptOpen: Bool { dialog != nil }
  package var promptValue: String? { dialog?.input.value }
  /// Read by a test as the page's.cm-vim-message.
  package var messageText: String? { (message ?? sticky)?.textContent }

  /* ---------- prompts and messages, shown by the view ---------- */
  private func closeNotification(_ next: (() -> Void)?) {
    state.currentNotificationClose?()
    state.currentNotificationClose = next
  }
  package func openNotification(_ template: Elt, bottom: Bool = false, duration: Double? = nil) -> () -> Void {
    var closed = false, timer = 0
    let duration = duration ?? 5000
    var close: () -> Void = {}
    close = { [weak self, weak template] in
      guard let self, !closed else { return }
      closed = true
      clearTimeout(timer)
      template?.remove()
      if let t = template, self.message === t { self.message = nil; self.host.message("", 0) }
    }
    closeNotification(close)
    wrapper.appendChild(template)
    message = template
    host.message(template.textContent, duration != 0 ? duration : -1)
    if duration != 0 { timer = setTimeout(duration) { close() } }
    return close
  }
  /// A template with no input ("recording @a") is a message that stays until it is closed.
  package func openDialog(_ template: Elt, _ callback: ((String) -> Void)?, _ options: DialogOptions = DialogOptions()) -> (String?) -> Void {
    closeNotification(nil)
    wrapper.appendChild(template)
    guard let input = template.getElementsByTagName("input").first else {
      var gone = false
      sticky = template
      host.message(template.textContent, -1)
      return { [weak self, weak template] _ in
        guard let self, !gone else { return }
        gone = true
        template?.remove()
        if let t = template, self.sticky === t { self.sticky = nil; self.host.message("", 0) }
      }
    }
    var prefix = "", desc = "", seen = false
    func walk(_ n: Elt) {
      for c in n.childNodes {
        if c === input { seen = true; continue }
        if let t = c as? TextNode { if seen { desc += t.data } else { prefix += t.data } }
        else if let e = c as? Elt { walk(e) }
      }
    }
    walk(template)
    let d = Dialog(template: template, input: input, callback: callback, options: options)
    d.close = { [weak self, weak d] newVal in
      guard let self, let d else { return }
      if let newVal {
        d.input.value = newVal
        self.host.setPromptValue(newVal)
        return
      }
      if d.closed { return }
      d.closed = true
      d.template.remove()
      if self.dialog === d { self.dialog = nil; self.state.dialog = nil }
      self.host.closePrompt()
      self.signal("dialog")
      if self.state.dialog == nil { self.focus() }
      d.options.onClose?(d.template)
    }
    if let open = dialog { open.close(nil) }
    input.value = options.value ?? ""
    dialog = d
    state.dialog = template
    host.openPrompt(prefix: prefix, value: input.value, description: desc.trim())
    signal("dialog")
    return d.close
  }

  /* ---------- the constructor's statics ---------- */

  /* undo and redo are the view's; the cursor goes to where the change began, as vim's */
  @discardableResult package func runHistory(_ undo: Bool) -> Bool {
    curOp?.changeStart = nil
    let stepped = undo ? host.undoChange() : host.redoChange()
    if let start = curOp?.changeStart { setRanges([ORange(anchor: start, head: start)], 0) }
    return stepped
  }
  private func lineIndentation(_ offset: Int) -> String {
    let pos = posFromIndex(offset)
    return RegExp(lit: "^[ \\t]*").exec(getLine(pos.line).slice(0, pos.ch))?[0] ?? ""
  }
  private func deleteBy(_ dir: Int) {
    let rs = ranges
    operation {
      for r in rs.reversed() {
        var from = rFrom(r), to = rTo(r)
        if from == to {
          if dir < 0 { from = max(0, from - ((0xDC00...0xDFFF).contains(unit(from - 1)) && from > 1 ? 2 : 1)) }
          else { to = min(mirror.length, to + ((0xD800...0xDBFF).contains(unit(to)) ? 2 : 1)) }
        }
        if from != to { replace(from, to, "") }
      }
    }
  }

  package static let isMac = true
  /// CodeMirror's commands, as far as vim calls them.
  package static var commands: [String: (Editor) -> Void] = [
    "undo": { $0.runHistory(true) },
    "redo": { $0.runHistory(false) },
    /* a new line keeps the indentation of the one it breaks, as CodeMirror 6 does with no language */
    "newlineAndIndent": { cm in cm.replaceSelection("\n" + cm.lineIndentation(cm.mainRange.head)) },
    "cursorCharLeft": { cm in
      let head = cm.mainRange.head
      if cm.posFromIndex(head).ch > 0 { cm.setRanges([ORange(anchor: head - 1, head: head - 1)], 0) }
    },
    "indentAuto": { _ in },
    "toggleLineComment": { _ in },
    "save": { $0.host.save() },
  ]
  /// As vim sends them on (Backspace and Delete at several carets).
  package static let keys: [String: (Editor) -> Void] = [
    "Backspace": { $0.deleteBy(-1) },
    "Delete": { $0.deleteBy(1) },
    "Left": { cm in let h = max(0, cm.mainRange.head - 1); cm.setRanges([ORange(anchor: h, head: h)], 0) },
    "Right": { cm in let h = min(cm.mirror.length, cm.mainRange.head + 1); cm.setRanges([ORange(anchor: h, head: h)], 0) },
  ]
  package static func isWordChar(_ ch: String) -> Bool {
    !ch.isEmpty && wordChar.firstMatch(in: ch, range: NSRange(location: 0, length: ch.length)) != nil
  }
  /// CodeMirror.lookupKey, for vim's insert-mode keys.
  package static func lookupKey(_ key: String, _ handle: ((Editor) -> Void) -> Void) {
    var result = keys[key]
    if result == nil, key.hasPrefix("Arrow") { result = keys[String(key.dropFirst(5))] }
    if let result { handle(result) }
  }
}

/// As CodeMirror's search cursor: backwards, the last match ending before the place.
package final class SearchCursor {
  private let cm: Editor
  private let re: RegExp
  private let firstOffset: Int
  private var last: (from: Int, to: Int, match: RegExpMatch)?
  private var lastPos: (from: Pos, to: Pos, match: RegExpMatch)?
  private var afterEmptyMatch = false

  package init(_ cm: Editor, _ query: RegExp, _ firstOffset: Int) {
    self.cm = cm
    re = query.with(flags: query.flags.replacingOccurrences(of: "g", with: "") + "g")
    self.firstOffset = firstOffset
  }
  private func nextMatch(_ from: Int) -> (Int, Int, RegExpMatch)? {
    guard let m = re.firstMatch(in: cm.buffer, from: from) else { return nil }
    return (m.index, m.end, m)
  }
  private func prevMatch(_ endAt: Int) -> (Int, Int, RegExpMatch)? {
    if endAt < 0 { return nil }
    let hay = cm.getValue().slice(0, endAt)
    var size = 1
    while true {
      let start = max(0, endAt - size * 10000)
      var best: (Int, Int, RegExpMatch)?, lastTo = -1, at = start
      while at <= hay.length, let m = re.firstMatch(hay, from: at), m.index < endAt {
        /* an empty match right where the one before it ended is no match, as CodeMirror 6's RegExpCursor has it */
        if m.end > m.index || m.index > lastTo { best = (m.index, m.end, m) }
        lastTo = m.end
        if m.end == m.index { if m.end >= hay.length { break }; at = m.end + 1 } else { at = m.end }
      }
      if let b = best, start == 0 || b.0 > start + 10 { return b }
      if start == 0 { return nil }
      size += 1
    }
  }
  @discardableResult package func findNext() -> RegExpMatch? { find(false) }
  @discardableResult package func findPrevious() -> RegExpMatch? { find(true) }
  @discardableResult
  package func find(_ back: Bool) -> RegExpMatch? {
    let found: (Int, Int, RegExpMatch)?
    if back { found = prevMatch(last.map { afterEmptyMatch ? $0.to - 1 : $0.from } ?? firstOffset) }
    else { found = nextMatch(last.map { afterEmptyMatch ? $0.to + 1 : $0.to } ?? firstOffset) }
    last = found.map { (from: $0.0, to: $0.1, match: $0.2) }
    lastPos = last.map { (from: cm.posFromIndex($0.from), to: cm.posFromIndex($0.to), match: $0.match) }
    afterEmptyMatch = last.map { $0.from == $0.to } ?? false
    return last?.match
  }
  package func from() -> Pos? { lastPos?.from }
  package func to() -> Pos? { lastPos?.to }
  package func replace(_ text: String) {
    guard let l = last else { return }
    cm.replaceRange(text, cm.posFromIndex(l.from), cm.posFromIndex(l.to))
    last!.to = l.from + text.length
    if lastPos != nil { lastPos!.to = cm.posFromIndex(last!.to) }
  }
  package var match: RegExpMatch? { lastPos?.match }
}

/// CodeMirror 5's StringStream, which the ex command parser reads with.
package final class StringStream {
  package var pos = 0, start = 0
  package let string: String
  package let tabSize: Int
  package var lineStart = 0
  package init(_ string: String, _ tabSize: Int = 8) { self.string = string; self.tabSize = tabSize }
  package func eol() -> Bool { pos >= string.length }
  package func sol() -> Bool { pos == lineStart }
  package func peek() -> String? { string.at(pos) }
  @discardableResult package func next() -> String? {
    guard pos < string.length else { return nil }
    let c = string.charAt(pos); pos += 1; return c
  }
  @discardableResult package func eat(_ match: String) -> String? {
    let ch = string.charAt(pos)
    if !ch.isEmpty && ch == match { pos += 1; return ch }
    return nil
  }
  @discardableResult package func eat(_ match: RegExp) -> String? {
    let ch = string.charAt(pos)
    if !ch.isEmpty && match.test(ch) { pos += 1; return ch }
    return nil
  }
  @discardableResult package func eat(_ match: (String) -> Bool) -> String? {
    let ch = string.charAt(pos)
    if !ch.isEmpty && match(ch) { pos += 1; return ch }
    return nil
  }
  @discardableResult package func eatWhile(_ match: String) -> Bool { let s = pos; while eat(match) != nil {}; return pos > s }
  @discardableResult package func eatWhile(_ match: RegExp) -> Bool { let s = pos; while eat(match) != nil {}; return pos > s }
  @discardableResult package func eatWhile(_ match: (String) -> Bool) -> Bool { let s = pos; while eat(match) != nil {}; return pos > s }
  @discardableResult package func eatSpace() -> Bool {
    let s = pos
    while RegExp(lit: "[\\s\\u00a0]").test(string.charAt(pos)) { pos += 1 }
    return pos > s
  }
  package func skipToEnd() { pos = string.length }
  @discardableResult package func skipTo(_ ch: String) -> Bool {
    let found = string.indexOf(ch, pos)
    if found > -1 { pos = found; return true }
    return false
  }
  package func backUp(_ n: Int) { pos -= n }
  package func column() -> Int { countColumn(string, start, tabSize) }
  package func indentation() -> Int { countColumn(string, (RegExp(lit: "^\\s*").exec(string)?[0] ?? "").length, tabSize) }
  @discardableResult package func match(_ pattern: String, _ consume: Bool = true, _ caseInsensitive: Bool = false) -> Bool {
    let cased: (String) -> String = { caseInsensitive ? $0.lowercased() : $0 }
    if cased(string.substr(pos, pattern.length)) == cased(pattern) {
      if consume { pos += pattern.length }
      return true
    }
    return false
  }
  /// A match only if one starts at the place.
  @discardableResult package func match(_ pattern: RegExp, _ consume: Bool = true) -> RegExpMatch? {
    let rest = string.slice(pos)
    pattern.lastIndex = 0
    guard let m = pattern.global ? pattern.firstMatch(rest, from: 0) : pattern.exec(rest) else { return nil }
    if m.index > 0 { return nil }
    if consume { pos += (m[0] ?? "").length }
    return m
  }
  package func current() -> String { string.slice(start, pos) }
}

private func countColumn(_ string: String, _ end: Int, _ tabSize: Int) -> Int {
  var n = 0
  for i in 0..<min(end, string.length) { n = string.charAt(i) == "\t" ? n + tabSize - (n % tabSize) : n + 1 }
  return n
}

package func escapeForRegExp(_ s: String) -> String {
  s.replace(RegExp(lit: "[-[\\]/{}()*+?.\\\\^$|]", "g"), "\\$&")
}
