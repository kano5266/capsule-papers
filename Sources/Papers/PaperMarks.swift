/* a PDF's marks as the reader left them in it: the chat's list_marks (PaperTools) and papers note (Command/) */
import PDFKit

enum PaperMarks {
  static func list(_ doc: PDFDocument) -> [[String: Any]] {
    var out: [[String: Any]] = []
    for i in 0..<doc.pageCount {
      guard let p = doc.page(at: i) else { continue }
      for a in p.annotations where ["Highlight", "Underline", "StrikeOut", "Text", "FreeText", "Square", "Ink"].contains(a.type ?? "") {
        var d: [String: Any] = ["kind": (a.type ?? "").lowercased(), "page": i + 1, "author": a.userName ?? ""]
        if ["Highlight", "Underline", "StrikeOut"].contains(a.type ?? ""), let w = p.selection(for: a.bounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !w.isEmpty {
          d["words"] = w.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
        if let note = a.contents, !note.isEmpty { d["note"] = note }
        out.append(d)
      }
    }
    return out
  }
}
