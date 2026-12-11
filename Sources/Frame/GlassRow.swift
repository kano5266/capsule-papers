/* a chosen row of an AppKit table as a pill of glass, inset where the system drew its highlight */
import AppKit

enum GlassRow {
  static let pill = NSUserInterfaceItemIdentifier("capsule.chosen")
  static var tint: NSColor { AppColour.chosen().toneNS.withAlphaComponent(0.4) }

  /* every pill made, so a change of colour re-tints the chosen rows at once */
  nonisolated(unsafe) private static let pills = NSHashTable<NSView>.weakObjects()
  nonisolated(unsafe) private static var watching: NSKeyValueObservation?
  private static func watch() {
    guard watching == nil else { return }
    watching = AppColourChanges.watch {
      let t = tint
      for case let g as NSGlassEffectView in pills.allObjects where !g.isHidden && g.tintColor != nil { g.tintColor = t }   /* none: a row not emphasized, or one a drag left behind */
    }
  }

  /* for Proof's `check pills` */
  static var shownTints: [String] {
    pills.allObjects.compactMap { $0 as? NSGlassEffectView }.filter { !$0.isHidden }.map { g in
      guard let c = g.tintColor?.usingColorSpace(.sRGB) else { return "none" }
      return String(format: "#%02X%02X%02X@%.2f", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255), c.alphaComponent)
    }
  }

  /* washed only while emphasized (AppKit sets it on each row view as its table or window gains or loses the keys),
     clear otherwise, as the system's own selection turns grey; `tint` nil for a row a drag has left behind */
  static func show(_ row: NSTableRowView, tint: NSColor?) {
    let glass = row.subviews.first { $0.identifier == pill }
    guard row.isSelected else { glass?.isHidden = true; return }
    let g = glass ?? {
      let g = NSGlassEffectView()
      g.identifier = pill
      g.cornerRadius = 8
      g.autoresizingMask = [.width, .height]
      row.addSubview(g, positioned: .below, relativeTo: nil)
      pills.add(g); watch()
      return g
    }()
    g.frame = row.bounds.insetBy(dx: 10, dy: 1)
    (g as? NSGlassEffectView)?.tintColor = row.isEmphasized ? tint : nil
    g.isHidden = false
  }
}

/* for a table whose rows the app makes itself; the table's own highlight is to be off (selectionHighlightStyle .none) */
final class GlassRowView: NSTableRowView {
  override var isSelected: Bool { didSet { GlassRow.show(self, tint: GlassRow.tint) } }
  override var isEmphasized: Bool { didSet { GlassRow.show(self, tint: GlassRow.tint) } }
  override func layout() { super.layout(); GlassRow.show(self, tint: GlassRow.tint) }
}
