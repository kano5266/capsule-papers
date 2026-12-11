/* the window's frame, Papers' own and not the system's split view */
import AppKit
import SwiftUI

/* a card is frosted glass, not Liquid Glass, which is made for small controls over varied content and shows next to
   nothing over an even ground */
extension Frame {
  static let card: CGFloat = 320   /* the paper card's least width */
  static let panel: Double = 372   /* the paper card's width until dragged, and after a double-click at its edge */
  static let papers: CGFloat = 380   /* the papers card's least width */
}

/* every card's header, the sidebar's first line too, 44 tall as Text's and Notes' headers; the window's buttons are
   lowered onto its line (Window.swift) */
struct ContentHeader: ViewModifier {
  func body(content: Content) -> some View {
    content.padding(.leading, 16).padding(.trailing, 12).cardHeader()
  }
}

/* as the system's grouped lists set their section headings */
extension View {
  func sectionHeading() -> some View { font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary) }
}

/* a card page's strip under the header, set from the page's first layout: TableLook's pass over the window runs after a
   page is made, and till then the strip the system gives a new scroll view shows. SwiftUI's scrollEdgeEffectHidden does
   not reach the strip a card's header gives */
struct StripHandle: NSViewRepresentable {
  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ v: Handle, context: Context) { v.apply() }
  final class Handle: NSView {
    private var watching = false
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
    override func layout() { super.layout(); apply() }
    func apply() {
      guard let sv = enclosingScrollView else { return }
      TableLook.underHeader(sv)
      TableLook.edge(sv)
      guard !watching else { return }
      watching = true
      sv.contentView.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.apply() }
      }
    }
  }
}
