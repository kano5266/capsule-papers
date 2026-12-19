/* the app's colour, each app its own so that the apps can be told apart; the frame's alone, a note's own marks keeping
   the bar's blue. */
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

package enum AppColour: String, CaseIterable, Identifiable {
  case clear, blue, lavender, pink, butter, mint, aqua, sky
  package var id: String { rawValue }
  package var name: String {
    switch self {
    case .clear: String(localized: "colour.clear", defaultValue: "Clear", comment: "the app's colour: none, the glass untinted (not the verb)")
    case .blue: String(localized: "Blue", comment: "the app's colour"); case .lavender: String(localized: "Lavender"); case .pink: String(localized: "Pink")
    case .butter: String(localized: "Butter"); case .mint: String(localized: "Mint"); case .aqua: String(localized: "Aqua"); case .sky: String(localized: "Sky")
    }
  }

  /// The colours an app offers to choose: Clear only where the app adds it at launch
  package static var offered: [AppColour] = allCases.filter { $0 != .clear }
  package static func offeringClear() { offered = allCases }

  package static func chosen(_ key: String = "colour") -> AppColour { AppColour(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .blue }

  /* tone: its hue in OKLCH at a lightness set by hand, as a yellow at the blue's lightness is olive; night: the blue's
     lightness and chroma, the hue turned; pen: tokens.css's; rows: the blue's 22 %, more as the tone is lighter, by the
     square root of how much */
  private var spec: (tone: Int, night: [Int], pen: Int, penNight: Int, rows: CGFloat) {
    switch self {
    case .clear:    return (0x3a3a3c, [0x1c1c1e, 0x111113, 0x18181a], 0x1d1d1f, 0xf5f5f7, 0)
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

  package var tone: Color { self == .clear ? ClearAccent.shared.colour : Color(nsColor: toneNS) }
  /* clear: ClearAccent, by default the Mac's accent colour, which is the app's declared accent while the Mac's is Multicolor */
  package var toneNS: NSColor { self == .clear ? ClearAccent.shared.ns : Self.rgb(spec.tone) }
  #if os(macOS)
  static var accent: NSColor { .controlAccentColor }
  #else
  static var accent: NSColor { .tintColor }
  #endif
  package func pen(night: Bool) -> NSColor { self == .clear ? ClearAccent.shared.ns : Self.rgb(night ? spec.penNight : spec.pen) }
  package var pen: Color { let s = self; return s == .clear ? ClearAccent.shared.colour : Color(nsColor: Self.dynamic { s.pen(night: $0) }) }
  package func rows(night: Bool) -> NSColor {
    self == .clear ? ClearAccent.shared.ns.withAlphaComponent(night ? 0.32 : AppColour.blue.spec.rows) : Self.rgb(spec.tone, night ? 0.32 : spec.rows)
  }
  package var rows: Color {
    let s = self
    if s == .clear { _ = ClearAccent.shared.ns }   /* read here, in a body, so Observation redraws it at a change */
    return Color(nsColor: Self.dynamic { s.rows(night: $0) })
  }
  /* for a layer (Proof's diff): the same colours and places as wash() */
  package func washColours(night: Bool) -> [(NSColor, CGFloat)] {
    zip(night ? spec.night : [dayWash, dayWash, dayWash], zip(strengths(night: night), [0.0, 0.6, 1.0]))
      .map { (Self.rgb($0, CGFloat($1.0)), CGFloat($1.1)) }
  }
  package func wash(night: Bool) -> [Gradient.Stop] {
    washColours(night: night).map { .init(color: Color(nsColor: $0.0), location: $0.1) }
  }
  private func strengths(night: Bool) -> [Double] {
    night ? [0.84, 0.68, 0.80] : self == .clear ? [0.70, 0.50, 0.62] : [0.60, 0.28, 0.44]
  }
  private var dayWash: Int { self == .clear ? 0xffffff : spec.tone }
}

/* set once at the window's root */
extension EnvironmentValues {
  @Entry package var appColour: AppColour = .blue
  /// True below TintedGlassRoot, and in a host that sets the app's colour itself.
  @Entry var appColourSet = false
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
  let title: LocalizedStringResource
  @Binding var colour: String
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

/* the frame's glass, made the system's only where glass is drawn: SwiftUI's Glass and its container, ids, transitions
   and unions are macOS 26's, and the apps run from 15 */
package struct FrameGlass: Equatable {
  var isClear = false
  var tint: Color? = nil
  var isInteractive = false
  package static let regular = FrameGlass()
  package static let clear = FrameGlass(isClear: true)
  package func tint(_ c: Color?) -> FrameGlass { var g = self; g.tint = c; return g }
  package func interactive(_ on: Bool = true) -> FrameGlass { var g = self; g.isInteractive = on; return g }
  @available(macOS 26, iOS 26, *)
  var system: Glass {
    var g: Glass = isClear ? .clear : .regular
    if let tint { g = g.tint(tint) }
    return isInteractive ? g.interactive() : g
  }
  init(isClear: Bool = false, tint: Color? = nil, isInteractive: Bool = false) {
    self.isClear = isClear
    self.tint = tint
    self.isInteractive = isInteractive
  }
}
/// The system's glass container from 26; below it the content alone, which the blur needs no container for.
package struct GlassGroup<Content: View>: View {
  var spacing: CGFloat? = nil
  @ViewBuilder let content: () -> Content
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
  @ViewBuilder func systemGlass<S: Shape>(_ glass: FrameGlass, in shape: S) -> some View {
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

/// Clear's accent: the Mac's accent colour, or while set a colour of the app's, moved to over a quarter of a second;
/// every part of Clear that takes the accent reads it, the palette and the labels too. While Settings is the key window
/// it is the Mac's, as Settings' own controls are.
@Observable package final class ClearAccent {
  package static let shared = ClearAccent()
  static let seconds = 0.25
  @ObservationIgnored private var wanted: Color?
  @ObservationIgnored private var settingsKey = false
  #if os(macOS)
  @ObservationIgnored private var keyWatch: NSObjectProtocol?
  #endif
  private var set: Color?
  private var setNS: NSColor?
  private var progress = 1.0
  @ObservationIgnored private var from: (Color) -> Color = { $0 }
  @ObservationIgnored private var timer: Timer?

  private static var mac: Color { Color(nsColor: AppColour.accent) }
  /// part way from the last while it moves
  var colour: Color {
    let to = set ?? Self.mac
    return progress >= 1 ? to : from(Self.mac).mix(with: to, by: progress, in: .perceptual)
  }
  /// where it is going, for AppKit's parts
  var ns: NSColor { setNS ?? AppColour.accent }

  /// moves to c from wherever it is; nil, the Mac's accent
  package func move(to c: Color?) {
    wanted = c
    #if os(macOS)
    if keyWatch == nil {
      keyWatch = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] n in
        MainActor.assumeIsolated {
          guard let self, let w = n.object as? NSWindow else { return }
          self.settingsKey = SettingsWindow.holds(w)
          self.go(to: self.settingsKey ? nil : self.wanted)
        }
      }
    }
    #endif
    go(to: settingsKey ? nil : c)
  }
  private func go(to c: Color?) {
    guard c != set else { return }
    let was = (from, set, progress)
    from = { base in was.2 >= 1 ? was.1 ?? base : was.0(base).mix(with: was.1 ?? base, by: was.2, in: .perceptual) }
    set = c
    setNS = c.map { NSColor($0) }
    progress = 0
    let start = Date()
    timer?.invalidate()
    timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] t in
      guard let self else { return t.invalidate() }
      let x = min(1, Date().timeIntervalSince(start) / Self.seconds)
      self.progress = 1 - pow(1 - x, 3)
      if x >= 1 { t.invalidate(); self.timer = nil }
    }
    RunLoop.main.add(timer!, forMode: .common)
  }
}

package enum TintedGlass {
  package static let strength = 0.1, chosen = 0.4
  /// clear: the glass untinted
  static func strength(_ c: AppColour) -> Double { c == .clear ? 0 : strength }
  package static func glass(_ c: AppColour) -> FrameGlass { c == .clear ? .regular : .regular.tint(c.tone.opacity(strength)) }
  package static func chosenGlass(_ c: AppColour) -> FrameGlass { .regular.tint(c.tone.opacity(chosen)) }
  /// a lone button that is on (the diff's link), as Capsule Slides' overview button; the chosen glass is a part's among others
  package static func onGlass(_ c: AppColour) -> FrameGlass { .regular.tint(c.tone) }
  static func tint(_ c: AppColour) -> NSColor { c.toneNS.withAlphaComponent(strength(c)) }
}

/* on a card's glass, the app colour's glass under more of it reads poorly: what is pressed or typed in there takes
   white instead, a third as strong at night */
package enum CardGlass {
  package static let button = 0.2, field = 0.6
  static func white(_ strength: Double, _ scheme: ColorScheme) -> FrameGlass {
    .regular.tint(.white.opacity(scheme == .dark ? strength / 3 : strength))
  }
}
/// A chosen row: glass on 27; under the blur the buttons' blur by day and the app colour's plate at night
struct ChosenRowGlass<S: InsettableShape>: View {
  let shape: S
  @Environment(\.drawsBlur) private var blur
  @Environment(\.colorScheme) private var scheme
  @AppSetting(\.appColour, "ChosenRowGlass") private var colour
  #if os(macOS)
  @Environment(\.controlActiveState) private var state
  private var front: Bool { state == .key || state == .active }
  #else
  private let front = true
  #endif
  var body: some View {
    if colour == .clear && front {
      Color.clear.rimmedGlass(TintedGlass.chosenGlass(colour), in: shape)
    } else if !blur { Color.clear.systemGlass(.regular, in: shape) }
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
  required init?(coder: NSCoder) { fatalError() }
  package var cornerRadius: CGFloat = 0 {
    didSet { if glass != nil { if #available(macOS 26, *) { (glass as? NSGlassEffectView)?.cornerRadius = cornerRadius } } else if cornerRadius != oldValue { draw() } }
  }
  package var tintColor: NSColor? {
    didSet { if glass != nil { if #available(macOS 26, *) { (glass as? NSGlassEffectView)?.tintColor = tintColor } } else if tintColor != oldValue { draw() } }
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
    face.rootView = AnyView(BlurFace(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), glass: .regular.tint(tintColor.map { Color(nsColor: $0) })))
  }
  private final class FaceHost: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
}
#endif
package struct BlurFace<S: InsettableShape>: View {
  let shape: S
  let glass: FrameGlass?   // nil: a joined group's face, in the app's tint
  var piece = false   // a piece of a joined group, whose face the group draws: only a tint other than the group's
  var floating = false
  @Environment(\.self) private var environment
  package var body: some View {
    let night = environment.colorScheme == .dark
    let group = TintedGlass.glass(environment.appColour).tint
    let tint = glass == nil ? group : glass?.tint
    ZStack {
      if piece { if let tint, tint != group { shape.fill(tint) } }
      else {
        /* none under an opaque tint, where it would only thicken the tint's antialiased edge */
        if (tint?.resolve(in: environment).opacity ?? 0) < 1 { shape.fill(.regularMaterial) }
        if let tint { shape.fill(tint) }
        shape.strokeBorder(Color.primary.opacity(night ? 0.2 : 0.14), lineWidth: 0.5)
      }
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
struct OnCardGlass: ViewModifier {
  @Environment(\.colorScheme) private var scheme
  func body(content: Content) -> some View { content.environment(\.cardGlass, CardGlass.white(CardGlass.button, scheme)) }
}
struct CardField: ViewModifier {
  let lines: Bool
  @Environment(\.colorScheme) private var scheme
  func body(content: Content) -> some View {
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

/* Clear's colour for what a button does, on its glass only while the pointer is over it; in the other app colours the
   button keeps the app's glass */
package enum Meaning {
  case add, remove, done, cancel, star, edit
  var colour: Color {
    switch self { case .add, .done: .green; case .remove, .cancel: .red; case .star: .yellow; case .edit: .orange }
  }
  static let strength = 0.3
}
extension View {
  package func meaning(_ m: Meaning) -> some View { modifier(MeaningHover(meaning: m)) }
}
private struct MeaningHover: ViewModifier {
  let meaning: Meaning
  @Environment(\.appColour) private var colour
  @Environment(\.isEnabled) private var enabled
  @Environment(\.cardGlass) private var glass
  @State private var over = false
  func body(content: Content) -> some View {
    content
      .environment(\.cardGlass, colour == .clear && over && enabled ? .regular.tint(meaning.colour.opacity(Meaning.strength)) : glass)
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { over = h } }
  }
}

/* the app's colours as dots, the chosen one ringed in its pen (Settings, Welcome) */
package struct ColourDots: View {
  @Binding var colour: String
  var size: CGFloat = 18, gap: CGFloat = 1
  package var body: some View {
    let chosen = AppColour(rawValue: colour) ?? .blue
    HStack(spacing: gap) {
      ForEach(AppColour.offered) { c in
        Button { colour = c.rawValue } label: {
          Circle().fill(c == .clear ? AnyShapeStyle(LinearGradient(stops: [.init(color: .white, location: 0.5), .init(color: .black, location: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(c.tone))
            .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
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
  var colour: AppColour? = nil   // nil, the window's (\.appColour)
  var over: AppColour? = nil
  var amount: Double = 0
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
