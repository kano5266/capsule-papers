import AppKit
import SwiftUI
import PapersCore

extension Person {
  var sortName: String { Search.fold(People.surname(name)) + " " + Search.fold(name) }
  var paperCount: Int { papers.count }
  var yearsText: String { years.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" } ?? "" }
  var hasMemo: Int { memo == nil ? 0 : 1 }
  var starredSort: Int { starred ? 1 : 0 }
}

/* AppKit's table, as the papers' is: SwiftUI's made the whole table anew each time People was chosen, 180 to 350 ms
   whatever the number of people */
struct PeopleTable: View {
  @Environment(Shelf.self) var shelf
  let people: [Person]
  @Binding var selection: Set<Person.ID>
  var bars = EdgeInsets()   /* the card's header and footer over it (UnderBars) */
  @State private var order = [KeyPathComparator(\Person.sortName)]

  var body: some View {
    PeopleList(people: people.sorted(using: order), selection: $selection, order: $order, bars: bars)
      .onAppear { PersonGlance.shared.start(shelf); PersonGlance.shared.choose(selection) }
      .onDisappear { PersonGlance.shared.stop() }
      .onChange(of: selection) { PersonGlance.shared.choose(selection) }
  }
}

struct PeopleList: NSViewRepresentable {
  @Environment(Shelf.self) var shelf
  let people: [Person]
  @Binding var selection: Set<Person.ID>
  @Binding var order: [KeyPathComparator<Person>]
  let bars: EdgeInsets

  static let columns = TableColumns<Person>(kept: "peopleColumns", swiftUI: "peopleColumns", [
    .init(id: "name", name: String(localized: "Name"), width: 240, min: 160, max: 10000, order: { KeyPathComparator(\Person.sortName, order: $0) }),
    .init(id: "star", name: "", width: 18, min: 18, max: 18, fixed: true, order: { KeyPathComparator(\Person.starredSort, order: $0) }),
    .init(id: "papers", name: String(localized: "Papers", comment: "a person's papers in the library, counted"), width: 72, min: 54, max: 10000, order: { KeyPathComparator(\Person.paperCount, order: $0) }),
    .init(id: "years", name: String(localized: "Years"), width: 84, min: 70, max: 10000, order: { KeyPathComparator(\Person.yearsText, order: $0) }),
    .init(id: "tags", name: String(localized: "Tags"), width: 56, min: 36, max: 110),
    .init(id: "memo", name: String(localized: "Memo", comment: "a person's own memo"), width: 60, min: 44, max: 10000, order: { KeyPathComparator(\Person.hasMemo, order: $0) }),
  ])

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let c = context.coordinator
    let t = PeopleTableView()
    t.style = .inset
    t.usesAlternatingRowBackgroundColors = false
    t.backgroundColor = .clear
    t.allowsMultipleSelection = true
    t.allowsColumnReordering = true
    t.rowHeight = 30
    t.intercellSpacing = NSSize(width: 17, height: 0)
    t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    for col in Self.columns.make() { t.addTableColumn(col) }
    Self.columns.restore(t)
    let header = BareHeaderView(frame: t.headerView?.frame ?? NSRect(x: 0, y: 0, width: 0, height: 28))
    header.menu = Self.columns.headerMenu(for: t)
    t.headerView = header
    t.dataSource = c
    t.delegate = c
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
    c.show(people, in: t)
    let want = Self.columns.descriptors(for: order)
    let column = want.first.flatMap { t.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier($0.key ?? "")) }
    if t.highlightedTableColumn !== column { t.highlightedTableColumn = column }
    if t.sortDescriptors != want { c.quiet = true; t.sortDescriptors = want; c.quiet = false }
    c.select(selection, in: t)
  }

  @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var parent: PeopleList!
    weak var table: PeopleTableView?
    var people: [Person] = []
    var quiet = false
    private var shownSelection: Set<Person.ID> = []

    func show(_ new: [Person], in t: NSTableView) {
      let same = new.map(\.id) == people.map(\.id)
      people = new
      if same {
        let shown = t.rows(in: t.visibleRect)
        if shown.length > 0 { t.reloadData(forRowIndexes: IndexSet(integersIn: shown.location..<(shown.location + shown.length)), columnIndexes: IndexSet(integersIn: 0..<t.numberOfColumns)) }
        return
      }
      quiet = true
      defer { quiet = false }
      shownSelection = []
      let before = t.numberOfRows
      guard before > 0 else { t.reloadData(); return }
      /* the rows kept and given the new people, as the papers' table does (PapersTable's show): reloadData throws every
         row's views away and none is reused */
      t.beginUpdates()
      if new.count < before { t.removeRows(at: IndexSet(new.count..<before), withAnimation: []) }
      if new.count > before { t.insertRows(at: IndexSet(before..<new.count), withAnimation: []) }
      t.endUpdates()
      let shown = t.rows(in: t.visibleRect)
      if shown.length > 0 { t.reloadData(forRowIndexes: IndexSet(integersIn: shown.location..<(shown.location + shown.length)), columnIndexes: IndexSet(integersIn: 0..<t.numberOfColumns)) }
    }
    func select(_ ids: Set<Person.ID>, in t: NSTableView) {
      let rows = IndexSet(people.indices.filter { ids.contains(people[$0].id) })
      guard ids != shownSelection || rows != t.selectedRowIndexes else { return }
      let new = ids.subtracting(shownSelection)
      shownSelection = ids
      guard rows != t.selectedRowIndexes else { return }
      quiet = true
      t.selectRowIndexes(rows, byExtendingSelection: false)
      quiet = false
      if let first = people.indices.first(where: { new.contains(people[$0].id) }) { DispatchQueue.main.async { if first < t.numberOfRows { t.scrollRowToVisible(first) } } }
    }
    func tableViewSelectionDidChange(_ n: Notification) {
      guard !quiet, let t = table else { return }
      let ids = Set(t.selectedRowIndexes.filter { $0 < people.count }.map { people[$0].id })
      shownSelection = ids
      if parent.selection != ids { parent.selection = ids }
    }
    func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
      guard !quiet, let first = t.sortDescriptors.first, let o = PeopleList.columns.order(for: first) else { return }
      parent.order = [o]
    }

    func numberOfRows(in t: NSTableView) -> Int { people.count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PapersRowView() }
    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
      guard let column, row < people.count, let shelf = parent?.shelf else { return nil }
      let p = people[row]
      switch column.identifier.rawValue {
      case "name": return Cells.text("name", in: t, p.name, tip: p.spellings.joined(separator: ", "))
      case "star":
        let c: StarCellView = Cells.made("star", in: t, StarCellView.init)
        c.show(on: p.starred) { shelf.toggleStar(.people([p.id])) }
        return c
      case "papers": return Cells.text("papers", in: t, "\(p.paperCount)", digits: true, grey: true)
      case "years": return Cells.text("years", in: t, p.yearsText, digits: true, grey: true)
      case "tags":
        let c: TagsCellView = Cells.made("tags", in: t, TagsCellView.init)
        c.show(p.tags.map(\.name), info: shelf.info)
        return c
      default:
        let c: SymbolCellView = Cells.made("memo", in: t, SymbolCellView.init)
        c.show(p.memo == nil ? nil : "note.text")
        return c
      }
    }

    func menu(at r: Int) -> NSMenu? {
      guard let t = table, let shelf = parent?.shelf, r < people.count else { return nil }
      let rows = t.selectedRowIndexes.contains(r) ? Array(t.selectedRowIndexes) : [r]
      return NSHostingMenu(rootView: PeopleMenu(shelf: shelf, people: rows.filter { $0 < people.count }.map { people[$0] }))
    }
    func tableViewColumnDidMove(_ n: Notification) { if let t = table { PeopleList.columns.save(t) } }
    func tableViewColumnDidResize(_ n: Notification) { if let t = table { PeopleList.columns.saveSoon(t) } }
    func tableView(_ t: NSTableView, shouldReorderColumn from: Int, toColumn to: Int) -> Bool {
      t.tableColumns[from].identifier != PeopleList.columns.first && to > 0
    }
  }
}

final class PeopleTableView: NSTableView {
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { TableLook.refresh() }
  }
  override func menu(for e: NSEvent) -> NSMenu? {
    let r = row(at: convert(e.locationInWindow, from: nil))
    guard r >= 0, let c = delegate as? PeopleList.Coordinator else { return nil }
    return c.menu(at: r)
  }
}

struct PeopleMenu: View {
  let shelf: Shelf   /* handed, as the papers' menus are: a table's menu is drawn apart from the window */
  let people: [Person]
  var body: some View {
    let stars = StarTarget.people(people.map(\.id))
    let memos = people.filter { $0.memo != nil }.map(shelf.memoURL)
    Button(shelf.starred(stars) ? String(localized: "Unstar") : String(localized: "Star", comment: "verb")) { shelf.toggleStar(stars) }
    Divider()
    Button(people.count == 1 ? "Copy Name" : "Copy Names") { shelf.copy(people.map(\.name).joined(separator: "\n")) }
    if !memos.isEmpty {
      Button(memos.count == 1 ? "Show Memo in Finder" : "Show Memos in Finder") { NSWorkspace.shared.activateFileViewerSelecting(memos) }
    }
  }
}

/* on a card a click takes a look and changes nothing read; inside a popover a click goes there; popovers never stack */
struct PersonView: View {
  @Environment(Shelf.self) var shelf
  let person: Person
  @Binding var folded: Bool
  var inPopover = true
  @State private var nameHovered = false
  @State private var looking: String?   /* on the card, the co-author whose popover is open */


  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if inPopover {
        Text(person.name).font(.title3.weight(.semibold)).underline(nameHovered)
          .pointerStyle(.link).onHover { nameHovered = $0 }
          .onTapGesture { shelf.show(.person(person.id)) }
          .accessibilityAddTraits(.isButton).accessibilityAction { shelf.show(.person(person.id)) }   /* pressed by its label (Hints) */
          .help("Show in People")
          .padding(.bottom, 3)
      } else {
        Text(person.name).font(.title2.weight(.semibold)).textSelection(.enabled).padding(.top, 10).padding(.bottom, 8)
      }
      Text(summary).foregroundStyle(.secondary)
      if !inPopover { maybeSame }

      if !person.tags.isEmpty {
        heading("Tags")
        Flow(spacing: 6) {
          ForEach(person.tags, id: \.name) { t in
            HStack(spacing: 5) { Text(t.name); Text("\(t.count)").font(.caption).foregroundStyle(.secondary) }
              .font(.callout).padding(.horizontal, 9).padding(.vertical, 3)
              .modifier(TagFill(color: shelf.info.color(of: t.name), on: false))
          }
        }
      }

      heading("Memo")
      MemoView(person: person).id(person.id)

      if !person.coauthors.isEmpty {
        heading("Co-authors")
        Flow(spacing: 6) {
          ForEach(person.coauthors.prefix(24), id: \.id) { c in
            Button {
              if inPopover { shelf.show(.person(c.id)) } else { looking = c.id }
            } label: {
              HStack(spacing: 5) { Text(shelf.person(c.id)?.name ?? c.id); Text("\(c.count)").font(.caption).foregroundStyle(.secondary) }
                .font(.callout).padding(.horizontal, 9).padding(.vertical, 3)
                .background(.quaternary, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: Binding(get: { looking == c.id }, set: { if !$0 { looking = nil } }), arrowEdge: .bottom) {
              if let p = shelf.person(c.id) { PersonPopover(person: p).environment(shelf) }
            }
          }
        }
      }

      DisclosureGroup(isExpanded: Binding(get: { !folded }, set: { folded = !$0 })) {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(person.papers, id: \.self) { key in
            if let p = shelf.paper(key) {
              Button { open(key) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                  Text(p.year).monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                  VStack(alignment: .leading, spacing: 1) {
                    Text(p.title).multilineTextAlignment(.leading)
                    if !p.venue.isEmpty { Text(p.venue).font(.caption).foregroundStyle(.secondary) }
                  }
                  Spacer(minLength: 0)
                }
                .padding(.vertical, 3).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
        .padding(.top, 6)
      } label: {
        HStack(spacing: 5) {
          Text("Papers", comment: "a person's papers in the library, counted")
          Spacer()
          Text("\(person.papers.count)").fontWeight(.regular)
        }
        .sectionHeading()
      }
      .padding(.top, 22)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func open(_ key: String) {
    if !inPopover, let url = shelf.opened(key), FileManager.default.fileExists(atPath: url.path) { QuickLook.shared.look([url]) }
    else { shelf.show(.papers([key])) }
  }

  private var summary: String {
    let also = person.spellings.dropFirst().prefix(3).joined(separator: ", ")
    let n = inflected("^[\(person.papers.count) paper](inflect: true)")
    return [also.isEmpty ? nil : String(localized: "Also written \(also)"), [n, person.yearsText].filter { !$0.isEmpty }.joined(separator: ", ")]
      .compactMap { $0 }.joined(separator: " · ")
  }

  /* the people who may be this one under another spelling, never joined by Papers itself */
  @ViewBuilder private var maybeSame: some View {
    let others = People.mayBeOne(with: person, among: shelf.people)
    let papers = others.filter { !People.fuller($0.name, person.name) }.flatMap { o in shelf.maybeTheirs(person, from: o).map { (o, $0) } }
    let fuller = others.filter { People.fuller($0.name, person.name) && !shelf.maybeTheirs($0, from: person).isEmpty }
    if !papers.isEmpty {
      HStack(alignment: .lastTextBaseline) {
        heading("May Also Be Theirs")
        Spacer()
        if papers.count > 1 {
          Button("All Theirs") { for o in Set(papers.map(\.0.id)) { if let other = shelf.person(o) { shelf.makeTheirs(papers.filter { $0.0.id == o }.map(\.1), person, from: other) } } }
            .buttonStyle(.link).font(.callout).padding(.bottom, 8)
        }
      }
      VStack(alignment: .leading, spacing: 6) {
        ForEach(papers, id: \.1) { other, key in
          if let p = shelf.paper(key) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(p.year).monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
              VStack(alignment: .leading, spacing: 1) {
                Text(p.title).lineLimit(2)
                Text("as \(other.name)").font(.caption).foregroundStyle(.secondary)
              }
              Spacer(minLength: 8)
              Button("Theirs") { shelf.makeTheirs([key], person, from: other) }
              Button("Not Theirs") { shelf.notTheirs([key], person) }
            }
            .controlSize(.small)
          }
        }
      }
    }
    if !fuller.isEmpty {
      heading("May Be the Same As")
      Flow(spacing: 6) {
        ForEach(fuller, id: \.id) { f in
          Button { shelf.show(.person(f.id)) } label: {
            Text(f.name).font(.callout).padding(.horizontal, 9).padding(.vertical, 3)
              .background(.quaternary, in: Capsule()).contentShape(Capsule())
          }
          .buttonStyle(.plain).help("Show \(f.name)")
        }
      }
    }
  }

  private func heading(_ s: LocalizedStringKey) -> some View {
    Text(s).sectionHeading().padding(.top, 22).padding(.bottom, 8)
  }
}

struct MemoView: View {
  @Environment(Shelf.self) var shelf
  let person: Person
  @State private var editing = false
  @State private var hovered = false

  var body: some View {
    let url = shelf.memoURL(person)
    VStack(alignment: .trailing, spacing: 6) {
      if editing {
        NoteEditor(url: url, save: { shelf.saveMemo(person.id, $0, at: url, expecting: $1, then: $2) })
          .frame(minHeight: 120, maxHeight: 260)
          .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
        Button("Done") { editing = false }.controlSize(.small)
      } else {
        Group {
          if let text = try? String(contentsOf: url, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NoteText(text: text)
          } else {
            Text("Add a memo").foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(6).padding(.horizontal, 2)
        .background(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary, lineWidth: hovered ? 1 : 0))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { editing = true }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { editing = true }   /* pressed by its label (Hints) */
        .padding(.horizontal, -8)
      }
    }
    .onExitCommand { editing = false }
  }
}

struct PersonPopover: View {
  let person: Person
  @AppStorage("personPopoverPapersFolded") private var folded = true
  var body: some View {
    ScrollView { PersonView(person: person, folded: $folded).padding(18) }
      .frame(width: 340).frame(maxHeight: 560)
  }
}

struct AuthorLinks: View {
  @Environment(Shelf.self) var shelf
  let names: [String]
  var centered = false
  @State private var open: String?
  @State private var hovered: String?

  var body: some View {
    let people = names.compactMap(People.parse)
    Flow(spacing: 0, centered: centered) {
      ForEach(Array(people.enumerated()), id: \.offset) { i, a in
        HStack(spacing: 0) {
          Text(a.shown).underline(hovered == a.id)
            .pointerStyle(.link)
            .onHover { hovered = $0 ? a.id : (hovered == a.id ? nil : hovered) }
            .onTapGesture { if shelf.person(a.id) != nil { open = a.id } }
            .accessibilityAddTraits(.isButton).accessibilityAction { if shelf.person(a.id) != nil { open = a.id } }   /* pressed by its label (Hints) */
            .popover(isPresented: Binding(get: { open == a.id }, set: { if !$0 { open = nil } }), arrowEdge: .bottom) {
              if let p = shelf.person(a.id) { PersonPopover(person: p).environment(shelf) }
            }
          if i < people.count - 1 { Text(", ").foregroundStyle(.secondary) }
        }
      }
    }
  }
}

/* Space in the People table: the chosen person's card as a popover beside their row, as Quick Look is for a paper */
@MainActor final class PersonGlance: NSObject {
  static let shared = PersonGlance()
  private(set) var active = false   /* People's table on screen: Space is the person's, not Quick Look's */
  private weak var shelf: Shelf?
  private var chosen: Person.ID?
  private var keys: Any?
  private var popover: NSPopover?
  private weak var table: NSTableView?

  func start(_ shelf: Shelf) {
    self.shelf = shelf; active = true
    guard keys == nil else { return }
    keys = EventMonitor.local(.keyDown) { e in
      guard e.keyCode == 49, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
      let me = PersonGlance.shared
      guard me.active, let t = e.window?.firstResponder as? NSTableView, t.headerView != nil else { return false }
      if me.popover?.isShown == true { me.close(); return true }
      return me.show(from: t)
    }
  }
  func stop() { active = false; close() }
  func close() { popover?.performClose(nil); popover = nil }

  func choose(_ ids: Set<Person.ID>) {
    chosen = ids.count == 1 ? ids.first : nil
    guard let pop = popover, pop.isShown else { return }
    guard let id = chosen, let p = shelf?.person(id), let shelf, let host = pop.contentViewController as? NSHostingController<AnyView>,
          let t = table else { return close() }
    host.rootView = AnyView(PersonPopover(person: p).environment(shelf))
    DispatchQueue.main.async { if t.selectedRow >= 0 { pop.positioningRect = self.beside(t, t.selectedRow) } }
  }

  /* beside the name, the first column: at the far end of the row it lay over the right card */
  private func beside(_ t: NSTableView, _ row: Int) -> NSRect { t.frameOfCell(atColumn: 0, row: row) }

  private func show(from t: NSTableView) -> Bool {
    guard let id = chosen, let shelf, let p = shelf.person(id), t.selectedRow >= 0 else { return false }
    let pop = NSPopover()
    pop.behavior = .transient
    pop.contentViewController = NSHostingController(rootView: AnyView(PersonPopover(person: p).environment(shelf)))
    pop.show(relativeTo: beside(t, t.selectedRow), of: t, preferredEdge: .maxX)
    popover = pop; table = t
    return true
  }
}
