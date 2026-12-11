import Foundation

extension Lookup {
  public static func unpaywallPDF(_ data: Data) -> URL? {
    guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    let best = (j["best_oa_location"] as? [String: Any])?["url_for_pdf"] as? String
    let any = (j["oa_locations"] as? [[String: Any]])?.compactMap { $0["url_for_pdf"] as? String }.first
    return (best ?? any).flatMap(URL.init(string:))
  }
}
