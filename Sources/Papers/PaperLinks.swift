/* Papers answering its link (PapersCore's PaperLink), the one way another app or the terminal asks it to show a paper */
import AppKit
import PDFKit
import SwiftUI
import PapersCore

@MainActor enum PaperLinks {
  /* the window's opener, kept from its view: SwiftUI gives it to views alone, and the window may be closed when a link
     comes */
  static var openWindow: OpenWindowAction?
  /* a trial's: the app left behind the user's windows */
  static var quiet = false
  /* a link that came while the window was closed, done once its library is shown */
  private static var waiting: [PaperLink] = []

  static func handle(_ urls: [URL]) {
    let asks = urls.compactMap(PaperLink.init)
    guard !asks.isEmpty else { return }
    if !quiet { NSApp.activate() }
    if let w = LibraryWindow.shown { if !quiet { w.makeKeyAndOrderFront(nil) } } else { waiting += asks; openWindow?(id: "papers"); return }
    asks.forEach(run)
  }
  /* LibraryWindow's appearing */
  static func shown() {
    let asks = waiting
    waiting = []
    DispatchQueue.main.async { asks.forEach(run) }
  }


  /* the link's page is the page as printed, the PDF's page of that label; PDFKit labels a page by its place when the
     PDF names none. Nil: no such page, or no PDF */
  private static func pdfPage(_ printed: Int, of key: String, _ shelf: Shelf) -> Int? {
    guard let u = shelf.opened(key), u.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: u) else { return nil }
    let label = String(printed)
    return (0..<doc.pageCount).first { doc.page(at: $0)?.label == label }.map { $0 + 1 }
  }

  private static func run(_ link: PaperLink) {
    guard let shelf = Libraries.current?.shelf else { return }
    let key = link.key
    guard shelf.paper(key) != nil else { shelf.notices.fail(String(localized: "No paper “\(key)” in this library")); return }
    if case .open(_, let printed?) = link, let page = pdfPage(printed, of: key, shelf) {
      PaperChats.cites(shelf, key).open(ChatCite(words: "p. \(printed)", quoted: false, paper: key, page: page))
      return
    }
    switch link {
    case .open where shelf.opened(key) != nil:
      shelf.open(key)
    case .open, .select:
      shelf.tabs.show(nil); shelf.select(key)
    case .note:
      shelf.tabs.show(nil); shelf.select(key); WindowActions.current?.openPage(.note)
    }
  }
}

/* keeps the window's opener for PaperLinks */
struct PaperLinksOpener: View {
  @Environment(\.openWindow) private var openWindow
  var body: some View { Color.clear.frame(width: 0, height: 0).onAppear { PaperLinks.openWindow = openWindow } }
}
