/* a library opening: shown only once the reading has taken half a second, which the app's model decides */
import SwiftUI

struct Opening: View {
  let what: String
  let done: Int, total: Int
  let tint: Color
  /// In place of the count once everything is read and the rest is made.
  var note: String? = nil
  var body: some View {
    VStack(spacing: 6) {
      ProgressView(value: Double(min(done, total)), total: Double(max(total, 1)))
        .progressViewStyle(.linear).tint(tint).frame(width: 150).padding(.bottom, 4)
      Text(what).font(.body)
      Text(note ?? "\(done.formatted()) of \(total.formatted())").font(.callout).monospacedDigit().foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }
}

/* its own object, observed by the word alone, so saying it draws the word and not the window */
@MainActor final class SearchSaid: ObservableObject {
  @Published var on = false
}
struct SearchingWord: View {
  @ObservedObject var said: SearchSaid
  var body: some View {
    Text("Searching…").font(.body).foregroundStyle(.secondary).opacity(said.on ? 1 : 0)   /* its room kept, so saying it lays nothing out again */
  }
}
