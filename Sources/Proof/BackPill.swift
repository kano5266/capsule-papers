// the way back after a link followed, for the mouse: not after gg, G or a search's steps, which Ctrl-o alone serves.
// The page number's place never moves for it.
import AppKit
import SwiftUI

@MainActor final class BackModel: ObservableObject {
    @Published var on = false
    @Published var page = 0
    @Published var up = true   // the place left is earlier in the document
    var go: () -> Void = {}
}

final class BackPill: NSView {
    static let size: CGFloat = 36, margin: CGFloat = 10
    /// Above the page number's place (14 from the foot, 28 tall), 8 apart.
    static let bottom: CGFloat = 14 + 28 + 8
    let model = BackModel()
    private lazy var host: NSHostingView<ModifiedContent<BackPillView, TintedGlassRoot>> = {
        let h = NSHostingView(rootView: BackPillView(model: model).modifier(TintedGlassRoot()))
        h.sizingOptions = []; h.safeAreaRegions = []
        return h
    }()
    /// Where the link landed, in the scroll's points: the page moving a window's height from there puts it away.
    var landed: NSPoint?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: BackPill.size + 2 * BackPill.margin, height: BackPill.size + 2 * BackPill.margin))
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError("the capsule is made in code") }
    /// Only the capsule takes a click, and only while shown; the rest of its room is the page's.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard model.on, let v = super.hitTest(p) else { return nil }
        return v
    }

    func show(page: Int) {
        let t = Transaction(animation: model.on ? nil : MarkBar.motion(true))
        withTransaction(t) { model.page = page; model.on = true }
    }
    func point(up: Bool) {
        guard up != model.up else { return }; model.up = up
    }
    func hide() {
        landed = nil
        guard model.on else { return }
        withTransaction(Transaction(animation: MarkBar.motion(false))) { model.on = false }
    }
}

struct BackPillView: View {
    @ObservedObject var model: BackModel
    var body: some View {
        GlassEffectContainer(spacing: 0) {
            ZStack {
                Color.clear
                if model.on {
                    CardButton(symbol: model.up ? "arrow.up" : "arrow.down", help: "Back to page \(model.page)", name: "Back to page \(model.page)") { model.go() }
                        .glassEffectTransition(.materialize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.chrome, Chrome.window)
        .ignoresSafeArea()
    }
}

extension Reader {
    /// Called by ProofView.go(to:) for a jump made by following a link.
    func linkJumped(from page: Int) {
        backPill.show(page: page)
        placeBack(); pointBack()
        // the place the link lands, once PDFKit has moved there
        DispatchQueue.main.async { [weak self] in self?.backPill.landed = self?.pdf.origin; self?.pointBack() }
    }
    /// PDFKit's document view is flipped, its y growing down the pages.
    func pointBack() {
        guard backPill.model.on, let to = pdf.back.last, let now = pdf.readingPlace, let doc = pdf.scroller?.documentView else { return }
        backPill.point(up: doc.isFlipped ? to.line < now.line : to.line > now.line)
    }
    /// Put away a window's height from where the link landed, or with nothing to go back to.
    func backMoved() {
        guard backPill.model.on else { return }
        if pdf.back.isEmpty { backPill.hide(); placeBack(); return }
        pointBack()
        guard let was = backPill.landed, let now = pdf.origin else { return }
        if abs(now.y - was.y) > pdf.pageStep || abs(now.x - was.x) > pdf.pageStep { backPill.hide(); placeBack() }
    }
    /// Back by the capsule, Ctrl-o or the Go menu.
    func wentBack() { backPill.hide(); placeBack() }
    func placeBack() {
        let side = BackPill.size + 2 * BackPill.margin
        backPill.frame = NSRect(x: (view.bounds.width - side) / 2, y: BackPill.bottom - BackPill.margin, width: side, height: side)
    }
}
