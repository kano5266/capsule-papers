/* the Swift engine in a text view: VimDriver as the view calls an engine, VimHost as the engine calls the view, each
   the same primitive the JavaScript engine is lent (VimTextView's makeHost) */
import AppKit

package final class SwiftVimDriver: VimDriver, VimHost {
  package unowned let view: VimTextView
  package private(set) var editor: Editor!

  package init(view: VimTextView, options: [String: Any]) {
    self.view = view
    var opts: [String: OptionValue] = [:]
    for (k, v) in options {
      if let b = v as? Bool { opts[k] = .bool(b) }
      else if let n = v as? NSNumber { opts[k] = .number(n.doubleValue) }
      else if let s = v as? String { opts[k] = .string(s) }
    }
    _ = SwiftVimDriver.clipboard
    editor = Editor.make(host: self, options: opts)
  }

  private static let clipboard: Void = {
    VimClipboard.write = { text in
      VimTextView.pasteboard.clearContents()
      VimTextView.pasteboard.setString(text, forType: .string)
    }
    VimClipboard.read = { VimTextView.pasteboard.string(forType: .string) ?? "" }
  }()

   // MARK: the view calls the engine

  package static func keyEvent(_ e: [String: Any]) -> KeyEvent {
    KeyEvent(key: e["key"] as? String ?? "", code: e["code"] as? String ?? "", ctrlKey: e["ctrlKey"] as? Bool ?? false,
             altKey: e["altKey"] as? Bool ?? false, metaKey: e["metaKey"] as? Bool ?? false, shiftKey: e["shiftKey"] as? Bool ?? false)
  }
  package func handleKey(_ event: [String: Any]) -> Bool { editor.handleKey(SwiftVimDriver.keyEvent(event)) }
  package func promptKey(_ type: String, _ event: [String: Any], _ value: String) -> Bool {
    editor.promptKey(type, SwiftVimDriver.keyEvent(event), value)
  }
  package func applyChange(_ from: Int, _ removed: Int, _ text: String, _ origin: String) {
    editor.applyChange(from, removed, text, origin.isEmpty ? nil : origin)
  }
  package func commit(_ text: String) { editor.commit(text) }
  package func nativeSelection(_ flat: [Int]) { editor.nativeSelection(flat) }
  package func flush() { editor.flush() }
  package func setCursor(_ line: Int, _ ch: Int) { editor.setCursor(line, ch) }
  package var cursor: (line: Int, ch: Int) { let p = editor.getCursor(); return (p.line, p.ch) }
  package var engineEditor: AnyObject { editor }
  package var uncaughtError: String? { nil }
  package func clearError() {}
  package var followsVim: Bool { true }
  package func ex(_ command: String) { Vim.shared.handleEx(editor, command) }

   // MARK: the engine calls the view

  package func text() -> String { view.string }
  package func replace(_ from: Int, _ to: Int, _ text: String) { view.engineReplace(from, to, text) }
  package func setSelections(_ flat: [Int], _ primary: Int) { view.engineSelect(flat, primary) }
  package func coords(_ offset: Int) -> (left: Double, top: Double, bottom: Double) {
    let r = view.caretRect(offset)
    return (Double(r.minX), Double(r.minY), Double(r.maxY))
  }
  package func offsetAt(_ x: Double, _ y: Double) -> Int { view.offset(at: NSPoint(x: x, y: y)) }
  package func defaultLineHeight() -> Double { Double(view.textLineHeight) }
  package func scrollInfo() -> [Double] { view.scrollInfo() }
  package func scrollTo(_ x: Double?, _ y: Double?) { view.engineScroll(x ?? .nan, y ?? .nan) }
  package func scrollToOffset(_ offset: Int, _ margin: Double) {
    view.engine { view.reveal(range: NSRange(location: offset, length: 0), margin: CGFloat(margin)) }
  }
  package func undoChange() -> Bool { view.engine { view.vimUndo.step(undo: true) } }
  package func redoChange() -> Bool { view.engine { view.vimUndo.step(undo: false) } }
  package func highlight(_ flat: [Int]) { view.highlightMatches(flat) }
  package func openPrompt(prefix: String, value: String, description: String) {
    view.chrome?.vimOpenPrompt(prefix: prefix, value: value, description: description)
  }
  package func setPromptValue(_ value: String) { view.chrome?.vimSetPromptValue(value) }
  package func closePrompt() { view.chrome?.vimClosePrompt() }
  package func message(_ text: String, _ duration: Double) { view.chrome?.vimMessage(text, duration: duration) }
  package func status(mode: String, keys: String, cursor: Int, style: String) {
    view.engineStatus(mode: mode, keys: keys, cursor: cursor, style: style)
  }
  package func setSize(_ width: Double?, _ height: Double?) { view.engineSetSize(width ?? .nan, height ?? .nan) }
  package func save() { view.chrome?.vimSave() }
  package func focus() { view.engineFocus() }
}
