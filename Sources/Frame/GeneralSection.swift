/* Settings' General section, the same first group in every app: Appearance, Language, the app's colours, the app's own
   rows, then Click with keyboard */
import SwiftUI

/// A colour an app keeps, under its key; an app with one keeps it as "colour", named Colour. `offer` names a colour as
/// the palette offers it.
package struct ColourSetting: Identifiable {
  let title: LocalizedStringResource, key: String, standard: AppColour
  let offer: @Sendable (String) -> String
  package var id: String { key }
  package init(_ title: LocalizedStringResource, key: String, standard: AppColour, offer: @escaping @Sendable (String) -> String) {
    self.title = title; self.key = key; self.standard = standard; self.offer = offer
  }
  static let app = ColourSetting("Colour", key: "colour", standard: .blue) { String(localized: "Colour: \($0)") }
}

extension AppCommands.Offer {
  /// The palette's rows for the section's settings, each choice not taken, in the section's order: the app's own rows
  /// before Click with keyboard.
  @MainActor package static func general(colours: [ColourSetting] = [.app], _ own: [AppCommands.Offer] = []) -> [AppCommands.Offer] {
    let d = UserDefaults.standard, setting = String(localized: "Setting")
    let appearance = d.string(forKey: "appearance") ?? "system"
    var out: [AppCommands.Offer] = []
    for (v, name) in [("system", String(localized: "System")), ("light", String(localized: "Light")), ("dark", String(localized: "Dark"))] where v != appearance {
      out.append(.init(id: "set:appearance:" + v, title: String(localized: "Appearance: \(name)"), detail: setting, kind: .setting) { d.set(v, forKey: "appearance"); Appearance.apply(v) })
    }
    for s in colours {
      let now = AppColour(rawValue: d.string(forKey: s.key) ?? "") ?? s.standard
      for c in AppColour.offered where c != now {
        out.append(.init(id: "set:\(s.key):\(c.rawValue)", title: s.offer(c.name), detail: setting, kind: .setting) { d.set(c.rawValue, forKey: s.key) })
      }
    }
    let on = Hints.enabled
    return out + own + [.init(id: "set:labels", title: on ? String(localized: "Click with Keyboard: Off") : String(localized: "Click with Keyboard: On"), detail: setting, kind: .setting) { d.set(!on, forKey: Hints.setting) }]
  }
}

package struct GeneralSection<Rows: View>: View {
  private let colours: [ColourSetting], clickWithKeyboard: Bool, rows: Rows
  package init(colours: [ColourSetting] = [.app], clickWithKeyboard: Bool = true, @ViewBuilder rows: () -> Rows) {
    self.colours = colours; self.clickWithKeyboard = clickWithKeyboard; self.rows = rows()
  }
  package var body: some View {
    Section {
      AppearancePicker()
      LanguagePicker()
      ForEach(colours) { ColourRow(setting: $0) }
      rows
      if clickWithKeyboard { ClickWithKeyboardToggle() }
    }
  }
}

extension GeneralSection where Rows == EmptyView {
  package init(colours: [ColourSetting] = [.app], clickWithKeyboard: Bool = true) {
    self.init(colours: colours, clickWithKeyboard: clickWithKeyboard) { EmptyView() }
  }
}

private struct ColourRow: View {
  let setting: ColourSetting
  @AppStorage private var colour: String
  init(setting: ColourSetting) { self.setting = setting; _colour = AppStorage(wrappedValue: setting.standard.rawValue, setting.key) }
  var body: some View { ColourPicker(title: setting.title, colour: $colour) }
}

/// Its own row for an app that keeps it with the keys.
package struct ClickWithKeyboardToggle: View {
  @AppStorage(Hints.setting) private var on = true
  package var body: some View {
    Toggle(isOn: $on) { HStack { Text("Click with keyboard"); Text(verbatim: "⌥F").foregroundStyle(.secondary) } }
  }
  package init() {}
}
