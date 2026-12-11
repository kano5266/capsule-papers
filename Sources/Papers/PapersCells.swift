/* the papers' table's cells that hold more than a word, drawn by AppKit: a SwiftUI view in a hosting view each, five a
   row, cost a list switch as much as SwiftUI's table */
import AppKit
import SwiftUI
import PapersCore

/* the dot of a paper not yet looked at leads its title, as Mail's unread dot; no room is kept for it on other rows */
final class TitleCellView: NSTableCellView {
  private let dot = DotView()
  private let chat = NSImageView()   /* its chat's reply not yet seen */
  private let retracted = NSImageView()
  private let icon = NSImageView()
  private let name = NSTextField(labelWithString: "")
  private let doubt = NSImageView()
  private let row = NSStackView()
  /* the dot and the bubble drawn again as Settings' Colour changes: they read the colour only when drawn */
  private static let cells = NSHashTable<TitleCellView>.weakObjects()
  private static var colourWatch: NSKeyValueObservation?
  private static var chatTint: NSColor { NSColor(name: nil) { a in AppColour.chosen().pen(night: a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) } }

  init(_ ident: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    Self.cells.add(self)
    if Self.colourWatch == nil {
      Self.colourWatch = AppColourChanges.watch { for c in TitleCellView.cells.allObjects { c.dot.needsDisplay = true; c.chat.contentTintColor = TitleCellView.chatTint } }
    }
    identifier = ident
    retracted.image = NSImage(systemSymbolName: "exclamationmark.octagon.fill", accessibilityDescription: String(localized: "Retracted"))
    retracted.contentTintColor = .systemRed
    doubt.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: String(localized: "Looks like another paper"))?
      .withSymbolConfiguration(.init(scale: .small))
    doubt.contentTintColor = .systemOrange
    icon.contentTintColor = .labelColor
    /* the dot's place and colour, a bubble so the two are told apart by shape */
    chat.image = NSImage(systemSymbolName: "text.bubble.fill", accessibilityDescription: String(localized: "Unread reply"))?
      .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
    chat.contentTintColor = Self.chatTint
    chat.toolTip = String(localized: "A reply in Chat you haven't seen")
    name.lineBreakMode = .byTruncatingTail
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for v in [dot, chat, retracted, icon, name, doubt] as [NSView] { row.addArrangedSubview(v) }
    row.orientation = .horizontal
    row.spacing = 5
    row.alignment = .centerY
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    textField = name
    NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                                 row.centerYAnchor.constraint(equalTo: centerYAnchor), dot.widthAnchor.constraint(equalToConstant: 7),
                                 dot.heightAnchor.constraint(equalToConstant: 7)])
  }
  required init?(coder: NSCoder) { fatalError() }

  func show(_ r: Row, new: Bool, chat unseen: Bool = false, doubt d: LibraryInfo.Doubt?) {
    chat.isHidden = !unseen || r.file != nil
    if let f = r.file {
      name.stringValue = f
      name.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
      icon.image = NSImage(systemSymbolName: Row.symbol(f, folder: r.paper.folders.contains(f)), accessibilityDescription: nil)
      icon.isHidden = false
      dot.isHidden = true
      retracted.isHidden = true
    } else {
      name.stringValue = r.title
      name.font = .systemFont(ofSize: 13)
      icon.isHidden = true
      dot.isHidden = !new
      let notice = r.paper.entry["retraction"]   /* retracted, as Crossref records it */
      retracted.isHidden = notice == nil
      retracted.toolTip = notice.map { String(localized: "Retracted (\($0))") }
    }
    name.toolTip = r.title
    doubt.isHidden = d == nil
    doubt.toolTip = d.map { String(localized: "Looks like “\($0.title ?? $0.id)” (\($0.id))") }
  }

  private final class DotView: NSView {
    override func draw(_ r: NSRect) {
      AppColour.chosen().pen(night: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua).setFill()
      NSBezierPath(ovalIn: bounds).fill()
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { String(localized: "New", comment: "a paper just added, not yet looked at") }
  }
}

final class StarCellView: NSTableCellView {
  private var on = false
  private var over = false
  private var toggle: () -> Void = {}

  init(_ ident: NSUserInterfaceItemIdentifier) { super.init(frame: .zero); identifier = ident }
  required init?(coder: NSCoder) { fatalError() }

  func show(on: Bool, _ toggle: @escaping () -> Void) {
    self.on = on; self.toggle = toggle
    toolTip = on ? String(localized: "Unstar (⇧⌘L)") : String(localized: "Star (⇧⌘L)", comment: "verb")
    needsDisplay = true
  }
  override func draw(_ r: NSRect) {
    guard on || over, let star = NSImage(systemSymbolName: on ? "star.fill" : "star", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 13, weight: .regular).applying(.init(paletteColors: [on ? .systemYellow : .tertiaryLabelColor]))) else { return }
    let s = star.size
    star.draw(in: NSRect(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2, width: s.width, height: s.height))
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with e: NSEvent) { over = true; needsDisplay = true }
  override func mouseExited(with e: NSEvent) { over = false; needsDisplay = true }
  override func mouseDown(with e: NSEvent) {}
  override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { toggle() } }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
  override func accessibilityLabel() -> String? { on ? String(localized: "Starred") : String(localized: "Not starred") }
  override func accessibilityPerformPress() -> Bool { toggle(); return true }
}

final class ReadingCellView: NSTableCellView {
  private var reading: Reading?
  private var over = false
  private var turn: () -> Void = {}

  init(_ ident: NSUserInterfaceItemIdentifier) { super.init(frame: .zero); identifier = ident }
  required init?(coder: NSCoder) { fatalError() }

  func show(_ reading: Reading?, _ turn: @escaping () -> Void) {
    self.reading = reading; self.turn = turn
    toolTip = reading == nil ? String(localized: "Mark as To Read") : reading == .toRead ? String(localized: "Mark as Read") : String(localized: "Clear Reading Status")
    needsDisplay = true
  }
  override func draw(_ r: NSRect) {
    guard reading != nil || over else { return }
    let ink: NSColor = reading == .toRead ? .systemOrange : reading == .read ? .systemGray : .tertiaryLabelColor
    let word = NSAttributedString(string: (reading ?? .toRead).label,
                                  attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: ink])
    let w = word.size()
    let chip = NSRect(x: 0.6, y: (bounds.height - 18) / 2 + 0.6, width: ceil(w.width) + 14 - 1.2, height: 18 - 1.2)
    let capsule = NSBezierPath(roundedRect: chip, xRadius: chip.height / 2, yRadius: chip.height / 2)
    capsule.lineWidth = 1.2
    ink.setStroke(); capsule.stroke()
    word.draw(at: NSPoint(x: 7, y: (bounds.height - w.height) / 2))
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with e: NSEvent) { over = true; needsDisplay = true }
  override func mouseExited(with e: NSEvent) { over = false; needsDisplay = true }
  override func mouseDown(with e: NSEvent) {}
  override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { turn() } }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .button }
  override func accessibilityLabel() -> String? { reading.map { String(localized: "Reading Status: \($0.label)") } ?? String(localized: "No Reading Status") }
  override func accessibilityPerformPress() -> Bool { turn(); return true }
}

/* read by VoiceOver as the tags' names, as the HIG's color asks: "Avoid relying solely on color" */
final class TagsCellView: NSTableCellView {
  private var colors: [String?] = []
  private var more = 0
  private var names = ""

  init(_ ident: NSUserInterfaceItemIdentifier) { super.init(frame: .zero); identifier = ident }
  required init?(coder: NSCoder) { fatalError() }

  func show(_ tags: [String], info: LibraryInfo) {
    colors = tags.prefix(5).map { info.color(of: $0) }
    more = max(0, tags.count - 5)
    names = tags.map { $0.replacingOccurrences(of: "/", with: " › ") }.joined(separator: ", ")   /* as the sidebar and Notes write a nested tag */
    toolTip = names.isEmpty ? nil : names
    needsDisplay = true
  }
  override func draw(_ r: NSRect) {
    var x: CGFloat = 0
    let y = (bounds.height - 9) / 2
    for c in colors {
      let dot = NSRect(x: x, y: y, width: 9, height: 9)
      if let c {
        NSColor(TagTint.of(c).mark).setFill(); NSBezierPath(ovalIn: dot).fill()
      } else {
        let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.6, dy: 0.6)); ring.lineWidth = 1.2
        NSColor.secondaryLabelColor.setStroke(); ring.stroke()
      }
      x += 12
    }
    if more > 0 {
      let s = NSAttributedString(string: "+\(more)", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])
      s.draw(at: NSPoint(x: x + 2, y: (bounds.height - s.size().height) / 2))
    }
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityLabel() -> String? { names.isEmpty ? String(localized: "No tags") : names }
}

final class FilesCellView: NSTableCellView {
  private var symbols: [String] = []

  /* drawn again only when told, kept at the left as the column changes width: drawn at every step of a card's resize,
     it took a fifth of the frames' time as the reader's tabs came and went */
  init(_ ident: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero); identifier = ident
    layerContentsRedrawPolicy = .onSetNeedsDisplay; layerContentsPlacement = .left
  }
  required init?(coder: NSCoder) { fatalError() }
  private static var images: [String: NSImage] = [:]
  private static func image(_ s: String) -> NSImage? {
    if let i = images[s] { return i }
    let i = NSImage(systemSymbolName: s, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .regular).applying(.init(paletteColors: [.secondaryLabelColor])))
    images[s] = i
    return i
  }

  func show(_ p: Paper?) {
    guard let p else { symbols = []; needsDisplay = true; return }
    symbols = (p.hasPDF ? ["doc"] : []) + (p.marked.isEmpty ? [] : ["pencil"]) + (p.files.contains(Documents.note(p.key)) ? ["note.text"] : [])
    if p.files.isEmpty { symbols = ["—"] }
    needsDisplay = true
  }
  override func draw(_ r: NSRect) {
    var x: CGFloat = 0
    for s in symbols {
      if s == "—" {
        let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.tertiaryLabelColor])
        t.draw(at: NSPoint(x: x, y: (bounds.height - t.size().height) / 2))
        continue
      }
      guard let i = Self.image(s) else { continue }
      let size = i.size
      i.draw(in: NSRect(x: x, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
      x += size.width + 4
    }
  }
}

final class SymbolCellView: NSTableCellView {
  private var symbol: String?
  init(_ ident: NSUserInterfaceItemIdentifier) { super.init(frame: .zero); identifier = ident }
  required init?(coder: NSCoder) { fatalError() }
  func show(_ symbol: String?) { self.symbol = symbol; needsDisplay = true }
  override func draw(_ r: NSRect) {
    guard let symbol, let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 11, weight: .regular).applying(.init(paletteColors: [.secondaryLabelColor]))) else { return }
    let s = i.size
    i.draw(in: NSRect(x: 0, y: (bounds.height - s.height) / 2, width: s.width, height: s.height))
  }
}
