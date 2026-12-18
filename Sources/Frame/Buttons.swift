import SwiftUI

extension EnvironmentValues {
  @Entry package var buttonSize = ButtonSize()
}

package struct ButtonSize: Equatable {
  package var size: CGFloat = Frame.button
  package var symbol: CGFloat? = nil   // nil, the button's own
  package var weight: Font.Weight = .regular
  /* at the window's own level, the Mac's 36 with symbols of 15, as in Finder's toolbar */
  package static let window = ButtonSize(size: 36, symbol: 15)
  package init(size: CGFloat = Frame.button, symbol: CGFloat? = nil, weight: Font.Weight = .regular) {
    self.size = size
    self.symbol = symbol
    self.weight = weight
  }
}

/* a plain button on glass of our drawing, not Apple's glass button, which takes no tint of an app's glass and cannot be
   joined to other glass and morph with it */
package struct CardButton: View {
  package var symbol: String? = nil
  package var title: LocalizedStringResource? = nil
  package var trailing: String? = nil   // a symbol after the title
  package let help: LocalizedStringResource
  package var name: LocalizedStringResource? = nil
  package var tint: Color? = nil
  /// A field's own part (its close, its clear): the symbol and the hover's disc smaller, the button's room kept.
  package var inField = false
  /// .small for a button set in a line of words: Frame.smallButton tall, not the place's button size;.caption beside a
  /// floating card's caption, its height, inset and type
  package var size = Size.standard
  package enum Size { case standard, small, caption }
  package var lit = false
  package var mark = false   // a filled mark (a field's clear), which the hover's disc would ring: the mark darker instead
  @State private var over = false
  @AppSetting(\.cardGlass, "CardButton") private var glass
  @AppSetting(\.onGlass, "CardButton") private var chosen
  @Environment(\.buttonSize) private var buttonSize
  @Environment(\.appearsActive) private var active
  package let action: () -> Void
  package var body: some View {
    Button(action: action) {
      /* white while lit, as the system's prominent glass draws it; in a window not in use the glass's tint drops */
      Group {
        if let tint { face.foregroundStyle(mark && over ? Color.primary.opacity(0.7) : tint) } else if lit && active { face.foregroundStyle(.white) } else { face }
      }
    }
    .modifier(GlassButtonLook(round: true, lit: lit, small: inField, pad: false, glass: nil, fills: !mark)).help(Text(help))
    .onHover { over = $0 }
    .animation(.easeInOut(duration: 0.2), value: lit)
    .titleBarContent()
  }
  @ViewBuilder private var face: some View {
    if let title {
      HStack(spacing: 4) {
        Text(title)
        if let trailing { Image(systemName: trailing).font(.system(size: 9, weight: .bold)) }
      }
      .modifier(CaptionType(on: size == .caption))
      .padding(.horizontal, size == .caption ? Frame.captionInset : Frame.capsuleInset(height)).frame(height: height).contentShape(Capsule())
    } else { label.modifier(Round(size: height)) }
  }
  /* a caption's type; the other sizes keep the font the place sets */
  private struct CaptionType: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.font(.subheadline.weight(.semibold)) } else { content } }
  }
  private var height: CGFloat { size == .small ? Frame.smallButton : size == .caption ? Frame.captionHeight : buttonSize.size }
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
      if small { content.font(.subheadline.weight(.semibold)) } else if let size { content.font(.system(size: size, weight: weight)) } else { content }
    }
  }
  private var label: some View {
    Label(name.map { String(localized: $0) } ?? String(localized: help).replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression), systemImage: symbol ?? "circle")
      .labelStyle(.iconOnly).modifier(SymbolSize(size: size == .caption ? Frame.captionSymbol : buttonSize.symbol, weight: size == .caption ? .semibold : buttonSize.weight, small: inField)).frame(width: height - 8, height: height - 8)
  }
  package init(symbol: String? = nil, title: LocalizedStringResource? = nil, trailing: String? = nil, help: LocalizedStringResource, name: LocalizedStringResource? = nil, tint: Color? = nil, inField: Bool = false, size: Size = Size.standard, lit: Bool = false, mark: Bool = false, action: @escaping () -> Void) {
    self.symbol = symbol
    self.title = title
    self.trailing = trailing
    self.help = help
    self.name = name
    self.tint = tint
    self.inField = inField
    self.size = size
    self.lit = lit
    self.mark = mark
    self.action = action
  }
}

/* CardButton's look on any button (a ShareLink, a menu, a Button with a label of its own). Apple's glass button ignores
   the tint of a glass it is given and cannot be joined to other glass and keep its clicks (GlassDrop). The glass is a
   capsule, a circle at 36 by 36: a circle's glass did not morph with a field's capsule. The label is padded as Apple's
   glass button pads it, so a label sized for that button keeps its size */
package enum CardButtonShape { case round, words }
extension View {
  /// `.words` for a label of words, a capsule padded 12 at its sides; `glass` in place of the app's.
  package func cardButtonLook(_ shape: CardButtonShape = .round, lit: Bool = false, glass: FrameGlass? = nil) -> some View {
    modifier(GlassButtonLook(round: shape == .round, lit: lit, small: false, pad: true, glass: glass, fills: true))
  }
}
private struct GlassButtonLook: ViewModifier {
  let round: Bool, lit: Bool, small: Bool, pad: Bool
  let glass: FrameGlass?
  var fills = true
  @AppSetting(\.cardGlass, "cardButtonLook") private var appGlass
  @AppSetting(\.onGlass, "cardButtonLook") private var chosen
  @AppSetting(\.appColour, "cardButtonLook") private var colour
  @Environment(\.isEnabled) private var enabled
  @State private var over = false
  func body(content: Content) -> some View {
    let base = glass ?? appGlass ?? .regular
    content
      .buttonStyle(CardFill(over: over, diameter: small ? 22 : nil, fills: fills, pad: pad ? EdgeInsets(top: 4, leading: round ? 4 : 12, bottom: 4, trailing: round ? 4 : 12) : EdgeInsets()))
      .opacity(enabled ? 1 : Frame.disabledLabel)
      .onHover { over = $0 }
      .rimmedGlass((lit ? chosen ?? .regular.tint(colour.tone) : base).interactive(), in: Capsule())
  }
}

/* `pad`: room round the label, which then takes the click there too */
private struct CardFill: ButtonStyle {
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
package struct CardPart<Label: View>: View {
  package var lit = false
  package var litFill: Color = .accentColor
  package var hovers = true
  package let help: LocalizedStringResource
  package let action: () -> Void
  @ViewBuilder package let label: () -> Label
  @State private var over = false
  @Environment(\.appearsActive) private var active   /* faded in a window not in front, as the system's buttons */
  package var body: some View {
    Button(action: action) { label().foregroundStyle(active ? (lit ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary)) : AnyShapeStyle(.tertiary)).contentShape(Capsule()) }
      .buttonStyle(CardFill(over: over && hovers, inset: 0, lit: lit && active ? litFill : nil)).onHover { over = $0 }.help(Text(help))
  }
  package init(lit: Bool = false, litFill: Color = .accentColor, hovers: Bool = true, help: LocalizedStringResource, action: @escaping () -> Void, @ViewBuilder label: @escaping () -> Label) {
    self.lit = lit
    self.litFill = litFill
    self.hovers = hovers
    self.help = help
    self.action = action
    self.label = label
  }
}
