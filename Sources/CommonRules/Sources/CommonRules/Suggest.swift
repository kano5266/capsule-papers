/* rules alone, from a thing's own words: no model, no network, and a tag is never put on without a click. Measured on
   CiteULike, Papers with Code's ML papers and the library, libraries of 20 tagged papers: dropping a phrase that three
   or more tagged papers hold, fewer than 60% of them carrying the tag, gave 92% to 93% of suggestions right on ML
   papers, 73% to 76% on CiteULike's; a title word is learned at 8 papers and 95%. Another tag the paper has is not
   evidence: tags are given by judgement. It knows no paper */
import Foundation
import NaturalLanguage

public enum Suggest {
  public struct Words: Equatable {
    public var written: [String] = [], byHand: [String] = [], off = false
    public init(written: [String] = [], byHand: [String] = [], off: Bool = false) { self.written = written; self.byHand = byHand; self.off = off }
  }

  public struct Suggestion: Equatable {
    public let tag: String, reason: Reason
    public init(tag: String, reason: Reason) { self.tag = tag; self.reason = reason }
  }
  public enum Reason: Equatable {
    public enum Place: Int { case keywords, title, abstract }
    case phrase(String, Place)
    case learned(word: String, papers: Int, carrying: Int)
  }

  /* a note's text is its abstract, its headings its keywords */
  public struct Read: Equatable {
    public let title: [String], abstract: [String], keywords: [[String]]
    public init(title: [String], abstract: [String], keywords: [[String]]) { self.title = title; self.abstract = abstract; self.keywords = keywords }
    func place(_ p: [String]) -> Reason.Place? {
      if keywords.contains(where: { !Suggest.places(p, in: $0).isEmpty }) { return .keywords }
      if !Suggest.places(p, in: title).isEmpty { return .title }
      return Suggest.places(p, in: abstract).count >= 2 ? .abstract : nil
    }
  }

  static func within(_ t: String, _ tag: String) -> Bool { t == tag || t.hasPrefix(tag + "/") }
  static func carries(_ tags: [String], _ tag: String) -> Bool { tags.contains { within($0, tag) } }

  public struct Rules {
    private var phrases: [String: [(text: String, words: [String])]] = [:]
    private var learned: [String: [(word: String, papers: Int, carrying: Int)]] = [:]
    public let tags: [String]

    /* an untagged thing is unsorted, not evidence */
    public init(items: [(read: Read, tags: [String])], tags: [String], words: [String: Words]) {
      self.tags = tags.filter { !(words[$0]?.off ?? false) }
      let tagged = items.filter { !$0.tags.isEmpty }
      for t in self.tags {
        let w = words[t] ?? Words()
        let last = t.split(separator: "/").last.map(String.init) ?? t
        let checked = (Suggest.isAbbreviation(last) ? [] : [last]) + w.written.filter { Suggest.lemmas($0) != Suggest.lemmas(last) }
        var seen = Set<[String]>()
        let candidates = checked.map { ($0, true) } + w.byHand.map { ($0, false) }
        phrases[t] = candidates.compactMap { text, check -> (String, [String])? in
          let ws = Suggest.lemmas(text)
          guard !ws.isEmpty, ws.count <= 5, !(ws.count == 1 && (Suggest.stop.contains(ws[0]) || ws[0].count < 3)), seen.insert(ws).inserted else { return nil }
          if check {
            let holding = tagged.filter { $0.read.place(ws) != nil }
            let mine = holding.filter { Suggest.carries($0.tags, t) }.count
            if holding.count >= 3 && Double(mine) / Double(holding.count) < 0.6 { return nil }
            /* written for a tag of one or two papers, the model describes those papers: Causal's from one about recourse is AR's */
            if self.tags.contains(where: { o in !Suggest.within(o, t) && !Suggest.within(t, o) && holding.filter { Suggest.carries($0.tags, o) }.count > mine }) { return nil }
          }
          return (text, ws)
        }
      }
      var support: [String: Int] = [:], with: [String: [String: Int]] = [:]
      for item in tagged {
        for f in Suggest.features(item.read.title) {
          support[f, default: 0] += 1
          for t in self.tags where Suggest.carries(item.tags, t) { with[f, default: [:]][t, default: 0] += 1 }
        }
      }
      for (f, n) in support where n >= 8 {
        for (t, k) in with[f] ?? [:] where Double(k) / Double(n) >= 0.95 { learned[t, default: []].append((f, n, k)) }
      }
    }

    public func suggestions(for r: Read, carrying: [String], declined: Set<String> = []) -> [Suggestion] {
      let f = Suggest.features(r.title)
      var fired: [Suggestion] = []
      for t in tags where !Suggest.carries(carrying, t) && !declined.contains(t) {
        if let best = (phrases[t] ?? []).compactMap({ ph in r.place(ph.words).map { (ph.text, $0) } }).min(by: { $0.1.rawValue < $1.1.rawValue }) {
          fired.append(Suggestion(tag: t, reason: .phrase(best.0, best.1)))
        } else if let l = (learned[t] ?? []).filter({ f.contains($0.word) }).max(by: { Double($0.carrying) / Double($0.papers) < Double($1.carrying) / Double($1.papers) }) {
          fired.append(Suggestion(tag: t, reason: .learned(word: l.word, papers: l.papers, carrying: l.carrying)))
        }
      }
      return fired.filter { s in !fired.contains { $0.tag != s.tag && Suggest.within($0.tag, s.tag) } }
        .sorted { rank($0.reason) < rank($1.reason) }
    }
    private func rank(_ r: Reason) -> Double {
      switch r {
      case .phrase(_, let place): return Double(place.rawValue)
      case .learned(_, let n, let k): return 3 + (1 - Double(k) / Double(n))
      }
    }
  }

  /* ---------- words ---------- */

  static let stop: Set<String> = ["a", "an", "the", "of", "for", "and", "in", "on", "to", "with", "by", "via", "from", "at", "as", "is", "are",
    "be", "its", "their", "this", "that", "we", "our", "using", "use", "based", "new", "study", "analysis", "approach", "method", "methods",
    "model", "models", "data", "result", "results", "towards", "toward", "into", "between", "through", "under", "can", "not", "than",
    "which", "these", "two", "one"]

  public static func lemmas(_ s: String) -> [String] {
    let str = s.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
    let t = NLTagger(tagSchemes: [.lemma]); t.string = str
    var out: [String] = []
    t.enumerateTags(in: str.startIndex..<str.endIndex, unit: .word, scheme: .lemma, options: [.omitPunctuation, .omitWhitespace]) { tag, r in
      out.append(tag?.rawValue.lowercased() ?? String(str[r])); return true
    }
    return out
  }
  /* no slice made at each word: a note's text runs to thousands of words */
  static func places(_ p: [String], in w: [String]) -> Set<Int> {
    guard !p.isEmpty, w.count >= p.count else { return [] }
    return Set((0...(w.count - p.count)).filter { i in w[i] == p[0] && p.indices.allSatisfy { w[i + $0] == p[$0] } })
  }
  static func features(_ title: [String]) -> Set<String> {
    let w = title.filter { !stop.contains($0) && $0.count > 2 }
    return Set(w).union(w.count > 1 ? Set((0..<w.count - 1).map { w[$0] + " " + w[$0 + 1] }) : [])
  }
  /* CE, AR, GNN: a paper's words cannot match one */
  static func isAbbreviation(_ name: String) -> Bool {
    name.count <= 3 || (name == name.uppercased() && name.rangeOfCharacter(from: .letters) != nil)
  }
}
