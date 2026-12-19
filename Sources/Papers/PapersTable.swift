/* the papers as a table, a paper's files in rows under it as the Finder's list opens a folder */
import AppKit
import SwiftUI
import PapersCore

extension Row {
  /* nil if the paper is gone */
  @MainActor convenience init?(_ id: ID, in shelf: Shelf) {
    let (key, file) = Row.parts(id)
    guard let p = shelf.paper(key) else { return nil }
    self.init(id: id, paper: p, file: file, children: nil)
  }
}

/* AppKit's table: SwiftUI's table made a hosted view for every cell of every row that came and kept a record of every
   row */
struct PapersTable: NSViewRepresentable {
  @Environment(Shelf.self) var shelf
  @ObservedObject private var unread = ChatUnread.shared   /* a paper's reply seen or not: its title drawn again */
  let list: [Int32]   /* the papers shown, by the catalog's numbers, in `order` */
  /// What the list given was made from (the window's key for it, its order in it): the same, the rows are not given again.
  var made = ""
  @Binding var selection: Set<Row.ID>
  @Binding var order: [KeyPathComparator<Row>]   /* the window's, so what is copied follows the order shown (Window.swift) */
  var bars = EdgeInsets()   /* the card's header and footer over it (UnderBars) */
  var found: (Coordinator) -> Void = { _ in }   /* the window asks the table for its order of the papers chosen */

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
    let t = PapersRows()
    t.style = .inset
    t.usesAlternatingRowBackgroundColors = false
    t.backgroundColor = .clear
    t.allowsMultipleSelection = true
    t.allowsColumnReordering = true
    t.allowsColumnResizing = true
    t.rowHeight = 30
    t.intercellSpacing = NSSize(width: 17, height: 0)
    t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    for col in PapersColumns.set.make() { t.addTableColumn(col) }
    PapersColumns.set.restore(t)
    let header = BareHeaderView(frame: t.headerView?.frame ?? NSRect(x: 0, y: 0, width: 0, height: 28))
    header.menu = PapersColumns.set.headerMenu(for: t)
    t.headerView = header
    t.dataSource = c
    t.delegate = c
    t.target = c
    t.doubleAction = #selector(Coordinator.opened(_:))
    t.registerForDraggedTypes([.fileURL, TagDrag.type])
    t.setDraggingSourceOperationMask([.copy, .generic], forLocal: true)   /* a tag's row copies, the Trash moves (PaperDrop) */
    t.setDraggingSourceOperationMask(.copy, forLocal: false)
    t.draggingDestinationFeedbackStyle = .regular
    c.table = t
    found(c)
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
    if made.isEmpty || made != c.given {
      c.given = made
      c.show(list, in: t)
      c.sorted(order, in: t)
    }
    if c.unread != unread.docs {
      c.unread = unread.docs
      let shown = t.rows(in: t.visibleRect), title = t.column(withIdentifier: PapersColumns.title)
      if shown.length > 0, title >= 0 { c.fill(shown.location..<(shown.location + shown.length), columns: "title", in: t) }
    }
    /* the library's settings, not its papers: a retraction seen redraws no row on its own */
    if c.seen != shelf.info.retractionsSeen {
      c.seen = shelf.info.retractionsSeen
      let shown = t.rows(in: t.visibleRect)
      if shown.length > 0 { c.fill(shown.location..<(shown.location + shown.length), in: t) }
    }
    c.select(selection, in: t)
  }

  /* the table holds no object per row: a row is a paper of the list, by its number, or one of an opened paper's files
     under it, worked out when AppKit asks. A list given is told to the table as rows added or taken away at the end,
     and the cells in view are given their new rows where they are. An outline view knows its rows by items and keeps
     what it learned of each, whether it opens most: a list given again had to correct that row by row, and at 20,000
     papers a first search letter, turning thousands, held the window 507 to 531 ms, 33 ms without */
  @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var parent: PapersTable!
    weak var table: PapersRows?
    private var list: [Int32] = []   /* the list's papers by number, in the table's order */
    private var opened: Set<Row.ID> = []   /* the papers open to their files, kept across lists */
    /* the opened papers in this list: each one's place in the list and its number of files, in order */
    private struct Span: Equatable { let at: Int, files: Int }
    private var spans: [Span] = []
    private var total = 0
    private var quiet = false   /* the table set from the window: its own notices not sent back */
    var given = ""   /* what the rows shown were made from (PapersTable.made and the order) */
    var unread: Set<String> = []   /* the replies not yet seen the titles were drawn with */
    var seen: [String]?   /* the retractions seen the rows were drawn with */
    private var drawn = -1   /* the shelf's papersVersion the rows were last drawn for */
    private var catalog: Catalog? { parent?.shelf.catalog }

    /* the keys given in the order the table shows them: from the table's chosen rows when they are the papers given, so
       a click costs the papers chosen and not every row; through the list else */
    func inOrder(_ keys: Set<String>) -> [String] {
      if let t = table {
        var out: [String] = [], seen = Set<String>()
        for r in t.selectedRowIndexes {
          if let k = key(r), seen.insert(k).inserted { out.append(k) }
        }
        if seen == keys { return out }
      }
      guard let catalog else { return [] }
      return list.map(catalog.key).filter(keys.contains)
    }

    /* ---------- rows and places ---------- */

    /// The paper's place in the list for a table row, and the file's place among its files on a file's row.
    func place(_ r: Int) -> (paper: Int, file: Int?)? {
      guard r >= 0, r < total else { return nil }
      var before = 0
      for s in spans {
        let at = s.at + before
        if r <= at { break }
        if r <= at + s.files { return (s.at, r - at - 1) }
        before += s.files
      }
      return (r - before, nil)
    }
    /// The row shown at a table row: a paper's, or one of its files'.
    func row(_ r: Int) -> Row? {
      guard let p = place(r), let catalog, let paper = catalog.row(list[p.paper]) else { return nil }
      guard let f = p.file else { return paper }
      guard let kids = paper.children, f < kids.count else { return nil }
      return kids[f]
    }
    private func key(_ r: Int) -> String? { place(r).flatMap { p in catalog.map { $0.key(list[p.paper]) } } }
    /// The table row of the paper at that place in the list.
    func tableRow(ofPaper i: Int) -> Int { i + spans.prefix { $0.at < i }.reduce(0) { $0 + $1.files } }
    func isOpen(_ r: Int) -> Bool {
      guard let p = place(r), p.file == nil, let catalog else { return false }
      return opened.contains(catalog.key(list[p.paper]))
    }
    func opens(_ r: Int) -> Bool {
      guard let p = place(r), p.file == nil, let catalog else { return false }
      return catalog.opens(list[p.paper])
    }

    private func span() {
      spans = []
      if !opened.isEmpty, let catalog {
        let numbers = Set(opened.compactMap(catalog.number(of:)))
        for (k, n) in list.enumerated() where numbers.contains(n) {
          if let files = catalog.row(n)?.children?.count, files > 0 { spans.append(Span(at: k, files: files)) }
        }
      }
      total = list.count + spans.reduce(0) { $0 + $1.files }
    }

    /* ---------- a list given ---------- */

    func show(_ new: [Int32], in t: NSTableView) {
      guard let catalog else { return }
      let same = new == list
      let moved = parent.shelf.papersMoved, fresh = moved.version != drawn
      drawn = moved.version
      let before = total, kept = spans
      list = new
      span()
      quiet = true
      defer { quiet = false }
      if total != before {
        t.beginUpdates()
        if total < before { t.removeRows(at: IndexSet(total..<before), withAnimation: []) }
        else { t.insertRows(at: IndexSet(before..<total), withAnimation: []) }
        t.endUpdates()
      }
      let shown = t.rows(in: t.visibleRect)
      let inView = shown.location..<(shown.location + shown.length)
      if !same || total != before || spans != kept {
        fill(inView, in: t)
        shownSelection = []
      } else if fresh {
        /* only the rows in view of the papers the catalog was made again for: a star redrew every row in view */
        let numbers = Set(moved.keys.compactMap(catalog.number(of:)))
        fill(inView.filter { r in moved.whole || place(r).map { numbers.contains(list[$0.paper]) } ?? false }, in: t)
      }
    }

    /* the cells already in view given the rows now at their places */
    func fill<S: Sequence<Int>>(_ rs: S, columns only: String? = nil, in t: NSTableView) {
      guard let shelf = parent?.shelf else { return }
      for r in rs {
        guard let e = row(r) else { continue }
        for (c, col) in t.tableColumns.enumerated() where !col.isHidden && (only == nil || col.identifier.rawValue == only) {
          guard let v = t.view(atColumn: c, row: r, makeIfNecessary: false) else { continue }
          _ = PapersColumns.cell(col.identifier.rawValue, e, open: e.file == nil && opened.contains(e.id), shelf: shelf, in: t, into: v)
        }
      }
    }

    func sorted(_ order: [KeyPathComparator<Row>], in t: NSTableView) {
      let want = PapersColumns.set.descriptors(for: order)
      let column = want.first.flatMap { t.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier($0.key ?? "")) }
      if t.highlightedTableColumn !== column { t.highlightedTableColumn = column }
      guard t.sortDescriptors != want else { return }
      quiet = true
      t.sortDescriptors = want
      quiet = false
    }
    func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
      guard !quiet, let first = t.sortDescriptors.first, let o = PapersColumns.set.order(for: first) else { return }
      parent.order = [o]
    }

    /* ---------- the chosen rows ---------- */

    /* the table rows of these ids: each paper found in the list by its number, a file under its paper when it is open */
    private func rows(of ids: Set<Row.ID>) -> IndexSet {
      guard !ids.isEmpty, let catalog else { return [] }
      let papers = Dictionary(ids.map { (Row.parts($0).key, $0) }, uniquingKeysWith: { a, _ in a })
      let numbers = Set(papers.keys.compactMap(catalog.number(of:)))
      var out = IndexSet()
      for (k, n) in list.enumerated() where numbers.contains(n) {
        let tr = tableRow(ofPaper: k), key = catalog.key(n)
        if ids.contains(key) { out.insert(tr) }
        if opened.contains(key), let kids = catalog.row(n)?.children {
          for (f, file) in kids.enumerated() where ids.contains(file.id) { out.insert(tr + 1 + f) }
        }
      }
      return out
    }
    private var shownSelection: Set<Row.ID> = []
    func select(_ ids: Set<Row.ID>, in t: NSTableView) {
      guard handing == nil else { return }   /* the window's is older than the table's own until it is handed over */
      guard ids != shownSelection || Set(t.selectedRowIndexes.compactMap { row($0)?.id }) != ids else { return }
      let new = ids.subtracting(shownSelection)
      shownSelection = ids
      let want = rows(of: ids)
      guard want != t.selectedRowIndexes else { return }
      quiet = true
      t.selectRowIndexes(want, byExtendingSelection: false)
      quiet = false
      /* a table not yet laid out has no rows in view, and is scrolled */
      if !new.isEmpty, let first = want.first(where: { row($0).map { new.contains($0.id) } ?? false }) {
        DispatchQueue.main.async { if first < t.numberOfRows { t.scrollRowToVisible(first) } }
      }
    }
    func tableViewSelectionDidChange(_ n: Notification) {
      guard !quiet, let t = table else { return }
      let ids = Set(t.selectedRowIndexes.compactMap { row($0)?.id })
      shownSelection = ids
      /* the highlight drawn in a frame of its own; the rows chosen handed to the card after it, the last chosen by then */
      let due = handing != nil
      handing = ids
      guard !due else { return }
      Pick.afterFrame { [weak self] in
        guard let self, let ids = handing else { return }
        handing = nil
        if parent.selection != ids { parent.selection = ids }
      }
    }
    private var handing: Set<Row.ID>?

    /* ---------- the rows ---------- */

    func numberOfRows(in t: NSTableView) -> Int { total }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { let v = PaperRowView(); v.rows = self; return v }
    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row r: Int) -> NSView? {
      guard let column, let e = row(r), let shelf = parent?.shelf else { return nil }
      return PapersColumns.cell(column.identifier.rawValue, e, open: e.file == nil && opened.contains(e.id), shelf: shelf, in: t)
    }

    /* ---------- a paper opened to its files ---------- */

    /* the files slide in and out under their paper, as an outline view's do */
    func toggle(_ r: Int) {
      guard let t = table, let p = place(r), p.file == nil, let catalog else { return }
      let key = catalog.key(list[p.paper])
      guard let files = catalog.row(list[p.paper])?.children?.count, files > 0 else { return }
      let tr = tableRow(ofPaper: p.paper)
      if opened.contains(key) {
        opened.remove(key)
        span()
        t.removeRows(at: IndexSet((tr + 1)...(tr + files)), withAnimation: .slideUp)
      } else {
        opened.insert(key)
        span()
        t.insertRows(at: IndexSet((tr + 1)...(tr + files)), withAnimation: .slideDown)
      }
      /* closed, a paper's title row carries its files' doubt */
      fill([tr], in: t)
    }
    /* ← and → as an outline view takes them: open, close, or from a file to its paper */
    func turn(open: Bool) {
      guard let t = table else { return }
      var toPaper = IndexSet()
      for r in t.selectedRowIndexes.reversed() {
        guard let p = place(r) else { continue }
        if p.file != nil { if !open { toPaper.insert(tableRow(ofPaper: p.paper)) }; continue }
        if isOpen(r) != open { toggle(r) }
      }
      if let first = toPaper.first { t.selectRowIndexes(toPaper, byExtendingSelection: false); t.scrollRowToVisible(first) }
    }
    @objc func arrowed(_ b: NSButton) {
      guard let t = table else { return }
      toggle(t.row(for: b))
    }

    /* ---------- out and in ---------- */

    func tableView(_ t: NSTableView, pasteboardWriterForRow r: Int) -> (any NSPasteboardWriting)? {
      guard let e = row(r), let shelf = parent?.shelf else { return nil }
      return shelf.pasteboardItem(e.paper.key, e.file)
    }
    func tableView(_ t: NSTableView, draggingSession s: NSDraggingSession, willBeginAt p: NSPoint, forRowIndexes rs: IndexSet) {
      s.draggingFormation = .list
      TableLook.dragging(t, true)
    }
    func tableView(_ t: NSTableView, draggingSession s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
      TableLook.dragging(t, false)
    }
    /* a PDF dropped on a row attached to its paper, as Zotero's; a tag from the sidebar added to the paper, or to the
       papers chosen when it is one of them */
    func tableView(_ t: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow r: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
      if TagDrag.carried(info) {
        guard let p = place(t.row(at: t.convert(info.draggingLocation, from: nil))) else { return [] }
        t.draggingDestinationFeedbackStyle = .regular
        t.setDropRow(tableRow(ofPaper: p.paper), dropOperation: .on)
        return .copy
      }
      guard info.draggingSource == nil, !urls(info).isEmpty else { return [] }
      let under = t.row(at: t.convert(info.draggingLocation, from: nil))
      if let p = place(under) {
        t.draggingDestinationFeedbackStyle = .regular
        t.setDropRow(tableRow(ofPaper: p.paper), dropOperation: .on)
        return .copy
      }
      guard TableLook.background != nil else { return [] }
      t.draggingDestinationFeedbackStyle = .none
      t.setDropRow(-1, dropOperation: .on)
      return .copy
    }
    func tableView(_ t: NSTableView, acceptDrop info: any NSDraggingInfo, row r: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
      if TagDrag.carried(info) {
        guard let tag = TagDrag.tag(info), let k = key(r) else { return false }
        var seen = Set<String>()
        let chosen = t.selectedRowIndexes.compactMap(key).filter { seen.insert($0).inserted }
        parent.shelf.addTag(tag, to: seen.contains(k) ? chosen : [k])
        return true
      }
      if let k = key(r) { parent.shelf.attachDropped(urls(info), to: k); return true }
      return TableLook.background?(urls(info)) ?? false
    }
    private func urls(_ info: any NSDraggingInfo) -> [URL] { (info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? [] }

    /* ---------- opening and the menus ---------- */

    @objc func opened(_ sender: Any?) {
      guard let t = table else { return }
      if let e = row(t.clickedRow >= 0 ? t.clickedRow : t.selectedRow) { parent.shelf.open(e.paper.key, e.file) }
    }
    func menu(at r: Int) -> NSMenu? {
      guard let t = table, let shelf = parent?.shelf, let clicked = row(r) else { return nil }
      let ids = t.selectedRowIndexes.contains(r) ? t.selectedRowIndexes.compactMap { row($0)?.id } : [clicked.id]
      let rows = ids.compactMap { Row($0, in: shelf) }
      if rows.count > 1 { return NSHostingMenu(rootView: RowsMenu(shelf: shelf, rows: rows)) }
      return rows.first.map { NSHostingMenu(rootView: RowMenu(shelf: shelf, row: $0)) }
    }

    func tableViewColumnDidMove(_ n: Notification) { if let t = table { PapersColumns.set.save(t) } }
    func tableViewColumnDidResize(_ n: Notification) { if let t = table { PapersColumns.set.saveSoon(t) } }
    func tableView(_ t: NSTableView, shouldReorderColumn from: Int, toColumn to: Int) -> Bool {
      t.tableColumns[from].identifier != PapersColumns.title && to > 0
    }
  }
}

/* what an outline view's row says to VoiceOver, worked out from the table's places: its level, whether it is open, the
   file rows it shows and the paper row a file row is under */
final class PaperRowView: PapersRowView {
  weak var rows: PapersTable.Coordinator?
  private var table: NSTableView? { superview as? NSTableView }
  private var at: Int { table?.row(for: self) ?? -1 }
  override func accessibilitySubrole() -> NSAccessibility.Subrole? { .outlineRow }
  override func accessibilityDisclosureLevel() -> Int { rows?.place(at)?.file == nil ? 0 : 1 }
  override func isAccessibilityDisclosed() -> Bool { rows?.isOpen(at) ?? false }
  override func accessibilityDisclosedByRow() -> Any? {
    guard let rows, let t = table, let p = rows.place(at), p.file != nil else { return nil }
    return t.rowView(atRow: rows.tableRow(ofPaper: p.paper), makeIfNecessary: false)
  }
  override func accessibilityDisclosedRows() -> Any? {
    guard let rows, let t = table, rows.isOpen(at) else { return [] }
    var out: [Any] = [], r = at + 1
    while rows.place(r)?.file != nil { if let v = t.rowView(atRow: r, makeIfNecessary: false) { out.append(v) }; r += 1 }
    return out
  }
}

final class PapersRows: NSTableView {
  private static let vim: Set<String> = ["h", "j", "k", "l", "d", "u", "g", "G"]
  override func accessibilityRole() -> NSAccessibility.Role? { .outline }
  /* the title cell holds the arrow where an outline view drew its own: 4 points left of a plain table's first cell,
     measured against the outline */
  override func frameOfCell(atColumn c: Int, row r: Int) -> NSRect {
    var f = super.frameOfCell(atColumn: c, row: r)
    if c >= 0, c < tableColumns.count, tableColumns[c].identifier == PapersColumns.title { f.origin.x -= 4; f.size.width += 4 }
    return f
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard let w = window else { return }
    TableLook.refresh()
    /* with Keyboard navigation on, AppKit otherwise starts the window's keys on its first button, the sidebar's */
    if w.initialFirstResponder == nil { w.initialFirstResponder = self }
  }
  override func keyDown(with e: NSEvent) {
    /* the reader's Vim keys, under its setting; Space is Quick Look's */
    if VimKeys.on, let w = window {
      if let k = e.charactersIgnoringModifiers, Self.vim.contains(k) { if ScrollKeys.shared.key(e, in: w) { return } }
      else { ScrollKeys.shared.pendingG = false }
    }
    let plain = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    if let c = delegate as? PapersTable.Coordinator, plain, selectedRow >= 0 {
      switch e.keyCode {
      case 36, 76: c.opened(nil); return
      case 123: c.turn(open: false); return
      case 124: c.turn(open: true); return
      default: break
      }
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
      /* the title's name 9 points in, where an outline view draws its first column's; measured against it */
      let indent: CGFloat = t is PapersRows && c.identifier == PapersColumns.title ? 9 : 0
      c.headerCell.draw(withFrame: NSRect(x: r.minX + indent, y: r.minY, width: r.width - indent, height: r.height), in: self)
      if c === t.highlightedTableColumn, let d = t.sortDescriptors.first, let cell = c.headerCell as? NSTableHeaderCell {
        cell.drawSortIndicator(withFrame: r, in: self, ascending: d.ascending, priority: 0)
      }
    }
  }
}

/* the rows run on under the card's bars, as SwiftUI's table did; the header's clip view's fill behind the column names
   made a band apart from the card */
final class BareScroll: NSScrollView {
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { TableLook.adopt(self) } }
  /* the bars' heights, from SwiftUI's safe area (UnderBars) */
  var bars = NSEdgeInsets() {
    didSet {
      guard bars.top != oldValue.top || bars.bottom != oldValue.bottom else { return }
      automaticallyAdjustsContentInsets = false
      contentInsets = bars   /* the scroller with them: AppKit lays it inside the content insets, under the column names */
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
    Spec(id: "reading", name: String(localized: "Reading Status"), width: 62, min: 62, max: 62, hidden: true, fixed: true, order: { KeyPathComparator(\Row.readingSort, order: $0) }),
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

  /// A cell for the row, or the one given (`into`) filled with it.
  static func cell(_ column: String, _ r: Row, open: Bool, shelf: Shelf, in t: NSTableView, into: NSView? = nil) -> NSView {
    let own = r.file == nil
    let seen = own && r.paper.entry["retraction"] != nil && shelf.retractionSeen(r.paper.key)   /* the whole row grey */
    switch column {
    case "title":
      let c: TitleCellView = Cells.made("title", in: t, into: into, TitleCellView.init)
      c.arrow.target = t.delegate
      c.arrow.action = #selector(PapersTable.Coordinator.arrowed(_:))
      c.shape(file: !own, opens: own && !(r.children ?? []).isEmpty, open: open)
      /* a file's own; on its paper's row the first, while the row is closed */
      let doubt: LibraryInfo.Doubt? = if let f = r.file { shelf.doubt(r.paper.key, f) } else if open { nil } else { shelf.doubts(of: r.paper).first?.doubt }
      c.show(r, new: own && shelf.isNew(r.paper.key), chat: own && ChatUnread.shared.has("paper:" + r.paper.key), doubt: doubt, seen: seen)
      return c
    case "star":
      let c: StarCellView = Cells.made("star", in: t, into: into, StarCellView.init)
      c.isHidden = !own
      c.show(on: own && r.paper.starred) { shelf.toggleStar(.papers([r.paper.key])) }
      return c
    case "reading":
      let c: ReadingCellView = Cells.made("reading", in: t, into: into, ReadingCellView.init)
      c.isHidden = !own
      c.show(r.paper.reading) { shelf.turnReading(r.paper.key) }
      return c
    case "tags":
      let c: TagsCellView = Cells.made("tags", in: t, into: into, TagsCellView.init)
      c.show(own ? r.paper.tags : [], info: shelf.info)
      return c
    case "files":
      let c: FilesCellView = Cells.made("files", in: t, into: into, FilesCellView.init)
      c.show(own ? r.paper : nil)
      return c
    case "key": return Cells.text("key", in: t, into: into, r.key, mono: true, grey: true)
    case "authors": return Cells.text("authors", in: t, into: into, r.authors, dim: seen)
    case "year": return Cells.text("year", in: t, into: into, r.year, digits: true, dim: seen)
    case "venue": return Cells.text("venue", in: t, into: into, r.venue, dim: seen)
    case "type": return Cells.text("type", in: t, into: into, r.type, grey: true)
    case "id": return Cells.text("id", in: t, into: into, r.ident, mono: true, grey: true)
    default: return Cells.text("added", in: t, into: into, Day.short(r.added), digits: true, grey: true)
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
  let on: Bool
  let toggle: () -> Void

  var body: some View {
    CardButton(symbol: symbol, help: help, name: name, tint: on ? .yellow : nil, action: toggle).meaning(.star)
      .accessibilityAddTraits(.isToggle)
  }
  private var symbol: String { on ? "star.fill" : "star" }
  private var help: LocalizedStringResource { on ? "Unstar (⇧⌘L)" : LocalizedStringResource("Star (⇧⌘L)", comment: "verb") }
  private var name: LocalizedStringResource { on ? "Starred" : "Not starred" }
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
    if row.file == nil { Button("Find PDF") { shelf.findPDFs([key]) } }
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
    Button("Find PDFs") { shelf.findPDFs(keys) }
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
