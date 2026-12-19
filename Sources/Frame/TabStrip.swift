import AppKit
import SwiftUI

package struct TabChip: View {
  let title: String, on: Bool, over: Bool, ruled: Bool
  var height: CGFloat = Frame.button
  var quietInset: CGFloat = Frame.tabQuietInset
  var closes = true
  /// a colour of its own: its ground while shown, lighter under the pointer, none quiet
  var tint: TagTint? = nil
  let close: () -> Void
  /* a tab chosen, by a click or a key, in every app: lit in place, never sliding across the tabs between */
  package static let chooseSeconds = 0.15
  package static let choose = Animation.easeOut(duration: chooseSeconds)
  package var body: some View {
    ZStack {
      Text(title).font(.body.weight(.semibold)).lineLimit(1).truncationMode(.tail)
        .foregroundStyle(on || over ? .primary : .secondary)
        .padding(.horizontal, on || over ? Frame.tabInset : quietInset)
      HStack {
        if (on || over) && closes {
          Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: Frame.tabClose, height: Frame.tabClose).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help("Close Tab (⌘W)")
        }
        Spacer(minLength: 0)
      }
      .padding(.leading, Frame.tabCloseInset(height))
    }
    .frame(maxWidth: .infinity).frame(height: height)
    .tabGround(on: on, over: over, tint: tint)
    .overlay(alignment: .leading) { if ruled { Rectangle().fill(.separator).frame(width: 1, height: Frame.tabRule) } }
    .contentShape(Capsule())
    .zIndex(on ? 1 : 0)
  }
  package init(title: String, on: Bool, over: Bool, ruled: Bool, height: CGFloat = Frame.button, quietInset: CGFloat = Frame.tabQuietInset, closes: Bool = true, tint: TagTint? = nil, close: @escaping () -> Void) {
    self.tint = tint
    self.title = title
    self.on = on
    self.over = over
    self.ruled = ruled
    self.height = height
    self.quietInset = quietInset
    self.closes = closes
    self.close = close
  }
}

extension View {
  /// a tab's right-click menu, as Safari's. Several tabs are closed from the right end, so that an app closing a tab by
  /// its place finds those still to close where they were, and the tab clicked is shown first when the one shown is
  /// among them, so that no tab is shown between.
  package func tabMenu(at i: Int, of n: Int, shown: Int?, show: @escaping () -> Void, close: @escaping (Int) -> Void) -> some View {
    contextMenu {
      Button("Close Tab") { close(i) }
      Button("Close Other Tabs") {
        if let s = shown, s != i { show() }
        for j in (0..<n).reversed() where j != i { close(j) }
      }
      .disabled(n < 2)
      Button("Close Tabs to the Right") {
        if let s = shown, s > i { show() }
        for j in ((i + 1)..<max(i + 1, n)).reversed() { close(j) }
      }
      .disabled(i >= n - 1)
    }
  }
}

/// Chromium's tab strip: after a tab's close mark is clicked the tabs keep their width, so the next tab's mark comes
/// under the pointer, until the pointer leaves the tabs or a tab is added. `closing()` before a close by the mouse.
package struct TabHold {
  package var width: CGFloat?
  fileprivate var seen: CGFloat = 0
  package mutating func closing() { if width == nil, seen > 0 { width = seen } }
  package init(width: CGFloat? = nil) { self.width = width }
}
extension View {
  /// on the TabTrack: its tabs' width measured while nothing is held, and the hold let go
  package func holdingTabs(_ hold: Binding<TabHold>, count: Int) -> some View {
    onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
      if hold.wrappedValue.width == nil, count > 0 { hold.wrappedValue.seen = max(TabTrack.narrowest, w / CGFloat(count)) }
    }
    .onHover { inside in if !inside, hold.wrappedValue.width != nil { withAnimation(.smooth(duration: 0.25)) { hold.wrappedValue.width = nil } } }
    .onChange(of: count) { old, new in if new > old { hold.wrappedValue.width = nil } }
  }
}

/* ---------- a tab dragged by the strip itself, made to look and move as macOS 27's reorderable containers do (recorded
   frame by frame at 60 fps) without their wait: dropped inside, those hold the tab where it was let go 0.31 s and then
   cut it into place. The dragged tab is one floating copy from the press to the release, as AppKit's drag image is: a
   copy handed between the window and a panel showed a frame of none, or of two ---------- */

/// a drag a scrolling strip (TabScroll) scrolls under at its edges
package protocol TabScrolling: AnyObject {
  var pointer: CGPoint? { get }
  var out: Bool { get }
  func scroll(by: CGFloat)
}

package final class TabDrag<ID: Hashable>: ObservableObject, TabScrolling {
  @Published package private(set) var id: ID?
  @Published private(set) var slot = 0
  /// pulled up or down out of the strip: the others close up and a faded card shows in the tab's slot
  @Published package private(set) var out = false
  @Published private(set) var card = false
  /// the tab taken from its slot, a frame after its copy is up over it
  @Published private(set) var gap = false
  private var from = 0, count = 0, pitch: CGFloat = 1, height: CGFloat = 0, grab = CGPoint.zero, home = NSPoint.zero
  /// the pointer in the global space, and how far a scrolling strip has moved under it since the press
  package var pointer: CGPoint?
  private var shift: CGFloat = 0, last = CGSize.zero
  /// the others' slide, measured within a frame of the reorderable containers'
  static var spring: Animation { .smooth(duration: 0.5) }
  /// the copy's opacity, measured from the containers' drag image: a title of 235 over a ground of 111 drawn at 224
  static var lifted: Double { 0.91 }
  package var dragging: Bool { id != nil }

  /// `on`, `over`: the tab's look at the press, which its copy keeps
  func begin(_ id: ID, at i: Int, of n: Int, frame: CGRect, start: CGPoint, moved t: CGSize, title: String, on: Bool, over: Bool) {
    self.id = id; from = i; slot = i; count = n; pitch = max(frame.width, 1); height = frame.height
    shift = 0; last = t
    grab = CGPoint(x: start.x - frame.minX, y: start.y - frame.minY)
    let m = NSEvent.mouseLocation
    home = NSPoint(x: m.x - t.width - grab.x, y: m.y + t.height - (height - grab.y))
    out = false; card = false
    TabFloat.shared.prepare(title, on: on, over: over, size: CGSize(width: pitch, height: height), grab: grab)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
      guard self.id == id else { return }
      var cut = Transaction(); cut.disablesAnimations = true
      withTransaction(cut) { self.gap = true }
    }
  }
  package func scroll(by d: CGFloat) { shift += d; moved(last) }
  func moved(_ t: CGSize) {
    last = t
    TabFloat.shared.follow()
    let y = grab.y + t.height, nowOut = y < -10 || y > height + 10
    if nowOut != out {
      var cut = Transaction(); cut.disablesAnimations = true
      withTransaction(cut) { out = nowOut }
      if nowOut {
        withAnimation(Self.spring) { slot = from }
        withAnimation(.easeOut(duration: 0.3)) { card = true }
      } else {
        withAnimation(.easeOut(duration: 0.15)) { card = false }
      }
    }
    if out { return }
    let nearest = max(0, min(count - 1, from + Int(((t.width + shift) / pitch).rounded())))
    if nearest != slot { withAnimation(Self.spring) { slot = nearest } }
  }
  /// the others one place aside for the dragged tab; the dragged one stays in its slot, a gap or a card
  func offset(_ tab: ID, at i: Int) -> CGSize {
    guard id != nil, tab != id else { return .zero }
    if from < slot, i > from, i <= slot { return CGSize(width: -pitch, height: 0) }
    if slot < from, i >= slot, i < from { return CGSize(width: pitch, height: 0) }
    return .zero
  }
  func opacity(_ tab: ID) -> Double {
    guard tab == id, gap else { return 1 }
    return card ? 0.53 : 0
  }
  /// let go: inside the strip the copy glides into the tab's new place on the others' spring; outside it, home in 0.22
  /// s and faded away on the slot over 0.25 s, as AppKit returns a drag image nothing took; then the tab back in its
  /// slot
  package func settle(_ ids: [ID], move: @escaping ([ID], ID?) -> Void) {
    let to = NSPoint(x: home.x + CGFloat(out ? 0 : slot - from) * pitch - shift, y: home.y)
    let finish = { [weak self] in
      guard let self else { return }
      var cut = Transaction(); cut.disablesAnimations = true
      withTransaction(cut) {
        if !self.out, let id = self.id, let i = ids.firstIndex(of: id), self.slot != i {
          let rest = ids.filter { $0 != id }
          move([id], self.slot < rest.count ? rest[self.slot] : nil)
        }
        self.reset()
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { TabFloat.shared.close() }
    }
    if out { TabFloat.shared.flyAndFade(to: to, then: finish) } else { TabFloat.shared.glide(to: to, then: finish) }
  }
  /// let go away from the strip where something takes the tab (another window, or a window of its own): no way home
  func dropped() {
    var cut = Transaction(); cut.disablesAnimations = true
    withTransaction(cut) { reset() }
    TabFloat.shared.close()
  }
  private func reset() { id = nil; out = false; card = false; gap = false; pointer = nil }
  package init() {}
}

private struct TabDragging<ID: Hashable>: ViewModifier {
  let id: ID, index: Int, count: Int, title: String, on: Bool, over: Bool, leaves: Bool
  @ObservedObject var drag: TabDrag<ID>
  /// let go: nil inside the strip, else the point on the screen (tabs that leave alone; the others go home)
  let ended: (ID, NSPoint?) -> Void
  @State private var frame = CGRect.zero
  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if drag.id != id { frame = $0 } }
      .offset(drag.offset(id, at: index))
      .opacity(drag.opacity(id))
      .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
        .onChanged { v in
          if drag.id == nil { drag.begin(id, at: index, of: count, frame: frame, start: v.startLocation, moved: v.translation, title: title, on: on, over: over) }
          guard drag.id == id else { return }
          drag.pointer = v.location
          drag.moved(v.translation)
        }
        .onEnded { _ in
          guard drag.id == id else { return }
          ended(id, drag.out && leaves ? NSEvent.mouseLocation : nil)
        })
      .allowsWindowActivationEvents()   // a tab in a window behind is dragged, as Safari's, not the window under it
      .titleBarContent()
  }
}
extension View {
  /// a tab of a strip dragged by the strip (TabDrag); `on` and `over` its look now, which its copy keeps; `leaves`,
  /// tabs that are files: let go away from the strip, `ended` is given the point on the screen; the strip clears and
  /// holds its hover while `drag.dragging`
  package func tabDragged<ID: Hashable>(_ id: ID, at index: Int, of count: Int, title: String, on: Bool, over: Bool, leaves: Bool = false,
                                drag: TabDrag<ID>, ended: @escaping (ID, NSPoint?) -> Void) -> some View {
    modifier(TabDragging(id: id, index: index, count: count, title: title, on: on, over: over, leaves: leaves, drag: drag, ended: ended))
  }
  /// where tabs pulled out of another window's strip can land: a strip, or a window's title while it has one tab;
  /// `take` is given them and their place, nil the end
  package func tabsTarget(count: Int, take: @escaping ([AnyHashable], Int?) -> Void) -> some View {
    background(TabTarget(count: count, take: take))
  }
}

/* the dragged tab's one copy, a panel of its own above the window so it can go beyond it, the grab point under the pointer */
package final class TabFloat {
  static let shared = TabFloat()
  private var panel: NSPanel?
  private var grab = CGPoint.zero, size = CGSize.zero
  func prepare(_ title: String, on: Bool, over: Bool, size: CGSize, grab: CGPoint) {
    close()
    self.grab = grab; self.size = size
    let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.level = .floating; p.ignoresMouseEvents = true
    p.alphaValue = TabDrag<Int>.lifted
    p.contentView = NSHostingView(rootView: TabChip(title: title, on: on, over: over, ruled: false, height: size.height, close: {})
      .frame(width: size.width, height: size.height))
    panel = p
    follow()
    p.orderFront(nil)
  }
  func follow() {
    guard let p = panel else { return }
    let m = NSEvent.mouseLocation
    p.setFrameOrigin(NSPoint(x: m.x - grab.x, y: m.y - (size.height - grab.y)))
  }
  /// moved frame by frame (a window's animator does not move it); `curve` takes the time gone to the share of the way
  private func move(to origin: NSPoint, seconds: Double, curve: @escaping (Double) -> Double, then done: @escaping () -> Void) {
    guard let p = panel else { done(); return }
    let from = p.frame.origin, start = Date()
    RunLoop.main.add(Timer(timeInterval: 1.0 / 120, repeats: true) { t in
      let s = Date().timeIntervalSince(start), e = curve(s)
      p.setFrameOrigin(NSPoint(x: from.x + (origin.x - from.x) * e, y: from.y + (origin.y - from.y) * e))
      if s >= seconds { t.invalidate(); p.setFrameOrigin(origin); done() }
    }, forMode: .common)   /* AppKit may still be tracking the mouse in its own mode when the tab is let go */
  }
  /// AppKit's drag image going home, measured: 0.22 s easing out, then faded away on the slot over 0.25 s
  func flyAndFade(to origin: NSPoint, then done: @escaping () -> Void) {
    move(to: origin, seconds: 0.22, curve: { s in let f = min(1, s / 0.22); return 1 - (1 - f) * (1 - f) }) { [weak self] in
      guard let p = self?.panel else { done(); return }
      let fade = Date()
      RunLoop.main.add(Timer(timeInterval: 1.0 / 120, repeats: true) { t in
        let g = min(1, Date().timeIntervalSince(fade) / 0.25)
        p.alphaValue = TabDrag<Int>.lifted * (1 - g)
        if g >= 1 { t.invalidate(); done() }
      }, forMode: .common)
    }
  }
  /// into the new place on the others' spring: no bounce, response 0.5 s, as SwiftUI's.smooth(duration: 0.5)
  func glide(to origin: NSPoint, then done: @escaping () -> Void) {
    let w = 2 * Double.pi / 0.5
    move(to: origin, seconds: 0.55, curve: { s in 1 - (1 + w * s) * exp(-w * s) }, then: done)
  }
  func close() { panel?.orderOut(nil); panel = nil }
}

package final class TabTargetView: NSView {
  package static let all = NSHashTable<TabTargetView>.weakObjects()
  package var count = 0
  var take: ([AnyHashable], Int?) -> Void = { _, _ in }
  package override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { Self.all.add(self) } else { Self.all.remove(self) } }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }
  package var screenFrame: NSRect? { window.map { $0.convertToScreen(convert(bounds, to: nil)) } }
  /// the place a point on the screen falls at among its tabs
  func place(_ p: NSPoint) -> Int? {
    guard let f = screenFrame, count > 0, f.width > 0 else { return nil }
    let i = Int(((p.x - f.minX) / f.width * CGFloat(count)).rounded())
    return i < count ? max(0, i) : nil
  }
  /// the target under a point on the screen, in the frontmost window there; a strip's height grown so a near miss lands
  static func at(_ p: NSPoint) -> TabTargetView? {
    let order = NSApp.orderedWindows
    return all.allObjects
      .filter { v in v.window?.isVisible == true && v.screenFrame.map { $0.insetBy(dx: 0, dy: -12).contains(p) } == true }
      .min { a, b in (order.firstIndex { $0 === a.window } ?? .max) < (order.firstIndex { $0 === b.window } ?? .max) }
  }
}
private struct TabTarget: NSViewRepresentable {
  let count: Int
  let take: ([AnyHashable], Int?) -> Void
  func makeNSView(context: Context) -> TabTargetView { TabTargetView() }
  func updateNSView(_ v: TabTargetView, context: Context) { v.count = count; v.take = take }
}

extension Array {
  package func moving<ID: Hashable>(_ ids: [ID], before: ID?, id: (Element) -> ID) -> [Element] {
    let set = Set(ids)
    if let before, set.contains(before) { return self }
    var rest = filter { !set.contains(id($0)) }
    let moved = filter { set.contains(id($0)) }
    let at = before.flatMap { b in rest.firstIndex { id($0) == b } } ?? rest.endIndex
    rest.insert(contentsOf: moved, at: at)
    return rest
  }
}

/* the room shared alike and every tab narrowed alike down to `narrowest`, as Chrome's and Firefox's tab strips do */
package struct TabTrack: Layout {
  static let narrowest: CGFloat = Frame.tabLeast
  var height: CGFloat = Frame.button
  var widest: CGFloat = Frame.tabMost
  /// while set, every tab this wide (TabHold)
  var held: CGFloat? = nil
  private func width(_ n: Int, _ room: CGFloat?) -> CGFloat {
    guard n > 0 else { return 0 }
    if let held { return held }
    guard let room, room.isFinite else { return widest }
    return max(Self.narrowest, min(widest, room / CGFloat(n)))
  }
  package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    CGSize(width: width(subviews.count, proposal.width) * CGFloat(subviews.count), height: height)
  }
  package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let w = width(subviews.count, bounds.width)
    for (i, s) in subviews.enumerated() {
      s.place(at: CGPoint(x: bounds.minX + w * CGFloat(i), y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: w, height: height))
    }
  }
  package init(height: CGFloat = Frame.button, widest: CGFloat = Frame.tabMost, held: CGFloat? = nil) {
    self.height = height
    self.widest = widest
    self.held = held
  }
}

/// TabTrack in `room`, scrolling once its tabs are at `narrowest`, as Bonsplit's tab bar (MIT): an edge with more
/// beyond it faded, with an arrow that scrolls a strip's width, the tab shown scrolled clear of the fades
package struct TabScroll<Content: View>: View {
  let count: Int, room: CGFloat, shown: Int?
  var height: CGFloat = Frame.button, widest: CGFloat = Frame.tabMost, held: CGFloat? = nil
  var drag: (any TabScrolling)? = nil
  var dragging = false
  @ViewBuilder let content: Content
  static var fade: CGFloat { 48 }
  @State private var position = ScrollPosition()
  @State private var x: CGFloat = 0
  @State private var over = false
  @State private var wheel: Any?
  /* the monitor's closure keeps the view as it was made: what it reads must be state */
  @State private var end: CGFloat = 0
  @State private var place = CGRect.zero
  @State private var edgeTimer: Timer?
  private var each: CGFloat { held ?? TabTrack.narrowest }
  private var total: CGFloat { each * CGFloat(count) }
  var scrolls: Bool { room > 0 && CGFloat(count) * TabTrack.narrowest > room }

  package var body: some View {
    if !scrolls {
      TabTrack(height: height, widest: widest, held: held) { content }
    } else {
      ScrollView(.horizontal) {
        TabTrack(height: height, widest: TabTrack.narrowest, held: held) { content }
          .padding(.vertical, 2)   /* the chosen tab's shadow, cut by the mask's edge otherwise */
      }
      .scrollIndicators(.never)
      .scrollClipDisabled()
      .scrollPosition($position)
      .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, v in x = v }
      .frame(width: room, height: height + 4)
      .mask { edges }
      .overlay { arrows }
      .padding(.vertical, -2)
      .onChange(of: shown, initial: true) { reveal() }
      .onChange(of: count) { reveal() }
      .onChange(of: room) { reveal() }
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
      .onChange(of: dragging) { _, on in on ? startEdge() : stopEdge() }
      .onHover { over = $0 }
      .onChange(of: total - room, initial: true) { _, v in end = max(0, v) }
      .onAppear { listen() }
      .onDisappear { if let w = wheel { NSEvent.removeMonitor(w); wheel = nil }; stopEdge() }
    }
  }

  /* a mouse's wheel turned over the tabs scrolls them, as Firefox's and VS Code's strips: a horizontal scroll view
     takes only sideways deltas, which a wheel gives with Shift alone. A trackpad's and a Magic Mouse's (precise) are
     left to it */
  private func listen() {
    guard wheel == nil else { return }
    wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
      guard over, !e.hasPreciseScrollingDeltas, e.scrollingDeltaX == 0, e.scrollingDeltaY != 0 else { return e }
      let to = max(0, min(end, x - e.scrollingDeltaY * TabTrack.narrowest / 2))
      withAnimation(.smooth(duration: 0.15)) { position.scrollTo(x: to) }
      return nil
    }
  }

  private var edges: some View {
    let left = x > 0.5, right = x < total - room - 0.5
    return HStack(spacing: 0) {
      LinearGradient(stops: ramp(left), startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
      Color.black
      LinearGradient(stops: ramp(right).reversed().map { .init(color: $0.color, location: 1 - $0.location) }, startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
    }
    .animation(.easeOut(duration: 0.15), value: left).animation(.easeOut(duration: 0.15), value: right)
  }

  /* a tab dragged into a fade, or past it, scrolls the strip, faster the further in, as Chrome's and Firefox's strips */
  private func startEdge() {
    stopEdge()
    let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { edge() } }
    RunLoop.main.add(t, forMode: .common)
    edgeTimer = t
  }
  private func stopEdge() { edgeTimer?.invalidate(); edgeTimer = nil }
  private func edge() {
    guard let d = drag, let p = d.pointer, !d.out, place.width > 0 else { return }
    let zone = Self.fade
    var depth: CGFloat = 0
    if p.x < place.minX + zone { depth = -(place.minX + zone - p.x) / zone }
    else if p.x > place.maxX - zone { depth = (p.x - place.maxX + zone) / zone }
    let to = max(0, min(end, x + max(-3, min(3, depth)) * 6))
    guard abs(to - x) > 0.01 else { return }
    let by = to - x
    var cut = Transaction(); cut.disablesAnimations = true
    withTransaction(cut) { position.scrollTo(x: to) }
    x = to
    d.scroll(by: by)
  }

  /* from the edge inward: clear for the outer third, then up to full */
  private func ramp(_ on: Bool) -> [Gradient.Stop] {
    on ? [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0), location: 0.33), .init(color: .black, location: 1)]
       : [.init(color: .black, location: 0), .init(color: .black, location: 1)]
  }

  private var arrows: some View {
    HStack(spacing: 0) {
      arrow("chevron.left", on: x > 0.5, name: "Scroll Tabs Left") { page(-1) }
      Spacer(minLength: 0)
      arrow("chevron.right", on: x < total - room - 0.5, name: "Scroll Tabs Right") { page(1) }
    }
  }
  private func arrow(_ symbol: String, on: Bool, name: LocalizedStringKey, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
      Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        .frame(width: 22, height: height).contentShape(Rectangle())
    }
    .buttonStyle(.plain).accessibilityLabel(Text(name))
    .opacity(on ? 1 : 0).allowsHitTesting(on).accessibilityHidden(!on)
    .animation(.easeOut(duration: 0.15), value: on)
  }
  private func page(_ d: CGFloat) {
    let to = max(0, min(total - room, x + d * (room - 2 * Self.fade)))
    withAnimation(.smooth(duration: 0.3)) { position.scrollTo(x: to) }
  }

  private func reveal() {
    guard let i = shown, i < count else { return }
    let a = CGFloat(i) * each, b = a + each
    var to = x
    if a < x + Self.fade { to = a - Self.fade } else if b > x + room - Self.fade { to = b - room + Self.fade }
    to = max(0, min(total - room, to))
    guard abs(to - x) > 0.5 else { return }
    withAnimation(.smooth(duration: 0.25)) { position.scrollTo(x: to) }
  }
  package init(count: Int, room: CGFloat, shown: Int?, height: CGFloat = Frame.button, widest: CGFloat = Frame.tabMost, held: CGFloat? = nil, drag: (any TabScrolling)? = nil, dragging: Bool = false, @ViewBuilder content: () -> Content) {
    self.count = count
    self.room = room
    self.shown = shown
    self.height = height
    self.widest = widest
    self.held = held
    self.drag = drag
    self.dragging = dragging
    self.content = content()
  }
}

/// A window's tabs that are files, in its header in the title's place: Notes' track, the one shown raised, on the app's
/// glass as the header's buttons are; dragged into another order, out into a window of their own, or onto another
/// window's tabs (TabDrag, tabsTarget).
package struct FileTabs<ID: Hashable>: View {
  let ids: [ID]
  let shown: ID?
  var height: CGFloat = 32
  let title: (ID) -> String
  let help: (ID) -> String
  let show: (ID) -> Void
  let close: (ID) -> Void
  let order: ([ID]) -> Void
  let tearOff: ([ID], NSPoint) -> Void
  let take: ([ID], ID?) -> Void
  @State private var hovered: ID?
  @StateObject private var drag = TabDrag<ID>()

  package var body: some View {
    TabTrack(height: height) {
      ForEach(ids, id: \.self) { u in tab(u) }
    }
    .tabsTarget(count: ids.count) { got, place in
      let moved = got.compactMap { $0 as? ID }, before = place.map { ids[$0] }
      if moved.allSatisfy(ids.contains) { withAnimation(.smooth(duration: 0.25)) { order(ids.moving(moved, before: before, id: { $0 })) } }
      else { take(moved, before) }
    }
    .onChange(of: drag.dragging) { _, on in if on { hovered = nil } }
    .padding(Frame.stripRim)
    .tabTrackGround()
  }

  private func quiet(_ u: ID?) -> Bool { u != shown && u != hovered }

  private func tab(_ u: ID) -> some View {
    let on = u == shown
    let i = ids.firstIndex(of: u) ?? 0
    let ruled = i > 0 && quiet(u) && quiet(ids[i - 1])
    return TabChip(title: title(u), on: on, over: u == hovered && !on, ruled: ruled, height: height, close: { close(u) })
      .onTapGesture { withAnimation(TabChip.choose) { show(u) } }
      .tabDragged(u, at: i, of: ids.count, title: title(u), on: on, over: u == hovered && !on, leaves: true, drag: drag) { u, at in
        guard let at else { drag.settle(ids) { order(ids.moving($0, before: $1, id: { $0 })) }; return }
        drag.dropped()
        if let t = TabTargetView.at(at) { t.take([AnyHashable(u)], t.place(at)) } else { tearOff([u], at) }
      }
      .onHover { hover(u, $0) }
      .help(help(u))
      .tabMenu(at: i, of: ids.count, shown: shown.flatMap { ids.firstIndex(of: $0) }, show: { show(u) }) { [ids] j in close(ids[j]) }
      .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
      .accessibilityAction { show(u) }
      .accessibilityAction(named: "Close Tab") { close(u) }
  }

  private func hover(_ u: ID, _ inside: Bool) {
    guard !(inside && drag.dragging) else { return }
    withAnimation(.easeOut(duration: 0.1)) {
      if inside { hovered = u } else if hovered == u { hovered = nil }
    }
  }
  package init(ids: [ID], shown: ID?, height: CGFloat = 32, title: @escaping (ID) -> String, help: @escaping (ID) -> String, show: @escaping (ID) -> Void, close: @escaping (ID) -> Void, order: @escaping ([ID]) -> Void, tearOff: @escaping ([ID], NSPoint) -> Void, take: @escaping ([ID], ID?) -> Void) {
    self.ids = ids
    self.shown = shown
    self.height = height
    self.title = title
    self.help = help
    self.show = show
    self.close = close
    self.order = order
    self.tearOff = tearOff
    self.take = take
  }
}

extension View {
  /// A tab's own ground: raised while it is shown, the pointer's fill while it is under it
  package func tabGround(on: Bool, over: Bool, tint: TagTint? = nil) -> some View { modifier(TabGround(on: on, over: over, tint: tint)) }
  /// The capsule behind a window's tabs, every strip's: the app's glass
  package func tabTrackGround() -> some View { modifier(TabTrackGround()) }
}
private struct TabTrackGround: ViewModifier {
  func body(content: Content) -> some View {
    content.background { Capsule().fill(.clear).appGlass(in: Capsule()) }
  }
}
private struct TabGround: ViewModifier {
  static let vivid = 0.3   /* the tag's mark over the shown tab's shade */
  let on: Bool, over: Bool
  var tint: TagTint? = nil
  @Environment(\.colorScheme) private var scheme
  func body(content: Content) -> some View {
    content.background {
      if let tint, on {
        Capsule().fill(tint.chosen).overlay(Capsule().fill(tint.mark.opacity(Self.vivid)))
          .shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
          .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
      } else if let tint, over {
        Capsule().fill(tint.plain.opacity(0.5))
      } else if on {
        /* the card's own ground, edge and top light, on a blur so what it covers never reads through */
        let day = scheme == .light
        Capsule().fill(.ultraThinMaterial)
          .overlay(Capsule().fill(day ? Color.white.opacity(Card.amount.normal) : Color(white: Card.nightGround).opacity(Card.amount.normal)))
          .shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
          .overlay(Capsule().strokeBorder(Color.white.opacity(day ? Card.edge.day : Card.edge.night), lineWidth: Card.edge.width))
          .overlay(LinearGradient(colors: [.white.opacity(day ? Card.topLight.day : Card.topLight.night), .clear], startPoint: .top, endPoint: .center)
            .mask(Capsule().strokeBorder(lineWidth: 1)))
      } else if over {
        Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06))
      }
    }
  }
}
