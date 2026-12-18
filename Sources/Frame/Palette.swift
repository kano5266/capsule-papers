/* the desk's palette in the native apps, as Obsidian's and VS Code's; the pointer chooses a row only once it has moved,
   as Spotlight's. A panel of its own, a child of the window, so that the window keeps its first responder and a command
   goes where its menu item would send it, never to the field */
import AppKit
import SwiftUI

@MainActor package final class Palette: NSObject, NSWindowDelegate {
  package static let shared = Palette()
  private let model = PaletteModel()
  private var panel: PalettePanel?
  private weak var parent: NSWindow?
  private var mouse: Any?
  private var closing = false

  package var isOpen: Bool { panel?.isVisible == true && !closing }
  package var placeholder: LocalizedStringResource = "Search commands" { didSet { model.placeholder = String(localized: placeholder) } }
  /// How the palette looks and moves; each app gives its own (`.frame` in the Mac apps).
  package struct Look {
    /// The chosen row's fill, asked at each drawing.
    package var chosenRow: () -> Color
    /// Coming (true) and going.
    package var motion: (Bool) -> Animation
    package var outSeconds: Double
    package init(chosenRow: @escaping () -> Color, motion: @escaping (Bool) -> Animation, outSeconds: Double) {
      self.chosenRow = chosenRow
      self.motion = motion
      self.outSeconds = outSeconds
    }
  }
  package var look = Look(chosenRow: { Color.accentColor.opacity(0.22) }, motion: { _ in .default }, outSeconds: 0.2)

  /* ⌘P */
  @objc package func toggle(_ sender: Any?) { isOpen ? close(animated: true) : open() }

  package func open() {
    /* with the app not active (a trial), its front titled window */
    let front = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.styleMask.contains(.titled) }
    /* a talk has no palette, as the desk's has none */
    guard let parent = front, !(parent is PalettePanel), parent.isVisible, parent.styleMask.contains(.titled) else { return }
    self.parent = parent
    model.rows = AppCommands.shared.rows(over: parent)   /* asked now, of the window, while what had the keys still has them */
    model.recent = AppCommands.shared.recent
    model.query = ""; model.chosen = 0; model.moved = false
    let p = panel ?? makePanel()
    panel = p
    let size = NSSize(width: 580 + 2 * PaletteView.margin, height: 420)
    let content = parent.contentLayoutRect, frame = parent.convertToScreen(content)
    let top = parent.frame.maxY - 92 + PaletteView.margin
    p.setFrame(NSRect(x: frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: false)
    parent.addChildWindow(p, ordered: .above)
    closing = false
    var t = Transaction(); t.disablesAnimations = true
    withTransaction(t) { model.open = false }
    p.makeKeyAndOrderFront(nil)
    withAnimation(look.motion(true)) { model.open = true }
    if mouse == nil {
      mouse = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] e in
        if e.window === self?.panel { self?.model.moved = true }
        return e
      }
    }
  }

  /* Return closes at once, the command's result being the answer */
  package func close(animated: Bool) {
    guard let p = panel, p.isVisible, !closing else { return }
    closing = true
    if animated {
      withAnimation(look.motion(false)) { model.open = false }
      DispatchQueue.main.asyncAfter(deadline: .now() + look.outSeconds + 0.04) { [weak self] in self?.finishClosing() }
    } else {
      var t = Transaction(); t.disablesAnimations = true
      withTransaction(t) { model.open = false }
      finishClosing()
    }
  }
  private func finishClosing() {
    /* a ⌘P during the fade reopens it (closing false) before the fade's scheduled end */
    guard closing, let p = panel else { return }
    parent?.removeChildWindow(p)
    p.orderOut(nil)
    if parent?.isVisible == true { parent?.makeKey() }
    closing = false
  }


  fileprivate func run(_ m: PaletteModel.Match) {
    if m.row.kind == .argument && m.argument == nil {
      model.query = m.row.stem; model.chosen = 0
      return
    }
    close(animated: false)
    AppCommands.shared.ran(m.row.id)
    /* the window has the keys again first, so an action goes where its menu item would send it */
    DispatchQueue.main.async { m.row.run(m.argument) }
  }

  private func makePanel() -> PalettePanel {
    let p = PalettePanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
    p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
    p.acceptsMouseMovedEvents = true
    p.isReleasedWhenClosed = false
    p.delegate = self
    p.contentView = NSHostingView(rootView: PaletteView(model: model, run: { [weak self] in self?.run($0) },
                                                        cancel: { [weak self] in self?.close(animated: true) }))
    return p
  }
  package func windowDidResignKey(_ n: Notification) { close(animated: true) }
}

package final class PalettePanel: NSPanel {
  package override var canBecomeKey: Bool { true }
  package override func cancelOperation(_ sender: Any?) { Palette.shared.close(animated: true) }
}

/* ---------- what the palette shows ---------- */

@MainActor package final class PaletteModel: ObservableObject {
  package struct Match: Identifiable { package let row: AppCommands.Row; package let argument: String?; package var id: String { row.id + (argument ?? "") } }
  @Published package var open = false
  @Published package var query = "" { didSet { if query != oldValue { chosen = 0; moved = false } } }
  @Published package var chosen = 0
  @Published package var moved = false
  package var placeholder = String(localized: "Search commands")
  package var rows: [AppCommands.Row] = []
  package var recent: [String] = []

  package var blank: Bool { query.trimmingCharacters(in: .whitespaces).isEmpty }

  /* the desk's rule */
  package var matches: [Match] {
    let raw = query.trimmingCharacters(in: .whitespaces), t = raw.lowercased()
    if t.isEmpty {
      let shown = recent.compactMap { id in rows.first { $0.id == id } }.map { Match(row: $0, argument: nil) }
      if !shown.isEmpty { return Array(shown.prefix(8)) }
      let late: (AppCommands.Row) -> Bool = { $0.id.hasPrefix("app.") || $0.id.hasPrefix("edit.") }
      let cmds = rows.filter { $0.kind == .command }
      return Array((cmds.filter { !late($0) } + cmds.filter(late)).prefix(8)).map { Match(row: $0, argument: nil) }
    }
    func near(_ s: String) -> Int {
      let l = s.lowercased()
      if l.hasPrefix(t) { return 0 }
      if l.split(whereSeparator: { " ›/:(-".contains($0) }).contains(where: { $0.hasPrefix(t) }) { return 1 }
      return l.contains(t) ? 2 : 9
    }
    let rank: (AppCommands.Row.Kind) -> Int = { $0 == .document ? 1 : $0 == .setting ? 2 : 0 }
    var out: [(Match, Int, Int)] = []
    for (n, r) in rows.enumerated() {
      if r.kind == .argument, let arg = r.parse?(raw) { out.append((Match(row: r, argument: arg), -1, n)); continue }
      var d = min(near(r.kind == .argument ? r.title.replacingOccurrences(of: " …", with: "") : r.title), r.also.map(near).min() ?? 9)
      if r.kind == .document, d == 9, t.hasPrefix("open ") {
        let rest = String(t.dropFirst(5)), l = r.title.lowercased()
        d = l.hasPrefix(rest) ? 0 : l.contains(rest) ? 2 : 9
      }
      if d < 9 { out.append((Match(row: r, argument: nil), d, n)) }
    }
    out.sort { a, b in
      if a.1 != b.1 { return a.1 < b.1 }
      let ra = rank(a.0.row.kind), rb = rank(b.0.row.kind)
      return ra != rb ? ra < rb : a.2 < b.2
    }
    return out.prefix(8).map(\.0)
  }
}

package struct PaletteView: View {
  package static let margin: CGFloat = 30   /* room round the glass for its shadow */
  @ObservedObject package var model: PaletteModel
  package let run: (PaletteModel.Match) -> Void
  package let cancel: () -> Void
  @FocusState private var focused: Bool

  package var body: some View {
    GlassGroup {
      if model.open { panel.glassTransition(.materialize) }
    }
    .padding(Self.margin)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  private var panel: some View {
    let ms = model.matches, chosen = min(model.chosen, max(0, ms.count - 1))
    return VStack(spacing: 0) {
      TextField(model.placeholder, text: $model.query)
        .textFieldStyle(.plain).font(.title2).focused($focused)
        .frame(height: 42).padding(.horizontal, 12)
        /* read from the model at the key: a text field keeps the first of these actions it is given */
        .onSubmit { let ms = model.matches; if !ms.isEmpty { run(ms[min(model.chosen, ms.count - 1)]) } }
        .onKeyPress(.escape) { cancel(); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onAppear { focused = true }
      Rectangle().fill(.primary.opacity(0.10)).frame(height: 0.5).padding(.horizontal, 2)
      VStack(spacing: 0) {
        if model.blank && !ms.isEmpty {
          Text("Recent").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 3)
        }
        if ms.isEmpty {
          Text("No command").foregroundStyle(.secondary).frame(height: 36)
        }
        ForEach(Array(ms.enumerated()), id: \.element.id) { i, m in
          line(m, chosen: i == chosen)
            .onHover { if $0 && model.moved { model.chosen = i } }
            .onTapGesture { run(m) }
        }
      }
      .padding(.top, 4)
    }
    .padding(6)
    .frame(width: 580)
    .rimmedGlass(.regular, in: .rect(cornerRadius: 20))
  }

  private func step(_ by: Int) {
    let n = max(1, model.matches.count)
    model.chosen = (min(model.chosen, n - 1) + by + n) % n
  }

  private func line(_ m: PaletteModel.Match, chosen: Bool) -> some View {
    let r = m.row
    let title = m.argument.map { r.title.replacingOccurrences(of: "…", with: $0) } ?? r.title
    return HStack(spacing: 10) {
      Text(title).font(.body).lineLimit(1)
      if !r.detail.isEmpty { Text(r.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
      Spacer(minLength: 12)
      Text(r.key).font(.callout).foregroundStyle(.secondary).monospacedDigit()
    }
    .padding(.horizontal, 12).frame(height: 32)
    .background { if chosen { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.shared.look.chosenRow()) } }
    .contentShape(Rectangle())
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}
