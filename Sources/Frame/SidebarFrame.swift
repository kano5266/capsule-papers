import SwiftUI

/* a column at the window's leading side: its card, its width dragged at its trailing edge between `least` and `most`
   when it is given `set`, else fixed. In its row it is taken out with a slide (`parked` nil). Parked, it is always
   there and slid past the window's edge by its value, 0 away to 1 out, as a swipe moves it: a column drawn only while
   out vanished as a swipe let go short of the end. `material`: the system's thinnest material under it, for a column
   lying over the card beside it */
package struct SideColumn<Content: View>: View {
  package let width: CGFloat
  package var least: CGFloat = Frame.columnLeast
  package var most: CGFloat = Frame.columnMost
  package var standard: CGFloat = Frame.sidebar
  package var parked: CGFloat? = nil
  package var material: Double = 0
  package var edgeLive = true
  package var lit = false
  package var set: ((CGFloat) -> Void)? = nil
  package var ended: () -> Void = {}
  package var reset: () -> Void = {}
  @ViewBuilder package let content: () -> Content

  package var body: some View {
    content().frame(width: width)
      .background {
        if material > 0 { RoundedRectangle(cornerRadius: Frame.radius, style: .continuous).fill(.ultraThinMaterial).opacity(material) }
      }
      .modifier(Card(faint: true))
      .overlay(alignment: .trailing) {
        if let set {
          ColumnEdge(side: .trailing, width: width, least: least, most: most, standard: standard, lit: lit,
                     set: set, ended: ended, reset: reset)
            .allowsHitTesting(edgeLive)
        }
      }
      .offset(x: parked.map { -(width + Frame.inset + 24) * (1 - $0) } ?? 0)
  }
  package init(width: CGFloat, least: CGFloat = Frame.columnLeast, most: CGFloat = Frame.columnMost, standard: CGFloat = Frame.sidebar, parked: CGFloat? = nil, material: Double = 0, edgeLive: Bool = true, lit: Bool = false, set: ((CGFloat) -> Void)? = nil, ended: @escaping () -> Void = {}, reset: @escaping () -> Void = {}, @ViewBuilder content: @escaping () -> Content) {
    self.width = width
    self.least = least
    self.most = most
    self.standard = standard
    self.parked = parked
    self.material = material
    self.edgeLive = edgeLive
    self.lit = lit
    self.set = set
    self.ended = ended
    self.reset = reset
    self.content = content
  }
}

/* the sidebar's column and the card read beside it, on the window's wash; the sidebar never wider than leaves the card
   read its `least` */
package struct SidebarFrame<Sidebar: View, Content: View>: View {
  @Binding package var width: Double
  package let shown: Bool
  package let least: CGFloat
  @ViewBuilder package let sidebar: () -> Sidebar
  @ViewBuilder package let content: () -> Content

  package var body: some View {
    GeometryReader { geo in
      let widest = ColumnEdge.widest(geo.size.width - 3 * Frame.inset - least)
      let side = ColumnEdge.fitted(CGFloat(width), widest: widest)
      HStack(spacing: Frame.inset) {
        if shown {
          SideColumn(width: side, most: widest, set: { width = Double($0) }, content: sidebar)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
        content().frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity).modifier(Card())
      }
      .padding(Frame.inset)
      .animation(Frame.slide, value: shown)
    }
  }
  package init(width: Binding<Double>, shown: Bool, least: CGFloat, @ViewBuilder sidebar: @escaping () -> Sidebar, @ViewBuilder content: @escaping () -> Content) {
    self._width = width
    self.shown = shown
    self.least = least
    self.sidebar = sidebar
    self.content = content
  }
}
