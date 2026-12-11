import Foundation

extension Lookup {
  public static var agent = "CapsulePapers/1"

  /* set by the platform at launch (on the Mac, from Prefs); nil in the checks and the benchmark */
  public nonisolated(unsafe) static var email: () -> String? = { nil }

  /* arXiv's API asks for a request in three seconds; an email puts the asking in Crossref's polite pool, answered more
     steadily */
  public struct Host { public var every: Double?; public var polite = false }
  public static let hosts: [String: Host] = [
    "export.arxiv.org": Host(every: 3), "sparql.dblp.org": Host(every: 1), "doi.org": Host(every: 1), "api.crossref.org": Host(every: nil, polite: true),
  ]

  /* 404 and 410 are answers to Pace, not failures: a DOI Crossref does not know is asked of doi.org next */
  public static func get(_ url: URL, accept: String? = nil) async throws -> Data {
    let name = url.host?.lowercased() ?? "", host = hosts[name]
    Saving.asking(name)
    guard await Pace.shared.turn(name, every: host?.every ?? 0) else { throw URLError(.cannotConnectToHost) }
    try Task.checkCancellation()
    var u = url
    if host?.polite == true, let email = email(), var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
      c.percentEncodedQuery = [c.percentEncodedQuery, "mailto=" + (email.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "@.-_"))) ?? email)]
        .compactMap { $0 }.joined(separator: "&")
      u = c.url ?? url
    }
    var r = URLRequest(url: u, timeoutInterval: 20)
    r.setValue(agent, forHTTPHeaderField: "User-Agent")
    if let accept { r.setValue(accept, forHTTPHeaderField: "Accept") }
    var wait = 1.0
    for attempt in 0..<2 {
      if attempt > 0 { try await Task.sleep(for: .seconds(wait)) }
      guard let (data, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse else {
        try Task.checkCancellation()   /* an answer no longer wanted is no failure of the host's (Pace) */
        await Pace.shared.answered(name, status: nil, retryAfter: nil); continue
      }
      await Pace.shared.answered(name, status: [404, 410].contains(h.statusCode) ? 200 : h.statusCode, retryAfter: h.value(forHTTPHeaderField: "Retry-After"))
      if h.statusCode == 200 { return data }
      guard h.statusCode == 429 || h.statusCode >= 500 else { break }
      wait = min(max(h.value(forHTTPHeaderField: "Retry-After").flatMap(Pace.seconds) ?? 1, 1), 10)
    }
    throw URLError(.badServerResponse)
  }

  /* URLComponents leaves a "+" in a value, which a server reads as a space */
  public static func address(_ base: String, _ query: KeyValuePairs<String, String>) -> URL {
    var c = URLComponents(string: base)!
    c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
    c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return c.url!
  }
}
