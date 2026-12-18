/* the size as Messages' Text size slider; the face one of the system font's three designs, which have every weight the
   card uses and Japanese behind them (a font without a semibold or a medium draws the card's headings and steps wrong).
   Read by ChatCard.swift */
import SwiftUI

package struct ChatType {
  package static let sizeKey = "chatSize", faceKey = "chatFace"
  package static let sizes: ClosedRange<Double> = 11...20
  package static let standard: Double = 13   /* the size the card was drawn at */
  package enum Face: String, CaseIterable, Identifiable {
    case system, serif, rounded
    package var id: String { rawValue }
    package var title: String { switch self { case .system: String(localized: "System"); case .serif: String(localized: "Serif"); case .rounded: String(localized: "Rounded") } }
    package var design: Font.Design { switch self { case .system: .default; case .serif: .serif; case .rounded: .rounded } }
  }

  package let body: CGFloat, design: Font.Design
  package init(size: Double, face: String) {
    body = CGFloat(min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size)))
    design = (Face(rawValue: face) ?? .system).design
  }
  package func scaled(_ at13: CGFloat) -> CGFloat { (at13 * body / CGFloat(Self.standard) * 2).rounded() / 2 }
  package func font(_ at13: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: scaled(at13), weight: weight, design: design) }
  package func mono(_ at13: CGFloat) -> Font { .system(size: scaled(at13), design: .monospaced) }
}

package struct ChatTypeSettings: View {
  @AppStorage(ChatType.sizeKey) private var size = ChatType.standard
  @AppStorage(ChatType.faceKey) private var face = ChatType.Face.system.rawValue
  package var body: some View {
    Slider(value: $size, in: ChatType.sizes, step: 1) {
      Text("Text size")
    } minimumValueLabel: {
      Image(systemName: "textformat.size.smaller")
    } maximumValueLabel: {
      Image(systemName: "textformat.size.larger")
    }
    Picker("Font", selection: $face) {
      ForEach(ChatType.Face.allCases) { Text($0.title).tag($0.rawValue) }
    }
  }
  package init() {}
}
