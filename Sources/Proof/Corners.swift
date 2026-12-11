// PDFKit draws each page in a PDFPageView sized in the page's points and scaled with the zoom, so a radius on its layer
// grows with the zoom. On macOS 27 PDFKit never calls a classForPage page's draw(with:to:), and draws its shadow
// square.
import AppKit

enum PageCorners {
    /// In the page's points: 10 is about 14 on screen at a window's width.
    static var radius: CGFloat { (UserDefaults.standard.object(forKey: "roundedPages") as? Bool ?? true) ? 10 : 0 }

    /// PDFKit makes more page views as the pages scroll: called again then.
    static func apply(to documentView: NSView?) {
        let r = radius
        for v in documentView?.subviews ?? [] where String(describing: type(of: v)) == "PDFPageView" {
            guard let l = v.layer, l.cornerRadius != r || l.masksToBounds != (r > 0) else { continue }
            l.cornerRadius = r; l.cornerCurve = .continuous; l.masksToBounds = r > 0
        }
    }
}
