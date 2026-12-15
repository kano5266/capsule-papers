/* Settings' pieces the Mac apps share */
import AppKit
import SwiftUI

enum Appearance {
  /* "system", "light" or "dark" */
  static func apply(_ v: String = UserDefaults.standard.string(forKey: "appearance") ?? "system") {
    NSApp.appearance = v == "light" ? NSAppearance(named: .aqua) : v == "dark" ? NSAppearance(named: .darkAqua) : nil
  }
}

struct AppearancePicker: View {
  @AppStorage("appearance") private var appearance = "system"
  var body: some View {
    Picker("Appearance", selection: $appearance) {
      Text("System").tag("system")
      Text("Light").tag("light")
      Text("Dark").tag("dark")
    }
    .pickerStyle(.segmented)
    .onChange(of: appearance) { _, v in Appearance.apply(v) }
  }
}

/* AppleLanguages in the app's own defaults, the preference System Settings writes for one app, so the two agree; a
   bundle reads it as it opens */
enum AppLanguage {
  static let choices = ["en", "ja", "zh-Hans"]
  /* named in itself, as the system's menus name them */
  static func name(_ code: String) -> String { Locale(identifier: code).localizedString(forIdentifier: code) ?? code }
  /* "" when it follows the Mac */
  static var chosen: String {
    get {
      let mine = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
      return (mine?["AppleLanguages"] as? [String])?.first ?? ""
    }
    set {
      if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
      else { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
    }
  }
  static let shown = Bundle.main.preferredLocalizations.first ?? "en"
  /* what the app would show if it opened with this choice; given the choice, as what was just written is not read back
     at once */
  static func next(for c: String) -> String {
    if !c.isEmpty { return Bundle.preferredLocalizations(from: choices, forPreferences: [c]).first ?? "en" }
    let mac = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
    return Bundle.preferredLocalizations(from: choices, forPreferences: mac ?? ["en"]).first ?? "en"
  }
  /* the language just chosen speaks for itself */
  static func said(_ r: LocalizedStringResource, in code: String) -> String {
    var r = r; r.locale = Locale(identifier: code); return String(localized: r)
  }
  /* a document is asked about first, as any quit asks */
  @MainActor static func relaunch() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                   Bundle.main.bundlePath]
    try? p.run()
    NSApp.terminate(nil)
  }
}

struct LanguagePicker: View {
  @State private var chosen = AppLanguage.chosen
  @State private var asking = false
  private var app: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "" }
  var body: some View {
    let next = AppLanguage.next(for: chosen)
    Picker("Language", selection: $chosen) {
      Text("System Language").tag("")
      Divider()
      ForEach(AppLanguage.choices, id: \.self) { Text(verbatim: AppLanguage.name($0)).tag($0) }
    }
    .onChange(of: chosen) { _, v in
      AppLanguage.chosen = v
      asking = AppLanguage.next(for: v) != AppLanguage.shown
    }
    .alert(AppLanguage.said("Relaunch \(app) to switch to \(AppLanguage.name(next))?", in: next), isPresented: $asking) {
      Button(AppLanguage.said("Relaunch", in: next)) { AppLanguage.relaunch() }
      Button(AppLanguage.said("Later", in: next), role: .cancel) {}
    }
    if next != AppLanguage.shown {
      HStack {
        Text(AppLanguage.said("Shown when \(app) opens again", in: next)).foregroundStyle(.secondary)
        Spacer()
        Button(AppLanguage.said("Relaunch", in: next)) { AppLanguage.relaunch() }
      }
    }
  }
}

@MainActor enum SettingsWindow {
  private static var window: NSWindow?
  static func show<Pane: View>(_ pane: () -> Pane) {
    if window == nil {
      let w = NSWindow(contentViewController: NSHostingController(rootView: pane()))
      w.title = String(localized: "Settings")
      w.styleMask = [.titled, .closable]
      w.isReleasedWhenClosed = false
      w.center()
      window = w
    }
    window?.makeKeyAndOrderFront(nil)
  }
  struct Tab {
    let title: LocalizedStringResource, symbol: String, pane: AnyView
    init<V: View>(_ title: LocalizedStringResource, symbol: String, _ pane: V) { self.title = title; self.symbol = symbol; self.pane = AnyView(pane) }
  }
  static func show(tabs: [Tab]) {
    if window == nil {
      let tc = NSTabViewController()
      tc.tabStyle = .toolbar
      for t in tabs {
        let h = NSHostingController(rootView: t.pane)
        h.sizingOptions = .preferredContentSize
        h.title = String(localized: t.title)
        let item = NSTabViewItem(viewController: h)
        item.label = String(localized: t.title)
        item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: nil)
        tc.addTabViewItem(item)
      }
      let w = NSWindow(contentViewController: tc)
      w.styleMask = [.titled, .closable]
      w.toolbarStyle = .preference
      w.isReleasedWhenClosed = false
      w.center()
      window = w
    }
    window?.makeKeyAndOrderFront(nil)
  }
}
