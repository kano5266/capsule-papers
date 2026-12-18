import SwiftUI

/* `faint` for what lies beside the text read: a sidebar, a list */

package struct Card: ViewModifier {
  package var faint = false
  @Environment(\.colorScheme) private var scheme
  /* the ground white by day and 0.11 white at night, at `amount`; the edge white; the light along the top white, fading
     to nothing halfway down; the shadow black (the Gallery lists these) */
  package static let amount = (normal: 0.80, faint: 0.30), nightGround = 0.11
  package static let edge = (day: 0.7, night: 0.14, width: 0.75), topLight = (day: 0.9, night: 0.22)
  package static let shadow = (day: 0.10, night: 0.30, radius: 16.0, y: 6.0)
  package func body(content: Content) -> some View {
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
  package init(faint: Bool = false) { self.faint = faint }
}
