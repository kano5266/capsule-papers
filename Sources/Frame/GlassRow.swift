/* a chosen row of an AppKit table as a pill of glass, inset where the system drew its highlight; under the blur, a pill
   of the buttons' blur (BlurPill) */
import AppKit
import SwiftUI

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
      for p in pills.allObjects where !p.isHidden && tint(of: p) != nil { set(p, tint: t) }   /* none: a row not emphasized, or one a drag left behind */
    }
  }
  static func tint(of p: NSView) -> NSColor? {
    if #available(macOS 26, *), let g = p as? NSGlassEffectView { return g.tintColor }
    return (p as? BlurPill)?.tint
  }
  private static func set(_ p: NSView, tint: NSColor?) {
    if #available(macOS 26, *), let g = p as? NSGlassEffectView { g.tintColor = tint } else if let b = p as? BlurPill { b.tint = tint }
  }

  /* for Proof's `check pills` */
  static var shownTints: [String] {
    pills.allObjects.filter { !$0.isHidden }.map { p in
      guard let c = tint(of: p)?.usingColorSpace(.sRGB) else { return "none" }
      return String(format: "#%02X%02X%02X@%.2f", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255), c.alphaComponent)
    }
  }

  /* washed only while emphasized (AppKit sets it on each row view as its table or window gains or loses the keys),
     clear glass or the blur's grey otherwise, as the system's own selection turns grey; `tint` nil for a row a drag has
     left behind */
  static func show(_ row: NSTableRowView, tint: NSColor?) {
    let made = row.subviews.first { $0.identifier == pill }
    if #unavailable(macOS 27) { ink(row) }
    guard row.isSelected else { made?.isHidden = true; return }
    let p = made ?? {
      let p: NSView
      if !Blur.drawn, #available(macOS 26, *) { let g = NSGlassEffectView(); g.cornerRadius = 8; p = g } else { p = BlurPill() }
      p.identifier = pill
      p.autoresizingMask = [.width, .height]
      row.addSubview(p, positioned: .below, relativeTo: nil)
      pills.add(p); watch()
      return p
    }()
    p.frame = row.bounds.insetBy(dx: 10, dy: 1)
    set(p, tint: row.isEmphasized ? tint : nil)
    p.isHidden = false
  }

  /* macOS 26 draws a chosen sidebar row's text in labelColor as the accent colour, whatever the table's highlight style
     (measured in a 26.6 VM, a cell's text field linked as its textField); a row left with textColor stayed white there
     until something drew it again. A colour of the frame's own it leaves as it is. Only text in labelColor is changed,
     and changed back when the row is no longer chosen. */
  static let ink = NSColor(name: "capsule.chosenText") { a in
    a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
  }
  private static func ink(_ row: NSTableRowView) {
    for case let cell as NSTableCellView in row.subviews {
      guard let t = cell.textField else { continue }
      if row.isSelected, t.textColor == .labelColor { t.textColor = ink }
      else if !row.isSelected, t.textColor == ink { t.textColor = .labelColor }
    }
  }
}

/* for a table whose rows the app makes itself; the table's own highlight is to be off (selectionHighlightStyle .none) */
final class GlassRowView: NSTableRowView {
  override var isSelected: Bool { didSet { GlassRow.show(self, tint: GlassRow.tint) } }
  override var isEmphasized: Bool { didSet { GlassRow.show(self, tint: GlassRow.tint) } }
  override func layout() { super.layout(); GlassRow.show(self, tint: GlassRow.tint) }
}

/* the buttons' blur (BlurFace) for a chosen row: the app colour at the chosen strength while its list has the keys, the
   system's grey for a selection whose list has not */
final class BlurPill: NSHostingView<AnyView> {
  var tint: NSColor? { didSet { if tint != oldValue { draw() } } }
  private var radius: CGFloat = 8
  init(radius: CGFloat = 8) { self.radius = radius; super.init(rootView: AnyView(EmptyView())); draw() }
  required init(rootView: AnyView) { super.init(rootView: rootView) }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  private func draw() { rootView = AnyView(BlurPillFace(tinted: tint != nil, radius: radius).environment(\.appColour, AppColour.chosen()).environment(\.appColourSet, true)) }
}
private struct BlurPillFace: View {
  let tinted: Bool, radius: CGFloat
  @AppSetting(\.appColour, "GlassRow's pill") private var colour
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    ZStack {
      BlurFace(shape: shape, glass: tinted ? TintedGlass.chosenGlass(colour) : .regular)
      if !tinted { shape.inset(by: 0.5).fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor)) }
    }
  }
}
