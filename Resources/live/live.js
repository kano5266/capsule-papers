/* a note written live: the note's source in the source pane's editor, dressed to look as the note reads. The text is
   still the document; nothing is drawn that is not the text's own. A look draws it in a stylesheet of its own (a
   theme's notes/live.css, plain's in notes.css; docs/THEMES.md, A note written live). The inline marks are
   LANGUAGE.marks, which the note read is drawn from too, so the two cannot read a note differently. The caret's line
   (lv-cur) is the whole source line, every row, since vim's j, k, dd and A act on all of it.
   Two rules the editor sets. Every line's room is padding, never a margin: CodeMirror's map of the lines' heights
   counts no margin, and a click below one would land a line too low. And a line stays a line (the pause's rule is drawn
   over its text): what replaces a whole line, the cursor cannot reach.

     const live = NOTES_LIVE(CM, { look, path });   look(): the theme drawing notes, "" for plain; path(): the note's address;
                                                    foldHead() (optional): the YAML head an object, folded
                                                    cites (optional): citations drawn (CiteWidget), by the host
     live.extension                                 given to the editor (makeSourcePane: host.live)
     live.attach(view, roomEl)                      the editor made: the note's sheet put on it, the look's room read
     live.restyle()                                 the look changed: read again, drawn again
     live.dispose() */
window.NOTES_LIVE = function (CM, opts) {
  const { EditorView, EditorState, EditorSelection, Decoration, WidgetType, StateField, StateEffect, Compartment } = CM;
  const BLOCKS = new Set(["figure", "table", "formula", "code", "card", "component", "palette", "specimen"]);
  let look = opts.look(), view = null, m = null, marksRead = new Map(), linksRead = "{}";

  /* ---------- the note read: its objects, and the lines each is written on ---------- */
  function read(doc, was) {   /* was: the reading before an edit */
    const D = NOTES_DOCUMENT.parse(doc.toString(), { path: opts.path(), last: was && was.D, words: false }), objs = [];   /* words: false, as this file dresses the words itself */
    const items = o => (o.items || []).flatMap(li => typeof li === "string" ? [] : [...(li.list ? items(li.list) : []), ...(li.blocks || []).flatMap(b => [b, ...items(b)])]);
    D.sections.forEach(s => (s.body || []).flatMap(o => [o, ...items(o)]).forEach(o => { if (BLOCKS.has(o.kind) && o.at) objs.push({ o, from: doc.line(Math.min(o.at[0] + 1, doc.lines)).from, to: doc.line(Math.min(o.at[1] + 1, doc.lines)).to }); }));
    const head = opts.foldHead && opts.foldHead() ? headEnd(doc) : 0;
    if (head) objs.unshift({ o: { kind: "meta" }, from: 0, to: doc.line(head).to });
    return { D, objs, links: JSON.stringify(D.links || {}) };
  }
  /* the YAML head's last line; 0 for a note with none */
  function headEnd(doc) {
    if (doc.lines > 1 && doc.line(1).text.trim() === "---")
      for (let k = 2; k <= doc.lines; k++) if (doc.line(k).text.trim() === "---") return k;
    return 0;
  }
  const parsed = StateField.define({ create: s => read(s.doc), update: (v, tr) => tr.docChanged ? read(tr.state.doc, v) : v });

  /* ---------- what is drawn in the text ---------- */
  class ObjWidget extends WidgetType {
    constructor(o, D, key) { super(); this.o = o; this.D = D; this.key = key; }
    eq(w) { return w.key === this.key; }
    toDOM(v) {
      const el = document.createElement("div"); el.className = "lv-obj";
      try { drawNotes.object(el, this.o, this.D, look); } catch (e) { el.textContent = `(${this.o.kind}: ${e.message})`; }
      el.querySelectorAll("img").forEach(i => i.addEventListener("load", () => v.requestMeasure()));   /* a picture takes its height once it has come */
      el.addEventListener("mousedown", e => { e.preventDefault(); v.dispatch({ selection: { anchor: v.posAtDOM(el) } }); v.focus(); });
      return el;
    }
    ignoreEvent() { return true; }
  }
  class MathWidget extends WidgetType {
    constructor(tex) { super(); this.tex = tex; }
    eq(w) { return w.tex === this.tex; }
    toDOM() { const s = document.createElement("span"); try { katex.render(this.tex, s, { throwOnError: false }); } catch (e) { s.textContent = this.tex; } return s; }
    ignoreEvent() { return false; }
  }
  class PictureWidget extends WidgetType {   /* a picture in a paragraph's words */
    constructor(src, alt) { super(); this.src = src; this.alt = alt; }
    eq(w) { return w.src === this.src && w.alt === this.alt; }
    toDOM(v) {
      const i = document.createElement("img"); i.className = "lv-pic"; i.src = this.src; i.alt = this.alt;
      i.addEventListener("load", () => v.requestMeasure());
      return i;
    }
    ignoreEvent() { return false; }
  }
  class CiteWidget extends WidgetType {   /* drawn by the host (opts.cites) */
    constructor(keys, locators) { super(); this.keys = keys; this.locators = locators; }
    eq(w) { return w.keys.join(";") === this.keys.join(";") && w.locators.join(";") === this.locators.join(";"); }
    toDOM() { const s = document.createElement("span"); s.className = "lv-a"; s.textContent = this.keys.map((k, i) => this.locators[i] ? k + ", " + this.locators[i] : k).join("; "); return s; }
    ignoreEvent() { return false; }
  }
  class GapWidget extends WidgetType {   /* the room the note gives between two things written with no blank line between them */
    constructor(h) { super(); this.h = h; }
    eq(w) { return w.h === this.h; }
    toDOM() { const d = document.createElement("div"); d.className = "lv-gap"; d.style.height = `${this.h}px`; return d; }
    get estimatedHeight() { return this.h; }
  }
  /* an empty item of the look's own list, as deep as the line's, so the look's rules draw its bullet, number or box where
     the note draws them; the lists around it are only its ancestors, their marks undrawn (notes.css) */
  class MarkWidget extends WidgetType {
    constructor(kind, depth, n, done) { super(); this.kind = kind; this.depth = depth; this.n = n; this.done = done; }
    eq(w) { return w.kind === this.kind && w.depth === this.depth && w.n === this.n && w.done === this.done; }
    toDOM(view) {
      const s = document.createElement("span"); s.className = "lv-marks"; s.setAttribute("aria-hidden", "true");
      const tag = this.kind === "number" ? "ol" : "ul", start = this.kind === "number" && this.n !== 1 ? ` start="${this.n}"` : "";
      const item = this.kind === "task" ? `<li class="task${this.done ? " done" : ""}"><span class="box" role="checkbox" aria-checked="${this.done}"><svg viewBox="0 0 16 16" aria-hidden="true"><path d="M3.5 8.5 L6.8 11.8 L12.5 4.8"/></svg></span></li>` : "<li></li>";
      s.innerHTML = '<ul class="list"><li class="lv-around">'.repeat(this.depth) + `<${tag} class="list"${start}>${item}</${tag}>` + "</li></ul>".repeat(this.depth);
      if (this.kind === "task") {
        s.removeAttribute("aria-hidden");
        s.addEventListener("mousedown", e => {
          e.preventDefault();
          const L = view.state.doc.lineAt(view.posAtDOM(s)), m = L.text.match(/^(\s*(?:[-*+]|\d+[.)])\s+\[)([ xX])\]/);
          if (m) view.dispatch({ changes: { from: L.from + m[1].length, to: L.from + m[1].length + 1, insert: m[2] === " " ? "x" : " " } });
        });
      }
      return s;
    }
    ignoreEvent() { return this.kind === "task"; }
  }
  const hide = Decoration.replace({}), markup = Decoration.mark({ class: "lv-mark" });
  const line = (cls, gap) => Decoration.line(gap == null ? { class: cls } : { class: cls, attributes: { style: `--lv-gap: ${Math.max(8, Math.round(gap))}px` } });
  const hrText = Decoration.mark({ class: "lv-hr-text" });
  const WORDS = { code: Decoration.mark({ class: "lv-code" }), bold: Decoration.mark({ tagName: "b" }), italic: Decoration.mark({ tagName: "em" }),
    strike: Decoration.mark({ tagName: "s" }), highlight: Decoration.mark({ class: "hl" }), link: Decoration.mark({ class: "lv-a" }) };
  const toned = {}, spanned = {};
  const wordsOf = n => {
    if (n.kind === "highlight" && n.attrs.tone) return toned[n.attrs.tone] || (toned[n.attrs.tone] = Decoration.mark({ class: "hl", attributes: { "data-tone": n.attrs.tone } }));
    if (n.kind !== "span") return WORDS[n.kind];
    const c = n.attrs.classes.join(" "), k = `${c}|${n.attrs.tone || ""}`;
    if (!c) return null;
    return spanned[k] || (spanned[k] = Decoration.mark(n.attrs.tone ? { class: c, attributes: { "data-tone": n.attrs.tone } } : { class: c }));
  };

  /* a --- is the reader's divider, read before any block. inParagraph: the line above is a paragraph's, which some blocks
     may not break into, and under which a line of = makes it a heading (setext) */
  const kindOf = (t, inParagraph = false) => {
    if (t.trim() === "---") return "hr";
    const b = LANGUAGE.begins(t, inParagraph);
    if (!b) return "p";
    if (b.name === "heading") { const n = b.match[1].length; return n <= 3 ? `h${n}` : "h4"; }
    return b.name === "rule" ? "hr" : b.name === "quote" ? "quote" : b.name === "list" ? "li" : b.name === "setext" ? "setext" : "p";
  };
  /* ---------- the note's context: what a line's look depends on beyond the line ----------
     A line's record (R[n], from 1) says nothing of where its line is, so that the records after an edit are the same
     records, and holds what the text and the look decide, never the selection.
     edit: { doc, the text before it; from, oldTo, newTo, its first line and its last in each }: the records are made
     again from the lines it reaches to the first whose record is what it was (window: the lines made again). */
  let kept = null;
  const NO_RUNS = Object.freeze([]);
  const skippable = (k, t) => k === "blank" || k === "obj" || /^\s{2,}\S/.test(t);
  const sameRuns = (a, b) => {
    if (a === b) return true;
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) { const x = a[i], y = b[i]; if (x !== y && (!x || !y || x.mark !== y.mark || x.ordered !== y.ordered || x.n !== y.n)) return false; }
    return true;
  };
  const sameInfo = (x, y) => x === y || !!x && !!y && x.cls === y.cls && x.mark === y.mark && x.lead === y.lead && x.depth === y.depth && x.gap === y.gap &&
    (x.widget ? !!y.widget && x.widget.join() === y.widget.join() : !y.widget);
  const sameRecord = (a, b) => a === b || !!a && !!b && a.kind === b.kind && a.gap === b.gap && a.join === b.join && a.gk === b.gk && a.solid === b.solid &&
    (a.piece ? !!b.piece && a.piece[0] === b.piece[0] && a.piece[1] === b.piece[1] : !b.piece) && sameRuns(a.runs, b.runs) && sameInfo(a.info, b.info);
  function context(state, edit) {
    const doc = state.doc, { D, objs, links } = state.field(parsed), g = (m && m.gap) || {}, L = doc.lines;
    if (kept && kept.doc === doc && kept.D === D && kept.m === m) return kept;
    let was = edit && kept && kept.doc === edit.doc && kept.m === m && links === linksRead ? kept : null;
    if (links !== linksRead) { marksRead = new Map(); linksRead = links; }   /* a text's marks are read with the note's link definitions */
    const objects = objs.map(b => ({ b, first: doc.lineAt(b.from).number, last: doc.lineAt(b.to).number }));
    const meta = objs.length && objs[0].o.kind === "meta" ? 0 : headEnd(doc);
    const firsts = objects.map(o => o.first), reach = []; objects.forEach((o, i) => reach.push(Math.max(i ? reach[i - 1] : 0, o.last)));
    const objectAt = n => { let lo = 0, hi = firsts.length - 1, i = -1; while (lo <= hi) { const mid = (lo + hi) >> 1; if (firsts[mid] <= n) { i = mid; lo = mid + 1; } else hi = mid - 1; } return i >= 0 && reach[i] >= n; };
    const defs = new Set(); for (const [a, b] of D.defined || []) for (let n = a + 1; n <= b + 1 && n <= L; n++) defs.add(n);
    const lazy = new Set((D.lazy || []).map(l => l + 1));
    const headObj = objs.length && objs[0].o.kind === "meta" ? objects[0] : null;
    const pre = n => n <= meta ? "meta" : objectAt(n) ? (headObj && n <= headObj.last ? "meta" : "obj") : defs.has(n) ? "def" : null;
    /* a lazy line (no > or indent, the paragraph above it going on) is the block's it goes on in */
    const kindAt = (n, above) => { const t = doc.line(n).text; return pre(n) || (!t.trim() ? "blank" : lazy.has(n) ? (above === "quote" ? "quote" : "p") : kindOf(t, above === "p")); };
    const starts = new Set();
    D.sections.forEach((s, i) => { if (s.title && D.lines[i]) starts.add(D.lines[i][0] + 1); (s.body || []).forEach(o => { if (o.at) starts.add(o.at[0] + 1); }); });
    let lo = 1, hi = L, dl = 0;
    if (was) {
      const span = D.reading && D.reading.memo && D.reading.memo.span;
      dl = edit.newTo - edit.oldTo;
      lo = Math.min(edit.from, span ? span[0] + 1 : 1); hi = Math.max(edit.newTo, span ? span[1] : L);
      if (lo <= Math.max(meta, was.meta, headObj ? headObj.last : 0, was.headLast) + 1) was = null, lo = 1, hi = L;
    }
    /* from the paragraph above the lines reached: a line of = may make it a heading */
    let kind, KA = 1, n;
    if (was) { KA = lo; while (KA > 1 && (was.kind[KA - 1] === "p" || was.kind[KA - 1] === "h1")) KA--; kind = was.kind.slice(0, KA); }
    else kind = [undefined];
    for (n = KA; n <= L; n++) {
      kind[n] = kindAt(n, kind[n - 1]);
      if (kind[n] === "setext") for (let j = n - 1; j >= 1 && kind[j] === "p"; j--) kind[j] = "h1";
      if (was && n > hi && kind[n] === was.kind[n - dl]) { for (let j = n - dl + 1; j < was.kind.length; j++) kind.push(was.kind[j]); break; }
    }
    const KB = Math.min(n, L);
    /* from the blank lines before: their room is read from the line after them */
    const near = (n, step) => { let j = n + step; while (j >= 1 && j <= L && kind[j] === "blank") j += step; return j >= 1 && j <= L ? kind[j] : null; };
    const record = n => {
      const t = doc.line(n).text, k = kind[n], before = R[n - 1], r = { kind: k, info: undefined, gap: undefined, piece: undefined, join: false, gk: undefined,
        runs: before ? before.runs : NO_RUNS, solid: skippable(k, t) ? (before ? before.solid : undefined) : k };
      if (starts.has(n) && n >= 2 && kind[n - 1] !== "blank" && kind[n - 1] !== "meta") { const h = Math.round(Math.max((g.below || {})[kind[n - 1]] || 0, (g.above || {})[k] || 0)); if (h > 0) r.gap = h; }
      if (k === "obj" || k === "meta" || k === "def") return r;
      if (k === "blank") {   /* the room between the two things around it, as the note's margins collapse into one */
        const first = n === 1 || kind[n - 1] !== "blank";
        r.info = { gap: first ? Math.max((g.below || {})[near(n, -1)] || 0, (g.above || {})[near(n, 1)] || 0) : 8 };
        return r;
      }
      let body = 0, it;
      if (/^h\d/.test(k)) { body = (t.match(/^[ \t]*#{1,6}(?:[ \t]+|$)/) || [""])[0].length; it = { cls: `lv-${k}`, mark: body }; }
      else if (k === "hr" || k === "setext") { r.info = {}; return r; }
      else if (k === "quote") { body = (t.match(/^(?:[ \t]*>[ \t]?)+/) || [""])[0].length; it = { cls: `lv-quote${kind[n - 1] === "quote" ? "" : " lv-first"}${kind[n + 1] === "quote" ? "" : " lv-last"}`, mark: body }; }
      else if (k === "li") {
        const li = t.match(/^(\s*)([-*+]|\d+[.)])(?:[ \t]+|$)(?:\[([ xX])\]\s+)?/), depth = Math.floor(li[1].replace(/\t/g, "  ").length / 2), task = li[3];
        const mark = /\d/.test(li[2]) ? li[2].slice(-1) : li[2], ordered = /\d/.test(li[2]);
        /* items of one mark are one list, as the language reads them: another mark begins a list of its own */
        const runs = r.runs.slice();
        if (kind[n - 1] !== "li") {
          if (n > 1 && skippable(kind[n - 1], doc.line(n - 1).text) && before && before.solid === "li" && !(runs[depth] && runs[depth].mark !== mark)) runs.length = Math.min(runs.length, depth + 1);
          else runs.length = 0;
        }
        runs.length = Math.min(runs.length, runs[depth] && runs[depth].mark !== mark ? depth : depth + 1);
        const run = runs[depth] = runs[depth] ? { mark: runs[depth].mark, ordered: runs[depth].ordered, n: runs[depth].n + 1 } : { mark, ordered, n: ordered ? parseInt(li[2], 10) : 1 };
        r.runs = runs;
        body = li[0].length;
        it = { cls: `lv-li${kind[n + 1] === "li" ? "" : " lv-last"}${task && task !== " " ? " lv-done" : ""}`, depth, mark: body, lead: li[1].length,
               widget: [task ? "task" : run.ordered ? "number" : "bullet", depth, run.n, !!task && task !== " "] };
      } else it = { cls: "lv-p" };
      r.info = it;
      /* spaces either side counted by hand: a pattern anchored at the end, /\s+$/, was the costliest thing in JavaScriptCore */
      let lead = body, tail = t.length;
      while (lead < tail && /\s/.test(t[lead])) lead++;
      while (tail > lead && /\s/.test(t[tail - 1])) tail--;
      r.piece = [lead, tail];
      const words = k === "quote" ? t.slice(body) : null, pk = before && before.piece ? before.gk : null;
      const joins = pk && (k === "p" && (pk === "p" || pk === "li" && (/^\s/.test(t) || lazy.has(n))) ||
        k === "quote" && pk === "quote" && prose(words) && prose(doc.line(n - 1).text.slice(before.info.mark)));
      r.join = !!joins; r.gk = joins ? pk : k;
      return r;
    };
    let R, IA = 1;
    if (was) { IA = Math.max(1, KA - 1); while (IA > 1 && kind[IA] === "blank") IA--; R = was.R.slice(0, IA); }
    else R = [undefined];
    const least = Math.max(KB, hi) + 1;
    for (n = IA; n <= L; n++) {
      R[n] = record(n);
      if (was && n >= least && sameRecord(R[n], was.R[n - dl])) { for (let j = n - dl + 1; j < was.R.length; j++) R.push(was.R[j]); break; }
    }
    return (kept = { doc, D, m, kind, R, objects, meta, headLast: headObj ? headObj.last : 0, window: was ? [Math.min(IA, KA), Math.min(n, L)] : null });
  }
  /* lines widened to every text read as one and every object they meet: a mark may cross a line; an object is drawn whole */
  function around(state, a, b) {
    const ctx = context(state), L = state.doc.lines;
    a = Math.max(1, a); b = Math.min(L, b);
    for (let grew = true; grew; ) {
      grew = false;
      while (a > 1 && ctx.R[a] && ctx.R[a].join) { a--; grew = true; }
      while (b < L && ctx.R[b + 1] && ctx.R[b + 1].join) { b++; grew = true; }
      for (const o of ctx.objects) if (o.first <= b && o.last >= a) { if (o.first < a) { a = o.first; grew = true; } if (o.last > b) { b = o.last; grew = true; } }
    }
    return [a, b];
  }

  /* ---------- a note's lines dressed, from its context and the selection ----------
     the decorations in the order the whole note's would have them */
  function dress(state, ctx, firstLine, lastLine, out, whole) {
    const doc = state.doc, sel = state.selection.ranges, { D } = state.field(parsed);
    const touches = (a, b) => sel.some(r => r.from <= b && r.to >= a);
    const inRange = n => n >= firstLine && n <= lastLine;
    for (const { b, first, last } of ctx.objects) {
      if (!inRange(first)) continue;
      if (touches(b.from, b.to)) for (let n = first; n <= last; n++) out.push(line("lv-src").range(doc.line(n).from));
      else out.push(Decoration.replace({ widget: new ObjWidget(b.o, D, `${look}\n${doc.sliceString(b.from, b.to)}`), block: true }).range(b.from, b.to));
    }
    for (let j = Math.max(1, firstLine); j <= Math.min(ctx.meta, lastLine); j++) out.push(line("lv-meta").range(doc.line(j).from));
    for (let n = firstLine; n <= lastLine; n++) { const r = ctx.R[n]; if (r && r.gap) out.push(Decoration.widget({ widget: new GapWidget(r.gap), block: true, side: -1 }).range(doc.line(n).from)); }
    const caretAt = doc.lineAt(state.selection.main.head).number, texts = [];   /* the texts on the lines dressed, by their first lines */
    for (let n = firstLine; n <= lastLine; n++) {
      const rec = ctx.R[n], it = rec && rec.info, k = ctx.kind[n];
      if (k === "def") { out.push(line("lv-meta").range(doc.line(n).from)); continue; }
      if (!it) continue;
      const L = doc.line(n), on = touches(L.from, L.to);
      if (k === "blank") {
        if (n === caretAt) continue;   /* the caret's: the line being written, blank until its first letter */
        out.push(line("lv-blank", it.gap).range(L.from));
        continue;
      }
      if (k === "hr") { if (!on) { out.push(line("lv-hr").range(L.from)); out.push(hrText.range(L.from, L.to)); } continue; }
      if (k === "setext") { out.push(line("lv-p").range(L.from)); out.push(markup.range(L.from, L.to)); continue; }
      if (k === "li") {
        out.push(Decoration.line({ class: it.cls, attributes: { style: `--lv-depth: ${it.depth}` } }).range(L.from));
        if (on) out.push(markup.range(L.from, L.from + it.mark));
        else {
          if (it.lead) out.push(hide.range(L.from, L.from + it.lead));
          out.push(Decoration.replace({ widget: new MarkWidget(...it.widget) }).range(L.from + it.lead, L.from + it.mark));
        }
      } else {
        out.push(line(it.cls).range(L.from));
        if (it.mark) out.push((on ? markup : hide).range(L.from, L.from + it.mark));
      }
      if (rec.piece) {
        let s = n;
        if (rec.join) { if (n > firstLine && ctx.R[n - 1].piece) s = texts[texts.length - 1]; else while (s > 1 && ctx.R[s].join) s--; }
        if (texts[texts.length - 1] !== s) texts.push(s);
      }
    }
    /* each text's marks, and its decorations where no selection is, kept from the dressing before, by the places of its
       lines from its first */
    if (!whole && marksRead.size > 2 * doc.lines + 512) marksRead = new Map();   /* dressed a part at a time, what is kept grows */
    const was = marksRead, now = whole ? new Map() : marksRead;
    if (whole) marksRead = now;
    for (const s of texts) {
      const pieces = [];
      for (let j = s; j <= doc.lines && (j === s || ctx.R[j] && ctx.R[j].join); j++) { const Lj = doc.line(j), p = ctx.R[j].piece; pieces.push([Lj.from + p[0], Lj.from + p[1]]); }
      const r = { pieces };
      const at = [], text = r.pieces.map(([a, b]) => { at.push(a); return doc.sliceString(a, b); }).join(" ");
      const known = was.get(text) || now.get(text) || { tree: null, dressed: new Map() };
      now.set(text, known);
      const base = r.pieces[0][0], end = r.pieces[r.pieces.length - 1][1], free = !touches(base, end);
      const shape = !free ? null : r.pieces.length === 1 ? "" : r.pieces.map(([a, b]) => `${a - base},${b - base}`).join(";");
      const ready = free && known.dressed.get(shape);
      if (ready) { for (let i = 0; i < ready.length; i += 3) out.push(ready[i + 2].range(base + ready[i], base + ready[i + 1])); continue; }
      const mark = out.length;
      const sums = []; let c = 0; r.pieces.forEach(([a, b]) => { sums.push(c); c += b - a + 1; });
      let i = 0;   /* the piece a place falls in, moved from the last one asked of, as the marks are visited in order */
      const place = x => { while (i + 1 < sums.length && sums[i + 1] <= x) i++; while (i > 0 && sums[i] > x) i--; return Math.min(at[i] + x - sums[i], r.pieces[i][1]); };
      const markupOf = (near, x, y) => { const a = place(x), b = place(y); if (b > a) out.push((near ? markup : hide).range(a, b)); };
      const dressMark = n => {
        const a = place(n.from), b = place(n.to), near = touches(a, b);
        if (n.kind === "math") {
          out.push(near || doc.lineAt(a).number !== doc.lineAt(b).number ? WORDS.code.range(a, b) : Decoration.replace({ widget: new MathWidget(n.tex) }).range(a, b));
          return;
        }
        if (n.kind === "image" && !near && doc.lineAt(a).number === doc.lineAt(b).number) {
          out.push(Decoration.replace({ widget: new PictureWidget(LANGUAGE.src(n.url, opts.path()), text.slice(n.content[0], n.content[1])) }).range(a, b));
          return;
        }
        if (n.kind === "cite") {
          if (!opts.cites) return;
          if (near || doc.lineAt(a).number !== doc.lineAt(b).number) { markupOf(true, n.open[0], n.open[1]); n.keys.forEach(k => markupOf(true, k.at, k.at + 1)); markupOf(true, n.close[0], n.close[1]); }
          else out.push(Decoration.replace({ widget: new CiteWidget(n.keys.map(k => k.key), n.keys.map(k => k.locator || "")) }).range(a, b));
          return;
        }
        markupOf(near, n.open[0], n.open[1]);
        const words = wordsOf(n), x = place(n.content[0]), y = place(n.content[1]);
        if (words && y > x) out.push(words.range(x, y));
        n.children.forEach(dressMark);
        markupOf(near, n.close[0], n.close[1]);
      };
      if (!known.tree) known.tree = LANGUAGE.marks(text, D.links);
      known.tree.forEach(dressMark);
      if (free) { const flat = []; for (let i = mark; i < out.length; i++) flat.push(out[i].from - base, out[i].to - base, out[i].value); known.dressed.set(shape, flat); }
    }
    return out;
  }
  function build(state) {
    const ctx = context(state);
    return Decoration.set(dress(state, ctx, 1, state.doc.lines, [], true), true);
  }
  /* as the whole note's dressing would dress them: for a caret move */
  function dressLines(state, from, to) {
    const ctx = context(state);
    return dress(state, ctx, state.doc.lineAt(from).number, state.doc.lineAt(to).number, [], false);
  }
  /* by lines, from 1: after an edit, context's window */
  function dressRange(state, first, last) { return dress(state, context(state), first, last, [], false); }
  const prose = w => w != null && /\S/.test(w) && kindOf(w) === "p";
  const current = StateField.define({
    create: s => here(s), update: (v, tr) => tr.docChanged || tr.selection ? here(tr.state) : v,
    provide: f => EditorView.decorations.from(f)
  });
  function here(s) { return Decoration.set([Decoration.line({ class: "lv-cur" }).range(s.doc.lineAt(s.selection.main.head).from)]); }
  const refresh = StateEffect.define();
  const dressed = StateField.define({
    create: s => build(s),
    update: (v, tr) => tr.docChanged || tr.selection || tr.effects.some(e => e.is(refresh)) ? build(tr.state) : v,
    provide: f => EditorView.decorations.from(f)
  });

  /* a step up or down onto a drawn object (the arrows, vim's j and k) goes into its source rather than over it */
  const into = EditorState.transactionFilter.of(tr => {
    if (!tr.selection || tr.docChanged || tr.isUserEvent("select.pointer")) return tr;
    const was = tr.startState.selection, now = tr.newSelection;
    if (was.ranges.length > 1 || now.ranges.length > 1 || !was.main.empty || !now.main.empty) return tr;
    const doc = tr.startState.doc, a = was.main.head, b = now.main.head, la = doc.lineAt(a).number;
    for (const o of tr.startState.field(parsed).objs) {
      if (a >= o.from && a <= o.to) continue;
      const first = doc.lineAt(o.from).number, last = doc.lineAt(o.to).number;
      if (a < o.from && b > o.to && la === first - 1) return [tr, { selection: EditorSelection.cursor(o.from), sequential: true }];
      if (a > o.to && b < o.from && la === last + 1) return [tr, { selection: EditorSelection.cursor(doc.line(last).from), sequential: true }];
    }
    return tr;
  });

  /* the note's sheet on the editor itself, so the look's rules reach everything in it; a look with no notes/live.css of
     its own is written in plain's (lv-plain) */
  const sheet = new Compartment();
  const ownLive = l => { const t = THEMES.get(l), n = t && t.notes; return !!(n && (n.styles || []).some(f => /(^|\/)live\.css$/.test(f))); };
  const sheetOf = l => EditorView.editorAttributes.of(l ? { class: `notes-sheet page${ownLive(l) ? "" : " lv-plain"}`, "data-theme": l, "data-kind": "notes" } : { class: "notes-sheet plain" });
  const text = EditorView.contentAttributes.of({ class: "lv-text" });

  /* ---------- the room between things, given by the look ---------- */
  /* --lv-above-<kind> and --lv-below-<kind> on .lv-text, read as numbers, since the room a blank line stands for, and a
     gap where none is written, are drawn by this file */
  const KINDS = ["h1", "h2", "h3", "h4", "p", "li", "quote", "hr", "obj"];
  function spacing() {
    const s = getComputedStyle(view.contentDOM), px = n => parseFloat(s.getPropertyValue(n)) || 0, above = {}, below = {};
    for (const k of KINDS) { above[k] = px(`--lv-above-${k}`); below[k] = px(`--lv-below-${k}`); }
    return { gap: { above, below } };
  }
  function restyle() {
    if (!view) return;
    look = opts.look();
    view.dispatch({ effects: sheet.reconfigure(sheetOf(look)) });
    m = spacing();
    view.dispatch({ effects: refresh.of(null) });
  }
  return {
    /* at the note's first line or its last (vim's gg and G too, which scroll in their own way) the sheet's top or foot
       is shown whole, not scrolled short of it */
    extension: [parsed, dressed, current, into, sheet.of(sheetOf(look)), text,
      EditorView.updateListener.of(u => {
        if (!u.selectionSet) return;
        const doc = u.state.doc, n = doc.lineAt(u.state.selection.main.head).number, sc = u.view.scrollDOM;
        /* a caret kept off the screen (the note read elsewhere) is not followed */
        const shown = () => { const c = u.view.coordsAtPos(u.state.selection.main.head), b = sc.getBoundingClientRect(); return c && c.bottom > b.top && c.top < b.bottom; };
        if (n === 1) requestAnimationFrame(() => { if (shown()) sc.scrollTop = 0; });
        else if (n === doc.lines) requestAnimationFrame(() => { if (shown()) sc.scrollTop = sc.scrollHeight; });
      })],
    attach(v, el) {
      view = v;
      restyle();
    },
    restyle,
    /* for a host that restyles only the lines an edit or a caret move can change (mac/CommonUI/Editor/live-host.js) */
    context, dressLines, dressRange, around,
    dispose() { view = null; }
  };
};
