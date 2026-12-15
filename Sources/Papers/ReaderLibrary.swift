/* the library in Proof's reader: whether it has the paper a reference names, with one button to open it or add it, and
   the paper's own first-page authors with their other papers, their names at rest on the tint mentions have */
import AppKit
import PDFKit
import SwiftUI
import PapersCore

enum LibraryButton { case open(String), add, adding }

/// A first page's author: their fullest name, how many other papers the library has of theirs, the newest three.
struct AuthorCard {
  struct Paper: Identifiable { let id: String; let title: String; let venue: String; let tags: [String?] }
  let name: String
  let count: Int
  let papers: [Paper]
  static let width: CGFloat = 340, head: CGFloat = 36, row: CGFloat = 46, more: CGFloat = 32
  var height: CGFloat {
    let pieces = 1 + papers.count + (count > papers.count ? 1 : 0)
    return AuthorCard.head + CGFloat(papers.count) * AuthorCard.row + (count > papers.count ? AuthorCard.more : 0) + CGFloat(pieces - 1) * Frame.captionGap
  }
}

@MainActor final class ReaderLibrary {
  private weak var shelf: Shelf?
  private weak var reader: Reader?
  init(shelf: Shelf, reader: Reader) {
    self.shelf = shelf; self.reader = reader
    reader.cite.model.pressed = { [weak self] b in self?.pressed(b) }
    reader.cite.model.openPaper = { [weak self] key in self?.open(key) }
    shelf.onPeople = { [weak self] in self?.findAuthors() }
  }

  /* ---------- the paper read ---------- */
  private weak var doc: PDFDocument?
  private var url: URL?
  /// Its key, when it is a paper of the library's.
  private var key: String?
  func opened(_ doc: PDFDocument, url: URL) {
    if url != self.url { matched = [:]; found = [:]; authors = [] }
    self.doc = doc; self.url = url
    let k = url.deletingLastPathComponent().lastPathComponent
    key = shelf.flatMap { s in s.library.paper(k) != nil && s.library.folder(k).standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL ? k : nil }
    findAuthors()
  }

  /* ---------- a reference ---------- */
  /// By a reference's text, the library's paper it names, as the library stood at matchedAt.
  private var matched: [String: String?] = [:]
  private var matchedAt = -1
  /// By a reference's text, what the services found for it once Add to Library was pressed.
  private var found: [String: Lookup.Found] = [:]
  private var adding: Set<String> = []

  /// The button for a reference's card, handed back on main: Open in Library when the library has the paper, else Add
  /// to Library; the services are asked only when it is pressed.
  func button(for text: String, then: @escaping (LibraryButton?) -> Void) {
    inLibrary(text) { [weak self] key in
      guard let self else { return }
      then(key.map(LibraryButton.open) ?? (self.adding.contains(text) ? .adding : .add))
    }
  }
  private func inLibrary(_ text: String, then: @escaping (String?) -> Void) {
    guard let shelf else { return then(nil) }
    let version = shelf.library.version
    if matchedAt != version { matched = [:]; matchedAt = version }
    if let known = matched[text] { return then(known) }
    let entry = found[text]?.entry
    Self.index(shelf) { [weak self] index in
      Self.queue.async {
        let key = index.paper(for: text) ?? entry.flatMap(index.paper(for:))
        DispatchQueue.main.async {
          guard let self else { return }
          if self.matchedAt == version { self.matched[text] = .some(key) }
          then(key)
        }
      }
    }
  }
  /* the library's papers made ready for matching once a version: about 70 ms at 20,000 papers, off the main thread */
  private static let queue = DispatchQueue(label: "papers.reader.library", qos: .userInitiated)
  private static var made: (version: Int, index: ReferenceIndex)?
  private static var making: Int?
  private static var waiting: [(ReferenceIndex) -> Void] = []
  private static func index(_ shelf: Shelf, then: @escaping (ReferenceIndex) -> Void) {
    let version = shelf.library.version
    if let m = made, m.version == version { return then(m.index) }
    waiting.append(then)
    guard making != version else { return }
    making = version
    let papers = shelf.library.papers
    queue.async {
      let index = ReferenceIndex(papers)
      DispatchQueue.main.async {
        made = (version, index)
        if making == version { making = nil }
        let all = waiting; waiting = []
        for w in all { w(index) }
      }
    }
  }

  private func pressed(_ b: LibraryButton) {
    switch b {
    case .open(let key): open(key)
    case .add: add()
    case .adding: break
    }
  }
  /// In a tab, or the paper shown in the library when it has no PDF.
  private func open(_ key: String) {
    guard let shelf, let p = shelf.paper(key) else { return }
    reader?.cite.hide()
    if let pdf = p.mainDocument.flatMap({ Documents.isPDF($0) ? $0 : nil }) ?? p.files.first(where: Documents.isPDF) { shelf.open(key, pdf) }
    else { shelf.tabs.show(nil); shelf.select(key) }
  }
  /// The paper found by the reference's text, then added through the adding a paste or a drop takes, by the record's
  /// DOI or arXiv id, else its title, so its PDF and its published version come as they do for any paper.
  private func add() {
    guard let shelf, let text = reader?.cite.referenceText, adding.insert(text).inserted else { return }
    refresh(text)
    let from = url
    Task { [weak self] in
      let f = await Lookup.reference(text, added: "")
      guard let self, let shelf = self.shelf else { return }
      guard let f else {
        self.adding.remove(text)
        shelf.notice = String(localized: "Couldn’t find this paper.")
        self.refresh(text)
        return
      }
      if self.url == from { self.found[text] = f }
      let e = f.entry
      let given = e.publishedDOI ?? e.arXiv.map { "arXiv:\($0)" } ?? BibTeX.plain(e["title"] ?? "")
      shelf.addDropped(files: [], links: [given]) { [weak self] in
        self?.adding.remove(text)
        self?.refresh(text)
      }
    }
  }
  /// The button of the reference shown again, if it is still that reference's card.
  private func refresh(_ text: String) {
    guard let reader, reader.cite.referenceText == text else { return }
    button(for: text) { [weak reader] b in if reader?.cite.referenceText == text { reader?.cite.model.library = b } }
  }

  /* ---------- the paper's own authors, on its first page ---------- */
  struct Author { let rects: [CGRect]; let card: AuthorCard }
  /// On page 1, in its points: those with other papers in the library.
  private(set) var authors: [Author] = []
  private var byInitial: (version: Int, people: PeopleByInitial)?
  private var finding = 0

  func author(at p: CGPoint, onPage i: Int, of d: PDFDocument) -> Int? {
    guard i == 0, d === doc else { return nil }
    return authors.firstIndex { $0.rects.contains { $0.insetBy(dx: -2, dy: -1).contains(p) } }
  }
  func authorsShown(on page: PDFPage) -> [CGRect] {
    guard page.document === doc, page.document?.index(for: page) == 0 else { return [] }
    return authors.flatMap(\.rects)
  }

  /* their names from the paper's record, never read off the page; found on the page by their surname and given name */
  func findAuthors() {
    finding += 1
    let n = finding
    guard let shelf, let key, let p = shelf.paper(key), let url, !shelf.people.isEmpty else { setAuthors([]); return }
    if byInitial?.version != shelf.peopleVersion { byInitial = (shelf.peopleVersion, PeopleByInitial(shelf.people)) }
    let gathered = byInitial!.people
    var named: [(People.Name, AuthorCard)] = []
    for raw in p.entry.names {
      guard let name = People.parse(raw) else { continue }
      let people = gathered.people(for: name)
      let keys = Set(people.flatMap(\.papers)).subtracting([key])
      guard !keys.isEmpty else { continue }
      let papers = keys.compactMap { shelf.paper($0) }.sorted { ($0.year, $0.added, $0.key) > ($1.year, $1.added, $1.key) }
      let fullest = people.map(\.name).sorted(by: People.fuller).first ?? name.shown
      let rows = papers.prefix(3).map { q in
        AuthorCard.Paper(id: q.key, title: q.title, venue: [q.venueShown(own: shelf.venueNames), q.year].filter { !$0.isEmpty }.joined(separator: " "),
                         tags: q.tags.prefix(5).map { shelf.info.color(of: $0) })
      }
      named.append((name, AuthorCard(name: fullest, count: keys.count, papers: Array(rows))))
    }
    guard !named.isEmpty else { setAuthors([]); return }
    let names = named.map(\.0)
    Self.queue.async {
      let rects = PDFDocument(url: url)?.page(at: 0).map { Self.places(of: names, on: $0) } ?? []
      DispatchQueue.main.async { [weak self] in
        guard let self, self.finding == n, self.url == url else { return }
        self.setAuthors(zip(rects, named).compactMap { r, a in r.isEmpty ? nil : Author(rects: r, card: a.1) })
      }
    }
  }
  private func setAuthors(_ a: [Author]) {
    let was = !authors.isEmpty
    authors = a
    if was || !a.isEmpty { reader?.signs.redraw() }
  }

  /// Each name's lines on a first page, empty where it is not found: its surname with its given name or initial before
  /// it on the same line (after it, for a name written surname first), above the abstract.
  nonisolated static func places(of names: [People.Name], on page: PDFPage) -> [[CGRect]] {
    guard let s = page.string as NSString? else { return names.map { _ in [] } }
    let abstract = s.range(of: "abstract", options: .caseInsensitive)
    let head = NSRange(location: 0, length: abstract.location == NSNotFound ? min(s.length, 4000) : abstract.location)
    let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    func letter(_ i: Int) -> Bool { i >= 0 && i < s.length && CharacterSet.letters.contains(UnicodeScalar(s.character(at: i)) ?? " ") }
    func line(_ r: NSRange) -> Bool { !s.substring(with: r).contains { $0.isNewline } }
    return names.map { name in
      let family = name.written.components(separatedBy: ", ").first ?? name.shown
      let given = name.written.components(separatedBy: ", ").dropFirst().first?.split(separator: " ").first.map(String.init) ?? ""
      guard !family.isEmpty else { return [] }
      let firsts = given.isEmpty ? [] : [given, String(given.prefix(1)) + "."]
      var from = head.location
      while from < NSMaxRange(head) {
        let f = s.range(of: family, options: options, range: NSRange(location: from, length: NSMaxRange(head) - from))
        guard f.location != NSNotFound else { break }
        from = NSMaxRange(f)
        guard !letter(f.location - 1), !letter(NSMaxRange(f)) else { continue }
        var whole: NSRange?
        if firsts.isEmpty { whole = f }
        for g in firsts where whole == nil {
          let before = NSRange(location: max(0, f.location - 40), length: f.location - max(0, f.location - 40))
          let b = s.range(of: g, options: options.union(.backwards), range: before)
          if b.location != NSNotFound, !letter(b.location - 1), g.hasSuffix(".") || !letter(NSMaxRange(b)),
             line(NSRange(location: b.location, length: NSMaxRange(f) - b.location)) { whole = NSRange(location: b.location, length: NSMaxRange(f) - b.location); break }
          let after = NSRange(location: NSMaxRange(f), length: min(40, s.length - NSMaxRange(f)))
          let a = s.range(of: g, options: options, range: after)
          if a.location != NSNotFound, !letter(a.location - 1), g.hasSuffix(".") || !letter(NSMaxRange(a)),
             line(NSRange(location: f.location, length: NSMaxRange(a) - f.location)) { whole = NSRange(location: f.location, length: NSMaxRange(a) - f.location) }
        }
        if let whole, let sel = page.selection(for: whole) {
          return sel.selectionsByLine().map { $0.bounds(for: page) }.filter { !$0.isEmpty }
        }
      }
      return []
    }
  }
}

extension Reader {
  /// The wider of the button's two labels, in its capsule.
  var libraryButtonRoom: CGFloat {
    let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
    return [String(localized: "Open in Library"), String(localized: "Add to Library")]
      .map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 2 * Frame.captionInset }.max() ?? 0
  }
  /// The library's button for the reference whose card is shown, once known.
  func askLibrary(_ text: String) {
    guard let library else { return }
    cite.referenceText = text
    library.button(for: text) { [weak self] b in
      guard let self, self.cite.referenceText == text, self.cite.model.on else { return }
      self.cite.model.library = b
    }
  }

  /// On a first-page author with other papers in the library: the name tinted at once, their card after the wait a
  /// citation's card waits.
  func onAuthor(_ at: CGPoint, on page: PDFPage, index i: Int) -> Bool {
    guard let library, let doc = pdf.document, let k = library.author(at: at, onPage: i, of: doc) else { return false }
    if cite.author == k { cite.stay(); return true }
    cite.hide()
    cite.author = k
    let lines = library.authors[k].rects.map { view.convert(pdf.convert($0, from: page), from: pdf) }
    cite.tint.show(lines, night: inverted)
    cite.tintAt = pdf.scroller?.contentView.bounds.origin
    let wait = DispatchWorkItem { [weak self] in
      guard let self, self.cite.author == k, k < library.authors.count, let first = lines.first else { return }
      self.cite.waiting = nil
      let from = lines.dropFirst().reduce(first) { $0.union($1) }
      let card = library.authors[k].card
      let placed = FloatingCard<EmptyView>.place(CGSize(width: AuthorCard.width, height: card.height), by: from, in: self.cardRoom)
      self.cite.frame = placed.frame.insetBy(dx: -CitePopup.margin, dy: -CitePopup.margin)
      self.cite.shownAt = self.pdf.scroller?.contentView.bounds.origin
      self.cite.from = from
      self.cite.show(card)
    }
    cite.waiting = wait
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: wait)
    return true
  }
}

extension CitePopup {
  func show(_ card: AuthorCard) {
    var t = Transaction(animation: model.on ? nil : MarkBar.motion(true)); t.disablesAnimations = model.on
    withTransaction(t) { model.rows = []; model.image = nil; model.library = nil; model.onCard = false; model.person = card; model.on = true }
    stay(); window?.invalidateCursorRects(for: self)
  }
}

extension SignsView {
  /// The first page's authors with other papers in the library, on the tint mentions have.
  func drawAuthors() {
    guard let reader, let rects = reader.library?.authorsShown(on: page), !rects.isEmpty else { return }
    let box = page.bounds(for: .cropBox), k = bounds.width / max(box.width, 1), px = 1 / max(reader.pdf.scaleFactor, 0.01)
    AppColour.chosen().toneNS.withAlphaComponent(reader.inverted ? 0.22 : 0.10).setFill()
    for r in rects {
      let b = CGRect(x: (r.minX - box.minX) * k, y: (r.minY - box.minY) * k, width: r.width * k, height: r.height * k).insetBy(dx: -2 * px, dy: -1 * px)
      NSBezierPath(roundedRect: b, xRadius: 3 * px, yRadius: 3 * px).fill()
    }
  }
}

/* ---------- drawn ---------- */

/// A citation's card as FloatingCard draws it, its caption row holding the library's button beside the page's capsule.
/// The button's glass in a container of its own, apart from the card's.
struct LibraryCiteCard<Content: View>: View {
  @ObservedObject var model: CiteModel
  @ViewBuilder let content: () -> Content
  var body: some View {
    ZStack {
      Color.clear
      if model.on && model.image != nil && model.rows.isEmpty {
        ZStack(alignment: model.pageOnTop ? .topTrailing : .bottomTrailing) {
          GlassGroup(spacing: 0) { stack(glass: true) }
          stack(glass: false)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .ignoresSafeArea()
  }
  /// The card and its caption (`glass`), or the button alone, each laid out as the whole so the two layers agree.
  private func stack(glass: Bool) -> some View {
    VStack(alignment: .trailing, spacing: Frame.captionGap) {
      if model.pageOnTop { row(glass: glass) }
      if glass { FloatingCardBody(content: content) } else { FloatingCardBody(content: content).hidden() }
      if !model.pageOnTop { row(glass: glass) }
    }
  }
  @ViewBuilder private func row(glass: Bool) -> some View {
    if model.page != nil || model.buttonRow {
      HStack(spacing: Frame.captionGap) {
        if glass { LibraryCaptionButton(model: model).hidden() } else { LibraryCaptionButton(model: model) }
        if let p = model.page {
          if glass { FloatingCaption(text: Text("Page \(p)")) } else { FloatingCaption(text: Text("Page \(p)")).hidden() }
        }
      }
      .frame(height: Frame.captionHeight)
    }
  }
}

/// Open in Library, or Add to Library lit with the app colour, the caption's size; on a citation's card only while the
/// pointer is on the card, materializing with the card's motion, and always over a reference's citations (`always`).
struct LibraryCaptionButton: View {
  @ObservedObject var model: CiteModel
  var always = false
  var body: some View {
    GlassGroup(spacing: 0) {
      if always || model.onCard, let b = model.library {
        let title: LocalizedStringResource = switch b { case .open: "Open in Library"; case .add: "Add to Library"; case .adding: "Adding…" }
        let open = { if case .open = b { return true } else { return false } }()
        CardButton(title: title, help: title, size: .caption, lit: !open) { model.pressed(b) }
          .disabled({ if case .adding = b { return true } else { return false } }())
          .glassTransition(.materialize)
      }
    }
  }
}

/// A first-page author's card: their name and how many more papers the library has, then the newest three, then how
/// many more; a paper opened by a click.
struct AuthorCards: View {
  @ObservedObject var model: CiteModel
  var body: some View {
    GlassGroup(spacing: 0) {
      VStack(alignment: .leading, spacing: Frame.captionGap) {
        if model.on, let c = model.person {
          piece(height: AuthorCard.head) {
            HStack(spacing: 8) {
              Image(systemName: "person").foregroundStyle(.secondary)
              (Text(c.name).fontWeight(.semibold) + Text(" · ").foregroundStyle(.secondary)
                + (c.count == 1 ? Text("1 more paper in Library") : Text("\(c.count) more papers in Library")).foregroundStyle(.secondary))
                .lineLimit(1)
            }
          }
          ForEach(c.papers) { p in AuthorPaperRow(paper: p) { model.openPaper(p.id) } }
          if c.count > c.papers.count {
            piece(height: AuthorCard.more) { Text("\(c.count - c.papers.count) more").foregroundStyle(.secondary) }
          }
        }
      }
      .font(.body)
      .padding(CitePopup.margin)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .allowsHitTesting(model.on && model.person != nil)
    .ignoresSafeArea()
  }
  private func piece<C: View>(height: CGFloat, @ViewBuilder _ c: () -> C) -> some View { AuthorPiece(height: height, content: c()) }
}

struct AuthorPiece<C: View>: View {
  let height: CGFloat
  let content: C
  var body: some View {
    content.padding(.horizontal, Frame.floatingInset + 4).frame(width: AuthorCard.width, height: height, alignment: .leading)
      .appGlass(in: RoundedRectangle(cornerRadius: min(height / 2, Frame.radius), style: .continuous), floating: true)
      .glassTransition(.materialize)
  }
}

struct AuthorPaperRow: View {
  let paper: AuthorCard.Paper
  let open: () -> Void
  @State private var over = false
  var body: some View {
    AuthorPiece(height: AuthorCard.row, content:
      VStack(alignment: .leading, spacing: 2) {
        Text(paper.title).lineLimit(1).truncationMode(.tail)
        HStack(spacing: 4) {
          Text(paper.venue).foregroundStyle(.secondary).font(.subheadline)
          ForEach(paper.tags.indices, id: \.self) { i in TagDot(color: paper.tags[i]).frame(width: 7, height: 7) }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(over ? 0.06 : 0)).padding(-4))
    )
    .contentShape(Rectangle())
    .onTapGesture(perform: open)
    .onHover { over = $0 }
    .accessibilityAddTraits(.isButton)
  }
}
