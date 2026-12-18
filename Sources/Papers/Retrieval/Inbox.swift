/* the button decides nothing: it sends what only the browser has, and Papers decides here. A port of its own, not
   Zotero's, so Zotero may run beside Papers */
import Foundation
import CommonRules
import PapersCore

final class Inbox: @unchecked Sendable {   /* its state is touched on its own queue only */
  static let port: UInt16 = 23120
  typealias State = LocalServer.State
  private typealias Request = LocalServer.Request

  private var library: Library
  var onState: (State) -> Void = { _ in }
  var onSaved: (String) -> Void = { _ in }   /* a paper's key, once filed */
  /// What the window is told of each save as it goes, on the inbox's queue: its start, each step (the paper's title
  /// once the page is read), its end, with the popup's status, the page's host and what failed.
  enum Told: Sendable {
    case began(Int)
    case step(Int, Saving.Step, title: String?)
    case ended(Int, status: String, title: String?, page: String?, error: String?)
  }
  var onTold: @Sendable (Told) -> Void = { _ in }
  private var saves = 0
  var services = Material.Services.live      /* replaced by the checks, which ask no service */
  private let queue = DispatchQueue(label: "capsule.papers.inbox")
  /* the save under way, as Saving tells it: its stage, its step, whether its PDF was asked for */
  private var progress: [String: Any] = [:]
  private let server: LocalServer

  init(library: Library, port: UInt16 = Inbox.port) {
    self.library = library
    server = LocalServer(port: port, queue: queue) { r in
      guard let o = r.headers["origin"], Self.isExtension(o) else { return "" }
      return "Access-Control-Allow-Origin: \(o)\r\nAccess-Control-Allow-Methods: GET, POST\r\nAccess-Control-Allow-Headers: Content-Type\r\nVary: Origin\r\n"
    }
    server.onState = { [weak self] s in self?.onState(s) }
    server.handle = { [weak self] req, reply in self?.handle(req, reply) }
  }

  func use(_ library: Library, onSaved: @escaping (String) -> Void, onTold: @escaping @Sendable (Told) -> Void = { _ in }) {
    queue.async { self.library = library; self.onSaved = onSaved; self.onTold = onTold }
  }
  func start() { server.start() }
  func stop() { server.stop() }

  /* a web page's origin is its site's, and it cannot claim another */
  static func isExtension(_ origin: String) -> Bool {
    ["safari-web-extension://", "chrome-extension://", "moz-extension://"].contains { origin.lowercased().hasPrefix($0) }
  }

  /* the button: an extension's origin, or Chrome's extension asking with GET, which sends no Origin but marks the
     request as made by no site (Sec-Fetch-Site: none), a header the browser alone writes and no page can set */
  static func fromButton(_ r: LocalServer.Request) -> Bool {
    if let o = r.headers["origin"] { return isExtension(o) }
    return r.headers["sec-fetch-site"]?.lowercased() == "none"
  }

  /* ---------- answered ---------- */

  private func handle(_ req: Request, _ reply: @escaping LocalServer.Reply) {
    func json(_ code: Int, _ obj: [String: Any]) { reply(code, "application/json", (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()) }
    guard LocalServer.fromLoopback(req), Self.fromButton(req) else {
      return reply(403, "text/plain", Data("Only Papers' own button may save here.".utf8))
    }
    switch (req.method, req.path) {
    case ("OPTIONS", _): reply(204, nil, Data())
    case ("GET", "/ping"):
      library.load()
      json(200, ["app": "Capsule Papers", "library": library.info.shownName])
    case ("GET", "/plan"):
      /* {} for a page whose site needs no knowing (Sites) */
      guard let u = req.query["url"].flatMap(URL.init(string:)), let p = Sites.plan(for: u) else { return json(200, [:]) }
      json(200, ["site": p.site, "fetch": p.fetch.map(\.absoluteString), "unless": p.unless])
    case ("GET", "/progress"):
      json(200, progress)
    case ("POST", "/save"):
      let m = Material(json: req.json as? [String: Any] ?? [:], ask: .given), s = told(services)   /* read here, on the queue */
      progress = ["stage": Saving.Stage.page.rawValue, "step": Saving.Step.readingPage.key, "pdf": false]
      saves += 1
      let id = saves, title = m.page(added: "")?.said.title
      let page = ((req.json as? [String: Any])?["statements"] as? [[String: Any]])?.lazy.compactMap { ($0["on"] as? String).flatMap(URL.init(string:))?.host }.first
      onTold(.began(id)); onTold(.step(id, .readingPage, title: nil))
      let tell: @Sendable (Saving.Stage?, Saving.Step) -> Void = { stage, step in
        self.queue.async {
          if let stage { self.progress["stage"] = stage.rawValue; if stage == .pdf { self.progress["pdf"] = true } }
          self.progress["step"] = step.key; self.progress["service"] = step.service
          let read = (self.progress["stage"] as? Int ?? 0) > Saving.Stage.page.rawValue
          self.onTold(.step(id, step, title: read ? title : nil))
        }
      }
      Task {
        let done = await Saving.$tell.withValue(tell) { await self.save(m, s) }
        self.queue.async {
          self.onTold(.ended(id, status: done["status"] as? String ?? "failed", title: done["title"] as? String, page: page, error: done["error"] as? String))
          json(201, done.filter { $0.key != "error" })
        }
      }
    case ("POST", "/tags"):
      let body = req.json as? [String: Any] ?? [:]
      library.load()
      guard let key = body["key"] as? String, var p = library.paper(key), let given = body["tags"] as? [String] else { return json(404, [:]) }
      var tags: [String] = []
      for t in given.map { TagName.clean($0) } where !t.isEmpty && !tags.contains(t) { tags.append(t) }
      p.tags = tags
      guard (try? library.save(p)) != nil else { return json(500, [:]) }
      json(200, ["tags": p.tags])
    default: reply(404, nil, Data())
    }
  }

  /* the services, telling the save's stages as they are asked */
  private func told(_ s: Material.Services) -> Material.Services {
    var t = s
    t.pdf = { u in Saving.tell?(.pdf, .downloadingPDF); return await s.pdf(u) }
    t.site = { row, values in Saving.tell?(.page, .askingSite); return await s.site(row, values) }
    return t
  }

  /* filed with the PDF that came from the page and no other, as the button asks for this page's */
  private func save(_ sent: Material, _ s: Material.Services) async -> [String: Any] {
    let day = ZoteroItem.now()
    let taken = await Material.take(sent, added: day, s)
    return await withCheckedContinuation { c in
      queue.async {
        self.library.load()
        guard let entry = taken.entry else { return c.resume(returning: ["status": "none"]) }
        self.progress["stage"] = Saving.Stage.saved.rawValue; self.progress["step"] = Saving.Step.saving.key; self.progress["service"] = nil
        let a: Library.Added
        do { a = try self.library.add(entry, pdf: taken.pdf) } catch { return c.resume(returning: ["status": "failed", "error": error.localizedDescription]) }
        guard let p = self.library.paper(a.key) else { return c.resume(returning: ["status": "failed"]) }
        self.onSaved(p.key)
        let status: String
        switch a {
        case .new: status = taken.found ? "new" : "kept"
        case .updated: status = "updated"
        case .unchanged: status = "unchanged"
        case .published: status = "published"
        }
        c.resume(returning: ["status": status, "key": p.key, "title": BibTeX.plain(p.title), "pdf": p.hasPDF, "tags": p.tags,
                             "byline": Reference.byline(p),
                             "suggested": Suggest.rules(self.library).suggestions(for: p, declined: self.library.info.declined(for: p.key)).map { ["tag": $0.tag, "why": $0.reason.said] },
                             "known": Suggest.tags(self.library),
                             "colors": Dictionary(uniqueKeysWithValues: Suggest.tags(self.library).compactMap { t in self.library.info.color(of: t).map { (t, $0) } })])
      }
    }
  }
}
