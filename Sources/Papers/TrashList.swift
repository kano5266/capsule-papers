import AppKit
import SwiftUI
import PapersCore

struct StrayList: View {
  @Environment(Shelf.self) var shelf
  var body: some View {
    List(shelf.strays) { s in
      HStack {
        Image(systemName: "folder").foregroundStyle(.orange)
        VStack(alignment: .leading) {
          Text(s.name)
          Text(s.files.isEmpty ? String(localized: "empty", comment: "a folder with nothing in it") : s.files.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([shelf.root.appendingPathComponent(s.name)]) }
        Button("Move to Trash") { shelf.trashStray(s.name) }
      }
      .listRowSeparator(.hidden)
    }
  }
}

/* ---------- the Trash ---------- */

/* the Trash as a tree: a deleted paper with the files deleted from it before it went, every other item alone */
struct TrashRow: Identifiable, Equatable {
  let item: TrashItem
  let children: [TrashRow]?
  var id: String { item.id }
}

/* a paper with files deleted from it earlier asks whether to restore them too: separate deletions were separate
   decisions */
struct TrashList: View {
  @Environment(Shelf.self) var shelf
  @Binding var selection: TrashItem.ID?
  var query = ""
  @State private var purging: TrashRow?
  @State private var restoring: TrashRow?

  private var shown: [TrashRow] {
    let words = Search.words(query)
    guard !words.isEmpty else { return shelf.trashRows }
    func hit(_ i: TrashItem) -> Bool {
      let hay = Search.fold([i.title, i.key, i.file ?? ""].joined(separator: " "))
      return words.allSatisfy { Search.has(hay, $0) }
    }
    return shelf.trashRows.compactMap { r in
      if hit(r.item) { return r }
      let kids = (r.children ?? []).filter { hit($0.item) }
      return kids.isEmpty ? nil : TrashRow(item: r.item, children: kids)
    }
  }

  /* Empty is the papers card's header button (Window.swift) */
  @ViewBuilder var body: some View {
    if shelf.trashRows.isEmpty {
      Text("The Trash is empty.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if shown.isEmpty {
      Text("No Results").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      UnderBars { TrashTable(rows: shown, selection: $selection, bars: $0, restore: restore, purge: { purging = $0 }) }
      .alert("Delete “\(purging?.item.title ?? "")” immediately?", item: $purging) { r in
        Button("Delete", role: .destructive) { selection = nil; shelf.purge(r) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("You can’t undo this action.")
      }
      .confirmationDialog("Restore “\(restoring?.item.title ?? "")”?", item: $restoring) { r in
        Button(inflected("Restore with Its ^[\(r.children?.count ?? 0) File](inflect: true)")) { selection = nil; shelf.restore(r, withFiles: true) }
        Button("Restore the Paper Only") { selection = nil; shelf.restore(r, withFiles: false) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("Some of its files were deleted separately.")
      }
    }
  }

  private func restore(_ r: TrashRow) {
    if (r.children?.count ?? 0) > 0 { restoring = r } else { selection = nil; shelf.restore([r.item]) }
  }

  static func symbol(_ i: TrashItem) -> String { i.kind == .paper ? "doc.text" : i.kind == .file ? Row.symbol(i.file ?? "") : "folder" }
  static func what(_ r: TrashRow) -> String {
    switch r.item.kind {
    case .paper: (r.children?.isEmpty ?? true) ? String(localized: "Paper") : inflected("Paper and ^[\(r.children!.count) file](inflect: true)")
    case .file: String(localized: "File of \(r.item.key)")
    case .folder: String(localized: "Folder")
    }
  }
}

/* AppKit's outline view, as the papers' and the people's tables are: SwiftUI's Table drew a rule under each row that
   nothing public hides. Rows 24 high, as SwiftUI's were */
struct TrashTable: NSViewRepresentable {
  let rows: [TrashRow]
  @Binding var selection: TrashItem.ID?
  let bars: EdgeInsets
  let restore: (TrashRow) -> Void
  let purge: (TrashRow) -> Void

  static let columns = TableColumns<TrashRow>(kept: "trashColumns", swiftUI: "", [
    .init(id: "name", name: String(localized: "Name"), width: 380, min: 200, max: 10000),
    .init(id: "what", name: String(localized: "What"), width: 220, min: 100, max: 10000),
    .init(id: "deleted", name: String(localized: "Deleted"), width: 120, min: 120, max: 120, fixed: true),
  ])

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let c = context.coordinator
    let t = TrashOutline()
    t.style = .inset
    t.usesAlternatingRowBackgroundColors = false
    t.backgroundColor = .clear
    t.allowsColumnReordering = false
    t.rowHeight = 24
    t.intercellSpacing = NSSize(width: 17, height: 0)
    t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    t.indentationPerLevel = 16
    t.autoresizesOutlineColumn = false
    for col in Self.columns.make() { t.addTableColumn(col) }
    t.outlineTableColumn = t.tableColumn(withIdentifier: Self.columns.first)
    Self.columns.restore(t)
    t.headerView = BareHeaderView(frame: t.headerView?.frame ?? NSRect(x: 0, y: 0, width: 0, height: 28))
    t.dataSource = c
    t.delegate = c
    t.target = c
    t.doubleAction = #selector(Coordinator.restoreChosen)
    c.table = t
    DispatchQueue.main.async { t.sizeToFit() }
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
    if s.isHidden != context.environment.underReader { s.isHidden = context.environment.underReader }   /* (PapersTable.swift) */
    guard let t = c.table else { return }
    (s as? BareScroll)?.bars = NSEdgeInsets(top: bars.top, left: 0, bottom: bars.bottom, right: 0)
    c.show(rows, in: t)
    c.select(selection, in: t)
  }

  @MainActor final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var parent: TrashTable!
    weak var table: TrashOutline?
    private var items: [Item] = []
    private var opened: Set<TrashItem.ID> = []   /* the papers open to their files */
    private var quiet = false   /* the table set from the window: its own notices not sent back */

    final class Item: NSObject {
      let row: TrashRow
      let kids: [Item]
      init(_ row: TrashRow) { self.row = row; kids = (row.children ?? []).map(Item.init) }
    }

    func show(_ rows: [TrashRow], in t: NSOutlineView) {
      guard rows != items.map(\.row) else { return }
      quiet = true
      defer { quiet = false }
      items = rows.map(Item.init)
      t.reloadData()
      for i in items where opened.contains(i.row.id) { t.expandItem(i) }
      shown = nil
    }
    private func item(_ id: TrashItem.ID?) -> Item? {
      guard let id else { return nil }
      for i in items { if i.row.id == id { return i }; if let k = i.kids.first(where: { $0.row.id == id }) { return k } }
      return nil
    }
    private var shown: TrashItem.ID??
    func select(_ id: TrashItem.ID?, in t: NSOutlineView) {
      guard shown != .some(id) else { return }
      shown = .some(id)
      let r = item(id).map { t.row(forItem: $0) } ?? -1
      quiet = true
      if r >= 0 { t.selectRowIndexes([r], byExtendingSelection: false) } else { t.deselectAll(nil) }
      quiet = false
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
      guard !quiet, let t = table else { return }
      let id = (t.item(atRow: t.selectedRow) as? Item)?.row.id
      shown = .some(id)
      if parent.selection != id { parent.selection = id }
    }

    func outlineView(_ t: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? items.count : (item as? Item)?.kids.count ?? 0 }
    func outlineView(_ t: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { item == nil ? items[index] : (item as! Item).kids[index] }
    func outlineView(_ t: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? Item)?.kids.isEmpty ?? true) }
    func outlineViewItemDidExpand(_ n: Notification) { if !quiet, let i = n.userInfo?["NSObject"] as? Item { opened.insert(i.row.id) } }
    func outlineViewItemDidCollapse(_ n: Notification) { if !quiet, let i = n.userInfo?["NSObject"] as? Item { opened.remove(i.row.id) } }

    func outlineView(_ t: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { PapersRowView() }
    func outlineView(_ t: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
      guard let column, let r = (item as? Item)?.row else { return nil }
      switch column.identifier.rawValue {
      case "name":
        let c: TrashNameCell = Cells.made("trashName", in: t, TrashNameCell.init)
        c.show(r.item)
        return c
      case "what": return Cells.text("trashWhat", in: t, TrashList.what(r), grey: true)
      default: return Cells.text("trashDeleted", in: t, r.item.trashed.formatted(.dateTime.day().month().hour().minute()), digits: true, grey: true)
      }
    }
    func outlineViewColumnDidResize(_ n: Notification) { if let t = table { TrashTable.columns.saveSoon(t) } }

    /* the row clicked, else the one chosen */
    private func row(_ t: NSOutlineView) -> TrashRow? { (t.item(atRow: t.clickedRow >= 0 ? t.clickedRow : t.selectedRow) as? Item)?.row }
    @objc func restoreChosen() { if let t = table, let r = row(t) { parent.restore(r) } }
    @objc func purgeChosen() { if let t = table, let r = row(t) { parent.purge(r) } }
    func menu(at r: Int) -> NSMenu? {
      guard let t = table, t.item(atRow: r) is Item else { return nil }
      if !t.selectedRowIndexes.contains(r) { t.selectRowIndexes([r], byExtendingSelection: false) }
      let m = NSMenu()
      m.addItem(withTitle: String(localized: "Restore"), action: #selector(restoreChosen), keyEquivalent: "").target = self
      m.addItem(.separator())
      m.addItem(withTitle: String(localized: "Delete Immediately…"), action: #selector(purgeChosen), keyEquivalent: "").target = self
      return m
    }
  }
}

final class TrashOutline: NSOutlineView {
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { TableLook.refresh() }
  }
  private var coordinator: TrashTable.Coordinator? { delegate as? TrashTable.Coordinator }
  /* Return restores, as a double-click does; Delete deletes immediately, after its question */
  override func keyDown(with e: NSEvent) {
    let plain = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    if plain, selectedRow >= 0, [36, 76].contains(e.keyCode) { coordinator?.restoreChosen(); return }
    if plain, selectedRow >= 0, [51, 117].contains(e.keyCode) { coordinator?.purgeChosen(); return }
    super.keyDown(with: e)
  }
  @objc func delete(_ sender: Any?) { coordinator?.purgeChosen() }
  override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    item.action == #selector(delete(_:)) ? selectedRow >= 0 : super.validateUserInterfaceItem(item)
  }
  override func menu(for e: NSEvent) -> NSMenu? {
    let r = row(at: convert(e.locationInWindow, from: nil))
    return r >= 0 ? coordinator?.menu(at: r) : nil
  }
}

/* the item's symbol before its name, as SwiftUI's Label drew them */
final class TrashNameCell: NSTableCellView {
  private let icon = NSImageView()
  private let name = NSTextField(labelWithString: "")
  init(_ ident: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    identifier = ident
    icon.contentTintColor = .labelColor
    name.lineBreakMode = .byTruncatingTail
    name.font = .systemFont(ofSize: 13)
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let row = NSStackView(views: [icon, name])
    row.orientation = .horizontal
    row.spacing = 6
    row.alignment = .centerY
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    textField = name
    imageView = icon
    NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                                 row.centerYAnchor.constraint(equalTo: centerYAnchor)])
  }
  required init?(coder: NSCoder) { fatalError() }
  func show(_ i: TrashItem) {
    icon.image = NSImage(systemSymbolName: TrashList.symbol(i), accessibilityDescription: nil)
    name.stringValue = i.title
    name.toolTip = i.title
  }
}

struct RestoreButton: View {
  @Environment(Shelf.self) var shelf
  let row: TrashRow
  var body: some View {
    let files = row.children ?? []
    Group {
      if files.isEmpty {
        Button { shelf.restore([row.item]) } label: { Text("Restore").padding(.horizontal, 14).frame(height: Frame.button).contentShape(Capsule()) }
          .buttonStyle(.plain)
      } else {
        Menu {
          Button("Restore Paper Only") { shelf.restore(row, withFiles: false) }
        } label: {
          Text("Restore")
        } primaryAction: {
          shelf.restore(row, withFiles: true)
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .padding(.horizontal, 12).frame(height: Frame.button)
      }
    }
    .appGlass(in: Capsule(), interactive: true)
    .help(files.isEmpty ? String(localized: "Restore") : files.count == 1 ? String(localized: "Restore with the file deleted before it") : String(localized: "Restore with the \(files.count) files deleted before it"))
  }
}

struct TrashDetail: View {
  @Environment(Shelf.self) var shelf
  let row: TrashRow?
  var body: some View {
    if let row {
      let item = row.item, files = row.children ?? []
      VStack(alignment: .leading, spacing: 8) {
        Text(TrashList.what(row)).font(.caption).foregroundStyle(.secondary).padding(.top, 10)
        Text(item.title).font(.title2.weight(.semibold))
        Text("Deleted \(item.trashed.formatted(date: .long, time: .shortened))").foregroundStyle(.secondary)
        if !files.isEmpty {
          Text(files.count == 1 ? String(localized: "Deleted before it, and restored with it") : String(localized: "Deleted before it, \(files.count) files, and restored with it"))
            .sectionHeading().padding(.top, 14)
          VStack(alignment: .leading, spacing: 4) {
            ForEach(files.compactMap(\.item.file), id: \.self) { f in
              Label { Text(f).font(.system(.callout, design: .monospaced)) } icon: { Image(systemName: Row.symbol(f)) }
            }
          }
        }
        Spacer()
      }
      .padding(20).frame(maxWidth: .infinity, alignment: .leading)
    } else {
      Text("No Selection")
        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

