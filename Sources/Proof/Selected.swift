// what the tools drew, picked by a click before it is edited, as Preview, PDF Expert and Skim do. Its bar holds only
// what may change after it is made: a shape's kind and width never change. A mark with a note, of any kind, shows its
// popover alone, never its bar as well; a sticky note always.
import AppKit
import PDFKit
import SwiftUI
import ProofCore

enum Grip: Equatable {
    case body
    case handle(left: Bool, right: Bool, bottom: Bool, top: Bool)   // the edges it moves, in the page's space (y up)
    case start, end
}

/// what an undo puts back
struct Geometry {
    var bounds: CGRect, start: CGPoint, end: CGPoint, paths: [NSBezierPath], font: NSFont?, width: CGFloat?
    init(_ a: PDFAnnotation) {
        bounds = a.bounds; start = a.startPoint; end = a.endPoint; font = a.font; width = a.border?.lineWidth
        paths = (a.paths ?? []).map { $0.copy() as! NSBezierPath }
    }
    func apply(to a: PDFAnnotation) {
        a.bounds = bounds
        if a.type == "Line" { a.startPoint = start; a.endPoint = end }
        if a.type == "Ink" {
            (a.paths ?? []).forEach { a.remove($0) }
            paths.forEach { a.add($0.copy() as! NSBezierPath) }
            if let width { let b = PDFBorder(); b.lineWidth = width; a.border = b }
        }
        if a.type == "FreeText", let font { a.font = font }
    }
}

extension Reader {
   // ---------- picking ----------

    func pick(_ a: PDFAnnotation, on page: PDFPage, bar: Bool = true) {
        pickedMark = (a, page)
        if sidebarOpen(), contents.mode == .marks { contents.marks.choose(a) }
        if noteHover.mark?.0 === a { noteHover.show(nil) }   // its bar or its popover out instead
        pdf.clearSelection(); updateBar()
        signs.redraw()
        if bar { showPickBar() } else { pickBar.show(false) }
    }
    /// picked with no bar: a sticky note's popover is all it has; another's is its bar with the note
    func openPicked(_ a: PDFAnnotation, on page: PDFPage) {
        pick(a, on: page, bar: false)
        openNote(a, on: page)
    }
    /// chosen in the marks list: the keys left in the list, as Notes shows the note an arrow chose; the whole going
    /// through the list one back jump (browseList), so Ctrl-o returns to where it began
    func browse(to a: PDFAnnotation, on page: PDFPage) {
        closeNote(); endTyping()
        let at = Marks.lines(a).first ?? Drawn.shown(a)
        browseList { [weak self] in self?.pdf.reveal(at, on: page) }
        pick(a, on: page, bar: a.type != "Text")
    }
    /// Return or a double-click on a row: the keys to the page, the mark shown as a click on it shows it
    func enter(_ a: PDFAnnotation, on page: PDFPage) {
        if pickedMark?.0 !== a { browse(to: a, on: page) }
        backToPage()
        present(a, on: page)
    }
    /// in the list the next row then chosen, as the Finder's list goes on
    func deleteChosen() {
        let list = contents.marks, row = list.selectedRow, inList = view.window?.firstResponder === list
        deletePicked()
        if inList, row >= 0 { list.chooseRow(near: row) }
    }
    /// ⌘⌫, as the Capsule apps' Move to Trash; while words are typed, the keys are theirs, as Papers' are
    func deleteMarkCommand() {
        if let editor = view.window?.firstResponder as? NSTextView, editor.isEditable { editor.deleteToBeginningOfLine(nil); return }
        deleteChosen()
    }
    func openMark(_ a: PDFAnnotation, on page: PDFPage) {
        if a.type == "FreeText" { typeText(a, on: page) } else { openPicked(a, on: page) }
    }
    func present(_ a: PDFAnnotation, on page: PDFPage) {
        if a.type == "Text" || (a.type != "FreeText" && Marks.hasNote(a)) { openPicked(a, on: page) } else { pick(a, on: page) }
    }
    var noteMark: (PDFAnnotation, PDFPage)? { (notePopover?.contentViewController as? MarkNoteEditor).map { ($0.mark, $0.page) } }
    /// then the popover is not closed by it: a note dragged with its popover shown, the popover away meanwhile
    func pressOnOpenNote(_ e: NSEvent?) -> Bool {
        guard let e, e.type == .leftMouseDown, e.window === pdf.window, notePopover?.isShown == true, let (a, page) = noteMark else { return false }
        let p = pdf.convert(e.locationInWindow, from: nil)
        guard pdf.page(for: p, nearest: false) === page else { return false }
        let at = pdf.convert(p, to: page)
        if Drawn.isDrawn(a) { if case .mark(let m, _) = target(at: p) { return m === a }; return false }
        return Marks.lines(a).contains { $0.insetBy(dx: -1, dy: -1).contains(at) }
    }
    /// as a transient popover's watch but letting the press through: a press outside it closes it, one on its mark leaves it
    func watchNote(_ pop: NSPopover) {
        if let (_, m) = noteWatch { NSEvent.removeMonitor(m) }
        let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak pop] e in
            guard let self, let pop, pop.isShown, self.notePopover === pop else { return e }
            let inside = e.window != nil && e.window === pop.contentViewController?.view.window
            if !inside, !self.pressOnOpenNote(e) { self.closeNote() }
            return e
        }
        noteWatch = (pop, m as Any)
    }
    func unpick() {
        guard pickedMark != nil else { return }
        pickedMark = nil
        pickBar.show(false)
        signs.redraw()
    }

    /// The one answer the press, the cursor and the note bubble read (docs/PROOF-POINTER.md). With the pen only the
    /// selected mark, since the pen writes across the rest.
    enum Target { case handle(PDFAnnotation, PDFPage, Grip), mark(PDFAnnotation, PDFPage), page }
    func target(at p: NSPoint) -> Target {
        guard canMark, let page = pdf.page(for: p, nearest: false) else { return .page }
        let at = pdf.convert(p, to: page), k = pdf.scaleFactor
        if let (a, pg) = pickedMark, pg === page, Drawn.isDrawn(a), let g = grip(at: at, of: a) {
            if g != .body { return .handle(a, page, g) }
            return .mark(a, page)
        }
        guard pdf.tool != .draw, let a = page.annotations.reversed().first(where: { Drawn.taken($0, at, scale: k) }) else { return .page }
        return .mark(a, page)
    }
    /// nil on the page: the tool's or PDFKit's
    func markCursor(at p: NSPoint) -> NSCursor? {
        switch target(at: p) {
        case .handle(_, _, let g): return Self.cursor(for: g)
        case .mark: return .openHand
        case .page: return nil
        }
    }
    /// the page's top is the screen's
    static func cursor(for g: Grip) -> NSCursor {
        switch g {
        case .body: return .openHand
        case .start, .end: return .crosshair
        case .handle(let l, let r, let b, let t):
            let at: NSCursor.FrameResizePosition = t ? (l ? .topLeft : r ? .topRight : .top) : b ? (l ? .bottomLeft : r ? .bottomRight : .bottom) : l ? .left : .right
            return .frameResize(position: at, directions: .all)
        }
    }

    /// before the tools; a press on the page puts down what is picked, typed or open, then goes on to the page with no
    /// tool and does nothing more with one. True when taken.
    func pickDown(_ e: NSEvent) -> Bool {
        let p = pdf.convert(e.locationInWindow, from: nil), tool = pdf.tool
        browsingList = false   // the page used: the next going through a list begins its own back jump
        pickLater?.cancel(); pickLater = nil   // a stroke's pick waiting: the pen goes on writing
        // what this press ends: a selection, a text typed, a popover open (or closed by this very press, Marks.swift)
        let busy = pickedMark != nil || typing != nil || notePopover?.isShown == true || noteClosedBy == e.timestamp
        func away() -> Bool { endTyping(); closeNote(); unpick(); return tool != nil && busy }
        if pressOnOpenNote(e), let (a, _) = noteMark, !Drawn.isDrawn(a) { return true }   // a highlight's popover stays open
        // on the picked highlight or underline: left picked with its bar; with no tool the press still the page's, so
        // text may be selected from it (Marks.swift, clicked)
        if let page = pdf.page(for: p, nearest: false), let (a, pg) = pickedMark, pg === page, Marks.isMark(a),
           Marks.lines(a).contains(where: { $0.insetBy(dx: -1, dy: -1).contains(pdf.convert(p, to: page)) }) { return tool != nil }
        switch target(at: p) {
        case .handle(let a, let page, let g):
            follow(e, a, on: page, g)
        case .mark(let a, let page):
            // a shape or a drawing a double-click only picks: most are not meant to have a note
            if e.clickCount >= 2, a.type == "FreeText" || a.type == "Text" { openMark(a, on: page); return true }
            // the one picked already is left as it is, its bar too (picked again, its bar would blink)
            let again = pickedMark?.0 === a
            if !again { pick(a, on: page, bar: false) }
            follow(e, a, on: page, .body, opens: again)   // a text: picked by a click, typed by the next
        case .page:
            return away()
        }
        return true
    }

    /// any other key is the page's
    func pickKey(_ e: NSEvent) -> Bool {
        guard let (a, page) = pickedMark else { return false }
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard let k = e.charactersIgnoringModifiers?.unicodeScalars.first, mods.isEmpty || mods == .command && (k == "\u{7f}" || k == "\u{8}") else { return false }
        let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(k.value) {
        case NSLeftArrowFunctionKey: nudge(a, on: page, dx: -step, dy: 0)
        case NSRightArrowFunctionKey: nudge(a, on: page, dx: step, dy: 0)
        case NSUpArrowFunctionKey: nudge(a, on: page, dx: 0, dy: step)
        case NSDownArrowFunctionKey: nudge(a, on: page, dx: 0, dy: -step)
        case 0x7f, 0x08, NSDeleteFunctionKey: deletePicked()
        case 0x0d, 0x03: openMark(a, on: page)
        case 0x1b: unpick()
        default: return false
        }
        return true
    }

   // ---------- moving and resizing ----------

    /// in the page's points
    func handles(of a: PDFAnnotation) -> [(CGPoint, Grip)] {
        let r = Drawn.shown(a), b = a.bounds   // a box's handles on what is drawn; a line's ends from its box
        func h(_ l: Bool, _ ri: Bool, _ b: Bool, _ t: Bool) -> Grip { .handle(left: l, right: ri, bottom: b, top: t) }
        let corners: [(CGPoint, Grip)] = [(CGPoint(x: r.minX, y: r.minY), h(true, false, true, false)), (CGPoint(x: r.maxX, y: r.minY), h(false, true, true, false)),
                                          (CGPoint(x: r.minX, y: r.maxY), h(true, false, false, true)), (CGPoint(x: r.maxX, y: r.maxY), h(false, true, false, true))]
        let sides: [(CGPoint, Grip)] = [(CGPoint(x: r.midX, y: r.minY), h(false, false, true, false)), (CGPoint(x: r.midX, y: r.maxY), h(false, false, false, true)),
                                        (CGPoint(x: r.minX, y: r.midY), h(true, false, false, false)), (CGPoint(x: r.maxX, y: r.midY), h(false, true, false, false))]
        switch a.type {
        case "Square", "Circle": return corners + sides
        case "Ink": return corners
        case "FreeText": return Array(sides.suffix(2))
        case "Line": return [(CGPoint(x: b.minX + a.startPoint.x, y: b.minY + a.startPoint.y), .start), (CGPoint(x: b.minX + a.endPoint.x, y: b.minY + a.endPoint.y), .end)]
        default: return []
        }
    }
    fileprivate func grip(at p: CGPoint, of a: PDFAnnotation) -> Grip? {
        let reach = 6 / max(pdf.scaleFactor, 0.01)
        if let near = handles(of: a).min(by: { hypot($0.0.x - p.x, $0.0.y - p.y) < hypot($1.0.x - p.x, $1.0.y - p.y) }),
           hypot(near.0.x - p.x, near.0.y - p.y) <= reach { return near.1 }
        return Drawn.taken(a, p, scale: pdf.scaleFactor) ? .body : nil
    }

    /// as Preview moves a shape: its bar away meanwhile, back where it lands
    fileprivate func follow(_ e: NSEvent, _ a: PDFAnnotation, on page: PDFPage, _ g: Grip, opens: Bool = false) {
        let was = Geometry(a), start = pdf.convert(pdf.convert(e.locationInWindow, from: nil), to: page)
        let keep = notePopover?.isShown == true && noteMark?.0 === a   // its popover open: away while it moves, back after
        var moved = false
        while let ev = pdf.window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if ev.type == .leftMouseUp { break }
            let q = pdf.convert(pdf.convert(ev.locationInWindow, from: nil), to: page)
            let dx = q.x - start.x, dy = q.y - start.y
            guard moved || hypot(dx, dy) * pdf.scaleFactor > 3 else { continue }   // a click's tremor is no move
            if !moved { moved = true; pickBar.show(false); if keep { noteMoving = a; closeNote() }; if g == .body { NSCursor.closedHand.set() } }
            was.apply(to: a)
            reshape(a, g, dx: dx, dy: dy, from: was, keep: ev.modifierFlags.contains(.shift))
            pdf.annotationsChanged(on: page); signs.redraw(); placeTyping()
        }
        if moved { changed(a, on: page, from: was, name: g == .body ? String(localized: "Move", comment: "Undo action name: a mark moved on the page") : String(localized: "Resize", comment: "Undo action name: a mark's size changed")) }
        if keep { if moved { openPicked(a, on: page) }; noteMoving = nil; return }   // back where it lands; a click leaves it as it was
        if !moved, opens, g == .body, a.type == "FreeText" { typeText(a, on: page, at: e.locationInWindow); return }
        if typing?.mark === a { showPickBar() } else { present(a, on: page) }
    }
    /// from where the drag began
    func reshape(_ a: PDFAnnotation, _ g: Grip, dx: CGFloat, dy: CGFloat, from was: Geometry, keep: Bool) {
        let r = was.bounds
        switch g {
        case .body:
            a.bounds = r.offsetBy(dx: dx, dy: dy)
        case .start, .end:
            let s = CGPoint(x: r.minX + was.start.x, y: r.minY + was.start.y), e = CGPoint(x: r.minX + was.end.x, y: r.minY + was.end.y)
            let ns = g == .start ? CGPoint(x: s.x + dx, y: s.y + dy) : s, ne = g == .end ? CGPoint(x: e.x + dx, y: e.y + dy) : e
            let pad = (a.border?.lineWidth ?? Drawn.line) * 3 + 4
            let box = CGRect(x: min(ns.x, ne.x), y: min(ns.y, ne.y), width: abs(ne.x - ns.x), height: abs(ne.y - ns.y)).insetBy(dx: -pad, dy: -pad)
            a.bounds = box
            a.startPoint = CGPoint(x: ns.x - box.minX, y: ns.y - box.minY); a.endPoint = CGPoint(x: ne.x - box.minX, y: ne.y - box.minY)
        case .handle(let left, let right, let bottom, let top):
            if let kind = SymbolKind.of(a) {
                // a symbol kept square from the corner opposite, the larger move deciding, and drawn afresh at its size
                let grow = max(right ? dx : left ? -dx : -.infinity, top ? dy : bottom ? -dy : -.infinity)
                let side = min(96, max(10, r.width + grow))
                a.bounds = CGRect(x: left ? r.maxX - side : r.minX, y: bottom ? r.maxY - side : r.minY, width: side, height: side)
                Drawn.draw(kind, in: a)
                return
            }
            // the handles are on what is drawn (Drawn.shown): a drawing's strokes, not its box with room round them
            let ink = a.type == "Ink", e = ink ? Drawn.inked(was.paths, at: r.origin, width: was.width ?? Drawn.line) ?? r : r
            var x0 = e.minX, x1 = e.maxX, y0 = e.minY, y1 = e.maxY
            var ddx = dx, ddy = dy
            if keep, (left || right), (bottom || top), e.width > 0, e.height > 0 {
                // a corner with Shift: the larger of the two moves decides, the other follows the box's proportions
                let sx = (right ? dx : -dx) / e.width, sy = (top ? dy : -dy) / e.height, k = max(sx, sy)
                ddx = (right ? 1 : -1) * k * e.width; ddy = (top ? 1 : -1) * k * e.height
            }
            if left { x0 = min(x0 + ddx, x1 - 4) }; if right { x1 = max(x1 + ddx, x0 + 4) }
            if bottom { y0 = min(y0 + ddy, y1 - 4) }; if top { y1 = max(y1 + ddy, y0 + 4) }
            let nb = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            guard ink else { a.bounds = nb; if a.type == "FreeText" { Drawn.fit(a, width: nb.width, keepLeft: !left) }; return }
            // the strokes scaled from where they were drawn to where they are now, the box keeping its room round them
            let box = CGRect(x: nb.minX - (e.minX - r.minX), y: nb.minY - (e.minY - r.minY), width: nb.width + r.width - e.width, height: nb.height + r.height - e.height)
            var t = AffineTransform(translationByX: -(e.minX - r.minX), byY: -(e.minY - r.minY))
            t.append(AffineTransform(scaleByX: nb.width / max(e.width, 1), byY: nb.height / max(e.height, 1)))
            t.append(AffineTransform(translationByX: nb.minX - box.minX, byY: nb.minY - box.minY))
            (a.paths ?? []).forEach { a.remove($0) }
            for p in was.paths { let c = p.copy() as! NSBezierPath; c.transform(using: t); a.add(c) }
            a.bounds = box
        }
    }
    private func nudge(_ a: PDFAnnotation, on page: PDFPage, dx: CGFloat, dy: CGFloat) {
        guard Drawn.isDrawn(a) else { return }   // a highlight or an underline belongs to its text
        let was = Geometry(a)
        a.bounds = a.bounds.offsetBy(dx: dx, dy: dy)
        changed(a, on: page, from: was, name: String(localized: "Move", comment: "Undo action name: a mark moved on the page"))
    }
    func changed(_ a: PDFAnnotation, on page: PDFPage, from was: Geometry, name: String) {
        let now = Geometry(a)
        a.modificationDate = Date()
        undoable(name) { r in was.apply(to: a); r.changed(a, on: page, from: now, name: name) }
        pdf.annotationsChanged(on: page)
        signs.redraw()
        positionPickBar()
        marksChanged()
    }

   // ---------- the bar ----------

    func showPickBar() {
        guard let (a, _) = pickedMark else { pickBar.show(false); return }
        let m = pickBar.model
        m.tones = a.type == "Ink" || a.type == "FreeText" ? Tone.pens : Tone.allCases
        m.pale = Marks.filled(a)
        m.text = a.type == "FreeText"
        m.tone = Marks.tone(a)
        m.onTone = { [weak self] t in self?.retone(t) }
        m.onNote = { [weak self] in if let (a, p) = self?.pickedMark { self?.openPicked(a, on: p) } }   // the bar gives way to it
        m.onSize = { [weak self] d in self?.resize(text: d) }
        m.face = TextFace.of(a.font)
        m.onFace = { [weak self] f in self?.reface(f) }
        m.onDelete = { [weak self] in self?.deletePicked() }
        pickBar.fit()
        positionPickBar(coming: true)
        pickBar.show(true)
    }
    /// Coming, by the one rule of a bar over a mark (wordsBar). After that it keeps its place from the box's top left,
    /// so a change made from it or typing never moves its buttons from under the pointer; placed again only where the
    /// box would cover it or it would leave the window.
    func positionPickBar(coming: Bool = false) {
        placeTyping()
        guard coming || pickBar.isShown, let (a, page) = pickedMark else { return }
        let r = view.convert(pdf.convert(Drawn.shown(a), from: page), from: pdf).insetBy(dx: -4, dy: -4)
        let s = pickBar.frame.size, room = NSRect(x: 8, y: 0, width: view.bounds.width - 16, height: view.bounds.height - barInset - 4)
        if !coming, let k = pickBarAnchor {
            let kept = NSRect(origin: NSPoint(x: r.minX + k.x, y: r.maxY + k.y), size: s)
            if !kept.intersects(r), room.contains(kept) { pickBar.setFrameOrigin(kept.origin); return }
        }
        let o: NSPoint
        if Marks.isMark(a), let first = Marks.lines(a).first, let last = Marks.lines(a).last {
            // a highlight or an underline by its words, as a selection's bar (wordsBar): at the end nearer the click
            let f = view.convert(pdf.convert(first, from: page), from: pdf), l = view.convert(pdf.convert(last, from: page), from: pdf)
            o = wordsBar(s, first: f, last: l, atEnd: nearerEnd(first: f, last: l))
        } else {
            // what is drawn by the same rule as words, its top and bottom edges its first and last lines, the bar
            // centred across: a box's start and end corners would put it far from a click near its other corner
            let top = CGRect(x: r.minX, y: r.maxY, width: r.width, height: 0), bottom = CGRect(x: r.minX, y: r.minY, width: r.width, height: 0)
            let p = pdf.pointer.map { view.convert($0, from: pdf) }
            o = wordsBar(s, first: top, last: bottom, atEnd: p.map { $0.y < r.midY } ?? true, across: p?.x)
        }
        pickBar.setFrameOrigin(o)
        pickBarAnchor = CGPoint(x: o.x - r.minX, y: o.y - r.maxY)
    }
    private func retone(_ t: Tone) {
        guard let (a, page) = pickedMark else { return }
        let text = a.type == "FreeText"
        let was = (text ? a.fontColor : a.color, a.interiorColor)
        func set(_ c: NSColor?, _ inside: NSColor?) { if text { a.fontColor = c } else if let c { a.color = c }; if a.interiorColor != nil || inside != nil { a.interiorColor = inside } }
        set(Marks.filled(a) ? t.color : t.pen, a.interiorColor == nil ? nil : t.color.withAlphaComponent(Drawn.tint))
        a.modificationDate = Date()
        let name = String(localized: "Change Colour", comment: "Undo action name")
        undoable(name) { r in set(was.0, was.1); r.pdf.annotationsChanged(on: page); r.marksChanged(); r.pickBar.model.tone = Marks.tone(a) }
        pdf.annotationsChanged(on: page)
        pickBar.model.tone = t
        placeTyping()
        marksChanged()
    }
    private func resize(text d: CGFloat) {
        guard let (a, page) = pickedMark, a.type == "FreeText" else { return }
        let was = Geometry(a), size = a.font?.pointSize ?? Drawn.font.pointSize
        let next = min(36, max(8, size + d))
        guard next != size else { NSSound.beep(); return }
        a.font = (a.font ?? Drawn.font).withSize(next)
        Drawn.fit(a)
        changed(a, on: page, from: was, name: d < 0 ? String(localized: "Smaller Text", comment: "Undo action name") : String(localized: "Larger Text", comment: "Undo action name"))
    }
    private func reface(_ f: TextFace) {
        guard let (a, page) = pickedMark, a.type == "FreeText", TextFace.of(a.font) != f else { return }
        let was = Geometry(a)
        a.font = f.font(a.font?.pointSize ?? Drawn.font.pointSize)
        Drawn.fit(a)
        pickBar.model.face = f
        var next = Tool.text.style; next.face = f; Tool.text.style = next   // the next text in it too
        changed(a, on: page, from: was, name: String(localized: "Change Font", comment: "Undo action name: a text's face changed"))
    }
    func deletePicked() {
        guard let (a, page) = pickedMark else { return }
        remove([(a, page)], name: Drawn.deleteName(a))   // put down, its editor too, as the document changes (marksChanged)
    }
}

// ---------- a text typed on the page ----------

/// A text typed where it is written, as Preview and PDF Expert do and as Skim lays an editor over the page, the
/// annotation hidden under it until the typing ends. As Keynote edits a text box: inside, the words alone; the box
/// moved by a band round it.
final class TypedText: NSObject, NSTextViewDelegate {
    let mark: PDFAnnotation, page: PDFPage
    weak var reader: Reader?
    /// TextKit 1, whose lines the page's rule sets (TextLines)
    let view = TypedTextView(usingTextLayoutManager: false)
    let frame = TypedTextFrame()
    init(_ a: PDFAnnotation, on page: PDFPage, reader: Reader) {
        mark = a; self.page = page; self.reader = reader
        super.init()
        frame.owner = self
        frame.addSubview(view)
        view.drawsBackground = false
        view.isRichText = false; view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.textContainer?.lineFragmentPadding = 0
        view.layoutManager?.delegate = TextLines.shared
        view.isVerticallyResizable = false; view.isHorizontallyResizable = false
        view.string = a.contents ?? ""
        view.delegate = self
    }

    /// the insets Drawn.fit leaves
    func place() {
        guard let reader else { return }
        let k = reader.pdf.scaleFactor
        let box = reader.view.convert(reader.pdf.convert(mark.bounds, from: page), from: reader.pdf), b = TypedTextFrame.band
        frame.frame = box.insetBy(dx: -b, dy: -b)
        view.frame = NSRect(x: b, y: b, width: box.width, height: box.height)
        frame.window?.invalidateCursorRects(for: frame)
        dress(k)
        view.textColor = mark.fontColor ?? .labelColor
        view.insertionPointColor = mark.fontColor ?? .labelColor
        view.textContainerInset = NSSize(width: 4 * k, height: 3 * k)
        view.textContainer?.containerSize = NSSize(width: max(1, view.frame.width - 8 * k), height: .greatestFiniteMagnitude)
    }
    /// Never set while a word is being composed, since a font set under an input method's marked text ends it. Every
    /// letter is given the face's font again: the text system names a fallback in the text itself, and a letter typed
    /// after it takes that font. Klee's letters thickened, as the page draws them.
    private var dressed = ""
    private func dress(_ k: CGFloat) {
        guard !view.hasMarkedText() else { return }
        let f = TextFace.drawn(mark, scale: k), cascade = (f.fontDescriptor.object(forKey: .cascadeList) as? [NSFontDescriptor])?.first?.postscriptName ?? ""
        let key = "\(f.fontName) \(f.pointSize) \(cascade)"
        if key != dressed { view.font = f; dressed = key }
        view.typingAttributes[.font] = f; view.typingAttributes[.strokeWidth] = nil
        guard let ts = view.textStorage, ts.length > 0 else { return }
        let all = NSRange(location: 0, length: ts.length)
        ts.beginEditing()
        ts.addAttribute(.font, value: f, range: all)
        ts.fixAttributes(in: all)
        ts.removeAttribute(.strokeWidth, range: all)
        ts.enumerateAttribute(.font, in: all) { v, r, _ in
            if let g = v as? NSFont, TextFace.thickened(g) { ts.addAttributes([.strokeWidth: -TextFace.thickening * 100, .strokeColor: mark.fontColor ?? NSColor.labelColor], range: r) }
        }
        ts.endEditing()
    }
    func textDidChange(_ n: Notification) {
        guard let reader else { return }
        reader.setNote(mark, on: page, to: view.string)   // the words kept on the mark, its box fitted to them
        reader.positionPickBar()   // the editor and its bar kept on the box as it grows
        reader.signs.redraw()   // its outline and handles too
    }
    fileprivate func grip(_ w: NSPoint) -> Grip? {
        guard let reader else { return nil }
        return reader.grip(at: reader.pdf.convert(reader.pdf.convert(w, from: nil), to: page), of: mark)
    }
    /// the keys left in the text
    fileprivate func drag(_ e: NSEvent) {
        let g = grip(e.locationInWindow).flatMap { if case .handle = $0 { $0 } else { nil } } ?? .body
        reader?.follow(e, mark, on: page, g)
    }
    func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(NSResponder.cancelOperation(_:)) { reader?.endTyping(); return true }
        if s == #selector(NSResponder.insertNewline(_:)) || s == Selector(("noop:")), NSApp.currentEvent?.modifierFlags.contains(.command) == true { reader?.endTyping(); return true }
        return false
    }
    func textDidEndEditing(_ n: Notification) {
        DispatchQueue.main.async { [weak self] in if let self, self.reader?.typing === self { self.reader?.endTyping() } }
    }
}

extension Reader {
    /// `click`, a point of the window; none, the caret after the last word
    func typeText(_ a: PDFAnnotation, on page: PDFPage, at click: NSPoint? = nil) {
        endTyping()
        unpick(); closeNote()
        let t = TypedText(a, on: page, reader: self)
        a.shouldDisplay = false
        pdf.annotationsChanged(on: page)
        typing = t
        view.addSubview(t.frame)
        t.place()
        pick(a, on: page)   // its bar while it is typed
        if let c = t.view.textContainer { t.view.layoutManager?.ensureLayout(for: c) }   // laid out, to find the clicked letter
        let caret = click.map { t.view.characterIndexForInsertion(at: t.view.convert($0, from: nil)) } ?? (t.view.string as NSString).length
        t.view.setSelectedRange(NSRange(location: min(caret, (t.view.string as NSString).length), length: 0))
        view.window?.makeFirstResponder(t.view)
    }
    func endTyping() {
        guard let t = typing else { return }
        typing = nil
        let a = t.mark, page = t.page
        t.frame.removeFromSuperview()
        a.shouldDisplay = true
        pdf.annotationsChanged(on: page)
        // the keys back to the page: the editor gone, AppKit leaves them with the window itself
        let keys = view.window?.firstResponder
        if keys == nil || keys === t.view || keys === view.window { view.window?.makeFirstResponder(pdf) }
        if (a.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { unpick(); noteClosed(a, on: page) }
        else { pick(a, on: page) }
    }
    func placeTyping() { typing?.place() }
}

/// the caret as tall as the rule's line on an empty line too, where TextKit sizes it by the font's own line (half again
/// as tall for Hiragino or Klee)
final class TypedTextView: NSTextView {
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var r = rect
        if let f = font { r.size.height = TextLines.line(f).height }
        super.drawInsertionPoint(in: r, color: color, turnedOn: flag)
    }
}

/// the band round the words being typed, its outline and handles drawn under it on the page (SignsView.drawPick)
final class TypedTextFrame: NSView {
    weak var owner: TypedText?
    /// in the window's points: the outline 4 out, the rest for the hand
    static let band: CGFloat = 8
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(p) else { return nil }
        if let w = superview?.convert(p, to: nil), case .handle = owner?.grip(w) { return self }   // a handle over the words' edge
        return super.hitTest(p) ?? self
    }
    override func mouseDown(with e: NSEvent) { owner?.drag(e) }
    override func resetCursorRects() {
        let b = bounds, w = Self.band
        for r in [NSRect(x: b.minX, y: b.minY, width: b.width, height: w), NSRect(x: b.minX, y: b.maxY - w, width: b.width, height: w),
                  NSRect(x: b.minX, y: b.minY, width: w, height: b.height), NSRect(x: b.maxX - w, y: b.minY, width: w, height: b.height)] {
            addCursorRect(r, cursor: .openHand)
        }
        // the side handles, as far as a press reaches them (Reader.grip): the width's resize
        for (x, g) in [(b.minX + w, Grip.handle(left: true, right: false, bottom: false, top: false)), (b.maxX - w, Grip.handle(left: false, right: true, bottom: false, top: false))] {
            addCursorRect(NSRect(x: x - 6, y: b.midY - 6, width: 12, height: 12), cursor: Reader.cursor(for: g))
        }
    }
}

// ---------- the picked one on its page ----------

extension Reader: NSPopoverDelegate {
    func popoverDidClose(_ n: Notification) {
        guard let (p, m) = noteWatch, p === n.object as? NSPopover else { return }
        NSEvent.removeMonitor(m); noteWatch = nil
    }
}

extension SignsView {
    /// in the page's overlay, so it scrolls and zooms with the page; sized on the screen
    func drawPick() {
        guard let reader, let (a, pg) = reader.pickedMark, pg === page, Drawn.isDrawn(a) else { return }   // a highlight is its own sign
        let box = page.bounds(for: .cropBox), k = bounds.width / max(box.width, 1)
        let px = 1 / max(reader.pdf.scaleFactor, 0.01)
        func here(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - box.minX) * k, y: (p.y - box.minY) * k) }
        let accent = NSColor.controlAccentColor
        if a.type != "Line" {
            let shown = Drawn.shown(a)   // a sticky note's card, at its box's top left
            let o = here(shown.origin)
            let r = CGRect(x: o.x, y: o.y, width: shown.width * k, height: shown.height * k).insetBy(dx: -4 * px, dy: -4 * px)
            let line = NSBezierPath(rect: r); line.lineWidth = px
            accent.setStroke(); line.stroke()
        }
        for (p, g) in reader.handles(of: a) {
            let c = here(p), d = 9 * px
            var at = c
            // a box's handles on its selection line, 4 points out; an end of a line on the end itself
            if case .handle(let l, let ri, let b, let t) = g { at = CGPoint(x: c.x + (l ? -4 : ri ? 4 : 0) * px, y: c.y + (b ? -4 : t ? 4 : 0) * px) }
            let dot = NSBezierPath(ovalIn: CGRect(x: at.x - d / 2, y: at.y - d / 2, width: d, height: d))
            NSColor.white.setFill(); dot.fill()
            dot.lineWidth = 1.5 * px; accent.setStroke(); dot.stroke()
        }
    }
}

// ---------- its bar ----------

/// made as the selection's bar is (MarkBar)
final class PickBar: NSView {
    let model = PickBarModel()
    private lazy var host: NSHostingView<ModifiedContent<PickGlassView, TintedGlassRoot>> = {
        let h = NSHostingView(rootView: PickGlassView(model: model).modifier(TintedGlassRoot()))
        h.sizingOptions = []; h.safeAreaRegions = []
        return h
    }()
    var isShown: Bool { model.on }
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: MarkBar.metrics.height))
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
        model.onFaces = { [weak self] in self?.showFaces() }
    }
    /// each face named in itself
    private func showFaces() {
        let menu = NSMenu()
        for f in TextFace.allCases {
            let name = String(localized: f.title)
            let item = NSMenuItem(title: "", action: #selector(chooseFace(_:)), keyEquivalent: "")
            item.image = Self.picture(name, in: f); item.setAccessibilityLabel(name)
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // macOS 27 hides an item's image by default, and the name is the image
            item.target = self; item.representedObject = f.rawValue; item.state = model.face == f ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: model.facesAt, y: -4), in: self)
    }
    /// A picture, since a menu sizes and places a title by its font's own line and takes no line height or baseline
    /// shift from it (measured: the names 49.5 and 45 pixels apart at 2x, Handwritten 4.5 above its tick), so a name in
    /// its own face cannot be centred as text.
    static func picture(_ words: String, in face: TextFace) -> NSImage {
        let system = NSFont.menuFont(ofSize: 0), font = face.font(system.pointSize, TextLang.of(words))
        let h = ceil(NSLayoutManager().defaultLineHeight(for: system)), w = ceil(TextLines.size(words, font, width: 1000).width) + 2
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            PageText.draw(words, font, width: w + 10, at: CGPoint(x: 0, y: (h + TextLines.line(font).height) / 2), colour: NSColor.black.cgColor, in: c)
            return true
        }
        img.isTemplate = true
        return img
    }
    @objc private func chooseFace(_ item: NSMenuItem) {
        if let f = (item.representedObject as? String).flatMap(TextFace.init) { model.onFace(f) }
    }
    required init?(coder: NSCoder) { fatalError("the bar is made in code") }
    func fit() { setFrameSize(NSSize(width: model.width, height: MarkBar.metrics.height)) }
    func show(_ on: Bool) {
        guard on != model.on else { return }
        withTransaction(Transaction(animation: window == nil ? nil : MarkBar.motion(on))) { model.on = on }
    }
    override func hitTest(_ p: NSPoint) -> NSView? { model.on ? super.hitTest(p) : nil }
}

@MainActor final class PickBarModel: ObservableObject {
    @Published var on = false
    @Published var tones = Tone.allCases
    @Published var tone = Tone.yellow
    @Published var pale = false   // a sticky note: its tints
    @Published var text = false   // a text: its face, Smaller and Larger in Note's place
    @Published var face: TextFace? = .plain   // a text's face; another app's font, none
    var onTone: (Tone) -> Void = { _ in }
    var onNote: () -> Void = {}
    var onSize: (CGFloat) -> Void = { _ in }
    var onFace: (TextFace) -> Void = { _ in }
    var onFaces: () -> Void = {}   // the faces' menu asked for (PickBar)
    var onDelete: () -> Void = {}
    var width: CGFloat { let m = MarkBar.metrics; return m.ends * 2 + m.dotRoom * CGFloat(tones.count) + 6 + 1 + 4 + m.symbolRoom * (text ? 4 : 2) }
    /// from the bar's left
    var facesAt: CGFloat { let m = MarkBar.metrics; return m.ends + m.dotRoom * CGFloat(tones.count) + 6 + 1 + 4 }
}

struct PickGlassView: View {
    @ObservedObject var model: PickBarModel
    @Environment(\.cardGlass) private var glass
    var body: some View {
        GlassEffectContainer(spacing: 0) {
            ZStack {
                Color.clear
                if model.on {
                    PickRow(model: model)
                        .frame(width: model.width, height: MarkBar.metrics.height)
                        .glassEffect((glass ?? .regular).interactive(), in: Capsule())
                        .glassEffectTransition(.materialize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
    }
}

struct PickRow: View {
    @ObservedObject var model: PickBarModel
    @State private var over: Int?
    var body: some View {
        let m = MarkBar.metrics
        HStack(spacing: 0) {
            ForEach(Array(model.tones.enumerated()), id: \.offset) { i, t in
                part(i, help: t.title, width: m.dotRoom) { model.onTone(t) } label: { ToneDot(tone: t, chosen: model.tone == t, pen: !model.pale) }
            }
            Divider().frame(height: m.line).padding(.leading, 6).padding(.trailing, 4)
            if model.text {
                part(9, help: LocalizedStringResource("Font", comment: "A text's face, its button on the bar"), width: m.symbolRoom) { model.onFaces() } label: { (model.face ?? .plain).sample(m.symbol) }
                part(10, help: LocalizedStringResource("Smaller", comment: "A text's words a size smaller"), width: m.symbolRoom) { model.onSize(-2) } label: { symbol("textformat.size.smaller") }
                part(11, help: LocalizedStringResource("Larger", comment: "A text's words a size larger"), width: m.symbolRoom) { model.onSize(2) } label: { symbol("textformat.size.larger") }
            } else {
                part(10, help: LocalizedStringResource("Note", comment: "A mark's note"), width: m.symbolRoom) { model.onNote() } label: { symbol("text.bubble") }
            }
            part(12, help: LocalizedStringResource("Delete", comment: "Takes a mark away"), width: m.symbolRoom) { model.onDelete() } label: { symbol("trash") }
        }
        .padding(.horizontal, m.ends)
    }
    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: MarkBar.metrics.symbol, weight: MarkBar.metrics.weight)).foregroundStyle(.primary)
    }
    private func part<L: View>(_ n: Int, help: LocalizedStringResource, width: CGFloat, _ action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) { label().frame(width: width, height: MarkBar.metrics.height).contentShape(Rectangle()) }
            .buttonStyle(BarFill(over: over == n, chosen: false))
            .onHover { over = $0 ? n : (over == n ? nil : over) }
            .help(Text(help))
            .accessibilityLabel(Text(help))
    }
}
