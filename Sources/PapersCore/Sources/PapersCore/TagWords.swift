/* a tag's name is read in the light of its papers, so an abbreviation is read as its papers mean it: CE alone reads as
   cross-entropy. Three papers: five or ten gained nothing; asking for the field's name lost half the recall */
import Foundation
import CommonRules
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum TagWords {
  public static func examples(_ tag: String, in papers: [Paper]) -> [Paper] {
    oldest(papers.filter { $0.carries(tag) })
  }
  /* one pass keeping three, not a sort: sorting every tag's papers at every change was half of a star's time at 20,000
     papers */
  public static func oldest(_ papers: [Paper]) -> [Paper] {
    var kept: [(added: String, key: String, paper: Paper)] = []
    for p in papers {
      let k = (p.added, p.key, p)
      if kept.count == 3, let last = kept.last, (k.0, k.1) >= (last.added, last.key) { continue }
      let at = kept.firstIndex { (k.0, k.1) < ($0.added, $0.key) } ?? kept.count
      kept.insert(k, at: at)
      if kept.count > 3 { kept.removeLast() }
    }
    return kept.map(\.paper)
  }

  /// `only`: the tags an edit touched; nil, every tag.
  public static func due(_ info: LibraryInfo, papers: [Paper], only: Set<String>? = nil) -> [(tag: String, examples: [Paper])] {
    let wanted = Set(info.tags.keys.filter { info.tags[$0]?.byHand != true && info.tags[$0]?.suggest != false && only?.contains($0) != false })
    guard !wanted.isEmpty else { return [] }
    var under: [String: [Paper]] = [:]
    /* a paper's tags split into their paths only when one of them is wanted: every paper's split was most of an edit's check */
    let few = only != nil
    for p in papers where !p.tags.isEmpty {
      if few, !p.tags.contains(where: { tag in wanted.contains { tag == $0 || tag.hasPrefix($0 + "/") } }) { continue }
      for t in Set(p.tags.flatMap(TagName.paths)) where wanted.contains(t) { under[t, default: []].append(p) }
    }
    return wanted.sorted().compactMap { t in
      let kept = info.tags[t] ?? LibraryInfo.Tag()
      let ex = oldest(under[t] ?? [])
      guard !ex.isEmpty, kept.phrases == nil || kept.from != ex.map(\.key) else { return nil }
      return (t, ex)
    }
  }

  public static var available: Bool {
    #if canImport(FoundationModels)
    if #available(macOS 26, iOS 26, *) { return SystemLanguageModel.default.isAvailable }
    return false
    #else
    return false
    #endif
  }

  /* the guardrails refuse ordinary research text now and then, so the titles alone are tried, and the permissive
     guardrails. 256 tokens: for some papers the model writes on until its context is full, three and a half minutes and
     then an error, where a phrase and its variants take under a hundred; held, it ends in five seconds */
  public static func write(_ tag: String, examples: [Paper]) async -> [String] {
    #if canImport(FoundationModels)
    guard #available(macOS 26, iOS 26, *) else { return [] }
    let label = tag.split(separator: "/").joined(separator: " / ")
    let full = examples.map { "Title: \($0.title)\nAbstract: \(BibTeX.plain($0.entry["abstract"] ?? "").prefix(500))" }.joined(separator: "\n\n")
    let titles = examples.map { "Title: \($0.title)" }.joined(separator: "\n")
    for text in [full, titles] {
      for model in [SystemLanguageModel.default, SystemLanguageModel(guardrails: .permissiveContentTransformations)] {
        let s = LanguageModelSession(model: model, instructions: instructions)
        guard let r = try? await s.respond(to: "Label: \(label)\n\n" + text, generating: Meaning.self,
                                          options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 256)) else { continue }
        let name = Suggest.lemmas(String(tag.split(separator: "/").last ?? ""))
        var seen = Set<[String]>()
        let kept = ([r.content.phrase] + r.content.variants).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { p in
          let w = Suggest.lemmas(p)
          return !w.isEmpty && w.count <= 5 && !(w.count == 1 && w[0].count < 3) && w != name && seen.insert(w).inserted
        }
        if !kept.isEmpty { return kept }
      }
    }
    #endif
    return []
  }

  #if canImport(FoundationModels)
  public static let instructions = "A researcher has grouped papers under a label. Say what the label stands for: read its name in the light of the papers, and the papers in the light of the name. A paper may carry several labels, so the label names one aspect, the one its name points to."
  @available(macOS 26, iOS 26, *)
  @Generable struct Meaning {
    @Guide(description: "What the label stands for, as the phrase papers themselves use, spelled out, no abbreviation")
    public let phrase: String
    @Guide(description: "Other phrases papers use for exactly this, each specific enough that a paper using it is about this; never a single generic word", .maximumCount(4))
    let variants: [String]
  }
  #endif
}
