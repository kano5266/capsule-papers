/* Ask's light for the chat card (ChatCard.swift), copied from Slides' Agent.swift; Slides keeps its own copy */
import AppKit
import QuartzCore
import SwiftUI

/* a glow comes and goes as light does, as Apple's, not cut */
package struct GlowEntrance: ViewModifier {
  package let active: Bool
  package var grow: CGFloat = 0
  package var kind = 0
  @Environment(\.accessibilityReduceMotion) private var reduce
  package struct Look { package var opacity = 0.0; package var blur: CGFloat = 0; package var bright = 0.0; package var scale: CGFloat = 1 }
  package func body(content: Content) -> some View {
    content.keyframeAnimator(initialValue: Look(opacity: active ? 1 : 0), trigger: [active ? 1 : 0, kind]) { c, v in
      c.opacity(v.opacity).blur(radius: v.blur).brightness(v.bright).scaleEffect(v.scale)
    } keyframes: { _ in
      /* the keyframes builder takes no choice between tracks */
      let come = active, still = reduce
      KeyframeTrack(\.opacity) { MoveKeyframe(come ? 0 : 1); LinearKeyframe(come ? 1 : 0, duration: come ? (still ? 0.25 : 0.22) : (still ? 0.25 : 0.35)) }
      KeyframeTrack(\.blur) { MoveKeyframe(still || !come ? 0 : 16); CubicKeyframe(still || come ? 0 : 12, duration: come ? 0.6 : 0.35) }
      KeyframeTrack(\.bright) { MoveKeyframe(0); CubicKeyframe(still ? 0 : come ? 0.45 : 0.3, duration: come ? 0.18 : 0.12); CubicKeyframe(0, duration: come ? 0.5 : 0.23) }
      KeyframeTrack(\.scale) { MoveKeyframe(still || !come ? 1 : 1 + grow); SpringKeyframe(still ? 1 : come ? 1 : 1 + grow / 2, duration: come ? 0.6 : 0.35, spring: come ? .bouncy : .smooth) }
    }
  }
}

/* every glow drawn one way, a soft band and a fine line on its edge, only the colour and the motion telling them apart;
   one at a time, the most pressing for the person first. The coloured ones lifted a stop and cut at white in Display
   P3: by day a colour below the glass's own lightness reads as dirt on it. Not HDR: a glow in HDR holds the whole
   screen in HDR, the backlight raised and every window composited for it. The orange stays plain, as lifted and cut it
   turns yellow; the white too, as lifted it looked awful on a Studio Display. Only neighbouring hues, out and back, so
   no two grey where they blend */
package enum Glow: Int { case none, keys, picked, waiting, working }

/* drawn once and moved by Core Animation at 30 frames a second (Apple's range for a small slow motion, as smooth as 120
   to the eye): the app 0.1 % and WindowServer 2 % over no glow, where a TimelineView drawing it every frame at 120 Hz
   cost each app 35-55 % of a core idle and WindowServer 37 % more */
package struct AskLight: View {
  package let glow: Glow
  package var radius: CGFloat?   /* nil: a capsule */
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var last = Glow.none   /* so a glow going out fades in its own colour */
  package static let violet = Color(nsColor: NSColor(name: nil) { a in
    let h = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0xc79bff : 0xb06cff
    return NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
  })
  /* the system's orange */
  package static let waiting = Color(nsColor: NSColor(name: nil) { a in
    a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 1, green: 0.624, blue: 0.039, alpha: 1) : NSColor(srgbRed: 1, green: 0.584, blue: 0, alpha: 1)
  })
  package static func hex(_ h: Int) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
  /* beginning and ending on the colour, for a band without a seam */
  package static func tones(_ c: Color, _ toward: Color) -> [Color] { [c, c.mix(with: .white, by: 0.35), c, c.mix(with: toward, by: 0.2), c] }
  package var body: some View {
    AskRing(look: .init(glow: glow == .none ? last : glow, on: glow != .none, radius: radius, scheme: scheme, still: reduce))
      .modifier(GlowEntrance(active: glow != .none, grow: 0.35, kind: glow.rawValue))
      .onChange(of: glow, initial: true) { _, g in if g != .none { last = g } }
      .allowsHitTesting(false)
  }
  package static func colours(_ g: Glow, _ scheme: ColorScheme) -> [CGColor] {
    var env = EnvironmentValues()
    env.colorScheme = scheme
    let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, p3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    func cg(_ c: Color, lit: Bool) -> CGColor {
      let r = c.resolve(in: env), k: Float = lit ? 2 : 1, a = CGFloat(r.opacity)
      let linear = CGColor(colorSpace: space, components: [CGFloat(r.linearRed * k), CGFloat(r.linearGreen * k), CGFloat(r.linearBlue * k), a])!
      guard lit, let q = linear.converted(to: p3, intent: .defaultIntent, options: nil)?.components else { return linear }
      return CGColor(colorSpace: p3, components: q.prefix(3).map { min(1, max(0, $0)) } + [a])!
    }
    switch g {
    case .keys:
      let c: [Color] = scheme == .dark
        ? [.white, Color(red: 0.79, green: 0.83, blue: 1), .white, Color(red: 0.85, green: 0.81, blue: 1), .white]
        : [.white, Color(red: 0.87, green: 0.9, blue: 1), .white, Color(red: 0.91, green: 0.89, blue: 1), .white]
      return c.map { cg($0, lit: false) }
    case .picked: return tones(violet, .pink).map { cg($0, lit: true) }
    case .waiting: return tones(scheme == .dark ? hex(0xff9f0a) : hex(0xff9500), .yellow).map { cg($0, lit: false) }
    case .working, .none:
      let c = [0xff6b9a, 0xb67cff, 0x6aa2ff].map { cg(hex($0), lit: true) }
      return c + c.reversed().dropFirst()
    }
  }
  package init(glow: Glow, radius: CGFloat? = nil) { self.glow = glow; self.radius = radius }
}

package struct AskRing: NSViewRepresentable {
  package let look: AskRingView.Look
  package func makeNSView(context: Context) -> AskRingView { AskRingView() }
  package func updateNSView(_ v: AskRingView, context: Context) { v.show(look) }
}

package final class AskRingView: NSView {
  package struct Look: Equatable { package var glow: Glow; package var on: Bool; package var radius: CGFloat?; package var scheme: ColorScheme; package var still: Bool }
  package static let margin: CGFloat = 14   /* the soft band's reach outside the field */
  package static let drift = 6.0, turn = 4.0
  package static let rate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
  private let holder = CALayer(), shape = CALayer(), paint = CAGradientLayer()
  private var look: Look?
  private var drawn: (size: CGSize, scale: CGFloat, radius: CGFloat?)?
  private var laid: (look: Look, size: CGSize, scale: CGFloat, moving: Bool)?
  /* the motion's own clock, run only while it moves */
  private var moved: CFTimeInterval = 0, since: CFTimeInterval?
  private var watching: [NSObjectProtocol] = []

  package override var isFlipped: Bool { true }
  package init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = false
    holder.mask = shape
    holder.addSublayer(paint)
    layer?.addSublayer(holder)
  }
  package required init?(coder: NSCoder) { fatalError() }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  package func show(_ l: Look) { look = l; refresh() }
  package override func layout() { super.layout(); refresh() }
  package override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }
  package override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    watching.forEach(NotificationCenter.default.removeObserver)
    watching = []
    if window != nil {
      /* any window's: a popover's ring follows the window it hangs from */
      let c = NotificationCenter.default
      for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification,
                NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
        watching.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } })
      }
    }
    refresh()
  }

  private var moving: Bool {
    guard let look, look.on, !look.still, look.glow != .waiting, let window, NSApp.isActive,
          window.occlusionState.contains(.visible) else { return false }
    return window.isKeyWindow || window.isMainWindow || window.parent?.isKeyWindow == true
  }

  private func refresh() {
    guard let look, let window, bounds.width > 0, bounds.height > 0 else { return }
    let scale = window.backingScaleFactor, move = moving
    if let laid, laid.look == look, laid.size == bounds.size, laid.scale == scale, laid.moving == move { return }
    let now = CACurrentMediaTime()
    if let since { moved += now - since }
    since = move ? now : nil
    laid = (look, bounds.size, scale, move)

    let w = bounds.width, m = Self.margin
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    holder.frame = bounds.insetBy(dx: -m, dy: -m)
    shape.frame = holder.bounds
    shape.contentsScale = scale
    if drawn == nil || drawn!.size != bounds.size || drawn!.scale != scale || drawn!.radius != look.radius {
      shape.contents = Self.ring(size: bounds.size, radius: look.radius, scale: scale)
      drawn = (bounds.size, scale, look.radius)
    }
    paint.removeAllAnimations()
    paint.transform = CATransform3DIdentity
    let colours = AskLight.colours(look.glow, look.scheme)
    switch look.glow {
    case .keys, .picked:
      /* one layer five fields wide, the gradient its middle fifth, slid two fields every drift */
      let n = colours.count
      let inner: [Double] = (0..<n).map { i in 0.4 + 0.2 * Double(i) / Double(n - 1) }
      paint.type = .axial
      paint.startPoint = CGPoint(x: 0, y: 0.5)
      paint.endPoint = CGPoint(x: 1, y: 0.5)
      paint.colors = [colours[0]] + colours + [colours[n - 1]]
      paint.locations = ([0.0] + inner + [1.0]).map { NSNumber(value: $0) }
      paint.bounds = CGRect(x: 0, y: 0, width: 5 * w, height: holder.bounds.height)
      let x = { (shift: Double) in m + CGFloat(shift) * w + 0.5 * w }
      let f = (moved / Self.drift).truncatingRemainder(dividingBy: 1)
      paint.position = CGPoint(x: x(f * 2 - 1), y: holder.bounds.midY)
      if move { paint.add(Self.loop("position.x", from: x(-1), to: x(1), every: Self.drift, at: f), forKey: "drift") }
    case .waiting:
      paint.type = .axial
      paint.colors = [colours[colours.count - 1], colours[colours.count - 1]]
      paint.locations = nil
      paint.frame = holder.bounds
    case .working, .none:
      let d = hypot(holder.bounds.width, holder.bounds.height)
      paint.type = .conic
      paint.startPoint = CGPoint(x: 0.5, y: 0.5)
      paint.endPoint = CGPoint(x: 1, y: 0.5)
      paint.colors = colours
      paint.locations = nil
      paint.bounds = CGRect(x: 0, y: 0, width: d, height: d)
      paint.position = CGPoint(x: holder.bounds.midX, y: holder.bounds.midY)
      let f = (moved / Self.turn).truncatingRemainder(dividingBy: 1)
      paint.transform = CATransform3DMakeRotation(f * 2 * .pi, 0, 0, 1)
      if move { paint.add(Self.loop("transform.rotation.z", from: 0, to: 2 * Double.pi, every: Self.turn, at: f), forKey: "turn") }
    }
    CATransaction.commit()
  }

  /* `at`: the part of it already gone */
  private static func loop(_ key: String, from: Double, to: Double, every: Double, at f: Double) -> CABasicAnimation {
    let a = CABasicAnimation(keyPath: key)
    a.fromValue = from; a.toValue = to
    a.duration = every; a.repeatCount = .infinity; a.timeOffset = f * every
    a.timingFunction = CAMediaTimingFunction(name: .linear)
    a.preferredFrameRateRange = rate
    return a
  }

  private static func ring(size: CGSize, radius: CGFloat?, scale: CGFloat) -> CGImage? {
    func strokes<S: InsettableShape>(_ s: S) -> some View {
      ZStack { s.stroke(.white, lineWidth: 5).blur(radius: 3).opacity(0.7); s.strokeBorder(.white, lineWidth: 1.5) }
    }
    let view = Group { if let radius { strokes(RoundedRectangle(cornerRadius: radius)) } else { strokes(Capsule()) } }
      .frame(width: size.width, height: size.height).padding(margin)
    let r = ImageRenderer(content: view)
    r.scale = scale
    return r.cgImage
  }
}
