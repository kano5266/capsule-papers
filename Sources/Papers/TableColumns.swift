/* a table's columns, the papers' and the people's alike, kept as they are left, as the Finder's lists are customised */
import AppKit

@MainActor final class TableColumns<R> {
  struct Spec {
    let id: String, name: String, width: CGFloat, min: CGFloat, max: CGFloat
    var hidden = false, fixed = false
    var order: ((SortOrder) -> KeyPathComparator<R>)?   /* none: not sorted by */
  }
  let specs: [Spec]
  let first: NSUserInterfaceItemIdentifier
  private let kept: String, swiftUI: String
  private lazy var menu = HeaderMenu(first: first) { [weak self] t in self?.save(t) }

  init(kept: String, swiftUI: String, _ specs: [Spec]) {
    self.kept = kept; self.swiftUI = swiftUI; self.specs = specs
    first = NSUserInterfaceItemIdentifier(specs[0].id)
  }

  func make() -> [NSTableColumn] {
    specs.map { s in
      let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(s.id))
      c.title = s.name
      c.width = s.width; c.minWidth = s.min; c.maxWidth = s.max
      c.isHidden = s.hidden
      c.resizingMask = s.fixed ? [] : [.userResizingMask, .autoresizingMask]
      c.sortDescriptorPrototype = s.order == nil ? nil : NSSortDescriptor(key: s.id, ascending: true)
      c.headerCell = BareHeaderCell.made(for: c)
      return c
    }
  }

  func descriptors(for order: [KeyPathComparator<R>]) -> [NSSortDescriptor] {
    order.compactMap { o in
      specs.first { $0.order?(.forward).keyPath == o.keyPath }.map { NSSortDescriptor(key: $0.id, ascending: o.order == .forward) }
    }
  }
  func order(for d: NSSortDescriptor) -> KeyPathComparator<R>? {
    specs.first { $0.id == d.key }?.order?(d.ascending ? .forward : .reverse)
  }

  /* ---------- kept ---------- */

  func save(_ t: NSTableView) {
    pending?.cancel(); pending = nil
    UserDefaults.standard.set(t.tableColumns.map { ["id": $0.identifier.rawValue, "width": $0.width, "hidden": $0.isHidden] as [String: Any] }, forKey: kept)
  }
  /* a resize saved once the widths rest: a card sliding beside the table resizes its columns on every frame of the
     slide, and each save wrote the settings */
  private var pending: DispatchWorkItem?
  func saveSoon(_ t: NSTableView) {
    pending?.cancel()
    let w = DispatchWorkItem { [weak self, weak t] in MainActor.assumeIsolated { if let t { self?.save(t) } } }
    pending = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
  }
  /* at the first launch with this table, as SwiftUI's table left them */
  func restore(_ t: NSTableView) {
    if let w = pending { pending = nil; w.perform() }
    var left: [(id: String, width: CGFloat?, hidden: Bool?)] = []
    if let k = UserDefaults.standard.array(forKey: kept) as? [[String: Any]] {
      left = k.compactMap { d in (d["id"] as? String).map { ($0, (d["width"] as? Double).map { CGFloat($0) }, d["hidden"] as? Bool) } }
    } else if let data = UserDefaults.standard.data(forKey: swiftUI),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      let id = { (c: Any) in (((c as? [String: Any])?["base"] as? [String: Any])?["explicit"] as? [String: Any])?["_0"] as? String }
      var state: [String: [String: Any]] = [:]
      let per = j["perColumnState"] as? [Any] ?? []
      for i in stride(from: 0, to: per.count - 1, by: 2) { if let k = id(per[i]), let s = per[i + 1] as? [String: Any] { state[k] = s } }
      left = ((j["columnOrder"] as? [Any]) ?? []).compactMap(id).map { k in
        let s = state[k]
        let v = s?["visibility"] as? [String: Any]
        return (k, (s?["currentWidth"] as? Double).map { CGFloat($0) }, v?["hidden"] != nil ? true : v?["visible"] != nil ? false : nil)
      }
    }
    var at = 0
    for l in left {
      guard let c = t.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(l.id)), let from = t.tableColumns.firstIndex(of: c) else { continue }
      if c.identifier != first && at == 0 { at = 1 }
      if from != at { t.moveColumn(from, toColumn: at) }
      at += 1
      if let w = l.width, c.resizingMask.contains(.userResizingMask) { c.width = min(max(w, c.minWidth), c.maxWidth) }
      if let h = l.hidden, c.identifier != first { c.isHidden = h }
    }
  }

  func headerMenu(for t: NSTableView) -> NSMenu {
    let m = NSMenu()
    menu.table = t
    m.delegate = menu
    return m
  }
}

@MainActor final class HeaderMenu: NSObject, NSMenuDelegate {
  weak var table: NSTableView?
  private let first: NSUserInterfaceItemIdentifier
  private let save: (NSTableView) -> Void
  init(first: NSUserInterfaceItemIdentifier, save: @escaping (NSTableView) -> Void) { self.first = first; self.save = save }

  func menuNeedsUpdate(_ m: NSMenu) {
    m.removeAllItems()
    guard let t = table else { return }
    for c in t.tableColumns where c.identifier != first {
      let item = NSMenuItem(title: c.title.isEmpty ? String(localized: "Starred") : c.title, action: #selector(toggle(_:)), keyEquivalent: "")
      if c.title.isEmpty, let star = NSImage(systemSymbolName: "star", accessibilityDescription: String(localized: "Starred")) {
        let a = NSTextAttachment(); a.image = star
        item.attributedTitle = NSAttributedString(attachment: a)
      }
      item.target = self
      item.representedObject = c
      item.state = c.isHidden ? .off : .on
      m.addItem(item)
    }
  }
  @objc func toggle(_ item: NSMenuItem) {
    guard let c = item.representedObject as? NSTableColumn, let t = table else { return }
    c.isHidden.toggle()
    save(t)
  }
}

/* a word or a line, the label as wide as the cell and centred in it, laid out by frames as TitleCellView is */
final class TextCellView: NSTableCellView {
  override func layout() {
    super.layout()
    guard let f = textField else { return }
    let h = f.intrinsicContentSize.height
    f.frame = backingAlignedRect(f.frame(forAlignmentRect: NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)), options: .alignAllEdgesNearest)
  }
}

/* the cells a table makes once for a column and reuses as rows scroll */
@MainActor enum Cells {
  static func made<V: NSView>(_ id: String, in t: NSTableView, into: NSView? = nil, _ make: (NSUserInterfaceItemIdentifier) -> V) -> V {
    let ident = NSUserInterfaceItemIdentifier("cell." + id)
    return into as? V ?? t.makeView(withIdentifier: ident, owner: nil) as? V ?? make(ident)
  }

  static func text(_ id: String, in t: NSTableView, into: NSView? = nil, _ s: String, mono: Bool = false, digits: Bool = false, grey: Bool = false, dim: Bool = false, tip: String? = nil) -> NSView {
    let ident = NSUserInterfaceItemIdentifier("text." + id)
    let cell = into as? NSTableCellView ?? t.makeView(withIdentifier: ident, owner: nil) as? NSTableCellView ?? {
      let c = TextCellView()
      c.identifier = ident
      let f = NSTextField(labelWithString: "")
      f.lineBreakMode = .byTruncatingTail
      f.font = mono ? .monospacedSystemFont(ofSize: 12, weight: .regular) : digits ? .monospacedDigitSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13)
      c.addSubview(f)
      c.textField = f
      return c
    }()
    cell.textField?.stringValue = s
    cell.textField?.textColor = grey || dim ? .secondaryLabelColor : .labelColor
    cell.textField?.toolTip = tip
    return cell
  }
}
