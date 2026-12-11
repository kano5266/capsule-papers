/* what a save is doing, told as it goes, for the browser button's popup to show (Inbox, /progress); set for the save's
   task alone, so nothing outside a save tells anything. A step is a key the popup words in its own language */
public enum Saving {
  public enum Stage: Int, Sendable { case page, pdf, record, saved }
  public enum Step: Sendable {
    case readingPage, askingSite, downloadingPDF, lookingUp, readingPDFTitle, searchingTitles, asking(String), saving
    public var key: String {
      switch self {
      case .readingPage: "readingPage"; case .askingSite: "askingSite"; case .downloadingPDF: "downloadingPDF"
      case .lookingUp: "lookingUp"; case .readingPDFTitle: "readingPDFTitle"; case .searchingTitles: "searchingTitles"
      case .asking: "asking"; case .saving: "saving"
      }
    }
    public var service: String? { if case .asking(let s) = self { s } else { nil } }
  }
  /* a stage and its step, or the step alone (nil), the stage kept */
  @TaskLocal public static var tell: (@Sendable (Stage?, Step) -> Void)?

  public static let services = ["export.arxiv.org": "arXiv", "api.crossref.org": "Crossref", "sparql.dblp.org": "DBLP", "dblp.org": "DBLP",
                         "doi.org": "doi.org", "openlibrary.org": "Open Library", "api.openreview.net": "OpenReview"]
  public static func asking(_ host: String) { tell?(nil, .asking(services[host] ?? host)) }
}
