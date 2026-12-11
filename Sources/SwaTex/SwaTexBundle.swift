/* Capsule Papers: SwaTexRender's resource bundle, which Swift Package Manager would generate as Bundle.module. Papers
   is built by swiftc alone, which copies the KaTeX fonts into the app's Resources/Fonts, where SwaTexRender looks for
   them in this bundle. Compiled into the SwaTexRender module, not into Papers. */
import Foundation

extension Bundle {
  static var module: Bundle { Bundle.main }
}
