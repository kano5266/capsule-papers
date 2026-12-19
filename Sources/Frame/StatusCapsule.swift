import AppKit
import SwiftUI

/* ---------- a status capsule: a line on glass at a card's foot ---------- Proof's page number, zoom and notes
   (PagePill), Papers' library work. Its look and how it comes, changes and goes; where it lies and how long it stays
   are its owner's. */
package enum StatusKind {
  case place, zoom, note
  /// A note that asks to be read, on the app's colour ("Built again · no changes": an edit that may not have taken).
  case attention
  case notice, warning, error
  /// Work under way: a spinner before the words.
  case working
}

/// The looks a kind may take.
package struct StatusStyle: Equatable {
  /// An attention note on the app's colour whole, its words white (true), or on the chosen glass's 40%.
  package var strong = true
  /// A notice's words: 0 the system's text colour, 1 white, 2 dark.
  package var noticeWords = 0
  /// A warning's and an error's glass: 1 the colour at 70%; 0 the colour whole and 2 the app's glass with the symbol
  /// alone in the colour.
  package var signalStrength = 1
}

/// `symbol` in place of the kind's own (a warning's triangle, an error's octagon); `trailing` buttons after the words,
/// each a caption's size (CardButton's.caption), the capsule's end concentric with theirs.
package struct StatusCapsule<Trailing: View>: View {
  let text: String
  let kind: StatusKind
  var style = StatusStyle()
  var symbol: String? = nil
  /// The words' change rolls as a counter's.
  var rolls = false
  var minWidth: CGFloat = 0
  /// Buttons after the words; nil, whether `trailing` is more than EmptyView.
  var buttons: Bool? = nil
  /// What the glass grows into above the line while `open`, its corners then a floating card's; nil, a capsule that
  /// never grows.
  var card: AnyView? = nil
  var open = false
  @ViewBuilder var trailing: () -> Trailing
  @Environment(\.cardGlass) private var glass
  @Environment(\.appColour) private var colour

  package var body: some View {
    let row = HStack(spacing: Frame.captionGap) { line; trailing() }
      .padding(.leading, Frame.capsuleInset(Frame.statusHeight))
      .padding(.trailing, buttons ?? (Trailing.self != EmptyView.self) ? (Frame.statusHeight - Frame.captionHeight) / 2 : Frame.capsuleInset(Frame.statusHeight))
      .frame(minWidth: minWidth, minHeight: Frame.statusHeight, maxHeight: Frame.statusHeight)
    if let card {
      VStack(spacing: 0) {
        card
          .frame(width: open ? nil : 0, height: open ? nil : 0, alignment: .bottom).clipped()
          .opacity(open ? 1 : 0)
          .padding([.top, .horizontal], open ? Frame.floatingInset : 0)
          .allowsHitTesting(open)
        row
      }
      .rimmedGlass(fill, in: RoundedRectangle(cornerRadius: open ? Frame.radius : Frame.statusHeight / 2, style: .continuous), floating: open)
    } else {
      row.rimmedGlass(fill, in: Capsule())
    }
  }
  private var line: some View {
    HStack(spacing: 5) {
      if kind == .working { ProgressView().controlSize(.small) }
      if let shown = symbol ?? ownSymbol { Image(systemName: shown).font(.system(size: 12, weight: .medium)).foregroundStyle(symbolStyle) }
      if kind == .place {
        RollingWords(text: text, rolls: rolls)
      } else {
        Text(text)
          .font(statusWords)
          .contentTransition(.opacity)
          .lineLimit(1).fixedSize()
      }
    }
    .foregroundStyle(words)
  }
  private var fill: FrameGlass {
    switch kind {
    case .attention: style.strong ? TintedGlass.onGlass(colour) : TintedGlass.chosenGlass(colour)
    case .notice: .regular.tint(colour.tone.opacity(0.7))
    case .warning, .error:
      style.signalStrength == 2 ? glass ?? .regular : .regular.tint(signal.opacity(style.signalStrength == 1 ? 0.7 : 1))
    default: glass ?? .regular
    }
  }
  private var words: AnyShapeStyle {
    switch kind {
    case .attention where style.strong: AnyShapeStyle(.white)
    case .notice: [AnyShapeStyle(.primary), AnyShapeStyle(.white), AnyShapeStyle(.black.opacity(0.86))][min(2, max(0, style.noticeWords))]
    case .warning where style.signalStrength != 2: AnyShapeStyle(.black.opacity(0.86))
    case .error where style.signalStrength != 2: AnyShapeStyle(.white)
    default: AnyShapeStyle(.primary)
    }
  }
  private var signal: Color { Color(nsColor: kind == .error ? .systemRed : .systemYellow) }
  private var symbolStyle: AnyShapeStyle { style.signalStrength == 2 ? AnyShapeStyle(signal) : words }
  private var ownSymbol: String? { kind == .warning ? "exclamationmark.triangle.fill" : kind == .error ? "xmark.octagon.fill" : nil }
  package init(text: String, kind: StatusKind, style: StatusStyle = StatusStyle(), symbol: String? = nil, rolls: Bool = false, minWidth: CGFloat = 0, buttons: Bool? = nil, card: AnyView? = nil, open: Bool = false, @ViewBuilder trailing: @escaping () -> Trailing) {
    self.card = card
    self.open = open
    self.text = text
    self.kind = kind
    self.style = style
    self.symbol = symbol
    self.rolls = rolls
    self.minWidth = minWidth
    self.buttons = buttons
    self.trailing = trailing
  }
}
extension StatusCapsule where Trailing == EmptyView {
  package init(text: String, kind: StatusKind, style: StatusStyle = StatusStyle(), symbol: String? = nil, rolls: Bool = false, minWidth: CGFloat = 0) {
    self.init(text: text, kind: kind, style: style, symbol: symbol, rolls: rolls, minWidth: minWidth) { EmptyView() }
  }
}

/// A button after the capsule's words, a caption's size (CardButton's.caption).
package struct StatusButton {
  var symbol: String? = nil
  var title: LocalizedStringResource? = nil
  let help: LocalizedStringResource
  package let action: () -> Void
  package init(symbol: String? = nil, title: LocalizedStringResource? = nil, help: LocalizedStringResource, action: @escaping () -> Void) {
    self.symbol = symbol
    self.title = title
    self.help = help
    self.action = action
  }
}
/// What the capsule says. Two are the same when they show the same: the buttons' actions are not compared.
package struct StatusLine: Equatable {
  var text: String
  package var kind: StatusKind
  var symbol: String? = nil
  package var buttons: [StatusButton] = []
  package static func == (a: StatusLine, b: StatusLine) -> Bool {
    a.text == b.text && a.kind == b.kind && a.symbol == b.symbol
      && a.buttons.map { [$0.symbol ?? "", $0.title?.key ?? "", $0.help.key] } == b.buttons.map { [$0.symbol ?? "", $0.title?.key ?? "", $0.help.key] }
  }
  package init(text: String, kind: StatusKind, symbol: String? = nil, buttons: [StatusButton] = []) {
    self.text = text
    self.kind = kind
    self.symbol = symbol
    self.buttons = buttons
  }
}
private let statusWords = Font.body.weight(.semibold).monospacedDigit()

/* The page number rolls by moving whole characters, never through numericText: numericText draws each frame of its roll
   on the CPU, the main thread waiting on the window server before each drawing, and on macOS 26 a page number changing
   several times a second stalled the scroll for 100 to 250 ms at a time. */
private struct RollingWords: View {
  let text: String
  let rolls: Bool
  private struct Glyph: Identifiable {
    let id: String
    let character: Character
  }
  private var glyphs: [Glyph] {
    let characters = Array(text)
    return characters.indices.map { i in Glyph(id: "\(characters.count - 1 - i)\(characters[i])", character: characters[i]) }
  }
  var body: some View {
    HStack(spacing: 0) {
      ForEach(glyphs) { g in
        Text(String(g.character))
          .transition(rolls ? .asymmetric(insertion: .offset(y: Self.rise).combined(with: .opacity),
                                          removal: .offset(y: -Self.rise).combined(with: .opacity)) : .opacity)
      }
    }
    .font(statusWords)
    .lineLimit(1).fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(text)
  }
  private static let rise: CGFloat = 8
}

/// How a capsule already shown takes a change: its words cross-fading, rolling as a counter's (a page to the next; from
/// another kind, a cross-fade), or at once (a zoom following the fingers).
package enum StatusChange { case crossFade, roll, cut }

@MainActor package final class StatusCapsuleModel: ObservableObject {
  @Published package var on = false
  @Published package var line = StatusLine(text: "", kind: .place)
  @Published package var style = StatusStyle()
  @Published var rolls = false
  @Published package var alignment = Alignment.bottom
  @Published var blur = Blur.drawn
  /// Grown into `card`.
  @Published var open = false
  @Published var card: AnyView?
  var minWidth: CGFloat = 0
  package var text: String { line.text }
  package var kind: StatusKind { line.kind }
}

/// How a status capsule comes and goes. The two are different capsules, each with its own motion.
package enum StatusMotion {
  /// The reader's page and zoom (Proof's PagePill): at once in, out by fading the view's own alpha, glass and words
  /// together (SwiftUI's opacity on the glass leaves the glass on the screen); it stays in place while hidden, so its
  /// glass is never made again. The frame's Materialize is too loud for a page number.
  case place
  /// A notice of the library's work: materializing in and out, as the frame's other glass.
  case notice
}

/* the capsule in AppKit, in a room the capsule's height and `margin` round it; a change while shown reshapes the same
   glass */
open class StatusCapsuleHost: NSView {
  /// The room round the capsule inside the view, for the glass's edge.
  package static let margin: CGFloat = 10
  package static let reshapeSeconds = 0.25, fadeSeconds = 0.3
  let motion: StatusMotion
  package let model = StatusCapsuleModel()
  /// How many times slower its motion runs (a trial's, to see it frame by frame).
  package var slow = 1.0
  /// Its buttons take clicks; elsewhere, and with `clicks` false, a click goes through to what lies under it.
  private let clicks: Bool
  /// It grows into a card, and `dismiss` is told when a click elsewhere in the window or Esc shrinks it, or a new line
  /// does.
  let grows: Bool
  var dismiss: () -> Void = {}
  private var monitor: Any?
  /// Where the glass and each of its buttons lie, from the view's top left.
  package private(set) var glass = CGRect.zero
  private(set) var buttons: [Int: CGRect] = [:]
  private lazy var host: NSHostingView<ModifiedContent<StatusCapsuleRoot, TintedGlassRoot>> = {
    let h = NSHostingView(rootView: StatusCapsuleRoot(model: model, motion: motion, grows: grows, placed: { [weak self] i, r in if let i { self?.buttons[i] = r } else { self?.glass = r } }).modifier(TintedGlassRoot()))
    h.sizingOptions = []; h.safeAreaRegions = []
    return h
  }()

  /// `alignment`: where in its room the capsule sits.
  package init(_ motion: StatusMotion, alignment: Alignment = .bottom, minWidth: CGFloat = 0, clicks: Bool = false, grows: Bool = false) {
    self.motion = motion; self.clicks = clicks; self.grows = grows
    super.init(frame: .zero)
    model.alignment = alignment; model.minWidth = minWidth
    host.frame = bounds; host.autoresizingMask = [.width, .height]
    addSubview(host)
    if motion == .place { alphaValue = 0 }
  }
  public required init?(coder: NSCoder) { fatalError("the capsule is made in code") }
  deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
  public override func hitTest(_ p: NSPoint) -> NSView? {
    guard clicks, model.on, let superview else { return nil }
    return glass.contains(flipped(convert(p, from: superview))) ? super.hitTest(p) : nil
  }

  package var isShown: Bool { model.on }
  private var morph: Animation { .smooth(duration: Self.reshapeSeconds * slow) }
  /// `line` shown, or, while one shows, the glass reshaped to it; grown, it shrinks back with the change.
  package func show(_ line: StatusLine, change: StatusChange = .crossFade) {
    let wasOpen = model.open
    if model.on {
      switch change {
      case .cut:
        var t = Transaction(animation: nil); t.disablesAnimations = true
        withTransaction(t) { model.rolls = false; model.line = line; model.open = false }
      case .roll, .crossFade:
        model.rolls = change == .roll && line.kind == model.kind
        withAnimation(morph) { model.line = line; model.open = false }
      }
    } else {
      var t = Transaction(animation: nil); t.disablesAnimations = true
      switch motion {
      case .place:
        withTransaction(t) { model.line = line; model.open = false; model.on = true }
        NSAnimationContext.runAnimationGroup { c in c.duration = 0; animator().alphaValue = 1 }   // a fade under way stopped
      case .notice:
        withTransaction(t) { model.rolls = false; model.line = line; model.open = false }
        withAnimation(glass(true)) { model.on = true }
      }
    }
    if wasOpen { listen(false); dismiss() }
  }
  /// Gone, fading or materializing out by its motion, or at once; grown, it is gone grown.
  open func close(animated: Bool = true) {
    guard model.on else { return }
    listen(false)
    if motion == .place {
      model.on = false
      NSAnimationContext.runAnimationGroup { c in
        c.duration = animated && window != nil ? Self.fadeSeconds * slow : 0
        animator().alphaValue = 0
      } completionHandler: { [weak self] in self?.settle() }
    } else if animated && window != nil {
      withAnimation(glass(false)) { model.on = false } completion: { [weak self] in self?.settle() }
    } else {
      var t = Transaction(animation: nil); t.disablesAnimations = true
      withTransaction(t) { model.on = false }
      settle()
    }
  }
  private func glass(_ on: Bool) -> Animation { Frame.glassMotion(on).speed(1 / slow) }
  /* once gone, the card it had grown into is put away, so it comes back as a line */
  private func settle() {
    guard !model.on, model.open else { return }
    var t = Transaction(animation: nil); t.disablesAnimations = true
    withTransaction(t) { model.open = false }
  }
  /// Grown into `card`, or shrunk back to the line.
  func grow(_ open: Bool, card: AnyView? = nil) {
    guard grows, model.on, open != model.open else { return }
    if open, let card { model.card = card }
    withAnimation(morph) { model.open = open }
    listen(open)
  }

  /* while grown, a click elsewhere in the window or Esc shrinks it and does nothing more, as outside a menu */
  private func listen(_ on: Bool) {
    if on, monitor == nil {
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
        guard let self, e.window === self.window else { return e }
        if e.type == .keyDown && e.keyCode != 53 { return e }
        if e.type != .keyDown, self.glass.contains(self.flipped(self.convert(e.locationInWindow, from: nil))) { return e }
        self.grow(false)
        self.dismiss()
        return nil
      }
    } else if !on, let m = monitor {
      NSEvent.removeMonitor(m); monitor = nil
    }
  }
  private func flipped(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y) }
}

private struct Materializes: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    if on { content.glassTransition(.materialize) } else { content }
  }
}

struct StatusCapsuleRoot: View {
  @ObservedObject var model: StatusCapsuleModel
  let motion: StatusMotion
  let grows: Bool
  /// Where the glass (nil) or a button (its index) lies in the root, the host's whole.
  let placed: (Int?, CGRect) -> Void
  static let space = "StatusCapsuleRoot"
  var body: some View {
    let line = model.line
    GlassGroup(spacing: 0) {
      ZStack(alignment: model.alignment) {
        Color.clear
        if (model.on || motion == .place) && !line.text.isEmpty {
          StatusCapsule(text: line.text, kind: line.kind, style: model.style, symbol: line.symbol, rolls: model.rolls,
                        minWidth: model.minWidth, buttons: !line.buttons.isEmpty,
                        card: grows ? model.card ?? AnyView(EmptyView()) : nil, open: model.open) {
            ForEach(line.buttons.indices, id: \.self) { i in
              let b = line.buttons[i]
              CardButton(symbol: b.symbol, title: b.title, help: b.help, size: .caption, action: b.action)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(StatusCapsuleRoot.space)) }) { placed(i, $0) }
            }
          }
          .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(StatusCapsuleRoot.space)) }) { placed(nil, $0) }
          .modifier(Materializes(on: motion == .notice))
        }
      }
      .padding(StatusCapsuleHost.margin)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .ignoresSafeArea()
    .coordinateSpace(.named(Self.space))
    .environment(\.drawsBlur, model.blur)
  }
}

/// The capsule in a SwiftUI view: `line` shown, changed by `change`, or, nil, faded out. Its room is the capsule's
/// height and StatusCapsuleHost.margin round it; with a `card`, as tall as the card grown above it. `open` grows it
/// into `card`, and `dismiss` is told when it shrinks back on its own (a click elsewhere, Esc, a new line).
package struct StatusCapsuleSlot: NSViewRepresentable {
  let motion: StatusMotion
  let line: StatusLine?
  var change: StatusChange = .crossFade
  var alignment = Alignment.bottom
  var slow = 1.0
  var card: AnyView? = nil
  var open = false
  var dismiss: () -> Void = {}
  package func makeNSView(context: Context) -> StatusCapsuleHost { StatusCapsuleHost(motion, alignment: alignment, clicks: true, grows: card != nil) }
  /* the host's own SwiftUI is changed after this update: a change made inside it, as the window's view is updated, is
     drawn with no animation */
  package func updateNSView(_ v: StatusCapsuleHost, context: Context) {
    let blur = context.environment.drawsBlur
    DispatchQueue.main.async {
      v.slow = slow
      v.dismiss = dismiss
      if v.model.blur != blur { v.model.blur = blur }
      if let line {
        if !v.isShown || line != v.model.line { v.show(line, change: change) }
        if open != v.model.open { v.grow(open, card: card) }
      } else {
        v.close()
      }
    }
  }
  package init(_ motion: StatusMotion, line: StatusLine?, change: StatusChange = .crossFade, alignment: Alignment = Alignment.bottom, slow: Double = 1.0,
               card: AnyView? = nil, open: Bool = false, dismiss: @escaping () -> Void = {}) {
    self.motion = motion
    self.line = line
    self.change = change
    self.alignment = alignment
    self.slow = slow
    self.card = card
    self.open = open
    self.dismiss = dismiss
  }
}
