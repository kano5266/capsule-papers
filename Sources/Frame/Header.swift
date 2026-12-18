import CoreImage
import SwiftUI

/* ---------- a header's row ---------- An HStack keeps its spacing around an item that draws nothing, as a group whose
   buttons are all hidden, so the items beside it do not close up. HeaderRow shares its width out as an HStack does (the
   higher layout priority first, then the less flexible, each offered an even part of what is left, a Spacer's place
   last) but leaves out, with its spacing, an item that has no width at any size. With `end` it is a header's whole
   line, filling its width: the items marked headerEnd() at the line's end, at least `end` after the others where an
   HStack's Spacer(minLength:) stood; with none of those shown, the others reach the line's end. */
package struct HeaderRow: Layout {
  package var spacing: CGFloat
  package var end: CGFloat? = nil

  package struct AtEnd: LayoutValueKey { package static let defaultValue = false }

  /* each place in the row in order, the others first and the end's after them; nil the room before the end's */
  private struct Places { var order: [Int?] = []; var shown: [Bool] = []; var widths: [CGFloat] = [] }

  private func places(_ proposal: ProposedViewSize, _ subviews: Subviews) -> Places {
    let h = proposal.height
    func widest(_ i: Int) -> CGFloat { subviews[i].sizeThatFits(.init(width: .infinity, height: h)).width }
    let atEnd = { (i: Int) in end != nil && subviews[i][AtEnd.self] }
    let rest = subviews.indices.filter { !atEnd($0) }, ends = subviews.indices.filter(atEnd)
    let endShown = ends.contains { widest($0) > 0 }
    var p = Places()
    p.order = rest.map(Optional.some) + (endShown ? [nil] : []) + ends.map(Optional.some)
    p.shown = p.order.map { $0.map { widest($0) > 0 } ?? true }
    p.widths = Array(repeating: 0, count: p.order.count)
    let shown = p.order.indices.filter { p.shown[$0] }
    func size(_ k: Int, _ w: CGFloat?) -> CGFloat {
      p.order[k].map { subviews[$0].sizeThatFits(.init(width: w, height: h)).width } ?? max(end ?? 0, w ?? 0)
    }
    guard let width = proposal.width, width.isFinite else {
      for k in shown { p.widths[k] = size(k, proposal.width) }
      return p
    }
    let least = shown.map { size($0, 0) }, most = shown.map { size($0, .infinity) }
    /* the room before the end's last, as an HStack offers a Spacer only what the rest leave */
    let priority = shown.map { k in p.order[k].map { subviews[$0].priority } ?? -.infinity }
    var left = width - spacing * CGFloat(max(0, shown.count - 1))
    for level in Set(priority).sorted(by: >) {
      let group = shown.indices.filter { priority[$0] == level }.sorted { most[$0] - least[$0] < most[$1] - least[$1] }
      var room = left - shown.indices.filter { priority[$0] < level }.reduce(0) { $0 + least[$1] }
      for (n, j) in group.enumerated() {
        let w = size(shown[j], max(0, room / CGFloat(group.count - n)))
        p.widths[shown[j]] = w
        room -= w; left -= w
      }
    }
    return p
  }

  package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let p = places(proposal, subviews)
    let shown = p.order.indices.filter { p.shown[$0] }
    let used = shown.reduce(0) { $0 + p.widths[$1] } + spacing * CGFloat(max(0, shown.count - 1))
    let tallest = shown.compactMap { k in p.order[k].map { subviews[$0].sizeThatFits(.init(width: p.widths[k], height: proposal.height)).height } }.max() ?? 0
    let fills = end != nil && proposal.width.map { $0.isFinite } == true
    return CGSize(width: fills ? proposal.width! : used, height: tallest)
  }

  package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let p = places(ProposedViewSize(width: bounds.width, height: proposal.height), subviews)
    var x = bounds.minX
    for (k, i) in p.order.enumerated() {
      /* an item left out stays where it would come, so that when it comes it grows from there */
      if let i { subviews[i].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .init(width: p.widths[k], height: proposal.height)) }
      if p.shown[k] { x += p.widths[k] + spacing }
    }
  }
  package init(spacing: CGFloat, end: CGFloat? = nil) { self.spacing = spacing; self.end = end }
}
extension View {
  /// in a HeaderRow with an `end`, at the line's end
  package func headerEnd() -> some View { layoutValue(key: HeaderRow.AtEnd.self, value: true) }
}

/* a header line's ends, as the Gallery's "The header's row" has them: a title first 18 in, where the corner's curve
   ends; a button first 8 in; the last button 8 from the card's edge */
package enum HeaderStart { case title, button }
extension View {
  /// A card's header line, Frame.header tall, its ends where a title or a button first comes.
  package func headerLine(_ start: HeaderStart) -> some View {
    padding(.leading, start == .title ? Frame.titleInset : Frame.buttonInset).padding(.trailing, Frame.buttonInset).cardHeader()
  }
}

/* ---------- a card's header ---------- Every card's header line: Frame.header tall with TitleBand behind it. The
   window server counts a view SwiftUI hit-tests (a text among them) as content and moves the window only from the rest,
   so a plain title or date is marked headerTitle() and takes no press; a control keeps its press. */
extension View {
  package func cardHeader(height: CGFloat = Frame.header) -> some View { frame(height: height).background(TitleBand()) }
  package func headerTitle() -> some View { modifier(HeaderTitle()) }
}
package struct HeaderTitle: ViewModifier {
  @State private var id = UUID()
  package func body(content: Content) -> some View {
    if HeaderTitle.recording {
      content.allowsHitTesting(false)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { HeaderTitle.frames[id] = $0 }
        .onDisappear { HeaderTitle.frames[id] = nil }
    } else {
      content.allowsHitTesting(false)
    }
  }
  /// each title's frame from its window's top left, kept only for a trial (HeaderDrag)
  @MainActor package static var frames: [UUID: CGRect] = [:]
  package static let recording = ProcessInfo.processInfo.environment["CAPSULE_HEADERS"] == "1"
}

/* not SwiftUI's WindowDragGesture: SwiftUI counts its own gesture views as content in the title bar's drag region, and
   macOS 27.2 refuses most moves an app asks for (FB25207761, FB25841043). The window server moves the window; a
   double-click there reaches the band, and the window server does nothing with it */
package struct TitleBand: NSViewRepresentable {
  package func makeNSView(context: Context) -> Band { Band() }
  package func updateNSView(_ v: Band, context: Context) {}
  package final class Band: NSView {
    package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    package override func mouseDown(with e: NSEvent) {
      if e.clickCount == 2 { TitleBar.doubleClick(window) } else { super.mouseDown(with: e) }
    }
  }
  package init() {}
}

/* a control lying over the title bar's height, content to the window server: AppKit builds the title bar's drag region
   from the controls under it, and SwiftUI 27 reports its own, SwiftUI 26 none. An empty NSControl behind it, which
   draws nothing and passes every hit on, is one on every macOS */
package struct TitleBarContent: NSViewRepresentable {
  package func makeNSView(context: Context) -> Mark { Mark() }
  package func updateNSView(_ v: Mark, context: Context) {}
  package final class Mark: NSControl {
    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
}
extension View {
  /// A control in a header: the window does not move from a press on it.
  package func titleBarContent() -> some View { background(TitleBarContent()) }
}

/* ---------- a header's title going away as the page scrolls down, and back ---------- Only a scroll by hand counts (a
   trackpad's, a mouse's, the keys'), not a jump. */
package struct TitleLift {
  private var way: CGFloat = 0, run: CGFloat = 0
  /// What the title should do after a scroll of `dy` (down positive), `down` from the top: away (true), back (false),
  /// or nothing (nil).
  package mutating func scrolled(_ dy: CGFloat, down: CGFloat, hand: Bool, header: CGFloat) -> Bool? {
    if down <= 0.5 { return false }
    guard hand, dy != 0 else { return nil }
    let k: CGFloat = dy > 0 ? 1 : -1
    if k != way { way = k; run = 0 }
    run += abs(dy)
    if k > 0, run >= 10, down > header { return true }
    if k < 0, run >= 40 { return false }
    return nil
  }
  package init() {}
}

/* ---------- what lies under a card's header blurred ---------- Not macOS's own scroll edge effect, which draws its
   blurs in one capture group the window's scroll views share: Papers' sampled another view's content. */
@MainActor package enum HeaderFrost {
  private static let bandID = NSUserInterfaceItemIdentifier("capsule.frost.band"), ruleID = NSUserInterfaceItemIdentifier("capsule.frost.rule")
  private final class Rule: NSView { override func draw(_ r: NSRect) { NSColor.separatorColor.setFill(); bounds.fill() } }
  /// The band and its line, made once for `sv`, laid over its content.
  package static func parts(_ sv: NSScrollView) -> (band: NSView, rule: NSView) {
    let b = sv.subviews.first { $0.identifier == bandID } ?? {
      let v = NSView(); v.identifier = bandID
      v.wantsLayer = true; v.layerUsesCoreImageFilters = true
      v.layer?.masksToBounds = true   /* the blur kept to the band, not spread onto what lies below it */
      v.alphaValue = 0
      sv.addSubview(v, positioned: .above, relativeTo: sv.contentView)
      return v
    }()
    let r = sv.subviews.first { $0.identifier == ruleID } ?? {
      let v = Rule(); v.identifier = ruleID; v.alphaValue = 0
      sv.addSubview(v, positioned: .above, relativeTo: b)
      return v
    }()
    return (b, r)
  }
  /// Where they lie: over the scroll view's top `height`; lifted, just above its top edge.
  package static func frames(_ sv: NSScrollView, height: CGFloat, lifted: Bool) -> (NSRect, NSRect) {
    let lift: CGFloat = lifted ? height + 1 : 0, w = sv.bounds.width
    let y = sv.isFlipped ? -lift : sv.bounds.height - height + lift
    return (NSRect(x: 0, y: y, width: w, height: height), NSRect(x: 0, y: sv.isFlipped ? y + height - 1 : y, width: w, height: 1))
  }
  /// Something lies under the header: the content scrolled past its top (a few points' slack: a view may rest a margin
  /// short of its inset).
  package static func covered(_ sv: NSScrollView, height: CGFloat) -> Bool { sv.contentView.bounds.minY > -height + 8 }
  /// Shown or not, placed; `slide` (seconds) moves a change of place; `keepPlace` leaves the place as it is (a slide
  /// under way).
  package static func show(_ sv: NSScrollView, height: CGFloat, on: Bool, lifted: Bool = false, slide: TimeInterval = 0, keepPlace: Bool = false) {
    let (b, r) = parts(sv)
    /* the scroll bar over the blur: AppKit adds its scrollers after the band at times */
    if let s = sv.verticalScroller, let i = sv.subviews.firstIndex(of: s), let j = sv.subviews.firstIndex(of: b), i < j {
      sv.addSubview(b, positioned: .below, relativeTo: s); sv.addSubview(r, positioned: .above, relativeTo: b)
    }
    guard height > 0 else { light(b, r, false); return }
    let (f, l) = frames(sv, height: height, lifted: lifted)
    if !keepPlace, b.frame != f {
      if slide > 0 {
        sv.clipsToBounds = true
        NSAnimationContext.runAnimationGroup { c in
          c.duration = slide; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
          b.animator().frame = f; r.animator().frame = l
        }
      } else { b.frame = f; r.frame = l }
    }
    light(b, r, on)
  }
  /* off, the band holds no blur: a layer's background filter still blurs what lies under it at alpha 0 and hidden
     (measured on macOS 27.2), and the band stays laid over the content */
  private static func light(_ b: NSView, _ r: NSView, _ on: Bool) {
    let a: CGFloat = on ? 1 : 0
    if b.alphaValue != a { b.alphaValue = a; r.alphaValue = a }
    let blurs = !(b.layer?.backgroundFilters ?? []).isEmpty
    if on != blurs { b.layer?.backgroundFilters = on ? [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 8])].compactMap { $0 } : [] }
  }
}
