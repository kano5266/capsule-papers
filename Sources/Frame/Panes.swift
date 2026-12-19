import AppKit
import SwiftUI

/* ---------- the right area of views: each view a card of its own, in at most two columns, shown from the views
   button's card, dragged into place by its header or from that card ---------- */

/// One view of the right area. Its id is what the arrangement stores.
package struct PaneItem: Hashable, Sendable {
  package let id: String, symbol: String, name: String, help: String
  /// its part of its column's height before one is set by dragging
  package var share: CGFloat
  package init(id: String, symbol: String, name: String, help: String? = nil, share: CGFloat = 1) {
    self.id = id; self.symbol = symbol; self.name = name; self.help = help ?? name; self.share = share
  }
}

/// One arrangement of the right area, kept in the settings: "info|note,chat" names the columns left to right, each its
/// views top to bottom; "note=1,chat=1" each view's part of its column.
package struct PaneStore: Equatable {
  package let columnsKey: String, sharesKey: String, defaults: String
  package let items: [PaneItem]
  /// views not offered now: kept in the arrangement, not laid out
  package var hidden: Set<String>
  package init(columnsKey: String, sharesKey: String, defaults: String, items: [PaneItem], hidden: Set<String> = []) {
    self.columnsKey = columnsKey; self.sharesKey = sharesKey; self.defaults = defaults; self.items = items; self.hidden = hidden
  }

  package var raw: String { UserDefaults.standard.string(forKey: columnsKey) ?? defaults }
  package func item(_ id: String) -> PaneItem? { items.first { $0.id == id } }
  package func columns(_ s: String) -> [[PaneItem]] {
    var seen = Set<String>()
    let cols = s.split(separator: "|").map { col in
      col.split(separator: ",").compactMap { item(String($0)) }.filter { seen.insert($0.id).inserted }
    }.filter { !$0.isEmpty }
    return Array(cols.prefix(2))
  }
  package func columns() -> [[PaneItem]] { columns(raw) }
  /// the columns as laid out: the hidden views left out
  package func laid(_ s: String) -> [[PaneItem]] { columns(s).map { $0.filter { !hidden.contains($0.id) } }.filter { !$0.isEmpty } }
  package func shown() -> [PaneItem] { columns().flatMap { $0 } }
  package func setColumns(_ cols: [[PaneItem]]) {
    UserDefaults.standard.set(cols.filter { !$0.isEmpty }.map { $0.map(\.id).joined(separator: ",") }.joined(separator: "|"), forKey: columnsKey)
  }
  package func shares(_ s: String) -> [String: CGFloat] {
    var d = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.share) })
    for pair in s.split(separator: ",") {
      let kv = pair.split(separator: "=")
      if kv.count == 2, item(String(kv[0])) != nil, let x = Double(kv[1]), x > 0 { d[String(kv[0])] = CGFloat(x) }
    }
    return d
  }
  package func setShares(_ d: [String: CGFloat]) {
    UserDefaults.standard.set(d.sorted { $0.key < $1.key }.map { "\($0.key)=\(Double($0.value))" }.joined(separator: ","), forKey: sharesKey)
  }
  package func set(_ views: [PaneItem]) { setColumns([views]) }
  package func remove(_ v: PaneItem) { setColumns(columns().map { $0.filter { $0 != v } }) }
  /// a view shown with a click goes under the last column's
  package func add(_ v: PaneItem) {
    var cols = columns()
    guard !cols.joined().contains(v) else { return }
    if cols.isEmpty { cols = [[v]] } else { cols[cols.count - 1].append(v) }
    setColumns(cols)
  }
  package func reset() { UserDefaults.standard.set(defaults, forKey: columnsKey) }
  /// the view shown if not, else closed
  package func toggle(_ v: PaneItem) { if shown().contains(v) { remove(v) } else { add(v) } }
  /// A tile clicked: with the panel put away, the panel out with that view alone; else the view shown or closed, the
  /// last one closed putting the panel away.
  @MainActor package func choose(_ v: PaneItem, panel: Bool, togglePanel: @escaping () -> Void) {
    guard panel else { set([v]); togglePanel(); return }
    if shown() == [v] { putAway(togglePanel) } else { toggle(v) }
  }
  /// A card's Close: the last view closed puts the panel away.
  @MainActor package func close(_ v: PaneItem, togglePanel: @escaping () -> Void) {
    if shown().filter({ $0 != v }).allSatisfy({ hidden.contains($0.id) }) { putAway(togglePanel) } else { remove(v) }
  }
  /* the views back to the first ones once the panel has gone */
  @MainActor private func putAway(_ togglePanel: () -> Void) {
    togglePanel()
    let s = self
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { s.reset() }
  }
  /// the columns laid out side by side, at least one
  package func columnCount(_ s: String) -> Int { max(1, laid(s).count) }
}

extension Frame {
  /// a column of the right area: its least width, and its width until dragged and after a double-click at its edge
  package static let paneLeast: CGFloat = columnLeast, paneStandard: CGFloat = 372
}

/// The views button's symbol: the stacked thirds came with macOS 27.2; this since macOS 12.
package let paneViewsSymbol = "rectangle.3.group"

/// The right area's cards: each placed by its frame in one stack, not a stack per column, so a card moved to the other
/// column is the same view and keeps what it holds.
package struct PaneStack<Content: View, Buttons: View>: View {
  let store: PaneStore
  let togglePanel: () -> Void
  let content: (PaneItem) -> Content
  let buttons: (PaneItem, Bool) -> Buttons
  /* the store's two settings as read by the app's view, which follows them */
  let raw: String, sharesRaw: String
  /* the views laid out, following the arrangement with motion: one coming or going is laid at no height */
  @State private var laid: [[PaneItem]] = []
  @State private var folded: Set<PaneItem> = []
  @State private var laidKey = ""
  @State private var dragFrom: (CGFloat, CGFloat)?

  /// `arrangement` and `shares` are the store's settings as an @AppStorage of the app's reads them; `buttons` gets the
  /// view and whether its card is the top right one.
  package init(store: PaneStore, arrangement: String, shares: String, togglePanel: @escaping () -> Void,
               @ViewBuilder content: @escaping (PaneItem) -> Content, @ViewBuilder buttons: @escaping (PaneItem, Bool) -> Buttons) {
    self.store = store; self.raw = arrangement; self.sharesRaw = shares; self.togglePanel = togglePanel; self.content = content; self.buttons = buttons
  }

  private var arranged: [[PaneItem]] { store.laid(raw) }

  package var body: some View {
    GeometryReader { g in
      let shares = store.shares(sharesRaw)
      let d = PaneDrag.shared, cols = d.preview ?? laid
      let r = PaneLayout(columns: cols, folded: d.preview == nil ? folded : [], shares: shares, size: g.size)
      ZStack(alignment: .topLeading) {
        ForEach(cols.flatMap { $0 }, id: \.self) { v in
          let f = r.frames[v] ?? .zero, shut = d.preview == nil && folded.contains(v)
          /* the slot's glass stays until the dragged tile has grown into it: taken away in the same change, the tile's
             glass was drawn unmoved at the pointer */
          let slot = d.preview != nil && d.item == v && d.leaving?.faded != true
          ZStack { content(v) }
            .safeAreaInset(edge: .top, spacing: 0) {
              PaneHeader(item: v, close: { store.close(v, togglePanel: togglePanel) },
                         moved: { PaneDrag.shared.move(v, card: true, to: $0, store: store) }, dropped: { PaneDrag.shared.drop() }) {
                buttons(v, v == r.topRight)
              }
            }
            .frame(width: f.width, height: f.height, alignment: .top)
            .clipped()
            .modifier(Card())
            .opacity(shut || slot ? 0 : d.item == v && d.fromCard ? 0.4 : 1)
            .overlay { if slot { PaneSlot() } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { PaneDrag.shared.frames[v] = $0 }
            .onDisappear { PaneDrag.shared.frames[v] = nil }
            .offset(x: f.minX, y: f.minY)
        }
        ForEach(r.lines, id: \.below) { l in
          PaneEdge { dy in drag(l.above, l.below, dy, room: l.room, whole: l.whole, shares: shares) } reset: {
            withAnimation(Frame.slide) { store.setShares([:]) }
          }
            .frame(width: l.frame.width)
            .offset(x: l.frame.minX, y: l.frame.minY)
        }
      }
    }
    .onChange(of: arranged, initial: true) { _, now in follow(now) }
  }

  /* a view shown comes in from no height as the others make room, one closed folds away as they take its room, its
     column with it when it was the column's last; one moved goes to its place */
  private func follow(_ now: [[PaneItem]]) {
    if laid.isEmpty || laidKey != store.columnsKey { laid = now; folded = []; laidKey = store.columnsKey; return }
    let was = laid.flatMap { $0 }, nowFlat = now.flatMap { $0 }
    let added = nowFlat.filter { !was.contains($0) }, gone = was.filter { !nowFlat.contains($0) && !folded.contains($0) }
    var next = now
    for (ci, col) in laid.enumerated() where col.contains(where: { gone.contains($0) }) {
      let going = col.filter { gone.contains($0) }
      if col.allSatisfy({ gone.contains($0) || folded.contains($0) }) { next.insert(going, at: min(ci, next.count)); continue }
      let kept = col.filter { !gone.contains($0) }
      guard let ni = next.firstIndex(where: { n in kept.contains { n.contains($0) } }) else { next.append(going); continue }
      for g in going { next[ni].insert(g, at: min(col.firstIndex(of: g)!, next[ni].count)) }
    }
    if !added.isEmpty && added == [PaneDrag.shared.landing] {
      withAnimation(Frame.slide) { laid = next }
    } else if !added.isEmpty {
      var t = Transaction(); t.disablesAnimations = true
      withTransaction(t) { folded.formUnion(added); laid = next }
      DispatchQueue.main.async { withAnimation(Frame.slide) { folded.subtract(added) } }
    } else if next != laid {
      withAnimation(Frame.slide) { laid = next }
    }
    if !gone.isEmpty {
      withAnimation(Frame.slide) { folded.formUnion(gone) }
      DispatchQueue.main.asyncAfter(deadline: .now() + Frame.slideSeconds) {
        let out = gone.filter { v in !arranged.contains { $0.contains(v) } }
        laid = laid.map { $0.filter { !out.contains($0) } }.filter { !$0.isEmpty }
        folded.subtract(out)
      }
    }
  }

  /* the line between two cards moved, neither under its header and 80 of what it holds */
  private func drag(_ a: PaneItem, _ b: PaneItem, _ dy: CGFloat?, room: CGFloat, whole: CGFloat, shares: [String: CGFloat]) {
    guard let dy, room > 0 else { dragFrom = nil; return }
    let from = dragFrom ?? (room * shares[a.id]! / whole, room * shares[b.id]! / whole)
    dragFrom = from
    let both = from.0 + from.1, least = min(Frame.header + 80, both / 2)
    let top = min(max(from.0 + dy, least), both - least)
    var s = shares
    s[a.id] = top / room * whole; s[b.id] = (both - top) / room * whole
    store.setShares(s)
  }
}

/// A view's header: its symbol left of its name, turned into Close while the pointer is on the header, as a tab's ×;
/// its own buttons at the right. Dragged by it, the card goes to another place.
package struct PaneHeader<Buttons: View>: View {
  let item: PaneItem
  let close: () -> Void
  var moved: (CGPoint) -> Void = { _ in }
  var dropped: () -> Void = {}
  @ViewBuilder let buttons: () -> Buttons
  @State private var over = false
  @Environment(\.buttonSize) private var buttonSize
  package init(item: PaneItem, close: @escaping () -> Void, moved: @escaping (CGPoint) -> Void = { _ in }, dropped: @escaping () -> Void = {},
               @ViewBuilder buttons: @escaping () -> Buttons) {
    self.item = item; self.close = close; self.moved = moved; self.dropped = dropped; self.buttons = buttons
  }
  package var body: some View {
    HStack(spacing: 8) {
      Group {
        if over { CardButton(symbol: "xmark", help: "Close", name: "Close") { close() } }
        else { Image(systemName: item.symbol).foregroundStyle(.secondary).frame(width: buttonSize.size, height: buttonSize.size) }
      }
      Text(item.name).font(.headline).lineLimit(1).headerTitle()
      Spacer(minLength: 8)
      HStack(spacing: 8) { buttons() }
    }
    .headerLine(.button)
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).onChanged { moved($0.location) }.onEnded { _ in dropped() })
    .background(HoverArea { over = $0 })
  }
}

/// A column of views' width when there are `n`: each column added takes its room from the main content and the columns
/// there in proportion to their widths, the main content's counted at `contentWeight`, so it gives least. `one` is a
/// column's width alone, `room` the main content's and the columns' together. A column taken away gives its room back
/// by the same rule, so the widths return.
package enum PaneShare {
  package static let contentWeight: CGFloat = 0.5
  package static func column(_ one: CGFloat, n: Int, room: CGFloat) -> CGFloat {
    var c = one, p = max(0, room - one)
    if n > 1 {
      for m in 1..<n {
        let k = (c + Frame.inset) / (contentWeight * p + CGFloat(m + 1) * c)
        c *= 1 - k; p *= 1 - contentWeight * k
      }
    }
    return c
  }
  /// the width alone that gives a column `c` when there are `n`
  package static func one(for c: CGFloat, n: Int, room: CGFloat) -> CGFloat {
    guard n > 1 else { return c }
    var lo = c, hi = max(c, room)
    for _ in 0..<40 { let mid = (lo + hi) / 2; if column(mid, n: n, room: room) < c { lo = mid } else { hi = mid } }
    return (lo + hi) / 2
  }
}

/// The views button, at the end of the top-right card's header: it grows into `menu`.
package struct PaneViewsButton<Menu: View>: View {
  @Binding var open: Bool
  @ViewBuilder let menu: () -> Menu
  package init(open: Binding<Bool>, @ViewBuilder menu: @escaping () -> Menu) { self._open = open; self.menu = menu }
  package var body: some View {
    HeaderDrop(open: $open, kind: .chip) {
      CardButton(symbol: paneViewsSymbol, help: "Views", name: "Views") { open.toggle() }
    } card: { menu() }
  }
}

/// The views button's card: a tile for each view in rows of three, lit while it is shown; a click shows it or closes
/// it, a drag takes it to a place.
package struct PaneMenu: View {
  let store: PaneStore
  let items: [PaneItem]
  let lit: Set<PaneItem>
  let choose: (PaneItem) -> Void
  var done: () -> Void
  package init(store: PaneStore, items: [PaneItem], lit: Set<PaneItem>, choose: @escaping (PaneItem) -> Void, done: @escaping () -> Void = {}) {
    self.store = store; self.items = items; self.lit = lit; self.choose = choose; self.done = done
  }
  package var body: some View {
    VStack(spacing: 8) {
      ForEach(Array(stride(from: 0, to: items.count, by: 3)), id: \.self) { i in
        HStack(spacing: 8) {
          ForEach(items[i..<min(i + 3, items.count)], id: \.self) { v in
            PaneTile(item: v, lit: lit.contains(v)) { choose(v) }
              .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { if PaneDrag.shared.lift(v, at: $0.location, store: store) { done() } })
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .fixedSize()
  }
}

/* a view's symbol over its name on the frame's glass, its corners the card's less its inset; lit while its view is
   shown, white on the tint as CardButton's */
struct PaneTile: View {
  let item: PaneItem
  let lit: Bool
  let act: () -> Void
  @State private var over = false
  @Environment(\.appearsActive) private var active
  @Environment(\.cardGlass) private var glass
  @Environment(\.onGlass) private var chosen
  @Environment(\.appColour) private var colour
  var body: some View {
    Button(action: act) {
      PaneTileFace(item: item)
        .frame(width: 64, height: 50)
        .foregroundStyle(lit && active ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background { FloatingCard<EmptyView>.inner.fill(Color.primary.opacity(over && !lit ? 0.09 : 0)).padding(2) }
        .contentShape(FloatingCard<EmptyView>.inner)
    }
    .buttonStyle(.plain)
    .onHover { over = $0 }
    .rimmedGlass((lit ? chosen ?? .regular.tint(colour.tone) : glass ?? .regular).interactive(), in: FloatingCard<EmptyView>.inner)
    .animation(.easeInOut(duration: 0.2), value: lit)
    .help(item.help)
  }
}

private struct PaneTileFace: View {
  let item: PaneItem
  var body: some View {
    VStack(spacing: 3) {
      Image(systemName: item.symbol).font(.system(size: 18)).frame(height: 24)
      Text(item.name).font(.subheadline.weight(.semibold))
    }
  }
}

/// A view dragged, from the views card or by its card's header, over the right area's cards: the place it would go lit,
/// beside a card only while the views would stay in two columns.
@MainActor @Observable package final class PaneDrag {
  package static let shared = PaneDrag()
  enum Side { case above, below, left, right }
  private(set) var item: PaneItem?
  private(set) var fromCard = false
  private(set) var point: CGPoint = .zero
  /// the columns as they would be if let go here, the dragged view's card an empty slot among them
  package private(set) var preview: [[PaneItem]]?
  /* let go: the dragged view grown into its place, or shrunk where it went nowhere, then faded */
  private(set) var leaving: (at: CGRect?, faded: Bool)?
  /* the view just dropped in, which its card takes without unfolding */
  @ObservationIgnored private(set) var landing: PaneItem?
  @ObservationIgnored private var zone: (view: PaneItem, side: Side)?
  @ObservationIgnored private var monitor: Any?
  @ObservationIgnored private var store: PaneStore?
  /* each card's frame in the window, and as they were when the drag began: the place is found among those, so the cards
     making room do not move it under the pointer */
  @ObservationIgnored var frames: [PaneItem: CGRect] = [:]
  @ObservationIgnored private var start: [PaneItem: CGRect] = [:]

  func move(_ v: PaneItem, card: Bool, to p: CGPoint, store: PaneStore) {
    guard leaving == nil else { return }
    if item == nil { item = v; fromCard = card; self.store = store; start = frames }
    point = p
    if preview != nil, let slot = frames[v], slot.contains(p) { return }
    let cols = store.columns()
    let beside = cols.map { $0.filter { $0 != v } }.filter { !$0.isEmpty }.count < 2
    zone = nil
    for (u, r) in start where r.height > 0 && r.contains(p) && u != v && cols.joined().contains(u) {
      let fx = (p.x - r.minX) / r.width
      zone = (u, beside && fx < 0.25 ? .left : beside && fx > 0.75 ? .right : p.y < r.midY ? .above : .below)
    }
    let next = zone.map { z in placed(v, by: z.view, z.side, in: cols).map { $0.filter { !store.hidden.contains($0.id) } }.filter { !$0.isEmpty } }
    if next != preview { withAnimation(Frame.slide) { preview = next } }
  }

  /* the columns with the view put by another */
  private func placed(_ v: PaneItem, by u: PaneItem, _ side: Side, in columns: [[PaneItem]]) -> [[PaneItem]] {
    var cols = columns.map { $0.filter { $0 != v } }.filter { !$0.isEmpty }
    guard let ci = cols.firstIndex(where: { $0.contains(u) }), let i = cols[ci].firstIndex(of: u) else { return columns }
    switch side {
    case .above: cols[ci].insert(v, at: i)
    case .below: cols[ci].insert(v, at: i + 1)
    case .left: cols.insert([v], at: ci)
    case .right: cols.insert([v], at: ci + 1)
    }
    return cols
  }

  /* a view picked up from the views card, which closes under it: the window follows the pointer from here, as the
     card's gesture ends with the card */
  func lift(_ v: PaneItem, at p: CGPoint, store: PaneStore) -> Bool {
    guard item == nil, monitor == nil else { return false }
    move(v, card: false, to: p, store: store)
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] e in
      guard let self, let root = e.window?.contentView else { return e }
      let q = root.convert(e.locationInWindow, from: nil)
      let at = CGPoint(x: q.x, y: root.isFlipped ? q.y : root.bounds.height - q.y)
      if e.type == .leftMouseUp { self.drop() } else if let v = self.item, let s = self.store { self.move(v, card: false, to: at, store: s) }
      return e
    }
    return true
  }

  /* the preview stays until the cards follow the columns written, which are the same */
  func drop() {
    if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    let target = zone != nil ? item.flatMap { frames[$0] } : nil
    let grow = target != nil ? 0.3 : 0
    if let v = item, let (u, side) = zone, let store {
      landing = v
      store.setColumns(placed(v, by: u, side, in: store.columns()))
    }
    zone = nil
    if let r = target { withAnimation(.spring(duration: grow, bounce: 0.15)) { leaving = (r, false) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + grow) { [self] in
      withAnimation(.easeOut(duration: 0.18)) { leaving = (leaving?.at, true) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + grow + 0.18) { [self] in
      var t = Transaction(); t.disablesAnimations = true
      withTransaction(t) { item = nil; preview = nil; leaving = nil }
      landing = nil
    }
  }
}

/* the place a dragged view's card would take: a card's edge and the light along its top, with no ground */
struct PaneSlot: View {
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Frame.radius, style: .continuous), day = scheme == .light
    shape.strokeBorder(Color.white.opacity(day ? Card.edge.day : Card.edge.night), lineWidth: Card.edge.width)
      .overlay(LinearGradient(colors: [.white.opacity(day ? Card.topLight.day : Card.topLight.night), .clear], startPoint: .top, endPoint: .center)
        .mask(shape.strokeBorder(lineWidth: 1)))
  }
}

/// Over the window, the view dragged: a tile under the pointer, grown into its card when let go in a place.
package struct PaneDragLayer: View {
  package init() {}
  package var body: some View {
    let d = PaneDrag.shared
    GeometryReader { g in
      let o = g.frame(in: .global).origin
      if let v = d.item {
        let grown = d.leaving?.at
        let f = grown ?? CGRect(x: d.point.x - 32, y: d.point.y - 25, width: 64, height: 50)
        let faded = d.leaving?.faded == true
        ZStack(alignment: .topLeading) {
          PaneTileFace(item: v)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(grown == nil ? 1 : 0)
          HStack(spacing: 8) {
            Image(systemName: v.symbol).foregroundStyle(.secondary).frame(width: 28, height: 28)
            Text(v.name).font(.headline).lineLimit(1)
          }
          .padding(.horizontal, Frame.inset).frame(height: Frame.header)
          .opacity(grown == nil ? 0 : 1)
        }
        .frame(width: f.width, height: f.height)
        .appGlass(in: RoundedRectangle(cornerRadius: grown == nil ? Frame.radius - Frame.floatingInset : Frame.radius, style: .continuous), floating: true)
        .scaleEffect(faded && grown == nil ? 0.6 : 1)
        .opacity(faded ? 0 : 1)
        .position(x: f.midX - o.x, y: f.midY - o.y)
      }
    }
    .allowsHitTesting(false)
  }
}

/* where each card lies: the columns side by side at one width, 8 apart, a column whose views are all folded at no
   width; in each, the cards top to bottom by their shares, 8 apart, a folded one at no height */
struct PaneLayout {
  struct Line { let above: PaneItem, below: PaneItem, frame: CGRect, room: CGFloat, whole: CGFloat }
  var frames: [PaneItem: CGRect] = [:]
  var lines: [Line] = []
  var topRight: PaneItem?
  init(columns: [[PaneItem]], folded: Set<PaneItem>, shares: [String: CGFloat], size: CGSize) {
    let gap = Frame.inset
    let open = columns.map { $0.filter { !folded.contains($0) } }
    let n = open.filter { !$0.isEmpty }.count
    let width = n == 0 ? 0 : (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
    var x: CGFloat = 0, placed = false
    for (ci, col) in columns.enumerated() {
      let shown = open[ci], w = shown.isEmpty ? 0 : width
      if !shown.isEmpty && placed { x += gap }
      let room = max(0, size.height - gap * CGFloat(max(0, shown.count - 1)))
      let whole = shown.map { shares[$0.id] ?? $0.share }.reduce(0, +)
      var y: CGFloat = 0, last: PaneItem?
      for v in col {
        let shut = folded.contains(v)
        if !shut, let last { y += gap; lines.append(Line(above: last, below: v, frame: CGRect(x: x, y: y - gap, width: w, height: gap), room: room, whole: whole)) }
        let h = shut || whole == 0 ? 0 : room * (shares[v.id] ?? v.share) / whole
        frames[v] = CGRect(x: x, y: y, width: w, height: h)
        y += h
        if !shut { last = v }
      }
      if !shown.isEmpty { x += w; placed = true; topRight = shown.first }
    }
  }
}

/* the gap between two stacked cards, the line between them: dragged to move it, double-clicked to put it back, as the
   columns' edge (ColumnEdge) on its side */
struct PaneEdge: View {
  let drag: (CGFloat?) -> Void
  let reset: () -> Void
  @State private var lit = false
  @State private var dragging = false
  var body: some View {
    Capsule().fill(.secondary).frame(width: 36, height: 4).opacity(lit || dragging ? 0.7 : 0)
      .animation(.easeOut(duration: 0.15), value: lit || dragging)
      .frame(maxWidth: .infinity).frame(height: Frame.inset)
      .contentShape(Rectangle())
      .pointerStyle(.rowResize)
      .onHover { lit = $0 }
      .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { g in dragging = true; drag(g.translation.height) }
        .onEnded { _ in dragging = false; drag(nil) })
      .onTapGesture(count: 2) { reset() }
      .help("Drag to resize. Double-click to reset.")
  }
}

/* the pointer over a view told without taking its presses, so the header's empty room stays the window's */
package struct HoverArea: NSViewRepresentable {
  let hover: (Bool) -> Void
  package init(hover: @escaping (Bool) -> Void) { self.hover = hover }
  package func makeNSView(context: Context) -> Area { Area() }
  package func updateNSView(_ v: Area, context: Context) { v.hover = hover }
  package final class Area: NSView {
    var hover: (Bool) -> Void = { _ in }
    override package init(frame: NSRect) {
      super.init(frame: frame)
      addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required package init?(coder: NSCoder) { fatalError() }
    override package func hitTest(_ p: NSPoint) -> NSView? { nil }
    override package func mouseEntered(with e: NSEvent) { hover(true) }
    override package func mouseExited(with e: NSEvent) { hover(false) }
  }
}
