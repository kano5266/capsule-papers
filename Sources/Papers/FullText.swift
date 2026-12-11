/* each word of a query looked for by Spotlight in the library's files: Spotlight has already read them, so Papers keeps
   no index of its own */
import Foundation
import PapersCore

@MainActor final class FullText: ObservableObject {
  @Published private(set) var hits: [String: Set<String>] = [:] { didSet { version += 1 } }   /* a word to the keys whose files hold it */
  private(set) var version = 0   /* moves with the hits: the papers shown made again only then (Window.swift) */
  private var queries: [NSMetadataQuery] = []
  private var observers: [NSObjectProtocol] = []
  private var asked = ""

  func search(_ query: String, in root: URL) {
    guard query != asked else { return }
    asked = query
    queries.forEach { $0.stop() }
    observers.forEach(NotificationCenter.default.removeObserver)
    queries = []; observers = []
    hits = [:]
    let base = root.standardizedFileURL.path
    for w in Search.words(query) where w.count >= 3 {   /* a word shorter is found in almost every PDF */
      let q = NSMetadataQuery()
      q.searchScopes = [root]
      q.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemTextContentKey, w)
      observers.append(NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self, weak q] _ in
        MainActor.assumeIsolated {
          guard let self, let q, self.asked == query else { return }
          q.disableUpdates()
          var keys = Set<String>()
          for i in 0..<q.resultCount {
            guard let path = (q.result(at: i) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String,
                  path.hasPrefix(base + "/") else { continue }
            let rest = path.dropFirst(base.count + 1)
            if let key = rest.split(separator: "/").first, !key.hasPrefix(".") { keys.insert(String(key)) }   /* not the Trash */
          }
          q.stop()
          self.hits[w] = keys
        }
      })
      q.start()
      queries.append(q)
    }
  }
}
