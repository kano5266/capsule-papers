import Foundation
import CommonRules

extension Suggest.Read {
  /* the rules are made again after every change to the library: lemmatising every tagged paper's abstract each time
     took four to six cores at 20,000 papers */
  public init(_ p: Paper) {
    let title = p.entry["title"] ?? "", abstract = p.entry["abstract"] ?? "", keywords = p.entry["keywords"] ?? ""
    let memo = title + "\u{1}" + abstract + "\u{1}" + keywords
    if let r = PaperReads.lock.withLock({ PaperReads.kept[p.key] }), r.from == memo { self = r.read; return }
    self.init(title: Suggest.lemmas(BibTeX.plain(title)),
              abstract: Suggest.lemmas(BibTeX.plain(abstract)),
              keywords: keywords.components(separatedBy: CharacterSet(charactersIn: ",;")).map { Suggest.lemmas(BibTeX.plain($0)) }.filter { !$0.isEmpty })
    let read = self
    PaperReads.lock.withLock { PaperReads.kept[p.key] = (memo, read) }
  }
}
private enum PaperReads {
  public nonisolated(unsafe) static var kept: [String: (from: String, read: Suggest.Read)] = [:]
  public static let lock = NSLock()
}

extension Suggest.Rules {
  public init(papers: [Paper], tags: [String], words: [String: Suggest.Words]) {
    self.init(items: papers.filter { !$0.tags.isEmpty }.map { (Suggest.Read($0), $0.tags) }, tags: tags, words: words)
  }
  public func suggestions(for p: Paper, declined: Set<String> = []) -> [Suggest.Suggestion] {
    suggestions(for: Suggest.Read(p), carrying: p.tags, declined: declined)
  }
}

extension Suggest.Reason {
  public var said: String {
    switch self {
    case .phrase(let p, .keywords): return String(localized: "\u{201C}\(p)\u{201D} among its keywords")
    case .phrase(let p, .title): return String(localized: "\u{201C}\(p)\u{201D} in its title")
    case .phrase(let p, .abstract): return String(localized: "\u{201C}\(p)\u{201D} in its abstract")
    case .learned(let w, let n, let k): return String(localized: "\(k) of your \(n) papers with \u{201C}\(w)\u{201D} in the title")
    }
  }
}

extension Suggest {
  public static func tags(_ library: Library) -> [String] {
    Set(library.info.tags.keys).union(library.papers.flatMap(\.tags).flatMap(TagName.paths)).sorted(by: TagName.order)
  }
  public static func rules(_ library: Library) -> Rules {
    let tags = tags(library)
    return Rules(papers: library.papers, tags: tags, words: Dictionary(uniqueKeysWithValues: tags.map { ($0, library.info.tags[$0]?.words ?? Words()) }))
  }
}
