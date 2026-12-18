/* the app's colour, each app its own so that the apps can be told apart; the frame's alone, a note's own marks keeping
   the bar's blue. */
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

package enum AppColour: String, CaseIterable, Identifiable {
  case blue, lavender, pink, butter, mint, aqua, sky
  package var id: String { rawValue }
  package var name: String {
    switch self {
    case .blue: String(localized: "Blue", comment: "the app's colour"); case .lavender: String(localized: "Lavender"); case .pink: String(localized: "Pink")
    case .butter: String(localized: "Butter"); case .mint: String(localized: "Mint"); case .aqua: String(localized: "Aqua"); case .sky: String(localized: "Sky")
    }
  }

  package static func chosen(_ key: String = "colour") -> AppColour { AppColour(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .blue }

  /* tone: its hue in OKLCH at a lightness set by hand, as a yellow at the blue's lightness is olive; night: the blue's
     lightness and chroma, the hue turned; pen: tokens.css's; rows: the blue's 22 %, more as the tone is lighter, by the
     square root of how much */
  private var spec: (tone: Int, night: [Int], pen: Int, penNight: Int, rows: CGFloat) {
    switch self {
    case .blue:     return (0x6f86dd, [0x3c4a8c, 0x282e5a, 0x323c78], 0x6f86dd, 0x6f86dd, 0.22)
    case .lavender: return (0x9478d7, [0x574185, 0x382a57, 0x483572], 0x5f3df5, 0x7f64f7, 0.22)
    case .pink:     return (0xe380a9, [0x7d3253, 0x512136, 0x6a2745], 0xf53d81, 0xf7649a, 0.249)
    case .butter:   return (0xeebb58, [0x6d4802, 0x482e00, 0x5b3b01], 0xc2780a, 0xf7d964, 0.311)
    case .mint:     return (0x6dc799, [0x00603d, 0x013f27, 0x005032], 0x089b45, 0x64f7a1, 0.269)
    case .aqua:     return (0x50bebe, [0x005656, 0x004040, 0x004c4c], 0x08968f, 0x64f7ef, 0.258)
    case .sky:      return (0x86beee, [0x025487, 0x063758, 0x004672], 0x2a88f4, 0x64a9f7, 0.281)
    }
  }

  fileprivate static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
  }
  fileprivate static func dynamic(_ make: @escaping (Bool) -> NSColor) -> NSColor {
    #if os(macOS)
    NSColor(name: nil) { a in make(a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) }
    #else
    NSColor { make($0.userInterfaceStyle == .dark) }
    #endif
  }

  package var tone: Color { Color(nsColor: toneNS) }
  package var toneNS: NSColor { Self.rgb(spec.tone) }
  package func pen(night: Bool) -> NSColor { Self.rgb(night ? spec.penNight : spec.pen) }
  package var pen: Color { let s = self; return Color(nsColor: Self.dynamic { s.pen(night: $0) }) }
  package func rows(night: Bool) -> NSColor { Self.rgb(spec.tone, night ? 0.32 : spec.rows) }
  package var rows: Color { let s = self; return Color(nsColor: Self.dynamic { s.rows(night: $0) }) }
  /* for a layer (Proof's diff): the same colours and places as wash() */
  package func washColours(night: Bool) -> [(NSColor, CGFloat)] {
    let s = spec
    return night ? zip(s.night, [(0.84, 0.0), (0.68, 0.6), (0.80, 1.0)]).map { (Self.rgb($0, CGFloat($1.0)), CGFloat($1.1)) }
                 : [(0.60, 0.0), (0.28, 0.6), (0.44, 1.0)].map { (Self.rgb(s.tone, CGFloat($0.0)), CGFloat($0.1)) }
  }
  package func wash(night: Bool) -> [Gradient.Stop] {
    let s = spec
    return night
      ? zip(s.night, [(0.84, 0.0), (0.68, 0.6), (0.80, 1.0)]).map { .init(color: Color(nsColor: Self.rgb($0, CGFloat($1.0))), location: $1.1) }
      : [(0.60, 0.0), (0.28, 0.6), (0.44, 1.0)].map { .init(color: Color(nsColor: Self.rgb(s.tone, CGFloat($0.0))), location: $0.1) }
  }
}

/* set once at the window's root */
extension EnvironmentValues {
  @Entry package var appColour: AppColour = .blue
  /// True below TintedGlassRoot, and in a host that sets the app's colour itself.
  @Entry package var appColourSet = false
}
/* the app's colour or glass as a frame part reads it. Unset, the part draws blue on plain glass, nearly right, so a
   window missing TintedGlassRoot is easily missed: a debug build stops at the read, naming the part; a release build
   draws the default. The flag, not the value: SwiftUI reads a key's old value as it sets a new one, so an unset value
   is read at the root too */
@propertyWrapper package struct AppSetting<Value>: DynamicProperty {
  @Environment(\.appColourSet) private var set
  @Environment private var value: Value
  private let part: String
  package init(_ key: KeyPath<EnvironmentValues, Value>, _ part: String) { _value = Environment(key); self.part = part }
  package var wrappedValue: Value { assert(set, "\(part) drawn with no TintedGlassRoot above it"); return value }
}

package struct ColourPicker: View {
  package let title: LocalizedStringResource
  @Binding package var colour: String
  package var body: some View {
    let chosen = AppColour(rawValue: colour) ?? .blue
    LabeledContent(String(localized: title)) {
      VStack(alignment: .trailing, spacing: 2) {
        ColourDots(colour: $colour)
        Text(chosen.name).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
  package init(title: LocalizedStringResource, colour: Binding<String>) { self.title = title; self._colour = colour }
}

/* the frame's glass, told apart by value (the blur draws each kind its own way) and made the system's only where glass
   is drawn: SwiftUI's Glass and its container, ids, transitions and unions are macOS 26's, and the apps run from 15 */
package struct FrameGlass: Equatable {
  package var isClear = false
  package var tint: Color? = nil
  package var isInteractive = false
  package static let regular = FrameGlass()
  package static let clear = FrameGlass(isClear: true)
  package func tint(_ c: Color?) -> FrameGlass { var g = self; g.tint = c; return g }
  package func interactive(_ on: Bool = true) -> FrameGlass { var g = self; g.isInteractive = on; return g }
  @available(macOS 26, iOS 26, *)
  package var system: Glass {
    var g: Glass = isClear ? .clear : .regular
    if let tint { g = g.tint(tint) }
    return isInteractive ? g.interactive() : g
  }
  package init(isClear: Bool = false, tint: Color? = nil, isInteractive: Bool = false) {
    self.isClear = isClear
    self.tint = tint
    self.isInteractive = isInteractive
  }
}
/// The system's glass container from 26; below it the content alone, which the blur needs no container for.
package struct GlassGroup<Content: View>: View {
  package var spacing: CGFloat? = nil
  @ViewBuilder package let content: () -> Content
  package var body: some View {
    if #available(macOS 26, iOS 26, *) { GlassEffectContainer(spacing: spacing) { content() } } else { content() }
  }
  package init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
    self.spacing = spacing
    self.content = content
  }
}
/// GlassEffectTransition's kinds
package enum GlassMotion { case materialize, matchedGeometry }
extension View {
  @ViewBuilder package func glassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
    if #available(macOS 26, iOS 26, *) { glassEffectID(id, in: namespace) } else { self }
  }
  @ViewBuilder package func glassTransition(_ motion: GlassMotion) -> some View {
    if #available(macOS 26, iOS 26, *) { glassEffectTransition(motion == .materialize ? .materialize : .matchedGeometry) } else { self }
  }
  @ViewBuilder package func glassUnion<ID: Hashable & Sendable>(id: ID, namespace: Namespace.ID) -> some View {
    if #available(macOS 26, iOS 26, *) { glassEffectUnion(id: id, namespace: namespace) } else { self }
  }
  /// macOS 26's bar, which content scrolls under with the system's edge effect; below it the older inset, without one
  /// the system's prominent glass button from 26, its prominent bordered one below
  @ViewBuilder package func prominentButton() -> some View {
    if #available(macOS 26, iOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
  }
  /// The system's glass from 26, nothing below it, where a view must be glass or nothing (the blur draws its own face)
  @ViewBuilder package func systemGlass<S: Shape>(_ glass: FrameGlass, in shape: S) -> some View {
    if #available(macOS 26, iOS 26, *) { glassEffect(glass.system, in: shape) } else { self }
  }
}

/* every button and bar on the app colour's glass, since clear glass has no identity and does not stand out on a white
   PDF; set once at the root of an app's views (TintedGlassRoot) and read through \.cardGlass */
extension EnvironmentValues {
  @Entry package var cardGlass: FrameGlass? = nil   // an app's own glass for its floating buttons; nil, the system's plain glass
  @Entry package var onGlass: FrameGlass? = nil   // a lit button's; nil, the system's prominent glass
}

/* the chrome's text marks: the desk's --rose, and a green made as it was, at the primary's contrast (5.6:1 by day,
   4.9:1 at night) */
package enum TextMark {
  package static let rose = AppColour.dynamic { AppColour.rgb($0 ? 0xf46293 : 0xb71a54) }
  package static let green = AppColour.dynamic { AppColour.rgb($0 ? 0x2fae64 : 0x0a7038) }
}

package enum TintedGlass {
  package static let strength = 0.1, chosen = 0.4
  package static func glass(_ c: AppColour) -> FrameGlass { .regular.tint(c.tone.opacity(strength)) }
  package static func chosenGlass(_ c: AppColour) -> FrameGlass { .regular.tint(c.tone.opacity(chosen)) }
  /// a lone button that is on (the diff's link), as Capsule Slides' overview button; the chosen glass is a part's among others
  package static func onGlass(_ c: AppColour) -> FrameGlass { .regular.tint(c.tone) }
  package static func tint(_ c: AppColour) -> NSColor { c.toneNS.withAlphaComponent(strength) }
}

/* on a card's glass, the app colour's glass under more of it reads poorly: what is pressed or typed in there takes
   white instead, a third as strong at night */
package enum CardGlass {
  package static let button = 0.2, field = 0.6
  package static func white(_ strength: Double, _ scheme: ColorScheme) -> FrameGlass {
    .regular.tint(.white.opacity(scheme == .dark ? strength / 3 : strength))
  }
}
/// A chosen row: glass on 27; under the blur the buttons' blur by day and the app colour's plate at night
package struct ChosenRowGlass<S: InsettableShape>: View {
  package let shape: S
  @Environment(\.drawsBlur) private var blur
  @Environment(\.colorScheme) private var scheme
  @AppSetting(\.appColour, "ChosenRowGlass") private var colour
  package var body: some View {
    if !blur { Color.clear.systemGlass(.regular, in: shape) }
    else if scheme == .dark { shape.fill(colour.rows) }
    else { BlurFace(shape: shape, glass: .regular) }
  }
}

/* macOS 26's glass reads the brightness of what is behind it and turns dark over a dark figure, light over a white
   page, in either appearance; 26 has no switch for it (Apple, developer forums thread 832808). On 26 the frame's glass
   is drawn as the system's blur instead, as macOS drew its translucent surfaces before Liquid Glass: the regular
   material, the glass's tint over it, a hairline edge, and under a floating card a popover's shadow. */
package enum Blur {
  package static let drawn: Bool = { if #available(macOS 27, *) { false } else { true } }()
}
#if os(macOS)
/* the frame's AppKit glass (the find bar, the full-screen pill); under the blur the buttons' face in its place, holding
   the same content, its tint the cards' (TintedGlass.strength) when one is given */
@MainActor package final class GlassBox: NSView {
  private let glass: NSView?   /* NSGlassEffectView, macOS 26's */
  private let face: FaceHost?
  package init(clear: Bool = false, blur: Bool = Blur.drawn) {
    if !blur, #available(macOS 26, *) { let g = NSGlassEffectView(); g.style = clear ? .clear : .regular; glass = g; face = nil }
    else { glass = nil; face = FaceHost(rootView: AnyView(EmptyView())) }
    super.init(frame: .zero)
    let base: NSView = glass ?? face!
    base.frame = bounds; base.autoresizingMask = [.width, .height]
    addSubview(base)
    draw()
  }
  package required init?(coder: NSCoder) { fatalError() }
  package var cornerRadius: CGFloat = 0 {
    didSet { if glass != nil { if #available(macOS 26, *) { (glass as? NSGlassEffectView)?.cornerRadius = cornerRadius } } else if cornerRadius != oldValue { draw() } }
  }
  package var tintColor: NSColor? {
    didSet { if glass != nil { if #available(macOS 26, *) { (glass as? NSGlassEffectView)?.tintColor = tintColor } } else if (tintColor == nil) != (oldValue == nil) { draw() } }
  }
  package var contentView: NSView? {
    didSet {
      if glass != nil { if #available(macOS 26, *) { (glass as? NSGlassEffectView)?.contentView = contentView }; return }
      oldValue?.removeFromSuperview()
      guard let v = contentView else { return }
      v.translatesAutoresizingMaskIntoConstraints = true
      v.frame = bounds; v.autoresizingMask = [.width, .height]
      addSubview(v)
    }
  }
  private func draw() {
    guard let face else { return }
    let c = AppColour.chosen()
    face.rootView = AnyView(BlurFace(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), glass: tintColor == nil ? .regular : TintedGlass.glass(c))
      .environment(\.appColour, c).environment(\.appColourSet, true))
  }
  private final class FaceHost: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
}
#endif
package struct BlurFace<S: InsettableShape>: View {
  package let shape: S
  package let glass: FrameGlass?   // nil: a joined group's face, in the app's tint
  package var piece = false   // a piece of a joined group, whose face the group draws: only a lit or chosen fill
  package var floating = false
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appColour) private var colour
  /* Glass is Equatable: the frame's few glasses are told apart by value, so every caller's glass keeps its meaning */
  private func `is`(_ g: FrameGlass) -> Bool { glass == g || glass == g.interactive() }
  package var body: some View {
    let night = scheme == .dark
    let lit = glass != nil && `is`(TintedGlass.onGlass(colour))
    let chosen = glass != nil && `is`(TintedGlass.chosenGlass(colour))
    let tinted = glass == nil || `is`(TintedGlass.glass(colour))
    let white = glass == nil ? nil : [CardGlass.button, CardGlass.field].first { `is`(CardGlass.white($0, scheme)) }
    ZStack {
      if lit { shape.fill(colour.tone) }
      else if piece { if chosen { shape.fill(colour.tone.opacity(TintedGlass.chosen)) } }
      else {
        shape.fill(.regularMaterial)
        if let white { shape.fill(.white.opacity(night ? white / 3 : white)) }
        shape.fill(colour.tone.opacity(chosen ? TintedGlass.chosen : tinted ? TintedGlass.strength : 0))
      }
      if !piece { shape.strokeBorder(Color.primary.opacity(night ? 0.2 : 0.14), lineWidth: 0.5) }
    }
    .compositingGroup()
    .shadow(color: .black.opacity(floating ? (night ? 0.45 : 0.18) : 0), radius: floating ? 14 : 0, y: floating ? 5 : 0)
    .allowsHitTesting(false)
  }
}
private struct GlassOrBlur<S: InsettableShape>: ViewModifier {
  let glass: FrameGlass, shape: S, floating: Bool
  @Environment(\.glassRimmed) private var alone
  @Environment(\.drawsBlur) private var blur
  func body(content: Content) -> some View {
    if blur {
      content.background(BlurFace(shape: shape, glass: glass, piece: !alone, floating: floating))
    } else {
      content.systemGlass(glass, in: shape)
    }
  }
}
private struct GroupFace: ViewModifier {
  @Environment(\.drawsBlur) private var blur
  func body(content: Content) -> some View {
    if blur {
      content.environment(\.glassRimmed, false).background(BlurFace(shape: Capsule(), glass: nil))
    } else {
      content.environment(\.glassRimmed, false)
    }
  }
}
extension EnvironmentValues {
  /// false inside a group of glass joined into one shape (glassEffectUnion), which takes one face round it (glassGroupRim)
  @Entry package var glassRimmed = true
  /// the blur in place of the glass: on 26 and before; set at a root to show it on 27
  @Entry package var drawsBlur = Blur.drawn
}
extension View {
  /// One face round a group of joined glass, the group's pieces left without their own; on the group's container.
  package func glassGroupRim() -> some View { modifier(GroupFace()) }
  /// The app's own glass (\.cardGlass, set at its root by TintedGlassRoot), the plain one where it sets none
  package func appGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, floating: Bool = false) -> some View {
    modifier(AppGlassFace(shape: shape, interactive: interactive, floating: floating))
  }
  /// glassEffect on 27; on 26 and before the blur in its place (Blur), `floating` with a shadow
  package func rimmedGlass<S: InsettableShape>(_ glass: FrameGlass = .regular, in shape: S, floating: Bool = false) -> some View {
    modifier(GlassOrBlur(glass: glass, shape: shape, floating: floating))
  }
}

extension View {
  /// The content of a card made of glass: its unlit buttons in CardGlass.button's white; a lit one keeps the app colour.
  package func onCardGlass() -> some View { modifier(OnCardGlass()) }
  /// A field on a card's glass, in CardGlass.field's white: a capsule for one line, corners 8 for several.
  package func cardField(lines: Bool = false) -> some View { modifier(CardField(lines: lines)) }
}
package struct OnCardGlass: ViewModifier {
  @Environment(\.colorScheme) private var scheme
  package func body(content: Content) -> some View { content.environment(\.cardGlass, CardGlass.white(CardGlass.button, scheme)) }
}
package struct CardField: ViewModifier {
  package let lines: Bool
  @Environment(\.colorScheme) private var scheme
  package func body(content: Content) -> some View {
    let glass = CardGlass.white(CardGlass.field, scheme)
    if lines {
      content.rimmedGlass(glass, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    } else {
      content.rimmedGlass(glass, in: Capsule())
    }
  }
}

package struct TintedGlassRoot: ViewModifier {
  @AppStorage private var colour: String
  private let fallback: AppColour
  /// `key`: the setting the colour is read from
  package init(key: String = "colour", fallback: AppColour = .blue) {
    _colour = AppStorage(wrappedValue: fallback.rawValue, key); self.fallback = fallback
  }
  package func body(content: Content) -> some View {
    let c = AppColour(rawValue: colour) ?? fallback
    content.environment(\.appColour, c).environment(\.appColourSet, true).environment(\.cardGlass, TintedGlass.glass(c)).environment(\.onGlass, TintedGlass.onGlass(c))
  }
}

/* the app's colours as dots, the chosen one ringed in its pen (Settings, Welcome) */
package struct ColourDots: View {
  @Binding package var colour: String
  package var size: CGFloat = 18, gap: CGFloat = 1
  package var body: some View {
    let chosen = AppColour(rawValue: colour) ?? .blue
    HStack(spacing: gap) {
      ForEach(AppColour.allCases) { c in
        Button { colour = c.rawValue } label: {
          Circle().fill(c.tone).overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
            .frame(width: size, height: size).padding(4)
            .overlay { if c == chosen { Circle().strokeBorder(c.pen, lineWidth: 2) } }
            .contentShape(Circle())
        }
        .buttonStyle(.plain).help(c.name).accessibilityLabel(c.name)
        .accessibilityAddTraits(c == chosen ? .isSelected : [])
      }
    }
  }
  package init(colour: Binding<String>, size: CGFloat = 18, gap: CGFloat = 1) {
    self._colour = colour
    self.size = size
    self.gap = gap
  }
}

/* the blur between and under the cards, washed with the app's colour; the cards' tints lie over it. `over`: a second
   colour laid on it as far as `amount` says, 0 to 1 */
package struct BarWash: View {
  package var colour: AppColour? = nil   // nil, the window's (\.appColour)
  package var over: AppColour? = nil
  package var amount: Double = 0
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appColour) private var root
  package var body: some View {
    let night = scheme == .dark
    ZStack {
      LinearGradient(stops: (colour ?? root).wash(night: night), startPoint: .topLeading, endPoint: .bottomTrailing)
      if let over {
        LinearGradient(stops: over.wash(night: night), startPoint: .topLeading, endPoint: .bottomTrailing)
          .opacity(min(1, max(0, amount)))
      }
    }
    .allowsHitTesting(false)
  }
  package init(colour: AppColour? = nil, over: AppColour? = nil, amount: Double = 0) {
    self.colour = colour
    self.over = over
    self.amount = amount
  }
}

private struct AppGlassFace<S: InsettableShape>: ViewModifier {
  let shape: S, interactive: Bool, floating: Bool
  @AppSetting(\.cardGlass, "appGlass") private var glass
  func body(content: Content) -> some View {
    let g = glass ?? .regular
    content.rimmedGlass(interactive ? g.interactive() : g, in: shape, floating: floating)
  }
}
