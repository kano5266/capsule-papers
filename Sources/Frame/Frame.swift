import SwiftUI

extension Frame {
  /* Chat's symbol, the agent's chat in every app: macOS 26 has no bubble with sparkles */
  package static var chatSymbol: String { if #available(macOS 27, *) { "text.bubble.badge.sparkles" } else { "text.bubble" } }
}

/* ---------- the app's colour changed, for AppKit views that keep it drawn ---------- SwiftUI follows the colour by its
   @AppStorage; an AppKit view reads it when it draws and keeps the old one until it draws again. The key is observed
   alone, so the act runs only when the colour changes, for as long as the observation returned is kept */
extension UserDefaults {
  @objc dynamic var colour: String? { string(forKey: "colour") }
}
package enum AppColourChanges {
  package static func watch(_ act: @escaping @MainActor () -> Void) -> NSKeyValueObservation {
    UserDefaults.standard.observe(\.colour) { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { act() } } }
  }
}

extension Palette.Look {
  /// The app's colour on the chosen row; the glass's motion.
  static var frame: Palette.Look { .init(chosenRow: { AppColour.chosen().rows }, motion: Frame.glassMotion, outSeconds: Frame.glassOutSeconds) }
}

extension Hints {
  /// Settings' "Click with keyboard", on unless turned off.
  package static let setting = "keyboardLabels"
  package static var enabled: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }
}

extension Frame {
  /// The keyboard layer in the frame's look and Settings, set by each app at launch.
  @MainActor package static func setUpKeys() {
    Palette.shared.look = .frame
    Hints.shared.isEnabled = { _ in Hints.enabled }
    Hints.shared.tone = { AppColour.chosen().toneNS }
    /* the labels as the chosen buttons are: the regular glass, or the blur, under the colour at its chosen amount */
    Hints.shared.style.tint = TintedGlass.chosen
    if Blur.drawn { Hints.shared.style.material = .solid }
  }
}
