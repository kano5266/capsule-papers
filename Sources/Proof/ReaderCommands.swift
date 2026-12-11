// What the menus ask of a reader, and the reader's commands Proof's menu bar (Proof.swift) and Papers' are both made
// from.
import AppKit

extension ReaderPanel {
    func findNext() { reader.pdf.step(1) }
    func findPrevious() { reader.pdf.step(-1) }
    /// Tools › Annotate, Preview's items and keys.
    func highlightText() { reader.markSelection(.highlight) }
    func underlineText() { reader.markSelection(.underline) }
    func addNote() { reader.markSelection(reader.bar.kind.subtype, note: true) }
    func deleteMark() { reader.deleteMarkCommand() }
    func zoomIn() { if reader.diffShown { reader.diff?.zoom(1.25) } else { reader.pdf.zoom(in: true) } }
    func zoomOut() { if reader.diffShown { reader.diff?.zoom(1 / 1.25) } else { reader.pdf.zoom(in: false) } }
    func fitWidth() { if reader.diffShown { reader.diff?.zoom(nil) } else { reader.pdf.fitWidth() } }
    func wholePage() { reader.pdf.wholePage() }
    func darkPage() { reader.toggleInvert() }
    func goBack() { reader.pdf.jump(back: true) }
    func goForward() { reader.pdf.jump(back: false) }
    func firstPage() { toEnd(false) }
    func lastPage() { toEnd(true) }
    /// A jump for Back only when the page moved: one recorded where the page already was made the next Back land there.
    private func toEnd(_ end: Bool) {
        let from = reader.pdf.readingPlace
        reader.pdf.scrollToEnd(end)
        if let from, let now = reader.pdf.readingPlace, abs(now.line - from.line) >= 1 { reader.pdf.markJump(from: from) }
    }
    func stepPage(_ by: Int) {
        guard let (n, count) = reader.pdf.shownPage, (1...count).contains(n + by) else { return }
        reader.pdf.goToPage(n + by, markingJump: false)
    }
    /// Opt+Cmd+G.
    func goToPage() {
        guard let d = reader.pdf.document, let window = reader.view.window else { return }
        let ask = NSAlert(); ask.messageText = String(localized: "Go to Page")
        ask.informativeText = String(localized: "1 to \(d.pageCount)", comment: "Go to Page: the page numbers there are")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        field.stringValue = reader.pdf.shownPage.map { String($0.0) } ?? ""
        ask.accessoryView = field; ask.addButton(withTitle: String(localized: "Go", comment: "Go to Page: the button")); ask.addButton(withTitle: String(localized: "Cancel"))
        ask.window.initialFirstResponder = field
        ask.beginSheetModal(for: window) { [weak self] answer in
            guard let self else { return }
            if answer == .alertFirstButtonReturn, let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces)) { self.reader.pdf.goToPage(n) }
            window.makeFirstResponder(self.reader.pdf)
        }
    }
}

/// The reader's commands, one list for Proof's menu bar and Papers': each acts on `front`, the reader shown.
/// `liveMenus`: AppKit's menus, which ask each item whether it applies as they open (Proof's); a SwiftUI menu bar is
/// not told of a PDF's selection or a picked mark, so there those conditions are the palette's alone. `allKeys` gives
/// the keys of the commands Papers takes without them: ⌥⌘2 to ⌥⌘4 and ⌘⌫ are its own commands' there, and Print's ⇧⌘P
/// in Papers' SwiftUI File menu took ⌘P from the palette.
@MainActor enum ReaderCommandList {
    typealias C = AppCommands.Command
    static func make(front: @escaping () -> ReaderPanel?, allKeys: Bool, liveMenus: Bool) -> [C] {
        let shown = { front() != nil }
        let marking = { front()?.model.canMark == true }
        let selected = { (front()?.reader.pdf.currentSelection?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        func c(_ id: String, _ title: LocalizedStringResource, _ menu: LocalizedStringResource, key: String = "", mods: NSEvent.ModifierFlags = .command,
               own: Bool = false, when: (() -> Bool)? = nil, offered: (() -> Bool)? = nil, label: (() -> String)? = nil, checked: (() -> Bool)? = nil,
               _ run: @escaping (ReaderPanel) -> Void) -> C {
            let applies = when ?? shown
            return C(id: id, title: title, key: own && !allKeys ? "" : key, mods: mods, menu: menu, label: label, checked: checked,
                     when: liveMenus ? { applies() && (offered?() ?? true) } : applies, offered: liveMenus ? nil : offered,
                     run: { _ in if let r = front() { run(r) } })
        }
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)), down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        var out: [C] = [
            c("file.print", "Print…", "File", key: "p", mods: [.shift, .command], own: true) { $0.reader.pdf.print(with: NSPrintInfo.shared, autoRotate: true) },
            c("edit.deleteMark", "Delete Mark", "Edit", key: "\u{8}", own: true,
              // in a text being typed ⌘⌫ deletes to the line's start through the command, so it is live there where it has its key
              offered: { front()?.reader.pickedMark != nil || allKeys && (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable == true }) { $0.deleteMark() },
            // the sidebar's three as Preview's View menu has them
            c("view.thumbnails", "Thumbnails", "View", key: "2", mods: [.option, .command], own: true) { $0.showPane(.pages) },
            c("view.contents", "Table of Contents", "View", key: "3", mods: [.option, .command], own: true) { $0.showPane(.contents) },
            c("view.marks", "Highlights and Notes", "View", key: "4", mods: [.option, .command], own: true) { $0.showPane(.marks) },
            // Preview's key for its Markup toolbar
            c("view.markup", "Show Markup Tools", "View", key: "a", mods: [.shift, .command], own: true, when: marking,
              label: { front()?.model.railOpen == true ? String(localized: "Hide Markup Tools") : String(localized: "Show Markup Tools") }) { $0.model.toggleRail() },
            c("view.zoomIn", "Zoom In", "View", key: "=") { $0.zoomIn() },
            c("view.zoomOut", "Zoom Out", "View", key: "-") { $0.zoomOut() },
            c("view.fitWidth", "Fit Width", "View", key: "0") { $0.fitWidth() },
            c("view.wholePage", "Whole Page", "View") { $0.wholePage() },
            c("view.darkPage", "Dark Page", "View") { $0.darkPage() },
            c("view.vimKeys", "Vim Keys", "View", when: { true }, checked: { VimKeys.on }) { _ in UserDefaults.standard.set(!VimKeys.on, forKey: "vimKeys") },
            c("view.markMentions", "Mark Links and References", "View", when: { true }, checked: { Signs.marking }) { _ in
                UserDefaults.standard.set(!Signs.marking, forKey: "markMentions")
            },
            // Safari's and Preview's keys
            c("go.back", "Back", "Go", key: "[") { $0.goBack() },
            c("go.forward", "Forward", "Go", key: "]") { $0.goForward() },
            // from the page shown: PDFKit's own steps go from its currentPage, which it moves only on its own
            // navigation, never when the reader scrolls (after Last Page it stayed on page 1 with page 3 shown)
            c("go.previousPage", "Previous Page", "Go", key: up, mods: [.option]) { $0.stepPage(-1) },
            c("go.nextPage", "Next Page", "Go", key: down, mods: [.option]) { $0.stepPage(1) },
            c("go.firstPage", "First Page", "Go") { $0.firstPage() },
            c("go.lastPage", "Last Page", "Go") { $0.lastPage() },
            c("go.page", "Go to Page…", "Go", key: "g", mods: [.option, .command]) { $0.goToPage() },
            // Preview's items and keys
            c("annotate.highlight", "Highlight Text", "Tools › Annotate", key: "h", mods: [.control, .command], offered: selected) { $0.highlightText() },
            c("annotate.underline", "Underline Text", "Tools › Annotate", key: "u", mods: [.control, .command], offered: selected) { $0.underlineText() },
            c("annotate.note", "Note", "Tools › Annotate", key: "n", mods: [.control, .command], offered: selected) { $0.addNote() },
            // the page turned, Preview's items and keys
            c("tools.rotateLeft", "Rotate Left", "Tools", key: "l", own: true) { $0.reader.rotate(by: -90) },
            c("tools.rotateRight", "Rotate Right", "Tools", key: "r", own: true) { $0.reader.rotate(by: 90) },
        ]
        for t in Tool.allCases {
            out.append(c("tool.\(t.rawValue)", t.title, "Tools › Annotate", when: marking, checked: { front()?.model.tool == t }) { r in
                if !r.model.railOpen { r.model.railOpen = true }
                r.reader.setTool(r.model.tool == t ? nil : t)
            })
        }
        return out
    }
}
