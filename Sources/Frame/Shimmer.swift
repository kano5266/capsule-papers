/* words with a light passing across them while the agent works on them, drawn as Ask's light is: the words in ink kept
   as a picture under a mask Core Animation slides, none of the app's code running while it moves. Its phase the wall
   clock's, so two shimmers on screen pass together */
import AppKit
import SwiftUI

package struct ShimmerText: View {
  package let text: String
  package var lines = 1
  package var truncation: Text.TruncationMode = .tail
  package var digits = false
  @Environment(\.font) private var font
  @Environment(\.colorScheme) private var scheme
  @Environment(\.displayScale) private var scale
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var size: CGSize = .zero

  private func words(_ t: String) -> Text { digits ? Text(t).monospacedDigit() : Text(t) }
  package var body: some View {
    if reduce {
      words(text).lineLimit(lines).truncationMode(truncation)
    } else {
      words(text).lineLimit(lines).truncationMode(truncation).foregroundStyle(.secondary)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay {
          if size.width > 0 {
            ShimmerBand(key: "\(text)|\(size)|\(scheme)|\(scale)|\(String(describing: font))|\(lines)") { picture() }
              .allowsHitTesting(false)
          }
        }
    }
  }
  private func picture() -> CGImage? {
    let r = ImageRenderer(content: words(text).font(font).lineLimit(lines).truncationMode(truncation).foregroundStyle(.primary)
      .frame(width: size.width, height: size.height, alignment: .topLeading)
      .environment(\.colorScheme, scheme))
    r.scale = scale
    return r.cgImage
  }
  package init(text: String, lines: Int = 1, truncation: Text.TruncationMode = .tail, digits: Bool = false) {
    self.text = text
    self.lines = lines
    self.truncation = truncation
    self.digits = digits
  }
}

package struct ShimmerBand: NSViewRepresentable {
  package let key: String
  package let make: () -> CGImage?
  package func makeNSView(context: Context) -> ShimmerView { ShimmerView() }
  package func updateNSView(_ v: ShimmerView, context: Context) { v.show(key: key, make: make) }
}

package final class ShimmerView: NSView {
  package static let every = 2.2
  package static let rate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
  private let words = CALayer(), band = CAGradientLayer()
  private var key: String?
  private var laid: (size: CGSize, moving: Bool)?
  private var watching: [NSObjectProtocol] = []

  package init() {
    super.init(frame: .zero)
    wantsLayer = true
    words.contentsGravity = .resize
    band.startPoint = CGPoint(x: 0, y: 0.5); band.endPoint = CGPoint(x: 1, y: 0.5)
    band.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
    band.locations = [0, 0.5, 1]
    words.mask = band
    layer?.addSublayer(words)
  }
  package required init?(coder: NSCoder) { fatalError() }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  package func show(key: String, make: () -> CGImage?) {
    if key != self.key { self.key = key; words.contents = make() }
    refresh()
  }
  package override func layout() { super.layout(); refresh() }
  package override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }
  package override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    watching.forEach(NotificationCenter.default.removeObserver)
    watching = []
    if window != nil {
      let c = NotificationCenter.default
      for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification,
                NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
        watching.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } })
      }
    }
    refresh()
  }

  /* as Ask's light */
  private var moving: Bool {
    if ProcessInfo.processInfo.environment["CAPSULE_SHIMMER_ALWAYS"] != nil { return window != nil }   /* a trial's capture */
    guard let window, NSApp.isActive, window.occlusionState.contains(.visible) else { return false }
    return window.isKeyWindow || window.isMainWindow || window.parent?.isKeyWindow == true
  }

  private func refresh() {
    guard window != nil, bounds.width > 0, bounds.height > 0 else { return }
    let move = moving
    if let laid, laid.size == bounds.size, laid.moving == move { return }
    laid = (bounds.size, move)
    let w = bounds.width, bw = max(36, 0.45 * w), from = -0.3 * w, to = 1.3 * w
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    words.frame = bounds
    words.contentsScale = window?.backingScaleFactor ?? 2
    words.isHidden = !move
    band.removeAllAnimations()
    band.bounds = CGRect(x: 0, y: 0, width: bw, height: bounds.height)
    let f = Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.every) / Self.every
    band.position = CGPoint(x: from + (to - from) * f, y: bounds.midY)
    if move {
      let a = CABasicAnimation(keyPath: "position.x")
      a.fromValue = from; a.toValue = to
      a.duration = Self.every; a.repeatCount = .infinity; a.timeOffset = f * Self.every
      a.timingFunction = CAMediaTimingFunction(name: .linear)
      a.preferredFrameRateRange = Self.rate
      band.add(a, forKey: "sweep")
    }
    CATransaction.commit()
  }
}
