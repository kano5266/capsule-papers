// PDFKit draws each page in a view of its own, sized in the page's points and scaled with the zoom, so a radius on its
// layer grows with the zoom. A page class drawing itself clipped (classForPage) rounds only what the page draws: PDFKit
// lays the white sheet itself, outside the page's draw(with:to:) (macOS 27.2.1, a page drawing nothing left a white
// page), and draws its shadow square. The page's view is the document view's subview whose frame is the page's
// rectangle: on macOS 26 the document view also holds a view of no size.
import AppKit
import PDFKit

enum PageCorners {
    /// In the page's points: 10 is about 14 on screen at a window's width.
    static var radius: CGFloat { (UserDefaults.standard.object(forKey: "roundedPages") as? Bool ?? true) ? 10 : 0 }

    /// PDFKit makes more page views as the pages scroll: called again then.
    static func apply(to pdf: PDFView) {
        guard let doc = pdf.documentView else { return }
        let r = radius
        for v in doc.subviews {
            guard let l = v.layer, l.cornerRadius != r || l.masksToBounds != (r > 0), isPage(v, in: pdf, doc) else { continue }
            /* the page view's layer has no delegate, so a change made with actions on is animated over 0.25 s */
            CATransaction.begin(); CATransaction.setDisableActions(true)
            l.cornerRadius = r; l.cornerCurve = .continuous; l.masksToBounds = r > 0
            CATransaction.commit()
        }
    }
    private static func isPage(_ v: NSView, in pdf: PDFView, _ doc: NSView) -> Bool {
        let f = v.frame
        guard f.width > 0, let page = pdf.page(for: pdf.convert(NSPoint(x: f.midX, y: f.midY), from: doc), nearest: false) else { return false }
        let p = doc.convert(pdf.convert(page.bounds(for: pdf.displayBox), from: page), from: pdf)
        return abs(p.minX - f.minX) < 0.5 && abs(p.minY - f.minY) < 0.5 && abs(p.width - f.width) < 0.5 && abs(p.height - f.height) < 0.5
    }
}
