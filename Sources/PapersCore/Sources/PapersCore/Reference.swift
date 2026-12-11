/* for a message or a slide: no citation style, as nobody checks one there and a LaTeX paper's bibliography is BibTeX's */
import Foundation

public enum Reference {
  /* each perhaps empty */
  public static func parts(_ p: Paper, venues: [String: String] = [:]) -> (authors: String, title: String, venue: String) {
    let names = p.entry.names.map(name)
    let authors = names.count > 3 ? "\(names[0]) et al." : names.count == 3 ? "\(names[0]), \(names[1]), and \(names[2])" : names.joined(separator: " and ")
    var venue = p.isPreprint && p.arXiv != nil ? "arXiv" : p.venueShown(own: venues)
    if !p.year.isEmpty, !venue.contains(p.year) { venue = venue.isEmpty ? p.year : "\(venue) \(p.year)" }
    return (authors, p.title, venue)
  }

  /* authors · venue, under a title: the tab card's, the browser button's */
  public static func byline(_ p: Paper) -> String {
    let r = parts(p)
    return [r.authors, r.venue].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  public static func link(_ p: Paper) -> URL? {
    if let d = p.publishedDOI { return URL(string: "https://doi.org/\(d)") }
    if let a = p.arXiv { return URL(string: "https://arxiv.org/abs/\(a)") }
    return p.entry["url"].flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
  }

  public static func text(_ p: Paper, venues: [String: String] = [:]) -> String {
    let (a, t, v) = parts(p, venues: venues)
    return ([a, t, v].filter { !$0.isEmpty }.map(stop) + [link(p)?.absoluteString].compactMap { $0 }).joined(separator: " ")
  }

  public static func stop(_ s: String) -> String { s.last.map { ".?!".contains($0) } == true ? s : s + "." }

  /* a name in Chinese or Japanese characters family name first, as written: 山田 太郎 */
  public static func name(_ bib: String) -> String {
    let n = BibTeX.plain(bib)
    guard n.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }),
          let comma = n.firstIndex(of: ",") else { return Library.displayName(bib) }
    let family = n[..<comma].trimmingCharacters(in: .whitespaces), given = n[n.index(after: comma)...].trimmingCharacters(in: .whitespaces)
    return given.isEmpty ? family : "\(family) \(given)"
  }
}
