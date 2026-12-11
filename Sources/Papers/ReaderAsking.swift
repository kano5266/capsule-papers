/* what goes with the paper card's Chat from the paper read in a tab (Proof's reader, ReaderAsk.swift): the words
   selected, a scanned page's lines, an area drawn with Option and a drag; and Ask by the mark bar or the area, which
   turns the card to its Chat. The reader is one, shared by the tabs (ReaderTabs), so this is one too: the paper it
   reads and what goes with that paper's next question */
import AppKit

@MainActor final class ReaderAsking: ObservableObject {
  static let shared = ReaderAsking()
  @Published var key: String?             /* the paper the reader reads */
  @Published var context: ChatContext?
  @Published var keys = 0                 /* changed: the Chat's field given the keys */
  var letGo: () -> Void = {}
  private init() {}

  /* the context, for the card of this paper; nil for any other */
  func context(for key: String) -> ChatContext? { self.key == key ? context : nil }

  /* a picture kept in Papers' folder on this Mac, beside its agents' (never in the paper's folder, which iCloud syncs) */
  static func keep(_ png: Data) -> String? {
    let folder = AgentsSocket.folder.appendingPathComponent("pictures", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(UUID().uuidString + ".png")
    return (try? png.write(to: file)) != nil ? file.path : nil
  }
}
