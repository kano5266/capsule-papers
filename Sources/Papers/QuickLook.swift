/* Quick Look, as the Finder's (Space, ⌘Y): a paper previewed as its files in the table's order */
import AppKit
import Quartz

@MainActor final class QuickLook: NSResponder, @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
  static let shared = QuickLook()
  private var items: [URL] = []
  private weak var table: NSTableView?   /* the table it was opened from: the arrows go to it, the panel zooms from its row */
  private var keys: Any?, clicks: Any?

  private var panel: QLPreviewPanel? { QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil }
  private var card: QuickCard { QuickCard.shared }
  private var isOpen: Bool { panel?.isVisible == true || card.shown }
  var canToggle: Bool { isOpen || !items.isEmpty }
  /* the reader's pages dark: the card's with them */
  var dark: () -> Bool = { false }

  /* restart: from the first file again, as the choice changes; else the file shown kept, as the files change */
  func show(_ urls: [URL], restart: Bool) {
    let shown = card.shown ? card.index : panel?.currentPreviewItemIndex ?? 0
    let same = !restart && items.indices.contains(shown) ? urls.firstIndex(of: items[shown]) : nil
    items = urls
    if card.shown { return card.show(urls, at: same ?? 0) }
    guard isOpen, let panel else { return }
    panel.reloadData()
    panel.currentPreviewItemIndex = same ?? 0
  }

  private func step(_ by: Int) {
    if card.shown { return card.step(by) }
    guard let panel, !items.isEmpty else { return }
    panel.currentPreviewItemIndex = min(max(panel.currentPreviewItemIndex + by, 0), items.count - 1)
  }

  /* Space heard before the table's type-select takes it: on the papers' table, or with the keys elsewhere than a text
     or a control (the sidebar's, from the window's opening, which SwiftUI's click on a row did not always take) */
  func listen() {
    guard keys == nil else { return }
    keys = EventMonitor.local(.keyDown) { e in
      let code = e.keyCode
      guard [49, 53, 123, 124, 125, 126, 36, 76].contains(code), e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
      let me = QuickLook.shared
      /* Up, Down and Return the table's while the card is up, as the panel's delegate sends them
         (previewPanel(_:handle:)): SwiftUI takes the window's keys from the table once after the window opens */
      if [125, 126, 36, 76].contains(code) {
        guard me.card.shown, let t = me.table, e.window === t.window, !(e.window?.firstResponder is NSText) else { return false }
        t.keyDown(with: e)
        return true
      }
      if code == 53 {
        guard me.card.shown else { return false }
        me.card.hide()
        return true
      }
      if code != 49 {
        guard me.isOpen else { return false }
        me.step(code == 123 ? -1 : 1)
        return true
      }
      if PersonGlance.shared.active && !me.isOpen { return false }
      guard !me.items.isEmpty, let w = e.window, let t = QuickLook.papers(in: w) else { return false }
      let r = w.firstResponder
      guard r === t || !(r is NSText || r is NSControl) else { return false }
      if r !== t { w.makeFirstResponder(t) }
      me.toggle(from: t)
      return true
    }
    /* a click in the papers' table gives it the keys, as the Finder's list: a click on a row chooses it through SwiftUI
       and leaves the keys where they were, so Space beeped */
    clicks = EventMonitor.local(.leftMouseDown) { e in
      guard let w = e.window, let frame = w.contentView?.superview else { return false }
      var v = frame.hitTest(e.locationInWindow)
      while let x = v, !(x is NSTableView) { v = x.superview }
      guard let t = v as? NSTableView, t.headerView != nil else { return false }
      DispatchQueue.main.async { if w.firstResponder !== t { w.makeFirstResponder(t) } }   /* once the click is done */
      return false
    }
  }

  func look(_ urls: [URL]) {
    show(urls, restart: true)
    if !isOpen { toggle() }
  }

  func toggle(from table: NSTableView? = nil) {
    if card.shown { card.hide(); return }
    if isOpen { panel?.orderOut(nil); return }
    guard !items.isEmpty, let window = table?.window ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.identifier?.rawValue == "papers" && $0.isVisible }) else { return }
    self.table = table ?? window.firstResponder as? NSTableView
    if Prefs.pdfInPapers { card.open(items, in: window, dark: dark()); return }
    /* the panel looks for its controller along the responder chain: this one put in it, just after the window */
    if window.nextResponder !== self { nextResponder = window.nextResponder; window.nextResponder = self }
    QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    QLPreviewPanel.shared().currentPreviewItemIndex = 0
  }

  /* the one with column names */
  static func papers(in w: NSWindow) -> NSTableView? {
    func find(_ v: NSView) -> NSTableView? {
      if let t = v as? NSTableView, t.headerView != nil { return t }
      return v.subviews.lazy.compactMap(find).first
    }
    return w.contentView.flatMap(find)
  }


  /* ---------- the panel's controller ---------- */

  override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
  override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self }
  override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil }

  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
    items.indices.contains(index) ? items[index] as NSURL : nil
  }

  func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
    guard event.type == .keyDown else { return false }
    if event.keyCode == 49 { panel.orderOut(nil); return true }
    guard [125, 126].contains(event.keyCode), let table else { return false }
    table.keyDown(with: event)
    return true
  }

  /* the panel zooms out of, and back into, the chosen row's start, where the Finder's would leave its icon */
  func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
    guard let table, let window = table.window, table.selectedRow >= 0 else { return .zero }
    let cell = table.frameOfCell(atColumn: 0, row: table.selectedRow)
    let start = NSRect(x: cell.minX + 4, y: cell.minY, width: cell.height, height: cell.height)
    guard table.visibleRect.contains(start) else { return .zero }
    return window.convertToScreen(table.convert(start, to: nil))
  }
}
