/* the content stepped back while a sidebar is out, scaled by a transform on its view's layer that Core Animation moves:
   SwiftUI's scaleEffect, or any transform set a frame at a time, makes AppKit render the text again at each new scale,
   and a slide with a long note scrolled ran at about 18 frames of 30 (by Core Animation about 29, as fast as no step
   back). AppKit sees only where the step ends, so the text is rendered once, at that scale. A click's slide is
   SwiftUI's.smooth, which Core Animation has as CASpringAnimation(perceptualDuration:bounce:) */
import SwiftUI
import AppKit
import QuartzCore

/* a click's slide by default; a swipe's finish shorter */
package struct StepSeconds: TransactionKey { package static let defaultValue: Double = 0.32 }
extension Transaction {
  package var stepSeconds: Double {
    get { self[StepSeconds.self] }
    set { self[StepSeconds.self] = newValue }
  }
}

package struct StepBack<Content: View>: NSViewRepresentable {
  package var scale: CGFloat
  @ViewBuilder package let content: () -> Content
  package func makeNSView(context: Context) -> StepBackHost {
    let v = StepBackHost()
    let h = NSHostingView(rootView: content())
    h.sizingOptions = []
    h.frame = v.bounds; h.autoresizingMask = [.width, .height]
    v.addSubview(h)
    return v
  }
  package func updateNSView(_ v: StepBackHost, context: Context) {
    v.step(to: scale, seconds: context.transaction.animation == nil ? nil : context.transaction.stepSeconds)
  }
  package init(scale: CGFloat, @ViewBuilder content: @escaping () -> Content) {
    self.scale = scale
    self.content = content
  }
}

package final class StepBackHost: NSView {
  /* along: 0 the note at its size, 1 stepped back whole */
  package static let back: CGFloat = 0.97
  private func along(_ s: CGFloat) -> Double { Double(max(0, min(1, (1 - s) / (1 - Self.back)))) }

  package override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
  package required init?(coder: NSCoder) { fatalError("made in code") }

  private var scale: CGFloat = 1
  private var following = false         /* a swipe's fingers followed: the step held paused at their place */

  private func transform(_ s: CGFloat) -> CATransform3D {
    let cx = bounds.midX, cy = bounds.midY
    return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), s, s, 1), -cx, -cy, 0)
  }
  private func put(_ t: CATransform3D) {
    CATransaction.begin(); CATransaction.setDisableActions(true); layer?.sublayerTransform = t; CATransaction.commit()
  }
  package override func layout() {
    super.layout()
    if layer?.animationKeys()?.isEmpty ?? true { put(transform(following ? Self.back : scale)) }
  }

  /* `seconds` nil: at once, or, between the ends or during a swipe, held paused at that place */
  package func step(to s: CGFloat, seconds: Double?) {
    guard let l = layer else { scale = s; return }
    if let seconds {
      guard s != scale || following else { return }
      let from = l.presentation()?.sublayerTransform ?? l.sublayerTransform
      l.removeAnimation(forKey: "follow"); following = false
      scale = s
      put(transform(s))
      let a = CASpringAnimation(perceptualDuration: seconds, bounce: 0)
      a.keyPath = "sublayerTransform"
      a.fromValue = NSValue(caTransform3D: from); a.toValue = NSValue(caTransform3D: transform(s))
      a.duration = a.settlingDuration
      l.add(a, forKey: "step")
      return
    }
    let atEnd = s >= 1 || s <= Self.back
    if atEnd && !following {
      guard s != scale else { return }
      l.removeAnimation(forKey: "step"); scale = s; put(transform(s)); return
    }
    if atEnd && following && abs(s - scale) < 0.0001 { return }
    if !following {
      following = true
      l.removeAnimation(forKey: "step")
      put(transform(Self.back))   /* what AppKit sees, so the text is rendered once at its scale */
    }
    scale = s
    let a = CABasicAnimation(keyPath: "sublayerTransform")
    a.fromValue = NSValue(caTransform3D: transform(1)); a.toValue = NSValue(caTransform3D: transform(Self.back))
    a.duration = 1; a.speed = 0; a.timeOffset = along(s)
    a.fillMode = .both; a.isRemovedOnCompletion = false
    l.add(a, forKey: "follow")
    /* a swipe resting at an end with no animated finish: settled there, so the text is rendered at that scale */
    held += 1
    if atEnd { let k = held; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.settle(k) } }
  }
  private var held = 0
  private func settle(_ k: Int) {
    guard k == held, following, let l = layer, scale >= 1 || scale <= Self.back else { return }
    l.removeAnimation(forKey: "follow"); following = false
    put(transform(scale))
  }
}
