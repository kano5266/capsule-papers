/* Papers' commands in the registry the Mac apps share; LibraryCommands places them in the menu bar by id, and the
   palette offers the same */
import AppKit
import PapersCore
import CommonRules

@MainActor enum PaperCommands {
  typealias C = AppCommands.Command
  private static var shelf: Shelf? { Libraries.current?.shelf }
  private static var window: WindowActions? { WindowActions.current }
  private static var chosen: [String] { shelf?.chosen ?? [] }
  /* nil unless a paper is read in a tab; its commands are Proof's */
  private static var reader: ReaderPanel? { guard let t = shelf?.tabs, t.shown != nil else { return nil }; return t.panel }

  static func register() {
    let c = AppCommands.shared
    c.addStandard("Papers")
    c.add(C(id: "app.updates", title: "Check for Updates…", menu: "Papers", run: { _ in SparkleUpdates.shared.checkByHand() }))
    /* a note's task boxes, beside what the accessibility tree holds */
    c.add(AppCommands.hintsCommand)
    let h = Hints.shared
    h.sources = [{ v in (v as? LiveTextView)?.taskBoxesShown().map { b in Hints.Target(frame: b.rect, kind: .control, name: "task") { _ in b.tick() } } }]
    h.install()
    let has = { !chosen.isEmpty }
    let inWindow = { window != nil }
    /* View */
    c.add(C(id: "view.sidebar", title: "Hide Sidebar", key: "s", mods: [.command, .control], menu: "View",
            label: { shelf?.sidebar == false ? String(localized: "Show Sidebar") : String(localized: "Hide Sidebar") }, when: { shelf != nil }, run: { _ in shelf?.toggleSidebar() }))
    c.add(C(id: "view.inspector", title: "Hide Inspector", key: "i", mods: [.command, .option], menu: "View",
            label: { shelf?.panel == true ? String(localized: "Hide Inspector") : String(localized: "Show Inspector") }, when: { shelf != nil }, run: { _ in shelf?.togglePanel() }))
    c.add(C(id: "view.info", title: "Info", key: "1", mods: [.command, .option], menu: "View", when: inWindow, agent: .shows,
            run: { a in if a == nil { window?.showPage(.info) } else { window?.openPage(.info) } }))
    c.add(C(id: "view.note", title: LocalizedStringResource("Note", comment: "a paper's note"), key: "2", mods: [.command, .option], menu: "View", when: inWindow, agent: .shows,
            run: { a in if a == nil { window?.showPage(.note) } else { window?.openPage(.note) } }))
    c.add(C(id: "view.chat", title: "Chat", key: "3", mods: [.command, .option], menu: "View", when: { inWindow() && ChatSwitch.shared.on }, agent: .shows,
            run: { a in if a == nil { window?.showPage(.chat) } else { window?.openPage(.chat) } }))
    /* File */
    c.add(C(id: "file.addPapers", title: "Add Papers…", key: "n", menu: "File", when: inWindow, run: { _ in window?.addPapers() }))
    c.add(C(id: "file.newTag", title: "New Tag…", menu: "File", when: inWindow, run: { _ in window?.newTag() }))
    c.add(C(id: "file.reopenTab", title: "Reopen Closed Tab", key: "t", mods: [.command, .shift], menu: "File",
            when: { window != nil && shelf?.tabs.canReopen == true }, agent: .shows, run: { _ in shelf?.tabs.reopen() }))
    c.add(C(id: "file.quickLook", title: "Quick Look", key: "y", menu: "File", offered: { QuickLook.shared.canToggle }, run: { _ in QuickLook.shared.toggle() }))
    c.add(C(id: "file.emptyTrash", title: "Empty Trash…", key: "\u{8}", mods: [.command, .shift], menu: "File",
            when: { window != nil && shelf?.trashed.isEmpty == false }, run: { _ in window?.emptyTrash() }))
    /* Go: a list the sidebar does not show */
    c.add(C(id: "go.retracted", title: "Retracted Papers", menu: "Go", when: { window != nil && (shelf?.catalog.listCounts[.retracted] ?? 0) > 0 },
            agent: .shows, run: { _ in window?.openList(.retracted) }))
    c.add(C(id: "go.list", title: "Go to List", palette: false, when: inWindow, agent: .shows,
            argument: "all, recent, starred, noPDF, untagged, people, trash, or tag:NAME for a tag's papers",
            run: { a in if let p = a.flatMap(Place.init(rawValue:)) { window?.openList(p) } }))
    /* Edit */
    c.add(C(id: "edit.copyCitation", title: "Copy Citation", key: "c", mods: [.command, .option, .shift], menu: "Edit", when: has, run: { _ in shelf?.copyCitation() }))
    c.add(C(id: "edit.copyReference", title: "Copy Reference", key: "c", mods: [.command, .shift], menu: "Edit", when: has, run: { _ in shelf?.copyReference() }))
    c.add(C(id: "edit.copyBibTeX", title: "Copy BibTeX", key: "b", mods: [.command, .shift], menu: "Edit", when: has, run: { _ in shelf?.copyBibTeX() }))
    c.add(C(id: "edit.copyPandoc", title: "Copy [@key]", menu: "Edit", when: has, run: { _ in shelf?.copyPandoc() }))
    /* the Finder's Copy as Pathname, at its key */
    c.add(C(id: "edit.copyPath", title: "Copy Path", key: "c", mods: [.command, .option], menu: "Edit", when: has, run: { _ in if let s = shelf { s.copyPaths(s.chosenRows) } }))
    c.add(C(id: "edit.find", title: "Find", key: "f", menu: "Edit", when: inWindow,
            run: { _ in if let f = TextFind.focused { f.open() } else if let r = reader { r.askSearch() } else { window?.find() } }))
    /* only where there are words to find again: a note's find, or the reader's search with words in it */
    let findsAgain = { window != nil && (TextFind.focused != nil || reader?.model.query.isEmpty == false) }
    c.add(C(id: "edit.findNext", title: "Find Next", key: "g", menu: "Edit", when: inWindow, offered: findsAgain, run: { _ in if let f = TextFind.focused { f.step(1) } else { reader?.findNext() } }))
    c.add(C(id: "edit.findPrevious", title: "Find Previous", key: "g", mods: [.command, .shift], menu: "Edit", when: inWindow, offered: findsAgain,
            run: { _ in if let f = TextFind.focused { f.step(-1) } else { reader?.findPrevious() } }))
    /* the reader's, Proof's list, some without their keys: ⌘⌫ here is Move to Trash, and on a mark picked in the page
       the reader takes ⌘⌫ itself (Reader.performKeyEquivalent) */
    for r in ReaderCommandList.make(front: { window != nil ? reader : nil }, allKeys: false, liveMenus: false) { c.add(r) }
    /* Paper */
    c.add(C(id: "paper.open", title: LocalizedStringResource("Open", comment: "verb: open the paper"), key: "o", menu: "Paper", when: { chosen.contains { shelf?.opened($0) != nil } }, agent: .shows, onChosen: true, run: { _ in for k in chosen { shelf?.open(k) } }))
    c.add(C(id: "paper.openOriginal", title: "Open Original", menu: "Paper", when: { original() != nil },
            run: { _ in if let (k, f) = original() { shelf?.openOriginal(k, f) } }))
    c.add(C(id: "paper.reveal", title: "Show in Finder", key: "r", mods: [.command, .shift], menu: "Paper", when: has, run: { _ in shelf?.reveal(chosen) }))
    c.add(C(id: "paper.star", title: LocalizedStringResource("Star", comment: "verb"), key: "l", mods: [.command, .shift], menu: "Paper",
            label: { guard let s = shelf else { return String(localized: "Star", comment: "verb") }; return s.starred(s.chosenStars) ? String(localized: "Unstar") : String(localized: "Star", comment: "verb") },
            when: { shelf?.chosenStars.isEmpty == false }, agent: .quiet, argument: "on or off", onChosen: true,
            run: { a in if let s = shelf { if let a { s.setStar(s.chosenStars, a != "off") } else { s.toggleStar(s.chosenStars) } } }))
    for (id, r) in [("paper.toRead", Reading?.some(.toRead)), ("paper.read", .some(.read)), ("paper.noReading", nil)] {
      c.add(C(id: id, title: r?.name ?? "None", also: ["reading"], menu: "Paper › Reading Status",
              checked: { shelf?.reading(chosen, is: r) ?? false }, when: has, agent: .quiet, onChosen: true, run: { _ in shelf?.setReading(chosen, r) }))
    }
    c.add(C(id: "paper.completeNames", title: "Complete Author Names", menu: "Paper",
            when: { shelf?.withInitials(chosen).isEmpty == false }, agent: .quiet, onChosen: true, run: { _ in shelf?.completeNames(chosen) }))
    c.add(C(id: "paper.findPDF", title: "Find PDF", menu: "Paper",
            when: { chosen.contains { shelf?.paper($0) != nil } }, agent: .quiet, onChosen: true, run: { _ in shelf?.findPDFs(chosen) }))
    c.add(C(id: "paper.merge", title: "Merge Papers…", menu: "Paper", when: { chosen.count > 1 }, run: { _ in shelf?.merge(chosen) }))
    /* ⌘⌫ while a paper is read is the reader's Delete Mark */
    c.add(C(id: "paper.trash", title: "Move to Trash", key: "\u{8}", menu: "Paper", when: { has() && reader == nil }, agent: .asks, onChosen: true,
            run: { _ in shelf?.trashChosen() }))
    c.add(C(id: "paper.select", title: "Show in Library", palette: false, when: { has() && window != nil }, agent: .shows, onChosen: true,
            run: { _ in shelf?.show(.papers(chosen)) }))
    for (id, on) in [("paper.tag", true), ("paper.untag", false)] {
      c.add(C(id: id, title: on ? "Tag" : "Remove Tag", palette: false, when: has, agent: .quiet, argument: "the tag", onChosen: true,
              run: { a in let t = TagName.clean(a ?? ""); if !t.isEmpty { shelf?.setTag(t, on) } }))
    }
    /* the palette's alone: an id added as pasting it adds it */
    c.add(C(id: "paper.addArxiv", title: "Add arXiv …", stem: "", parse: AppCommands.capture(#"^(?:add )?(?:arxiv:?\s*)?(\d{4}\.\d{4,5}(?:v\d+)?)$"#),
            when: inWindow, agent: .quiet, argument: "the arXiv id", run: { id in if let id { window?.addGiven(id) } }))
    c.add(C(id: "paper.addDOI", title: "Add DOI …", stem: "", parse: AppCommands.capture(#"^(?:add )?(?:doi:?\s*)?(10\.\d{4,9}/\S+)$"#),
            when: inWindow, agent: .quiet, argument: "the DOI", run: { id in if let id { window?.addGiven(id) } }))

    Palette.shared.placeholder = "Search commands and papers"
    c.extra = {
      guard let s = shelf, !chosen.isEmpty else { return [] }
      return s.allTags.map { t in
        let on = s.chosenAllHave(t)
        return AppCommands.Offer(id: "tag:" + t, title: on ? String(localized: "Remove Tag \(t)") : String(localized: "Tag \(t)", comment: "verb: put the tag on the papers chosen"), detail: String(localized: "Paper › Tags"), kind: .command) { s.toggleTag(t) }
      }
    }
    c.documents = {
      guard let s = shelf else { return [] }
      return s.papers.map { p in
        let who = p.authors.first.map { $0.split(separator: " ").last.map(String.init) ?? $0 } ?? ""
        return AppCommands.Offer(id: "paper:" + p.key, title: p.title, detail: [who, p.year].filter { !$0.isEmpty }.joined(separator: " "), kind: .document) {
          s.select(p.key); s.open(p.key)
        }
      }
    }
    c.settings = { AppCommands.Offer.general() }
  }

  private static func original() -> (String, String)? {
    guard chosen.count == 1, let p = shelf?.paper(chosen[0]), let f = p.mainDocument, p.originals.contains(Documents.original(of: f)) else { return nil }
    return (p.key, f)
  }

}
