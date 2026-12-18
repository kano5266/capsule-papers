import SwiftUI

/* ---------- a header's empty part is the window's title bar ---------- The window server moves the window, and answers
   a double-click as the system's setting says, from every part of the title bar's height that no view claims as
   content. The headers lie there over a full-size content view: a TitleBand under each header row, an AppKit view,
   leaves its empty part unclaimed, and TitleStrip makes the title bar as tall as the window's top strip. */
/* a window with no title bar of its own made as tall as a toolbar window's, so macOS puts its buttons' middles
   Frame.systemLights below its top, from where LowerButtons takes them onto the header line. SwiftUI's own toolbar, so
   the full-screen settings reach it. SwiftUI makes a toolbar only for an item, and an item shown is laid out in a
   viewer that takes the clicks over it: an invisible point one 36 wide after the window's buttons, a flexible space one
   across the whole title bar on macOS 26 (FB18201935). So one item, hidden. Its bar has no ground of its own in full
   screen, where a ground lies as a solid bar over the cards' headers */
package struct FrameTitleBar: ViewModifier {
  @ViewBuilder package func body(content: Content) -> some View {
    if #available(macOS 26, *) {
      content.windowToolbarFullScreenVisibility(.onHover).toolbarBackgroundVisibility(.hidden, for: .windowToolbar).toolbar { ToolbarItem { Color.clear.frame(width: 0, height: 0) }.hidden() }
    } else {
      content.background(EmptyToolbar())
    }
  }
  package init() {}
}
/* below macOS 26 an empty AppKit toolbar, only for the title bar's height, as Notes' and Text's windows have: SwiftUI's
   item, hidden, took every click over the headers there (macOS 15.7) */
package struct EmptyToolbar: NSViewRepresentable {
  package func makeNSView(context: Context) -> Holder { Holder() }
  package func updateNSView(_ v: Holder, context: Context) {}
  package final class Holder: NSView {
    package override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let w = window, w.toolbar == nil else { return }
      w.toolbar = NSToolbar(identifier: "frame")
      w.toolbarStyle = .unified
      TitleBarThrough.install(w)
    }
  }
}
/* macOS 15's toolbar view, empty or not, takes every click over the title bar's height, the headers' controls under it
   too (macOS 15.7, the header trial): a view over it, under the window's buttons, hands each hit to the content, as
   TitleStrip.Through does for the strip on 26 and 27. The window's move is the window server's and is not changed */
@MainActor package enum TitleBarThrough {
  package static func install(_ w: NSWindow) {
    if #available(macOS 26, *) { return }
    guard let close = w.standardWindowButton(.closeButton), let bar = close.superview, !bar.subviews.contains(where: { $0 is Over }) else { return }
    let over = Over(frame: bar.bounds)
    over.autoresizingMask = [.width, .height]
    bar.addSubview(over, positioned: .below, relativeTo: close)
  }
  /* AppKit adds the toolbar's view after the toolbar is set, over what lies there: kept right under the buttons */
  package final class Over: TitleStrip.Through {
    package override func layout() {
      super.layout()
      guard let bar = superview, let close = window?.standardWindowButton(.closeButton), close.superview === bar,
            let at = bar.subviews.firstIndex(of: self), let buttons = bar.subviews.firstIndex(of: close), at + 1 != buttons else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, let bar = self.superview, let close = self.window?.standardWindowButton(.closeButton) else { return }
        bar.addSubview(self, positioned: .below, relativeTo: close)
      }
    }
  }
}

@MainActor package enum TitleBar {
  /* Desktop & Dock, "Double-click a window's title bar to": left unset, AppKit's registered default reads Maximize
     (macOS 26.6 and 27.2). Fill has no public call: it zooms, as an Electron app's does */
  package static func doubleClick(_ w: NSWindow?) {
    guard let w else { return }
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize" {
    case "Minimize": w.performMiniaturize(nil)
    case "None": break
    default: w.performZoom(nil)
    }
  }
}

/* the title bar made `height` tall, from the window's top: an empty accessory under the toolbar. Changed from inside
   SwiftUI's update the window grew by the accessory's height at each layout pass until the screen stopped it (macOS
   27.2, 14 passes); changed after the update, the window keeps its frame. */
package struct TitleStrip: NSViewRepresentable {
  package var height: CGFloat
  package func makeNSView(context: Context) -> Holder { Holder() }
  package func updateNSView(_ v: Holder, context: Context) { v.height = height }
  package final class Holder: NSView {
    package var height: CGFloat = 0 { didSet { if height != oldValue { placeLater() } } }
    private var accessory: NSTitlebarAccessoryViewController?
    private var placing = false
    package override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); placeLater() }
    private func placeLater() {
      guard !placing else { return }
      placing = true
      DispatchQueue.main.async { [weak self] in self?.placing = false; self?.place() }
    }
    private func place() {
      guard let w = window else { return }
      let added = accessory?.view.frame.height ?? 0
      let bar = w.frame.height - w.contentLayoutRect.maxY - added
      let extra = w.styleMask.contains(.fullScreen) ? 0 : max(0, (height - bar).rounded())
      if extra == added { return }
      if extra == 0 {
        if let a = accessory, let i = w.titlebarAccessoryViewControllers.firstIndex(of: a) { w.removeTitlebarAccessoryViewController(at: i) }
        accessory = nil
      } else if let a = accessory {
        a.view.frame.size.height = extra
      } else {
        let a = NSTitlebarAccessoryViewController()
        a.layoutAttribute = .bottom
        a.view = Through(frame: NSRect(x: 0, y: 0, width: 1, height: extra))
        a.fullScreenMinHeight = 0
        accessory = a
        w.addTitlebarAccessoryViewController(a)
      }
    }
  }
  /* AppKit's accessory container keeps every click in its area, even one its subview refuses (macOS 27.2); handing the
     hit to the content's view makes the controls under the strip take their clicks. The window's move is the window
     server's, from the title-bar area, and is not changed by this. */
  package class Through: NSView {
    package override func hitTest(_ point: NSPoint) -> NSView? {
      /* in full screen macOS 15 puts the title bar in a window of its own, whose content holds this view: asked there,
         it would ask itself again until the stack ran out (macOS 15.7, the full-screen trial) */
      guard let s = superview, let c = window?.contentView, let cs = c.superview, !isDescendant(of: c) else { return nil }
      return c.hitTest(cs.convert(s.convert(point, to: nil), from: nil))
    }
  }
  package init(height: CGFloat) { self.height = height }
}
