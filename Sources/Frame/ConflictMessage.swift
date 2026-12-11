/* apart from Frame.swift's card, so an app with no editor can compile the card alone */
import SwiftUI

/* Keep Mine is the default, as what was typed is what is at risk; `blink`: a save asked under it is not made, the card
   cut away and back */
struct ConflictMessage: View {
  @Environment(\.cardGlass) private var glass
  let revert: () -> Void
  let keep: () -> Void
  var blink = false
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color(nsColor: TextMark.rose))
        VStack(alignment: .leading) {
          Text("The file changed on disk.").fontWeight(.semibold)
          Text("Your edits here are not saved. The version you do not keep goes to the Trash.")
            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        Button("Revert", action: revert).buttonStyle(.glass)
        Button("Keep Mine", action: keep).buttonStyle(.glassProminent)
      }
      .controlSize(.small)
    }
    .font(.system(size: 12.5))
    .padding(.horizontal, 12).padding(.vertical, 10)
    .glassEffect(glass ?? .regular, in: RoundedRectangle(cornerRadius: 14))
    .opacity(blink ? 0 : 1)
  }
}
