/* finding in the text: in vim's footer while vim is on, else in a capsule of its own at the card's top right */
import AppKit

@MainActor package final class TextFind: NSObject, NSTextFieldDelegate {
  /// Kept beside the view, never by it: the view is also compiled where no find is.
  package static func of(_ view: AnchoredTextView) -> TextFind {
    if let f = finds.object(forKey: view) { return f }
    let f = TextFind(view: view); finds.setObject(f, forKey: view); return f
  }
  private static let finds = NSMapTable<AnchoredTextView, TextFind>.weakToStrongObjects()
  /// Papers' ⌘F finds in the note only when this is not nil, else in the library.
  package static var focused: TextFind? {
    let responder = NSApp.keyWindow?.firstResponder
    if let editor = responder as? NSText, let field = editor.delegate as? NSTextField, let f = field.delegate as? TextFind { return f }
    if let v = responder as? AnchoredTextView { return of(v) }
    return nil
  }
  /// Else the one text view the window shows: Notes' note while the list has the keys.
  package static var front: TextFind? {
    guard let window = NSApp.keyWindow else { return nil }
    if let f = focused { return f }
    func shown(_ v: NSView) -> AnchoredTextView? {
      if v.isHidden { return nil }
      if let t = v as? AnchoredTextView { return t }
      return v.subviews.lazy.compactMap(shown).first
    }
    return window.contentView.flatMap(shown).map(of)
  }

  package weak var view: AnchoredTextView?
  package var footer: Footer?
  /// For the app to mark its own again.
  package var onClose: (() -> Void)?
  package let field = NSTextField(), count = NSTextField(labelWithString: "")
  package let previous = NSButton(), next = NSButton(), close = NSButton()
  package private(set) var isOpen = false
  private var matches: [NSRange] = [], current = -1
  private var again: DispatchWorkItem?
  private let capsule = GlassBox(), row = NSStackView()
  private lazy var held: [NSLayoutConstraint] = [field.widthAnchor.constraint(greaterThanOrEqualToConstant: 160)]
    + [previous, next, close].map { $0.widthAnchor.constraint(equalToConstant: 22) }

  package var footerViews: [NSView] { [field, count, previous, next, close] }

  private init(view: AnchoredTextView) {
    self.view = view
    super.init()
    /* not at each letter: a long note is searched in tens of milliseconds */
    NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: view, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isOpen else { return }
        self.again?.cancel()
        let work = DispatchWorkItem { [weak self] in
          guard let self, self.isOpen else { return }
          self.search(from: self.current >= 0 && self.current < self.matches.count ? self.matches[self.current].location : 0, reveal: false)   /* the view left where it is typed in */
        }
        self.again = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
      }
    }
    field.placeholderString = String(localized: "Find")
    field.font = .systemFont(ofSize: 13)
    field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
    field.delegate = self
    field.cell?.isScrollable = true; field.cell?.usesSingleLineMode = true
    field.setContentHuggingPriority(.init(1), for: .horizontal)
    count.textColor = .secondaryLabelColor
    count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    for (b, symbol, name, action) in [(previous, "chevron.up", String(localized: "Previous"), #selector(goPrevious)),
                                      (next, "chevron.down", String(localized: "Next"), #selector(goNext)), (close, "xmark", String(localized: "Close"), #selector(shut))] {
      b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
      b.isBordered = false; b.bezelStyle = .regularSquare; b.contentTintColor = .secondaryLabelColor
      b.target = self; b.action = action
      b.setContentHuggingPriority(.required, for: .horizontal)
    }
  }

  /* ---------- open, close ---------- */

  package func open() {
    guard let view, let window = view.window else { return }
    let selected = view.selectedRange()
    if selected.length > 0, selected.length < 200 { field.stringValue = (view.string as NSString).substring(with: selected) }
    if !isOpen {
      isOpen = true
      if let footer, footer.window != nil, view.editor != nil { footer.finding = self } else { showCapsule() }
    }
    window.makeFirstResponder(field)
    field.currentEditor()?.selectAll(nil)
    search(from: view.selectedRange().location)
  }

  @objc package func shut() {
    guard isOpen else { return }
    isOpen = false
    again?.cancel()
    footer?.finding = nil
    NSLayoutConstraint.deactivate(held)
    capsule.removeFromSuperview()
    view?.mark([]); view?.markCurrent(nil)
    if let v = view {
      if current >= 0, current < matches.count { v.setSelectedRange(NSRange(location: matches[current].location, length: 0)) }
      v.window?.makeFirstResponder(v)
    }
    onClose?()
  }

  /* ---------- finding ---------- */

  private func search(from: Int, reveal: Bool = true) {
    guard let view else { return }
    let s = view.string as NSString, q = field.stringValue
    matches = []
    if !q.isEmpty {
      var at = 0
      while at < s.length {
        let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: NSRange(location: at, length: s.length - at))
        if r.location == NSNotFound { break }
        matches.append(r); at = r.location + max(1, r.length)
      }
    }
    current = matches.isEmpty ? -1 : (matches.firstIndex { $0.location >= from } ?? 0)
    view.mark(matches)   /* once a search: a step marks only the place gone to */
    show(reveal: reveal)
  }
  /// For trials.
  package func type(_ q: String) { field.stringValue = q; search(from: view?.selectedRange().location ?? 0) }
  @objc package func goNext() { step(1) }
  @objc package func goPrevious() { step(-1) }
  package func step(_ by: Int) {
    if !isOpen { open() }
    guard !matches.isEmpty else { return }
    current = (current + by + matches.count) % matches.count
    show()
  }
  private func show(reveal: Bool = true) {
    guard let view else { return }
    if current >= 0 {
      /* the caret to the place, as vim's n puts it: a formula or a picture holding it opens to its source */
      if reveal { view.setSelectedRange(NSRange(location: matches[current].location, length: 0)) }
      if reveal { view.reveal(range: matches[current], margin: 60) }
      view.markCurrent(matches[current])   /* after the scroll: the marks near the place drawn with it */
    } else { view.markCurrent(nil) }
    count.stringValue = field.stringValue.isEmpty ? "" : matches.isEmpty ? String(localized: "Not found") : String(localized: "\(current + 1) of \(matches.count)")
    for b in [previous, next] { b.isEnabled = matches.count > 1 }
    footer?.update()
  }

  package func controlTextDidChange(_ n: Notification) { search(from: view?.selectedRange().location ?? 0) }
  package func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
    switch sel {
    case #selector(NSResponder.insertNewline(_:)): step(NSEvent.modifierFlags.contains(.shift) ? -1 : 1); return true
    case #selector(NSResponder.cancelOperation(_:)): shut(); return true
    default: return false
    }
  }

  /* ---------- a capsule of its own at the card's top right ---------- */

  private func showCapsule() {
    guard let view, let scroll = view.enclosingScrollView, let card = scroll.superview else { return }
    capsule.cornerRadius = 16
    row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 6
    row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 6)
    for v in row.arrangedSubviews { row.removeArrangedSubview(v); v.removeFromSuperview() }
    let mag = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) ?? NSImage())
    mag.contentTintColor = .secondaryLabelColor
    for v in [mag, field, count, previous, next, close] as [NSView] { v.isHidden = false; v.translatesAutoresizingMaskIntoConstraints = false; row.addArrangedSubview(v) }
    NSLayoutConstraint.activate(held)
    capsule.contentView = row
    capsule.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(capsule, positioned: .above, relativeTo: scroll)
    let top = scroll.contentInsets.top
    NSLayoutConstraint.activate([
      capsule.topAnchor.constraint(equalTo: scroll.topAnchor, constant: top + 8),
      capsule.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -14),
      capsule.heightAnchor.constraint(equalToConstant: 32),
      capsule.widthAnchor.constraint(equalToConstant: 330),
    ])
  }
}

/* here, not in the registry, so that an app with no editor (Proof) compiles the registry alone */
extension AppCommands {
  package static let findMenu: [Entry] = [
    .command(.init(id: "edit.find", title: "Find…", key: "f", when: { TextFind.front != nil }, run: { _ in TextFind.front?.open() })),
    .command(.init(id: "edit.findNext", title: "Find Next", key: "g", when: { TextFind.front != nil }, run: { _ in TextFind.front?.step(1) })),
    .command(.init(id: "edit.findPrevious", title: "Find Previous", key: "g", mods: [.command, .shift], when: { TextFind.front != nil },
                   run: { _ in TextFind.front?.step(-1) })),
  ]
}
