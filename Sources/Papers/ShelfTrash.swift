import AppKit
import SwiftUI
import PapersCore

extension Shelf {
  /* to the library's own Trash, so it can be put back whole on any device */
  func trash(_ key: String, _ file: String? = nil) { trash([(key, file)]) }
  func trash(_ items: [(key: String, file: String?)]) {
    var gone: [TrashItem] = []
    for (key, file) in items {
      do { gone.append(try library.trash(key, file: file)) } catch { notice = String(localized: "\(file ?? key) could not be moved to the Trash: \(error.localizedDescription)") }
    }
    reload()
    guard !gone.isEmpty, let um = undoManager else { return }
    um.registerUndo(withTarget: self) { s in
      /* redone, what came back goes again under the key it came back with: one taken since gives it another */
      var back: [(key: String, file: String?)] = []
      for t in gone.sorted(by: { ($0.kind == .paper ? 0 : 1) < ($1.kind == .paper ? 0 : 1) }) {
        guard let under = try? s.library.restore(t) else { continue }
        back.append((under, t.file.map { under == t.key ? $0 : $0.replacingOccurrences(of: t.key, with: under) }))
      }
      s.reload()
      if let k = back.first?.key { s.select(k) }
      s.trashAgain(back)
    }
    um.setActionName(gone.count == 1 ? String(localized: "Move to Trash") : inflected("Move ^[\(gone.count) Item](inflect: true) to Trash"))
  }
  /* redo: registered while an undo runs, so the undo manager takes it as the redo */
  func trashAgain(_ items: [(key: String, file: String?)]) {
    guard let um = undoManager else { return }
    um.registerUndo(withTarget: self) { s in s.trash(items) }
  }
  func restore(_ row: TrashRow, withFiles: Bool) {
    guard let key = restore(row.item) else { return }
    if withFiles { for f in row.children ?? [] { try? library.restore(f.item, into: key) } }
    reload()
  }
  func purge(_ row: TrashRow) {
    for i in [row.item] + (row.children ?? []).map(\.item) { try? library.purge(i) }
    reload()
  }
  @discardableResult func restore(_ item: TrashItem) -> String? {
    defer { reload() }
    do { return try library.restore(item) } catch {
      notice = item.kind == .file ? String(localized: "\(item.title) could not be restored: its paper is gone") : String(localized: "\(item.title) could not be restored.")
      return nil
    }
  }
  func emptyTrash() { try? library.emptyTrash(); reload() }
  func trashStray(_ name: String) {
    try? library.trashFolder(name)
    reload()
  }
  /* ⌘⌫, as the Finder's; while a field is typed in, the keys are the field's (delete to the line's start) */
  func trashChosen() {
    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable { editor.deleteToBeginningOfLine(nil); return }
    trash(chosenItems)
  }

  struct AddResult: Identifiable { let id = UUID(); let text: String; let ok: Bool; var published = false }

}
