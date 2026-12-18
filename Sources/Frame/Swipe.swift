/* the system's own swipe tracking (NSEvent.trackSwipeEvent), as Safari's back and forward: once handed a gesture, the
   tracking has it alone, wherever the pointer goes. After the lift the system's next step says whether it completes;
   the rest is a spring of 0.26 s, quicker than the system's. Needs "Swipe between pages" on (System Settings,
   Trackpad), as Safari's does */
import AppKit
import SwiftUI

package enum Swipe {
  /* `e` the gesture's first move across; `from` the stop it began at; `set` given each value with the transaction to
     set it in (none while the fingers are down, the spring after the lift) */
  package static func follow(_ e: NSEvent, from: CGFloat, least: CGFloat, most: CGFloat, set: @escaping (CGFloat, Transaction) -> Void) {
    /* the way from the event itself; the amount's size from the system, which locks the direction */
    let way: CGFloat = (e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX) > 0 ? 1 : -1
    var lifted: CGFloat? = nil
    e.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: -1, max: 1) { amount, phase, done, stop in
      let size = abs(amount)
      if let at = lifted {
        stop.pointee = true
        let completes = size >= at && size > 0.02
        var t = Transaction(animation: Frame.settle); t.stepSeconds = Frame.settleSeconds
        set(max(least, min(most, completes ? from + way : from)), t)
        lifted = nil
        return
      }
      if phase.contains(.ended) || phase.contains(.cancelled) { lifted = size }
      let to = max(least, min(most, from + way * size))
      var t = Transaction(); t.disablesAnimations = true
      set(done ? to.rounded() : to, t)
    }
  }
}
