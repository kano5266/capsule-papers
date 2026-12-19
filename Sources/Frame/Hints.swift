/* Vimium's link hints (f) for an app's own windows. What can be pressed is found in the window's accessibility tree,
   from inside, as Vimac and JUMP find it from outside: controls by JUMP's list of roles, and a row only when nothing in
   it is a target (Vimac's rule) */
import AppKit
import SwiftUI

@MainActor public final class Hints {
  public static let shared = Hints()

  /// Its frame is on the screen, in AppKit's coordinates.
  public struct Target {
    public enum Kind: Sendable { case control, row, link, field }
    public let frame: NSRect
    public let kind: Kind
    /// For a report; never shown.
    public var name = ""
    public let press: (_ shifted: Bool) -> Void
    public init(frame: NSRect, kind: Kind, name: String = "", press: @escaping (_ shifted: Bool) -> Void) {
      self.frame = frame; self.kind = kind; self.name = name; self.press = press
    }
  }

  /// Targets the accessibility tree does not hold (check boxes a text view draws itself), asked of each view the walk
  /// meets; nil when the view has none of its own.
  public var sources: [(NSView) -> [Target]?] = []
  /// Targets an app adds once a window, as the labels open (a PDF's links on the pages shown).
  public var windowSources: [(NSWindow) -> [Target]] = []
  /// A row's second action, ⇧ held on the label's last letter, in place of choosing it (opening it in a new tab).
  public var shifted: ((NSTableView, Int) -> Void)?
  /// Asked as a row is labelled, for a list that may move before the press (an edited item going to the top): returns
  /// the row's index at the press, nil once it is gone. Without it, the index as labelled.
  public var follow: ((NSTableView, Int) -> () -> Int?)?
  /// The labels' colour. Glass is lightened until dark letters read on it; solid is drawn as given, its letters white
  /// or dark, whichever stands out more.
  public var tone: () -> NSColor = { .controlAccentColor }
  /// A window's own colour for its labels, in place of `tone`.
  public var toneFor: ((NSWindow) -> NSColor)?

  /// How the labels are drawn; their colour is `tone`.
  public struct Style: Equatable, Sendable {
    /// Glass is drawn from macOS 26; before it, `.glass` is drawn solid.
    public enum Material: Equatable, Sendable { case glass, solid }
    public enum Shape: Equatable, Sendable { case capsule, roundedRectangle(cornerRadius: CGFloat) }
    public var material: Material
    public var shape: Shape
    /// The label's tint: nil, the clear glass at 85 % of the colour lightened (solid: the colour); else the regular
    /// glass (solid: the regular material) under this amount of the colour as it is, its words in the label colour.
    public var tint: Double? = nil
    public init(material: Material = .glass, shape: Shape = .capsule) { self.material = material; self.shape = shape }
  }
  public var style = Style()

  /* Vimium's alphabet */
  nonisolated public static let defaultAlphabet = "sadfjklewcmpgh"
  /// The letters labels are made of, those easiest to reach first; fewer than two different letters, the default.
  public var alphabet = Hints.defaultAlphabet
  static func letters(_ alphabet: String) -> [Character] {
    var seen = Set<Character>()
    let l = alphabet.lowercased().filter { $0.isLetter && seen.insert($0).inserted }
    return l.count >= 2 ? Array(l) : Array(defaultAlphabet)
  }
  private var letters: [Character] = []

  private var view: HintsView?
  private var targets: [(label: String, target: Target)] = []
  private var typed = ""
  private var installed: Any?, keys: Any?, mice: Any?
  private var watching: [NSObjectProtocol] = []
  public var isOpen: Bool { view != nil }

  /* ---------- the keys ---------- */

  /// Whether the keys open the labels over a window: an app's own setting, or its choice of windows.
  public var isEnabled: (NSWindow) -> Bool = { _ in true }
  /// Whether bare f opens the labels; ⌥F always does (an app whose own keys take f turns it off).
  public var bareKey: () -> Bool = { true }

  /// Opens the labels on ⌥F, and on f when no text is being edited. The key is read before the window's views get it,
  /// as a menu's key without ⌘ reaches the menu only once the view with the keys passes it on, and a text never passes
  /// ⌥F on (it types ƒ).
  public func install() {
    guard installed == nil else { return }
    installed = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, !self.isOpen, e.charactersIgnoringModifiers?.lowercased() == "f",
            let w = e.window, w === NSApp.keyWindow, self.isEnabled(w), Self.canOpen(over: w) else { return e }
      let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
      guard mods == [.option] || (mods.isEmpty && self.bareKey() && !Self.takesLetters(w.firstResponder)) else { return e }
      self.open(over: w)
      return nil
    }
  }
  /// Whether letters typed are the responder's own: a text being edited, or a web page, whose scripts may take them.
  static func takesLetters(_ r: NSResponder?) -> Bool {
    if let t = r as? NSText, t.isEditable { return true }
    guard let web = NSClassFromString("WKWebView") else { return false }
    var v = r as? NSView
    while let x = v { if x.isKind(of: web) { return true }; v = x.superview }
    return false
  }
  private static func canOpen(over w: NSWindow) -> Bool {
    w.attachedSheet == nil && w.isVisible && w.styleMask.contains(.titled) && !(w is NSPanel)
  }

  public func toggle() {
    if isOpen { close(); return }
    let w = NSApp.keyWindow ?? NSApp.mainWindow
    if let w, !isEnabled(w) { return }
    guard let w, Self.canOpen(over: w) else { NSSound.beep(); return }
    open(over: w)
  }

  /* ---------- open and close ---------- */

  public func open(over w: NSWindow) {
    if isOpen { close() }
    enhance()
    let found = (find(in: w) + windowSources.flatMap { $0(w) }).sorted(by: Self.readingOrder)
    show(found, over: w)
  }
  /* in lines of 8 points, so the controls of one line read left to right though their edges differ a little */
  private static func readingOrder(_ a: Target, _ b: Target) -> Bool {
    let ya = (a.frame.maxY / 8).rounded(), yb = (b.frame.maxY / 8).rounded()
    return ya != yb ? ya > yb : a.frame.minX < b.frame.minX
  }

  private func show(_ found: [Target], over w: NSWindow) {
    guard !found.isEmpty, let content = w.contentView else { unenhance(); NSSound.beep(); return }
    letters = Self.letters(alphabet)
    let labels = Self.labels(found.count, from: letters)
    targets = zip(labels, found).map { ($0, $1) }
    typed = ""

    /* in the window itself, as glass in a window of its own only blurs what is behind it, where in the same window it
       bends the content under it; over the whole frame, toolbar included, as the system draws a toolbar */
    let top = content.superview ?? content
    let v = HintsView(frame: top.bounds)
    v.autoresizingMask = [.width, .height]
    top.addSubview(v, positioned: .above, relativeTo: nil)
    v.style = style
    v.tone = toneFor?(w) ?? tone()
    v.places = targets.map { (label: $0.label, rect: v.convert(w.convertFromScreen($0.target.frame), from: nil), kind: $0.target.kind) }
    view = v

    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) ?? e }
    mice = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] e in
      self?.close(); return e
    }
    let nc = NotificationCenter.default
    for name in [NSWindow.didResignKeyNotification, NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.willCloseNotification] {
      watching.append(nc.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } })
    }
  }

  public func close() {
    if let keys { NSEvent.removeMonitor(keys) }
    if let mice { NSEvent.removeMonitor(mice) }
    keys = nil; mice = nil
    for o in watching { NotificationCenter.default.removeObserver(o) }
    watching = []
    view?.removeFromSuperview()
    view = nil; targets = []; typed = ""
    /* after a press made as they close */
    DispatchQueue.main.async { [weak self] in if self?.isOpen == false { self?.unenhance() } }
  }

  /// True while a label's target is pressed, for an app that treats a press from the keys apart from a click: the key's
  /// own event is over by then.
  public private(set) var pressing = false


  private func key(_ e: NSEvent) -> NSEvent? {
    let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if mods.contains(.command) { close(); return e }
    if e.keyCode == 53 || (mods.contains(.option) && e.charactersIgnoringModifiers == "f") { close(); return nil }   /* Esc, ⌥F */
    if e.keyCode == 51 { if !typed.isEmpty { typed.removeLast(); view?.typed = typed }; return nil }   /* Backspace */
    guard let c = e.charactersIgnoringModifiers?.lowercased().first else { return nil }
    type(c, shift: mods.contains(.shift))
    return nil
  }
  package func type(_ c: Character, shift: Bool = false) {
    guard letters.contains(c) else { return }
    let t = typed + String(c)
    guard targets.contains(where: { $0.label.hasPrefix(t) }) else { return }   /* as Vimium does */
    if let hit = targets.first(where: { $0.label == t }) {
      close()
      /* after the key's event: a list chosen while it is current reads it, as SwiftUI's list finds a row by its first
         letter */
      DispatchQueue.main.async { [weak self] in
        self?.pressing = true
        hit.target.press(shift)
        self?.pressing = false
      }
    } else {
      typed = t; view?.typed = t
    }
  }

  /* ---------- the labels: Vimium's hintStrings (link_hints.js) ---------- */
  static func labels(_ n: Int, from alphabet: [Character] = Array(defaultAlphabet)) -> [String] {
    guard n > 0 else { return [] }
    var hints = [""], offset = 0
    while hints.count - offset < n || hints.count == 1 {
      let h = hints[offset]; offset += 1
      for c in alphabet { hints.append(String(c) + h) }
    }
    return hints[offset..<(offset + n)].sorted().map { String($0.reversed()) }
  }

  /* ---------- the walk ---------- */

  static let controls: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle",
                                      "AXLink", "AXComboBox", "AXSlider", "AXIncrementor", "AXColorWell"]
  static let fields: Set<String> = ["AXTextField", "AXSearchField"]
  /* the system's keys reach these (⌘W, ⌘M, the arrows) */
  static let passedOver: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
                                        "AXIncrementPage", "AXDecrementPage", "AXIncrementArrow", "AXDecrementArrow"]
  static let notEntered: Set<String> = ["AXScrollBar", "AXMenuBar", "AXMenu", "AXTextArea", "AXStaticText", "AXImage", "AXValueIndicator"]

  /* SwiftUI makes its elements only for an assistive client (8 ms to ask for them on a test window); put back after the
     press, as an element pressed once they are let go may no longer answer, and as JUMP puts it back on a browser */
  private static let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  private var enhancedBefore: Bool?
  private func enhance() {
    guard enhancedBefore == nil else { return }
    let before = NSApp.accessibilityAttributeValue(Self.enhanced) as? Bool ?? false
    enhancedBefore = before
    if !before { NSApp.accessibilitySetValue(true, forAttribute: Self.enhanced) }
  }
  private func unenhance() {
    guard let before = enhancedBefore else { return }
    enhancedBefore = nil
    if !before { NSApp.accessibilitySetValue(false, forAttribute: Self.enhanced) }
  }

  package func find(in w: NSWindow) -> [Target] {
    var out: [Target] = []
    /* a segmented control lists its segments twice */
    var seen = Set<String>()
    func add(_ t: Target) {
      let k = "\(Int(t.frame.minX.rounded())),\(Int(t.frame.minY.rounded())),\(Int(t.frame.width.rounded())),\(Int(t.frame.height.rounded()))"
      if seen.insert(k).inserted { out.append(t) }
    }
    let clip = w.contentLayoutRect.isEmpty ? w.frame : w.convertToScreen(w.contentView?.bounds ?? .zero)

    /* whether anything under `e` was a target */
    @discardableResult func walk(_ e: NSObject, _ clip: NSRect, _ depth: Int, inRow: Bool = false) -> Bool {
      guard depth < 60, out.count < 400 else { return false }
      if Hints.bool(e, "isAccessibilityHidden") == true { return false }
      var own = false
      if let v = e as? NSView {
        if v.isHidden || v.alphaValue < 0.01 { return false }
        for s in sources { if let mine = s(v) { mine.filter { clip.intersects($0.frame) }.forEach(add); own = !mine.isEmpty; break } }
      }
      let role = Hints.string(e, "accessibilityRole") ?? "", sub = Hints.string(e, "accessibilitySubrole") ?? ""
      let f = Hints.frame(e)
      if Hints.passedOver.contains(sub) { return false }
      let enabled = Hints.bool(e, "isAccessibilityEnabled") ?? true
      let visible = f.width >= 2 && f.height >= 2 && clip.contains(NSPoint(x: f.midX, y: f.midY))

      /* the row is the target, not its disclosure triangle (JUMP's rule): → opens it once chosen */
      if inRow, role == "AXDisclosureTriangle" { return false }
      if Hints.controls.contains(role) || Hints.fields.contains(role) {
        guard visible, enabled else { return false }
        let kind: Target.Kind = Hints.fields.contains(role) ? .field : role == "AXLink" ? .link : .control
        let drawn = Hints.toolbarItem(e) ?? f
        add(Target(frame: drawn, kind: kind, name: Hints.name(e)) { _ in Hints.press(e, kind: kind, at: drawn, in: w) })
        return true
      }
      if Hints.notEntered.contains(role) {
        /* a text's tree does not list its subviews (a band of tags laid over a text) */
        guard role == "AXTextArea", let v = e as? NSView else { return own }
        var any = own
        for k in v.subviews where walk(k, clip, depth + 1, inRow: inRow) { any = true }
        return any
      }
      var inner = clip
      if role == "AXScrollArea" { inner = clip.intersection(f); if inner.isEmpty { return false } }
      var any = own
      for k in Hints.children(e) { if walk(k, inner, depth + 1, inRow: inRow || role == "AXRow") { any = true } }
      if role == "AXRow", !any, visible, enabled {
        if let (table, i) = Hints.row(of: e, at: f, in: w) {
          let now = follow?(table, i) ?? { i }
          let shifted = shifted
          add(Target(frame: f, kind: .row, name: "row \(i)") { shift in
            guard let at = now() else { return }
            Hints.choose(table, at, in: w, shifted: shift ? shifted : nil)
          })
        } else {
          add(Target(frame: f, kind: .row, name: "row") { _ in Hints.click(w, at: NSPoint(x: f.minX + min(24, f.width / 2), y: f.midY)) })
        }
        return true
      }
      return any
    }
    walk(w, clip, 0)
    return out
  }

  /* a toolbar item's element answers for the whole toolbar's height; its button is a view of its own inside */
  static func toolbarItem(_ e: NSObject) -> NSRect? {
    guard let v = e as? NSView, String(describing: Swift.type(of: v)).contains("ToolbarItemViewer"),
          let inner = v.subviews.first(where: { !$0.isHidden && $0.frame.height > 4 }), let w = v.window else { return nil }
    return w.convertToScreen(inner.convert(inner.bounds, to: nil))
  }

  /* SwiftUI's elements answer the methods without declaring the protocol; AppKit's rows of a list answer only the old
     interface, and an NSHostingView lists its children only through it */
  private static let old: [String: NSAccessibility.Attribute] = [
    "accessibilityRole": .role, "accessibilitySubrole": .subrole, "accessibilityLabel": .description, "accessibilityTitle": .title,
    "isAccessibilityEnabled": .enabled, "isAccessibilityHidden": .hidden]
  private static func value(_ e: NSObject, _ k: String) -> Any? {
    if e.responds(to: NSSelectorFromString(k)), let v = e.value(forKey: k) { return v }
    return old[k].flatMap { e.accessibilityAttributeValue($0) }
  }
  package static func string(_ e: NSObject, _ k: String) -> String? { (value(e, k) as? String).flatMap { $0.isEmpty ? nil : $0 } }
  package static func bool(_ e: NSObject, _ k: String) -> Bool? { (value(e, k) as? NSNumber)?.boolValue }
  package static func name(_ e: NSObject) -> String { string(e, "accessibilityLabel") ?? string(e, "accessibilityTitle") ?? "" }
  package static func frame(_ e: NSObject) -> NSRect {
    if let f = (value(e, "accessibilityFrame") as? NSValue)?.rectValue, f.width > 0 || f.height > 0 { return f }
    guard let p = (e.accessibilityAttributeValue(.position) as? NSValue)?.pointValue,
          let z = (e.accessibilityAttributeValue(.size) as? NSValue)?.sizeValue else { return .zero }
    /* asked from inside, the old interface's position is in AppKit's coordinates; an outside client gets it flipped */
    return NSRect(origin: p, size: z)
  }
  package static func children(_ e: NSObject) -> [NSObject] {
    var out = (value(e, "accessibilityChildren") as? [NSObject]) ?? []
    for k in (e.accessibilityAttributeValue(.children) as? [NSObject]) ?? [] where !out.contains(where: { $0 === k }) { out.append(k) }
    return out
  }

  /* ---------- pressing ---------- */

  static func press(_ e: NSObject, kind: Target.Kind, at f: NSRect, in w: NSWindow) {
    switch kind {
    case .field:
      if e.accessibilityIsAttributeSettable(.focused) { e.accessibilitySetValue(true, forAttribute: .focused) } else { click(w, at: NSPoint(x: f.midX, y: f.midY)) }
    case .link:
      click(w, at: NSPoint(x: f.minX + min(5, f.width / 2), y: f.minY + min(5, f.height / 2)))
    default:
      if !performPress(e) { click(w, at: NSPoint(x: f.midX, y: f.midY)) }
    }
  }
  private static func performPress(_ e: NSObject) -> Bool {
    let sel = NSSelectorFromString("accessibilityPerformPress")
    guard e.responds(to: sel), let m = class_getInstanceMethod(object_getClass(e), sel) else { return false }
    typealias Press = @convention(c) (AnyObject, Selector) -> Bool
    return unsafeBitCast(method_getImplementation(m), to: Press.self)(e, sel)
  }
  /* read at the row's middle: a row's element is a mock one, reused, which may stand for another row by the press */
  static func row(of e: NSObject, at f: NSRect, in w: NSWindow) -> (NSTableView, Int)? {
    var p: NSObject? = e
    while let x = p, !(x is NSTableView) { p = x.accessibilityAttributeValue(.parent) as? NSObject }
    guard let table = p as? NSTableView else { return nil }
    let i = table.row(at: table.convert(w.convertPoint(fromScreen: NSPoint(x: f.midX, y: f.midY)), from: nil))
    return i >= 0 ? (table, i) : nil
  }
  static func choose(_ table: NSTableView, _ i: Int, in w: NSWindow, shifted: ((NSTableView, Int) -> Void)? = nil) {
    guard (0..<table.numberOfRows).contains(i) else { return }
    if let shifted { shifted(table, i); return }
    /* as a row chosen by a key leaves the keys in the list; else they stay with what the choice replaces, which may go
       with it */
    w.makeFirstResponder(table)
    table.selectRowIndexes([i], byExtendingSelection: false)
    table.scrollRowToVisible(i)
  }
  /// The point is on the screen; the pointer never moves.
  static func click(_ w: NSWindow, at screen: NSPoint) {
    let p = w.convertPoint(fromScreen: screen)
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      guard let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                       pressure: t == .leftMouseDown ? 1 : 0) else { continue }
      w.sendEvent(e)
    }
  }
}

/* ---------- the labels drawn ---------- */

package final class HintsView: NSView {
  var places: [(label: String, rect: NSRect, kind: Hints.Target.Kind)] = [] { didSet { refresh() } }
  var typed = "" { didSet { refresh() } }
  var tone: NSColor = .systemBlue { didSet { recolour() } }
  var style = Hints.Style() { didSet { model.style = style; recolour() } }
  package override var isFlipped: Bool { false }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }
  private let model = HintLabelsModel()
  private var host: NSHostingView<HintLabels>?

  private func refresh() {
    if host == nil {
      let h = NSHostingView(rootView: HintLabels(model: model))
      h.frame = bounds; h.autoresizingMask = [.width, .height]
      /* SwiftUI lays a window's content below its toolbar */
      h.safeAreaRegions = []
      addSubview(h); host = h
    }
    let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    model.labels = places.filter { $0.label.hasPrefix(typed) }.map { p in
      let upper = p.label.uppercased(), w = (upper as NSString).size(withAttributes: [.font: font]).width
      let r = place(NSSize(width: max(w + 14, 22), height: 20), for: p.rect, kind: p.kind)
      return HintLabel(id: p.label, typed: String(upper.prefix(typed.count)), rest: String(upper.dropFirst(typed.count)),
                        frame: CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
    }
  }

  private func recolour() {
    let c = tone.usingColorSpace(.sRGB) ?? tone
    if style.tint != nil { model.tone = Color(nsColor: c); model.ink = Color(nsColor: .labelColor); return }
    let ground = style.drawsGlass ? Self.lightened(c) : c
    model.tone = Color(nsColor: ground); model.ink = Color(nsColor: Self.ink(on: ground))
  }
  /* to 0.72 of white at least, weighed on the sRGB values as they are: light glass reads as glass catching the light,
     deep glass as a sticker */
  private static func lightened(_ c: NSColor) -> NSColor {
    let l = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent, least: CGFloat = 0.72
    guard l < least else { return c }
    return c.blended(withFraction: (least - l) / (1 - l), of: .white) ?? c
  }
  static let dark = NSColor(srgbRed: 0.17, green: 0.11, blue: 0, alpha: 1)
  /* the higher contrast ratio of WCAG 2's, by relative luminance */
  static func ink(on c: NSColor) -> NSColor {
    func luminance(_ c: NSColor) -> CGFloat {
      let c = c.usingColorSpace(.sRGB) ?? c
      func lin(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
      return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }
    let l = luminance(c)
    return 1.05 / (l + 0.05) > (l + 0.05) / (luminance(dark) + 0.05) ? .white : dark
  }

  /* at the target's top-left corner, as a badge on an icon, what it labels left to be seen; a row's inside its top, as
     rows touch and one over the line between two would belong to either */
  private func place(_ s: NSSize, for t: NSRect, kind: Hints.Target.Kind) -> NSRect {
    var o: NSPoint
    switch kind {
    case .row: o = NSPoint(x: t.minX - 6, y: t.maxY - 3 - s.height)
    default: o = NSPoint(x: t.minX - 6, y: t.maxY + 7 - s.height)
    }
    o.x = min(max(o.x, 2), bounds.width - s.width - 2)
    o.y = min(max(o.y, 2), bounds.height - s.height - 2)
    return NSRect(origin: o, size: s)
  }
}

/* ---------- the labels in coloured glass, or solid ---------- */

package struct HintLabel: Identifiable {
  package let id: String, typed: String, rest: String
  let frame: CGRect   /* in the labels' view, its origin at the top */
  package init(id: String, typed: String, rest: String, frame: CGRect) { self.id = id; self.typed = typed; self.rest = rest; self.frame = frame }
}
@MainActor package final class HintLabelsModel: ObservableObject {
  @Published package var labels: [HintLabel] = []
  @Published package var tone: Color = .blue
  @Published package var ink: Color = .white
  @Published package var style = Hints.Style()
  package init() {}
}
package struct HintLabels: View {
  @ObservedObject var model: HintLabelsModel
  package init(model: HintLabelsModel) { self.model = model }
  package var body: some View {
    ZStack(alignment: .topLeading) {
      ForEach(model.labels) { l in
        letters(l)
          .font(.callout.weight(.semibold))
          .frame(width: l.frame.width, height: l.frame.height)
          .modifier(LabelGround(style: model.style, tone: model.tone, ink: model.ink))
          .offset(x: l.frame.minX, y: l.frame.minY)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .ignoresSafeArea()
  }
  private func letters(_ l: HintLabel) -> Text {
    var a = AttributedString(l.typed); a.foregroundColor = model.ink.opacity(0.35)
    var b = AttributedString(l.rest); b.foregroundColor = model.ink
    return Text(a + b)
  }
}

struct LabelGround: ViewModifier {
  let style: Hints.Style, tone: Color, ink: Color
  @ViewBuilder func body(content: Content) -> some View {
    if style.drawsGlass, #available(macOS 26, *) {
      content.glassEffect(style.tint.map { Glass.regular.tint(tone.opacity($0)) } ?? Glass.clear.tint(tone.opacity(0.85)), in: shape)
    } else if let t = style.tint {
      content
        .background(ZStack { shape.fill(.regularMaterial); shape.fill(tone.opacity(t)) })
        .overlay(shape.stroke(Color.primary.opacity(0.17), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
    } else {
      content
        .background(shape.fill(tone))
        .overlay(shape.stroke(ink.opacity(0.25), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
  }
  private var shape: AnyShape {
    switch style.shape {
    case .capsule: AnyShape(Capsule())
    case .roundedRectangle(let r): AnyShape(RoundedRectangle(cornerRadius: r, style: .continuous))
    }
  }
}

extension Hints.Style {
  var drawsGlass: Bool {
    if #available(macOS 26, *) { material == .glass } else { false }
  }
}
