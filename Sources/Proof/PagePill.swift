// the glass capsule that says the page ("3 / 12"), the zoom ("150%") or a note, for a moment: one for the reader, one
// for each side of the diff, the frame's StatusCapsuleHost with Proof's timing. The reader asks for the page only when
// it moved the page (Reader.moved), not as a file is read again.
import AppKit
import SwiftUI

final class PagePill: StatusCapsuleHost {
    typealias Kind = StatusKind
    static let height = Frame.statusHeight
    private var hide: DispatchWorkItem?
    private var until: [Kind: Date] = [:]
    /// When the zoom last changed on it; the page waits this long after (PagePill.show).
    private var zoomAt = Date.distantPast
    static let zoomSettle: TimeInterval = 0.3

    /// `alignment`: where in its room the capsule sits (the reader's foot centred; a diff side's corner).
    init(alignment: Alignment, minWidth: CGFloat = 0) {
        super.init(.place, alignment: alignment, minWidth: minWidth)
        slow = MarkBar.slow
    }
    required init?(coder: NSCoder) { fatalError("the capsule is made in code") }


    /// `text` for `seconds`, unless a message that outranks it is showing; `then` once it has gone.
    func show(_ text: String, _ kind: Kind, for seconds: Double, then: (() -> Void)? = nil) {
        let now = Date()
        /* a message outranks the page and the zoom for as long as it shows; between the page and the zoom the newest
           shows, but the page waits while a zoom is still changing and a moment after (its own moves, as it zooms, are
           not a scroll) */
        let message = model.on && model.kind.isMessage && (until[model.kind] ?? .distantPast) > now
        let zooming = model.on && model.kind == .zoom && now.timeIntervalSince(zoomAt) < PagePill.zoomSettle
        if (kind == .place || kind == .zoom) && message { return }
        if kind == .place && zooming { return }
        if kind == .zoom { zoomAt = now }
        until[kind] = now.addingTimeInterval(seconds)
        if !model.on || model.text != text || model.kind != kind {
            /* a zoom follows the fingers: at once, never behind them; a page to a page rolls; anything else (the page
               to the zoom, a message) cross-fades */
            let change: StatusChange = kind == .zoom && model.kind == .zoom ? .cut : kind == .place && model.kind == .place ? .roll : .crossFade
            show(StatusLine(text: text, kind: kind), change: change)
        }
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.close(); then?() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    /// Gone, fading in 0.3 s, or at once (the diff hidden, the sides flown).
    override func close(animated: Bool = true) {
        hide?.cancel(); hide = nil; until = [:]
        super.close(animated: animated)
    }
}

private extension StatusKind {
    var isMessage: Bool { ![.place, .zoom].contains(self) }
}
