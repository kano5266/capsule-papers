import SwiftUI

/* ---------- a glass button that opens into a card of its own, in place ---------- The button and the card one
   glassEffectID in a GlassEffectContainer, opened and closed in withAnimation, as WWDC25's "Build a SwiftUI app with
   the new design" shows, and what the Mac needs beyond it: GlassDrop.set($open, on) open or close, the morph's own
   timing GlassDropContainer(open: open) { … } the container made afresh once each morph back has ended: a click landing
   on the glass while it morphs left a system glass stuck over the button, taking every click after
   card.glassDropCard(open) the card takes no click on its way out GlassDropBackdrop(open: $open) over the window's
   cards, under the controls: a click anywhere else closes the card and does nothing more, as outside a menu; Esc too A
   button joined to other glass by glassEffectUnion is a plain button on our glass, never the system's glass button,
   which took no click once the other glass was out. */
package enum GlassDrop {
  static let morph = Animation.smooth(duration: 0.25)
  /// `settled` once the morph has ended: a field given the keys during it keeps its text 2.5 points too high until it
  /// is laid out again (keysOnceSettled)
  package static func set(_ open: Binding<Bool>, _ on: Bool, settled: (() -> Void)? = nil) {
    withAnimation(morph, completionCriteria: .removed) { open.wrappedValue = on } completion: { settled?() }
  }
}
extension EnvironmentValues {
  /// in a card a glass button grew into: whether the morph has ended; nil elsewhere
  @Entry var dropSettled: Bool? = nil
}
extension View {
  /// The field takes the keys as its card opens, once the card has stopped growing (GlassDrop.set's settled, handed
  /// down as \.dropSettled); elsewhere as it appears.
  package func keysOnceSettled() -> some View { modifier(KeysOnceSettled()) }
}
struct KeysOnceSettled: ViewModifier {
  @FocusState private var focused: Bool
  @Environment(\.dropSettled) private var settled
  func body(content: Content) -> some View {
    content.focused($focused).onChange(of: settled, initial: true) { if settled != false { focused = true } }
  }
}
package struct GlassDropContainer<Content: View>: View {
  let open: Bool
  var spacing: CGFloat = 12
  var settle: Double = 0.4   /* the morph back's end */
  @ViewBuilder let content: () -> Content
  @State private var epoch = 0
  package var body: some View {
    GlassGroup(spacing: spacing) { content() }
      .id(epoch)
      .onChange(of: open) { _, on in
        guard !on else { return }
        let e = epoch
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { if epoch == e && !open { epoch += 1 } }
      }
  }
  package init(open: Bool, spacing: CGFloat = 12, settle: Double = 0.4, @ViewBuilder content: @escaping () -> Content) {
    self.open = open
    self.spacing = spacing
    self.settle = settle
    self.content = content
  }
}

extension View {
  package func glassDropCard(_ open: Bool) -> some View { allowsHitTesting(open) }
  /// a card drawn with rimmedGlass coming from its button: under the blur it grows from the button's corner as it fades
  package func blurDropGrows(from corner: UnitPoint) -> some View { modifier(BlurDropGrows(corner: corner)) }
}
/* the blur has no glass to morph: SwiftUI would only fade the card in at its full size over what lies below */
struct BlurDropGrows: ViewModifier {
  let corner: UnitPoint
  @Environment(\.drawsBlur) private var blur
  func body(content: Content) -> some View {
    content.transition(blur ? .scale(scale: 0.08, anchor: corner).combined(with: .opacity) : .opacity)
  }
}
/* a glass button in a row that grows into a floating card over what lies below it, its room in the row kept; the card
   reaches from the button toward the side of the window with more room, its far edge on the button's, moved in as far
   as it must to stay 8 inside the window. `open` may be set from anywhere (a menu, a key) without an animation: the
   morph follows it here, and the card's field takes the keys once it has ended (keysOnceSettled). With `above`, for a
   button at a card's foot, the card grows upward, its bottom edge on the button's. `beside`, a button after it joined
   to it in one glass shape, which the card leaves as it opens: the card should grow away from it. In a window with a
   drop layer (dropLayer()) the button and its card are drawn there, over every card, since a card clips what it holds;
   elsewhere in place */
package struct HeaderDrop<Button: View, Card: View>: View {
  @Binding var open: Bool
  var kind: FloatingKind = .plain
  /// a click anywhere else in the window closes the card, as outside a menu, and Esc (in a window with a drop layer)
  var closesOutside = true
  var above = false
  var beside: (() -> AnyView)? = nil
  @ViewBuilder let button: () -> Button
  @ViewBuilder let card: () -> Card
  @State private var shown = false
  @State private var settled = false
  @State private var cardWidth: CGFloat = 0
  @State private var id = UUID()
  @Namespace private var drop
  @Environment(\.dropLayer) private var layered
  @Environment(\.buttonSize) private var buttonSize
  package var body: some View {
    let b = buttonSize
    /* without the window's layer the card is drawn in place, clipped by the card it lies in: a debug build stops */
    let _ = assert(layered, "HeaderDrop with no dropLayer() above it")
    Group {
      if layered {
        HStack(spacing: 0) {
          button().hidden().frame(width: b.size, height: b.size)
          if let beside { beside().hidden() }
        }
          .anchorPreference(key: DropLayerKey.self, value: .bounds) { a in
            [DropLayerItem(id: id, anchor: a) { whole, size in
              let r = CGRect(origin: whole.origin, size: CGSize(width: b.size, height: whole.height))
              let left = r.maxX > size.width - r.minX
              return AnyView(ZStack(alignment: .topLeading) {
                if shown && closesOutside { GlassDropBackdrop(open: $open).frame(width: size.width, height: size.height) }
                drawn(left: left, shift: shift(r, size, left: left), size: b).offset(x: r.minX, y: r.minY)
              }
              .environment(\.dropLayer, false))
            }]
          }
      } else {
        drawn(left: false, shift: 0, size: b)
      }
    }
    .onChange(of: open, initial: true) { _, on in
      guard on != shown else { return }
      settled = false
      GlassDrop.set($shown, on, settled: { settled = shown })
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
  /* the layer draws with its own environment: the button's size handed to it */
  private func drawn(left: Bool, shift: CGFloat, size b: ButtonSize) -> some View {
    let from: Alignment = above ? (left ? .bottomTrailing : .bottomLeading) : (left ? .topTrailing : .topLeading)
    let corner: UnitPoint = above ? (left ? .bottomTrailing : .bottomLeading) : (left ? .topTrailing : .topLeading)
    return GlassDropContainer(open: shown) {
      HStack(spacing: 0) {
      ZStack(alignment: from) {
        if shown {
          card().onCardGlass().floatingGlass(kind)
            .environment(\.dropSettled, settled)
            .glassID("drop", in: drop)
            .glassDropCard(shown)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
            .offset(x: shift)
            .blurDropGrows(from: corner)
        } else {
          button().environment(\.buttonSize, b).glassID("drop", in: drop).glassUnion(id: "joined", namespace: drop)
        }
      }
      .frame(width: b.size, height: b.size, alignment: from)
        if let beside { beside().environment(\.buttonSize, b).glassID("beside", in: drop).glassUnion(id: "joined", namespace: drop) }
      }
      .modifier(JoinedRim(on: beside != nil && !shown))
    }
  }
  /* on 26 and before, one blur round the button and the one beside it while they are joined */
  private struct JoinedRim: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.glassGroupRim() } else { content } }
  }
  package init(open: Binding<Bool>, kind: FloatingKind = .plain, closesOutside: Bool = true, above: Bool = false, beside: (() -> AnyView)? = nil, @ViewBuilder button: @escaping () -> Button, @ViewBuilder card: @escaping () -> Card) {
    self._open = open
    self.kind = kind
    self.closesOutside = closesOutside
    self.above = above
    self.beside = beside
    self.button = button
    self.card = card
  }
}
/* the window's layer over every card, where each HeaderDrop in it draws its button and card at its button's place */
struct DropLayerItem {
  let id: UUID
  let anchor: Anchor<CGRect>
  let draw: (CGRect, CGSize) -> AnyView
  init(id: UUID, anchor: Anchor<CGRect>, draw: @escaping (CGRect, CGSize) -> AnyView) {
    self.id = id
    self.anchor = anchor
    self.draw = draw
  }
}
struct DropLayerKey: PreferenceKey {
  static let defaultValue: [DropLayerItem] = []
  static func reduce(value: inout [DropLayerItem], nextValue: () -> [DropLayerItem]) { value += nextValue() }
}
extension EnvironmentValues { @Entry package var dropLayer = false }
extension View {
  /// At a window's root. Each button and card is drawn there, with the layer's environment: what a card needs is set
  /// above this, or handed to it by the code that makes it.
  /* never a copy of the environment where the card comes from: SwiftUI redraws a view for the values its body reads,
     and a copy made for a card is read only as the layer draws it, so it keeps the window's state (key or not, the
     appearance) from when it was made */
  package func dropLayer() -> some View {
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
package struct GlassDropBackdrop: View {
  @Binding var open: Bool
  package var body: some View {
    if open {
      Color.clear.contentShape(Rectangle()).onTapGesture { GlassDrop.set($open, false) }
        .background { Button("") { GlassDrop.set($open, false) }.keyboardShortcut(.cancelAction).hidden() }
    }
  }
  package init(open: Binding<Bool>) { self._open = open }
}
