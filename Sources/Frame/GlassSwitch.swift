import SwiftUI

/* Not a segmented control: outside a real toolbar, which a card's header is not, it is flat, its chosen segment solid
   blue. No lens dragged along it as the toolbar's has: a header lies in the title bar's band, where a drag moves the
   window. */
package struct GlassSwitch<Choice: Hashable>: View {
  @Binding package var chosen: Choice
  package let choices: [(Choice, String, String)]   /* the choice, its word, its help */
  /* each choice's word an SF Symbol's name, named for VoiceOver by its help without the shortcut */
  package var symbols = false
  package var dotted: Set<Choice> = []
  @State private var frames: [Choice: CGRect] = [:]
  @Environment(\.accessibilityReduceMotion) private var still
  @AppSetting(\.appColour, "GlassSwitch") private var colour
  package var body: some View {
    HStack(spacing: Frame.switchRim) {
      ForEach(choices, id: \.0) { c in
        Button { chosen = c.0 } label: {
          Group {
            if symbols { Image(systemName: c.1).accessibilityLabel(c.2.replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression)) }
            else { Text(c.1) }
          }
            .foregroundStyle(c.0 == chosen ? .primary : .secondary)
            .padding(.horizontal, Frame.switchInset).frame(height: Frame.switchSegment)
            .contentShape(Capsule())
          .overlay(alignment: .topTrailing) {
            if dotted.contains(c.0) { Circle().fill(colour.pen).frame(width: 6, height: 6).offset(x: -6, y: 3).allowsHitTesting(false) }
          }
        }
        .buttonStyle(.plain).help(c.2)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("switch")) } action: { frames[c.0] = $0 }
        .accessibilityAddTraits(c.0 == chosen ? .isSelected : [])
      }
    }
    .background(alignment: .topLeading) {
      if let f = frames[chosen] {
        Capsule().fill(.clear)
          .frame(width: f.width, height: f.height)
          .rimmedGlass(.regular.tint(colour.tone.opacity(0.4)), in: Capsule())
          .offset(x: f.minX, y: f.minY)
          .allowsHitTesting(false)
          .animation(.spring(duration: 0.3, bounce: still ? 0 : 0.2), value: chosen)
      }
    }
    .coordinateSpace(.named("switch"))
    .padding(Frame.switchRim)
    .appGlass(in: Capsule())
    #if os(macOS)
    .titleBarContent()
    #endif
  }
  package init(chosen: Binding<Choice>, choices: [(Choice, String, String)], symbols: Bool = false, dotted: Set<Choice> = []) {
    self._chosen = chosen
    self.choices = choices
    self.symbols = symbols
    self.dotted = dotted
  }
}
