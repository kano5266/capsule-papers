/* one order for Info and Edit, so the pencil turns each line into a field where it stands */
import Foundation

public enum InfoFields {
  public struct Field { public let label: String; public let field: String }

  /* not a field of the entry: the library's, for every paper of the venue */
  public static let shortName = "~short"

  /* a field the type does not use is shown among the others, so changing the type loses nothing */
  public static func published(_ type: String) -> [Field] {
    let f = { (pairs: [(String, String)]) in pairs.map { Field(label: $0.0, field: $0.1) } }
    switch type {
    case "inproceedings":
      return f([(String(localized: "Proceedings"), "booktitle"), (String(localized: "Short Name", comment: "a venue's short name, as NeurIPS"), shortName), (String(localized: "Year"), "year"), (String(localized: "Pages", comment: "a BibTeX field: the page range"), "pages"), (String(localized: "Volume"), "volume"), (String(localized: "Publisher"), "publisher"), (String(localized: "Editors"), "editor")])
    case "article":
      return f([(String(localized: "Journal"), "journal"), (String(localized: "Short Name", comment: "a venue's short name, as NeurIPS"), shortName), (String(localized: "Year"), "year"), (String(localized: "Volume"), "volume"), (String(localized: "Number", comment: "a BibTeX field: the issue or report number"), "number"), (String(localized: "Pages", comment: "a BibTeX field: the page range"), "pages"), (String(localized: "Publisher"), "publisher")])
    case "incollection":
      return f([(String(localized: "Book", comment: "a book: a paper's type, or the book a chapter is in"), "booktitle"), (String(localized: "Editors"), "editor"), (String(localized: "Year"), "year"), (String(localized: "Pages", comment: "a BibTeX field: the page range"), "pages"), (String(localized: "Publisher"), "publisher")])
    case "book":
      return f([(String(localized: "Publisher"), "publisher"), (String(localized: "Year"), "year"), (String(localized: "Edition"), "edition")])
    case "phdthesis", "mastersthesis":
      return f([(String(localized: "School"), "school"), (String(localized: "Year"), "year")])
    case "techreport":
      return f([(String(localized: "Institution"), "institution"), (String(localized: "Number", comment: "a BibTeX field: the issue or report number"), "number"), (String(localized: "Year"), "year")])
    default:
      return f([(String(localized: "Year"), "year"), (String(localized: "Month"), "month")])
    }
  }

  public static let links = [Field(label: "DOI", field: "doi"), Field(label: "arXiv", field: "eprint"), Field(label: String(localized: "Page", comment: "a paper's web page"), field: "url"), Field(label: String(localized: "Code"), field: "code")]

  /* shown elsewhere, or kept for the library */
  public static let apart: Set<String> = ["title", "author", "abstract", "tags", "added", "starred", "readstatus", "archiveprefix", "eprinttype", "primaryclass", "retraction"]

  /* Edit leaves these to others */
  public static let kept: Set<String> = ["tags", "added", "starred", "readstatus"]

  /* `all`, for Edit: arXiv's prefix and class too */
  public static func others(_ e: BibEntry, all: Bool = false) -> [String] {
    let known = Set(published(e.type).map(\.field) + links.map(\.field))
      .union(all ? kept.union(["title", "author", "abstract"]) : apart).union(e["author"] == nil ? ["editor"] : [])
    return e.fields.map(\.name).filter { !known.contains($0) && !(e[$0] ?? "").isEmpty }
  }

  public static func addable(_ e: BibEntry) -> [String] {
    let asked = Set(published(e.type).map(\.field) + links.map(\.field)).union(kept).union(["title", "author", "abstract"])
    return ["address", "booktitle", "chapter", "edition", "editor", "howpublished", "institution", "isbn", "issn", "journal", "month",
            "note", "number", "organization", "pages", "publisher", "school", "series", "volume"]
      .filter { !asked.contains($0) && e[$0] == nil }
  }

  public static func retyped(_ e: BibEntry, to type: String) -> BibEntry {
    var e = e
    guard e.type != type else { return e }
    e.type = type
    if type == "article", e["journal"] == nil, let v = e["booktitle"] { e["journal"] = v; e["booktitle"] = nil }
    if ["inproceedings", "incollection"].contains(type), e["booktitle"] == nil, let v = e["journal"] { e["booktitle"] = v; e["journal"] = nil }
    return e
  }

  /* braces that do not pair would break the .bib */
  public static func pairs(_ v: String) -> Bool {
    var depth = 0
    for ch in v { if ch == "{" { depth += 1 } else if ch == "}" { depth -= 1; if depth < 0 { return false } } }
    return depth == 0
  }

  public static func shown(_ field: String, in e: BibEntry) -> String? {
    guard let raw = e[field], !raw.isEmpty else { return nil }
    switch field {
    case "editor": return BibTeX.names(raw).map(Library.displayName).joined(separator: ", ")
    case "pages": return BibTeX.plain(raw).replacingOccurrences(of: "--", with: "–")
    default: let v = BibTeX.plain(raw); return v.isEmpty ? nil : v
    }
  }
}
