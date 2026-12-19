/* a pinned tag is a list of its own, a place and not a filter */
import AppKit
import SwiftUI
import CommonRules
import PapersCore

struct Sidebar: View {
  @Environment(Shelf.self) var shelf
  @Binding var place: Place
  let pick: Pick
  @Binding var filter: Set<String>
  let inView: Set<String>
  @State private var phrasing: String?   /* the tag whose phrases are open */
  @State private var overTrash = false   /* papers dragged over the Trash */
  @State private var closed: Set<String> = []

  private let before: [(place: Place, symbol: String)] =
    [(.all, "books.vertical"), (.recent, "clock"), (.starred, "star"), (.noPDF, "doc.badge.ellipsis"), (.untagged, "tag.slash")]
  private var after: [(place: Place, symbol: String)] {
    [(.people, "person.2")] + (shelf.strays.isEmpty ? [] : [(.strays, "folder.badge.questionmark")]) + [(.trash, shelf.trashed.isEmpty ? "trash" : "trash.fill")]
  }

  /* the list marked: the hand's choice as soon as it is made, the window's once it has taken it */
  private var shown: Place { pick.place ?? place }
  private func choose(_ p: Place) { pick.choose(p) { place = $0 } }

  var body: some View {
    let info = shelf.info
    LibrarySidebar(chosen: shown, choose: choose, before: before.map(\.place), after: after.map(\.place), place: { .tag($0) },
                   open: place.tag.map { ($0, place.title) }, tags: tags, folded: $closed, filter: $filter, inView: inView,
                   items: [TagMenuItem("Phrases…") { phrasing = $0 }], section: { AnyView(BibliographyMenu(tag: $0)) },
                   drop: { t, over in AnyView(PaperDrop(shelf: shelf, trash: false, over: over) { shelf.addTag(t, to: $0) }) },
                   chip: { t, chip in AnyView(chipDress(t, chip)) }, drag: TagDrag.provider) {
      /* 6.5: on the line of the papers table's column names, measured; both follow the cards' 44-point header */
      Text(info.shownName).sidebarHeading().padding(.top, 6.5)
    } before: {
      ForEach(before, id: \.place) { l in
        row(l.place, l.symbol).contextMenu { if l.place == .all { BibliographyMenu(tag: nil) } }
      }
    } after: {
      ForEach(after, id: \.place) { l in row(l.place, l.symbol) }
    }
    .keepsFolds($closed, rows: info.pinnedRows, scope: Library.abbreviate(shelf.root))
    .sheet(isPresented: Binding(get: { phrasing != nil }, set: { if !$0 { phrasing = nil } })) {
      if let t = phrasing { PhrasesSheet(tag: t) }
    }
  }

  private var tags: SidebarTags {
    let info = shelf.info
    return SidebarTags(rows: info.pinnedRows, all: shelf.allTags, count: shelf.count, color: info.color(of:), kept: { info.tags[$0]?.color },
                       pinned: { info.tags[$0]?.pinned == true }, pin: { shelf.pin($0, $1) }, setColor: { shelf.setColor($0, $1) },
                       rename: { old, typed in
                         if let new = shelf.renameTag(old, typed) {
                           filter = Set(filter.map { TagName.moved($0, from: old, to: new) ?? $0 })
                           if let t = place.tag, let m = TagName.moved(t, from: old, to: new) { place = .tag(m) }
                         }
                       },
                       remove: { t in filter = filter.filter { !TagName.within($0, t) }; shelf.removeTag(t) },
                       removing: { t in inflected("It will be removed from ^[\(shelf.count(t)) paper](inflect: true).") },
                       none: "No papers shown", newTag: { shelf.newTag($0) },
                       naming: Binding(get: { shelf.namingTag }, set: { shelf.namingTag = $0 }))
  }

  private func row(_ p: Place, _ symbol: String) -> some View {
    let count = p == .trash ? shelf.trashed.count : p == .strays ? shelf.strays.count : p == .people ? shelf.people.count : shelf.catalog.listCounts[p] ?? 0
    return SidebarRow(symbol: symbol, title: p.title, count: count, chosen: shown == p, mark: p == .strays ? .orange : nil, markDims: p != .strays) { choose(p) }
    /* papers dragged to the Trash, as the Finder's */
    .overlay {
      if p == .trash {
        PaperDrop(shelf: shelf, trash: true) { overTrash = $0 } drop: { shelf.trash($0.map { ($0, nil) }) }
      }
    }
    .sidebarDropRing(p == .trash && overTrash)
  }

  /* a chip takes papers dragged from the table, as Zotero's */
  private func chipDress(_ t: String, _ chip: AnyView) -> some View {
    chip
      .help(chipHelp(t))
  }

  /* Foundation's inflection costs about a millisecond a string: each count's words made once, not at every redraw */
  private static var helps: [String: String] = [:]
  private func chipHelp(_ t: String) -> String {
    let n = shelf.count(t), path = shelf.bibliographies.kept(for: t)?.path
    let key = "\(n)|\(path ?? "")"
    if let h = Self.helps[key] { return h }
    let h = path.map { inflected("^[\(n) paper](inflect: true); its bibliography is kept in \($0)") } ?? inflected("^[\(n) paper](inflect: true)")
    Self.helps[key] = h
    return h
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
