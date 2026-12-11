/* an address given as http:// is tried as https:// first: PMLR names its PDFs so, and App Transport Security refuses
   plain http. A page a plain request cannot read is loaded in Papers' own browser where the platform has one, but never
   for Cloudflare's managed check, which a hidden browser never clears: nothing here gets round a check */
import Foundation

public enum Fetch {
  public struct Shown {
    public var address: URL; public var tags: [(String, String)] = []; public var html = ""; public var pdf: Data?
    public init(address: URL, tags: [(String, String)] = [], html: String = "", pdf: Data? = nil) {
      self.address = address; self.tags = tags; self.html = html; self.pdf = pdf
    }
  }
  public struct Browser {
    public var show: (URL) async -> Shown?
    public var session: (URL) async -> [String: String]   /* the browser's cookies and User-Agent for the address, so a check passed once serves every later plain request */
    public init(show: @escaping (URL) async -> Shown?, session: @escaping (URL) async -> [String: String]) {
      self.show = show; self.session = session
    }
  }
  public static var browser: Browser?   /* set by the platform at launch; nil in the checks */

  /* on: where it ended after any redirect, which its relative addresses are read against */
  public struct Seen {
    public var tags: [(String, String)]; public var on: URL; public var html: String
    public init(tags: [(String, String)], on: URL, html: String) { self.tags = tags; self.on = on; self.html = html }
  }
  public enum Got { case pdf(Data, from: URL), page(Seen) }

  /* nil for a failure, or a check not passed */
  public static func open(_ u: URL) async -> Got? {
    if u.scheme?.lowercased() == "http", var c = URLComponents(url: u, resolvingAgainstBaseURL: false) {
      c.scheme = "https"
      if let s = c.url, let got = await load(s) { return got }
    }
    return await load(u)
  }

  public static func pdf(_ u: URL) async -> Data? {
    switch await open(u) {
    case .pdf(let d, _)?: return d
    case .page(let p)?:
      for h in hops(p.html, base: p.on).prefix(2) where h != u { if case .pdf(let d, _)? = await open(h) { return d } }
      return nil
    case nil: return nil
    }
  }

  private static func load(_ u: URL) async -> Got? {
    let plain = await get(u)
    if let p = plain, p.status == 200, Lookup.isPDF(p.data) { return .pdf(p.data, from: p.address) }
    let html = plain.map { String(decoding: $0.data.prefix(2_000_000), as: UTF8.self) } ?? ""
    let tags = Page.tags(html: html)
    if let b = browser, let p = plain, p.html, wantsBrowser(status: p.status, mitigated: p.mitigated, html: html, tags: tags),
       let host = u.host?.lowercased(), await Pace.shared.turn(host), let shown = await b.show(u) {
      if let d = shown.pdf { return .pdf(d, from: shown.address) }
      return .page(Seen(tags: shown.tags, on: shown.address, html: shown.html))
    }
    guard let p = plain, p.status == 200, !isCheck(HTML.title(html)) else { return nil }
    return .page(Seen(tags: tags, on: p.address, html: html))
  }

  public struct Answer {
    public var data: Data
    public var status: Int
    public var address: URL
    public var html: Bool
    public var mitigated: String?
  }
  public static func get(_ u: URL) async -> Answer? {
    guard let host = u.host?.lowercased(), await Pace.shared.turn(host) else { return nil }
    var r = URLRequest(url: u, timeoutInterval: 20)
    r.setValue(Lookup.agent, forHTTPHeaderField: "User-Agent")
    if let session = await browser?.session(u), !session.isEmpty {
      r.httpShouldHandleCookies = false
      for (k, v) in session { r.setValue(v, forHTTPHeaderField: k) }
    }
    guard let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse else {
      await Pace.shared.answered(host, status: nil, retryAfter: nil)
      return nil
    }
    await Pace.shared.answered(host, status: h.statusCode, retryAfter: h.value(forHTTPHeaderField: "Retry-After"))
    let type = (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
    return Answer(data: d, status: h.statusCode, address: h.url ?? u, html: type.contains("html") || type.isEmpty,
                  mitigated: h.value(forHTTPHeaderField: "cf-mitigated"))
  }

  /* ---------- what a page asks ---------- */

  /* cf-mitigated: challenge is Cloudflare's managed check; 202 is IEEE's and Anubis's check, 403, 429 and 503 a check's
     or a site's refusing what is not a browser; a page with no title among its tags is built by script (OpenReview's) */
  public static func wantsBrowser(status: Int, mitigated: String?, html: String, tags: [(String, String)]) -> Bool {
    if mitigated?.lowercased() == "challenge" { return false }
    if [202, 403, 429, 503].contains(status) { return true }
    guard status == 200 else { return false }
    if isCheck(HTML.title(html)) { return true }
    return !tags.contains { Page.titleTags.contains($0.0.lowercased()) }
  }

  /* as Cloudflare's, Anubis's, OpenReview's and Akamai's checks title themselves */
  public static func isCheck(_ title: String) -> Bool {
    let t = title.lowercased()
    return ["just a moment", "verifying your browser", "verify you are human", "verifying you are human", "not a bot", "checking your browser",
            "attention required", "are you a robot", "pardon our interruption", "security verification", "one more step"].contains { t.contains($0) }
  }

  public static func hops(_ html: String, base: URL) -> [URL] {
    var out: [URL] = []
    for tag in HTML.elements(html, "meta") where HTML.attributes(tag)["http-equiv"]?.lowercased() == "refresh" {
      if let c = HTML.attributes(tag)["content"], let i = c.range(of: "url=", options: .caseInsensitive) {
        out.append(contentsOf: [String(c[i.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))].compactMap { address($0, base) })
      }
    }
    for (name, attr) in [("embed", "src"), ("object", "data"), ("iframe", "src")] {
      out += HTML.elements(html, name).compactMap { HTML.attributes($0)[attr] }.compactMap { address($0, base) }
    }
    return unique(out)
  }

  /* guesses, for the caller to check (Lookup.findPDF, Material.gather); those naming the paper's DOI first (ACM's
     /doi/pdf/<doi>). The same rule as Extension/page.js's pdfLinks, kept alike */
  public static func links(_ html: String, base: URL, doi: String? = nil) -> [URL] {
    var ranked: [(rank: Int, url: URL)] = HTML.elements(html, "link").map(HTML.attributes).filter { $0["type"]?.lowercased() == "application/pdf" }
      .compactMap { $0["href"] }.compactMap { address($0, base) }.map { (0, $0) }
    if let a = try? NSRegularExpression(pattern: "<a\\b([^>]*)>(.*?)</a>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
      for m in a.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
        guard let at = Range(m.range(at: 1), in: html), let tx = Range(m.range(at: 2), in: html) else { continue }
        let attrs = HTML.attributes("<a \(html[at])>")
        guard let href = attrs["href"], let u = address(href, base) else { continue }
        let label = [HTML.unescape(String(html[tx]).replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)), attrs["title"] ?? "", attrs["aria-label"] ?? ""].joined(separator: " ")
        if label.range(of: "\\bpdf\\b", options: [.regularExpression, .caseInsensitive]) != nil
            || u.path.range(of: "\\.pdf$|/e?pdf(/|$)", options: [.regularExpression, .caseInsensitive]) != nil { ranked.append((1, u)) }
      }
    }
    let own = doi?.lowercased()
    let ordered = ranked.enumerated().map { i, r in
      (own.map { (r.url.absoluteString.removingPercentEncoding ?? r.url.absoluteString).lowercased().contains($0) } == true ? r.rank - 10 : r.rank, i, r.url)
    }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    return unique(ordered).filter { $0 != base }
  }

  private static func address(_ s: String, _ base: URL) -> URL? {
    guard !s.isEmpty, !s.hasPrefix("#"), !s.lowercased().hasPrefix("javascript:"), let u = URL(string: s, relativeTo: base)?.absoluteURL,
          ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
    return u
  }
  private static func unique(_ us: [URL]) -> [URL] { var seen = Set<URL>(); return us.filter { seen.insert($0).inserted } }
}

/* ---------- pacing, as Zotero's Find Available PDF paces ---------- */

public actor Pace {
  public static let shared = Pace()
  /* for a replay of recorded answers, which asks no host */
  public nonisolated(unsafe) static var off = false
  private var next: [String: Date] = [:], left: [String: Date] = [:], failures: [String: Int] = [:]

  public func turn(_ host: String, every: Double = 1) async -> Bool {
    let now = Date()
    if Self.off { return true }
    if let l = left[host], l > now { return false }
    let slot = max(now, next[host] ?? now)
    next[host] = slot.addingTimeInterval(every)
    if slot > now { try? await Task.sleep(for: .seconds(slot.timeIntervalSince(now))) }
    return true
  }

  public func answered(_ host: String, status: Int?, retryAfter: String?) {
    let now = Date()
    if let wait = retryAfter.flatMap(Self.seconds), wait > 0 {
      if wait <= 60 { next[host] = max(next[host] ?? now, now.addingTimeInterval(wait)) } else { left[host] = now.addingTimeInterval(wait) }
    }
    if let s = status, s < 400 { failures[host] = 0; return }
    failures[host, default: 0] += 1
    if failures[host]! > 5 { left[host] = max(left[host] ?? now, now.addingTimeInterval(600)); failures[host] = 0 }
  }

  /* HTTP's Retry-After is seconds or a date */
  public static func seconds(_ v: String) -> Double? {
    if let s = Double(v.trimmingCharacters(in: .whitespaces)) { return s }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT")
    f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    return f.date(from: v).map { $0.timeIntervalSinceNow }
  }
}
