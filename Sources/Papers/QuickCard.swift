/* Quick Look's own card, for a library whose PDFs open in Papers: the system's panel offers to open them in another
   app. The card floats over the window's content in the look of the tab peek (FloatingCard), the file's name above it;
   a PDF drawn by PDFKit, dark with the reader's pages, any other file by the system's QLPreviewView. A PDF comes and
   goes as a picture, the live view shown in its place once the glass has grown, as Proof's diff flies pictures
   (Diff.swift). The live view lies over the card at the content's final frame, outside SwiftUI: in the glass, SwiftUI
   moved it 8 points as the glass grew and PDFKit scrolled with it, landing its page 0 to 2 points off and showing its
   scroll bar. */
import AppKit
import PDFKit
import Quartz
import SwiftUI

@MainActor final class QuickCard {
  static let shared = QuickCard()
  /* room kept between the card's glass and the window's edges */
  static let room: CGFloat = 48

  final class Model: ObservableObject {
    @Published var on = false
    @Published var name = ""
    @Published var pdf = true
    @Published var size = CGSize(width: 400, height: 520)
    @Published var still: NSImage?
  }
  private let popup = QuickCardView()
  private(set) var items: [URL] = []
  private(set) var index = 0
  var shown: Bool { popup.model.on }

  func open(_ urls: [URL], at i: Int = 0, in window: NSWindow, dark: Bool) {
    guard let v = window.contentView else { return }
    if popup.superview !== v { popup.removeFromSuperview(); v.addSubview(popup) }
    popup.frame = v.bounds
    popup.autoresizingMask = [.width, .height]
    self.dark = dark
    show(urls, at: i)
  }

  func show(_ urls: [URL], at i: Int) {
    guard !urls.isEmpty, popup.superview != nil else { return hide() }
    items = urls
    index = min(max(i, 0), urls.count - 1)
    load()
  }

  func step(_ by: Int) {
    guard shown, !items.isEmpty else { return }
    let i = min(max(index + by, 0), items.count - 1)
    guard i != index else { return }
    index = i
    load()
  }

  func hide() {
    let m = popup.model
    guard m.on else { return }
    turn += 1
    if m.pdf, m.still == nil, let doc = popup.pdf.document,
       let image = QuickCard.picture(of: doc, pieces(), size: popup.pdf.bounds.size, backing: popup.window?.backingScaleFactor ?? 2, dark: dark) {
      var t = Transaction(); t.disablesAnimations = true
      withTransaction(t) { m.still = image }
    }
    popup.pdf.alphaValue = 0
    withTransaction(Transaction(animation: MarkBar.motion(false))) { m.on = false }
  }

  private var dark = false
  /* the opening or closing under way: a picture's swap for the live view is only its own */
  private var turn = 0

  private func load() {
    let url = items[index], m = popup.model
    let isPDF = url.pathExtension.lowercased() == "pdf"
    let opening = !m.on
    turn += 1
    var size = fit(8.5 / 11)
    if isPDF {
      let doc = PDFDocument(url: url)
      if let page = doc?.page(at: 0) {
        let b = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
        if b.width > 0, b.height > 0 { size = fit(turned ? b.height / b.width : b.width / b.height) }
      }
      popup.pdf.document = doc
      popup.pdf.contentFilters = dark ? QuickCard.darkFilters : []
      clear()
      /* the document laid out at its final frame, so that the picture can be drawn from where its pages lie; the size
         in the model at once, as the popup's layout places the live view by it */
      var t = Transaction(); t.disablesAnimations = true
      withTransaction(t) { m.size = size }
      popup.pdf.frame = popup.contentFrame(size)
      /* with its frame unchanged, PDFKit drew a new document's first tiles 220 to 290 ms late; laid out at once, a
         median of 4 ms */
      popup.pdf.layoutDocumentView()
      toTop()
    } else {
      popup.look.previewItem = url as NSURL
    }
    guard opening, isPDF else {
      popup.pdf.alphaValue = 1
      var t = Transaction(); t.disablesAnimations = true
      withTransaction(t) { m.name = url.lastPathComponent; m.pdf = isPDF; m.size = size; m.still = nil; m.on = true }
      popup.needsLayout = true
      return
    }
    /* a hidden PDFKit view draws nothing: the live one draws under the picture at no opacity (Diff.veil) */
    popup.pdf.alphaValue = 0
    let mine = turn, dark = dark, backing = popup.window?.backingScaleFactor ?? 2, pieces = pieces()
    DispatchQueue.global(qos: .userInteractive).async {
      let image = PDFDocument(url: url).flatMap { QuickCard.picture(of: $0, pieces, size: size, backing: backing, dark: dark) }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          let card = QuickCard.shared
          guard card.turn == mine else { return }
          withTransaction(Transaction(animation: MarkBar.motion(true))) { m.name = url.lastPathComponent; m.pdf = true; m.size = size; m.still = image; m.on = true }
          card.popup.needsLayout = true
          DispatchQueue.main.asyncAfter(deadline: .now() + Frame.glassInSeconds) {
            guard card.turn == mine else { return }
            card.popup.pdf.alphaValue = 1
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { m.still = nil }
          }
        }
      }
    }
  }

  /* a page the live view shows: its index and where it lies in the view, from the top left */
  struct Piece: Sendable { let index: Int; let rect: CGRect }
  /* found by where the pages round the current one lie: on macOS 26 visiblePages is empty until PDFKit has drawn (macOS
     26.6) */
  private func pieces() -> [Piece] {
    let pdf = popup.pdf
    guard let doc = pdf.document, doc.pageCount > 0 else { return [] }
    let from = max(0, (pdf.currentPage.map { doc.index(for: $0) } ?? 0) - 1)
    return (from..<min(doc.pageCount, from + 4)).compactMap { i in
      guard let page = doc.page(at: i) else { return nil }
      let r = pdf.convert(page.bounds(for: pdf.displayBox), from: page)
      guard r.intersects(pdf.bounds) else { return nil }
      return Piece(index: i, rect: CGRect(x: r.minX, y: pdf.isFlipped ? r.minY : pdf.bounds.height - r.maxY, width: r.width, height: r.height))
    }
  }

  /* the live view's pages drawn where it shows them, the room between them clear: a picture of the first page drawn
     alone at the card's width sat up to a point off it, as PDFKit scales a document to its widest page */
  nonisolated static func picture(of doc: PDFDocument, _ pieces: [Piece], size: CGSize, backing: CGFloat, dark: Bool) -> NSImage? {
    guard !pieces.isEmpty, let ctx = CGContext(data: nil, width: Int((size.width * backing).rounded()), height: Int((size.height * backing).rounded()), bitsPerComponent: 8,
                                               bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.scaleBy(x: backing, y: backing)
    for p in pieces {
      guard let page = doc.page(at: p.index) else { continue }
      let b = page.bounds(for: .cropBox), across = page.rotation % 180 != 0 ? b.height : b.width
      let r = CGRect(x: p.rect.minX, y: size.height - p.rect.maxY, width: p.rect.width, height: p.rect.height)
      guard across > 0 else { continue }
      ctx.saveGState()
      ctx.clip(to: r)
      ctx.setFillColor(.white); ctx.fill(r)
      ctx.translateBy(x: r.minX, y: r.minY)
      ctx.scaleBy(x: r.width / across, y: r.width / across)
      /* PDFKit's drawing turns the page by its rotation and puts the box's corner at the origin */
      page.draw(with: .cropBox, to: ctx)
      ctx.restoreGState()
    }
    guard var cg = ctx.makeImage() else { return nil }
    if dark, let inv = CIFilter(name: "CIColorInvert"), let hue = CIFilter(name: "CIHueAdjust") {
      inv.setValue(CIImage(cgImage: cg), forKey: kCIInputImageKey)
      hue.setValue(inv.outputImage, forKey: kCIInputImageKey); hue.setValue(Double.pi, forKey: kCIInputAngleKey)
      if let out = hue.outputImage, let made = inverting.createCGImage(out, from: out.extent) { cg = made }
    }
    return NSImage(cgImage: cg, size: size)
  }
  nonisolated(unsafe) private static let inverting = CIContext()

  /* the content's size: the window's height less the room, the caption and the glass's inset, the page's width from it */
  private func fit(_ aspect: CGFloat) -> CGSize {
    let b = popup.bounds
    let h = max(200, b.height - 2 * Self.room - Frame.captionHeight - Frame.captionGap - 2 * Frame.floatingInset)
    let w = min(h * aspect, b.width - 2 * Self.room - 2 * Frame.floatingInset)
    return CGSize(width: w.rounded(), height: h.rounded())
  }

  /* the first page's top at the view's top: after its frame changed, the view kept its clip's origin from the bottom of
     the document and showed the page up to 175 points down; goToFirstPage did nothing */
  private func toTop() {
    let pdf = popup.pdf
    guard let page = pdf.document?.page(at: 0), let sv = pdf.subviews.lazy.compactMap({ $0 as? NSScrollView }).first, sv.magnification > 0 else { return }
    let r = pdf.convert(page.bounds(for: pdf.displayBox), from: page), off = (pdf.bounds.height - r.maxY) / sv.magnification
    guard abs(off) > 0.01 else { return }
    sv.contentView.scroll(to: sv.origin(x: sv.contentView.bounds.origin.x, topDepth: sv.topDepth + off))
    sv.reflectScrolledClipView(sv.contentView)
  }

  /* the glass under the pages: PDFKit makes its scroll view a turn after the document is set (Reader.restyle) */
  private func clear(_ tries: Int = 10) {
    guard let sv = popup.pdf.subviews.lazy.compactMap({ $0 as? NSScrollView }).first else {
      if tries > 0 { DispatchQueue.main.async { [weak self] in self?.clear(tries - 1) } }
      return
    }
    sv.drawsBackground = false; sv.contentView.drawsBackground = false
  }

  /* the reader's own (Reader.toggleInvert): inverted, then turned back round so that a figure's colours keep their hue */
  static var darkFilters: [CIFilter] {
    guard let inv = CIFilter(name: "CIColorInvert"), let hue = CIFilter(name: "CIHueAdjust") else { return [] }
    hue.setValue(Double.pi, forKey: kCIInputAngleKey)
    return [inv, hue]
  }


  /* the card's frame in the popup, for its clicks and scrolls */
  var cardFrame: NSRect { cardFrame(popup.model.size) }
  func cardFrame(_ size: CGSize) -> NSRect {
    let b = popup.bounds
    let w = size.width + 2 * Frame.floatingInset, h = size.height + 2 * Frame.floatingInset + Frame.captionHeight + Frame.captionGap
    return NSRect(x: (b.width - w) / 2, y: (b.height - h) / 2, width: w, height: h)
  }
}

/* PDFKit's view, never taking the keys from the table: Space, the arrows and Return stay the table's */
private final class GlancePDF: PDFView {
  override var acceptsFirstResponder: Bool { false }
  /* the card's first document set before the view is in the window: its tiles 250 ms late, laid out here 50 ms */
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { layoutDocumentView() }
  }
}
private final class GlanceLook: QLPreviewView {
  override var acceptsFirstResponder: Bool { false }
}

private struct QuickCardPage: NSViewRepresentable {
  let view: NSView
  func makeNSView(context: Context) -> NSView { view }
  func updateNSView(_ v: NSView, context: Context) {}
}

private struct QuickCardShown: View {
  @ObservedObject var model: QuickCard.Model
  let look: NSView
  var body: some View {
    FloatingCard(shown: model.on, caption: Text(model.name), captionPlace: .above) {
      ZStack(alignment: .top) {
        if model.pdf { Color.clear } else { QuickCardPage(view: look) }
        if let still = model.still { Image(nsImage: still).resizable() }
      }
      .frame(width: model.size.width, height: model.size.height, alignment: .top)
      .clipShape(FloatingCard<EmptyView>.inner)
    }
  }
}

/* over the whole window, taking the pointer only on the card */
private final class QuickCardView: NSView {
  let model = QuickCard.Model()
  let pdf: PDFView = {
    let p = GlancePDF()
    p.autoScales = true
    p.displayMode = .singlePageContinuous
    p.displaysPageBreaks = true
    p.pageBreakMargins = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
    p.backgroundColor = .clear
    p.pageShadowsEnabled = false
    p.wantsLayer = true
    AnnotationWatch.watch(p)
    return p
  }()
  let look: QLPreviewView = GlanceLook(frame: .zero, style: .normal) ?? QLPreviewView()
  init() {
    super.init(frame: .zero)
    let host = NSHostingView(rootView: QuickCardShown(model: model, look: look).modifier(TintedGlassRoot()))
    host.sizingOptions = []; host.safeAreaRegions = []
    host.frame = bounds; host.autoresizingMask = [.width, .height]
    addSubview(host)
    pdf.layer?.cornerRadius = Frame.radius - Frame.floatingInset
    pdf.layer?.cornerCurve = .continuous
    pdf.layer?.masksToBounds = true
    pdf.alphaValue = 0
    addSubview(pdf)
  }
  /* the content's frame in the card SwiftUI lays out: centred, the caption above it */
  func contentFrame(_ size: CGSize) -> NSRect {
    let c = QuickCard.shared.cardFrame(size)
    return NSRect(x: c.minX + Frame.floatingInset, y: c.minY + Frame.floatingInset, width: size.width, height: size.height)
  }
  override func layout() {
    super.layout()
    pdf.isHidden = !model.pdf
    pdf.frame = contentFrame(model.size)
  }
  required init?(coder: NSCoder) { fatalError("made in code") }
  override func hitTest(_ p: NSPoint) -> NSView? {
    guard model.on, let s = superview, QuickCard.shared.cardFrame.contains(convert(p, from: s)) else { return nil }
    return super.hitTest(p)
  }
}
