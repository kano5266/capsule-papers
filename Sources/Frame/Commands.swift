/* Each command once, by id: the menu bar is made from the registry and the palette reads it. let c = AppCommands.shared
   NSApp.mainMenu = c.menuBar([("File", [.command(.init(id: "note.new", title: "New Note", action: "newNote:", key:
   "n")),.separator, …]), …]).bar c.add(.init(id: "note.tag", title: "Add Tag …", stem: "add tag ", parse: { … }, run: {
   tag in … }))   // the palette's alone c.documents = { … }; c.settings = { … } An action goes through the responder
   chain as a menu item's does, and the responder's validateMenuItem says whether it applies and under which title. The
   app run with --commands prints the registry and its problems (an id twice, a key twice, a command that does nothing)
   and exits 1 on any. */
import AppKit
import SwiftUI

@MainActor package final class AppCommands: NSObject, NSMenuItemValidation {
  package static let shared = AppCommands()

  package struct Command {
    package let id: String
    package var title: String
    var action: Selector? = nil
    var key = ""
    var mods: NSEvent.ModifierFlags = .command
    var tag = 0
    var palette = true
    var also: [String] = []
    var stem = ""
    var parse: ((String) -> String?)? = nil
    package var when: (() -> Bool)? = nil
    /* the palette's alone, beside `when`: a condition a SwiftUI menu bar is not told of when it changes (a PDF's
       selection), so its item would stay dimmed; the palette asks each time it opens */
    var offered: (() -> Bool)? = nil
    package var run: ((String?) -> Void)? = nil
    var label: (() -> String)? = nil     /* its title now, when that changes (Star, Unstar) */
    var checked: (() -> Bool)? = nil     /* drawn as a toggle */
    var menu = ""   /* set as an AppKit menu bar is made, given for SwiftUI's; "" for the palette's alone */
    /* nil: never run by an agent */
    package var agent: AgentUse? = nil
    /// for an agent: what its argument is, nil when it takes none
    package var argument: String? = nil
    /// it acts on what is chosen, which an agent may name instead
    package var onChosen = false

    package init(id: String, title: LocalizedStringResource, action: String? = nil, key: String = "", mods: NSEvent.ModifierFlags = .command, tag: Int = 0,
         palette: Bool = true, also: [String] = [], stem: String = "", parse: ((String) -> String?)? = nil, menu: LocalizedStringResource? = nil,
         label: (() -> String)? = nil, checked: (() -> Bool)? = nil, when: (() -> Bool)? = nil, offered: (() -> Bool)? = nil, agent: AgentUse? = nil,
         argument: String? = nil, onChosen: Bool = false, run: ((String?) -> Void)? = nil) {
      self.id = id; self.title = String(localized: title); self.action = action.map(NSSelectorFromString); self.key = key; self.mods = mods; self.tag = tag
      self.palette = palette; self.also = also + Self.english(title, self.title); self.stem = stem; self.parse = parse; self.menu = menu.map { String(localized: $0) } ?? ""
      self.label = label; self.checked = checked; self.when = when; self.offered = offered; self.agent = agent; self.argument = argument
      self.onChosen = onChosen; self.run = run
    }
    package var applies: Bool { (when?() ?? true) && (offered?() ?? true) }
    package var titleNow: String { label?() ?? title }
    /* so the palette matches a translated title's English too */
    static func english(_ r: LocalizedStringResource, _ shown: String) -> [String] {
      var e = r; e.locale = Locale(identifier: "en")
      let s = String(localized: e)
      return s == shown ? [] : [s]
    }
    var keyShown: String {
      guard !key.isEmpty else { return "" }
      var s = ""
      if mods.contains(.function) { s += "fn " }
      if mods.contains(.control) { s += "⌃" }
      if mods.contains(.option) { s += "⌥" }
      if mods.contains(.shift) { s += "⇧" }
      if mods.contains(.command) { s += "⌘" }
      let names: [String: String] = ["\r": "↩", " ": "Space", "\u{1b}": "⎋", "\u{8}": "⌫", "\u{7f}": "⌫", "\t": "⇥"]
      return s + (names[key] ?? key.uppercased())
    }
  }

  /// How a command run by an agent acts: `shows` changes what the window shows, as asked; `quiet` changes the library
  /// and leaves the window as it is; `asks` waits for the person's yes.
  package enum AgentUse: String { case shows, quiet, asks }

  package enum Entry {
    case command(Command)
    case separator
    case item(NSMenuItem)              /* an item the system fills (Open Recent): the app's, not a command */
    case submenu(LocalizedStringResource, [Entry])
  }

  package struct Offer {   /* its title and detail already in the app's language */
    package enum Kind { case command, document, setting }
    package let id: String, title: String, detail: String, kind: Kind
    package let run: () -> Void
    package init(id: String, title: String, detail: String, kind: Kind, run: @escaping () -> Void) {
      self.id = id
      self.title = title
      self.detail = detail
      self.kind = kind
      self.run = run
    }
  }

  package private(set) var all: [Command] = []
  private(set) var problems: [String] = []
  package var documents: () -> [Offer] = { [] }
  package var settings: () -> [Offer] = { [] }
  package var extra: () -> [Offer] = { [] }   /* made as the palette opens */
  /* a key the palette shows that no menu may hold: a menu would take it from the text being typed */
  package var keyHints: [String: String] = [:]

  package func add(_ c: Command) {
    if all.contains(where: { $0.id == c.id }) { problems.append("\(c.id): registered twice") }
    all.removeAll { $0.id == c.id }
    all.append(c)
    if c.action == nil && c.run == nil { problems.append("\(c.id): does nothing (no action, no run)") }
    if c.agent != nil && c.run == nil { problems.append("\(c.id): offered to agents with no run") }
  }
  package var forAgents: [Command] { all.filter { $0.agent != nil } }

  package static func capture(_ pattern: String) -> (String) -> String? {
    let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    return { s in
      guard let re, let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { return nil }
      let v = s[r].trimmingCharacters(in: .whitespaces)
      return v.isEmpty ? nil : v
    }
  }

  package static func appMenu(_ name: String) -> [Entry] {
    [.command(.init(id: "app.about", title: "About \(name)", action: "orderFrontStandardAboutPanel:")), .separator,
     .command(.init(id: "app.settings", title: "Settings…", key: ",", run: { _ in MainActor.assumeIsolated { SettingsWindow.show() } })), .separator,
     .command(.init(id: "app.hide", title: "Hide \(name)", action: "hide:", key: "h")),
     .command(.init(id: "app.hideOthers", title: "Hide Others", action: "hideOtherApplications:", key: "h", mods: [.command, .option], palette: false)),
     .command(.init(id: "app.showAll", title: "Show All", action: "unhideAllApplications:", palette: false)), .separator,
     .command(.init(id: "app.quit", title: "Quit \(name)", action: "terminate:", key: "q"))]
  }
  package static let editMenu: [Entry] = [
    .command(.init(id: "edit.undo", title: "Undo", action: "undo:", key: "z")),
    .command(.init(id: "edit.redo", title: "Redo", action: "redo:", key: "z", mods: [.command, .shift])), .separator,
    .command(.init(id: "edit.cut", title: "Cut", action: "cut:", key: "x")),
    .command(.init(id: "edit.copy", title: "Copy", action: "copy:", key: "c")),
    .command(.init(id: "edit.paste", title: "Paste", action: "paste:", key: "v")),
    .command(.init(id: "edit.selectAll", title: "Select All", action: "selectAll:", key: "a")),
  ]
  package static let windowStart: [Entry] = [
    .command(.init(id: "window.minimize", title: "Minimize", action: "performMiniaturize:", key: "m")),
    .command(.init(id: "window.zoom", title: "Zoom", action: "performZoom:")),
  ]
  package static let bringAllToFront: Entry = .command(.init(id: "window.front", title: "Bring All to Front", action: "arrangeInFront:", palette: false))
  /* opened a turn later, outside the menu item's action: run from a SwiftUI menu's button on a real ⌘P, the palette's
     first layout at its size inside that action lost its field's focus, so what was typed went nowhere */
  static let paletteCommand = Command(id: "view.palette", title: "Command Palette…", key: "p", palette: false, menu: "View", run: { _ in
    DispatchQueue.main.async { Palette.shared.toggle(nil) }
  })
  package static let paletteItem: Entry = .command(paletteCommand)
  package static let hintsCommand = Command(id: "view.hints", title: "Click with Keyboard", key: "f", mods: [.option], palette: false, menu: "View",
                                    when: { (NSApp.keyWindow ?? NSApp.mainWindow).map(Hints.shared.isEnabled) ?? true }, run: { _ in Hints.shared.toggle() })

  /* an app whose menus SwiftUI makes: the system menus' commands registered for the palette, placed by SwiftUI */
  package func addStandard(_ name: String) {
    func walk(_ es: [Entry], _ menu: String) {
      for e in es { if case .command(var c) = e { c.menu = menu; add(c) } }
    }
    walk(Self.appMenu(name), name); walk(Self.editMenu, String(localized: "Edit")); walk(Self.windowStart, String(localized: "Window"))
    add(Self.paletteCommand)
  }

  /* ---------- the menu bar ---------- */

  /* each top menu returned by its English title, whatever language it is shown in (the Window menu, for NSApp.windowsMenu) */
  package func menuBar(_ menus: [(LocalizedStringResource, [Entry])]) -> (bar: NSMenu, menus: [String: NSMenu]) {
    let bar = NSMenu()
    var tops: [String: NSMenu] = [:]
    for (r, entries) in menus {
      let title = String(localized: r)
      let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let m = make(title, path: title, entries)
      top.submenu = m; bar.addItem(top); tops[r.key] = m
    }
    checkKeys()
    return (bar, tops)
  }
  private func make(_ title: String, path: String, _ entries: [Entry]) -> NSMenu {
    let m = NSMenu(title: title)
    for e in entries {
      switch e {
      case .separator: m.addItem(.separator())
      case .item(let i): m.addItem(i)
      case .submenu(let r, let es):
        let t = String(localized: r)
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        i.submenu = make(t, path: path + " › " + t, es); m.addItem(i)
      case .command(var c):
        c.menu = path; add(c); m.addItem(item(c))
      }
    }
    return m
  }
  func item(_ c: Command) -> NSMenuItem {
    let i = NSMenuItem(title: c.titleNow, action: c.action ?? #selector(runCommand(_:)), keyEquivalent: c.key)
    i.keyEquivalentModifierMask = c.mods
    i.tag = c.tag
    if c.action == nil { i.target = self; i.representedObject = c.id }
    return i
  }
  @objc private func runCommand(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String, let c = all.first(where: { $0.id == id }) else { return }
    c.run?(nil)
  }
  package func validateMenuItem(_ item: NSMenuItem) -> Bool {
    guard let id = item.representedObject as? String, let c = all.first(where: { $0.id == id }) else { return true }
    if c.label != nil { item.title = c.titleNow }
    if let checked = c.checked { item.state = checked() ? .on : .off }
    return c.when?() ?? true
  }
  private func checkKeys() {
    var seen: [String: String] = [:]
    for c in all where !c.key.isEmpty {
      let k = c.keyShown.lowercased()
      if let other = seen[k] { problems.append("\(c.keyShown): both \(other) and \(c.id)") } else { seen[k] = c.id }
    }
  }

  /* ---------- the palette's rows ---------- */

  package struct Row: Identifiable {
    package enum Kind { case command, argument, document, setting }
    package let id: String, title: String, detail: String, key: String, kind: Kind
    var stem = ""
    var parse: ((String) -> String?)? = nil
    var also: [String] = []
    package let run: (String?) -> Void
    init(id: String, title: String, detail: String, key: String, kind: Kind, stem: String = "", parse: ((String) -> String?)? = nil, also: [String] = [], run: @escaping (String?) -> Void) {
      self.id = id
      self.title = title
      self.detail = detail
      self.key = key
      self.kind = kind
      self.stem = stem
      self.parse = parse
      self.also = also
      self.run = run
    }
  }

  /* made before the palette's field takes the keys, so each command is validated by what had them, as its menu item is */
  package func rows(over window: NSWindow) -> [Row] {
    var out: [Row] = []
    for c in all where c.palette {
      if let sel = c.action {
        let probe = item(c)
        guard let target = Self.target(sel, over: window) else { continue }
        var ok = true
        if let v = target as? NSMenuItemValidation { ok = v.validateMenuItem(probe) }
        else if let v = target as? NSUserInterfaceValidations { ok = v.validateUserInterfaceItem(probe) }
        guard ok else { continue }
        let title = probe.title
        out.append(Row(id: c.id, title: title, detail: c.menu, key: c.keyShown, kind: .command, also: c.also) { _ in
          NSApp.sendAction(sel, to: target, from: probe)
        })
      } else if let run = c.run, c.applies {
        out.append(Row(id: c.id, title: c.titleNow, detail: c.menu, key: c.key.isEmpty ? keyHints[c.id] ?? "" : c.keyShown, kind: c.parse == nil ? .command : .argument,
                       stem: c.stem, parse: c.parse, also: c.also, run: run))
      }
    }
    for o in extra() { out.append(Row(id: o.id, title: o.title, detail: o.detail, key: "", kind: .command) { _ in o.run() }) }
    for o in documents() { out.append(Row(id: o.id, title: o.title, detail: o.detail, key: "", kind: .document) { _ in o.run() }) }
    for o in settings() { out.append(Row(id: o.id, title: o.title, detail: o.detail, key: "", kind: .setting) { _ in o.run() }) }
    return out
  }

  /* AppKit's order for a menu item's target: the responder chain, the window's delegate and document, the app and its
     delegate, the document controller. Asked of this window, not the key one, which is the palette's panel once it
     opens */
  package static func target(_ sel: Selector, over window: NSWindow) -> AnyObject? {
    var r: NSResponder? = window.firstResponder
    while let x = r { if x.responds(to: sel) { return x }; r = x.nextResponder }
    let rest: [AnyObject?] = [window.delegate, window.windowController?.document as AnyObject?, NSApp, NSApp.delegate, NSDocumentController.shared]
    for case let o? in rest where (o as? NSObject)?.responds(to: sel) == true { return o }
    return nil
  }

  /* by id, so a renamed command keeps its place */
  private let recentKey = "paletteRecent"
  package var store: UserDefaults = .standard   /* an app's trial keeps its own */
  var recent: [String] { store.stringArray(forKey: recentKey) ?? [] }
  func ran(_ id: String) {
    var r = recent.filter { $0 != id }
    r.insert(id, at: 0)
    store.set(Array(r.prefix(20)), forKey: recentKey)
  }

  /* ---------- the check ---------- */

  package func answerCheck() {
    guard CommandLine.arguments.contains("--commands") else { return }
    for c in all {
      let how = c.action.map { NSStringFromSelector($0) } ?? (c.parse != nil ? "run(argument)" : "run")
      print([c.id, c.menu.isEmpty ? "(palette)" : c.menu, c.title, c.keyShown, how, c.palette ? "" : "not in the palette"].joined(separator: "\t"))
    }
    for p in problems { FileHandle.standardError.write(("problem: " + p + "\n").data(using: .utf8)!) }
    exit(problems.isEmpty ? 0 : 1)
  }
}

/* An app whose menus SwiftUI makes places each command by id: CommandMenu("Paper") {
   AppCommands.shared.button("paper.open"); … } */
extension AppCommands {
  @ViewBuilder package func button(_ id: String, enabled: Bool = true) -> some View {
    if let c = all.first(where: { $0.id == id }) {
      let on = enabled && (c.when?() ?? true)
      Group {
        if let checked = c.checked {
          Toggle(c.titleNow, isOn: Binding(get: checked, set: { _ in c.run?(nil) }))
        } else {
          Button(c.titleNow) { c.run?(nil) }
        }
      }
      .modifier(Shortcut(key: c.key, mods: c.mods))
      .disabled(!on)
    } else {
      Button(id + " is not registered") {}.disabled(true)   /* a mistake, said in English */
    }
  }
}
private struct Shortcut: ViewModifier {
  let key: String, mods: NSEvent.ModifierFlags
  func body(content: Content) -> some View {
    if let k = Self.key(key) { content.keyboardShortcut(k, modifiers: Self.modifiers(mods)) } else { content }
  }
  static func key(_ s: String) -> KeyEquivalent? {
    switch s {
    case "": return nil
    case "\u{8}", "\u{7f}": return .delete
    case "\r": return .return
    case "\u{1b}": return .escape
    default: return s.first.map { KeyEquivalent($0) }
    }
  }
  static func modifiers(_ m: NSEvent.ModifierFlags) -> EventModifiers {
    var e: EventModifiers = []
    if m.contains(.command) { e.insert(.command) }
    if m.contains(.shift) { e.insert(.shift) }
    if m.contains(.option) { e.insert(.option) }
    if m.contains(.control) { e.insert(.control) }
    return e
  }
}

