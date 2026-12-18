/* what a source gives of one paper, as it gives it: nothing decides what it means until identify reads it */
import Foundation

public struct Material {
  public enum Statement {
    case line(String)                                       /* a link is a line */
    case meta([(String, String)], on: URL?)
    case bibtex(String)
    case site(String, answer: Data, on: URL?)
    case text(String, on: URL?)
  }
  public struct PDF {
    public var data: Data?                                         /* the bytes; nil while only where it is is known */
    public var from: URL?
    public var name: String?
    public var guessed = false                                     /* a link of the page's taken for its PDF: kept only when it is the paper's */
    public var among = 0                                           /* how many links to a PDF the page had, of which this is one */
  }
  public enum Ask { case given, find, none }

  public var statements: [Statement] = []
  public var pdf: PDF?
  public var ask: Ask

  public static func given(_ text: String) -> [Material] {
    BibTeX.pieces(text).flatMap { p -> [Material] in
      switch p {
      case .entry(let t): return bibtex(t)
      case .outside(let t):
        return t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
          .filter { $0.rangeOfCharacter(from: .alphanumerics) != nil }
          .map { Material(statements: [.line($0)], ask: .find) }
      }
    }
  }

  /* no PDF sought for many at once */
  public static func bibtex(_ text: String) -> [Material] {
    BibTeX.parse(text).map { Material(statements: [.bibtex($0.text)], ask: .none) }
  }

  public static func file(_ data: Data, name: String) -> Material {
    Material(pdf: PDF(data: data, name: name), ask: .given)
  }

  /* what the button sends: {statements: [{meta: [[name, value]], on}, {site: id, answer: text, on}, {text, on}], pdf: {data: base64, from, guessed}} */
  public init(json j: [String: Any], ask: Ask) {
    self.ask = ask
    for s in j["statements"] as? [[String: Any]] ?? [] {
      let on = (s["on"] as? String).flatMap(URL.init(string:))
      if let tags = s["meta"] as? [[String]] { statements.append(.meta(tags.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }, on: on)) }
      else if let id = s["site"] as? String, let answer = s["answer"] as? String { statements.append(.site(id, answer: Data(answer.utf8), on: on)) }
      else if let text = s["text"] as? String { statements.append(.text(text, on: on)) }
    }
    if let p = j["pdf"] as? [String: Any] {
      pdf = PDF(data: (p["data"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap { Lookup.isPDF($0) ? $0 : nil },
                from: (p["from"] as? String).flatMap(URL.init(string:)), guessed: p["guessed"] as? Bool ?? false, among: p["among"] as? Int ?? 0)
    }
  }
  public init(statements: [Statement] = [], pdf: PDF? = nil, ask: Ask) {
    self.statements = statements; self.pdf = pdf; self.ask = ask
  }

  public var bibtex: String? {
    for case .bibtex(let t) in statements { return t }
    return nil
  }

  /* ---------- the world, replaced in the checks, which ask no service ---------- */

  public struct Services {
    public var find: (_ known: Evidence, _ arXiv: String?, _ added: String) async -> Lookup.Found?
    public var fetch: (URL) async -> Fetch.Got?
    public var pdf: (URL) async -> Data?
    public var site: (Site, [String: String]) async -> Data? = { _, _ in nil }
    public static let live = Services(
      find: { k, a, day in await Lookup.find(k, arXiv: a, added: day) },
      fetch: { u in await Fetch.open(u) },
      pdf: { u in await Fetch.pdf(u) },
      site: { row, values in await Sites.answer(row, values) })
    public init(find: @escaping (_ known: Evidence, _ arXiv: String?, _ added: String) async -> Lookup.Found?,
                fetch: @escaping (URL) async -> Fetch.Got?, pdf: @escaping (URL) async -> Data?,
                site: @escaping (Site, [String: String]) async -> Data? = { _, _ in nil }) {
      self.find = find; self.fetch = fetch; self.pdf = pdf; self.site = site
    }
  }

  /* ---------- gathering, what Papers itself fetches ---------- */

  /* a page that cannot be read still gives its address, which may state an id (ACM's /doi/10.…, behind Cloudflare's
     check) */
  public mutating func gather(_ s: Services) async {
    for case .line(let t) in statements {
      guard case .page(let u)? = Lookup.Input.parse(t).first else { continue }
      /* a site with a reader of Papers' own (DBLP's) is asked instead, as its page sits behind a check */
      if let (row, values) = Sites.site(for: u), row.reader != nil, let a = await s.site(row, values) {
        statements.append(.site(row.id, answer: a, on: u)); continue
      }
      guard let got = await s.fetch(u) else { statements.append(.meta([], on: u)); continue }
      switch got {
      case .pdf(let d, let from): pdf = PDF(data: d, from: from)
      case .page(let p):
        statements.append(.meta(p.tags, on: p.on))
        let said = Page.read(p.tags, address: p.on)
        statements.append(.text(HTML.text(p.html), on: p.on))
        /* a page that states nothing of its paper (ECVA's has no tags at all): its PDF, when it links to few, as a list
           links many */
        if pdf == nil, said.title == nil, said.doi == nil, said.arxiv == nil, said.pdf == nil {
          let links = Fetch.links(p.html, base: p.on, doi: said.doi)
          if (1...Self.fewLinks).contains(links.count) { pdf = PDF(from: links[0], guessed: true, among: links.count) }
        }
      }
    }
    let answered = Set(statements.compactMap { if case .site(let id, _, _) = $0 { return id } else { return nil } })
    for case .meta(_, let on?) in statements {
      guard let (row, values) = Sites.site(for: on), row.reader != nil, !answered.contains(row.id), let a = await s.site(row, values) else { continue }
      statements.append(.site(row.id, answer: a, on: on)); break
    }
    if pdf == nil {
      for case .meta(let tags, let on) in statements { if let u = Page.read(tags, address: on).pdf { pdf = PDF(from: u); break } }
    }
    if pdf?.data == nil, let u = pdf?.from, let d = await s.pdf(u) { pdf?.data = d }
  }

  /* a page of one paper links its PDF, a supplement and an appendix */
  static let fewLinks = 3

  /* ---------- the whole way, for every route (the window's adding, the button's inbox, the benchmark) ---------- */

  public struct Outcome {
    public var entry: BibEntry?
    public var found: Bool
    public var pdf: Data?
    public var pdfFound = false
  }

  /* a guessed PDF names no paper, the page does, so it is set aside while the paper is found; findPDF decides whether
     one is wanted (the setting, a paper with a PDF already) */
  public static func take(_ given: Material, added day: String, _ s: Services, findPDF: ((BibEntry) async -> Data?)? = nil) async -> Outcome {
    var m = given
    await m.gather(s)
    let guessed = m.pdf?.guessed == true ? m.pdf : nil
    if guessed != nil { m.pdf = nil }
    Saving.tell?(.record, .lookingUp)
    var (found, read) = await m.identify(added: day, s)
    if found == nil, let g = guessed, g.data != nil, (1...fewLinks).contains(g.among) {
      Saving.tell?(.record, .readingPDFTitle)
      m.pdf = g
      (found, read) = await m.identify(added: day, s)
    }
    if let g = guessed, m.pdf == nil, let d = g.data, let f = found {
      let e = f.entry
      if Lookup.fits(d, arXiv: e.arXiv, doi: e.doi, title: BibTeX.plain(e.plainTitle)) { m.pdf = g }
    }
    var out = Outcome(entry: found?.entry ?? m.unidentified(read, added: day), found: found != nil, pdf: m.pdf?.data)
    if out.pdf == nil, m.ask == .find, let e = found?.entry, let findPDF {
      out.pdf = await findPDF(e); out.pdfFound = out.pdf != nil
      if let d = out.pdf { out.entry = Lookup.raise(e, to: Evidence(pdf: d).venue) }
    }
    if var e = out.entry, e["keywords"] == nil, let d = out.pdf {
      let k = Evidence(pdf: d).keywords
      if !k.isEmpty { e["keywords"] = k.map(BibTeX.escape).joined(separator: ", "); out.entry = e }
    }
    return out
  }

  /* ---------- reading, and the paper it names ---------- */

  /* a preprint is raised to the venue its PDF names, as the published version is the one cited */
  public func identify(added: String, _ s: Services) async -> (found: Lookup.Found?, read: Evidence?) {
    let read = pdf?.data.map(Evidence.init(pdf:))
    func raised(_ f: Lookup.Found?) -> Lookup.Found? { f.map { Lookup.Found(entry: Lookup.raise($0.entry, to: read?.venue)) } }
    if let (said, own) = page(added: added), said.title != nil || said.doi != nil || said.arxiv != nil || own != nil,
       let f = Page.paper(said, own: own, found: await s.find(Evidence(page: said), nil, added), added: added) {
      return (raised(f), nil)
    }
    for case .line(let t) in statements {
      if let k = Lookup.Input.parse(t).first.flatMap(Evidence.init), let f = await s.find(k, nil, added) { return (raised(f), nil) }
    }
    for case .bibtex(let t) in statements {
      guard let given = BibTeX.parse(t).first else { continue }
      return (Self.reconciled(given, with: await s.find(Evidence(record: given), nil, added)), nil)
    }
    guard let read else { return (nil, nil) }
    return (raised(await s.find(read, pdf?.from.flatMap { Lookup.arxivID(in: $0.absoluteString, strict: true) }, added)), read)
  }

  public func page(added: String) -> (said: Page.Said, own: BibEntry?)? {
    var tags: Page.Said?
    for case .meta(let t, let on) in statements {
      var said = Page.read(t, address: on)
      for case .text(let x, _) in statements { said = Page.reading(said, text: x) }
      tags = said; break
    }
    for case .site(let id, let answer, let on) in statements {
      guard let r = Sites.read(id, answer: answer, address: on, added: added) else { continue }
      let said = tags.map { Page.filled(r.said, from: $0) } ?? r.said
      guard let record = r.own else { return (said, Page.entry(said, added: added)) }
      return (said, Rank.combine([(record, .site)] + [tags.flatMap { Page.entry($0, added: added) }.map { ($0, Rank.tags) }].compactMap { $0 }))
    }
    return tags.map { ($0, nil) }
  }

  /* ---------- a record given, as evidence ---------- */

  public static func reconciled(_ given: BibEntry, with found: Lookup.Found?) -> Lookup.Found {
    guard let found, Same.records(found.entry, given) else { return Lookup.Found(entry: given) }
    return Lookup.Found(entry: Rank.combine([(found.entry, .registry), (given, .given)]))
  }

  public func unidentified(_ read: Evidence?, added: String) -> BibEntry? {
    guard pdf?.data != nil else { return nil }
    let name = pdf?.name.map { ($0 as NSString).deletingPathExtension }
      ?? pdf?.from.map { $0.deletingPathExtension().lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "Saved PDF"
    return Lookup.unidentified(read ?? Evidence(), name: name, added: added)
  }
}
