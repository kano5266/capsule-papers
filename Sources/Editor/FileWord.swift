/* the file's state as the footer's word, the same in every editor of Capsule's. "● Edited" only in an editor saved by
   hand alone: one that saves itself would say it at every key and take it back a second later. let word =
   FileWord(footer: footer) word.showsEdited = true word.edited = draft word.began(byHand: true) word.done(byHand: true,
   failure: nil) word.updated() word.trashed(mine: false) word.other = ("not parsed: …", TextMark.rose) word.retry = {
   save() } word.vim = false (the hint: click alone) */
import AppKit

@MainActor
package final class FileWord {
  package enum Answer: Equatable { case saved, updated, trashedMine, trashedTheirs }

  private weak var footer: Footer?
  private let bar: VimBar
  /// For an editor saved by hand alone.
  package var showsEdited = false { didSet { show() } }
  package var edited = false { didSet { if edited != oldValue { show() } } }
  package var vim = true { didSet { if vim != oldValue { show() } } }
  /// What the app has to say of its own (a text that does not parse).
  package var other: (word: String, color: NSColor)? { didSet { if other?.word != oldValue?.word || other?.color != oldValue?.color { show() } } }
  package var retry: (() -> Void)?
  /// For an app that hides its footer without vim, to bring it up for a word.
  package var onShow: (() -> Void)?

  /// In the person's words, until a save works.
  package private(set) var failure: String?
  package private(set) var answer: Answer?
  private var saving = false, pending = 0
  private var keys: Any?
  package private(set) var word = ""

  package init(footer: Footer) {
    self.footer = footer
    bar = footer.bar
    footer.onWordClick = { [weak self] in if self?.failure != nil { self?.retry?() } }
  }

  package func began(byHand: Bool) {
    pending += 1
    let mine = pending
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
      guard let self, self.pending == mine else { return }
      self.saving = true; self.show()
    }
  }
  /// `failure` in the person's words, nil when the save worked.
  package func done(byHand: Bool, failure: String?) {
    pending += 1; saving = false
    let again = failure == nil ? answer == .saved && byHand : self.failure != nil && byHand
    self.failure = failure
    if failure == nil, byHand { answer = .saved } else if failure != nil { answer = nil }
    show()
    if again { footer?.blinkWord() }
  }
  /// The file read again as it changed elsewhere, nothing typed here unsaved.
  package func updated() { answer = .updated; show() }
  /// `mine`: the version not kept is the edits typed here.
  package func trashed(mine: Bool) { failure = nil; answer = mine ? .trashedMine : .trashedTheirs; show() }
  package func blink() { footer?.blinkWord() }

  /// false when the Trash would not take it.
  package nonisolated static func toTrash(_ text: String, named name: String) -> Bool {
    let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: dir) }
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let f = dir.appendingPathComponent(name + ".md")
      try Data(text.utf8).write(to: f)
      try fm.trashItem(at: f, resultingItemURL: nil)
      return true
    } catch { NSLog("not put in the Trash: %@", error.localizedDescription); return false }
  }

  private func show() {
    let (w, c): (String, NSColor) = {
      if let failure { return (vim ? String(localized: "Not saved: \(failure) · :w or click to try again") : String(localized: "Not saved: \(failure) · click to try again"), TextMark.rose) }
      switch answer {
      case .saved: return (String(localized: "✓ Saved"), TextMark.green)
      case .updated: return (String(localized: "Updated from disk"), .secondaryLabelColor)
      case .trashedMine: return (String(localized: "Your edits are in the Trash"), .secondaryLabelColor)
      case .trashedTheirs: return (String(localized: "The other version is in the Trash"), .secondaryLabelColor)
      case nil: break
      }
      if saving { return (String(localized: "Saving…"), .secondaryLabelColor) }
      if let other, !other.word.isEmpty { return (other.word, other.color) }
      if showsEdited && edited { return (String(localized: "● Edited"), .secondaryLabelColor) }
      return ("", .secondaryLabelColor)
    }()
    listen(answer != nil)
    guard w != word || c != bar.noteColor else { return }
    word = w
    bar.setNote(w, color: c)
    onShow?()
  }

  /* a key with ⌘ is a command, not typing: ⌘S itself */
  private func listen(_ on: Bool) {
    if on, keys == nil {
      keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
        MainActor.assumeIsolated {
          guard let self, let w = self.footer?.window, e.window === w, !e.modifierFlags.contains(.command) else { return }
          self.answer = nil; self.show()
        }
        return e
      }
    } else if !on, let k = keys { NSEvent.removeMonitor(k); keys = nil }
  }
}
