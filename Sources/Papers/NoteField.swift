/* a paper's note as it is written, in Plain's text view. The highlighting changes attributes only, as each edit is
   processed, so the caret, the selection and the undo history stay the text view's own: SwiftUI's rich TextEditor,
   restyled after each change, leaves steps of its own in the undo history */
import AppKit
import SwiftUI
import PapersCore

struct NoteField: NSViewRepresentable {
  @Binding var text: String
  var save: () -> Void = {}   /* :w and ⌘S */
  var said: NoteSaid? = nil
  var bars: CGFloat = 0   /* the card's header over it */
  var folder: URL? = nil      /* the paper's folder, which the note's pictures are read against */
  @AppStorage("noteVim") private var vim = false
  @AppStorage("noteLive") private var live = true

  static let base = NSFont.preferredFont(forTextStyle: .body)

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  /* vim's footer's type: the size its words are measured from and its row's height, as Slides' source at a smaller size */
  static let footerSize: CGFloat = 15, footerLine: CGFloat = 24

  func makeNSView(context: Context) -> NSView {
    let view = NoteTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    let scroll = BareScroll()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = view
    view.minSize = .zero
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.delegate = context.coordinator
    view.base = folder
    /* a pasted or dropped picture kept in papers/<key>/.assets/, which Papers skips as a dot name */
    let coordinator = context.coordinator
    coordinator.folder = folder
    view.keepPicture = { [weak coordinator] item in
      guard let dir = coordinator?.folder else { return nil }
      let key = dir.lastPathComponent
      guard let kept = try? Pictures.keep(item, in: dir.appendingPathComponent(".assets"), pasted: "\(key)-\(Pictures.stamp())") else { return nil }
      return Pictures.link(kept, from: dir)
    }
    view.isLive = live
    view.setText(text)
    /* vim's line unseen, heard by the footer, as in Capsule Slides */
    let bar = VimBar()
    bar.textView = view
    bar.drawsSeparator = false
    bar.isHidden = true
    view.chrome = bar
    let footer = Footer(bar: bar)
    footer.type(Self.footerSize, line: Self.footerLine)
    footer.showsPosition = true
    let word = FileWord(footer: footer)
    word.retry = { [weak bar] in bar?.onSave?() }
    word.onShow = { [weak coordinator] in coordinator?.place() }
    said?.word = word
    coordinator.word = word
    let box = NSView()
    for v in [scroll, bar, footer] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: box.topAnchor), scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor),
      bar.leadingAnchor.constraint(equalTo: box.leadingAnchor), bar.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      bar.bottomAnchor.constraint(equalTo: box.bottomAnchor), bar.heightAnchor.constraint(equalToConstant: 0),
      footer.leadingAnchor.constraint(equalTo: box.leadingAnchor), footer.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      footer.topAnchor.constraint(equalTo: box.topAnchor), footer.bottomAnchor.constraint(equalTo: box.bottomAnchor),
    ])
    context.coordinator.view = view; context.coordinator.bar = bar; context.coordinator.footer = footer
    TextFind.of(view).footer = footer
    DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    return box
  }

  func updateNSView(_ box: NSView, context: Context) {
    let c = context.coordinator
    guard let view = c.view else { return }
    c.bar?.onSave = save
    view.onSaveKey = save
    if view.base != folder { view.base = folder; c.folder = folder; view.relive() }
    (view.enclosingScrollView as? BareScroll)?.bars = NSEdgeInsets(top: bars, left: 0, bottom: vim ? c.footer?.room ?? 0 : 0, right: 0)
    view.isLive = live
    if view.string != text { view.setText(text) }
    if vim, view.editor == nil {
      if !Self.engineSet { Self.engineSet = true; VimTextView.setOption("pcre", false) }   /* Vim's regexps, as Slides' */
      view.attachVim(tabSize: 2, indentUnit: 2)
      view.flush()
    }
    if !vim, view.editor != nil { view.detachVim() }
    c.vim = vim
    c.word?.vim = vim
    c.place()
  }
  @MainActor private static var engineSet = false

  final class Coordinator: NSObject, NSTextViewDelegate {
    let text: Binding<String>
    weak var view: NoteTextView?
    weak var bar: VimBar?
    weak var footer: Footer?
    var word: FileWord?
    var vim = true
    var folder: URL?
    init(text: Binding<String>) { self.text = text }
    @MainActor func place() { footer?.show(vim || !(word?.word.isEmpty ?? true)) }

    func textDidChange(_ n: Notification) {
      guard let view = n.object as? NSTextView else { return }
      text.wrappedValue = view.string
      view.typingAttributes = [.font: NoteField.base, .foregroundColor: NSColor.labelColor]
    }
  }
}

final class NoteTextView: LiveTextView {
  /* ⌘S in the note: Papers has no Save of its own to send it to */
  var onSaveKey: (() -> Void)?
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if window?.firstResponder === self, event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
       event.charactersIgnoringModifiers == "s", let save = onSaveKey { save(); return true }
    return super.performKeyEquivalent(with: event)
  }
  override init(frame: NSRect) { super.init(frame: frame); look() }
  override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer); look() }
  required init?(coder: NSCoder) { fatalError("made in code") }

  private func look() {
    drawsBackground = false
    focusRingType = .none
    font = NoteField.base
    textContainerInset = NSSize(width: 15, height: 8)   /* the text where SwiftUI's TextEditor set it, inside the card's edges */
    typingAttributes = [.font: NoteField.base, .foregroundColor: NSColor.labelColor]
    style = Self.compact
    math = { tex, size, display in NoteMath.picture(tex, size: size, display: display) }
  }

  /* the note's own look, compact, for the side panel, not Capsule Text's */
  static let compact: LiveStyle = {
    var s = LiveStyle()
    s.code = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
    s.codeGround = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.035) }
    s.codePad = NSSize(width: 10, height: 8)
    s.codeLine = 16 / 11.5
    s.radius = 0
    s.openTables = true
    s.columnRules = false
    s.tableFont = .systemFont(ofSize: 12)
    s.cellPad = NSSize(width: 10, height: 4)
    return s
  }()

  override func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
    super.textStorage(storage, didProcessEditing: mask, range: range, changeInLength: delta)
    guard mask.contains(.editedCharacters), !isLive else { return }   /* live: dressed again once the edit is in */
    paintSource(storage)
  }
  func restyle() { relive() }
  override func paintSource(_ storage: NSTextStorage) {
    let all = NSRange(location: 0, length: storage.length)
    storage.setAttributes([.font: NoteField.base, .foregroundColor: NSColor.labelColor], range: all)
    for span in NoteMarkup.spans(storage.string) where NSMaxRange(span.range) <= storage.length {
      storage.addAttributes(NoteMarkup.attributes(span.kind, base: NoteField.base), range: span.range)
    }
  }
}
