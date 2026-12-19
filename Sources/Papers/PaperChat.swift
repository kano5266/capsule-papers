/* a paper's Chat: the frame's chat, the person's Claude Code run in the paper's folder, which holds its PDF, its.bib
   and the note */
import Combine
import PDFKit
import SwiftUI
import PapersCore
import ProofCore
import CommonPDF

/* the Dock's count, made again whenever the replies or the library change, never kept as a count of its own */
@MainActor enum PapersBadge {
  private static var watch: AnyCancellable?
  private static let papersMoved = PassthroughSubject<Void, Never>()
  /* the papers held: the catalog is made again whenever they change */
  private static func track(_ shelf: Shelf) {
    withObservationTracking { _ = shelf.catalog } onChange: { [weak shelf] in
      Task { @MainActor in papersMoved.send(); if let shelf { track(shelf) } }
    }
  }
  static func follow(_ shelf: Shelf) {
    track(shelf)
    watch = ChatUnread.shared.$docs.map { _ in () }.merge(with: papersMoved)
      .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
      .sink { [weak shelf] in
        MainActor.assumeIsolated {
          guard let shelf else { return }
          ChatUnread.badge(ChatUnread.shared.docs.filter { $0.hasPrefix("paper:") && shelf.paper(String($0.dropFirst(6))) != nil }.count)
        }
      }
    ChatUnread.badge(ChatUnread.shared.docs.filter { $0.hasPrefix("paper:") && shelf.paper(String($0.dropFirst(6))) != nil }.count)
  }
}

/* kept while the app runs: switching papers and back finds the conversation as it was */
@MainActor enum PaperChats {
  private static var chats: [URL: Chat] = [:]
  /* the note as it was before each question (nil inside: there was none), kept here: kept in the view, a write from the
     chat's call did not stay */
  static var before: [UUID: String?] = [:]
  private static var pdfs: [URL: String?] = [:]
  /* the agent is told the PDF's name, which changes with its role (Use As Preprint); a card opening sends it again */
  static func chat(_ shelf: Shelf, _ key: String) -> Chat {
    let folder = shelf.url(key, Documents.note(key)).deletingLastPathComponent(), pdf = shelf.paper(key)?.mainDocument
    let c = chats[folder] ?? Chat(doc: "paper:" + folder.lastPathComponent, folder: folder)   /* the paper's, the same in Proof (ProofChat.swift) */
    chats[folder] = c
    let key = folder.lastPathComponent
    c.looking = { PaperActions.looking(chat: key) }
    guard pdfs[folder] != .some(pdf) else { return c }
    pdfs[folder] = .some(pdf)
    c.asPaper(pdf: pdf)
    c.servers["papers"] = PaperTools.address(paper: folder.lastPathComponent)
    c.standing = (c.standing ?? "") + Chat.checking
    return c
  }

  /* Papers' reader lights the cited words on their page when the paper's tab is open; when it is not, a card shows the
     cited lines (ChatCiteCard) and a click on it opens the tab. Proof lights them when it is the app chosen for PDFs
     (its cite request); any other app cannot be told a place, so a card shows them and a click on it opens the PDF
     there. */
  static func cites(_ shelf: Shelf, _ key: String) -> ChatCites {
    func pdf(_ c: ChatCite) -> URL? { shelf.opened(c.paper ?? key).flatMap { $0.pathExtension.lowercased() == "pdf" ? $0 : nil } }
    let library = AgentsSocket.real(shelf.url(key, Documents.note(key)).deletingLastPathComponent().deletingLastPathComponent().path) + "/"
    let open: (ChatCite) -> Void = { c in
      guard let u = pdf(c) else { NSSound.beep(); return }
      if Prefs.pdfInPapers {
        let k = c.paper ?? key, tab = { shelf.open(k, cite: c) }
        if c.wholePage || shelf.tabs.tabs.contains(where: { $0.id == u.standardizedFileURL })
            || !ChatCiteCard.show(c, in: u, night: shelf.tabs.panel?.reader.inverted ?? false, open: tab) { tab() }
        return
      }
      let proof = URL(fileURLWithPath: "/Applications/Proof.app")
      let chosen = Prefs.pdfApp
      guard FileManager.default.fileExists(atPath: proof.path), chosen == nil || chosen?.standardizedFileURL == proof.standardizedFileURL else {
        if c.wholePage || !ChatCiteCard.show(c, in: u, night: shelf.tabs.panel?.reader.inverted ?? false, open: { shelf.openFile(u) }) { shelf.openFile(u) }
        return
      }
      let p = Process()
      p.executableURL = proof.appendingPathComponent("Contents/MacOS/Proof")
      p.arguments = ["cite", u.path, String(c.page), c.quoted ? "1" : "0", c.words]
      if (try? p.run()) == nil { shelf.openFile(u) }
    }
    return ChatCites(found: { c in
      guard let u = pdf(c) else { return false }
      return CiteChecks.shared.found(c, in: u)
    }, open: open, file: { u in
      /* a file of a paper's folder opens the paper */
      let path = AgentsSocket.real(u.path)
      guard path.hasPrefix(library), let k = path.dropFirst(library.count).split(separator: "/").first.map(String.init),
            shelf.paper(k) != nil else { return false }
      open(ChatCite(words: "p. 1", quoted: false, paper: k, page: 1))
      return true
    })
  }
}

/* a Chat citation's lines on a floating card under the click, the card of Proof's citations: for a PDF app that cannot
   be told a place. A click on the card opens the PDF there; any other click, a key, a scroll or the window's change
   takes it away. The lines are found and drawn off the main thread, on a document of their own. */
@MainActor enum ChatCiteCard {
  private static var popup: CitePopup?
  private static var monitor: Any?
  private static var observers: [NSObjectProtocol] = []
  private static let queue = DispatchQueue(label: "capsule.chatcite", qos: .userInitiated)

  /// false when the click is not known (no mouse event in a window): the caller opens the PDF instead
  static func show(_ c: ChatCite, in pdf: URL, night: Bool, open: @escaping () -> Void) -> Bool {
    var clicked = NSApp.currentEvent.flatMap { e in [.leftMouseUp, .leftMouseDown].contains(e.type) ? e.window.map { ($0, e.locationInWindow) } : nil }
    guard let (window, at) = clicked, let content = window.contentView else { return false }
    hide()
    let line: CGFloat = 18
    let anchor = NSRect(x: at.x, y: at.y - line / 2, width: 0, height: line)
    let room = content.convert(content.bounds, to: nil).insetBy(dx: 8, dy: 8)
    let fit = room.width - 2 * (CitePopup.margin + Frame.floatingInset), backing = window.backingScaleFactor
    queue.async {
      let found: (NSImage, CGSize, [CGRect], String)? = {
        guard let doc = SpaceWidths.document(at: pdf), let sel = Quotes.find(c, in: doc).first, let page = sel.pages.first else { return nil }
        let lines = sel.selectionsByLine().filter { $0.pages.first == page }.map { $0.bounds(for: page) }
        guard !lines.isEmpty else { return nil }
        let box = CiteSearch.shown(lines, on: page).insetBy(dx: -3, dy: -2)
        let k = min(1, fit / max(box.width, 1))
        guard let d = CiteSearch.draw(lines, in: box, on: page, scale: k, backing: backing, inverted: night) else { return nil }
        return (d.image, d.size, d.tints, page.label ?? "\(doc.index(for: page) + 1)")
      }()
      DispatchQueue.main.async {
        guard let (image, size, marks, label) = found else { open(); return }
        let card = CGSize(width: size.width + 2 * Frame.floatingInset, height: size.height + 2 * Frame.floatingInset + Frame.captionHeight + Frame.captionGap)
        let placed = FloatingCard<EmptyView>.place(card, by: anchor, in: room)
        let p = CitePopup()
        p.frame = content.convert(placed.frame.insetBy(dx: -CitePopup.margin, dy: -CitePopup.margin), from: nil)
        p.from = content.convert(anchor, from: nil)
        p.onClick = { hide(); open() }
        content.addSubview(p, positioned: .above, relativeTo: nil)
        p.model.night = night
        p.show(image, size: size, marks: marks, page: label, pageOnTop: placed.over)
        popup = p
        watch(window, p)
      }
    }
    return true
  }

  private static func watch(_ window: NSWindow, _ p: CitePopup) {
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { e in
      if e.type == .leftMouseDown, e.window === window, p.card.contains(p.superview?.convert(e.locationInWindow, from: nil) ?? .zero) { return e }
      hide()
      return e.type == .keyDown && e.keyCode == 53 ? nil : e   /* Esc takes the card away and nothing else */
    }
    observers = [NSWindow.didResizeNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification].map { name in
      NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { _ in MainActor.assumeIsolated { hide() } }
    }
  }

  static func hide() {
    if let m = monitor { NSEvent.removeMonitor(m) }
    monitor = nil
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    guard let p = popup else { return }
    popup = nil
    p.hide()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { p.removeFromSuperview() }   /* after the card's going */
  }
}

struct PaperChat: View {
  @Environment(Shelf.self) var shelf
  let key: String
  @Binding var page: CardPage
  var opened = 0
  @State private var undone: Set<UUID> = []
  @ObservedObject private var asking = ReaderAsking.shared   /* the reader's words or area, for this paper (ReaderAsking.swift) */

  private var noteURL: URL { shelf.url(key, Documents.note(key)) }
  private var chat: Chat { PaperChats.chat(shelf, key) }

  var body: some View {
    let read = asking.context(for: key)
    ChatCard(chat: chat, prompt: "Ask about this paper", cites: PaperChats.cites(shelf, key), place: place, context: read ?? looked,
             sent: { if read != nil { asking.letGo() } }, contextPrompts: [ReaderAsk.explain], letGoContext: read == nil ? nil : { asking.letGo() },
             /* made again for each paper chosen, so the arrows going through the table leave the keys there */
             takesKeys: false, focus: asking.keys &+ opened) { t in foot(t) }
      .onAppear {
        PaperTools.shelf = shelf
        let url = noteURL
        chat.willAsk = { id in PaperChats.before[id] = .some(try? String(contentsOf: url, encoding: .utf8)) }
      }
  }

  private var looked: ChatContext? {
    return nil
  }

  private func place(_ s: ChatStep) -> (() -> Void)? {
    guard !s.failed else { return nil }
    if ["Edit", "MultiEdit", "Write"].contains(s.tool), s.what == Documents.note(key) { return { page = .note } }
    let tool = s.tool.components(separatedBy: "__").last ?? s.tool
    guard tool == "find_text", !s.detail.isEmpty else { return nil }
    let cites = PaperChats.cites(shelf, key), c = ChatCite(words: s.detail, quoted: true, paper: s.paper, page: 1)
    return { cites.open(c) }
  }

  @ViewBuilder private func foot(_ t: ChatTurn) -> some View {
    let note = Documents.note(key)
    if t.edited.contains(note) {
      ChatTurnFoot(note: Text(undone.contains(t.id) ? "Undone" : "Edited \(note)")) {
        if t.id == chat.turns.last?.id, !undone.contains(t.id), let was = PaperChats.before[t.id] {
          Button("Undo") {
            shelf.saveNote(key, was ?? "")
            undone.insert(t.id)
          }
        }
        Button("Show Note") { page = .note }
      }
    }
  }
}
