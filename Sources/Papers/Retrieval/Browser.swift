/* a WebKit view in no window passes OpenReview's, DBLP's Anubis and IEEE's checks as one in a window does; with
   Safari's User-Agent OpenReview's check fails, so WebKit's own is kept. Its cookies are in a store of its own,
   Safari's untouched. Nothing is clicked and nothing is asked of the user */
import AppKit
import WebKit
import PapersCore

@MainActor final class Browser: NSObject, WKNavigationDelegate {
  static let shared = Browser()
  static var live: Fetch.Browser {
    Fetch.Browser(show: { @MainActor u in await shared.show(u) }, session: { @MainActor u in await shared.session(u) })
  }

  private let store = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "6A1F4C2E-7B3D-4E59-9C08-5D2B1A7E3F60")!)
  private var web: WKWebView?
  private var agent: String?
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private var busy = false
  private var status = 0, mitigated = false, failed = false, pdf: URL?, changed = Date()

  private func view() -> WKWebView {
    if let web { return web }
    let c = WKWebViewConfiguration()
    c.websiteDataStore = store
    c.mediaTypesRequiringUserActionForPlayback = .all
    let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900), configuration: c)
    w.navigationDelegate = self
    web = w
    return w
  }

  /* ---------- a page shown ---------- */

  func show(_ u: URL) async -> Fetch.Shown? {
    await turn()
    let web = view()
    status = 0; mitigated = false; failed = false; pdf = nil; changed = Date()
    web.load(URLRequest(url: u))
    let shown = await settle(web, u)
    web.stopLoading()
    web.loadHTMLString("", baseURL: nil)   /* the page's scripts stopped until the next */
    done()
    return shown
  }

  private func settle(_ web: WKWebView, _ u: URL) async -> Fetch.Shown? {
    let start = Date()
    var seen: Fetch.Shown?
    while Date().timeIntervalSince(start) < 60 {
      try? await Task.sleep(for: .milliseconds(500))
      if let p = pdf {
        return await bytes(p).map { Fetch.Shown(address: p, tags: [], pdf: $0) }
      }
      if mitigated || failed { return nil }
      if web.isLoading { continue }
      guard let page = try? await web.callAsyncJavaScript(Self.read, arguments: [:], contentWorld: .defaultClient) as? [String: Any] else { continue }
      if Fetch.isCheck(page["title"] as? String ?? "") || status == 202 { changed = Date(); continue }
      let tags = (page["tags"] as? [[String]] ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
      seen = Fetch.Shown(address: web.url ?? u, tags: tags, html: page["html"] as? String ?? "")
      if tags.contains(where: { Page.titleTags.contains($0.0.lowercased()) }) { return seen }
      if Date().timeIntervalSince(changed) > 4 { return seen }
    }
    return seen
  }

  /* the tags in the shape Page.tags gives and the button sends */
  private static let read = """
    return { title: document.title, tags: [...document.querySelectorAll("meta[name], meta[property]")]
      .map(m => [m.getAttribute("name") || m.getAttribute("property"), m.getAttribute("content") || ""]).filter(t => t[0] && t[1])
      .concat([...document.querySelectorAll('script[type="application/ld+json"]')].map(s => ["application/ld+json", s.textContent.slice(0, 200000)])),
      html: document.documentElement.outerHTML };
    """

  private func bytes(_ u: URL) async -> Data? {
    var r = URLRequest(url: u, timeoutInterval: 30)
    r.httpShouldHandleCookies = false
    for (k, v) in await session(u) { r.setValue(v, forHTTPHeaderField: k) }
    guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, Lookup.isPDF(d) else { return nil }
    return d
  }

  /* ---------- its session, lent to a plain request ---------- */

  func session(_ u: URL) async -> [String: String] {
    guard let host = u.host?.lowercased() else { return [:] }
    let path = u.path.isEmpty ? "/" : u.path
    let mine = await store.httpCookieStore.allCookies().filter { c in
      let d = c.domain.lowercased()
      let fits = d.hasPrefix(".") ? host == d.dropFirst() || host.hasSuffix(d) : host == d
      return fits && path.hasPrefix(c.path) && (!c.isSecure || u.scheme == "https") && (c.expiresDate.map { $0 > Date() } ?? true)
    }
    guard !mine.isEmpty else { return [:] }
    var h = HTTPCookie.requestHeaderFields(with: mine)
    if agent == nil { agent = try? await view().evaluateJavaScript("navigator.userAgent") as? String }
    if let agent { h["User-Agent"] = agent }
    return h
  }

  /* ---------- one page at a time ---------- */

  private func turn() async {
    if !busy { busy = true; return }
    await withCheckedContinuation { waiting.append($0) }
  }
  private func done() {
    if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
  }

  /* ---------- what its navigations say ---------- */

  func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    guard r.isForMainFrame, let h = r.response as? HTTPURLResponse else { return .allow }
    status = h.statusCode
    changed = Date()
    if h.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" { mitigated = true; return .cancel }
    if (h.mimeType ?? "").lowercased().contains("pdf"), let u = h.url { pdf = u; return .cancel }
    return .allow
  }
  func webView(_ w: WKWebView, didFinish n: WKNavigation!) { changed = Date() }
  func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failing(e) }
  func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failing(e) }
  /* a check reloading its page cancels the load, as a PDF caught does */
  private func failing(_ e: Error) {
    let e = e as NSError
    if pdf != nil || mitigated || e.code == NSURLErrorCancelled || e.code == 102 /* WebKit's "frame load interrupted" */ { return }
    failed = true
  }
}
