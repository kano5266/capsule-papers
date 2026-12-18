/* Settings' General section, the same first group in every app: Appearance, Language, the app's colours, the app's own
   rows, then Click with keyboard */
import SwiftUI

/// A colour an app keeps, under its key; an app with one keeps it as "colour", named Colour.
package struct ColourSetting: Identifiable {
  package let title: LocalizedStringResource, key: String, standard: AppColour
  package var id: String { key }
  package init(_ title: LocalizedStringResource, key: String, standard: AppColour) { self.title = title; self.key = key; self.standard = standard }
  package static let app = ColourSetting("Colour", key: "colour", standard: .blue)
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
