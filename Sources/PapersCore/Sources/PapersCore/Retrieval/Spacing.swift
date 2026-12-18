/* a reference whose words PDFKit read with no spaces between them spaced by Apple's model on the device. On that
   paper's 81 such references, against poppler's words: 1,806 of 1,923 spaces put, 8 wrong; 2 s a reference, 9 s at most */
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum Spacing {
  /// Asks for a piece with its words split; the checks put a stand-in here.
  public nonisolated(unsafe) static var ask: @Sendable (String) async -> String? = model

  /* a reference holding a run of 20 letters or more with no space (no URL or file name) is spaced; another is left as
     it is. Punctuation followed by a letter ends a word; the model splits each piece of 6 letters or more between (12
     left a name such as "PayelDas" whole), and only its spaces are kept. A whole reference asked at once came back
     reworded */
  public static func spaced(_ s: String) async -> String {
    guard runTogether(s) else { return s }
    let pieces = s.replacingOccurrences(of: "(?<=[\\p{L}\\p{N}][.,;:])(?=[\\p{L}\\[(])", with: " ", options: .regularExpression)
      .split(separator: " ").map(String.init)
    let split = await withTaskGroup(of: (Int, String).self) { group in
      for (i, w) in pieces.enumerated() where w.filter(\.isLetter).count >= 6 && !w.contains(where: { "/_@".contains($0) }) {
        group.addTask { (i, await ask(w).map { kept(w, $0) } ?? w) }
      }
      var out = pieces
      for await (i, w) in group { out[i] = w }
      return out
    }
    return split.joined(separator: " ")
  }

  static func runTogether(_ s: String) -> Bool {
    s.split(separator: " ").contains { w in
      w.filter(\.isLetter).count >= 20 && !w.contains { "/_@".contains($0) }
        && w.range(of: "\\p{Ll}\\p{Lu}|\\p{L}[.,;:]\\p{L}", options: .regularExpression) != nil
    }
  }

  /* the model drops a leading "and", a closing comma or a soft hyphen, and capitalizes: its letters are matched to the
     piece's, case and accents aside, and a space it puts between two letters adjacent in the piece, or after a stop, a
     comma, a colon or a closing parenthesis between them ("Zemel.2012"), is put there. The piece's characters are never
     changed; an answer whose letters are not the piece's, or a run of them, adds nothing */
  public static func kept(_ piece: String, _ answer: String) -> String {
    func key(_ c: Character) -> String { String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    let p = Array(piece)
    let at = p.indices.filter { p[$0].isLetter || p[$0].isNumber }
    let pk = at.map { key(p[$0]) }.joined()
    var ak = "", starts: Set<Int> = [], gap = false, n = 0
    for c in answer {
      if c.isLetter || c.isNumber {
        if gap && n > 0 { starts.insert(n) }
        ak += key(c); n += 1; gap = false
      } else if c.isWhitespace { gap = true }
    }
    guard !ak.isEmpty, pk.count == at.count, let r = pk.range(of: ak) else { return piece }
    let off = pk.distance(from: pk.startIndex, to: r.lowerBound)
    var cuts = Set(starts.map { $0 + off })
    if off > 0 { cuts.insert(off) }
    if off + n < at.count { cuts.insert(off + n) }
    var out = "", next = 0
    for (k, i) in at.enumerated() where k > 0 && cuts.contains(k) && p[(at[k - 1] + 1)..<i].allSatisfy({ ".,;:)".contains($0) }) {
      out += String(p[next..<i]) + " "; next = i
    }
    return out + String(p[next...])
  }

  /* the examples in the instructions decide it: told only to split, the model gave the text back unchanged. The
     permissive guardrails, since the default ones refuse some research text (TagWords) */
  @Sendable static func model(_ piece: String) async -> String? {
    #if canImport(FoundationModels)
    guard #available(macOS 26, iOS 26, *) else { return nil }
    for m in [SystemLanguageModel.default, SystemLanguageModel(guardrails: .permissiveContentTransformations)] where m.isAvailable {
      let s = LanguageModelSession(model: m, instructions: instructions)
      if let r = try? await s.respond(to: piece, options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: piece.count / 2 + 100)) { return r.content }
    }
    #endif
    return nil
  }
  static let instructions = """
  Split run-together words with spaces. Change nothing else.
  Example: Fairnessthroughawareness. -> Fairness through awareness.
  Example: Learningtorankwithdeepnetworks.InProceedingsofICML. -> Learning to rank with deep networks. In Proceedings of ICML.
  Example: StephenBoydandLievenVandenberghe.2004.ConvexOptimization. -> Stephen Boyd and Lieven Vandenberghe. 2004. Convex Optimization.
  Answer with the split text alone.
  """
}
