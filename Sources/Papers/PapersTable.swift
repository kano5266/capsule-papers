/* the papers as a table, a paper's files in rows under it as the Finder's list opens a folder */
import AppKit
import SwiftUI
import PapersCore

extension Row {
  /* nil if the paper is gone */
  @MainActor init?(_ id: ID, in shelf: Shelf) {
    let (key, file) = Row.parts(id)
    guard let p = shelf.paper(key) else { return nil }
    self.init(id: id, paper: p, file: file, children: nil)
  }
}

/* AppKit's outline view: SwiftUI's table made a hosted view for every cell of every row that came and kept a record of
   every row. A list switched reloads the table, as Zotero's does */
struct PapersTable: NSViewRepresentable {
  @EnvironmentObject var shelf: Shelf
  @ObservedObject private var unread = ChatUnread.shared   /* a paper's reply seen or not: its title drawn again */
  let papers: [Paper]
  /// What the papers given were made from (the window's key for them): the same, the rows are not made and compared again.
  var made = ""
  @Binding var selection: Set<Row.ID>
  @Binding var order: [KeyPathComparator<Row>]   /* the window's, so what is copied follows the order shown (Window.swift) */
  var bars = EdgeInsets()   /* the card's header and footer over it (UnderBars) */

  static func ordered(_ papers: [Paper], by order: [KeyPathComparator<Row>], venues: [String: String]) -> [Paper] {
    papers.map { Row(id: $0.key, paper: $0, file: nil, children: nil, venueName: $0.venueShown(own: venues)) }.sorted(using: order).map(\.paper)
  }
  static func toTrash(_ rows: [Row]) -> [Row] {
    let papers = Set(rows.filter { $0.file == nil }.map(\.paper.key))
    return rows.filter { $0.file == nil || !papers.contains($0.paper.key) }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let c = context.coordinator
    let t = PapersOutline()
    t.style = .inset
    t.usesAlternatingRowBackgroundColors = false
    t.backgroundColor = .clear
    t.allowsMultipleSelection = true
    t.allowsColumnReordering = true
    t.allowsColumnResizing = true
    t.rowHeight = 30
    t.intercellSpacing = NSSize(width: 17, height: 0)
    t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    t.indentationPerLevel = 16
    t.autoresizesOutlineColumn = false
    t.floatsGroupRows = false
    for col in PapersColumns.set.make() { t.addTableColumn(col) }
    t.outlineTableColumn = t.tableColumn(withIdentifier: PapersColumns.title)
    PapersColumns.set.restore(t)
    let header = BareHeaderView(frame: t.headerView?.frame ?? NSRect(x: 0, y: 0, width: 0, height: 28))
    header.menu = PapersColumns.set.headerMenu(for: t)
    t.headerView = header
    t.dataSource = c
    t.delegate = c
    t.target = c
    t.doubleAction = #selector(Coordinator.opened(_:))
    t.registerForDraggedTypes([.fileURL])
    t.setDraggingSourceOperationMask([.copy, .generic], forLocal: true)   /* a tag's row copies, the Trash moves (PaperDrop) */
    t.setDraggingSourceOperationMask(.copy, forLocal: false)
    t.draggingDestinationFeedbackStyle = .regular
    c.table = t
    DispatchQueue.main.async { t.sizeToFit() }   /* once the table has a width */
    let s = BareScroll()
    s.documentView = t
    s.hasVerticalScroller = true
    s.autohidesScrollers = true
    s.drawsBackground = false
    return s
  }

  func updateNSView(_ s: NSScrollView, context: Context) {
    let c = context.coordinator
    c.parent = self
    if s.isHidden != context.environment.underReader { s.isHidden = context.environment.underReader }
    guard let t = c.table else { return }
    (s as? BareScroll)?.bars = NSEdgeInsets(top: bars.top, left: 0, bottom: bars.bottom, right: 0)
    /* made and compared on every update of the window, the rows took a second a click at 20,000 papers */
    let given = "\(made)|\(order.map { "\($0.keyPath)\($0.order == .forward)" })"
    if made.isEmpty || given != c.given {
      c.given = given
      c.show(shelf.catalog.rows(of: papers, sortedBy: order), in: t)
      c.sorted(order, in: t)
    }
    if c.unread != unread.docs {
      c.unread = unread.docs
      let shown = t.rows(in: t.visibleRect), title = t.column(withIdentifier: PapersColumns.title)
      if shown.length > 0, title >= 0 { t.reloadData(forRowIndexes: IndexSet(integersIn: shown.location..<(shown.location + shown.length)), columnIndexes: [title]) }
    }
    c.select(selection, in: t)
  }

  /* an item for each row, kept by its id, so a paper opened stays open as the rows are given again */
  @MainActor final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var parent: PapersTable!
    weak var table: PapersOutline?
    private var items: [Item] = []
    private var byID: [Row.ID: Item] = [:]
    private var opened: Set<Row.ID> = []   /* the papers open to their files */
    private var quiet = false   /* the table set from the window: its own notices not sent back */
    var given = ""   /* what the rows shown were made from (PapersTable.made and the order) */
    var unread: Set<String> = []   /* the replies not yet seen the titles were drawn with */

    final class Item: NSObject {
      var row: Row
      var kids: [Item] = []
      init(_ row: Row) { self.row = row }
    }

    func show(_ rows: [Row], in t: NSOutlineView) {
      let same = rows.count == items.count && zip(rows, items).allSatisfy { $0.id == $1.row.id && ($0.children?.map(\.id) ?? []) == $1.kids.map(\.row.id) }
      if same {
        for (r, i) in zip(rows, items) {
          i.row = r
          for (k, ki) in zip(r.children ?? [], i.kids) { ki.row = k }
        }
        let shown = t.rows(in: t.visibleRect)
        if shown.length > 0 { t.reloadData(forRowIndexes: IndexSet(integersIn: shown.location..<(shown.location + shown.length)), columnIndexes: IndexSet(integersIn: 0..<t.numberOfColumns)) }
        return
      }
      quiet = true
      defer { quiet = false }
      items = rows.map { r in
        let i = byID[r.id] ?? Item(r)
        i.row = r
        i.kids = (r.children ?? []).map { k in let ki = byID[k.id] ?? Item(k); ki.row = k; return ki }
        return i
      }
      byID = [:]
      for i in items { byID[i.row.id] = i; for k in i.kids { byID[k.row.id] = k } }
      opened = opened.filter { byID[$0] != nil }
      t.reloadData()
      for id in opened { if let i = byID[id] { t.expandItem(i) } }
      shownSelection = []
    }

    func sorted(_ order: [KeyPathComparator<Row>], in t: NSOutlineView) {
      let want = PapersColumns.set.descriptors(for: order)
      let column = want.first.flatMap { t.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier($0.key ?? "")) }
      if t.highlightedTableColumn !== column { t.highlightedTableColumn = column }
      guard t.sortDescriptors != want else { return }
      quiet = true
      t.sortDescriptors = want
      quiet = false
    }
    func outlineView(_ t: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
      guard !quiet, let first = t.sortDescriptors.first, let o = PapersColumns.set.order(for: first) else { return }
      parent.order = [o]
    }

    private var shownSelection: Set<Row.ID> = []
    func select(_ ids: Set<Row.ID>, in t: NSOutlineView) {
      guard ids != shownSelection || IndexSet(ids.compactMap { byID[$0] }.map { t.row(forItem: $0) }.filter { $0 >= 0 }) != t.selectedRowIndexes else { return }
      let new = ids.subtracting(shownSelection)
      shownSelection = ids
      let rows = IndexSet(ids.compactMap { byID[$0] }.map { t.row(forItem: $0) }.filter { $0 >= 0 })
      guard rows != t.selectedRowIndexes else { return }
      quiet = true
      t.selectRowIndexes(rows, byExtendingSelection: false)
      quiet = false
      /* a table not yet laid out has no rows in view, and is scrolled */
      if let first = new.compactMap({ byID[$0] }).map({ t.row(forItem: $0) }).filter({ $0 >= 0 }).min() {
        DispatchQueue.main.async { if first < t.numberOfRows { t.scrollRowToVisible(first) } }
      }
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
      guard !quiet, let t = table else { return }
      let ids = Set(t.selectedRowIndexes.compactMap { (t.item(atRow: $0) as? Item)?.row.id })
      shownSelection = ids
      if parent.selection != ids { parent.selection = ids }
    }

    /* ---------- the rows ---------- */

    func outlineView(_ t: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
      item == nil ? items.count : (item as? Item)?.kids.count ?? 0
    }
    func outlineView(_ t: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
      item == nil ? items[index] : (item as! Item).kids[index]
    }
    func outlineView(_ t: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? Item)?.kids.isEmpty ?? true) }
    func outlineViewItemDidExpand(_ n: Notification) {
      if let i = n.userInfo?["NSObject"] as? Item { opened.insert(i.row.id); redraw(i) }
    }
    func outlineViewItemDidCollapse(_ n: Notification) {
      if let i = n.userInfo?["NSObject"] as? Item { opened.remove(i.row.id); redraw(i) }
    }
    /* closed, a paper's title row carries its files' doubt */
    private func redraw(_ i: Item) {
      guard let t = table else { return }
      let r = t.row(forItem: i)
      if r >= 0 { t.reloadData(forRowIndexes: [r], columnIndexes: IndexSet(integersIn: 0..<t.numberOfColumns)) }
    }

    func outlineView(_ t: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
      guard let column, let i = item as? Item, let shelf = parent?.shelf else { return nil }
      return PapersColumns.cell(column.identifier.rawValue, i.row, open: opened.contains(i.row.id), shelf: shelf, in: t)
    }

    /* ---------- out and in ---------- */

    func outlineView(_ t: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
      guard let r = (item as? Item)?.row, let shelf = parent?.shelf else { return nil }
      return shelf.pasteboardItem(r.paper.key, r.file)
    }
    func outlineView(_ t: NSOutlineView, draggingSession s: NSDraggingSession, willBeginAt p: NSPoint, forItems items: [Any]) {
      s.draggingFormation = .list
    }
    /* a PDF dropped on a row attached to its paper, as Zotero's */
    func outlineView(_ t: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
      guard info.draggingSource == nil, !urls(info).isEmpty else { return [] }
      let under = t.row(at: t.convert(info.draggingLocation, from: nil))
      if under >= 0, let i = t.item(atRow: under) as? Item {
        t.draggingDestinationFeedbackStyle = .regular
        t.setDropItem(t.parent(forItem: i) ?? i, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .copy
      }
      guard TableLook.background != nil else { return [] }
      t.draggingDestinationFeedbackStyle = .none
      t.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
      return .copy
    }
    func outlineView(_ t: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
      if let i = item as? Item { parent.shelf.attachDropped(urls(info), to: i.row.paper.key); return true }
      return TableLook.background?(urls(info)) ?? false
    }
    private func urls(_ info: any NSDraggingInfo) -> [URL] { (info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? [] }

    /* ---------- opening and the menus ---------- */

    @objc func opened(_ sender: Any?) {
      guard let t = table else { return }
      let r = t.clickedRow >= 0 ? t.clickedRow : t.selectedRow
      if let i = t.item(atRow: r) as? Item { parent.shelf.open(i.row.paper.key, i.row.file) }
    }
    func menu(at r: Int) -> NSMenu? {
      guard let t = table, let shelf = parent?.shelf, let clicked = t.item(atRow: r) as? Item else { return nil }
      let ids = t.selectedRowIndexes.contains(r) ? t.selectedRowIndexes.compactMap { (t.item(atRow: $0) as? Item)?.row.id } : [clicked.row.id]
      let rows = ids.compactMap { Row($0, in: shelf) }
      if rows.count > 1 { return NSHostingMenu(rootView: RowsMenu(shelf: shelf, rows: rows)) }
      return rows.first.map { NSHostingMenu(rootView: RowMenu(shelf: shelf, row: $0)) }
    }

    func outlineViewColumnDidMove(_ n: Notification) { if let t = table { PapersColumns.set.save(t) } }
    func outlineViewColumnDidResize(_ n: Notification) { if let t = table { PapersColumns.set.save(t) } }
    func outlineView(_ t: NSOutlineView, shouldReorderColumn from: Int, toColumn to: Int) -> Bool {
      t.tableColumns[from].identifier != PapersColumns.title && to > 0
    }
  }
}

final class PapersOutline: NSOutlineView {
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { TableLook.refresh() }
  }
  override func keyDown(with e: NSEvent) {
    if [36, 76].contains(e.keyCode), e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, selectedRow >= 0,
       let c = delegate as? PapersTable.Coordinator {
      c.opened(nil)
      return
    }
    super.keyDown(with: e)
  }
  override func menu(for e: NSEvent) -> NSMenu? {
    let r = row(at: convert(e.locationInWindow, from: nil))
    guard r >= 0, let c = delegate as? PapersTable.Coordinator else { return nil }
    return c.menu(at: r)
  }
  /* Edit › Copy: the rows as a drag carries them */
  @objc func copy(_ sender: Any?) {
    guard let shelf = (delegate as? PapersTable.Coordinator)?.parent?.shelf else { return }
    shelf.copyRows(shelf.chosenRows)
  }
  override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    item.action == #selector(copy(_:)) ? selectedRow >= 0 : super.validateUserInterfaceItem(item)
  }
}

/* AppKit's header view fills its row before its cells draw, a band apart from the card */
final class BareHeaderView: NSTableHeaderView {
  override func draw(_ dirty: NSRect) {
    guard let t = tableView else { return }
    for (i, c) in t.tableColumns.enumerated() where !c.isHidden {
      let r = headerRect(ofColumn: i)
      guard r.intersects(dirty) else { continue }
      c.headerCell.draw(withFrame: r, in: self)
      if c === t.highlightedTableColumn, let d = t.sortDescriptors.first, let cell = c.headerCell as? NSTableHeaderCell {
        cell.drawSortIndicator(withFrame: r, in: self, ascending: d.ascending, priority: 0)
      }
    }
  }
}

/* the rows run on under the card's bars, as SwiftUI's table did; the header's clip view's fill behind the column names
   made a band apart from the card */
final class BareScroll: NSScrollView {
  /* the bars' heights, from SwiftUI's safe area (UnderBars) */
  var bars = NSEdgeInsets() {
    didSet {
      guard bars.top != oldValue.top || bars.bottom != oldValue.bottom else { return }
      automaticallyAdjustsContentInsets = false
      contentInsets = bars
      scrollerInsets = bars
      TableLook.edge(self)
    }
  }
  override func tile() {
    super.tile()
    for case let c as NSClipView in subviews where c.documentView is NSTableHeaderView { c.drawsBackground = false }
    TableLook.edge(self)
  }
  override func reflectScrolledClipView(_ c: NSClipView) {
    super.reflectScrolledClipView(c)
    TableLook.edge(self)
  }
}

struct UnderBars<Table: View>: View {
  let table: (EdgeInsets) -> Table
  var body: some View {
    GeometryReader { g in table(g.safeAreaInsets).ignoresSafeArea(.container, edges: .vertical) }
  }
}

@MainActor enum PapersColumns {
  static let title = NSUserInterfaceItemIdentifier("title")
  typealias Spec = TableColumns<Row>.Spec
  /* what a reference prints in the text's colour, what the library keeps about a paper grey */
  static let set = TableColumns<Row>(kept: "papersColumns", swiftUI: "columns", [
    Spec(id: "title", name: String(localized: "Title"), width: 250, min: 160, max: 10000, order: { KeyPathComparator(\Row.title, order: $0) }),
    Spec(id: "star", name: "", width: 18, min: 18, max: 18, fixed: true, order: { KeyPathComparator(\Row.starredSort, order: $0) }),
    Spec(id: "reading", name: String(localized: "Reading Status"), width: 62, min: 62, max: 62, fixed: true, order: { KeyPathComparator(\Row.readingSort, order: $0) }),
    Spec(id: "key", name: String(localized: "Key", comment: "a paper's citation key"), width: 150, min: 80, max: 10000, hidden: true, order: { KeyPathComparator(\Row.key, order: $0) }),
    Spec(id: "authors", name: String(localized: "Authors"), width: 110, min: 70, max: 10000, order: { KeyPathComparator(\Row.authors, order: $0) }),
    Spec(id: "year", name: String(localized: "Year"), width: 40, min: 40, max: 40, fixed: true, order: { KeyPathComparator(\Row.year, order: $0) }),
    Spec(id: "venue", name: String(localized: "Venue"), width: 90, min: 60, max: 10000, order: { KeyPathComparator(\Row.venue, order: $0) }),
    Spec(id: "type", name: String(localized: "Type", comment: "a paper's BibTeX type"), width: 90, min: 60, max: 10000, hidden: true, order: { KeyPathComparator(\Row.type, order: $0) }),
    Spec(id: "id", name: String(localized: "ID"), width: 150, min: 80, max: 10000, hidden: true, order: { KeyPathComparator(\Row.ident, order: $0) }),
    Spec(id: "tags", name: String(localized: "Tags"), width: 56, min: 36, max: 110, order: { KeyPathComparator(\Row.tagNames, order: $0) }),
    Spec(id: "files", name: String(localized: "Files"), width: 54, min: 54, max: 54, fixed: true, order: { KeyPathComparator(\Row.fileCount, order: $0) }),
    Spec(id: "added", name: String(localized: "Added", comment: "the day a paper came into the library"), width: 62, min: 62, max: 62, fixed: true, order: { KeyPathComparator(\Row.added, order: $0) }),
  ])

  /* ---------- the cells ---------- */

  static func cell(_ column: String, _ r: Row, open: Bool, shelf: Shelf, in t: NSTableView) -> NSView {
    let own = r.file == nil
    switch column {
    case "title":
      let c: TitleCellView = Cells.made("title", in: t, TitleCellView.init)
      c.show(r, new: own && shelf.isNew(r.paper.key), chat: own && ChatUnread.shared.has("paper:" + r.paper.key), doubt: r.file.flatMap { shelf.doubt(r.paper.key, $0) } ?? (open ? nil : shelf.doubts(of: r.paper).first?.doubt))
      return c
    case "star":
      let c: StarCellView = Cells.made("star", in: t, StarCellView.init)
      c.isHidden = !own
      c.show(on: own && r.paper.starred) { shelf.toggleStar(.papers([r.paper.key])) }
      return c
    case "reading":
      let c: ReadingCellView = Cells.made("reading", in: t, ReadingCellView.init)
      c.isHidden = !own
      c.show(r.paper.reading) { shelf.turnReading(r.paper.key) }
      return c
    case "tags":
      let c: TagsCellView = Cells.made("tags", in: t, TagsCellView.init)
      c.show(own ? r.paper.tags : [], info: shelf.info)
      return c
    case "files":
      let c: FilesCellView = Cells.made("files", in: t, FilesCellView.init)
      c.show(own ? r.paper : nil)
      return c
    case "key": return Cells.text("key", in: t, r.key, mono: true, grey: true)
    case "authors": return Cells.text("authors", in: t, r.authors)
    case "year": return Cells.text("year", in: t, r.year, digits: true)
    case "venue": return Cells.text("venue", in: t, r.venue)
    case "type": return Cells.text("type", in: t, r.type, grey: true)
    case "id": return Cells.text("id", in: t, r.ident, mono: true, grey: true)
    default: return Cells.text("added", in: t, Day.short(r.added), digits: true, grey: true)
    }
  }
}

struct FileMarks: View {
  let paper: Paper
  var body: some View {
    HStack(spacing: 4) {
      if paper.hasPDF { Image(systemName: "doc") }
      if !paper.marked.isEmpty { Image(systemName: "pencil") }
      if paper.files.contains(Documents.note(paper.key)) { Image(systemName: "note.text") }
      if paper.files.isEmpty { Text("—").foregroundStyle(.tertiary) }
    }
    .imageScale(.small).foregroundStyle(.secondary)
  }
}

/* as Mail's dot for unread mail */
struct NewDot: View {
  @Environment(\.appColour) private var colour
  var body: some View {
    Circle().fill(colour.pen).frame(width: 7, height: 7).accessibilityLabel(Text("New", comment: "a paper just added, not yet looked at"))
  }
}

struct StarButton: View {
  enum Look { case cell, header }
  let on: Bool
  var look: Look = .cell
  let toggle: () -> Void
  @State private var over = false

  var body: some View {
    switch look {
    case .cell:
      Button(action: toggle) {
        Image(systemName: symbol)
          .foregroundStyle(on ? AnyShapeStyle(Color.yellow) : AnyShapeStyle(.tertiary))
          .opacity(on || over ? 1 : 0)
          .frame(width: 16).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { over = $0 }
      .help(Text(help)).accessibilityLabel(Text(name)).accessibilityAddTraits(.isToggle)
    case .header:
      CardButton(symbol: symbol, help: help, name: name, tint: on ? .yellow : nil, action: toggle)
        .accessibilityAddTraits(.isToggle)
    }
  }
  private var symbol: String { on ? "star.fill" : "star" }
  private var help: LocalizedStringResource { on ? "Unstar (⇧⌘L)" : LocalizedStringResource("Star (⇧⌘L)", comment: "verb") }
  private var name: LocalizedStringResource { on ? "Starred" : "Not starred" }
}

struct ReadingChip: View {
  let reading: Reading?
  let turn: () -> Void
  @State private var over = false

  var body: some View {
    let shown = reading ?? .toRead
    let ink: AnyShapeStyle = reading == .toRead ? AnyShapeStyle(Color.orange) : reading == .read ? AnyShapeStyle(Color(nsColor: .systemGray)) : AnyShapeStyle(.tertiary)
    Button(action: turn) {
      Text(shown.label)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(ink)
        .padding(.horizontal, 7).frame(height: 18)
        .overlay(Capsule().strokeBorder(ink, lineWidth: 1.2))
        .opacity(reading != nil || over ? 1 : 0)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { over = $0 }
    .help(reading == nil ? String(localized: "Mark as To Read") : reading == .toRead ? String(localized: "Mark as Read") : String(localized: "Clear Reading Status"))
    .accessibilityLabel(reading.map { String(localized: "Reading Status: \($0.label)") } ?? String(localized: "No Reading Status"))
  }
}

struct ReadingMenu: View {
  let shelf: Shelf
  let keys: [String]
  var body: some View {
    Menu("Reading Status") {
      ForEach([Reading?.some(.toRead), .some(.read), nil], id: \.self) { r in
        Toggle(r?.label ?? String(localized: "None"), isOn: Binding(get: { shelf.reading(keys, is: r) }, set: { _ in shelf.setReading(keys, r) }))
      }
    }
    .disabled(keys.isEmpty)
  }
}

struct RowMenu: View {
  let shelf: Shelf   /* handed, not read from the environment: a table's menu is drawn apart from the window, as its cells are */
  let row: Row
  var body: some View {
    let key = row.paper.key
    Button(String(localized: "Open", comment: "verb: open the paper")) { shelf.open(key, row.file) }
    if let f = row.file, Documents.isPDF(f), row.paper.originals.contains(Documents.original(of: f)) { Button("Open Original") { shelf.openOriginal(key, f) } }
    if let f = row.file, f != Documents.note(key) {
      Menu("Use As") {
        ForEach(Documents.roles(for: f), id: \.self) { r in
          Button { shelf.setRole(key, f, r) } label: {
            if Documents.role(of: f, key: key) == r { Label(r.label, systemImage: "checkmark") } else { Text(r.label) }
          }
        }
      }
    }
    if let f = row.file, shelf.doubt(key, f) != nil {
      Divider()
      Button("Add as New Paper") { shelf.addAsNewPaper(key, f) }
      Button("Keep Here") { shelf.keepHere(key, f) }
      Divider()
    }
    if row.file == nil { Button(row.paper.starred ? String(localized: "Unstar") : String(localized: "Star", comment: "verb")) { shelf.toggleStar(.papers([key])) } }
    if row.file == nil { ReadingMenu(shelf: shelf, keys: [key]) }
    if row.file == nil, !row.paper.hasPDF { Button("Find PDF") { shelf.findPDFs([key]) } }
    Button("Show in Finder") { shelf.reveal(key, row.file) }
    if let u = shelf.opened(key, row.file) { ShareLink(item: u) { Text("Share…") } }
    Divider()
    /* a file copied as the Finder copies one, the file itself */
    if let f = row.file {
      Button("Copy \u{201C}\(f)\u{201D}") { shelf.copyRows([(key, f)]) }
    } else {
      Button("Copy \(shelf.cite([key]))") { shelf.copyCitation([key]) }
      Button("Copy Reference") { shelf.copyReference([key]) }
      Button("Copy [@\(key)]") { shelf.copyPandoc([key]) }
      Button("Copy BibTeX") { shelf.copyBibTeX([key]) }
    }
    Button("Copy Path") { shelf.copyPaths([(key, row.file)]) }
    Divider()
    Button(row.file == nil ? String(localized: "Move Paper to Trash") : String(localized: "Move to Trash")) { shelf.trash(key, row.file) }
  }
}

struct RowsMenu: View {
  let shelf: Shelf
  let rows: [Row]
  var body: some View {
    let keys = shelf.chosen.isEmpty ? Array(Set(rows.map(\.paper.key))).sorted() : shelf.chosen
    if rows.contains(where: { !$0.paper.hasPDF }) { Button("Find PDFs") { shelf.findPDFs(keys) } }
    if Set(rows.map(\.paper.key)).count > 1 { Button("Merge Papers…") { shelf.merge(keys) } }
    ReadingMenu(shelf: shelf, keys: keys)
    Divider()
    if rows.allSatisfy({ $0.file == nil }) {
      Button("Copy Citation") { shelf.copyCitation(keys) }
      Button("Copy Reference") { shelf.copyReference(keys) }
      Button("Copy BibTeX") { shelf.copyBibTeX(keys) }
    } else if rows.allSatisfy({ $0.file != nil }) {
      Button(inflected("Copy ^[\(rows.count) Item](inflect: true)")) { shelf.copyRows(rows.map { ($0.paper.key, $0.file) }) }
    }
    Button("Copy Paths") { shelf.copyPaths(rows.map { ($0.paper.key, $0.file) }) }
    Divider()
    let gone = PapersTable.toTrash(rows)
    Button(gone.count == 1 ? String(localized: "Move to Trash") : inflected("Move ^[\(gone.count) Item](inflect: true) to Trash")) { shelf.trash(gone.map { ($0.paper.key, $0.file) }) }
  }
}

extension EnvironmentValues {
  /* the papers' card kept under a paper read: its AppKit lists hidden there as AppKit hides a view. SwiftUI's opacity,
     hidden() and allowsHitTesting do not reach AppKit, and a list's click recognizers, once a click series began on the
     list, kept taking its next click after the reader covered them (measured on macOS 27.2) */
  @Entry var underReader = false
}
