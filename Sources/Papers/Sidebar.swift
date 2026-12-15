/* a pinned tag is a list of its own, a place and not a filter */
import AppKit
import SwiftUI
import CommonRules
import PapersCore

/* a scroll view, not the system's sidebar list, where the tags are one row that a right-click outlines whole; measured
   on that list: rows 32 apart, the chosen one inset 10, icons centred 28 in, names at 46, counts ending 21 from the
   right */
struct Sidebar: View {
  @Environment(\.appColour) private var colour
  @Environment(Shelf.self) var shelf
  @EnvironmentObject var actions: WindowActions
  @Binding var place: Place
  let pick: Pick
  @Binding var filter: Set<String>
  let inView: Set<String>
  @State private var renaming: String?
  @State private var removing: String?
  @State private var newName = ""
  @State private var phrasing: String?   /* the tag whose phrases are open */
  @State private var dropOn: String?   /* the tag, or "trash", papers are being dragged over */
  @State private var closed: Set<String> = []   /* this Mac's, kept by library */
  @Environment(\.controlActiveState) private var state

  private let before: [(place: Place, symbol: String)] =
    [(.all, "books.vertical"), (.recent, "clock"), (.starred, "star"), (.noPDF, "doc.badge.ellipsis"), (.untagged, "tag.slash")]
  private var after: [(place: Place, symbol: String)] {
    [(.people, "person.2")] + (shelf.strays.isEmpty ? [] : [(.strays, "folder.badge.questionmark")]) + [(.trash, shelf.trashed.isEmpty ? "trash" : "trash.fill")]
  }
  private var places: [Place] {
    before.map(\.place) + TagName.shownRows(shelf.info.pinnedRows, folded: closed).map { .tag($0) } + after.map(\.place)
  }

  /* the list marked: the hand's choice as soon as it is made, the window's once it has taken it */
  private var shown: Place { pick.place ?? place }
  private func choose(_ p: Place) { pick.choose(p) { place = $0 } }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        /* 6.5: on the line of the papers table's column names, measured; both follow the cards' 44-point header */
        heading(shelf.info.shownName).padding(.top, 6.5)
        ForEach(before, id: \.place) { l in
          row(l.place, l.symbol).contextMenu { if l.place == .all { BibliographyMenu(tag: nil) } }
        }
        PinnedTagRows(rows: shelf.info.pinnedRows, open: shown.tag, choose: { choose(.tag($0)) }, count: shelf.count,
                      color: shelf.info.color(of:), folded: $closed) { t, _, row in
          row
            .overlay { PaperDrop(shelf: shelf, trash: false) { dropOn = $0 ? t : (dropOn == t ? nil : dropOn) } drop: { shelf.addTag(t, to: $0) } }
            .overlay { if dropOn == t { RoundedRectangle(cornerRadius: 8).strokeBorder(colour.pen, lineWidth: 2).allowsHitTesting(false) } }
            .contextMenu {
              if shelf.info.tags[t]?.pinned == true { Button("Unpin from Sidebar") { shelf.pin(t, false) }; Divider() }
              tagMenu(t)
            }
        }
        ForEach(after, id: \.place) { l in row(l.place, l.symbol) }
        tagSection
      }
      .sidebarFolds(shelf.info.pinnedRows)
      .padding(.horizontal, 10)
    }
    .scrollIndicators(.automatic)
    .focusable().focusEffectDisabled()
    .onChange(of: shelf.root, initial: true) { closed = Set(Self.folded()[Library.abbreviate(shelf.root)] ?? []); foldAtFirst() }
    /* the pinned tags known only once the library is read */
    .onChange(of: shelf.info.pinned) { foldAtFirst() }
    .onChange(of: closed) {
      var all = Self.folded(); all[Library.abbreviate(shelf.root)] = closed.sorted()   /* kept even when empty: none folded is a choice */
      UserDefaults.standard.set(all, forKey: "foldedPins")
    }
    .onMoveCommand { d in   /* as the system's sidebar */
      let ps = places, at = ps.firstIndex(of: shown) ?? 0
      if d == .up, at > 0 { choose(ps[at - 1]) } else if d == .down, at < ps.count - 1 { choose(ps[at + 1]) }
    }
    .alert("Rename Tag", item: $renaming) { old in
      TextField("Name", text: $newName)
      Button("Rename") {
        if let new = shelf.renameTag(old, newName) {
          filter = Set(filter.map { TagName.moved($0, from: old, to: new) ?? $0 })
          if let t = place.tag, let m = TagName.moved(t, from: old, to: new) { place = .tag(m) }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("Use / to nest a tag.")
    }
    .sheet(isPresented: Binding(get: { phrasing != nil }, set: { if !$0 { phrasing = nil } })) {
      if let t = phrasing { PhrasesSheet(tag: t) }
    }
    .alert("Remove the tag \(removing ?? "")?", item: $removing) { t in
      Button("Remove", role: .destructive) { filter = filter.filter { !TagName.within($0, t) }; shelf.removeTag(t) }
      Button("Cancel", role: .cancel) {}
    } message: { t in
      Text(inflected("It will be removed from ^[\(shelf.count(t)) paper](inflect: true)."))
    }
  }

  private func heading(_ name: String) -> some View {
    Text(name).sidebarHeading()
  }

  private func row(_ p: Place, _ symbol: String) -> some View {
    let count = p == .trash ? shelf.trashed.count : p == .strays ? shelf.strays.count : p == .people ? shelf.people.count : shelf.catalog.listCounts[p] ?? 0
    return SidebarRow(symbol: symbol, title: p.title, count: count, chosen: shown == p, mark: p == .strays ? .orange : nil, markDims: p != .strays) { choose(p) }
    /* papers dragged to the Trash, as the Finder's */
    .overlay {
      if p == .trash {
        PaperDrop(shelf: shelf, trash: true) { dropOn = $0 ? "trash" : (dropOn == "trash" ? nil : dropOn) } drop: { shelf.trash($0.map { ($0, nil) }) }
      }
    }
    .overlay { if p == .trash && dropOn == "trash" { RoundedRectangle(cornerRadius: 8).strokeBorder(colour.pen, lineWidth: 2).allowsHitTesting(false) } }
  }

  private static func folded() -> [String: [String]] { UserDefaults.standard.dictionary(forKey: "foldedPins") as? [String: [String]] ?? [:] }
  /* a library this Mac has kept no folds for shows its pinned tags folded, as a first launch does */
  private func foldAtFirst() {
    guard Self.folded()[Library.abbreviate(shelf.root)] == nil else { return }
    let all = Set(shelf.info.pinnedRows.filter { !$0.inside.isEmpty }.map(\.tag))
    if !all.isEmpty { closed = all }
  }

  /* a chip takes papers dragged from the table, as Zotero's */
  private var tagSection: some View {
    let info = shelf.info
    return TagSection(tags: shelf.allTags, open: place.tag.map { ($0, place.title) }, rows: Set(info.pinnedPlaces),
                      away: info.pinnedAway, color: info.color(of:), filter: $filter, inView: inView,
                      add: (String(localized: "New Tag"), true, { actions.newTag() })) { t, chip in
      chip
        .overlay { PaperDrop(shelf: shelf, trash: false) { dropOn = $0 ? t : (dropOn == t ? nil : dropOn) } drop: { shelf.addTag(t, to: $0) } }
        .overlay { if dropOn == t { Capsule().strokeBorder(colour.pen, lineWidth: 2).allowsHitTesting(false) } }
        .help(chipHelp(t, info))
        .contextMenu { tagMenu(t, pin: true) }
    }
  }

  /* Foundation's inflection costs about a millisecond a string: each count's words made once, not at every redraw */
  private static var helps: [String: String] = [:]
  private func chipHelp(_ t: String, _ info: LibraryInfo) -> String {
    let n = shelf.count(t), path = info.export(for: t)?.path
    let key = "\(n)|\(path ?? "")"
    if let h = Self.helps[key] { return h }
    let h = path.map { inflected("^[\(n) paper](inflect: true); its bibliography is kept in \($0)") } ?? inflected("^[\(n) paper](inflect: true)")
    Self.helps[key] = h
    return h
  }

  @ViewBuilder private func tagMenu(_ t: String, pin: Bool = false) -> some View {
    TagColorMenu(kept: shelf.info.tags[t]?.color) { shelf.setColor(t, $0) }
    Divider()
    if pin { Button("Pin to Sidebar") { shelf.pin(t, true) }; Divider() }
    BibliographyMenu(tag: t)
    Divider()
    Button("Phrases…") { phrasing = t }
    Button("Rename…") { renaming = t; newName = t }
    Button("Remove Tag…") { removing = t }
  }
}


/* papers dropped from the table, or a \cite from a text, taken by AppKit: SwiftUI's dropDestination(for: String.self)
   took no drop at all or only one of several papers. The table's rows are file promises that also carry their \cite */
struct PaperDrop: NSViewRepresentable {
  let shelf: Shelf
  let trash: Bool
  let over: (Bool) -> Void
  let drop: ([String]) -> Void

  func makeNSView(context: Context) -> Target {
    let v = Target()
    v.registerForDraggedTypes([.string])
    return v
  }
  func updateNSView(_ v: Target, context: Context) { v.keys = shelf.droppedKeys; v.trash = trash; v.over = over; v.drop = drop }

  final class Target: NSView {
    var keys: ([String]) -> [String] = { _ in [] }
    var trash = false
    var over: (Bool) -> Void = { _ in }
    var drop: ([String]) -> Void = { _ in }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private func papers(_ s: NSDraggingInfo) -> [String] { keys((s.draggingPasteboard.readObjects(forClasses: [NSString.self]) as? [String]) ?? []) }
    /* copy's plus for a tag; for the Trash the Finder's, with no badge */
    private func operation(_ s: NSDraggingInfo) -> NSDragOperation {
      guard !papers(s).isEmpty else { return [] }
      let wanted: NSDragOperation = trash ? .generic : .copy
      return s.draggingSourceOperationMask.contains(wanted) ? wanted : .copy
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { let o = operation(s); over(!o.isEmpty); return o }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { operation(s) }
    override func draggingExited(_ s: NSDraggingInfo?) { over(false) }
    override func draggingEnded(_ s: NSDraggingInfo) { over(false) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
      let ks = papers(s)
      over(false)
      if !ks.isEmpty { drop(ks) }
      return !ks.isEmpty
    }
  }
}

/* a list chosen by the hand, marked in the sidebar in a frame of its own: the window's place, which every other part
   reads, is set only after that frame, and the last list chosen by then is the one worked out */
@MainActor @Observable final class Pick {
  var place: Place?
  @ObservationIgnored private var due = false
  func choose(_ p: Place, then take: @escaping (Place) -> Void) {
    place = p
    guard !due else { return }
    due = true
    Pick.afterFrame { [self] in
      due = false
      if let p = place { take(p) }
    }
  }
  /* run once the run loop is about to wait, after SwiftUI's update and Core Animation's commit, which run there too
     (Core Animation's observer at order 2,000,000): the frame with the hand's answer is committed before the rest is
     worked out. A timer can be due before the loop waits, and then no frame comes between */
  static func afterFrame(_ then: @escaping () -> Void) {
    let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_100_000) { _, _ in
      DispatchQueue.main.async(execute: then)
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
  }
}
