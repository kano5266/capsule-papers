/* a library opening: shown only once the reading has taken half a second, which the app's model decides */
import SwiftUI

package struct Opening: View {
  package let what: String
  package let done: Int, total: Int
  package let tint: Color
  /// In place of the count once everything is read and the rest is made.
  package var note: String? = nil
  package var body: some View {
    VStack(spacing: 6) {
      ProgressView(value: Double(min(done, total)), total: Double(max(total, 1)))
        .progressViewStyle(.linear).tint(tint).frame(width: 150).padding(.bottom, 4)
      Text(what).font(.body)
      Text(note ?? "\(done.formatted()) of \(total.formatted())").font(.callout).monospacedDigit().foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }
  package init(what: String, done: Int, total: Int, tint: Color, note: String? = nil) {
    self.what = what
    self.done = done
    self.total = total
    self.tint = tint
    self.note = note
  }
}

/* its own object, observed by the word alone, so saying it draws the word and not the window */
@MainActor package final class SearchSaid: ObservableObject {
  @Published package var on = false
  package init() {}
}
package struct SearchingWord: View {
  @ObservedObject package var said: SearchSaid
  package var body: some View {
    Text("Searching…").font(.body).foregroundStyle(.secondary).opacity(said.on ? 1 : 0)   /* its room kept, so saying it lays nothing out again */
  }
  package init(said: SearchSaid) { self.said = said }
}
