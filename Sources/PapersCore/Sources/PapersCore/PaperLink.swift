/* Papers' link, the one way another app or the terminal asks Papers to show a paper, after Zotero's zotero://select and
   zotero://open-pdf: capsule-papers://select/KEY chooses it in the library, capsule-papers://open/KEY?page=N opens its
   document, at that page when one is given: the page as printed on it, a citation's page (the PDF's page label, which
   PDFKit gives as the page's place where the PDF names none); capsule-papers://note/KEY chooses it with its Note page
   shown. Papers registers the scheme (its build.sh's Info.plist) and answers it (PaperLinks.swift) */
import Foundation

public enum PaperLink: Equatable, Sendable {
  case select(String), open(String, page: Int?), note(String)

  public static let scheme = "capsule-papers"

  /// A citation of `key`, its Pandoc locator as written: a page ("p. 4", "pp. 4–6", "page 4", "4") opens it there;
  /// none, or another locator ("chap. 2"), chooses the paper.
  public init(citing key: String, locator: String?) {
    let page = locator.flatMap { l in
      l.range(of: #"^((p|pp|pages?)\.?\s*)?\d+"#, options: [.regularExpression, .caseInsensitive]).flatMap { Int(l[$0].drop { !$0.isNumber }) }
    }
    self = page.map { .open(key, page: $0) } ?? .select(key)
  }

  public var key: String { switch self { case .select(let k), .open(let k, _), .note(let k): k } }

  public var url: URL {
    var c = URLComponents()
    c.scheme = Self.scheme
    switch self {
    case .select(let k): c.host = "select"; c.path = "/" + k
    case .open(let k, let page): c.host = "open"; c.path = "/" + k; c.queryItems = page.map { [URLQueryItem(name: "page", value: String($0))] }
    case .note(let k): c.host = "note"; c.path = "/" + k
    }
    return c.url!
  }

  public init?(_ url: URL) {
    guard url.scheme?.lowercased() == Self.scheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let key = c.path.split(separator: "/").first.map(String.init), !key.isEmpty else { return nil }
    switch c.host?.lowercased() {
    case "select": self = .select(key)
    case "open": self = .open(key, page: c.queryItems?.first { $0.name == "page" }?.value.flatMap(Int.init).flatMap { $0 >= 1 ? $0 : nil })
    case "note": self = .note(key)
    default: return nil
    }
  }
}
