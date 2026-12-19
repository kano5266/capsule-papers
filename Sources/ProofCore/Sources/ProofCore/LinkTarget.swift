// Where one of the PDF's own links goes: its page, and the top and left of its destination when it names them. PDFKit
// gives an /XYZ destination with a null left as a point whose x is kPDFDestinationUnspecifiedValue, and a /FitH, /FitBH
// or /FitR destination with neither, though each names a top (PDF 1.7, 12.3.2.2): those are read from the destination
// itself, through CoreGraphics.
import PDFKit

extension LinkFinder {
    /// nil for a link that goes to no page of this document.
    public static func destination(of a: PDFAnnotation) -> (page: PDFPage, top: CGFloat?, left: CGFloat?)? {
        guard let d = a.destination ?? (a.action as? PDFActionGoTo)?.destination, let page = d.page else { return nil }
        // kPDFDestinationUnspecifiedValue is FLT_MAX
        let x = d.point.x < 100_000 ? d.point.x : nil, y = d.point.y < 100_000 ? d.point.y : nil
        if y != nil { return (page, y, x) }
        let raw = Raw.top(of: a)
        return (page, raw?.top, raw?.left)
    }

    /// A destination's top and left as the PDF writes them.
    enum Raw {
        static func top(of a: PDFAnnotation) -> (top: CGFloat?, left: CGFloat?)? {
            guard let page = a.page, let doc = page.document, let cg = doc.documentRef,
                  let cgPage = cg.page(at: doc.index(for: page) + 1), let dict = cgPage.dictionary else { return nil }
            var annots: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict, "Annots", &annots), let annots else { return nil }
            for k in 0..<CGPDFArrayGetCount(annots) {
                var an: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annots, k, &an), let an, let r = rect(an), close(r, a.bounds) else { continue }
                var dest: CGPDFObjectRef?
                if !CGPDFDictionaryGetObject(an, "Dest", &dest) {
                    var action: CGPDFDictionaryRef?
                    guard CGPDFDictionaryGetDictionary(an, "A", &action), let action, CGPDFDictionaryGetObject(action, "D", &dest) else { return nil }
                }
                guard let dest, let array = resolve(dest, in: cg) else { return nil }
                return view(array)
            }
            return nil
        }

        private static func close(_ r: CGRect, _ b: CGRect) -> Bool {
            abs(r.minX - b.minX) < 0.5 && abs(r.minY - b.minY) < 0.5 && abs(r.maxX - b.maxX) < 0.5 && abs(r.maxY - b.maxY) < 0.5
        }
        private static func rect(_ d: CGPDFDictionaryRef) -> CGRect? {
            var a: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(d, "Rect", &a), let a, CGPDFArrayGetCount(a) == 4 else { return nil }
            var v = [CGPDFReal](repeating: 0, count: 4)
            for i in 0..<4 { guard CGPDFArrayGetNumber(a, i, &v[i]) else { return nil } }
            return CGRect(x: min(v[0], v[2]), y: min(v[1], v[3]), width: abs(v[2] - v[0]), height: abs(v[3] - v[1]))
        }

        /// A destination's array: given as one, or named by a name (the catalog's /Dests) or a string (its /Names
        /// /Dests tree), the named value an array or a dictionary holding it as /D.
        private static func resolve(_ o: CGPDFObjectRef, in cg: CGPDFDocument) -> CGPDFArrayRef? {
            var array: CGPDFArrayRef?
            if CGPDFObjectGetValue(o, .array, &array), let array { return array }
            guard let catalog = cg.catalog else { return nil }
            var found: CGPDFObjectRef?
            var name: UnsafePointer<CChar>?
            var string: CGPDFStringRef?
            if CGPDFObjectGetValue(o, .name, &name), let name {
                var dests: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(catalog, "Dests", &dests), let dests, CGPDFDictionaryGetObject(dests, name, &found) else { return nil }
            } else if CGPDFObjectGetValue(o, .string, &string), let string, let key = CGPDFStringCopyTextString(string) as String? {
                var names: CGPDFDictionaryRef?, tree: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names, CGPDFDictionaryGetDictionary(names, "Dests", &tree), let tree else { return nil }
                found = lookup(key, in: tree, depth: 0)
            }
            guard let found else { return nil }
            if CGPDFObjectGetValue(found, .array, &array), let array { return array }
            var holder: CGPDFDictionaryRef?
            if CGPDFObjectGetValue(found, .dictionary, &holder), let holder, CGPDFDictionaryGetArray(holder, "D", &array), let array { return array }
            return nil
        }

        /// A name tree's value: its /Kids narrowed by their /Limits, its /Names read in pairs.
        private static func lookup(_ key: String, in node: CGPDFDictionaryRef, depth: Int) -> CGPDFObjectRef? {
            guard depth < 32 else { return nil }
            var names: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(node, "Names", &names), let names {
                var i = 0
                while i + 1 < CGPDFArrayGetCount(names) {
                    var s: CGPDFStringRef?, v: CGPDFObjectRef?
                    if CGPDFArrayGetString(names, i, &s), let s, (CGPDFStringCopyTextString(s) as String?) == key, CGPDFArrayGetObject(names, i + 1, &v) { return v }
                    i += 2
                }
            }
            var kids: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(node, "Kids", &kids), let kids else { return nil }
            for k in 0..<CGPDFArrayGetCount(kids) {
                var kid: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(kids, k, &kid), let kid else { continue }
                var limits: CGPDFArrayRef?, lo: CGPDFStringRef?, hi: CGPDFStringRef?
                if CGPDFDictionaryGetArray(kid, "Limits", &limits), let limits, CGPDFArrayGetString(limits, 0, &lo), CGPDFArrayGetString(limits, 1, &hi),
                   let l = lo.flatMap({ CGPDFStringCopyTextString($0) as String? }), let h = hi.flatMap({ CGPDFStringCopyTextString($0) as String? }),
                   key.compare(l, options: .literal) == .orderedAscending || key.compare(h, options: .literal) == .orderedDescending { continue }
                if let v = lookup(key, in: kid, depth: depth + 1) { return v }
            }
            return nil
        }

        /// [page /XYZ left top zoom], [page /FitH top], [page /FitBH top], [page /FitR left bottom right top]; null for
        /// a value not given.
        private static func view(_ a: CGPDFArrayRef) -> (top: CGFloat?, left: CGFloat?)? {
            var kind: UnsafePointer<CChar>?
            guard CGPDFArrayGetName(a, 1, &kind), let kind else { return nil }
            func number(_ i: Int) -> CGFloat? { var v: CGPDFReal = 0; return CGPDFArrayGetNumber(a, i, &v) ? v : nil }
            switch String(cString: kind) {
            case "XYZ": return (number(3), number(2))
            case "FitH", "FitBH": return (number(2), nil)
            case "FitR":
                guard let l = number(2), let b = number(3), let r = number(4), let t = number(5) else { return nil }
                return (max(b, t), min(l, r))
            default: return nil
            }
        }
    }
}
