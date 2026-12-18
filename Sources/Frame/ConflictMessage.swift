/* apart from Cards.swift's card, so an app with no editor can compile the card alone */
import SwiftUI

/* Keep Mine is the default, as what was typed is what is at risk; `blink`: a save asked under it is not made, the card
   cut away and back */
package struct ConflictMessage: View {
  package let revert: () -> Void
  package let keep: () -> Void
  package var blink = false
  package var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color(nsColor: TextMark.rose))
        VStack(alignment: .leading) {
          Text("The file changed on disk.").fontWeight(.semibold)
          Text("Your edits here are not saved. The version you do not keep goes to the Trash.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        if !Blur.drawn, #available(macOS 26, *) {
          Button("Revert", action: revert).buttonStyle(.glass)
          Button("Keep Mine", action: keep).buttonStyle(.glassProminent)
        } else {
          CardButton(title: "Revert", help: "Revert", size: .small, action: revert)
          CardButton(title: "Keep Mine", help: "Keep Mine", size: .small, lit: true, action: keep)
        }
      }
      .controlSize(.small)
    }
    .font(.body)
    .padding(.horizontal, 12).padding(.vertical, 10)
    .appGlass(in: RoundedRectangle(cornerRadius: 14))
    .opacity(blink ? 0 : 1)
  }
  package init(revert: @escaping () -> Void, keep: @escaping () -> Void, blink: Bool = false) {
    self.revert = revert
    self.keep = keep
    self.blink = blink
  }
}
