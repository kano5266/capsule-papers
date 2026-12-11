import Foundation

extension Lookup {
  /* an organisation braced whole: Crossref names one in "name", CSL in "literal" */
  public static func people(_ list: [[String: Any]]) -> String? {
    let names = list.compactMap { a -> String? in
      if let f = a["family"] as? String { return BibTeX.fromWeb(a["given"].map { "\(f), \($0)" } ?? f) }
      return (a["literal"] as? String ?? a["name"] as? String).map { "{\(BibTeX.fromWeb($0))}" }
    }
    return names.isEmpty ? nil : names.joined(separator: " and ")
  }

  static func pageRange(_ s: String?) -> String? { s?.replacingOccurrences(of: "[-\u{2013}]+", with: "--", options: .regularExpression) }

  /* a record may keep the subtitle apart (ACM's "Optuna" and "A Next-generation …"); a sentence is none (Science's line
     under the title) */
  public static func titled(_ t: String, subtitle: String?) -> String {
    guard let sub = subtitle?.trimmingCharacters(in: .whitespaces), !sub.isEmpty, !sub.hasSuffix("."),
          !t.lowercased().contains(sub.lowercased()) else { return t }
    return t + ": " + sub
  }

  public static func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
      .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
  }
}
