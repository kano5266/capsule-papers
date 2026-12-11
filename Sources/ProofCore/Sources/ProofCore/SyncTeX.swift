// TeX Live's SyncTeX parser is built in: Sources/SyncTeXParser, its version and source in its README.md. Proof's core:
// a source line to the PDF's boxes and a PDF's place to its source line, on the Mac and the iPad alike.
import CoreGraphics
import Foundation
import SyncTeXParser

/// In the page's points from its top left: from v − height down past the baseline by the depth, as the parser's
/// documentation draws a box.
public struct Box {
    public let page: Int; public let rect: CGRect
    public init(page: Int, rect: CGRect) { self.page = page; self.rect = rect }
}

public func forwardSearch(pdf: String, tex: String, line: Int) -> [Box] {
    guard let scanner = synctex_scanner_new_with_output_file(pdf, nil, 1) else { return [] }
    defer { synctex_scanner_free(scanner) }
    var boxes: [Box] = []
    guard synctex_display_query(scanner, tex, Int32(line), 0, 0) > 0 else { return [] }
    while let node = synctex_scanner_next_result(scanner) {
        let page = Int(synctex_node_page(node))
        let h = Double(synctex_node_box_visible_h(node)), v = Double(synctex_node_box_visible_v(node))
        let w = Double(synctex_node_box_visible_width(node))
        let up = Double(synctex_node_box_visible_height(node)), down = Double(synctex_node_box_visible_depth(node))
        if page > 0 { boxes.append(Box(page: page, rect: CGRect(x: h, y: v - up, width: w, height: up + down))) }
    }
    return boxes
}

/// TeX's report for a line during which a page was finished names that page's furniture too (its text block, a page or
/// a column tall; its empty head; its foot; a figure) and none of the line's own text there. Boxes are marked one by
/// one: one rectangle round a paragraph across the column break would cover the page's width. After Skim's and Sioyek's
/// code.
public func pickBoxes(_ boxes: [Box], pageSize: (Int) -> CGSize?) -> (page: Int, rects: [CGRect])? {
    func furniture(_ b: Box) -> Bool { b.rect.height < 1 || b.rect.height > (pageSize(b.page)?.height ?? 792) / 4 }
    let finished = Set(boxes.filter(furniture).map(\.page))
    // a page's text block, where TeX names it: what lies wholly above or below it is the page's head or foot, not text
    var block: [Int: CGRect] = [:]
    for b in boxes where b.rect.height > (pageSize(b.page)?.height ?? 792) / 4 { block[b.page] = block[b.page, default: .null].union(b.rect) }
    func outside(_ b: Box) -> Bool { guard let t = block[b.page] else { return false }; return b.rect.minY >= t.maxY || b.rect.maxY <= t.minY }
    let lines = boxes.filter { !furniture($0) && !outside($0) }
    let clean = lines.filter { !finished.contains($0.page) }
    let use = clean.isEmpty ? lines : clean
    guard let page = use.map(\.page).min() else {
        return boxes.first.map { ($0.page, [CGRect(x: $0.rect.minX, y: $0.rect.minY, width: $0.rect.width, height: 0)]) }
    }
    let half = (pageSize(page)?.width ?? 612) / 2
    var rects: [CGRect] = []
    for b in use where b.page == page && !rects.contains(b.rect) { rects.append(b.rect) }
    rects.sort { ($0.minX >= half ? 1 : 0, $0.minY) < ($1.minX >= half ? 1 : 0, $1.minY) }
    return (page, rects)
}

/// x and y in the page's points from its top left.
public func backwardSearch(pdf: String, page: Int, x: Double, y: Double) -> (file: String, line: Int)? {
    guard let scanner = synctex_scanner_new_with_output_file(pdf, nil, 1) else { return nil }
    defer { synctex_scanner_free(scanner) }
    guard synctex_edit_query(scanner, Int32(page), Float(x), Float(y)) > 0, let node = synctex_scanner_next_result(scanner),
          let cname = synctex_scanner_get_name(scanner, synctex_node_tag(node)) else { return nil }
    let line = Int(synctex_node_line(node))
    // TeX records an absolute path, or one relative to the PDF's folder
    let name = String(cString: cname)
    let file = name.hasPrefix("/") ? (name as NSString).standardizingPath
        : URL(fileURLWithPath: pdf).deletingLastPathComponent().appendingPathComponent(name).standardizedFileURL.path
    return line > 0 ? (file, line) : nil
}
