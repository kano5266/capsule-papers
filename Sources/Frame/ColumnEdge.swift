import SwiftUI

package struct ColumnEdge: View {
  package enum Side { case leading, trailing }   // the column's side the gap is on
  package let side: Side
  package let width: CGFloat
  package let least: CGFloat, most: CGFloat, standard: CGFloat
  package let set: (CGFloat) -> Void
  package var ended: () -> Void = {}
  package var reset: () -> Void = {}
  @State private var lit: Bool
  @State private var from: CGFloat?

  package init(side: Side, width: CGFloat, least: CGFloat, most: CGFloat, standard: CGFloat, lit: Bool = false,
       set: @escaping (CGFloat) -> Void, ended: @escaping () -> Void = {}, reset: @escaping () -> Void = {}) {
    self.side = side; self.width = width; self.least = least; self.most = most; self.standard = standard
    self.set = set; self.ended = ended; self.reset = reset
    _lit = State(initialValue: lit)   /* shown from the start, for a capture */
  }

  package var body: some View {
    let w = Frame.inset + 6, way: CGFloat = side == .trailing ? 1 : -1
    ZStack {
      Color.clear
      Capsule().fill(.secondary).frame(width: 4, height: 36).opacity(lit || from != nil ? 0.7 : 0)
        .animation(.easeOut(duration: 0.15), value: lit || from != nil)
    }
    .frame(width: w)
    .contentShape(Rectangle())
    .offset(x: way * (Frame.inset / 2 + w / 2))   /* its middle at the gap's middle, half the gap past the column's edge */
    .pointerStyle(.columnResize)
    .onHover { lit = $0 }
    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
      .onChanged { g in
        let start = from ?? width
        from = start
        set(min(most, max(least, start + way * g.translation.width)))
      }
      .onEnded { _ in from = nil; ended() })
    .onTapGesture(count: 2) { withAnimation(.smooth(duration: 0.25)) { set(standard) }; reset() }
    .help("Drag to resize. Double-click to reset.")
  }
}

extension ColumnEdge {
  /* a column's widest in the room the window leaves it, and its stored width kept between the least and that */
  package static func widest(_ room: CGFloat) -> CGFloat { max(Frame.columnLeast, min(Frame.columnMost, room)) }
  package static func fitted(_ stored: CGFloat, widest: CGFloat) -> CGFloat { min(max(stored, Frame.columnLeast), widest) }
}
