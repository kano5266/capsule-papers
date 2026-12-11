/* what is known of a paper, whatever brought it, to look it up by (Lookup.find). An id read from text rather than
   stated by its source is unconfirmed (a PDF's DOI may be one it cites), kept only when its record agrees
   (Same.confirms) */
import Foundation

public struct Evidence: Equatable {
  public enum Id: Hashable { case doi, isbn }
  public var doi: String?; public var arxiv: String?; public var isbn: String?; public var title: String?
  public var author: String?   /* the first author, to tell a title's namesakes apart */
  public var unconfirmed: Set<Id> = []
  public var firstPage = ""
  public var venue: Venues.Venue?   /* as its first page names it (Venues.line) */
  public var keywords: [String] = []

  public func stated(_ id: Id) -> Bool { !unconfirmed.contains(id) }

  public init(doi: String? = nil, arxiv: String? = nil, isbn: String? = nil, title: String? = nil,
              author: String? = nil, unconfirmed: Set<Id> = [], firstPage: String = "", venue: Venues.Venue? = nil,
              keywords: [String] = []) {
    self.doi = doi; self.arxiv = arxiv; self.isbn = isbn; self.title = title; self.author = author
    self.unconfirmed = unconfirmed; self.firstPage = firstPage; self.venue = venue; self.keywords = keywords
  }
}

extension Evidence {
  public init?(_ input: Lookup.Input) {
    switch input {
    case .doi(let d): self.init(doi: d)
    case .arxiv(let a): self.init(arxiv: a)
    case .isbn(let i): self.init(isbn: i)
    case .title(let t): self.init(title: t)
    case .page, .bibtex: return nil
    }
  }

  /* an ISBN only from a book's own page: a paper's page names its proceedings' (USENIX's) */
  public init(page s: Page.Said) {
    self.init(doi: s.doi, arxiv: s.arxiv, isbn: s.venue == nil ? s.isbn : nil, title: s.title, author: s.authors.first, unconfirmed: s.unconfirmed)
  }

  public init(record e: BibEntry) {
    self.init(doi: e.publishedDOI, arxiv: e.arXiv, title: BibTeX.plain(e.plainTitle).nonEmpty, author: Same.firstAuthor(e))
  }
}
