/* the app's colour, each app its own so that the apps can be told apart; the frame's alone, a note's own marks keeping
   the bar's blue. */
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

enum AppColour: String, CaseIterable, Identifiable {
  case blue, lavender, pink, butter, mint, aqua, sky
  var id: String { rawValue }
  var name: String {
    switch self {
    case .blue: String(localized: "Blue", comment: "the app's colour"); case .lavender: String(localized: "Lavender"); case .pink: String(localized: "Pink")
    case .butter: String(localized: "Butter"); case .mint: String(localized: "Mint"); case .aqua: String(localized: "Aqua"); case .sky: String(localized: "Sky")
    }
  }

  static func chosen(_ key: String = "colour") -> AppColour { AppColour(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .blue }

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

  var tone: Color { Color(nsColor: toneNS) }
  var toneNS: NSColor { Self.rgb(spec.tone) }
  func pen(night: Bool) -> NSColor { Self.rgb(night ? spec.penNight : spec.pen) }
  var pen: Color { let s = self; return Color(nsColor: Self.dynamic { s.pen(night: $0) }) }
  func rows(night: Bool) -> NSColor { Self.rgb(spec.tone, night ? 0.32 : spec.rows) }
  var rows: Color { let s = self; return Color(nsColor: Self.dynamic { s.rows(night: $0) }) }
  /* for a layer (Proof's diff): the same colours and places as wash() */
  func washColours(night: Bool) -> [(NSColor, CGFloat)] {
    let s = spec
    return night ? zip(s.night, [(0.84, 0.0), (0.68, 0.6), (0.80, 1.0)]).map { (Self.rgb($0, CGFloat($1.0)), CGFloat($1.1)) }
                 : [(0.60, 0.0), (0.28, 0.6), (0.44, 1.0)].map { (Self.rgb(s.tone, CGFloat($0.0)), CGFloat($0.1)) }
  }
  func wash(night: Bool) -> [Gradient.Stop] {
    let s = spec
    return night
      ? zip(s.night, [(0.84, 0.0), (0.68, 0.6), (0.80, 1.0)]).map { .init(color: Color(nsColor: Self.rgb($0, CGFloat($1.0))), location: $1.1) }
      : [(0.60, 0.0), (0.28, 0.6), (0.44, 1.0)].map { .init(color: Color(nsColor: Self.rgb(s.tone, CGFloat($0.0))), location: $0.1) }
  }
}

/* set once at the window's root */
extension EnvironmentValues {
  @Entry var appColour: AppColour = .blue
}

struct ColourPicker: View {
  let title: LocalizedStringResource
  @Binding var colour: String
  var body: some View {
    let chosen = AppColour(rawValue: colour) ?? .blue
    LabeledContent(String(localized: title)) {
      VStack(alignment: .trailing, spacing: 2) {
        ColourDots(colour: $colour)
        Text(chosen.name).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
}

/* every button and bar on the app colour's glass, since clear glass has no identity and does not stand out on a white
   PDF; set once at the root of an app's views (TintedGlassRoot) and read through \.cardGlass */
extension EnvironmentValues {
  @Entry var cardGlass: Glass? = nil   // an app's own glass for its floating buttons; nil, the system's plain glass
  @Entry var onGlass: Glass? = nil   // a lit button's; nil, the system's prominent glass
}

/* the chrome's text marks: the desk's --rose, and a green made as it was, at the primary's contrast (5.6:1 by day,
   4.9:1 at night) */
enum TextMark {
  static let rose = AppColour.dynamic { AppColour.rgb($0 ? 0xf46293 : 0xb71a54) }
  static let green = AppColour.dynamic { AppColour.rgb($0 ? 0x2fae64 : 0x0a7038) }
}

enum TintedGlass {
  static let strength = 0.1, chosen = 0.4
  static func glass(_ c: AppColour) -> Glass { .regular.tint(c.tone.opacity(strength)) }
  static func chosenGlass(_ c: AppColour) -> Glass { .regular.tint(c.tone.opacity(chosen)) }
  /// a lone button that is on (the diff's link), as Capsule Slides' overview button; the chosen glass is a part's among others
  static func onGlass(_ c: AppColour) -> Glass { .regular.tint(c.tone) }
  static func tint(_ c: AppColour) -> NSColor { c.toneNS.withAlphaComponent(strength) }
}

/* on a card's glass, the app colour's glass under more of it reads poorly: what is pressed or typed in there takes
   white instead, a third as strong at night */
enum CardGlass {
  static let button = 0.2, field = 0.6
  static func white(_ strength: Double, _ scheme: ColorScheme) -> Glass {
    .regular.tint(.white.opacity(scheme == .dark ? strength / 3 : strength))
  }
}
extension View {
  /// The content of a card made of glass: its unlit buttons in CardGlass.button's white; a lit one keeps the app colour.
  func onCardGlass() -> some View { modifier(OnCardGlass()) }
  /// A field on a card's glass, in CardGlass.field's white: a capsule for one line, corners 8 for several.
  func cardField(lines: Bool = false) -> some View { modifier(CardField(lines: lines)) }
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
      content.glassEffect(glass, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    } else {
      content.glassEffect(glass, in: Capsule())
    }
  }
}

struct TintedGlassRoot: ViewModifier {
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  func body(content: Content) -> some View {
    let c = AppColour(rawValue: colour) ?? .blue
    content.environment(\.appColour, c).environment(\.cardGlass, TintedGlass.glass(c)).environment(\.onGlass, TintedGlass.onGlass(c))
  }
}

/* the app's colours as dots, the chosen one ringed in its pen (Settings, Welcome) */
struct ColourDots: View {
  @Binding var colour: String
  var size: CGFloat = 18, gap: CGFloat = 1
  var body: some View {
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
}

/* the blur between and under the cards, washed with the app's colour; the cards' tints lie over it. `over`: a second
   colour laid on it as far as `amount` says, 0 to 1 */
struct BarWash: View {
  var colour: AppColour? = nil   // nil, the window's (\.appColour)
  var over: AppColour? = nil
  var amount: Double = 0
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appColour) private var root
  var body: some View {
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
}
