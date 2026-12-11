import CoreImage
import SwiftUI

/* `faint` for what lies beside the text read: a sidebar, a list */
struct Card: ViewModifier {
  var faint = false
  @Environment(\.colorScheme) private var scheme
  /* the ground white by day and 0.11 white at night, at `amount`; the edge white; the light along the top white, fading
     to nothing halfway down; the shadow black (the Frame Gallery lists these) */
  static let amount = (normal: 0.80, faint: 0.30), nightGround = 0.11
  static let edge = (day: 0.7, night: 0.14, width: 0.75), topLight = (day: 0.9, night: 0.22)
  static let shadow = (day: 0.10, night: 0.30, radius: 16.0, y: 6.0)
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: Frame.radius, style: .continuous)
    let day = scheme == .light, amount = faint ? Self.amount.faint : Self.amount.normal
    let ground = day ? Color.white.opacity(amount) : Color(white: Self.nightGround).opacity(amount)
    let top = LinearGradient(colors: [.white.opacity(day ? Self.topLight.day : Self.topLight.night), .clear], startPoint: .top, endPoint: .center)
    return content
      .clipShape(shape)
      /* the shadow cast by the ground alone: cast by the whole card, the window server works its shape out from all the
         card holds on every frame it changes size */
      /* the ground and the edge take no press: SwiftUI counts a shape that takes presses as content in the title bar's
         drag region, and these lie over the whole card, so no header's empty part was the window server's to move */
      .background(shape.fill(ground).shadow(color: .black.opacity(day ? Self.shadow.day : Self.shadow.night), radius: Self.shadow.radius, y: Self.shadow.y).allowsHitTesting(false))
      .overlay(shape.strokeBorder(Color.white.opacity(day ? Self.edge.day : Self.edge.night), lineWidth: Self.edge.width).allowsHitTesting(false))
      /* masked, not stroked: SwiftUI draws a gradient stroke on the CPU at the card's whole size on every frame the
         card changes size (about 30 ms a frame on a 5K display); a filled gradient and a mask are the GPU's */
      .overlay(top.mask(shape.strokeBorder(lineWidth: 1)).allowsHitTesting(false))
  }
}

extension EnvironmentValues {
  @Entry var chrome = Chrome()
}

/* at the window's own level, the Mac's 36 with symbols of 15, as in Finder's toolbar */
struct Chrome: Equatable {
  var size: CGFloat = Frame.button
  var symbol: CGFloat? = nil   // nil, the button's own
  var weight: Font.Weight = .regular
  static let window = Chrome(size: 36, symbol: 15)
}

/* a plain button on glass of our drawing, not Apple's glass button, which takes no tint of an app's glass and cannot be
   joined to other glass and morph with it */
struct CardButton: View {
  var symbol: String? = nil
  var title: LocalizedStringResource? = nil
  var trailing: String? = nil   // a symbol after the title
  let help: LocalizedStringResource
  var name: LocalizedStringResource? = nil
  var tint: Color? = nil
  var small = false   // a close drawn small, as a field's own parts
  /// .small for a button set in a line of words: Frame.smallButton tall, not the chrome's size
  var size = Size.standard
  enum Size { case standard, small }
  var lit = false
  var mark = false   // a filled mark (a field's clear), which the hover's disc would ring: the mark darker instead
  @State private var over = false
  @Environment(\.cardGlass) private var glass
  @Environment(\.onGlass) private var chosen
  @Environment(\.chrome) private var chrome
  @Environment(\.appearsActive) private var active
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      /* white while lit, as the system's prominent glass draws it; in a window not in use the glass's tint drops */
      Group {
        if let tint { face.foregroundStyle(mark && over ? Color.primary.opacity(0.7) : tint) } else if lit && active { face.foregroundStyle(.white) } else { face }
      }
    }
    .glassButton(lit: lit, small: small, pad: false, fills: !mark).help(Text(help))
    .onHover { over = $0 }
    .animation(.easeInOut(duration: 0.2), value: lit)
  }
  @ViewBuilder private var face: some View {
    if let title {
      HStack(spacing: 4) {
        Text(title)
        if let trailing { Image(systemName: trailing).font(.system(size: 9, weight: .bold)) }
      }
      .padding(.horizontal, Frame.capsuleInset(height)).frame(height: height).contentShape(Capsule())
    } else { label.modifier(Round(size: height)) }
  }
  private var height: CGFloat { size == .small ? Frame.smallButton : chrome.size }
  /* the label the whole circle: a plain button answers on its label alone */
  private struct Round: ViewModifier {
    let size: CGFloat
    func body(content: Content) -> some View {
      content.contentTransition(.symbolEffect(.replace)).frame(width: size, height: size).contentShape(Circle())
    }
  }

  private struct SymbolSize: ViewModifier {
    let size: CGFloat?
    var weight: Font.Weight = .regular
    var small = false
    func body(content: Content) -> some View {
      if small { content.font(.system(size: 11, weight: .semibold)) } else if let size { content.font(.system(size: size, weight: weight)) } else { content }
    }
  }
  private var label: some View {
    Label(name.map { String(localized: $0) } ?? String(localized: help).replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression), systemImage: symbol ?? "circle")
      .labelStyle(.iconOnly).modifier(SymbolSize(size: chrome.symbol, weight: chrome.weight, small: small)).frame(width: height - 8, height: height - 8)
  }
}

/* CardButton's look on any button (a ShareLink, a menu). Apple's glass button ignores the tint of a glass it is given
   and cannot be joined to other glass and keep its clicks (GlassDrop). The glass is a capsule, a circle at 36 by 36: a
   circle's glass did not morph with a field's capsule. `pad` pads the label as Apple's glass button does, so a label
   sized for that button keeps its size */
extension View {
  func glassButton(round: Bool = true, lit: Bool = false, small: Bool = false, pad: Bool = true, glass: Glass? = nil, fills: Bool = true) -> some View {
    modifier(GlassButtonLook(round: round, lit: lit, small: small, pad: pad, glass: glass, fills: fills))
  }
}
struct GlassButtonLook: ViewModifier {
  let round: Bool, lit: Bool, small: Bool, pad: Bool
  let glass: Glass?
  var fills = true
  @Environment(\.cardGlass) private var appGlass
  @Environment(\.onGlass) private var chosen
  @Environment(\.appColour) private var colour
  @Environment(\.isEnabled) private var enabled
  @State private var over = false
  func body(content: Content) -> some View {
    let base = glass ?? appGlass ?? .regular
    content
      .buttonStyle(CardFill(over: over, diameter: small ? 22 : nil, fills: fills, pad: pad ? EdgeInsets(top: 4, leading: round ? 4 : 12, bottom: 4, trailing: round ? 4 : 12) : EdgeInsets()))
      .onHover { over = $0 }
      .glassEffect((lit ? chosen ?? .regular.tint(colour.tone) : base).interactive(), in: Capsule())
      .opacity(enabled ? 1 : 0.45)
  }
}

/* `pad`: room round the label, which then takes the click there too */
struct CardFill: ButtonStyle {
  let over: Bool
  var diameter: CGFloat? = nil
  var fills = true
  var inset: CGFloat = 2
  var lit: Color? = nil
  var pad = EdgeInsets()
  func makeBody(configuration c: Configuration) -> some View {
    let fill = lit.map { $0.opacity(c.isPressed ? 0.85 : 1) } ?? Color.primary.opacity(!fills ? 0 : c.isPressed ? 0.16 : over ? 0.09 : 0)
    Group { if pad == EdgeInsets() { c.label } else { c.label.padding(pad).contentShape(Capsule()) } }.background {
      if let diameter { Circle().fill(fill).frame(width: diameter, height: diameter) } else { Capsule().fill(fill).padding(inset) }
    }
  }
}

/* a part of a group's one glass (a step's arrows, a half of Before | Now); `hovers` false where the pointer itself does
   the work */
struct CardPart<Label: View>: View {
  var lit = false
  var litFill: Color = .accentColor
  var hovers = true
  let help: LocalizedStringResource
  let action: () -> Void
  @ViewBuilder let label: () -> Label
  @State private var over = false
  @Environment(\.appearsActive) private var active   /* faded in a window not in front, as the system's buttons */
  var body: some View {
    Button(action: action) { label().foregroundStyle(active ? (lit ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary)) : AnyShapeStyle(.tertiary)).contentShape(Capsule()) }
      .buttonStyle(CardFill(over: over && hovers, inset: 0, lit: lit && active ? litFill : nil)).onHover { over = $0 }.help(Text(help))
  }
}

/* ---------- a glass button that opens into a card of its own, in place ---------- The button and the card one
   glassEffectID in a GlassEffectContainer, opened and closed in withAnimation, as WWDC25's "Build a SwiftUI app with
   the new design" shows, and what the Mac needs beyond it: GlassDrop.set($open, on) open or close, the morph's own
   timing GlassDropContainer(open: open) { … } the container made afresh once each morph back has ended: a click landing
   on the glass while it morphs left a system glass stuck over the button, taking every click after
   card.glassDropCard(open) the card takes no click on its way out GlassDropBackdrop(open: $open) over the window's
   cards, under the controls: a click anywhere else closes the card and does nothing more, as outside a menu; Esc too A
   button joined to other glass by glassEffectUnion is a plain button on our glass, never the system's glass button,
   which took no click once the other glass was out. */
enum GlassDrop {
  static let morph = Animation.smooth(duration: 0.25)
  /// `settled` once the morph has ended: a field given the keys during it keeps its text 2.5 points too high until it
  /// is laid out again (keysOnceSettled)
  static func set(_ open: Binding<Bool>, _ on: Bool, pace: Double = 1, settled: (() -> Void)? = nil) {
    withAnimation(morph.speed(pace), completionCriteria: .removed) { open.wrappedValue = on } completion: { settled?() }
  }
}
extension EnvironmentValues {
  /// in a card a glass button grew into: whether the morph has ended; nil elsewhere
  @Entry var dropSettled: Bool? = nil
}
extension View {
  /// The field takes the keys as its card opens, once the card has stopped growing (GlassDrop.set's settled, handed
  /// down as \.dropSettled); elsewhere as it appears.
  func keysOnceSettled() -> some View { modifier(KeysOnceSettled()) }
}
struct KeysOnceSettled: ViewModifier {
  @FocusState private var focused: Bool
  @Environment(\.dropSettled) private var settled
  func body(content: Content) -> some View {
    content.focused($focused).onChange(of: settled, initial: true) { if settled != false { focused = true } }
  }
}
struct GlassDropContainer<Content: View>: View {
  let open: Bool
  var spacing: CGFloat = 12
  var settle: Double = 0.4   /* the morph back's end */
  @ViewBuilder let content: () -> Content
  @State private var epoch = 0
  var body: some View {
    GlassEffectContainer(spacing: spacing) { content() }
      .id(epoch)
      .onChange(of: open) { _, on in
        guard !on else { return }
        let e = epoch
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { if epoch == e && !open { epoch += 1 } }
      }
  }
}

/* ---------- a header's row ---------- An HStack keeps its spacing around an item that draws nothing, as a group whose
   buttons are all hidden, so the items beside it do not close up. HeaderRow shares its width out as an HStack does (the
   higher layout priority first, then the less flexible, each offered an even part of what is left, a Spacer's place
   last) but leaves out, with its spacing, an item that has no width at any size. With `end` it is a header's whole
   line, filling its width: the items marked headerEnd() at the line's end, at least `end` after the others where an
   HStack's Spacer(minLength:) stood; with none of those shown, the others reach the line's end. */
struct HeaderRow: Layout {
  var spacing: CGFloat
  var end: CGFloat? = nil

  struct AtEnd: LayoutValueKey { static let defaultValue = false }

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

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let p = places(proposal, subviews)
    let shown = p.order.indices.filter { p.shown[$0] }
    let used = shown.reduce(0) { $0 + p.widths[$1] } + spacing * CGFloat(max(0, shown.count - 1))
    let tallest = shown.compactMap { k in p.order[k].map { subviews[$0].sizeThatFits(.init(width: p.widths[k], height: proposal.height)).height } }.max() ?? 0
    let fills = end != nil && proposal.width.map { $0.isFinite } == true
    return CGSize(width: fills ? proposal.width! : used, height: tallest)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let p = places(ProposedViewSize(width: bounds.width, height: proposal.height), subviews)
    var x = bounds.minX
    for (k, i) in p.order.enumerated() {
      /* an item left out stays where it would come, so that when it comes it grows from there */
      if let i { subviews[i].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .init(width: p.widths[k], height: proposal.height)) }
      if p.shown[k] { x += p.widths[k] + spacing }
    }
  }
}
extension View {
  /// in a HeaderRow with an `end`, at the line's end
  func headerEnd() -> some View { layoutValue(key: HeaderRow.AtEnd.self, value: true) }
}

extension View {
  func glassDropCard(_ open: Bool) -> some View { allowsHitTesting(open) }
}
/* a glass button in a row that grows into a floating card over what lies below it, its room in the row kept; the card
   reaches from the button toward the side of the window with more room, its far edge on the button's, moved in as far
   as it must to stay 8 inside the window. `open` may be set from anywhere (a menu, a key) without an animation: the
   morph follows it here, and the card's field takes the keys once it has ended (keysOnceSettled). In a window with a
   drop layer (dropLayer()) the button and its card are drawn there, over every card, since a card clips what it holds;
   elsewhere in place */
struct HeaderDrop<Button: View, Card: View>: View {
  @Binding var open: Bool
  var kind: FloatingKind = .plain
  var pace = 1.0   /* the Frame Gallery's slowed motion */
  /// a click anywhere else in the window closes the card, as outside a menu, and Esc (in a window with a drop layer)
  var closesOutside = true
  @ViewBuilder let button: () -> Button
  @ViewBuilder let card: () -> Card
  @State private var shown = false
  @State private var settled = false
  @State private var cardWidth: CGFloat = 0
  @State private var id = UUID()
  @Namespace private var drop
  @Environment(\.dropLayer) private var layered
  var body: some View {
    Group {
      if layered {
        button().hidden().frame(width: Frame.button, height: Frame.button)
          .anchorPreference(key: DropLayerKey.self, value: .bounds) { a in
            [DropLayerItem(id: id, anchor: a) { r, size in
              let left = r.maxX > size.width - r.minX
              return AnyView(ZStack(alignment: .topLeading) {
                if shown && closesOutside { GlassDropBackdrop(open: $open).frame(width: size.width, height: size.height) }
                drawn(left: left, shift: shift(r, size, left: left)).offset(x: r.minX, y: r.minY)
              })
            }]
          }
      } else {
        drawn(left: false, shift: 0)
      }
    }
    .onChange(of: open, initial: true) { _, on in
      guard on != shown else { return }
      settled = false
      GlassDrop.set($shown, on, pace: pace, settled: { settled = shown })
    }
  }
  /* how far the card moves in to keep 8 inside the window */
  private func shift(_ r: CGRect, _ size: CGSize, left: Bool) -> CGFloat {
    if left {
      let left = r.maxX - cardWidth
      return left < Frame.inset ? Frame.inset - left : 0
    }
    let right = r.minX + cardWidth
    return right > size.width - Frame.inset ? size.width - Frame.inset - right : 0
  }
  private func drawn(left: Bool, shift: CGFloat) -> some View {
    let from: Alignment = left ? .topTrailing : .topLeading
    return GlassDropContainer(open: shown) {
      ZStack(alignment: from) {
        if shown {
          card().onCardGlass().floatingGlass(kind)
            .environment(\.dropSettled, settled)
            .glassEffectID("drop", in: drop)
            .glassDropCard(shown)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
            .offset(x: shift)
        } else {
          button().glassEffectID("drop", in: drop)
        }
      }
    }
    .frame(width: Frame.button, height: Frame.button, alignment: from)
  }
}
/* the window's layer over every card, where each HeaderDrop in it draws its button and card at its button's place */
struct DropLayerItem {
  let id: UUID
  let anchor: Anchor<CGRect>
  let draw: (CGRect, CGSize) -> AnyView
}
struct DropLayerKey: PreferenceKey {
  static let defaultValue: [DropLayerItem] = []
  static func reduce(value: inout [DropLayerItem], nextValue: () -> [DropLayerItem]) { value += nextValue() }
}
extension EnvironmentValues { @Entry var dropLayer = false }
extension View {
  /// At a window's root, inside what its cards read from the environment, which the layer's cards read too.
  func dropLayer() -> some View {
    environment(\.dropLayer, true)
      .overlayPreferenceValue(DropLayerKey.self, alignment: .topLeading) { items in
        GeometryReader { g in
          ZStack(alignment: .topLeading) {
            ForEach(items, id: \.id) { i in i.draw(g[i.anchor], g.size) }
          }
        }
      }
  }
}
struct GlassDropBackdrop: View {
  @Binding var open: Bool
  var body: some View {
    if open {
      Color.clear.contentShape(Rectangle()).onTapGesture { GlassDrop.set($open, false) }
        .background { Button("") { GlassDrop.set($open, false) }.keyboardShortcut(.cancelAction).hidden() }
    }
  }
}

/* ---------- a header's empty part is the window's title bar ---------- The window server moves the window, and answers
   a double-click as the system's setting says, from every part of the title bar's height that no view claims as
   content. The headers lie there over a full-size content view: a TitleBand under each header row, an AppKit view,
   leaves its empty part unclaimed, and TitleStrip makes the title bar as tall as the window's top strip. */
/* a window with no title bar of its own made as tall as a toolbar window's, so macOS puts its buttons' middles
   Frame.systemLights below its top, from where LowerButtons takes them onto the header line. SwiftUI's own toolbar, so
   the full-screen settings reach it. SwiftUI makes a toolbar only for an item, and an item shown is laid out in a
   viewer that takes the clicks over it: an invisible point one 36 wide after the window's buttons, a flexible space one
   across the whole title bar on macOS 26 (FB18201935). So one item, hidden. Its bar has no ground of its own in full
   screen, where a ground lies as a solid bar over the cards' headers */
struct FrameTitleBar: ViewModifier {
  func body(content: Content) -> some View {
    content.windowToolbarFullScreenVisibility(.onHover).toolbarBackgroundVisibility(.hidden, for: .windowToolbar).toolbar { ToolbarItem { Color.clear.frame(width: 0, height: 0) }.hidden() }
  }
}

/* ---------- a card's header ---------- Every card's header line: Frame.header tall with TitleBand behind it. The
   window server counts a view SwiftUI hit-tests (a text among them) as content and moves the window only from the rest,
   so a plain title or date is marked headerTitle() and takes no press; a control keeps its press. */
extension View {
  func cardHeader(height: CGFloat = Frame.header) -> some View { frame(height: height).background(TitleBand()) }
  func headerTitle() -> some View { modifier(HeaderTitle()) }
}
struct HeaderTitle: ViewModifier {
  @State private var id = UUID()
  func body(content: Content) -> some View {
    if HeaderTitle.recording {
      content.allowsHitTesting(false)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { HeaderTitle.frames[id] = $0 }
        .onDisappear { HeaderTitle.frames[id] = nil }
    } else {
      content.allowsHitTesting(false)
    }
  }
  /// each title's frame from its window's top left, kept only for a trial (HeaderDrag)
  @MainActor static var frames: [UUID: CGRect] = [:]
  static let recording = ProcessInfo.processInfo.environment["CAPSULE_HEADERS"] == "1"
}

/* not SwiftUI's WindowDragGesture: SwiftUI counts its own gesture views as content in the title bar's drag region, and
   macOS 27.2 refuses most moves an app asks for (FB25207761, FB25841043). The window server moves the window; a
   double-click there reaches the band, and the window server does nothing with it */
struct TitleBand: NSViewRepresentable {
  func makeNSView(context: Context) -> Band { Band() }
  func updateNSView(_ v: Band, context: Context) {}
  final class Band: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
      if e.clickCount == 2 { TitleBar.doubleClick(window) } else { super.mouseDown(with: e) }
    }
  }
}

@MainActor enum TitleBar {
  /* Desktop & Dock, "Double-click a window's title bar to": unset is Fill, macOS 15's default; Fill is the window's own
     `_zoomFill:` where it answers it, as Chromium asks for it, else Zoom */
  static func doubleClick(_ w: NSWindow?) {
    guard let w else { return }
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Fill" {
    case "Minimize": w.performMiniaturize(nil)
    case "None": break
    case "Maximize": w.performZoom(nil)
    default:
      let fill = NSSelectorFromString("_zoomFill:")
      if w.responds(to: fill) { w.perform(fill, with: nil) } else { w.performZoom(nil) }
    }
  }
}

/* the title bar made `height` tall, from the window's top: an empty accessory under the toolbar. Changed from inside
   SwiftUI's update the window grew by the accessory's height at each layout pass until the screen stopped it (macOS
   27.2, 14 passes); changed after the update, the window keeps its frame. */
struct TitleStrip: NSViewRepresentable {
  var height: CGFloat
  func makeNSView(context: Context) -> Holder { Holder() }
  func updateNSView(_ v: Holder, context: Context) { v.height = height }
  final class Holder: NSView {
    var height: CGFloat = 0 { didSet { if height != oldValue { placeLater() } } }
    private var accessory: NSTitlebarAccessoryViewController?
    private var placing = false
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); placeLater() }
    private func placeLater() {
      guard !placing else { return }
      placing = true
      DispatchQueue.main.async { [weak self] in self?.placing = false; self?.place() }
    }
    private func place() {
      guard let w = window else { return }
      let added = accessory?.view.frame.height ?? 0
      let bar = w.frame.height - w.contentLayoutRect.maxY - added
      let extra = w.styleMask.contains(.fullScreen) ? 0 : max(0, (height - bar).rounded())
      if extra == added { return }
      if extra == 0 {
        if let a = accessory, let i = w.titlebarAccessoryViewControllers.firstIndex(of: a) { w.removeTitlebarAccessoryViewController(at: i) }
        accessory = nil
      } else if let a = accessory {
        a.view.frame.size.height = extra
      } else {
        let a = NSTitlebarAccessoryViewController()
        a.layoutAttribute = .bottom
        a.view = Through(frame: NSRect(x: 0, y: 0, width: 1, height: extra))
        a.fullScreenMinHeight = 0
        accessory = a
        w.addTitlebarAccessoryViewController(a)
      }
    }
  }
  /* AppKit's accessory container keeps every click in its area, even one its subview refuses (macOS 27.2); handing the
     hit to the content's view makes the controls under the strip take their clicks. The window's move is the window
     server's, from the title-bar area, and is not changed by this. */
  final class Through: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
      guard let s = superview, let c = window?.contentView, let cs = c.superview else { return nil }
      return c.hitTest(cs.convert(s.convert(point, to: nil), from: nil))
    }
  }
}

/* ---------- a card floating over the content ---------- Any card that floats over a window's content in a Capsule app:
   Proof's citation card, Papers' tab peek, Papers' Welcome cards. Its content lies Frame.floatingInset in from the
   glass's edge, the content's own corners `inner`, the glass's less the inset, so the two are concentric. */
/// `chip`: the content a card of its own, a picture or a panel, inset Frame.floatingInset with corners `inner`;
/// `plain`: words and controls on the glass itself, inset Frame.floatingTextInset.
enum FloatingKind { case chip, plain }
extension View {
  /// The floating card's glass round this content, the content inset in it.
  func floatingGlass(_ kind: FloatingKind = .chip) -> some View { modifier(FloatingGlass(kind: kind)) }
  /// A plain card's row of buttons, its last, right after its words with no spacing: the words keep floatingTextInset
  /// from it as from the card's edges, and it lies a button's inset from the card's bottom and trailing edges.
  func floatingButtons() -> some View {
    padding(.top, Frame.floatingTextInset)
      .padding(.trailing, Frame.buttonInset - Frame.floatingTextInset).padding(.bottom, Frame.buttonInset - Frame.floatingTextInset)
  }
  /// A plain card of one line, its words and its button side by side, as a header's row: the line floatingTextInset in,
  /// the button, a small one, a button's inset from the other edges.
  func floatingLine() -> some View {
    padding(.trailing, Frame.buttonInset - Frame.floatingTextInset).padding(.vertical, Frame.buttonInset - Frame.floatingTextInset)
  }
}
struct FloatingGlass: ViewModifier {
  var kind: FloatingKind = .chip
  @Environment(\.cardGlass) private var glass
  func body(content: Content) -> some View {
    content.padding(kind == .chip ? Frame.floatingInset : Frame.floatingTextInset)
      .glassEffect(glass ?? .regular, in: RoundedRectangle(cornerRadius: Frame.radius, style: .continuous))
  }
}
/* shown and taken away with.materialize in its own container, a caption capsule above or below it; laid in a host the
   card's size with a margin round it (CitePopup, TabPeek) */
struct FloatingCard<Content: View>: View {
  static var inner: RoundedRectangle { RoundedRectangle(cornerRadius: Frame.radius - Frame.floatingInset, style: .continuous) }
  var shown = true
  var kind: FloatingKind = .chip
  var caption: Text? = nil
  var captionOnTop = false
  @ViewBuilder let content: () -> Content
  @Environment(\.cardGlass) private var glass
  var body: some View {
    GlassEffectContainer(spacing: 0) {
      ZStack {
        Color.clear
        if shown {
          VStack(alignment: .trailing, spacing: Frame.captionGap) {
            if captionOnTop, let caption { capsule(caption) }
            content().floatingGlass(kind).glassEffectTransition(.materialize)
            if !captionOnTop, let caption { capsule(caption) }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .ignoresSafeArea()
  }
  private func capsule(_ t: Text) -> some View {
    t.font(.system(size: 10.5, weight: .semibold))
      .padding(.horizontal, Frame.captionInset).frame(height: Frame.captionHeight)
      .glassEffect(glass ?? .regular, in: Capsule())
      .glassEffectTransition(.materialize)
  }
}

extension NSWindow {
  /// The window's three buttons: close, minimize, zoom.
  var lights: [NSButton] { [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) } }
}

/* ---------- the bar that comes down in full screen, on no white of the system's, the buttons on a pill ---------- The
   bar that comes down with the menu bar in full screen is a window of its own (NSToolbarFullScreenWindow), out of reach
   of the window's transparent title bar, with a white title bar background. Hidden again at every app update while in
   full screen and every frame of the motion in and out, since the bar's window is made and laid out again. */
@MainActor enum FullScreenBar {
  private static var following: NSObjectProtocol?, frames: Timer?, until: TimeInterval = 0
  private static var owners: [() -> NSWindow?] = []
  private static var pilled: [ObjectIdentifier: NSGlassEffectView] = [:], leaving: Set<ObjectIdentifier> = []   /* by the window that asked */
  private static var backs: [ObjectIdentifier: NSView] = [:]   /* under each pill */
  /// Every full screen of `window` followed, its bar cleared of the system's white and kept whole. Once a window.
  /// `pill`: the window's buttons on a pill of the app colour's glass in the bar, as Rex's.
  static func watch(_ window: NSWindow, pill: Bool = false) {
    let id = ObjectIdentifier(window)
    if pill { pilled[id] = NSGlassEffectView(); backs[id] = NSView() }
    ScrollThrough.start()
    let center = NotificationCenter.default
    center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak window] _ in
      MainActor.assumeIsolated { leaving.remove(id); follow(true, window: window); motion() }
    }
    center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { _ in
      MainActor.assumeIsolated { clear() }
    }
    /* the window's own title bar takes the buttons' view back, the pill with it */
    center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { _ in
      MainActor.assumeIsolated { leaving.insert(id); pilled[id]?.removeFromSuperview(); backs[id]?.removeFromSuperview(); motion() }
    }
    center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak window] _ in
      MainActor.assumeIsolated { follow(false, window: window) }
    }
    if window.styleMask.contains(.fullScreen) { follow(true, window: window) }
  }
  private static func follow(_ on: Bool, window: NSWindow?) {
    owners.removeAll { $0() == nil || $0() === window }
    if on, let window { owners.append({ [weak window] in window }) }
    if owners.isEmpty, let f = following { NotificationCenter.default.removeObserver(f); following = nil }
    guard !owners.isEmpty else { return }
    clear()
    if following == nil {
      following = NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { clear() }
      }
    }
  }
  /* the system's motion into full screen and out: the bar cleared each frame, as it is made and laid out */
  private static func motion() {
    until = ProcessInfo.processInfo.systemUptime + 1.5
    guard frames == nil else { return }
    let t = Timer(timeInterval: 1.0 / 120, repeats: true) { t in
      MainActor.assumeIsolated {
        clear()
        if ProcessInfo.processInfo.systemUptime > until { t.invalidate(); frames = nil }
      }
    }
    RunLoop.main.add(t, forMode: .common)
    frames = t
  }
  /// An AppKit window's full-screen options, from its delegate: the toolbar comes down with the menu bar (SwiftUI's
  /// windowToolbarFullScreenVisibility(.onHover)).
  static let options: NSApplication.PresentationOptions = [.fullScreen, .autoHideToolbar, .autoHideMenuBar, .autoHideDock]
  private static func clear() {
    guard !owners.isEmpty else { return }
    for w in NSApp.windows where String(describing: type(of: w)) == "NSToolbarFullScreenWindow" && w.isOnActiveSpace {
      w.backgroundColor = .clear
      func walk(_ v: NSView) {
        let n = String(describing: type(of: v))
        if (n.hasPrefix("NSTitlebarBackground") || n.hasPrefix("_NSTitlebarDecoration")) && !v.isHidden { v.isHidden = true }
        v.subviews.forEach(walk)
      }
      if let f = w.contentView?.superview { walk(f) }
    }
    for get in owners { if let w = get() { placePill(w) } }
  }
  /* behind the buttons, in the view they stand in, which AppKit carries into the bar's window in full screen */
  private static func placePill(_ w: NSWindow) {
    guard let g = pilled[ObjectIdentifier(w)], let back = backs[ObjectIdentifier(w)] else { return }
    let bs = w.lights
    guard let first = bs.first, let up = first.superview, w.styleMask.contains(.fullScreen), !leaving.contains(ObjectIdentifier(w))
    else { g.removeFromSuperview(); back.removeFromSuperview(); return }
    let r = bs.reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -9, dy: -9)
    if g.superview !== up { up.addSubview(g, positioned: .below, relativeTo: first) }
    if back.superview !== up { up.addSubview(back, positioned: .below, relativeTo: g) }
    dress(g, back, r)
  }
  /// The pill's glass and what lies under it, over `r`, 9 out from the buttons' frames (the Frame Gallery's too).
  static func dress(_ g: NSGlassEffectView, _ back: NSView, _ r: NSRect) {
    if g.frame != r { g.frame = r; back.frame = r }
    g.cornerRadius = r.height / 2
    back.wantsLayer = true
    back.layer?.cornerRadius = r.height / 2
    /* the clear glass bends what it lies over like a lens; at 70% that shows only faintly */
    back.effectiveAppearance.performAsCurrentDrawingAppearance {
      back.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.7).cgColor
    }
    let tint = AppColour.chosen().toneNS.withAlphaComponent(0.1)   /* the cards' glass, TintedGlass.strength */
    if g.tintColor != tint { g.tintColor = tint }
  }
}

/* ---------- a scroll over what does not scroll goes to what scrolls under it ---------- AppKit gives a scroll to the
   view under the pointer and the views around it, never to a view lying beneath it. A header lies over the scroll view
   running up under it, and in full screen the bar that comes down is a window of its own over the top of the window it
   came down for (it carries that window's buttons): a scroll on either reached nothing. A scroll on a view inside a
   scroll view goes as AppKit sends it. */
@MainActor enum ScrollThrough {
  private static var monitor: Any?
  static func start() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in MainActor.assumeIsolated { pass(e) }; return e }
  }
  private static func pass(_ e: NSEvent) {
    guard let source = e.window else { return }
    let bar = String(describing: type(of: source)) == "NSToolbarFullScreenWindow"
    guard let w = bar ? NSApp.windows.first(where: { $0 !== source && $0.standardWindowButton(.closeButton)?.window === source }) : source,
          let frame = w.contentView?.superview else { return }
    let at = w.convertPoint(fromScreen: source.convertPoint(toScreen: e.locationInWindow))
    if !bar, let hit = frame.hitTest(at), hit is NSScrollView || hit.enclosingScrollView != nil { return }
    func under(_ v: NSView) -> NSScrollView? {
      guard !v.isHidden, v.alphaValue > 0, v.bounds.contains(v.convert(at, from: nil)) else { return nil }
      for sub in v.subviews.reversed() { if let s = under(sub) { return s } }
      return v as? NSScrollView
    }
    under(frame)?.scrollWheel(with: e)
  }
}

/* ---------- the window's ground ---------- It also sets the window up. The title bar's area is given back to the
   content: macOS counts it as the window's top safe area, and SwiftUI stretched a scroll view starting inside it up
   over the cards' headers, where it took their clicks. Given back at each layout and around full screen, where the
   toolbar comes and goes with no layout of this view. In full screen nothing of the desktop is behind the window, so
   its own ground lies under the wash. */
struct WindowGround: NSViewRepresentable {
  enum Bar {
    /// the app's own window sets its bar up
    case plain
    /// the system's title and toolbar shown, nothing given back; in full screen the bar cleared of its white
    case titled
    /// the app's headers in the title bar (FrameTitleBar): in full screen the buttons on a pill (FullScreenForm)
    case pill
  }
  var bar: Bar = .plain
  var lowersButtons: CGFloat = 0   /* LowerButtons; negative raises */
  /// with.pill: the header's form, set as FullScreenForm tells it (true in full screen)
  var fullScreen: Binding<Bool>? = nil
  func makeNSView(context: Context) -> NSVisualEffectView {
    let g = Ground(bar: bar, lowersButtons: lowersButtons)
    g.fullScreen = fullScreen
    return g
  }
  func updateNSView(_ v: NSVisualEffectView, context: Context) {
    let t = context.transaction
    (v as? Ground)?.fullScreen = fullScreen
    (v as? Ground)?.lowers(lowersButtons, animated: t.animation != nil && !t.disablesAnimations)
  }

  final class Ground: NSVisualEffectView {
    private var watching = false
    let bar: Bar
    var fullScreen: Binding<Bool>?
    private var lowersButtons: CGFloat
    private var form: FullScreenForm?
    private var lower: LowerButtons?
    init(bar: Bar, lowersButtons: CGFloat) {
      self.bar = bar; self.lowersButtons = lowersButtons
      super.init(frame: .zero)
    }
    private var titled: Bool { bar == .titled }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let w = window else { return }
      w.titleVisibility = titled ? .visible : .hidden; w.titlebarAppearsTransparent = true; w.titlebarSeparatorStyle = .none
      if titled { w.styleMask.insert(.fullSizeContentView) }
      state = .active
      ground(full: w.styleMask.contains(.fullScreen))
      guard !watching else { return }
      watching = true
      let center = NotificationCenter.default
      center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: w, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.ground(full: true) }
      }
      center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.ground(full: false) }
      }
      for n in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
        center.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in
          DispatchQueue.main.async { MainActor.assumeIsolated { self?.giveBack() } }
        }
      }
      switch bar {
      case .plain: break
      case .titled: FullScreenBar.watch(w)
      case .pill:
        form = FullScreenForm(w)
        form?.changed = { [weak self] on in self?.fullScreen?.wrappedValue = on }
      }
      if lowersButtons != 0 { lower = LowerButtons(w, drop: lowersButtons) }
    }
    func lowers(_ by: CGFloat, animated: Bool) {
      guard by != lowersButtons else { return }
      lowersButtons = by
      if let l = lower { l.set(drop: by, animated: animated) } else if by != 0, watching, let w = window { lower = LowerButtons(w, drop: by) }
    }
    override func layout() { super.layout(); giveBack() }
    private func giveBack() { if !titled { WindowGround.giveBack(window) } }
    private func ground(full: Bool) {
      material = full ? .windowBackground : .fullScreenUI
      blendingMode = full ? .withinWindow : .behindWindow
    }
  }
  /// At once, for a change of toolbar that lays nothing out: a turn later, the header showed a frame low.
  @MainActor static func giveBack(_ w: NSWindow?) {
    guard let c = w?.contentView else { return }
    let top = -(c.safeAreaInsets.top - c.additionalSafeAreaInsets.top)
    if c.additionalSafeAreaInsets.top != top { c.additionalSafeAreaInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0) }
  }
}

/* ---------- the header's form in full screen, and the window's buttons there on a pill ---------- The window's empty
   toolbar is kept in full screen, so the bar that comes down with the menu bar is a toolbar tall and the buttons in it
   lie on the headers' line, on a pill (FullScreenBar). The header changes form outside the system's motion, since macOS
   shows a picture of the window as it goes in and out, so a change made during it is never seen moving; and a SwiftUI
   window's change animated during the motion out made SwiftUI widen the window at each layout by the screen's width
   less the window's, until AppKit stopped the app. */
@MainActor final class FullScreenForm {
  private weak var window: NSWindow?
  private var watching: [NSObjectProtocol] = []
  /// The header's form: true in full screen. Told inside the frame's slide.
  var changed: (Bool) -> Void = { _ in }
  init(_ w: NSWindow) {
    window = w
    FullScreenBar.watch(w, pill: true)
    let center = NotificationCenter.default
    watching.append(center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: w, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.entered() }
    })
    watching.append(center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.lights(0, seconds: 0) }
    })
    watching.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.left() }
    })
  }
  deinit { watching.forEach(NotificationCenter.default.removeObserver) }
  private func entered() {
    withAnimation(Frame.slide) { changed(true) }
  }
  private func left() {
    guard let w = window else { return }
    WindowGround.giveBack(w)
    withAnimation(Frame.slide) { changed(false) }
    /* once the header has slid out of their way: shown at once, the sidebar's button slid out from under them */
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.lights(1, seconds: 0.2) }
  }
  private func lights(_ alpha: CGFloat, seconds: Double) {
    guard let bs = window?.lights else { return }
    if seconds == 0 { bs.forEach { $0.alphaValue = alpha }; return }
    NSAnimationContext.runAnimationGroup { c in c.duration = seconds; bs.forEach { $0.animator().alphaValue = alpha } }
  }
}

/* ---------- the window's buttons moved off AppKit's place, and kept there ---------- `drop` lower than macOS puts them
   (their middles at 26 below the window's top; a card's header line is at 30: the card's 8 and the 44-tall header's
   22). In a window only: in full screen they are left where macOS puts them, since moved there, the green one, which
   AppKit lays out last at every frame of the bar's slide, was drawn at macOS's place for 3 to 5 frames of each slide.
   AppKit has no setting for it: they are moved again each time AppKit puts them back, heard as their frames change, as
   Electron's and Tauri's windows do, and once AppKit has laid out the view they stand in, by a view of ours in it,
   before anything is drawn: AppKit puts the three back one after another and a frame change is heard only at the next
   button's, so the green one stood 4 higher while the window's edge was dragged. */
@MainActor final class LowerButtons: NSObject {
  private weak var window: NSWindow?
  private var drop: CGFloat
  private var placed: [ObjectIdentifier: CGFloat] = [:]   /* the place given each button */
  private var busy = false, queued = false
  private var sliding = 0   /* buttons moving under AppKit's animation (set(drop:animated:)) */

  init(_ window: NSWindow, drop: CGFloat = Frame.lightsDrop) {
    self.drop = drop
    super.init()
    self.window = window
    for b in window.lights {
      b.postsFrameChangedNotifications = true
      NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: b)
    }
    if let up = window.lights.first?.superview {
      let watch = Watch(frame: up.bounds)
      watch.autoresizingMask = [.width, .height]
      watch.owner = self
      up.addSubview(watch, positioned: .below, relativeTo: nil)
    }
    place()
  }
  /* a view as large as the one the buttons stand in, under them, drawing nothing and taking no click: its layout
     follows AppKit's of that view, the buttons already put back */
  private final class Watch: NSView {
    weak var owner: LowerButtons?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); owner?.place() }
  }

  /* lowered by another amount: each button where we put it moved by the difference, in step with SwiftUI's change that
     asked for it when that is animated (the frame's slide, 0.32 s); one at AppKit's own place is lowered the new amount
     at its next placing */
  func set(drop new: CGFloat, animated: Bool = false) {
    let by = new - drop
    drop = new
    guard by != 0, let w = window, !w.styleMask.contains(.fullScreen) else { return }
    busy = true
    defer { busy = false }
    for b in w.lights {
      guard let up = b.superview, let p = placed[ObjectIdentifier(b)], abs(b.frame.minY - p) < 0.5 else { continue }
      let y = up.isFlipped ? p + by : p - by
      placed[ObjectIdentifier(b)] = y
      guard animated else { b.setFrameOrigin(NSPoint(x: b.frame.minX, y: y)); continue }
      /* each step of AppKit's animation a frame change heard: left alone until it ends, or each was taken for AppKit's
         own place and lowered again */
      sliding += 1
      NSAnimationContext.runAnimationGroup({ c in
        c.duration = 0.32; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        b.animator().setFrameOrigin(NSPoint(x: b.frame.minX, y: y))
      }, completionHandler: { [weak self] in
        MainActor.assumeIsolated { guard let self else { return }; self.sliding -= 1; if self.sliding == 0 { self.place() } }
      })
    }
  }

  /* at once, and again a turn later: AppKit lays one button out while another is being moved, a change heard while busy */
  @objc private func moved() {
    place()
    guard !queued else { return }
    queued = true
    DispatchQueue.main.async { [weak self] in self?.queued = false; self?.place() }
  }

  private func place() {
    guard !busy, sliding == 0, let w = window, !w.styleMask.contains(.fullScreen) else { return }
    busy = true
    defer { busy = false }
    for b in w.lights {
      guard let up = b.superview else { continue }
      let y = b.frame.minY
      if let p = placed[ObjectIdentifier(b)], abs(y - p) < 0.5 { continue }   /* where we put it */
      let to = up.isFlipped ? y + drop : y - drop                            /* AppKit's place, moved */
      b.setFrameOrigin(NSPoint(x: b.frame.minX, y: to))
      placed[ObjectIdentifier(b)] = to
    }
  }
}

enum FolderName {
  static func of(_ dir: URL) -> String {
    let d = dir.path, home = FileManager.default.homeDirectoryForCurrentUser.path
    let cloud = home + "/Library/Mobile Documents/com~apple~CloudDocs/"
    if d.hasPrefix(cloud) { return String(d.dropFirst(cloud.count)) }
    if d == home { return "~" }
    if d.hasPrefix(home + "/") { return "~/" + d.dropFirst(home.count + 1) }
    return d
  }
}

/* ---------- a file's title in a header, as a native window's title ---------- A ⌘-click, a Control-click or a
   right-click shows the path menu: AppKit's pop-up path control, the cell the window's title uses
   (NSThemeDocumentButton's pathCellClicked:), without the control's own Choose…. */
struct FileTitleLabel: View {
  let name: String, folder: String
  var arrow = false   // under the pointer, or while what it opened is open
  var body: some View {
    HStack(spacing: 6) {
      HStack(spacing: 4) {
        Text(name).font(.title3.weight(.semibold)).lineLimit(1).fixedSize()
        if arrow {
          Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            .transition(.opacity)
        }
      }
      .layoutPriority(1)   /* the name whole; the folder shortened from its start when the line is short of room */
      if !folder.isEmpty { Text(folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head) }
    }
    .contentShape(Rectangle())
  }
}

struct FileTitle: View {
  let name: String, folder: String, url: URL?
  var opens = false   // a plain click opens something (Text's: the system's popover): the arrow under the pointer
  var open = false   // what it opened still open: the arrow stays
  var click: (NSView) -> Void = { _ in }   // a plain click, with the view to hang a popover from
  @State private var over = false
  var body: some View {
    /* never wider than the line gives it: with a long folder the header grew past the window */
    FileTitleLabel(name: name, folder: folder, arrow: opens && (over || open))
      .fixedSize(horizontal: false, vertical: true)
      .overlay(TitleClicks(url: url, hover: { h in withAnimation(.easeOut(duration: 0.15)) { over = h } }, click: click))
  }
}

/* the title's presses, AppKit's: a plain click told, ⌘- or Control-click and right-click the path menu */
struct TitleClicks: NSViewRepresentable {
  let url: URL?
  let hover: (Bool) -> Void
  let click: (NSView) -> Void
  func makeNSView(context: Context) -> ClickView { ClickView() }
  func updateNSView(_ v: ClickView, context: Context) { v.url = url; v.hover = hover; v.click = click }

  final class ClickView: NSView, NSPathControlDelegate {
    var url: URL? { didSet { if url != oldValue { path.url = url } } }
    var hover: (Bool) -> Void = { _ in }
    var click: (NSView) -> Void = { _ in }
    private let path = NSPathControl()
    private var area: NSTrackingArea?
    override init(frame: NSRect) {
      super.init(frame: frame)
      path.pathStyle = .popUp
      path.alphaValue = 0   /* there only for its menu, at the title's place */
      path.delegate = self
      path.target = self; path.action = #selector(chosen)
      path.frame = bounds; path.autoresizingMask = [.width, .height]
      addSubview(path)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let area { removeTrackingArea(area) }
      let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
      addTrackingArea(a); area = a
    }
    override func mouseEntered(with e: NSEvent) { hover(true) }
    override func mouseExited(with e: NSEvent) { hover(false) }
    override func mouseDown(with e: NSEvent) {
      if !e.modifierFlags.intersection([.command, .control]).isEmpty { menu() } else { click(self) }
    }
    override func rightMouseDown(with e: NSEvent) { menu() }
    private func menu() { if url != nil { path.performClick(nil) } }
    /* the control's own menu, as the window's title has it: no Choose… and the line after it */
    func pathControl(_ c: NSPathControl, willPopUp menu: NSMenu) {
      while let first = menu.items.first, first.isSeparatorItem || first.representedObject == nil && first.title.hasSuffix("…") { menu.removeItem(first) }
    }
    /* a part chosen: shown in Finder, the file selected, or a folder with what lies in it on the way to the file */
    @objc private func chosen() {
      guard let file = url, let picked = path.clickedPathItem?.url?.standardizedFileURL else { return }
      var child = file.standardizedFileURL
      while child.deletingLastPathComponent().path != picked.path, child.path != "/", child.path != picked.path { child = child.deletingLastPathComponent() }
      NSWorkspace.shared.activateFileViewerSelecting([child.path == picked.path ? picked : child])
      path.url = url   /* the control set to what was picked: back to the file */
    }
  }
}

/* the system's popover for a document (Name, Tags, Where), as a native window's title shows it: AppKit's unpublished
   NSTitlebarPopoverViewController, found by listing AppKit's classes on macOS 27, given the document as its data
   source; a macOS without it gets the app's own menu. A transient popover closes at the press outside it, before the
   click lands, so a click in the moment after it closed is taken as the click that closed it. */
@MainActor enum SystemTitle {
  static var available: Bool { NSClassFromString("NSTitlebarPopoverViewController") != nil }
  private static var shown: NSPopover?, closedAt: TimeInterval = 0
  static func show(_ doc: NSDocument, from view: NSView, closed: @escaping () -> Void = {}) -> Bool {
    if let p = shown, p.isShown { p.close(); return true }
    if ProcessInfo.processInfo.systemUptime - closedAt < 0.3 { return true }
    let initialise = NSSelectorFromString("initWithDataSource:"), prepare = NSSelectorFromString("prepareViewThenContinue:")
    guard let cls = NSClassFromString("NSTitlebarPopoverViewController") as? NSViewController.Type,
          let made = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject, made.responds(to: initialise),
          let vc = made.perform(initialise, with: doc)?.takeUnretainedValue() as? NSViewController, vc.responds(to: prepare) else { return false }
    let present: @convention(block) () -> Void = { [weak view] in
      DispatchQueue.main.async {
        guard let view, view.window != nil else { return }
        shown?.close()
        let p = NSPopover(); p.contentViewController = vc; p.behavior = .transient
        p.show(relativeTo: view.bounds, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)   /* under the name */
        shown = p
        /* the moment it starts to close (the press outside it), not once its fading is done, which can come after the
           click on the title has landed */
        var closing: NSObjectProtocol?, watch: NSObjectProtocol?
        closing = NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: p, queue: nil) { _ in
          if let closing { NotificationCenter.default.removeObserver(closing) }
          MainActor.assumeIsolated { closedAt = ProcessInfo.processInfo.systemUptime }
        }
        watch = NotificationCenter.default.addObserver(forName: NSPopover.didCloseNotification, object: p, queue: .main) { _ in
          if let watch { NotificationCenter.default.removeObserver(watch) }
          MainActor.assumeIsolated { if shown === p { shown = nil } }
          closed()
        }
      }
    }
    _ = vc.perform(prepare, with: present)
    return true
  }
}

/* ---------- a header's title going away as the page scrolls down, and back ---------- Only a scroll by hand counts (a
   trackpad's, a mouse's, the keys'), not a jump. */
struct TitleLift {
  private var way: CGFloat = 0, run: CGFloat = 0
  /// What the title should do after a scroll of `dy` (down positive), `down` from the top: away (true), back (false),
  /// or nothing (nil).
  mutating func scrolled(_ dy: CGFloat, down: CGFloat, hand: Bool, header: CGFloat) -> Bool? {
    if down <= 0.5 { return false }
    guard hand, dy != 0 else { return nil }
    let k: CGFloat = dy > 0 ? 1 : -1
    if k != way { way = k; run = 0 }
    run += abs(dy)
    if k > 0, run >= 10, down > header { return true }
    if k < 0, run >= 40 { return false }
    return nil
  }
}

/* ---------- what lies under a card's header blurred ---------- Not macOS's own scroll edge effect, which draws its
   blurs in one capture group the window's scroll views share: Papers' sampled another view's content. */
@MainActor enum HeaderFrost {
  private static let bandID = NSUserInterfaceItemIdentifier("capsule.frost.band"), ruleID = NSUserInterfaceItemIdentifier("capsule.frost.rule")
  private final class Rule: NSView { override func draw(_ r: NSRect) { NSColor.separatorColor.setFill(); bounds.fill() } }
  /// The band and its line, made once for `sv`, laid over its content.
  static func parts(_ sv: NSScrollView) -> (band: NSView, rule: NSView) {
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
  static func frames(_ sv: NSScrollView, height: CGFloat, lifted: Bool) -> (NSRect, NSRect) {
    let lift: CGFloat = lifted ? height + 1 : 0, w = sv.bounds.width
    let y = sv.isFlipped ? -lift : sv.bounds.height - height + lift
    return (NSRect(x: 0, y: y, width: w, height: height), NSRect(x: 0, y: sv.isFlipped ? y + height - 1 : y, width: w, height: 1))
  }
  /// Something lies under the header: the content scrolled past its top (a few points' slack: a view may rest a margin
  /// short of its inset).
  static func covered(_ sv: NSScrollView, height: CGFloat) -> Bool { sv.contentView.bounds.minY > -height + 8 }
  /// Shown or not, placed; `slide` (seconds) moves a change of place; `keepPlace` leaves the place as it is (a slide
  /// under way).
  static func show(_ sv: NSScrollView, height: CGFloat, on: Bool, lifted: Bool = false, slide: TimeInterval = 0, keepPlace: Bool = false) {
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

/* ---------- the app's colour changed, for AppKit views that keep it drawn ---------- SwiftUI follows the colour by its
   @AppStorage; an AppKit view reads it when it draws and keeps the old one until it draws again. The key is observed
   alone, so the act runs only when the colour changes, for as long as the observation returned is kept */
extension UserDefaults {
  @objc dynamic var colour: String? { string(forKey: "colour") }
}
enum AppColourChanges {
  static func watch(_ act: @escaping @MainActor () -> Void) -> NSKeyValueObservation {
    UserDefaults.standard.observe(\.colour) { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { act() } } }
  }
}

extension Palette.Look {
  /// The app's colour on the chosen row; the glass's motion.
  static var frame: Palette.Look { .init(chosenRow: { AppColour.chosen().rows }, motion: Frame.glassMotion, outSeconds: Frame.glassOutSeconds) }
}

extension Hints {
  /// Settings' "Click with keyboard", on unless turned off.
  static let setting = "keyboardLabels"
  static var enabled: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }
}

extension Frame {
  /// The keyboard layer in the frame's look and Settings, set by each app at launch.
  @MainActor static func setUpKeys() {
    Palette.shared.look = .frame
    Hints.shared.isEnabled = { _ in Hints.enabled }
  }
}
