import AppKit
import SwiftUI
import PapersCore

extension Shelf {
  /* to the library's own Trash, so it can be put back whole on any device; made on the worker. Moving to the Trash and
     restoring are each other's undo: each registers the other as it is asked, so the one run while an undo runs is the
     undo manager's redo; what the other acts on is filled in once the worker has done this one. A file before its
     paper: a paper's folder taken first would take with it a file restored along with it */
  func trash(_ key: String, _ file: String? = nil) { trash([(key, file)]) }
  func trash(_ items: [(key: String, file: String?)], folders: [String] = []) {
    guard !(items.isEmpty && folders.isEmpty) else { return }
    let gone = Handed(Box<[TrashItem]>([]))
    named(items.count + folders.count == 1 ? String(localized: "Move to Trash") : inflected("Move ^[\(items.count + folders.count) Item](inflect: true) to Trash")) { s in
      s.restore(gone.value.items)
    }
    onWorker(Set(items.map(\.key) + folders), { library in
      var moved: [TrashItem] = [], failed: [(what: String, why: String)] = []
      for (key, file) in items.sorted(by: { ($0.file == nil ? 1 : 0) < ($1.file == nil ? 1 : 0) }) {
        do { moved.append(try library.trash(key, file: file)) } catch { failed.append((file ?? key, error.localizedDescription)) }
      }
      for name in folders {
        do { moved.append(try library.trashFolder(name)) } catch { failed.append((name, error.localizedDescription)) }
      }
      return (moved, failed)
    }) { [weak self] result in
      guard let self, case .success(let (moved, failed)) = result else { return }
      gone.value.items = moved
      if !failed.isEmpty { self.notices.fail(String(localized: "Couldn’t move to the Trash"), failed.map { String(localized: "\($0.what) could not be moved to the Trash: \($0.why)") }) }
    }
  }
  /* a paper before its files, which come back into the key it came back under: one taken since gives it another. The
     paper shown once it is back when Move to Trash is undone */
  func restore(_ items: [TrashItem]) {
    guard !items.isEmpty else { return }
    let back = Handed(Box<(papers: [(key: String, file: String?)], folders: [String])>(([], [])))
    let shows = undoManager?.isUndoing == true
    named(String(localized: "Restore")) { s in s.trash(back.value.items.papers, folders: back.value.items.folders) }
    onWorker(nil, { library in
      var papers: [(key: String, file: String?)] = [], folders: [String] = [], failed: [TrashItem] = [], under: [String: String] = [:]
      for t in items.sorted(by: { ($0.kind == .paper ? 0 : 1) < ($1.kind == .paper ? 0 : 1) }) {
        do {
          let k = try library.restore(t, into: t.kind == .file ? under[t.key] : nil)
          switch t.kind {
          case .paper: under[t.key] = k; papers.append((k, nil))
          case .file: papers.append((k, t.file.map { k == t.key ? $0 : $0.replacingOccurrences(of: t.key, with: k) }))
          case .folder: folders.append(k)
          }
        } catch { failed.append(t) }
      }
      return (papers, folders, failed)
    }) { [weak self] result in
      guard let self, case .success(let (papers, folders, failed)) = result else { return }
      back.value.items = (papers, folders)
      if !failed.isEmpty {
        self.notices.fail(String(localized: "Couldn’t restore"), failed.map { t in
          t.kind == .file ? String(localized: "\(t.title) could not be restored: its paper is gone") : String(localized: "\(t.title) could not be restored.")
        })
      }
      if shows, let k = papers.first?.key { self.select(k) }
    }
  }
  func restore(_ row: TrashRow, withFiles: Bool) { restore([row.item] + (withFiles ? (row.children ?? []).map(\.item) : [])) }
  /* the action's name given only as it is first done: an undo or redo keeps the name of what it undoes */
  private func named(_ name: String, _ undo: @escaping @MainActor (Shelf) -> Void) {
    guard let um = undoManager else { return }
    um.registerUndo(withTarget: self) { s in MainActor.assumeIsolated { undo(s) } }
    if !um.isUndoing && !um.isRedoing { um.setActionName(name) }
  }
  func purge(_ row: TrashRow) {
    let items = [row.item] + (row.children ?? []).map(\.item)
    onWorker([], { library in for i in items { try? library.purge(i) } }) { _ in }
  }
  func emptyTrash() { onWorker([], { library in try? library.emptyTrash() }) { _ in } }
  func trashStray(_ name: String) { trash([], folders: [name]) }
  /* ⌘⌫, as the Finder's; while a field is typed in, the keys are the field's (delete to the line's start) */
  func trashChosen() {
    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable { editor.deleteToBeginningOfLine(nil); return }
    trash(chosenItems)
  }


}
