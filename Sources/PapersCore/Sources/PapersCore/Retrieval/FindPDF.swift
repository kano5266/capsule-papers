/* a PDF for a paper that has none, looked for as Zotero's Find Available PDF looks */
import Foundation

extension Lookup {
  public static func findPDF(for e: BibEntry, email: String?) async -> Data? {
    await findPDF(arXiv: e.arXiv, doi: e.doi, url: e["url"], title: BibTeX.plain(e.plainTitle), email: email)
  }

  /* Unpaywall asks for an email; a landing page names its PDF for indexers in citation_pdf_url (OpenReview, PMLR,
     NeurIPS, most publishers); a page's other links are taken only when the PDF fits, as a page lists other papers' too */
  public static func findPDF(arXiv: String?, doi: String?, url: String?, title: String?, email: String?) async -> Data? {
    if let a = arXiv, let u = URL(string: "https://arxiv.org/pdf/\(a)"), let d = try? await get(u), isPDF(d) { return d }
    if let doi, let email, !email.isEmpty,
       let j = try? await get(address("https://api.unpaywall.org/v2/\(doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi)", ["email": email])), let link = unpaywallPDF(j), let d = try? await get(link), isPDF(d) { return d }
    for page in [url, doi.map { "https://doi.org/\($0)" }].compactMap({ $0 }).compactMap(URL.init(string:)) {
      switch await Fetch.open(page) {
      case .pdf(let d, _)?: return d
      case .page(let p)?:
        if let link = Page.read(p.tags, address: p.on).pdf { if let d = await Fetch.pdf(link) { return d }; continue }
        for link in Fetch.links(p.html, base: p.on, doi: doi).prefix(3) {
          if let d = await Fetch.pdf(link), fits(d, arXiv: arXiv, doi: doi, title: title) { return d }
        }
      case nil: break
      }
    }
    return nil
  }

  public static func fits(_ d: Data, arXiv: String?, doi: String?, title: String?) -> Bool {
    Same.pdf(Evidence(pdf: d), arXiv: arXiv, doi: doi, title: title)
  }

  /* by its bytes, not its content type; the format allows a little before its %PDF */
  public static func isPDF(_ d: Data) -> Bool { d.prefix(1024).range(of: Data("%PDF-".utf8)) != nil }
}
