// macOS 27's PDFKit draws the page's text in tiles at the zoom times the screen's scale, but each annotation in a layer
// of its own, a PDFPageLayerAnnotationEffect, left at contentsScale 1: one pixel a page point, magnified on screen. A
// bare PDFView shows it (discourse.devontechnologies.com/t/87665). PDFKit keeps the scale on each annotation (its
// private scaleFactor, 2.9 fitted and 6.0 at 300% on a Retina screen) and draws the layer again itself after every
// zoom: as the layer draws, it takes its annotation's scale. When Apple mends it this does nothing; with no such class
// or key, nothing. The Mac's alone: the App Store refuses private API, and Proof for iPad draws its annotations itself
// (ios/Proof/SharpPages.swift).
import AppKit
import PDFKit
import ObjectiveC

enum AnnotationScale {
    private static let most: CGFloat = 8 * 1024 * 1024   // pixels a layer: an area round a whole page at the largest zoom would want gigabytes

    static let install: Void = {
        guard let effect = NSClassFromString("PDFPageLayerAnnotationEffect"), effect.isSubclass(of: CALayer.self),
              let base = class_getInstanceMethod(CALayer.self, #selector(CALayer.display)) else { return }
        typealias Display = @convention(c) (CALayer, Selector) -> Void
        let display = unsafeBitCast(method_getImplementation(base), to: Display.self)
        let first: @convention(block) (CALayer) -> Void = { layer in
            scale(layer)
            display(layer, #selector(CALayer.display))
        }
        // the class has no display of its own (it draws in drawInContext:): added to it, CALayer's left alone
        class_addMethod(effect, #selector(CALayer.display), imp_implementationWithBlock(first), method_getTypeEncoding(base))
    }()

    private static func scale(_ layer: CALayer) {
        guard layer.responds(to: NSSelectorFromString("annotation")),
              let a = layer.value(forKey: "annotation") as? PDFAnnotation, a.responds(to: NSSelectorFromString("scaleFactor")),
              let k = a.value(forKey: "scaleFactor") as? CGFloat, k > 0 else { return }
        let area = layer.bounds.width * layer.bounds.height
        let wanted = max(1, area > 0 ? min(k, (most / area).squareRoot()) : k)
        if abs(layer.contentsScale - wanted) > 0.01 { layer.contentsScale = wanted }
    }
}

/// macOS 27's PDFKit lays a bubble at the top right of a highlight or an underline with a note, once the file is read,
/// as Preview shows it, over Proof's own sign (developer.apple.com/forums/thread/848122 knows no switch for it). It is
/// a view of its own laid on the page's view, a PDFCursorManagingImageView, not drawn into the page. With no such
/// class, nothing.
enum CommentBadge {
    static let install: Void = {
        guard let badge = NSClassFromString("PDFCursorManagingImageView"), badge.isSubclass(of: NSView.self),
              let base = class_getInstanceMethod(NSView.self, #selector(NSView.viewDidMoveToWindow)) else { return }
        typealias Moved = @convention(c) (NSView, Selector) -> Void
        let moved = unsafeBitCast(method_getImplementation(base), to: Moved.self)
        let hidden: @convention(block) (NSView) -> Void = { v in
            moved(v, #selector(NSView.viewDidMoveToWindow))
            v.isHidden = true
        }
        // the class has no viewDidMoveToWindow of its own: added to it, NSView's left alone
        class_addMethod(badge, #selector(NSView.viewDidMoveToWindow), imp_implementationWithBlock(hidden), method_getTypeEncoding(base))
    }()
}
