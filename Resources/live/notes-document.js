/* a Markdown file read as notes, with no page types: a --- rule is an object of its own, { kind: "rule" }, not a page;
   a heading of the first or second level opens a section. The text is never rewritten, so every line number is the
   file's.

   NOTES_DOCUMENT.parse(text, { file, path, last, words }) → { meta, sections, source, lines, heads, links, defined, lazy }
       sections: [{ level, title, objs, body }] (body: the objects drawn, a card holding its own; objs: every object);
       each object knows its lines (at) and its place in its section (k). lines: each section's line range. last: what
       parse gave for the text before an edit, read again only where the edit reaches. words: false leaves the words of
       paragraphs, headings and list items as written, for a reader that draws them itself */
window.NOTES_DOCUMENT = (function () {
  function parse(text, opts = {}) {
    const doc = LANGUAGE.parse(text, { kind: "notes", prose: true, path: opts.path, last: opts.last && opts.last.reading });   /* path: its pictures are read against the note's own address */
    const blocks = doc.pages.flatMap((p, i) => doc.heads[i].rule >= 0 && i > 0 ? [Object.defineProperty({ t: "rule" }, "at", { value: [doc.heads[i].rule, doc.heads[i].rule], writable: true }), ...p.blocks] : p.blocks);
    const sections = [], lines = [];
    let cur = null;
    const open = (title, level, at) => { cur = { level, title, blocks: [] }; sections.push(cur); lines.push(at ? [at[0], at[1]] : null); };
    blocks.forEach(b => {
      if (b.t === "h" && b.level <= 2) { open(opts.words === false ? b.text : LANGUAGE.inline(b.text), b.level, b.at); return; }
      if (!cur) open("", 0, b.at);
      cur.blocks.push(b); if (b.at) { const l = lines[lines.length - 1]; if (!l) lines[lines.length - 1] = [b.at[0], b.at[1]]; else l[1] = Math.max(l[1], b.at[1]); }
    });
    sections.forEach(s => {
      const objs = [], runs = [[]];
      s.blocks.forEach(b => { if (b.t === "rule") runs.push(b, []); else runs[runs.length - 1].push(b); });
      const walk = list => list.forEach(o => { Object.defineProperty(o, "k", { value: objs.length, writable: true }); objs.push(o); if (o.kind === "card") walk(o.blocks || []); });
      const top = [];
      runs.forEach(r => { if (Array.isArray(r)) { if (r.length) top.push(...LANGUAGE.body(r, undefined, { words: opts.words }).rows.flatMap(row => row.columns.flatMap(c => c.blocks))); } else top.push(Object.defineProperty({ kind: "rule" }, "at", { value: r.at, writable: true })); });
      walk(top); s.objs = objs; s.body = top; delete s.blocks;
    });
    const meta = doc.meta;
    meta.file = meta.file || opts.file || "notes";
    if (opts.path) meta.path = opts.path;
    return Object.defineProperty({ meta, sections, source: text, lines: lines.map(l => l || [0, 0]), heads: sections.map(() => ({ rule: -1, close: -1 })), links: doc.links, defined: doc.defined, lazy: doc.lazy },
      "reading", { value: doc });   /* the language's reading, which the next parse after an edit starts from */
  }
  return { parse };
})();
