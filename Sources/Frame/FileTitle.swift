import SwiftUI

package enum FolderName {
  package static func of(_ dir: URL) -> String {
    let d = dir.path, home = FileManager.default.homeDirectoryForCurrentUser.path
    let cloud = home + "/Library/Mobile Documents/com~apple~CloudDocs/"
    if d.hasPrefix(cloud) { return String(d.dropFirst(cloud.count)) }
    if d == home { return "~" }
    if d.hasPrefix(home + "/") { return "~/" + d.dropFirst(home.count + 1) }
    return d
  }
}

/* ---------- a file's title in a header, as a native window's title ---------- A ⌘-click, a Control-click or a
   right-click shows the path menu: AppKit's pop-up path control, the cell the window's title uses
   (NSThemeDocumentButton's pathCellClicked:), without the control's own Choose…. */
package struct FileTitleLabel: View {
  package let name: String, folder: String
  package var arrow = false   // under the pointer, or while what it opened is open
  package var body: some View {
    HStack(spacing: 6) {
      HStack(spacing: 4) {
        Text(name).font(.title3.weight(.semibold)).lineLimit(1).fixedSize()
        if arrow {
          Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            .transition(.opacity)
        }
      }
      .layoutPriority(1)   /* the name whole; the folder shortened from its start when the line is short of room */
      if !folder.isEmpty { Text(folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head) }
    }
    .contentShape(Rectangle())
  }
  package init(name: String, folder: String, arrow: Bool = false) {
    self.name = name
    self.folder = folder
    self.arrow = arrow
  }
}

package struct FileTitle: View {
  package let name: String, folder: String, url: URL?
  package var opens = false   // a plain click opens something (Text's: the system's popover): the arrow under the pointer
  package var open = false   // what it opened still open: the arrow stays
  package var click: (NSView) -> Void = { _ in }   // a plain click, with the view to hang a popover from
  @State private var over = false
  package var body: some View {
    /* never wider than the line gives it: with a long folder the header grew past the window */
    FileTitleLabel(name: name, folder: folder, arrow: opens && (over || open))
      .fixedSize(horizontal: false, vertical: true)
      .overlay(TitleClicks(url: url, hover: { h in withAnimation(.easeOut(duration: 0.15)) { over = h } }, click: click))
  }
  package init(name: String, folder: String, url: URL?, opens: Bool = false, open: Bool = false, click: @escaping (NSView) -> Void = { _ in }) {
    self.name = name
    self.folder = folder
    self.url = url
    self.opens = opens
    self.open = open
    self.click = click
  }
}

/* the title's presses, AppKit's: a plain click told, ⌘- or Control-click and right-click the path menu */
package struct TitleClicks: NSViewRepresentable {
  package let url: URL?
  package let hover: (Bool) -> Void
  package let click: (NSView) -> Void
  package func makeNSView(context: Context) -> ClickView { ClickView() }
  package func updateNSView(_ v: ClickView, context: Context) { v.url = url; v.hover = hover; v.click = click }

  package final class ClickView: NSView, NSPathControlDelegate {
    package var url: URL? { didSet { if url != oldValue { path.url = url } } }
    package var hover: (Bool) -> Void = { _ in }
    package var click: (NSView) -> Void = { _ in }
    private let path = NSPathControl()
    package override init(frame: NSRect) {
      super.init(frame: frame)
      /* one area for good, following the visible rect by itself: an area replaced with the pointer in it reports an
         exit at once, and the title's width changes at each frame of its arrow's coming */
      addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
      path.pathStyle = .popUp
      path.alphaValue = 0   /* there only for its menu, at the title's place */
      path.delegate = self
      path.target = self; path.action = #selector(chosen)
      path.frame = bounds; path.autoresizingMask = [.width, .height]
      addSubview(path)
    }
    package required init?(coder: NSCoder) { fatalError() }
    package override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    package override func mouseEntered(with e: NSEvent) { hover(true) }
    package override func mouseExited(with e: NSEvent) { hover(false) }
    package override func mouseDown(with e: NSEvent) {
      if !e.modifierFlags.intersection([.command, .control]).isEmpty { menu() } else { click(self) }
    }
    package override func rightMouseDown(with e: NSEvent) { menu() }
    private func menu() { if url != nil { path.performClick(nil) } }
    /* the control's own menu, as the window's title has it: no Choose… and the line after it */
    package func pathControl(_ c: NSPathControl, willPopUp menu: NSMenu) {
      while let first = menu.items.first, first.isSeparatorItem || first.representedObject == nil && first.title.hasSuffix("…") { menu.removeItem(first) }
    }
    /* a part chosen: shown in Finder, the file selected, or a folder with what lies in it on the way to the file */
    @objc private func chosen() {
      guard let file = url, let picked = path.clickedPathItem?.url?.standardizedFileURL else { return }
      var child = file.standardizedFileURL
      while child.deletingLastPathComponent().path != picked.path, child.path != "/", child.path != picked.path { child = child.deletingLastPathComponent() }
      NSWorkspace.shared.activateFileViewerSelecting([child.path == picked.path ? picked : child])
      path.url = url   /* the control set to what was picked: back to the file */
    }
  }
}

/* the system's popover for a document (Name, Tags, Where), as a native window's title shows it: AppKit's unpublished
   NSTitlebarPopoverViewController, found by listing AppKit's classes on macOS 27, given the document as its data
   source; a macOS without it gets the app's own menu. A transient popover closes at the press outside it, before the
   click lands, so a click in the moment after it closed is taken as the click that closed it. */
@MainActor package enum SystemTitle {
  package static var available: Bool { NSClassFromString("NSTitlebarPopoverViewController") != nil }
  private static var shown: NSPopover?, closedAt: TimeInterval = 0
  package static func show(_ doc: NSDocument, from view: NSView, closed: @escaping () -> Void = {}) -> Bool {
    if let p = shown, p.isShown { p.close(); return true }
    if ProcessInfo.processInfo.systemUptime - closedAt < 0.3 { return true }
    let initialise = NSSelectorFromString("initWithDataSource:"), prepare = NSSelectorFromString("prepareViewThenContinue:")
    guard let cls = NSClassFromString("NSTitlebarPopoverViewController") as? NSViewController.Type,
          let made = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject, made.responds(to: initialise),
          let vc = made.perform(initialise, with: doc)?.takeUnretainedValue() as? NSViewController, vc.responds(to: prepare) else { return false }
    let present: @convention(block) () -> Void = { [weak view] in
      DispatchQueue.main.async {
        guard let view, view.window != nil else { return }
        shown?.close()
        let p = NSPopover(); p.contentViewController = vc; p.behavior = .transient
        p.show(relativeTo: view.bounds, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)   /* under the name */
        shown = p
        /* the moment it starts to close (the press outside it), not once its fading is done, which can come after the
           click on the title has landed */
        var closing: NSObjectProtocol?, watch: NSObjectProtocol?
        closing = NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: p, queue: nil) { _ in
          if let closing { NotificationCenter.default.removeObserver(closing) }
          MainActor.assumeIsolated { closedAt = ProcessInfo.processInfo.systemUptime }
        }
        watch = NotificationCenter.default.addObserver(forName: NSPopover.didCloseNotification, object: p, queue: .main) { _ in
          if let watch { NotificationCenter.default.removeObserver(watch) }
          MainActor.assumeIsolated { if shown === p { shown = nil } }
          closed()
        }
      }
    }
    _ = vc.perform(prepare, with: present)
    return true
  }
}
