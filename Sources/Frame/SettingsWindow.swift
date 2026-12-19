/* Settings, one window for every app: its pages as the toolbar's tabs, or one page alone, each in a SettingsForm */
import AppKit
import SwiftUI

/// A page of Settings: titled groups of rows, no scrolling, as tall as its rows and as wide as Settings.
package struct SettingsForm<Content: View>: View {
  private let content: Content
  package init(@ViewBuilder content: () -> Content) { self.content = content() }
  package var body: some View {
    Form { content }
      .formStyle(.grouped)
      .scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
      .frame(width: SettingsWindow.width)
  }
}

@MainActor package enum SettingsWindow {
  static let width: CGFloat = 460
  package struct Tab {
    package let id: String, title: LocalizedStringResource, symbol: String, pane: AnyView
    package init<V: View>(_ id: String, _ title: LocalizedStringResource, symbol: String, _ pane: V) {
      self.id = id; self.title = title; self.symbol = symbol; self.pane = AnyView(pane)
    }
  }
  /// The app's pages, set as it launches and made when Settings first opens. One page shows no tabs.
  package static var tabs: () -> [Tab] = { [] }
  private static var window: NSWindow?
  private static let name = "Settings"

  /// Set by a trial that must leave the screen alone: called in place of showing Settings.
  package static var held: ((String?) -> Void)?

  static func holds(_ w: NSWindow) -> Bool { w === window }

  /// Settings in front, on the page of that id if one is given; the app is not made active.
  package static func show(_ id: String? = nil) {
    if let held { held(id); return }
    let w = window ?? make()
    if let id, let tc = w.contentViewController as? NSTabViewController,
       let i = tc.tabViewItems.firstIndex(where: { $0.identifier as? String == id }) { tc.selectedTabViewItemIndex = i }
    w.makeKeyAndOrderFront(nil)
  }

  private static func make() -> NSWindow {
    let pages = tabs()
    let content: NSViewController, first: NSViewController
    if pages.count == 1 {
      content = NSHostingController(rootView: pages[0].pane); first = content
    } else {
      let tc = NSTabViewController()
      tc.tabStyle = .toolbar
      for t in pages {
        let h = NSHostingController(rootView: t.pane)
        h.sizingOptions = .preferredContentSize
        h.title = String(localized: t.title)
        let item = NSTabViewItem(viewController: h)
        item.identifier = t.id
        item.label = String(localized: t.title)
        item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: nil)
        tc.addTabViewItem(item)
      }
      content = tc; first = tc.tabViewItems.first?.viewController ?? tc
    }
    let w = Window(contentViewController: content)
    if pages.count == 1 { w.title = String(localized: "Settings") } else { w.toolbarStyle = .preference }
    w.styleMask = [.titled, .closable]
    w.isReleasedWhenClosed = false
    /* sized before it is placed: the hosting view has no size until its first layout */
    let size = first.view.fittingSize
    w.setContentSize(size)
    if w.setFrameUsingName(name) {
      let top = w.frame.maxY
      w.setContentSize(size)
      w.setFrameTopLeftPoint(NSPoint(x: w.frame.minX, y: top))
    } else if let s = (NSScreen.main ?? w.screen)?.visibleFrame {
      w.setFrameOrigin(NSPoint(x: (s.midX - w.frame.width / 2).rounded(), y: (s.midY - w.frame.height / 2).rounded()))
    }
    w.setFrameAutosaveName(name)
    window = w
    return w
  }

  /* ⌘W closes Settings in every app: an app's own Close may be answered only by its document windows */
  private final class Window: NSWindow {
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
      if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "w" { performClose(nil); return true }
      return super.performKeyEquivalent(with: e)
    }
  }
}

/// Settings… for an app whose menus SwiftUI makes, in the place of SwiftUI's own Settings scene
package struct SettingsCommands: Commands {
  package init() {}
  package var body: some Commands { CommandGroup(replacing: .appSettings) { AppCommands.shared.button("app.settings") } }
}
