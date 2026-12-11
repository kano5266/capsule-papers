import Foundation

public enum HTML {
  static func elements(_ html: String, _ name: String) -> [String] {
    guard let r = try? NSRegularExpression(pattern: "<\(name)\\b[^>]*>", options: .caseInsensitive) else { return [] }
    return r.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { Range($0.range, in: html).map { String(html[$0]) } }
  }

  public static func attributes(_ tag: String) -> [String: String] {
    guard let r = try? NSRegularExpression(pattern: "([A-Za-z_:.-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))") else { return [:] }
    var out: [String: String] = [:]
    for x in r.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
      guard let k = Range(x.range(at: 1), in: tag) else { continue }
      out[tag[k].lowercased()] = [2, 3, 4].lazy.compactMap { Range(x.range(at: $0), in: tag) }.first.map { unescape(String(tag[$0])) } ?? ""
    }
    return out
  }

  public static func title(_ html: String) -> String {
    guard let open = html.range(of: "<title", options: .caseInsensitive), let gt = html[open.upperBound...].firstIndex(of: ">"),
          let close = html.range(of: "</title>", options: .caseInsensitive, range: gt..<html.endIndex) else { return "" }
    return unescape(String(html[html.index(after: gt)..<close.lowerBound])).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  public static func unescape(_ s: String) -> String {
    guard s.contains("&") else { return s }
    var out = s
    for (e, c) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
      out = out.replacingOccurrences(of: e, with: c)
    }
    if let r = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);") {
      for m in r.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
        guard let whole = Range(m.range, in: out), let n = Range(m.range(at: 2), in: out) else { continue }
        let hex = Range(m.range(at: 1), in: out).map { !out[$0].isEmpty } ?? false
        if let v = UInt32(out[n], radix: hex ? 16 : 10), let u = Unicode.Scalar(v) { out.replaceSubrange(whole, with: String(Character(u))) }
      }
    }
    return out.replacingOccurrences(of: "&amp;", with: "&")
  }

  public static func text(_ html: String) -> String {
    html.replacingOccurrences(of: "(?is)<(script|style)\\b.*?</\\1>", with: " ", options: .regularExpression)
      .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
  }
}
