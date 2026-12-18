import AppKit
import SwiftUI
import PDFKit
import JavaScriptCore
import CommonRules
import PapersCore

enum CardPage: String, CaseIterable {
  case info = "Info", note = "Note", chat = "Chat"   /* the raw value kept in the settings */
  var symbol: String {
    switch self {
    case .info: "info.circle"
    case .note: "text.page"
    case .chat: Frame.chatSymbol
    }
  }
  var help: String {
    switch self {
    case .info: String(localized: "Info (⌥⌘1)")
    case .note: String(localized: "Note (⌥⌘2)", comment: "a paper's note")
    case .chat: String(localized: "Chat (⌥⌘3)")
    }
  }
}

struct PaperCard: View {
  @Environment(Shelf.self) var shelf
  let place: Place
  let selected: Row.ID?
  var chosenCount = 0
  let trashSelected: TrashItem.ID?
  @Binding var page: CardPage
  var person: Person? = nil   /* in People, the one chosen */
  @State private var editing = false
  @State private var chatOpened = 0   /* changed: the Chat page chosen, its field given the keys */
  @StateObject private var info = InfoDraft()
  @ObservedObject private var unread = ChatUnread.shared
  @ObservedObject private var chat = ChatSwitch.shared
  @AppStorage("personPapersFolded") private var personFolded = false

  private var chosen: (key: String, file: String?)? { selected.map(Row.parts) }
  private var trashRow: TrashRow? { shelf.trashRows.flatMap { [$0] + ($0.children ?? []) }.first { $0.id == trashSelected } }

  var body: some View {
    ZStack { content }   /* one view whatever page it shows, so the header over it keeps its place */
      .safeAreaInset(edge: .top, spacing: 0) { header }
      /* a tab is chosen in an animation meant for the strip and the middle card: the card cuts */
      .transaction(value: selected) { $0.animation = nil }
      .transaction(value: place) { $0.animation = nil }
      .modifier(Card())
      .onChange(of: selected.map(Row.parts)?.key) { _, new in
        editing = false
        info.leave(shelf)
        if let new, info.hasKept(new), let p = shelf.paper(new) { info.begin(p, short: short(p)) }
      }
      .onChange(of: page) { editing = false; info.leave(shelf); if page == .chat { chatOpened += 1 } }
      .onChange(of: chat.on, initial: true) { if !chat.on, page == .chat { page = .info } }
  }

  /* the panel's button in the corner where the papers header's Show Panel is while the card is put away, as Apple's
     inspectors; both sides take what the middle leaves, so the middle stays centred */
  private var header: some View {
    HStack(spacing: 10) {
      HStack(spacing: 10) {
        if let key = chosen?.key, let p = shelf.paper(key), place != .trash { tools(p) }
        if place == .people, let person { StarButton(on: person.starred) { shelf.toggleStar(.people([person.id])) } }
        if place == .trash, let row = trashRow { RestoreButton(row: row) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if place == .people || place == .trash || place == .strays {
        Text(place == .people ? (person == nil ? "People" : "Person") : place == .trash ? "Trash" : "Not Papers")
          .font(.headline).foregroundStyle(.secondary).fixedSize().headerTitle()
      } else {
        GlassSwitch(chosen: $page, choices: CardPage.allCases.filter { chat.on || $0 != .chat }.map { ($0, $0.symbol, $0.help) }, symbols: true,
                    dotted: chosen.map { unread.has("paper:" + $0.key) } == true ? [.chat] : []).fixedSize().layoutPriority(1)   /* never squeezed by the page's tools in a narrow card */
      }
      CardButton(symbol: "sidebar.right", help: "Hide the panel (⌥⌘I)", name: "Hide Panel") { shelf.togglePanel() }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .headerLine(.button)
  }

  @ViewBuilder private var content: some View {
    if place == .people {
      if let person {
        ScrollView { PersonView(person: person, folded: $personFolded, inPopover: false).padding(.horizontal, 20).padding(.vertical, 12).background(StripHandle()) }
      } else {
        note(chosenCount > 1 ? String(localized: "\(chosenCount) People Selected") : String(localized: "No Selection"))
      }
    } else if place == .trash {
      TrashDetail(row: trashRow)
    } else if let (key, file) = chosen, let p = shelf.paper(key) {
      switch page {
      case .info: InfoPage(paper: p, file: file, draft: info)
      case .chat: PaperChat(key: key, page: $page, opened: chatOpened).id(key).onAppear { TableLook.refresh() }   /* the chat's scroll view, made for each paper, has no handle of its own */
      case .note:
        if editing {
          NoteEditor(url: shelf.url(key, Documents.note(key)), save: { shelf.saveNote(key, $0, expecting: $1, then: $2) }).id(key)
        } else if p.files.contains(Documents.note(key)), let text = try? String(contentsOf: shelf.url(key, Documents.note(key)), encoding: .utf8) {
          ScrollView { NoteText(text: text, folder: shelf.url(key, Documents.note(key)).deletingLastPathComponent()).padding(20).background(StripHandle()) }
        } else { note(String(localized: "No Note")) }
      }
    } else {
      note(place == .strays ? String(localized: "This folder has no .bib file.") : chosenCount > 1 ? String(localized: "\(chosenCount) Papers Selected") : String(localized: "No Selection"))
    }
  }

  private func short(_ p: Paper) -> String? { p.venueShort(own: shelf.venueNames) }

  /* the star first on every page, so it keeps its corner as the pages are switched */
  @ViewBuilder private func tools(_ p: Paper) -> some View {
    StarButton(on: p.starred) { shelf.toggleStar(.papers([p.key])) }
    if page == .info {
      if info.editing(p.key) {
        CardButton(symbol: "xmark", help: "Cancel (Esc)", name: "Cancel") { info.cancel() }
        CardButton(symbol: "checkmark", help: "Done") { info.done(shelf) }
      } else {
        CardButton(symbol: "pencil", help: "Edit Info") { info.begin(p, short: short(p)) }
      }
    }
    if page == .note {
      let has = p.files.contains(Documents.note(p.key))
      if editing {
        CardButton(symbol: "checkmark", help: "Done") { editing = false }
      } else {
        CardButton(symbol: has ? "pencil" : "square.and.pencil", help: has ? "Edit Note" : "New Note") { editing = true }
        if has { CardButton(symbol: "arrow.up.forward.app", help: "Open \(p.key).md", name: "Open Note") { shelf.open(p.key, Documents.note(p.key)) } }
      }
    }
    if page == .chat {
      let chat = PaperChats.chat(shelf, p.key)
      NewChatButton(chat: chat)
      HistoryButton(chat: chat)
    }
  }

  private func note(_ s: String) -> some View {
    Text(s).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/* ---------- the note written: <key>.md as its Markdown ---------- */

struct NoteEditor: View {
  @Environment(Shelf.self) var shelf
  let url: URL
  /* the text, what the file is to hold still, and the answer: written on the worker */
  let save: (String, String?, @escaping @MainActor (NoteKept) -> Void) -> Void
  @State private var text = ""
  @State private var saved = ""
  @State private var sending: String?   /* sent to be written, its answer not in yet: what the file will hold */
  @StateObject private var said = NoteSaid()
  @FocusState private var focused: Bool

  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .top) {
        NoteField(text: $text, save: { keep(byHand: true) }, said: said, bars: g.safeAreaInsets.top, folder: url.deletingLastPathComponent())
          .ignoresSafeArea(.container, edges: .top)
        if said.conflict {
          ConflictMessage(revert: revert, keep: keepMine, blink: said.blink).frame(maxWidth: 520).padding(.horizontal, 8).padding(.top, 4)
        }
      }
    }
      .focused($focused)
      .onAppear { text = read(); saved = text; focused = true }
      .task(id: text) {
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled { keep() }
      }
      .onDisappear { keep() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in keep(); shelf.settleWrites() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in follow() }
      .onReceive(shelf.folderChanged) { follow() }
  }

  private func read() -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
  private func follow() {
    guard sending == nil else { return }   /* the file is about to change: what is read now is from before */
    let now = read()
    guard now != saved else { return }
    if text == saved { text = now; saved = now; said.word?.updated() } else { said.conflict = true }
  }
  private func keep(byHand: Bool = false) {
    if said.conflict { if byHand { said.word?.blink(); said.blinkCard() }; return }
    let base = sending ?? saved
    if text == base { if byHand { said.word?.done(byHand: true, failure: nil) }; return }
    said.word?.began(byHand: byHand)
    let mine = text
    sending = mine
    save(mine, base) { kept in
      if sending == mine { sending = nil }
      switch kept {
      case .written: saved = mine; said.word?.done(byHand: byHand, failure: nil)
      case .changed: said.conflict = true
      case .failed(let why): said.word?.done(byHand: byHand, failure: why)
      }
    }
  }
  private func revert() {
    guard FileWord.toTrash(text, named: "\(url.deletingPathExtension().lastPathComponent) (your edits)") else { NSSound.beep(); return }
    let now = read()
    said.conflict = false; text = now; saved = now
    said.word?.trashed(mine: true)
  }
  private func keepMine() {
    let theirs = read()
    guard FileWord.toTrash(theirs, named: "\(url.deletingPathExtension().lastPathComponent) (changed on disk)") else { NSSound.beep(); return }
    said.conflict = false; saved = theirs
    keep(byHand: true)
    if text == saved { said.word?.trashed(mine: false) }
  }
}

@MainActor final class NoteSaid: ObservableObject {
  var word: FileWord?
  @Published var conflict = false
  @Published private(set) var blink = false
  func blinkCard() {
    blink = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in self?.blink = false }
  }
}

/* ---------- the note: <key>.md drawn as it reads ---------- */

struct NoteText: View {
  let text: String
  var folder: URL? = nil   /* the paper's folder, which the note's pictures are read against (its .assets/) */

  var body: some View {
    NoteRows(rows: Self.rows(text), folder: folder)
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// The language's context (LiveText.swift's, with note-read.js); nil when the app's Resources/live lack them.
  @MainActor static var language: JSContext? { LiveRules.shared.context(with: "note-read") }

  /* the last few texts read, as a card and a person's memo are drawn again on every change around them */
  @MainActor private static var read: [String: [Row]] = [:]
  @MainActor static func rows(_ text: String) -> [Row] {
    if let r = read[text] { return r }
    let r = rows(language.flatMap { NoteReading.blocks(text, in: $0) } ?? NoteReading.plain(text))
    if read.count >= 16 { read.removeAll() }
    read[text] = r
    return r
  }

  /// A block as drawn: a list's items each a row of their own, a level deeper for each list they are in.
  struct Row {
    enum Kind {
      case heading(Int, NoteLine), para(NoteLine), bullet(NoteLine), number(Int, NoteLine), task(Bool, NoteLine), quote([Row])
      case code(String), rule, math(String), picture(String, String), table([NoteAlign], [NoteLine], [[NoteLine]])
    }
    let depth: Int
    let kind: Kind
  }

  static func rows(_ blocks: [NoteBlock], depth: Int = 0) -> [Row] {
    blocks.flatMap { b -> [Row] in
      switch b {
      case .heading(let level, let line): return [Row(depth: depth, kind: .heading(level, line))]
      case .para(let line): return [Row(depth: depth, kind: .para(line))]
      case .list(let ordered, let start, let items):
        return items.enumerated().flatMap { i, it -> [Row] in
          let kind: Row.Kind = it.done.map { .task($0, it.line) } ?? (ordered ? .number(start + i, it.line) : .bullet(it.line))
          return [Row(depth: depth, kind: kind)] + rows(it.blocks, depth: depth + 1)
        }
      case .quote(let inner): return [Row(depth: depth, kind: .quote(rows(inner)))]
      case .code(let code, _): return [Row(depth: depth, kind: .code(code))]
      case .math(let tex): return [Row(depth: depth, kind: .math(tex))]
      case .rule: return [Row(depth: depth, kind: .rule)]
      case .picture(let alt, let src): return [Row(depth: depth, kind: .picture(alt, src))]
      case .table(let align, let head, let body): return [Row(depth: depth, kind: .table(align, head, body))]
      }
    }
  }

  static func image(_ src: String, _ folder: URL?) -> NSImage? {
    guard !src.contains("://") else { return nil }
    let path = src.removingPercentEncoding ?? src
    guard let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder?.appendingPathComponent(path) else { return nil }
    return NSImage(contentsOf: url)
  }
}

private struct NoteRows: View {
  let rows: [NoteText.Row]
  let folder: URL?

  private static func line(_ l: NoteLine, _ style: NSFont.TextStyle = .body) -> Text { NoteMath.text(l, size: NSFont.preferredFont(forTextStyle: style).pointSize) }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(rows.indices, id: \.self) { i in row(rows[i].kind).padding(.leading, CGFloat(rows[i].depth) * 16) }
    }
  }

  @ViewBuilder private func row(_ kind: NoteText.Row.Kind) -> some View {
    switch kind {
    case .heading(let level, let s):
      Self.line(s, level == 1 ? .title2 : level == 2 ? .title3 : .headline).font(level == 1 ? .title2.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline)
        .padding(.top, level == 1 ? 2 : 10)
    case .bullet(let s):
      HStack(alignment: .firstTextBaseline, spacing: 7) { Text("•").foregroundStyle(.secondary); Self.line(s) }
        .padding(.leading, 2)
    case .number(let n, let s):
      HStack(alignment: .firstTextBaseline, spacing: 7) { Text(verbatim: "\(n).").monospacedDigit().foregroundStyle(.secondary); Self.line(s) }
        .padding(.leading, 2)
    case .task(let done, let s):
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        Self.line(s).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
      }
    case .quote(let inner):
      NoteRows(rows: inner, folder: folder).foregroundStyle(.secondary).padding(.leading, 10)
        .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
    case .code(let s):
      Text(s).font(.callout.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
        .padding(10).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    case .rule:
      Divider().padding(.vertical, 4)
    case .para(let s):
      Self.line(s)
    case .math(let s):
      NoteMath.Block(tex: s)
    case .picture(let alt, let src):
      if let image = NoteText.image(src, folder) {
        Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: min(image.size.width, .infinity), alignment: .leading)
          .accessibilityLabel(alt.isEmpty ? String(localized: "Picture") : alt)
      } else {
        Text(verbatim: "![\(alt)](\(src))").font(.callout.monospaced()).foregroundStyle(.secondary)
      }
    case .table(let align, let head, let body):
      NoteTable(align: align, head: head, rows: body)
    }
  }
}

/* as the editor draws a table (NoteTextView.compact): a line under the head, hairlines between the rows */
private struct NoteTable: View {
  let align: [NoteAlign]
  let head: [NoteLine]
  let rows: [[NoteLine]]
  private static let size: CGFloat = 12

  var body: some View {
    let width = max(head.count, rows.map(\.count).max() ?? 0)
    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 0, verticalSpacing: 0) {
      if !head.isEmpty {
        GridRow { ForEach(0..<width, id: \.self) { i in cell(i < head.count ? head[i] : [], i).fontWeight(.semibold) } }
        Divider().gridCellUnsizedAxes(.horizontal)
      }
      ForEach(rows.indices, id: \.self) { r in
        if r > 0 { Divider().gridCellUnsizedAxes(.horizontal) }
        GridRow { ForEach(0..<width, id: \.self) { i in cell(i < rows[r].count ? rows[r][i] : [], i) } }
      }
    }
  }

  private func cell(_ l: NoteLine, _ column: Int) -> some View {
    let a = column < align.count ? align[column] : .none
    return NoteMath.text(l, size: Self.size).font(.system(size: Self.size))
      .multilineTextAlignment(a == .center ? .center : a == .trailing ? .trailing : .leading)
      .padding(.horizontal, 10).padding(.vertical, 4)
      .gridColumnAlignment(a == .center ? .center : a == .trailing ? .trailing : .leading)
  }
}

/* ---------- Info: the paper as it reads, its entry edited apart ---------- */

struct InfoPage: View {
  @Environment(Shelf.self) var shelf
  @Environment(\.appColour) private var colour
  let paper: Paper
  let file: String?
  @ObservedObject var draft: InfoDraft
  @State private var showBib = false
  @State private var dropping = false
  @State private var newTag: String?       /* a tag being typed after the + */
  @State private var hoveredTag: String?
  @State private var hoveredOffer: String?
  @State private var addLit = false        /* the pointer over Add Tag */
  @FocusState private var typingTag: Bool

  static let types: [(type: String, name: String)] = [
    ("inproceedings", String(localized: "Conference Paper")), ("article", String(localized: "Journal Article")), ("incollection", String(localized: "Chapter")),
    ("book", String(localized: "Book", comment: "a book: a paper's type, or the book a chapter is in")), ("phdthesis", String(localized: "Thesis")), ("techreport", String(localized: "Report")),
    ("misc", String(localized: "Other", comment: "none of the others: a document's role, a paper's type")),
  ]

  var body: some View {
    Group {
      if draft.editing(paper.key) { InfoEditor(draft: draft) } else { reading }
    }
    .safeAreaInset(edge: .top, spacing: 0) { DoubtBanner(paper: paper) }
    .dropDestination(for: URL.self) { urls, _ in
      let files = urls.filter(\.isFileURL)
      shelf.attachDropped(files, to: paper.key)
      return !files.isEmpty
    } isTargeted: { dropping = $0 }
    .outsideDropOnly()
    .overlay { if dropping { RoundedRectangle(cornerRadius: 10).strokeBorder(colour.pen, lineWidth: 3).padding(4).allowsHitTesting(false) } }
    /* the page kept from paper to paper, made again only where its paper differs; what was begun on the last is dropped */
    .onChange(of: paper.key) { newTag = nil; typingTag = false; showBib = false; hoveredTag = nil; hoveredOffer = nil; addLit = false }
  }

  private var reading: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        head
        Divider().padding(.top, 20)

        heading("Details")
        details

        heading("Files")
        files

        bibtex
      }
      .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(StripHandle())
    }
  }

  /* ---------- the overview ---------- */

  private var authorField: String { paper.entry["author"] == nil && paper.entry["editor"] != nil ? "editor" : "author" }
  private var short: String? { paper.venueShort(own: shelf.venueNames) }

  private var head: some View {
    VStack(spacing: 0) {
      Text(paper.title).font(.title2.weight(.semibold)).fontDesign(.serif).multilineTextAlignment(.center).textSelection(.enabled)
      AuthorLinks(names: BibTeX.names(paper.entry[authorField] ?? ""), centered: true).padding(.top, 8)
      venueLine.padding(.top, 5)
      Flow(spacing: 8, centered: true) { links; documents }.padding(.top, 14)
      if let a = paper.entry["abstract"].map(BibTeX.plain), !a.isEmpty {
        Text("Abstract").font(.caption.weight(.semibold)).textCase(.uppercase).tracking(0.6).foregroundStyle(.tertiary).padding(.top, 18)
        JustifiedText(text: a).padding(.top, 6)
      }
      tags.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16)
    }
    .frame(maxWidth: .infinity)
  }

  private var venueLine: some View {
    let line = short.map { [$0, paper.year].filter { !$0.isEmpty }.joined(separator: " ") }
      ?? [paper.venue, paper.year].filter { !$0.isEmpty }.joined(separator: ", ")
    return Text(line).fontDesign(.serif).italic().foregroundStyle(.secondary).multilineTextAlignment(.center)
  }

  @ViewBuilder private var links: some View {
    let doi = paper.entry["doi"].flatMap(Lookup.cleanDOI)
    let page = paper.entry["url"].flatMap { s in paper.arXiv != nil && s.contains("arxiv.org/abs") ? nil : URL(string: s) }
    let code = paper.entry["code"].flatMap { URL(string: $0.hasPrefix("http") ? $0 : "https://\($0)") }
    if let doi, let u = URL(string: "https://doi.org/\(doi)") { pill(doi.lowercased().hasPrefix("10.2139/ssrn.") ? "SSRN" : "DOI", arrow: true, help: doi) { NSWorkspace.shared.open(u) } }
    if let a = paper.arXiv, let u = URL(string: "https://arxiv.org/abs/\(a)") { pill("arXiv", arrow: true, help: a) { NSWorkspace.shared.open(u) } }
    if let page { pill(page.host?.hasSuffix("openreview.net") == true ? "OpenReview" : String(localized: "Page", comment: "a paper's web page"), arrow: true, help: page.absoluteString) { NSWorkspace.shared.open(page) } }
    if let code { pill(String(localized: "Code"), arrow: true, help: code.absoluteString) { NSWorkspace.shared.open(code) } }
  }

  @ViewBuilder private var documents: some View {
    let key = paper.key
    let symbols: [Documents.Role: String] = [.paper: "doc", .preprint: "doc", .slides: "display", .poster: "doc.richtext", .supplement: "paperclip",
                                             .code: "chevron.left.forwardslash.chevron.right"]
    ForEach(paper.files.filter { symbols[Documents.role(of: $0, key: key) ?? .other] != nil }, id: \.self) { f in
      let role = Documents.role(of: f, key: key)!
      let facts = [FileFacts.length(shelf.url(key, f)), paper.marked.contains(f) ? String(localized: "marked up", comment: "a PDF that differs from its original") : ""].filter { !$0.isEmpty }
      pill(role.label, symbol: symbols[role]!, help: facts.joined(separator: ", ")) { shelf.open(key, f) }
    }
    pill(String(localized: "Folder"), symbol: "folder", help: String(localized: "Show in Finder")) { shelf.reveal(key) }
  }

  private func pill(_ name: String, symbol: String? = nil, arrow: Bool = false, help: String, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
      HStack(spacing: 4) {
        if let symbol { Image(systemName: symbol).imageScale(.small).foregroundStyle(.secondary) }
        Text(name)
        if arrow { Image(systemName: "arrow.up.right").imageScale(.small).foregroundStyle(.secondary) }
      }
    }
    .cardButtonLook(.words, glass: .regular).help(help)   /* the paper's own links and files, not the app's: plain glass */
  }

  /* ---------- the record ---------- */

  private var details: some View {
    let e = paper.entry
    let typeName = e.type == "misc" && paper.arXiv != nil ? String(localized: "Preprint") : Self.types.first { $0.type == e.type }?.name ?? e.type
    return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
      row(String(localized: "Type", comment: "a paper's BibTeX type")) { Text(typeName) }
      row(String(localized: "Key", comment: "a paper's citation key")) { Text(paper.key).font(.callout.monospaced()) }
      if !paper.authors.isEmpty { row(authorField == "editor" ? String(localized: "Editors") : String(localized: "Authors")) { Text(paper.authors.joined(separator: "\n")) } }
      ForEach(InfoFields.published(e.type), id: \.field) { f in
        if f.field == InfoFields.shortName {
          if let short { row(f.label) { Text(short) } }
        } else if let v = InfoFields.shown(f.field, in: e) { row(f.label) { Text(v) } }
      }
      ForEach(InfoFields.links, id: \.field) { f in
        if let v = InfoFields.shown(f.field, in: e) {
          row(f.label) { Text(f.field == "eprint" ? [v, e["primaryclass"] ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") : v) }
        }
      }
      ForEach(InfoFields.others(e), id: \.self) { name in
        row(name, mono: true) { Text(BibTeX.plain(e[name] ?? "")) }
      }
      if !paper.added.isEmpty { row(String(localized: "Added", comment: "the day a paper came into the library")) { Text(Day.long(paper.added)) } }
    }
    .textSelection(.enabled)
  }

  private func row<V: View>(_ label: String, mono: Bool = false, @ViewBuilder _ value: () -> V) -> some View {
    GridRow {
      Text(label).font(mono ? .caption.monospaced() : nil).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
      value().frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var files: some View {
    VStack(alignment: .leading, spacing: 2) { fileRoles; if !paper.hasPDF { Text("Drop a PDF here to add it.").font(.caption).foregroundStyle(.secondary) } }
  }
  @ViewBuilder private var fileRoles: some View {
    if paper.files.isEmpty {
      Text("None").foregroundStyle(.tertiary)
    } else {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(paper.files, id: \.self) { f in
          let role = Documents.role(of: f, key: paper.key), url = shelf.url(paper.key, f)
          let facts = [FileFacts.length(url), FileFacts.size(url), paper.marked.contains(f) ? String(localized: "marked up", comment: "a PDF that differs from its original") : "", FileFacts.added(url).map(Day.moment) ?? ""]
            .filter { !$0.isEmpty }
          HStack(spacing: 6) {
            Image(systemName: Row.symbol(f, folder: paper.folders.contains(f))).foregroundStyle(.secondary).frame(width: 16)
            Text(f == Documents.note(paper.key) ? String(localized: "Note", comment: "a paper's note") : role == nil || role == .other ? f : role!.label).lineLimit(1).truncationMode(.middle)
            if let d = shelf.doubt(paper.key, f) { DoubtMark(doubt: d) }
            if !facts.isEmpty { Text(facts.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1) }
          }
          .padding(.vertical, 1).padding(.horizontal, 4)
          .background(f == file ? AnyShapeStyle(.selection.opacity(0.25)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
          .padding(.horizontal, -4)
          .contextMenu { RowMenu(shelf: shelf, row: Row(id: "\(paper.key)/\(f)", paper: paper, file: f, children: nil)) }
        }
      }
    }
  }

  private var tags: some View {
    VStack(alignment: .leading, spacing: 6) {
      tagChips
      suggestions
    }
  }
  /* clicked, or the first taken by Tab, as the HIG's token fields, so a typo does not make a new tag */
  private var suggested: [String] {
    guard let typed = newTag?.trimmingCharacters(in: .whitespaces), !typed.isEmpty else { return [] }
    return Array(shelf.allTags.filter { $0.localizedCaseInsensitiveContains(typed) && !paper.tags.contains($0) }.prefix(6))
  }
  @ViewBuilder private var suggestions: some View {
    if !suggested.isEmpty {
      Flow(spacing: 6) {
        ForEach(suggested, id: \.self) { t in
          Button { newTag = t; addTag() } label: {
            Text(t).font(.callout).padding(.horizontal, 9).padding(.vertical, 4)
              .modifier(TagFill(color: shelf.info.color(of: t), on: false))
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
        }
      }
    }
  }
  private var tagChips: some View {
    Flow(spacing: 6) {
      ForEach(paper.tags, id: \.self) { t in
        Text(t)
          .font(.callout).padding(.horizontal, 9).padding(.vertical, 4)
          .modifier(TagFill(color: shelf.info.color(of: t), on: false,
                            remove: hoveredTag == t ? { shelf.setTags(paper.key, paper.tags.filter { $0 != t }) } : nil))
        .onHover { hoveredTag = $0 ? t : (hoveredTag == t ? nil : hoveredTag) }
      }
      if let typed = newTag {
        TextField("Tag", text: Binding(get: { typed }, set: { newTag = $0 }))
          .textFieldStyle(.plain).font(.callout).frame(width: 110).focused($typingTag)
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(.quaternary.opacity(0.5), in: Capsule())
          .onSubmit { addTag() }
          .onExitCommand { newTag = nil }
          .onKeyPress(.tab) { if let first = suggested.first { newTag = first; return .handled } else { return .ignored } }
          /* a click elsewhere saves what was typed, a moment later: a click on a suggestion, taking the focus first, wins */
          .onChange(of: typingTag) { if !typingTag { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if newTag != nil { addTag() } } } }
          .onAppear { typingTag = true }
      } else {
        /* the + set as text so it is a chip's height (the callout's line and 4 above and below, 23); no glass, which is
           for the controls over the content */
        Button { newTag = "" } label: {
          Text(Image(systemName: "plus")).font(.callout).foregroundStyle(.secondary)
            .padding(.vertical, 4).frame(width: 23)
            .background(.quaternary.opacity(addLit ? 1 : 0.5), in: Circle())
            .contentShape(Circle())
        }
        .accessibilityLabel("Add Tag")
        .buttonStyle(.plain).help("Add Tag")
        .onHover { addLit = $0 }
      }
      ForEach(shelf.offered(paper), id: \.tag) { o in
        Text(o.tag)
          .font(.callout).padding(.horizontal, 9).padding(.vertical, 4)
          .modifier(TagFill(color: nil, on: false,
                            remove: hoveredOffer == o.tag ? { shelf.decline(o.tag, for: paper.key) } : nil, removeName: "Decline",
                            offered: hoveredOffer == o.tag ? .lit : .grey))
          .contentShape(Capsule())
          .onTapGesture { shelf.setTags(paper.key, paper.tags + [o.tag]) }
          .onHover { hoveredOffer = $0 ? o.tag : (hoveredOffer == o.tag ? nil : hoveredOffer) }
          .help(o.reason.said)
          .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
          .accessibilityHint(o.reason.said)
          .accessibilityAction { shelf.setTags(paper.key, paper.tags + [o.tag]) }
      }
    }
  }

  private func addTag() {
    let t = TagName.clean(newTag ?? "")
    if !t.isEmpty && !paper.tags.contains(t) { shelf.setTags(paper.key, paper.tags + [t]) }
    newTag = nil
  }

  private var bibtex: some View {
    DisclosureGroup(isExpanded: $showBib) {
      ScrollView(.horizontal) {
        Text(paper.entry.text.trimmingCharacters(in: .newlines))
          .font(.callout.monospaced()).textSelection(.enabled).fixedSize().padding(10)
      }
      .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
      .padding(.top, 8)
    } label: {
      Text("BibTeX").sectionHeading()
    }
    .padding(.top, 24)
  }

  private func heading(_ name: LocalizedStringKey) -> some View {
    Text(name).sectionHeading().padding(.top, 24).padding(.bottom, 8)
  }
}

struct DoubtMark: View {
  let doubt: LibraryInfo.Doubt
  var body: some View {
    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).imageScale(.small)
      .help("Looks like “\(doubt.title ?? doubt.id)” (\(doubt.id))")
      .accessibilityLabel("Looks like another paper")
  }
}

/* one banner at the top of a paper's Info until each doubted file is settled, as Mail's for junk */
struct DoubtBanner: View {
  @Environment(Shelf.self) var shelf
  let paper: Paper
  var body: some View {
    let doubts = shelf.doubts(of: paper)
    if !doubts.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        Label(doubts.count == 1 ? String(localized: "A file looks like another paper.") : String(localized: "\(doubts.count) files look like other papers."), systemImage: "exclamationmark.triangle.fill")
          .font(.callout.weight(.semibold)).labelStyle(DoubtTitle())
        ForEach(Array(doubts.enumerated()), id: \.element.file) { i, d in
          VStack(alignment: .leading, spacing: 8) {
            if i > 0 { Divider() }
            Text("\(d.file) reads as “\(d.doubt.title ?? d.doubt.id)” (\(d.doubt.id)).")
              .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
              Spacer()
              choice("Keep Here") { shelf.keepHere(paper.key, d.file) }
              choice("Add as New Paper") { shelf.addAsNewPaper(paper.key, d.file) }
            }
          }
          .padding(.top, i == 0 ? 5 : 9)
        }
      }
      .padding(.horizontal, 12).padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      /* Capsule's butter: the desk's --amber by day, its night --amber behind white ink at night. A tint blends into
         the frosted glass: the system's yellow went olive in the dark glass */
      .rimmedGlass(.regular.tint(Self.butter), in: RoundedRectangle(cornerRadius: 16))
      .padding(.horizontal, 10).padding(.bottom, 6)
    }
  }

  static let butter = Color(nsColor: NSColor(name: nil) { a in
    a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(red: 0x6b / 255, green: 0x5f / 255, blue: 0x2e / 255, alpha: 0.6)
      : NSColor(red: 0xf4 / 255, green: 0xdc / 255, blue: 0x9c / 255, alpha: 0.4)
  })

  /* the system's bordered button, as a notification's: no glass on the panel's glass */
  private func choice(_ name: LocalizedStringKey, _ act: @escaping () -> Void) -> some View {
    Button(name, action: act).buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
  }
}
private struct DoubtTitle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 6) { configuration.icon.foregroundStyle(.orange); configuration.title }
  }
}

@MainActor enum FileFacts {
  static func added(_ url: URL) -> Date? {
    let folder = (url.path as NSString).deletingLastPathComponent
    if let d = addedKnown[folder]?[url.lastPathComponent] { return d }   /* asked for every file at every drawing of the table: kept until the folder is read again */
    let v = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
    let d = v?.addedToDirectoryDate ?? v?.creationDate
    addedKnown[folder, default: [:]][url.lastPathComponent] = d
    return d
  }
  /* by folder, then file: a folder read again forgets its own files without a look at every file known */
  private static var addedKnown: [String: [String: Date]] = [:]
  static func forget() { addedKnown = [:]; facts = [:] }
  /* the days found off the main thread with the first read */
  static func seed(_ days: [URL: Date]) {
    for (u, d) in days { addedKnown[(u.path as NSString).deletingLastPathComponent, default: [:]][u.lastPathComponent] = d }
  }
  /* a file replaced under its name comes with its own day */
  static func forget(_ folders: [URL]) {
    for f in folders { addedKnown[f.path] = nil; facts[f.path] = nil }   /* the folders as the library names them, so plain paths compare */
  }
  /* a file's size and length, by folder then file as the days are, forgotten as its folder is read again: asked of the
     disk at each paper shown, their check alone was a stat a file a click */
  private static var facts: [String: [String: (size: String, length: String)]] = [:]
  private static func fact(_ url: URL) -> (size: String, length: String) {
    let folder = (url.path as NSString).deletingLastPathComponent, name = url.lastPathComponent
    if let f = facts[folder]?[name] { return f }
    let f = (size(of: url), length(of: url))
    facts[folder, default: [:]][name] = f
    return f
  }
  static func size(_ url: URL) -> String { fact(url).size }
  static func length(_ url: URL) -> String { fact(url).length }
  private static func size(of url: URL) -> String {
    guard let n = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return "" }
    return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
  }
  /* a PDF is opened to count its pages */
  private static func length(of url: URL) -> String {
    var s = ""
    if url.pathExtension.lowercased() == "pdf", let n = PDFDocument(url: url)?.pageCount, n > 0 {
      s = inflected("^[\(n) page](inflect: true)")
    } else if url.pathExtension == "md", let t = try? String(contentsOf: url, encoding: .utf8) {
      var n = 0   /* words as the system finds them, Japanese too, which has no spaces between them */
      t.enumerateSubstrings(in: t.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
      s = inflected("^[\(n) word](inflect: true)")
    }
    return s
  }
}

/* SwiftUI's Text aligns lines leading, centred or trailing only (TextAlignment), so the justified abstract is AppKit's,
   a label that can be selected, as tall as its lines at the width given */
struct JustifiedText: NSViewRepresentable {
  let text: String

  func makeNSView(context: Context) -> NSTextField {
    let f = NSTextField(wrappingLabelWithString: "")
    f.isSelectable = true
    f.allowsEditingTextAttributes = true   /* selected, the field keeps its paragraph's style rather than its own */
    f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return f
  }

  func updateNSView(_ f: NSTextField, context: Context) {
    let p = NSMutableParagraphStyle()
    p.alignment = .justified
    p.usesDefaultHyphenation = true
    let base = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    let serif = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: base.pointSize) } ?? base
    f.attributedStringValue = NSAttributedString(string: text, attributes: [.font: serif, .paragraphStyle: p, .foregroundColor: NSColor.labelColor])
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView f: NSTextField, context: Context) -> CGSize? {
    let width = proposal.width ?? 360
    let height = f.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0
    return CGSize(width: width, height: ceil(height))
  }
}
