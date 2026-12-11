/* the tables' AppKit side, what SwiftUI's Table and List do not offer. SwiftUI makes a table's rows and cells anew as
   it likes, so the look is given again whenever they may have been. Views are found by their AppKit names where no
   switch reaches them; a name changed in a later macOS only brings back the system's own look */
import AppKit
import CoreImage
import SwiftUI

@MainActor enum TableLook {
  /* again once the window's animations have settled, as SwiftUI makes the rows anew after them */
  static func refresh() {
    hook()
    DispatchQueue.main.async { apply() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { apply() }
  }

  private static func apply() {
    func walk(_ v: NSView) {
      if v.identifier == ReaderTabs.reader { return }   /* a tab's reader keeps Proof's own look */
      if let sv = v as? NSScrollView {
        if let t = sv.documentView as? NSTableView { bareHeader(t); rows(t) }
        if let o = sv.documentView as? NSOutlineView { outlineColumn(o) }
        watch(sv)
        edge(sv)
      }
      v.subviews.forEach(walk)
    }
    NSApp.windows.compactMap(\.contentView).forEach(walk)
  }

  /* the observers hold the views weakly and live on the scroll view itself: held strongly, every table and page the
     window had shown was kept alive */
  private static let watched = NSHashTable<NSScrollView>.weakObjects()
  private static func watch(_ sv: NSScrollView) {
    guard !watched.contains(sv) else { return }
    watched.add(sv)
    let center = NotificationCenter.default, clip = sv.contentView, kept = Observers()
    clip.postsBoundsChangedNotifications = true
    let t = sv.documentView as? NSTableView
    kept.add(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak sv, weak t] _ in
      MainActor.assumeIsolated { if let t { rows(t) }; if let sv { edge(sv) } }
    })
    if let t {
      t.postsFrameChangedNotifications = true
      kept.add(center.addObserver(forName: NSView.frameDidChangeNotification, object: t, queue: .main) { [weak sv, weak t] _ in
        MainActor.assumeIsolated { guard let t else { return }; rows(t); if let sv { edge(sv) }; settled(t) }
      })
      /* a paper's file rows are made as the table is laid out, after its height changed; given their look only then, a
         few kept the inset style's line */
      for name in [NSOutlineView.itemDidExpandNotification, NSOutlineView.itemDidCollapseNotification] {
        kept.add(center.addObserver(forName: name, object: t, queue: .main) { [weak t] _ in MainActor.assumeIsolated { if let t { settled(t) } } })
      }
      kept.add(center.addObserver(forName: NSTableView.selectionDidChangeNotification, object: t, queue: .main) { [weak t] _ in
        MainActor.assumeIsolated { if let t { rows(t) } }
      })
    }
    objc_setAssociatedObject(sv, &Observers.key, kept, .OBJC_ASSOCIATION_RETAIN)
  }
  private final class Observers {
    nonisolated(unsafe) static var key: UInt8 = 0
    private var tokens: [NSObjectProtocol] = []
    func add(_ t: NSObjectProtocol) { tokens.append(t) }
    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
  }

  private static func settled(_ t: NSTableView) {
    DispatchQueue.main.async { rows(t) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { rows(t) }
  }

  /* the column an outline table hangs its disclosures and its rows' drag on: SwiftUI gives it the first column of the
     order it keeps, hidden or not, and with a hidden one no row opens and none can be dragged (on Apple's forums a drag
     crashed, thread 724097). Title is named outright, as the star's column stands before it */
  private static func outlineColumn(_ o: NSOutlineView) {
    let shown = o.tableColumns.filter { !$0.isHidden }
    guard let want = shown.first(where: { $0.identifier == PapersColumns.title }) ?? shown.first, o.outlineTableColumn !== want else { return }
    o.outlineTableColumn = want
  }

  /* a column shown again comes with the system's cell */
  private static func bareHeader(_ t: NSTableView) {
    for c in t.tableColumns where !(c.headerCell is BareHeaderCell) { c.headerCell = BareHeaderCell.made(for: c) }
    t.headerView?.needsDisplay = true
  }

  /* under a card's header a blur of Papers' own, shown only while something lies under it, at once: under a fade a fast
     scroll ran content sharp under the header. macOS's own scroll edge effect is hidden: it draws its blurs in a
     capture group the window's scroll views share, captured at the first one drawn, so a second view's blur sampled a
     capture taken before its content was drawn. Only a table's scroll view, or one that says a card's header lies over
     it (a BareScroll, or one holding a StripHandle), has the blur; any other keeps the system's edge (the sidebar). Its
     top inset alone does not say it: the sidebar's was read as 52 once while the window left full screen with its
     toolbar shown. The 8 points of slack: a view may rest a margin short of its inset */
  private static let headered = NSHashTable<NSScrollView>.weakObjects()
  /// `sv` lies under a card's header (StripHandle).
  static func underHeader(_ sv: NSScrollView) { headered.add(sv) }
  static func edge(_ sv: NSScrollView) {
    let clip = sv.contentView
    let height = clip.contentInsets.top
    let shown: CGFloat = clip.bounds.minY > -height + 8 ? 1 : 0
    let barred = (sv is BareScroll || sv.documentView is NSTableView || headered.contains(sv)) && height >= 20
    for pocket in sv.subviews where name(pocket) == "NSScrollPocket" {
      let alpha: CGFloat = barred ? 0 : shown
      guard pocket.alphaValue != alpha else { continue }
      pocket.isHidden = false
      pocket.alphaValue = alpha
    }
    if barred { frost(sv, height: height, shown: shown) }
  }

  /* a table's column names kept over the blur, whatever AppKit's own layout puts back */
  private static func frost(_ sv: NSScrollView, height: CGFloat, shown: CGFloat) {
    HeaderFrost.show(sv, height: height, on: shown > 0)
    let r = HeaderFrost.parts(sv).rule
    if let names = sv.subviews.compactMap({ $0 as? NSClipView }).first(where: { $0.documentView is NSTableHeaderView }),
       let i = sv.subviews.firstIndex(of: names), let j = sv.subviews.firstIndex(of: r), i < j {
      sv.addSubview(names, positioned: .above, relativeTo: r)
    }
  }

  /* the inset style draws a rule under each row, a view of its own that the table's grid and SwiftUI's listRowSeparator
     do not reach */
  private static func rows(_ t: NSTableView) {
    if t.selectionHighlightStyle != .none { t.selectionHighlightStyle = .none }
    t.enumerateAvailableRowViews { row, _ in
      for v in row.subviews where name(v) == "_NSTableRowSeparatorDrawingView" { v.isHidden = true }
      glass(row)
    }
  }

  /* the chosen rows' glass follows each row view's isSelected and isEmphasized, which AppKit sets for every way a row
     is chosen or made anew; drawn from the selection's notifications, rows made in between escaped */
  private static var hooked = false
  static func hook() {
    guard !hooked else { return }
    hooked = true
    for (theirs, ours) in [(#selector(setter: NSTableRowView.isSelected), #selector(NSTableRowView.papers_setSelected(_:))),
                           (#selector(setter: NSTableRowView.isEmphasized), #selector(NSTableRowView.papers_setEmphasized(_:)))] {
      if let a = class_getInstanceMethod(NSTableRowView.self, theirs), let b = class_getInstanceMethod(NSTableRowView.self, ours) { method_exchangeImplementations(a, b) }
    }
    /* didAddSubview is NSView's own: ours is added to the row view's class alone, never swapped on NSView, which every
       view shares */
    if let original = class_getInstanceMethod(NSTableRowView.self, #selector(NSView.didAddSubview(_:))),
       let ours = class_getInstanceMethod(NSTableRowView.self, #selector(NSTableRowView.papers_didAddSubview(_:))) {
      if class_addMethod(NSTableRowView.self, #selector(NSView.didAddSubview(_:)), method_getImplementation(ours), method_getTypeEncoding(ours)) {
        class_replaceMethod(NSTableRowView.self, #selector(NSTableRowView.papers_didAddSubview(_:)), method_getImplementation(original), method_getTypeEncoding(original))
      } else {
        method_exchangeImplementations(original, ours)
      }
    }
    for (theirs, ours) in [(#selector(NSDraggingSource.draggingSession(_:willBeginAt:)), #selector(NSTableView.papers_dragBegan(_:willBeginAt:))),
                           (#selector(NSDraggingSource.draggingSession(_:endedAt:operation:)), #selector(NSTableView.papers_dragEnded(_:endedAt:operation:)))] {
      if let a = class_getInstanceMethod(NSTableView.self, theirs), let b = class_getInstanceMethod(NSTableView.self, ours) { method_exchangeImplementations(a, b) }
    }
    if let a = class_getInstanceMethod(NSTableHeaderView.self, #selector(NSView.menu(for:))),
       let b = class_getInstanceMethod(NSTableHeaderView.self, #selector(NSTableHeaderView.papers_menu(for:))) {
      method_exchangeImplementations(a, b)
    }
    hookDrops()
  }


  /* while rows are dragged, those left behind lose their tint, as in a window not in front */
  static var dragging: Set<ObjectIdentifier> = []
  static func dragging(_ t: NSTableView, _ on: Bool) {
    if on { dragging.insert(ObjectIdentifier(t)) } else { dragging.remove(ObjectIdentifier(t)) }
    rows(t)
  }

  /* files dropped on the table, as the Finder's list takes them: SwiftUI's table answers a drop on a row with an
     operation of its own, no green +, and refuses one on the space below the rows, which AppKit proposes with no item;
     the table, a drop destination for its rows, also covers the list's own drop. A drop below the rows goes to
     `background`, with no outline round the table */
  static var background: (([URL]) -> Bool)?
  private static var feedbacks: [ObjectIdentifier: NSTableView.DraggingDestinationFeedbackStyle] = [:]
  private static func hookDrops() {
    guard let coordinator = NSClassFromString("SwiftUI.AppKitOutlineTableCoordinator") else { return }
    let validate = NSSelectorFromString("outlineView:validateDrop:proposedItem:proposedChildIndex:")
    let accept = NSSelectorFromString("outlineView:acceptDrop:item:childIndex:")
    func urls(_ info: NSDraggingInfo) -> [URL] { (info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? [] }
    if let m = class_getInstanceMethod(coordinator, validate) {
      typealias Validate = @convention(c) (AnyObject, Selector, NSOutlineView, NSDraggingInfo, AnyObject?, Int) -> NSDragOperation
      let original = unsafeBitCast(method_getImplementation(m), to: Validate.self)
      let ours: @convention(block) (AnyObject, NSOutlineView, NSDraggingInfo, AnyObject?, Int) -> NSDragOperation = { me, table, info, _, _ in
        guard info.draggingSource == nil else { return [] }   /* begun in Papers: a row of its own */
        let feedback = feedbacks[ObjectIdentifier(table)] ?? table.draggingDestinationFeedbackStyle
        feedbacks[ObjectIdentifier(table)] = feedback
        let under = table.row(at: table.convert(info.draggingLocation, from: nil))
        if under >= 0, let row = table.item(atRow: under) {
          table.draggingDestinationFeedbackStyle = feedback
          table.setDropItem(row, dropChildIndex: NSOutlineViewDropOnItemIndex)
          return original(me, validate, table, info, row as AnyObject, NSOutlineViewDropOnItemIndex).isEmpty ? [] : .copy
        }
        guard background != nil, !urls(info).isEmpty else { return [] }
        table.draggingDestinationFeedbackStyle = .none
        table.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .copy
      }
      method_setImplementation(m, imp_implementationWithBlock(ours))
    }
    if let m = class_getInstanceMethod(coordinator, accept) {
      typealias Accept = @convention(c) (AnyObject, Selector, NSOutlineView, NSDraggingInfo, AnyObject?, Int) -> Bool
      let original = unsafeBitCast(method_getImplementation(m), to: Accept.self)
      let ours: @convention(block) (AnyObject, NSOutlineView, NSDraggingInfo, AnyObject?, Int) -> Bool = { me, table, info, item, index in
        if item == nil, let background { return background(urls(info)) }
        return original(me, accept, table, info, item, index)
      }
      method_setImplementation(m, imp_implementationWithBlock(ours))
    }
  }
  static func glass(_ row: NSTableRowView) {
    guard let t = row.superview as? NSTableView, t.selectionHighlightStyle == .none else { return }
    GlassRow.show(row, tint: dragging.contains(ObjectIdentifier(t)) ? nil : GlassRow.tint)
  }

  static func name(_ v: NSView) -> String { String(describing: type(of: v)) }

}

/* swapped in by TableLook.hook: each papers_ name now calls AppKit's own method */
extension NSTableRowView {
  @objc dynamic func papers_setSelected(_ selected: Bool) {
    papers_setSelected(selected)
    TableLook.glass(self)
  }
  @objc dynamic func papers_setEmphasized(_ emphasized: Bool) {
    papers_setEmphasized(emphasized)
    TableLook.glass(self)
  }
  /* the inset style's rule hidden as it is added: hidden after, a row made anew showed its rule for a moment */
  @objc dynamic func papers_didAddSubview(_ v: NSView) {
    papers_didAddSubview(v)
    if TableLook.name(v) == "_NSTableRowSeparatorDrawingView" { v.isHidden = true }
  }
}

/* AppKit's own header menu, its Hide item gone as the ticks do the same */
extension NSTableHeaderView {
  @objc dynamic func papers_menu(for event: NSEvent) -> NSMenu? {
    guard let menu = papers_menu(for: event) else { return nil }
    while let first = menu.items.first,
          first.isSeparatorItem || first.action.map(NSStringFromSelector) == "_handleColumnVisibilityHideMenuItem:" {
      menu.removeItem(first)
    }
    /* the star set in the title itself: AppKit's column menu draws no item image */
    for item in menu.items where item.title.contains("\u{FFFC}") {
      item.title = String(localized: "Starred")
      let star = NSTextAttachment()
      star.image = NSImage(systemSymbolName: "star", accessibilityDescription: String(localized: "Starred"))
      item.attributedTitle = NSAttributedString(attachment: star)
    }
    return menu
  }
}

extension NSTableView {
  @objc dynamic func papers_dragBegan(_ session: NSDraggingSession, willBeginAt point: NSPoint) {
    papers_dragBegan(session, willBeginAt: point)
    TableLook.dragging(self, true)
  }
  @objc dynamic func papers_dragEnded(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
    papers_dragEnded(session, endedAt: point, operation: operation)
    TableLook.dragging(self, false)
  }
}

/* with no background of its own: the system's cell fills the names' row, a band apart from the bar */
final class BareHeaderCell: NSTableHeaderCell {
  var symbol: String?   /* drawn in place of the name */
  /* by the column's id, as its word is translated; the word kept for the column menu, VoiceOver and the pointer */
  private static let symbols = ["reading": "book"]
  /* the one maker of these cells: TableLook and the AppKit tables both make them. SwiftUI sets the star's SF Symbol in
     the header's text as an attachment, or nothing yet; a symbol has no name of its own for VoiceOver and the pointer */
  static func made(for c: NSTableColumn) -> BareHeaderCell {
    let b = BareHeaderCell(textCell: c.headerCell.stringValue)
    b.alignment = c.headerCell.alignment
    if c.headerCell.stringValue.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces).isEmpty {
      b.symbol = "star"
      b.setAccessibilityLabel(String(localized: "Starred"))
      c.headerToolTip = String(localized: "Starred")
    } else if let s = symbols[c.identifier.rawValue] {
      b.symbol = s
      c.resizingMask = []
      b.setAccessibilityLabel(c.headerCell.stringValue)
      c.headerToolTip = c.headerCell.stringValue
    }
    return b
  }
  /* without its background the cell sets its name at the top of the frame and its sort arrow in the middle */
  override func draw(withFrame f: NSRect, in v: NSView) {
    /* AppKit fills the header's ends, the leading inset and the space after the last column, with a copy of the last
       column's cell: a symbol is drawn only by the cell its column holds */
    if symbol != nil, let h = v as? NSTableHeaderView, let t = h.tableView {
      guard let i = t.tableColumns.firstIndex(where: { $0.headerCell === self }),
            h.headerRect(ofColumn: i).contains(NSPoint(x: f.midX, y: f.midY)) else { return }
    }
    if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular).applying(.init(hierarchicalColor: .secondaryLabelColor))) {
      let s = image.size
      image.draw(in: NSRect(x: f.midX - s.width / 2, y: f.midY - s.height / 2, width: s.width, height: s.height))
    } else {
      let d = max(0, (f.height - attributedStringValue.size().height) / 2)
      drawInterior(withFrame: f.insetBy(dx: 0, dy: d), in: v)
    }
    /* the divider, drawn by the system with the background, so drawn here */
    guard f.width > 12, let h = v as? NSTableHeaderView, let t = h.tableView,
          h.column(at: NSPoint(x: f.midX, y: f.midY)) < t.numberOfColumns - 1 else { return }
    let night = v.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    (night ? NSColor.separatorColor : NSColor.black.withAlphaComponent(0.18)).setFill()   /* by day the separator's grey is lost on the pale card */
    NSRect(x: f.maxX - 1, y: f.midY - 8, width: 1, height: 16).fill()
  }
}

/* AppKit's table keeps its rows at the width they had when the card beside it opens, closes or is dragged wider */
@MainActor enum TableRows {
  static func refit(after delay: Double = 0) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      func walk(_ v: NSView) {
        if v.identifier == ReaderTabs.reader { return }   /* a tab's reader's lists are Proof's */
        if let t = v as? NSTableView {
          t.tile()
          t.enumerateAvailableRowViews { row, _ in row.frame.size.width = t.bounds.width; row.needsLayout = true; row.needsDisplay = true }
        }
        v.subviews.forEach(walk)
      }
      NSApp.windows.compactMap(\.contentView).forEach(walk)
    }
  }
}
