// on the iPad, the AppKit names and calls the annotation core is written with, given their UIKit types
#if os(iOS)
import UIKit

public typealias NSColor = UIColor
public typealias NSFont = UIFont
public typealias NSFontDescriptor = UIFontDescriptor
public typealias NSBezierPath = UIBezierPath
public typealias NSPoint = CGPoint
public typealias NSRect = CGRect
public typealias NSSize = CGSize
public typealias AffineTransform = CGAffineTransform

extension NSValue {
    convenience init(point: CGPoint) { self.init(cgPoint: point) }
    var pointValue: CGPoint { cgPointValue }
}

extension CGAffineTransform {
    init(translationByX x: CGFloat, byY y: CGFloat) { self.init(translationX: x, y: y) }
}

extension UIBezierPath {
    func line(to p: CGPoint) { addLine(to: p) }
    func transform(using t: CGAffineTransform) { apply(t) }
}

extension UIColor {
    enum ColorSpaceName { case sRGB, genericRGB }
    convenience init(srgbRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) {
        self.init(cgColor: CGColor(srgbRed: r, green: g, blue: b, alpha: a))
    }
    /// iOS has no Generic RGB space, the one PDFKit writes a text's colour in on the Mac: sRGB stands in for it.
    convenience init(colorSpace: ColorSpaceName, components: UnsafePointer<CGFloat>, count: Int) {
        self.init(srgbRed: components[0], green: components[1], blue: components[2], alpha: count > 3 ? components[3] : 1)
    }
    convenience init(deviceCyan c: CGFloat, magenta m: CGFloat, yellow y: CGFloat, black k: CGFloat, alpha: CGFloat) {
        self.init(cgColor: CGColor(genericCMYKCyan: c, magenta: m, yellow: y, black: k, alpha: alpha))
    }
    func usingColorSpace(_ space: ColorSpaceName) -> UIColor? {
        guard let s = CGColorSpace(name: CGColorSpace.sRGB),
              let c = cgColor.converted(to: s, intent: .defaultIntent, options: nil) else { return nil }
        return UIColor(cgColor: c)
    }
    private func component(_ i: Int) -> CGFloat {
        guard let c = cgColor.components, c.count >= 3 else { return cgColor.components?.first ?? 0 }
        return c[i]
    }
    var redComponent: CGFloat { component(0) }
    var greenComponent: CGFloat { component(1) }
    var blueComponent: CGFloat { component(2) }
}
#endif
