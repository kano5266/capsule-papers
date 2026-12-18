/* the tools that read a PDF for an agent, in Papers' MCP server and Proof's: its pages' text as PDFKit reads it, the
   text a citation is found in (Quotes.swift), and a page drawn as a picture. Codex reads a PDF only through the shell,
   with whatever the Mac has installed */
import AppKit
import PDFKit

@MainActor package enum PageTools {
  /* an answer's text: Codex keeps 10,000 tokens of a tool's answer (each model's truncation_policy in its models
     cache), Claude Code 25,000 (MAX_MCP_OUTPUT_TOKENS) */
  static let most = 24_000
  /* the longer side of a page's picture, in pixels */
  static let side: CGFloat = 1600

  package static func tools(_ more: [String: Any] = [:]) -> [[String: Any]] {
    let page: [String: Any] = ["type": "integer", "minimum": 1, "description": "A page's number, from 1."]
    return [
      ToolServer.tool("read_pages", "Read the pages", "The text of the PDF's pages from one page to another, page by page, as PDFKit reads it: the text your quotes are found in. At most about 24,000 characters an answer, whole pages; its last line says where to go on.",
                      more.merging(["from": page, "to": page]) { a, _ in a }),
      ToolServer.tool("see_page", "See a page", "One page drawn as a picture, with the reader's marks: for its figures, tables, equations and layout, which the text does not show.",
                      more.merging(["page": page]) { a, _ in a }, required: ["page"]),
    ]
  }

  /* nil: not one of these tools */
  package static func call(_ tool: String, _ args: [String: Any], _ doc: PDFDocument) -> [String: Any]? {
    let n = { (k: String) in (args[k] as? NSNumber)?.intValue }, count = doc.pageCount
    switch tool {
    case "read_pages":
      let from = n("from") ?? 1, to = min(n("to") ?? count, count)
      guard from >= 1, from <= count else { return ToolServer.text("There is no page \(from): this PDF has \(count).", bad: true) }
      guard to >= from else { return ToolServer.text("Give a last page from \(from) on.", bad: true) }
      var out = "", last = from - 1
      for i in from...to {
        let text = (doc.page(at: i - 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let part = "[page \(i) of \(count)]\n" + (text.isEmpty ? "(no text: see_page shows it)" : text) + "\n\n"
        if !out.isEmpty, out.count + part.count > most { break }
        out += part.count > most ? String(part.prefix(most)) + "\n(the rest of page \(i) cut)\n\n" : part
        last = i
      }
      out += last < to ? "Pages \(last + 1) to \(to) not given: read_pages from \(last + 1)." : "End of page \(to)."
      return ToolServer.text(out)
    case "see_page":
      guard let p = n("page"), p >= 1, p <= count, let page = doc.page(at: p - 1) else { return ToolServer.text("Give a page from 1 to \(count).", bad: true) }
      guard let png = picture(page) else { return ToolServer.text("Page \(p) could not be drawn.", bad: true) }
      return ["content": [["type": "text", "text": "Page \(p) of \(count)."],
                          ["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"]], "isError": false]
    default: return nil
    }
  }

  /* drawn white, then the page as shown (its crop box, turned by its rotation) */
  static func picture(_ page: PDFPage) -> Data? {
    var size = page.bounds(for: .cropBox).size
    if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
    guard size.width > 0, size.height > 0 else { return nil }
    let k = side / max(size.width, size.height)
    let w = Int((size.width * k).rounded()), h = Int((size.height * k).rounded())
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    let cg = ctx.cgContext
    cg.scaleBy(x: k, y: k)
    page.draw(with: .cropBox, to: cg)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
  }
}
