/* a paper tab's card, shown under the tab once the pointer rests on it, for a tab other than the one shown, as Safari's
   preview of a tab: the full title, which the tab cuts, its authors and venue, and the top of its first page; in the
   look of Proof's citation card (CiteCard), the user's choice: its glass, corners, inset and motion, in the window */
import AppKit
import PDFKit
import SwiftUI
import ProofCore

@MainActor final class TabPeek {
  static let shared = TabPeek()
  /* the pointer's rest before the card shows, so that a pass over the strip shows none */
  static let rest = 0.5
  /* the card's width, and how much of the page's top the picture holds, as a share of the page's width */
  nonisolated static let width: CGFloat = 262, top: CGFloat = 0.48
  nonisolated static var picture: CGSize { let w = width - 2 * Frame.floatingInset; return CGSize(width: w, height: (w * top).rounded()) }

  struct Tag: Equatable { let name: String, color: String? }
  /* the colour a paper's tab takes in Clear: its first tag with one */
  static func colour(of tags: [Tag]) -> String? { tags.lazy.compactMap(\.color).first }
  final class Model: ObservableObject {
    @Published var on = false
    @Published var title = ""
    @Published var byline = ""
    @Published var tags: [Tag] = []
    @Published var image: NSImage?
  }
  /* each tab's frame in its window's SwiftUI global space, kept as laid out */
  var frames: [URL: CGRect] = [:]
  private let popup = TabPeekView()
  private var pending: DispatchWorkItem?
  private var shownFor: URL?
  private let pages = NSCache<NSString, NSImage>()
  private var resigning: NSObjectProtocol?

  private init() {
    resigning = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { TabPeek.shared.hide() }
    }
  }

  /* dark: the reader's pages turned dark, the picture with them; looked: Looks' PEEK, the card shown with no pointer */
  func rest(on url: URL, title: String, byline: String, tags: [Tag], dark: Bool, looked: Bool = false) {
    hide()
    let w = DispatchWorkItem { [weak self] in self?.show(url, title: title, byline: byline, tags: tags, dark: dark, looked: looked) }
    pending = w
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.rest, execute: w)
  }
  func left(_ url: URL) { if shownFor == url || pending != nil { hide() } }
  func hide() {
    pending?.cancel(); pending = nil
    shownFor = nil
    guard popup.model.on else { return }
    withTransaction(Transaction(animation: MarkBar.motion(false))) { popup.model.on = false }
  }

  private func show(_ url: URL, title: String, byline: String, tags: [Tag], dark: Bool, looked: Bool) {
    pending = nil
    let m = NSEvent.mouseLocation
    let under = looked ? LibraryWindow.shown
      : NSApp.window(withWindowNumber: NSWindow.windowNumber(at: m, belowWindowWithWindowNumber: 0))
    guard let r = frames[url], let w = under, let v = w.contentView else { return }
    let tab = v.convert(r, to: nil)
    guard looked || w.convertToScreen(tab).contains(m) else { return }
    shownFor = url
    let key = "\(url.path)|\(dark)"
    if let image = pages.object(forKey: key as NSString) { place(image, title: title, byline: byline, tags: tags, under: tab, in: v); return }
    let backing = w.backingScaleFactor
    DispatchQueue.global(qos: .userInitiated).async {
      let image = PDFDocument(url: url)?.page(at: 0).flatMap { Self.draw($0, backing: backing, dark: dark) }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let image else { return }
          let peek = TabPeek.shared
          peek.pages.setObject(image, forKey: key as NSString)
          if peek.shownFor == url { peek.place(image, title: title, byline: byline, tags: tags, under: tab, in: v) }
        }
      }
    }
  }

  /* the citation card's drawing (CiteSearch.draw): white paper, turned dark with the reader's pages */
  nonisolated private static func draw(_ page: PDFPage, backing: CGFloat, dark: Bool) -> NSImage? {
    let b = page.bounds(for: .mediaBox), h = b.width * picture.height / picture.width
    let rect = CGRect(x: b.minX, y: b.maxY - h, width: b.width, height: h)
    return CiteSearch.draw(CiteFinder.Entry(pieces: [(page: page, rect: rect)], text: ""), scale: picture.width / b.width * backing, white: 0, inverted: dark)
  }

  /* 6 points under the tab, 20 in from its left, kept inside the window */
  private func place(_ image: NSImage, title: String, byline: String, tags: [Tag], under tab: NSRect, in v: NSView) {
    let height = NSHostingView(rootView: TabPeekCard(title: title, byline: byline, tags: tags, image: nil).modifier(TintedGlassRoot())).fittingSize.height
    let room = v.convert(v.bounds, to: nil)
    let x = min(tab.minX + 20, room.maxX - 8 - Self.width), y = tab.minY - 6 - height
    if popup.superview !== v { popup.removeFromSuperview(); v.addSubview(popup) }
    popup.frame = v.convert(NSRect(x: x - CitePopup.margin, y: y - CitePopup.margin, width: Self.width + 2 * CitePopup.margin,
                                   height: height + 2 * CitePopup.margin), from: nil)
    let model = popup.model
    var t = Transaction(animation: model.on ? nil : MarkBar.motion(true)); t.disablesAnimations = model.on
    withTransaction(t) { model.title = title; model.byline = byline; model.tags = tags; model.image = image; model.on = true }
  }
}

/* the title and authors on the glass, the page under them inset as the citation card's picture */
private struct TabPeekCard: View {
  let title: String, byline: String, tags: [TabPeek.Tag], image: NSImage?
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      /* semibold, as the type scale has it: the user moved this title off Medium with the scale */
      Text(title).font(.body.weight(.semibold)).fontDesign(.serif).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 2)
      if !byline.isEmpty {
        Text(byline).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
      }
      if !tags.isEmpty {
        Flow(spacing: 6) {
          ForEach(tags, id: \.name) { t in
            Text(t.name).font(.callout).padding(.horizontal, 9).padding(.vertical, 4).modifier(TagFill(color: t.color, on: false))
          }
        }
        .padding(.top, 4)
      }
      Group {
        if let image { Image(nsImage: image).resizable().interpolation(.high) } else { Color.clear }
      }
      .frame(width: TabPeek.picture.width, height: TabPeek.picture.height)
      .clipShape(FloatingCard<EmptyView>.inner)
      .padding(.top, 5)
    }
    .frame(width: TabPeek.width - 2 * Frame.floatingInset, alignment: .leading)
  }
}

private struct TabPeekShown: View {
  @ObservedObject var model: TabPeek.Model
  @Environment(\.appColour) private var colour
  var body: some View {
    let tagged = TintedGlass.tagGlass(colour, tag: TabPeek.colour(of: model.tags))
    FloatingCard(shown: model.on) { TabPeekCard(title: model.title, byline: model.byline, tags: model.tags, image: model.image) }
      .transformEnvironment(\.cardGlass) { g in if let tagged { g = tagged } }
  }
}

/* the card in Papers' window, which the pointer passes through */
private final class TabPeekView: NSView {
  let model = TabPeek.Model()
  init() {
    super.init(frame: .zero)
    let host = NSHostingView(rootView: TabPeekShown(model: model).modifier(TintedGlassRoot()))
    host.sizingOptions = []; host.safeAreaRegions = []
    host.frame = bounds; host.autoresizingMask = [.width, .height]
    addSubview(host)
  }
  required init?(coder: NSCoder) { fatalError("made in code") }
  override func hitTest(_ p: NSPoint) -> NSView? { nil }
}
