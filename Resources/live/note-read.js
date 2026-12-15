/* Papers' note read by the desk's language (core/library/language.js) for the app to draw natively: loaded after it in
   the context LiveRules made (mac/CommonUI/Editor/LiveText.swift), and by tools/papers-check.swift with the language
   alone. A note is read as the desk reads notes (core/programs/notes/document.js): prose, its YAML head left out, a ---
   a rule.

     __note.blocks(text) → JSON: the note's blocks, decoded by NoteReading (mac/Papers/Core/Sources/PapersCore/NoteReading.swift):
       { t: "h", level, line } { t: "p", line } { t: "list", ordered, start, items: [{ line, done?, blocks }] }
       { t: "quote", blocks } { t: "code", code, lang } { t: "math", tex } { t: "rule" } { t: "img", alt, src }
       { t: "table", align, head: [line], rows: [[line]] }; a line its runs, { s, b, i, c, d, u, h } (words: bold,
       italic, code, struck, a link's address, a highlight's tone, "" the yellow) or { m, D } (math, display)
     __note.spans(text) → JSON: [from, to, kind, …] in UTF-16 offsets, the source's highlighting (NoteMarkup): kind 0 a
       mark, 1 bold, 2 italic, 3 code, 4 math, 5 link, 6 highlight, 10 + n a heading of level n */
window.__note = (function () {
  const parse = (text, last) => LANGUAGE.parse(text, { kind: "notes", prose: true, last });
  /* the pages as one run of blocks, a rule where a --- divided them */
  const flat = D => D.pages.flatMap((p, i) => D.heads[i].rule >= 0 && i > 0 ? [Object.defineProperty({ t: "rule" }, "at", { value: [D.heads[i].rule, D.heads[i].rule] }), ...p.blocks] : p.blocks);

  /* ---------- the note as it reads ---------- */
  let lastRead = null;
  function runs(s, links) {
    const out = [];
    const words = (t, st) => {
      if (!t) return;
      const was = out[out.length - 1];
      if (was && was.s != null && was.b === st.b && was.i === st.i && was.c === st.c && was.d === st.d && was.u === st.u && was.h === st.h) was.s += t;
      else out.push({ s: t, ...st });
    };
    const soft = t => t.replace(/[ \t]*\n[ \t]*/g, " ");
    const walk = (from, to, list, st) => {
      let at = from;
      for (const n of list) { words(soft(s.slice(at, n.from)), st); node(n, st); at = n.to; }
      words(soft(s.slice(at, to)), st);
    };
    const inside = (n, st) => walk(n.content[0], n.content[1], n.children, st);
    const node = (n, st) => {
      switch (n.kind) {
        case "code": words(n.text, { ...st, c: 1 }); return;
        case "math": out.push({ m: n.tex, D: n.display ? 1 : 0 }); return;
        case "break": words("\n", st); return;
        case "escape": words(n.text, st); return;
        case "html": case "cite": words(s.slice(n.from, n.to), st); return;
        case "bold": inside(n, { ...st, b: 1 }); return;
        case "italic": inside(n, { ...st, i: 1 }); return;
        case "strike": inside(n, { ...st, d: 1 }); return;
        case "highlight": inside(n, { ...st, h: n.attrs && n.attrs.tone || "" }); return;
        case "link": inside(n, { ...st, u: n.url }); return;
        case "span": inside(n, n.attrs && n.attrs.classes.includes("hl") ? { ...st, h: n.attrs.tone || "" } : st); return;
        default: inside(n, st);   /* an image within words: its alt */
      }
    };
    walk(0, s.length, LANGUAGE.marks(s, links), {});
    return out;
  }
  /* a paragraph that is one picture, with a title, as the language's own picture is drawn */
  function picture(s, links) {
    const m = LANGUAGE.marks(s, links);
    if (m.length !== 1 || m[0].kind !== "image" || m[0].from !== 0 || m[0].to !== s.length) return null;
    return { t: "img", alt: runs(s.slice(m[0].content[0], m[0].content[1]), links).map(r => r.s || "").join(""), src: m[0].url };
  }
  function blocks(text) {
    const D = lastRead = parse(text, lastRead), links = D.links;
    let aligns = null;   /* a table's columns, by its first line: the language's shape keeps its cells alone */
    const align = b => {
      if (!aligns) {
        aligns = new Map();
        const walk = n => { if (n.rule && n.rule.name === "table" && n.table && !n.table.para) aligns.set(n.first, n.table.align); (n.kids || []).forEach(walk); };
        LANGUAGE.read(text, { layers: LANGUAGE.layers }).blocks.forEach(walk);
      }
      return (b.at && aligns.get(b.at[0])) || b.head.map(() => "");
    };
    const list = l => ({ t: "list", ordered: !!l.ordered, start: l.start != null ? l.start : 1, items: l.items.map(it => ({
      line: runs(it.text, links), ...("done" in it ? { done: !!it.done } : {}), blocks: [...(it.list ? [list(it.list)] : []), ...shapes(it.blocks || [])] })) });
    const shapes = bs => bs.flatMap(b => {
      switch (b.t) {
        case "h": return [{ t: "h", level: b.level, line: runs(b.text, links) }];
        case "p": return [picture(b.text, links) || { t: "p", line: runs(b.text, links) }];
        case "caption": return [{ t: "p", line: runs(b.text, links) }];
        case "list": return [list(b)];
        case "quote": return [{ t: "quote", blocks: shapes(b.blocks) }];
        case "div": return shapes(b.blocks);
        case "code": return [{ t: "code", code: b.code, lang: b.lang || "" }];
        case "math": return [{ t: "math", tex: b.tex }];
        case "rule": return [{ t: "rule" }];
        case "img": return [{ t: "img", alt: b.alt, src: b.src }];
        case "table": return [{ t: "table", align: align(b), head: b.head.map(c => runs(c, links)), rows: b.rows.map(r => r.map(c => runs(c, links))) }];
        case "html": return /^\s*<!--[\s\S]*-->\s*$/.test(b.html) ? [] : [{ t: "p", line: [{ s: b.html }] }];
        default: return [];
      }
    });
    return JSON.stringify(shapes(flat(D)));
  }

  /* ---------- the source told apart ---------- */
  const MARK = 0, BOLD = 1, ITALIC = 2, CODE = 3, MATH = 4, LINK = 5, HIGHLIGHT = 6, HEADING = 10;
  /* the marks a line begins with: quotes', items' and a task's box */
  const PREFIX = /^(?:[ \t]*(?:>[ \t]?|(?:[-*+]|\d{1,9}[.)])(?:[ \t]+|$)(?:\[[ xX]\](?:[ \t]+|$))?))+/;
  let lastSpans = null, marksRead = new Map(), linksRead = "";
  function spans(text) {
    const D = lastSpans = parse(text, lastSpans), links = D.links, out = [];
    const ls = JSON.stringify(links);
    if (ls !== linksRead || marksRead.size > 5000) { marksRead = new Map(); linksRead = ls; }
    const lines = text.split("\n"), starts = [0];
    for (let i = 0; i < lines.length; i++) starts.push(starts[i] + lines[i].length + 1);
    const end = n => starts[n] + lines[n].length;
    const put = (from, to, kind) => { if (to > from) out.push(from, to, kind); };
    const done = [], heading = [];
    const lead = n => (lines[n].match(PREFIX) || [""])[0].length;
    const trimmed = n => { const t = lines[n]; let a = 0, b = t.length; while (a < b && /\s/.test(t[a])) a++; while (b > a && /\s/.test(t[b - 1])) b--; return [starts[n] + a, starts[n] + b]; };
    const whole = (n, kind) => { const [a, b] = trimmed(n); put(a, b, kind); done[n] = true; };
    /* the YAML head */
    if (lines.length > 1 && lines[0].trim() === "---") for (let k = 1; k < lines.length; k++) if (lines[k].trim() === "---") { for (let j = 0; j <= k; j++) done[j] = true; break; }
    D.heads.forEach((h, i) => { if (i > 0 && h.rule >= 0) whole(h.rule, MARK); });
    const walk = bs => bs.forEach(b => {
      const at = b.at;
      if (b.t === "list") { b.items.forEach(it => { if (it.list) walk([{ t: "list", items: it.list.items }]); walk(it.blocks || []); }); return; }
      if (b.t === "quote" || b.t === "div") { walk(b.blocks); return; }
      if (!at) return;
      const [a, z] = at;
      if (b.t === "code") {
        const k = lead(a), fenced = /^[ \t]*(`{3,}|~{3,})/.test(lines[a].slice(k));
        if (!fenced) { put(starts[a], end(z), CODE); for (let n = a; n <= z; n++) done[n] = true; return; }
        const closed = z > a && /^[ \t]*(`{3,}|~{3,})[ \t]*$/.test(lines[z].slice(lead(z)));
        put(starts[a] + k, end(a), MARK);
        if (a + 1 <= (closed ? z - 1 : z)) put(starts[a + 1], closed ? starts[z] - 1 : end(z), CODE);
        if (closed) put(starts[z] + lead(z), end(z), MARK);
        for (let n = a; n <= z; n++) done[n] = true;
      } else if (b.t === "math") {
        const o = lines[a].indexOf("$$"), c = lines[z].lastIndexOf("$$"), closed = c >= 0 && (z > a || c > o + 1);
        put(starts[a] + o, starts[a] + o + 2, MARK);
        put(starts[a] + o + 2, closed ? starts[z] + c : end(z), MATH);
        if (closed) put(starts[z] + c, starts[z] + c + 2, MARK);
        for (let n = a; n <= z; n++) done[n] = true;
      } else if (b.t === "h") {
        if (z > a) { for (let n = a; n < z; n++) heading[n] = b.level; whole(z, MARK); }
        else heading[a] = b.level;
      } else if (b.t === "table") {
        if (b.head.length && a + 1 <= z) whole(a + 1, MARK);
        for (let n = a; n <= z; n++) if (!done[n]) heading[n] = -1;   /* a row: words of its own */
      } else if (b.t === "rule" || b.t === "attr") whole(a, MARK);
      else if (b.t === "html") for (let n = a; n <= z; n++) done[n] = true;
    });
    walk(flat(D));
    const lazy = new Set(D.lazy || []);
    /* the words of a paragraph, an item or a quote as one text, lines joined, as the language reads its marks */
    let run = null, runKind = null;
    const flush = () => {
      if (!run) return;
      const pieces = run, sums = [];
      let c = 0;
      pieces.forEach(([a, b]) => { sums.push(c); c += b - a + 1; });
      const s = pieces.map(([a, b]) => text.slice(a, b)).join("\n");
      run = null; runKind = null;
      let tree = marksRead.get(s);
      if (!tree) { tree = LANGUAGE.marks(s, links); marksRead.set(s, tree); }
      /* a range of the text, the pieces of the note it lies on */
      const range = (x, y, kind) => { for (let i = 0; i < pieces.length; i++) { const lo = Math.max(x, sums[i]), hi = Math.min(y, sums[i] + pieces[i][1] - pieces[i][0]); if (hi > lo) put(pieces[i][0] + lo - sums[i], pieces[i][0] + hi - sums[i], kind); } };
      const node = n => {
        const marks = () => { range(n.open[0], n.open[1], MARK); range(n.close[0], n.close[1], MARK); };
        const kind = { bold: BOLD, italic: ITALIC, code: CODE, math: MATH, highlight: HIGHLIGHT }[n.kind];
        if (kind != null) { range(n.from, n.to, kind); n.children.forEach(node); marks(); }
        else if (n.kind === "link" || n.kind === "image") { range(n.content[0], n.content[1], LINK); n.children.forEach(node); marks(); }
        else if (n.kind === "strike" || n.kind === "span") { n.children.forEach(node); marks(); }
        else if (n.kind === "escape") range(n.open[0], n.open[1], MARK);
      };
      tree.forEach(node);
    };
    for (let n = 0; n < lines.length; n++) {
      const t = lines[n];
      if (done[n] || !t.trim()) { flush(); continue; }
      let body = 0, kind = "p";
      if (heading[n] > 0) {
        flush();
        body = lead(n); body += (t.slice(body).match(/^[ \t]*#{1,6}(?:[ \t]+|$)/) || [""])[0].length;
        put(starts[n], starts[n] + body, MARK);
        put(starts[n] + body, trimmed(n)[1], HEADING + heading[n]);
        kind = "h";
      } else if (heading[n] === -1) { flush(); kind = "row"; }
      else {
        /* only a paragraph of its own keeps a list from beginning at another number than 1: an item's words do not */
        const b = lazy.has(n) ? null : LANGUAGE.begins(t, runKind === "p");
        if (b && (b.name === "list" || b.name === "quote")) {
          body = lead(n);
          put(starts[n], starts[n] + body, MARK);
          const inner = t.slice(body);
          kind = b.name;
          /* a quote's next line goes on with its words */
          if (!(kind === "quote" && runKind === "quote" && /\S/.test(inner) && !LANGUAGE.begins(inner, true))) flush();
        }
      }
      const [a0, b0] = trimmed(n), a = Math.max(a0, starts[n] + body);
      if (!run) { run = []; runKind = kind; }
      if (b0 > a) run.push([a, b0]);
      if (kind === "h" || kind === "row") flush();
    }
    flush();
    return JSON.stringify(out);
  }

  return { blocks, spans };
})();
