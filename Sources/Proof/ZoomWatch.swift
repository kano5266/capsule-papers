// PDFKit tells no scale change for a pinch's steps: the scroll view's magnification moves alone, and PDFKit takes it
// into its scale after the fingers lift. The owner reads it from its watch of the page's bounds, which a pinch's step
// moves too.
import AppKit

@MainActor final class ZoomWatch {
    let scroll: NSScrollView
    private(set) var pinching = false
    private var last: CGFloat
    private var tokens: [NSObjectProtocol] = []

    /// `mine`: whether a gesture's start (true) or end (false) is this view's own; the diff hands a pinch on one side
    /// to the other (Diff.handOn), and that one's start and end are not the other's pinch.
    init(_ scroll: NSScrollView, mine: @escaping (Notification, Bool) -> Bool = { _, _ in true },
         started: @escaping () -> Void = {}, ended: @escaping () -> Void = {}) {
        self.scroll = scroll
        last = scroll.magnification
        tokens = [
            NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveMagnifyNotification, object: scroll, queue: nil) { [weak self] n in
                MainActor.assumeIsolated { guard let self, mine(n, true) else { return }; self.pinching = true; started() }
            },
            NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: nil) { [weak self] n in
                MainActor.assumeIsolated { guard let self, mine(n, false) else { return }; self.pinching = false; ended() }
            }]
    }
    isolated deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

    func change(scale: CGFloat) -> CGFloat? {
        let z = scroll.magnification
        guard abs(z - scale) > 0.001 || abs(z - last) > 0.001 else { return nil }
        last = z
        return z
    }
    func seen() { last = scroll.magnification }
}
