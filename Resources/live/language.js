/* Capsule Markdown: Markdown in Pandoc's syntax, with YAML, in the shape Marp, Slidev and Quarto share (docs/AUTHORING.md).
   It knows no page type and no program: whoever reads a document says what its pages make
   (core/programs/slides/document.js, core/programs/poster/document.js).

   LANGUAGE.parse(text, { kind?, dataKinds?, fields?, prose?, path? }) → { meta, pages, source, lines, heads, links, defined, lazy }
       meta: the document's block (and definitions, its zone's glossary); pages: [{ fields, type, opts, blocks }];
       lines: each page's line range in the text; heads: where each page's block is. kind: the first word of a warning
       (deck, poster); dataKinds: the kinds written as YAML in a fence; fields: the fields a page's block may begin with,
       for the warning of a near miss; prose: the text is notes (no zone); path: the document's address, which its
       pictures are read against. links: its link reference definitions by label; defined: the lines each is written on;
       lazy: the lines read as CommonMark's lazy continuation, which a line alone cannot tell.
   LANGUAGE.body(blocks, take?, { words }?) → { rows, objs }: take(block) says which blocks are not the body's (a page's
       title, its notes). Every object knows its lines (at) and its place among the body's objects (k), off its own
       fields. words: false leaves the words of paragraphs, headings and items as written, for a reader that draws them.
   LANGUAGE.inline(text), paras(blocks), rich(blocks), cues(blocks) → html, for a reader's own fields; yaml(lines) → an object.
   LANGUAGE.marks(text, links?, layers?) → the inline marks as a tree with places (links: the last document parsed's when not given).
   LANGUAGE.begins(line, inParagraph?, layers?) → { name, layer, match } of the block the line begins, or null for words.
   LANGUAGE.read(text, { layers?, path? }) → { blocks, links, defined, lazy }, and html(text, { layers?, path? }) → HTML in
       CommonMark's own tags: a text by itself, not a document (CommonMark's and GitHub's layers when not given).
   LANGUAGE.tones: the tones an author may write (tone=pink), for a theme to draw each. */
window.LANGUAGE = (function () {

  /* ---------- the language's own words ---------- */
  /* OPTIONS: a block, a row or a page may carry these by name and no others; the theme decides what each does */
  const OPTIONS = {
    flat: "the object without its own treatment: a card's or a color chip's shadow, a figure's edge (each theme draws what that is)",
    foot: "a row (a card, a conclusion) anchored at the page's foot rather than following the rows above it",
    night: "a page in the dark appearance whatever the app's, for the guide's night pages",
    label: "a picture's name, the bracket's text, shown under it as a label, as a file on the desk wears its name: a logo's, a picture's parts"
  };
  /* the words braces after an inline mark may hold; only a highlight takes a tone: there is no coloured text */
  const INLINE_ATTRS = {
    tone: "a highlight's ground, one of TONES; without it the butter, or the tone of the card it sits in",
    id: "#name: a name for the element, for a slip's at= or to= to point at",
    def: "the element is a term: its definition opens under it (a definition block of that name, or the text itself)"
  };
  const TONES = ["amber", "pink", "green", "cyan", "lavender", "sky"];   /* amber is the butter, written out, so it holds inside a toned card */
  let DATA_KINDS = [];   /* the kinds written as YAML in a ~~~ block; whoever parses says which (parse: dataKinds) */
  let KIND = "document";   /* what the text is, for a warning's first word (parse: kind: a deck, a poster) */
  let oldWord = false;   /* ::: region, the old spelling of ::: column: said once per text (reset by parse) */
  let oldSaid = new Set();   /* the other older spellings said once per text (reset by parse) */
  const said = (k, text) => { if (!oldSaid.has(k)) { oldSaid.add(k); warn(text); } };
  /* a backtick fence's info string holds no backtick; braces after the language hold the lines a listing is about
     (```python {4-5,8}, as Slidev, VitePress and Docusaurus write them) */
  const FENCE = /^[ \t]*(`{3,}(?!.*`)|~{3,})(.*)$/;
  const closes = (m, open) => m && !m[2].trim() && m[1][0] === open[0] && m[1].length >= open.length;
  let heard = null;   /* while inline() reads a text: what it warned, kept with what it made */
  const warn = text => { if (heard) heard.push(text); console.warn(`${KIND}: ${text}`); };

  /* ---------- a small YAML: key: value, nested maps and lists by indent, [a, b], quotes, numbers, booleans ---------- */
  function scalar(v) {
    v = v.trim();
    if (v === "") return "";
    if (/^"[^"]*"$|^'[^']*'$/.test(v)) return v.slice(1, -1);
    if (v === "true") return true;
    if (v === "false") return false;
    if (/^-?(0|[1-9]\d*)(\.\d+)?$/.test(v)) return +v;   /* a number; "01" keeps its zero, as a string (a section's num) */
    const parts = t => t.split(/,(?=(?:[^"']*["'][^"']*["'])*[^"']*$)/);   /* commas outside quotes */
    if (/^\[.*\]$/.test(v)) return parts(v.slice(1, -1)).map(s => scalar(s)).filter(s => s !== "");
    if (/^\{.*\}$/.test(v)) { const o = {}; parts(v.slice(1, -1)).forEach(kv => { const m = kv.match(/^\s*([\w.-]+):\s*(.*)$/); if (m) o[m[1]] = scalar(m[2]); }); return o; }
    return v;
  }
  function yaml(lines) {
    const out = {};
    let i = 0;
    const indentOf = l => l.match(/^ */)[0].length;
    while (i < lines.length) {
      const line = lines[i];
      if (!line.trim() || line.trim().startsWith("#")) { i++; continue; }
      const ind = indentOf(line), m = line.trim().match(/^([\w.-]+):\s*(.*)$/);
      if (!m) { if (line.trim() && !line.trim().startsWith("#")) warn(`a block's line "${line.trim().slice(0, 40)}" is not key: value and is not read`); i++; continue; }
      const key = m[1], rest = m[2];
      i++;
      /* a list may stand at the key's own indent, as Pandoc and Jekyll write it */
      const block = [];
      while (i < lines.length && (!lines[i].trim() || indentOf(lines[i]) > ind || (rest === "" && indentOf(lines[i]) === ind && /^\s*-\s/.test(lines[i])))) { block.push(lines[i]); i++; }
      if (rest !== "" && !rest.startsWith("#") && block.some(l => l.trim())) warn(`"${key}:" has a value on its line, so the indented lines under it are not read`);
      if (rest !== "" && !rest.startsWith("#")) out[key] = scalar(rest);
      else out[key] = parseBlock(block);
    }
    return out;
  }
  function parseBlock(block) {
    const lines = block.filter(l => l.trim());
    if (!lines.length) return "";
    const ind = lines[0].match(/^ */)[0].length;
    if (lines[0].trim().startsWith("- ")) {
      const items = [];
      let i = 0;
      while (i < lines.length) {
        const l = lines[i];
        if (l.match(/^ */)[0].length === ind && l.trim().startsWith("- ")) {
          const first = l.trim().slice(2);
          const sub = [];
          i++;
          while (i < lines.length && lines[i].match(/^ */)[0].length > ind) { sub.push(lines[i]); i++; }
          if (/^[\w.-]+:\s/.test(first) || /^[\w.-]+:$/.test(first)) items.push(yaml([" ".repeat(ind + 2) + first, ...sub]));
          else items.push(scalar(first));
        } else i++;
      }
      return items;
    }
    return yaml(lines);
  }

  /* ---------- the layers ----------
     Three, as Pandoc names its extensions: CommonMark's, GitHub's and Capsule's; each block rule and inline pass says its
     layer. Under Capsule's, three of CommonMark's read otherwise: a line of - under words makes no heading and a --- alone
     divides the text into pages; a rule inside a page, a card, a quote or an item is left out (toColumn); and its drawing
     keeps GitHub's filtered tags, since its figures are HTML.
     layer(names): what those layers read with, made once; lay(x): the layers asked, all three when not given. */
  const LAYERS = ["commonmark", "gfm", "capsule"];
  const layered = new Map();
  function layer(names) {
    const key = LAYERS.filter(l => names.includes(l)).join("+");
    if (!layered.has(key)) {
      const on = Object.fromEntries(LAYERS.map(l => [l, names.includes(l)])), rules = BLOCK_RULES.filter(r => on[r.layer]);
      layered.set(key, { key, ...on, rules, starts: new Set(rules.map(r => r.chars).join("")), passes: PASSES.filter(q => on[q.layer]),
        literal: new RegExp(LITERAL.filter(([l]) => on[l]).map(([, re]) => re).join("|"), "g") });
    }
    return layered.get(key);
  }
  let ALL = null;
  const lay = x => x == null ? ALL || (ALL = layer(LAYERS)) : x.key != null ? x : layer([].concat(x));

  /* ---------- inline Markdown: a text's marks, with their places ----------
     marks(s) reads them once, as a tree, and both the HTML (inline) and a note written live's decorations
     (core/programs/notes/live.js) are drawn from it, so that the two cannot read a text differently. Each node:
       { kind: code | math | escape | break | html | cite | span | link | image | bold | italic | strike | highlight, from, to, open: [from, to], close: [from, to],
         content: [from, to], children: [nodes in its content], and its own: text (code, escape: the character), tex and display (math),
         keys (cite: [{ key, at, locator }], at the place of its @; Pandoc's [@a] and [@a; @b], the form a deck numbers, and [@a, p. 4], a key's locator as written), url and title (link, image), attrs ({ id, def, tone }: bold, italic, highlight; { classes, id, data: [[key, value]], tone }: a span) }
     Places count UTF-16 units of s, as JavaScript's strings do; close holds a mark's braces, and a link's address. */
  const TAG_NAME = "[A-Za-z][A-Za-z0-9-]*", TAG_ATTR = `\\s+[A-Za-z_:][A-Za-z0-9_.:-]*(?:\\s*=\\s*(?:[^\\s"'=<>\`]+|'[^']*'|"[^"]*"))?`;
  const LITERAL = [
    ["commonmark", "(?<code>(?<!`)(?<tick>`+)(?!`)(?<inside>[\\s\\S]*?[^`])\\k<tick>(?!`))"],
    ["commonmark", "(?<br>(?: {2,}|\\\\)\\n)"],
    ["commonmark", "(?<escape>\\\\(?<char>[!-\\/:-@[-`{-~]))"],
    ["capsule", "(?<math>\\$\\$[\\s\\S]*?\\$\\$|\\$(?:[^$\\n\\\\]|\\\\[^\\n])+?\\$)"],
    ["commonmark", "(?<auto><(?<address>[A-Za-z][A-Za-z0-9+.-]{1,31}:[^\\s<>\\uE000]*|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*)>)"],
    ["commonmark", `(?<html><${TAG_NAME}(?:${TAG_ATTR})*\\s*\\/?>|<\\/${TAG_NAME}\\s*>|<!-->|<!--->|<!--[\\s\\S]*?-->|<\\?[\\s\\S]*?\\?>|<![A-Za-z][^>]*>|<!\\[CDATA\\[[\\s\\S]*?\\]\\]>)`]
  ];
  const BRACES = "(?:\\{([^{}\\n]*)\\})?", SPAN_ATTR = "(?:\\.[\\w-]+|#[\\w-]+|[\\w-]+=(?:\"[^\"]*\"|'[^']*'|\\S+))";
  const PASSES = [
    /* what is literal, in one pass, the leftmost first: CommonMark's precedence, where a code span, an autolink and raw
       HTML stand equal, whichever begins first */
    { kind: "literal", layer: "commonmark", literal: true },
    { kind: "cite", layer: "capsule", re: /\[(@[\w.-]+(?:,[^;@\[\]\n]+)?(?:\s*;\s*@[\w.-]+(?:,[^;@\[\]\n]+)?)*)\]/g, literal: true },
    { kind: "bracket", layer: "commonmark", bracketed: true },
    /* a bare address as a link, GitHub's autolinks */
    { kind: "link", layer: "gfm", re: /(?<![^\s*_~(])(?:(?:https?|ftp):\/\/|www\.)[^\s<>"\uE000]*|(?<![^\s*_~(])[A-Za-z0-9._+-]+@[A-Za-z0-9._-]+/gi, auto: true },
    { kind: "emphasis", layer: "commonmark", delimited: true },   /* bold is kept for a table's head: a page's emphasis is ==the highlighter== */
    { kind: "strike", layer: "gfm", re: /~~(.+?)~~/g, open: 2 },
    { kind: "highlight", layer: "capsule", re: new RegExp("==(.+?)==" + BRACES, "g"), open: 2 }
  ];
  const MASK = "";   /* what a claimed character reads as to the passes after: no mark's character, no word's, no space */
  function marks(s, links = LINKS, layers) {
    if (!s) return [];
    const L = lay(layers);
    if (!/[`$*_~=[\\<@]|:\/\/|www\.| {2}\n/i.test(s)) return [];
    let flat = [];
    const text = s.split(""), within = (a, b, r) => r[0] <= a && b <= r[1];
    /* by where they begin, and the longest, so that what a new node meets is found among its neighbours */
    let byFrom = [], longest = 0;
    const meeting = (from, to) => {
      let lo = 0, hi = byFrom.length;
      while (lo < hi) { const m = (lo + hi) >> 1; if (byFrom[m].from < to) lo = m + 1; else hi = m; }
      const out = [];
      for (let i = lo - 1; i >= 0 && byFrom[i].from > from - longest; i--) if (byFrom[i].to > from) out.push(byFrom[i]);
      return { out };
    };
    const mask = (a, b) => { for (let i = a; i < b; i++) text[i] = MASK; };
    const shown = n => {   /* asked only when a warning is said: it walks every node read */ let t = "", at = n.from; flat.filter(o => o.literal && o.from >= n.from && o.to <= n.to).sort((x, y) => x.from - y.from).forEach(o => { t += s.slice(at, o.from) + "$…$"; at = o.to; }); return t + s.slice(at, n.to); };
    let seen = s, masked = false;
    for (const p of L.passes) {
      if (masked) { seen = text.join(""); masked = false; }
      /* each match begins past the last, so a pass's nodes are laid among the passes' before once, at its end */
      const fresh = [];
      const settle = () => { if (!fresh.length) return; const all = []; let a = 0, b = 0; while (a < byFrom.length || b < fresh.length) all.push(b >= fresh.length || a < byFrom.length && byFrom[a].from <= fresh[b].from ? byFrom[a++] : fresh[b++]); byFrom = all; fresh.forEach(n => { longest = Math.max(longest, n.to - n.from); }); };
      if (p.bracketed) {
        for (const n of brackets(s, seen, links, L)) {
          /* an escape or an address in <…> inside an address or a title is the link's; anything else literal there and
             the brackets are text */
          const inTail = flat.filter(o => o.literal && !o.gone && o.from >= n.close[0] && o.to <= n.close[1]);
          if (inTail.some(o => o.kind !== "escape" && !(s[o.from] === "<" && /^\(\s*$/.test(s.slice(n.close[0] + 1, o.from))))) continue;
          inTail.forEach(o => { o.gone = true; });
          mask(n.open[0], n.open[1]); mask(n.close[0], n.close[1]);
          flat.push(n); fresh.push(n);
          if (n.kind === "span") n.attrs = spanAttrs(n.raw);
          delete n.raw;
        }
        if (flat.some(o => o.gone)) { flat = flat.filter(o => !o.gone); byFrom = byFrom.filter(o => !o.gone); }
        masked = fresh.length > 0;
        fresh.sort((a, b) => a.from - b.from); settle();
        continue;
      }
      if (p.delimited) {
        const scopes = flat.filter(o => o.kind === "span" || o.kind === "image" || o.kind === "link" && o.open[1] > o.open[0]).map(o => o.content);   /* a span's or a link's words, read apart */
        for (const n of emphasis(seen, scopes, L)) {
          mask(n.open[0], n.open[1]); mask(n.close[0], n.close[1]);
          flat.push(n); fresh.push(n);
          n.attrs = attrsOf(n.raw, n.kind, () => shown(n));
          if (L.capsule && n.char === "_" && !oldSaid.has("under")) said("under", `${shown(n).slice(0, 60)}: ${n.kind === "bold" ? "**bold**" : "*italic*"} is written with stars; the underscore's form is read as one`);
          delete n.raw; delete n.char;
        }
        masked = fresh.length > 0;
        fresh.sort((a, b) => a.from - b.from); settle();
        continue;
      }
      const re = p.literal && p.kind === "literal" ? L.literal : p.re;
      re.lastIndex = 0;
      let x;
      while ((x = re.exec(seen))) {
        const from = x.index; let to = from + x[0].length;
        if (p.open && /^[*_~=\s]*$/.test(x[1])) { re.lastIndex = from + 1; continue; }   /* nothing but marks' characters: *** or ___ alone is a rule, ===== a line under a word, not an emphasis of a star */
        let n;
        let kind = p.kind;
        if (p.kind === "literal") {
          const g = x.groups;
          if (g.code != null) { const w = g.tick.length, t = g.inside; kind = "code"; const u = t.replace(/\n/g, " "); n = { open: [from, from + w], close: [to - w, to], text: /^ [\s\S]* $/.test(u) && /[^ ]/.test(u) ? u.slice(1, -1) : u }; }   /* one space either side taken off, so that a backtick may begin or end the code */
          else if (g.br != null) { kind = "break"; n = { open: [from, to], close: [to, to] }; }
          else if (g.escape != null) { kind = "escape"; n = { open: [from, from + 1], close: [to, to], text: g.char }; }
          else if (g.math != null) { const w = g.math.startsWith("$$") ? 2 : 1; kind = "math"; n = { open: [from, from + w], close: [to - w, to], tex: s.slice(from + w, to - w), display: w === 2 }; }
          else if (g.auto != null) { kind = "link"; n = { open: [from, from + 1], close: [to - 1, to], url: /^[^:]+@/.test(g.address) && !/^[A-Za-z][A-Za-z0-9+.-]{1,31}:/.test(g.address) ? "mailto:" + g.address : g.address }; }
          else { kind = "html"; n = { open: [from, from], close: [to, to] }; }
        }
        else if (p.kind === "cite") { const keys = [], k = /@([\w.-]+)(?:,\s*([^;]*[^;\s]))?/g; let y; while ((y = k.exec(x[1]))) keys.push({ key: y[1], at: from + 1 + y.index, locator: y[2] || null }); n = { open: [from, from + 1], close: [to - 1, to], keys }; }
        else if (p.auto) {
          const u = x[0], mail = !/^(?:(?:https?|ftp):\/\/|www\.)/i.test(u), parens = (t, c) => t.split(c).length - 1;
          let k = u.length, e;
          if (mail) { while (u[k - 1] === ".") k--; }   /* a stop after it is the sentence's */
          else for (;;) {
            if ((e = u.slice(0, k).match(/&[A-Za-z0-9]+;$/))) k -= e[0].length;
            else if (/[?!.,:;*_~='"]/.test(u[k - 1]) || u[k - 1] === ")" && parens(u.slice(0, k), "(") < parens(u.slice(0, k), ")")) k--;
            else break;
          }
          const scheme = u.match(/^(?:(?:https?|ftp):\/\/)?/i)[0], domain = (mail ? u.slice(u.indexOf("@") + 1, k) : u.slice(scheme.length, k).match(/^[A-Za-z0-9_.-]*/)[0]).split(".");
          const valid = domain.every(d => d) && (mail ? domain.length > 1 && !/[-_]$/.test(u.slice(0, k)) : (scheme || domain.length > 2) && !domain.slice(-2).some(d => d.includes("_")));
          if (!valid) { re.lastIndex = from + 1; continue; }
          to = from + k; re.lastIndex = to;
          n = { open: [from, from], close: [to, to], url: (mail ? "mailto:" : scheme ? "" : "http://") + u.slice(0, k) };
        }
        else { const end = from + p.open + x[1].length; n = { open: [from, from + p.open], close: [end, to] }; if (x[2] != null) n.raw = s.slice(end + p.open + 1, to - 1); }
        n = Object.assign({ kind, from, to }, n, { content: [n.open[1], n.close[0]], children: [] });
        /* each node already read lies apart from it, wholly in its words, or holds it wholly in its own; a literal only apart */
        const near = meeting(from, to);
        if (!near.out.every(o => !p.literal && !(p.auto && (o.kind === "link" || o.kind === "image")) && (!o.literal && within(from, to, o.content) || within(o.from, o.to, n.content)))) { re.lastIndex = from + 1; continue; }
        if (p.literal) { n.literal = true; mask(from, to); }
        else if (p.auto) mask(from, to);   /* an address's words are its own: no mark is read inside them */
        else { mask(n.open[0], n.open[1]); mask(n.close[0], n.close[1]); }
        masked = true;
        flat.push(n); fresh.push(n);
        if (n.raw != null && p.kind === "span") n.attrs = spanAttrs(n.raw);
        else if (p.open && p.kind !== "strike") n.attrs = attrsOf(n.raw, p.kind, () => shown(n));
        delete n.raw;
      }
      settle();
    }
    flat.forEach(n => delete n.literal);
    flat.sort((a, b) => a.from - b.from || b.to - a.to);
    const top = [], stack = [];
    for (const n of flat) {
      while (stack.length && stack[stack.length - 1].to <= n.from) stack.pop();
      (stack.length ? stack[stack.length - 1].children : top).push(n);
      stack.push(n);
    }
    return top;
  }
  /* links, pictures and spans, CommonMark's way (its brackets): a link's words hold no link, so once one is made no [
     before it may open one → the nodes, inner ones first */
  /* an address, a title or a listing's language, unescaped: a character reference &ouml; (HTML's names), &#246; or &#xF6;
     (0, or none, the replacement character) */
  const unescape = t => t.replace(/\\([!-\/:-@[-`{-~])|&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([A-Za-z][A-Za-z0-9]{1,31}));/g, (m, c, d, x, name) => {
    if (c != null) return c;
    if (name) { const e = window.ENTITIES && window.ENTITIES[name]; return e == null ? m : e; }
    const n = d != null ? +d : parseInt(x, 16);
    return n === 0 || n > 0x10FFFF || n >= 0xD800 && n <= 0xDFFF ? "\uFFFD" : String.fromCodePoint(n);
  });
  /* an address at i: in <…> (no line break, no < or > unescaped), or without spaces, its brackets in pairs → { end, url } */
  function destination(s, i) {
    const n = s.length;
    if (s[i] === "<") {
      let j = i + 1;
      while (j < n && s[j] !== ">" && s[j] !== "<" && s[j] !== "\n") j += s[j] === "\\" && j + 1 < n ? 2 : 1;
      return s[j] === ">" ? { end: j + 1, url: s.slice(i + 1, j) } : null;
    }
    let j = i, depth = 0;
    while (j < n) {
      const c = s[j];
      if (c === "\\" && /[!-\/:-@[-`{-~]/.test(s[j + 1] || "")) { j += 2; continue; }
      if (c <= " ") break;   /* a space or a control character ends it (a no-break space does not) */
      if (c === "(") depth++;
      else if (c === ")") { if (depth === 0) break; depth--; }
      j++;
    }
    return j === i || depth ? null : { end: j, url: s.slice(i, j) };
  }
  /* a title at i: in "…", '…' or (…) → { end, title } */
  function titled(s, i) {
    const n = s.length, end = s[i] === "(" ? ")" : s[i];
    if (end !== '"' && end !== "'" && end !== ")") return null;
    let j = i + 1;
    while (j < n && s[j] !== end) { if (end === ")" && s[j] === "(") return null; j += s[j] === "\\" && j + 1 < n ? 2 : 1; }
    return j < n ? { end: j + 1, title: s.slice(i + 1, j) } : null;
  }
  function linkTail(s, p) {   /* p: the ( after a ] → { end, url, title } or null */
    const n = s.length, gap = () => { while (i < n && /[ \t\n]/.test(s[i])) i++; };
    let i = p + 1, url = "", title = null;
    gap();
    if (s[i] !== ")") { const d = destination(s, i); if (!d) return null; url = d.url; i = d.end; }
    const was = i; gap();
    if (i > was && (s[i] === '"' || s[i] === "'" || s[i] === "(")) { const t = titled(s, i); if (!t) return null; title = t.title; i = t.end; gap(); }
    if (s[i] !== ")") return null;
    return { end: i + 1, url: unescape(url), title: title == null ? null : unescape(title) };
  }
  /* a link reference definition, CommonMark's, at p of a paragraph's first lines → { end, label, url, title } or null. A
     label is matched without its case or its runs of spaces (labelKey) */
  const LABEL = /\[((?:[^\\\[\]]|\\[\s\S]){0,999})\]/y;
  const labelKey = l => l.trim().replace(/[ \t\r\n]+/g, " ").toLowerCase().toUpperCase();
  function definition(t, p) {
    LABEL.lastIndex = p;
    const m = LABEL.exec(t);
    if (!m || t[LABEL.lastIndex] !== ":" || !/\S/.test(m[1])) return null;
    const n = t.length, gap = () => { while (i < n && /[ \t\n]/.test(t[i])) i++; }, eol = k => { while (k < n && (t[k] === " " || t[k] === "\t")) k++; return k >= n || t[k] === "\n" ? k : -1; };
    let i = LABEL.lastIndex + 1;
    gap();
    const d = destination(t, i);
    if (!d) return null;
    i = d.end;
    const bare = eol(i), was = i;
    gap();
    const ti = i > was ? titled(t, i) : null, end = ti ? eol(ti.end) : -1;
    if (end >= 0) return { end, label: m[1], url: unescape(d.url), title: unescape(ti.title) };
    return bare >= 0 ? { end: bare, label: m[1], url: unescape(d.url), title: null } : null;
  }
  const SPAN_TAIL = new RegExp(`^\\{(${SPAN_ATTR}(?:\\s+${SPAN_ATTR})*)\\}`);
  function brackets(s, seen, links, L) {
    const made = [], waiting = [];
    for (let i = 0; i < seen.length; i++) {
      if (seen[i] === "[") { if (waiting.length) waiting[waiting.length - 1].holds = true; waiting.push({ at: i, image: seen[i - 1] === "!", open: true }); }
      else if (seen[i] === "]" && waiting.length) {
        const o = waiting.pop();
        if (!o.open) continue;
        const from = o.image ? o.at - 1 : o.at, open = [from, o.at + 1], content = [o.at + 1, i];
        let tail, span, node;
        if (seen[i + 1] === "(" && (tail = linkTail(s, i + 1))) node = { kind: o.image ? "image" : "link", from, to: tail.end, open, close: [i, tail.end], url: tail.url, ...(tail.title != null ? { title: tail.title } : {}), content, children: [] };
        else if (L.capsule && !o.image && seen[i + 1] === "{" && (span = SPAN_TAIL.exec(seen.slice(i + 1, i + 400)))) node = { kind: "span", from, to: i + 1 + span[0].length, open, close: [i, i + 1 + span[0].length], raw: span[1], content, children: [] };
        else {   /* a reference: [words][label], [words][] or [words], its label one a definition gives (the words' own, when they hold no bracket) */
          let j = i + 2, label = null, end = i + 1;
          if (seen[i + 1] === "[") while (j < seen.length && j - i < 1002 && seen[j] !== "]" && seen[j] !== "[") j++;
          if (seen[i + 1] === "[" && seen[j] === "]" && j > i + 2) { label = s.slice(i + 2, j); end = j + 1; }
          else if (!o.holds) { label = s.slice(o.at + 1, i); if (seen[i + 1] === "[" && j === i + 2) end = j + 1; }
          const def = label != null && label.length < 1000 && links && links[labelKey(label)];
          if (!def) continue;
          node = { kind: o.image ? "image" : "link", from, to: end, open, close: [i, end], url: def.url, ...(def.title != null ? { title: def.title } : {}), content, children: [] };
        }
        made.push(node);
        if (node.kind === "link") waiting.forEach(w => { if (!w.image) w.open = false; });
        i = node.to - 1;
      }
    }
    return made;
  }
  /* a node's words as plain text, as a picture's alt wants them */
  function plain(s, n) {
    let out = "", at = n.content[0];
    for (const c of n.children) { out += s.slice(at, c.from) + (c.kind === "code" || c.kind === "escape" ? c.text : c.kind === "break" ? " " : c.kind === "html" || c.kind === "math" || c.kind === "cite" ? s.slice(c.from, c.to) : plain(s, c)); at = c.to; }
    return out + s.slice(at, n.content[1]);
  }
  /* an address as a link's href wants it: percent-encoded where it is not already, as CommonMark's renderers write it */
  const address = u => String(u).replace(/%(?![0-9A-Fa-f]{2})|[^A-Za-z0-9;\/?:@&=+$,\-_.!~*'()#%]/gu, c => encodeURIComponent(c));

  /* emphasis, CommonMark's way (the spec's "process emphasis", after commonmark.js); a claimed character counts as
     punctuation. The bottoms keep the walk back to an opener short: linear in practice.
     → the nodes, each { kind, from, to, open, close, content, children, char, raw (the braces' inside) } */
  const PUNCT = /[\p{P}\p{S}]/u;
  function emphasis(seen, scopes, L) {
    const sort = c => c === undefined || /\s/.test(c) ? "space" : c === MASK || PUNCT.test(c) ? "punct" : "word";
    const all = [[0, seen.length], ...scopes].sort((a, b) => (a[1] - a[0]) - (b[1] - b[0]));   /* the narrowest first: a run is its innermost scope's */
    const runs = new Map(), RUN = /\*+|_+/g;
    let x;
    while ((x = RUN.exec(seen))) {
      const from = x.index, to = from + x[0].length, c = x[0][0], before = sort(seen[from - 1]), after = sort(seen[to]);
      const left = after !== "space" && (after !== "punct" || before !== "word"), right = before !== "space" && (before !== "punct" || after !== "word");
      const canOpen = c === "*" ? left : left && (!right || before === "punct"), canClose = c === "*" ? right : right && (!left || after === "punct");
      if (!canOpen && !canClose) continue;
      const scope = all.find(r => r[0] <= from && to <= r[1]);
      if (!runs.has(scope)) runs.set(scope, []);
      runs.get(scope).push({ c, pos: from, n: to - from, orig: to - from, used: 0, canOpen, canClose, prev: null, next: null });
    }
    const made = [];
    for (const list of runs.values()) {
      list.forEach((d, i) => { d.prev = list[i - 1] || null; d.next = list[i + 1] || null; });
      const drop = d => { if (d.prev) d.prev.next = d.next; if (d.next) d.next.prev = d.prev; };
      const bottoms = {};
      let closer = list[0];
      while (closer) {
        if (!closer.canClose) { closer = closer.next; continue; }
        const key = `${closer.c}${closer.canOpen ? 3 : 0}${closer.orig % 3}`;
        let opener = closer.prev, found = false;
        while (opener && opener !== bottoms[key]) {
          const odd = (closer.canOpen || opener.canClose) && closer.orig % 3 !== 0 && (opener.orig + closer.orig) % 3 === 0;
          if (opener.c === closer.c && opener.canOpen && !odd) { found = true; break; }
          opener = opener.prev;
        }
        if (!found) {
          bottoms[key] = closer.prev || null;
          const next = closer.next;
          if (!closer.canOpen) drop(closer);
          closer = next;
          continue;
        }
        const use = closer.n >= 2 && opener.n >= 2 ? 2 : 1;
        opener.n -= use; closer.n -= use;
        const oa = opener.pos + opener.n, ca = closer.pos + closer.used;
        closer.used += use;
        made.push({ kind: use === 2 ? "bold" : "italic", from: oa, to: ca + use, open: [oa, oa + use], close: [ca, ca + use], content: [oa + use, ca], children: [], char: closer.c });
        opener.next = closer; closer.prev = opener;   /* what lay between is text */
        if (opener.n === 0) drop(opener);
        if (closer.n === 0) { const next = closer.next; drop(closer); closer = next; }
      }
    }
    /* braces after a closing are the outermost mark's that ends there */
    if (!L.capsule) return made;
    const ends = new Map();
    made.forEach(n => ends.set(n.to, n));
    ends.forEach((n, at) => { const m = /^\{([^{}\n]*)\}/.exec(seen.slice(at, at + 400)); if (m) { n.raw = m[1]; n.close = [n.close[0], at + m[0].length]; n.to = at + m[0].length; } });
    return made;
  }
  function spanAttrs(raw) {   /* [text]{.class #id key=value}: classes, an id, data-*; the older [text]{.hl-pink} a highlight on its tone */
    const a = { classes: [], data: [] };
    raw.match(new RegExp(SPAN_ATTR, "g")).forEach(t => { if (t.startsWith(".")) a.classes.push(t.slice(1)); else if (t.startsWith("#")) a.id = t.slice(1); else { const i = t.indexOf("="); let v = t.slice(i + 1); if (/^["']/.test(v)) v = v.slice(1, -1); a.data.push([t.slice(0, i), v]); } });
    const old = a.classes.find(c => /^hl-[\w-]+$/.test(c));
    if (old) { a.classes.splice(a.classes.indexOf(old), 1); if (!a.classes.includes("hl")) a.classes.unshift("hl"); a.tone = old.slice(3); said("hl", `[text]{.${old}} is written ==text=={tone=${old.slice(3)}} since 2026-09-18; it is read as one`); }
    return a;
  }
  function attrsOf(raw, kind, src) {   /* a mark's braces: tone= (a highlight's alone), #id, def= */
    const what = kind === "highlight" ? "highlight" : kind === "bold" ? "bold" : "italic";
    const a = {}; if (raw == null) return a;
    const say = why => warn(`${src().slice(0, 60)}: ${why}`);   /* src: the mark as written, asked only here */
    (raw.match(/[\w.#-]+=(?:"[^"]*"|'[^']*'|\S+)|\S+/g) || []).forEach(t => {
      const eq = t.indexOf("=");
      if (t.startsWith("#") && eq < 0) a.id = t.slice(1);
      else if (eq > 0 && !t.startsWith(".")) {
        const k = t.slice(0, eq); let v = t.slice(eq + 1); if (/^["']/.test(v)) v = v.slice(1, -1);
        if (k === "def") a.def = v;
        else if (k !== "tone") say(`"${k}" is not an attribute an inline mark takes; it takes tone=, #id and def=`);
        else if (what !== "highlight") say(`a tone is a highlight's ground; ${what} text takes no color`);
        else if (!TONES.includes(v)) say(`"${v}" is not a highlight's tone; the tones are ${TONES.join(", ")}`);
        else a.tone = v;
      }
      else say(`"${t}" is not an attribute an inline mark takes; it takes tone=, #id and def=`);
    });
    return a;
  }

  /* ---------- inline Markdown → HTML: the marks' tree drawn; math and citations pass through untouched ---------- */
  /* a note written live reads the whole of itself on every keystroke, the same text but for a line or two. A text's
     warnings are said again when it is read again */
  const made = new Map();
  function inline(s) {
    if (!s) return "";
    const key = (BASE ? `${BASE}\u0001` : "") + (s.includes("]") ? stamp() : "") + s;   /* a text's HTML is its document's: its pictures' address and its [label]s' definitions */
    const was = made.get(key);
    if (was) { was.warned.forEach(warn); return was.html; }
    heard = [];
    let html;
    try { html = drawn(s); if (made.size >= 20000) made.clear(); made.set(key, { html, warned: heard }); } finally { heard = null; }
    return html;
  }
  function drawn(s) {
    const q = v => String(v).replace(/&/g, "&amp;").replace(/"/g, "&quot;");
    const dress = (tag, cls, body, a, extra = "") => {   /* a term wraps the mark's element; the id goes on the outermost */
      const el = `<${tag}${cls ? ` class="${cls}"` : ""}${a.id && a.def == null ? ` id="${q(a.id)}"` : ""}${extra}>${body}</${tag}>`;
      return a.def == null ? el : `<span class="term"${a.id ? ` id="${q(a.id)}"` : ""} data-def="${q(a.def)}">${el}</span>`;
    };
    /* an & that begins no entity is a character */
    const words = t => t.replace(/&(?!#\d{1,7};|#[xX][0-9a-fA-F]{1,6};|[A-Za-z][A-Za-z0-9]{1,31};)/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    const run = (list, from, to) => { let out = "", at = from; for (const n of list) { out += words(s.slice(at, n.from)) + draw(n); at = n.to; } return out + words(s.slice(at, to)); };
    const draw = n => {
      if (n.kind === "code") return `<span class="mono">${n.text.replace(/&/g, "&amp;").replace(/</g, "&lt;")}</span>`;
      if (n.kind === "html") return s.slice(n.from, n.to);
      if (n.kind === "break") return "<br>\n";
      if (n.kind === "escape") return n.text === "<" ? "&lt;" : n.text === ">" ? "&gt;" : n.text === "&" ? "&amp;" : n.text === "$" ? "<span>$</span>" : n.text;   /* a dollar in a node of its own, which KaTeX's auto-render (a text node at a time) pairs with none */
      if (n.kind === "math" || n.kind === "cite") return words(s.slice(n.from, n.to));   /* drawn later: math by KaTeX, a citation numbered on its page (page.js) */
      const body = run(n.children, n.content[0], n.content[1]), a = n.attrs;
      if (n.kind === "bold") return dress("b", "", body, a);
      if (n.kind === "italic") return dress("em", "", body, a);
      if (n.kind === "strike") return `<s>${body}</s>`;
      if (n.kind === "highlight") return dress("span", "hl", body, a, a.tone ? ` data-tone="${a.tone}"` : "");   /* one class whatever its ground, the tone beside it */
      if (n.kind === "link") return `<a href="${q(address(n.url))}"${n.title ? ` title="${q(n.title)}"` : ""}>${body}</a>`;
      if (n.kind === "image") return `<img src="${q(address(src(n.url)))}" alt="${words(plain(s, n)).replace(/"/g, "&quot;")}"${n.title ? ` title="${q(n.title)}"` : ""}>`;
      const data = a.data.map(([k, v]) => ` data-${k}="${v.replace(/"/g, "&quot;")}"`).join("") + (a.tone ? ` data-tone="${a.tone}"` : "");
      return `<span class="${a.classes.join(" ")}"${a.id ? ` id="${a.id}"` : ""}${data}>${body}</span>`;
    };
    return run(marks(s), 0, s.length);
  }

  /* ---------- block Markdown: the body of a page into a list of blocks ---------- */
  /* at = [first line, last line], 0-based, not enumerable, so a page whose text only moved down the file is still the
     same page to the Editor's reload */
  const written = (o, at) => { if (o && at && !o.at) Object.defineProperty(o, "at", { value: at, writable: true }); return o; };
  /* the blocks are read as CommonMark reads them (the spec's appendix, after commonmark.js). A rule: test (the line from
     its first character → a match, or nothing), open (→ 1 a container, more may begin on the line; 2 a leaf); a block
     left open: cont (→ 0 the next line is its, 1 it is not, 2 it was, and closed it), accepts (holds lines of text),
     holds (blocks, or a list's items), done (once closed), oneLine (the next line closes it whatever it is), out (the
     block it makes). begins() reads a line by the same table, so the two cannot differ. */
  const TASK = /^\[([ xX])\]\s+([\s\S]*)$/;   /* GitHub's task list: the item knows its line, so a tick can be written back */
  const spaceOrTab = c => c === " " || c === "\t";
  const PARAGRAPH = { name: "paragraph", accepts: true, cont: p => p.blank ? 1 : 0,
    done(b, p) { defined(b, p); if (!b.lines.length) b.gone = true; },
    out: b => ({ t: "p", n: b.lines.length, text: b.lines.map((l, i, all) => i < all.length - 1 ? l.trimStart() : l.trim()).join("\n") }) };
  function defined(b, p) {   /* a paragraph's link reference definitions, on its first lines: the document's, not the paragraph's */
    if (!b.lines.length || b.lines[0].trimStart()[0] !== "[") return;
    const t = b.lines.map(l => l.trim()).join("\n");
    let at = 0, d, taken = 0;
    while ((d = definition(t, at))) {
      const last = t.slice(0, d.end).split("\n").length;
      define(d, [p.base + b.first + taken, p.base + b.first + last - 1]);
      taken = last; at = d.end + 1;
      if (at > t.length) break;
    }
    b.lines = b.lines.slice(taken); b.first += taken;
  }
  const DOCUMENT = { holds: "blocks" };
  const BLOCK_RULES = [
    { name: "div", layer: "capsule", chars: ":", interrupts: true, holds: "blocks",   /* three colons or more, as Pandoc's */
      test: r => { const m = r.match(/^:{3,}\s*(.*)$/); return m && m[1].trim() ? m : null; },
      open(p, m) { p.closeUnmatched(); p.add(this, { head: m[1].trim() }); p.offset = p.line.length; return 2; },
      cont(p, b) {   /* a listing or a formula inside is opaque */
        if (p.indented || !/^:{3,}\s*$/.test(p.line.slice(p.nextNonspace))) return 0;
        for (let n = b; n.kids.length && n.kids[n.kids.length - 1].open;) { n = n.kids[n.kids.length - 1]; if (n.rule === this || n.rule.name === "fence" || n.rule.name === "math") return 0; }
        p.touch(b); while (p.tip !== b) p.finalize(p.tip); p.finalize(b);
        return 2;
      },
      out(b, c) {
        const attrs = parseAttrs(b.head);
        if (/^\{/.test(b.head) && attrs.cls.length) said("braces", `::: {.${attrs.cls[0]} …} is written ::: ${attrs.cls[0]} … since 2026-09-18 (Djot's form, no braces or dot); it is read as one`);
        return { t: "div", ...attrs, blocks: c.kids() };
      } },
    { name: "attr", layer: "capsule", chars: "{", interrupts: false, oneLine: true,   /* block attributes (Djot's form): they belong to the block that follows */
      test: r => /^\{[^{}]*\}\s*$/.test(r) || null,
      open(p) { p.closeUnmatched(); p.add(this, { src: p.line.trim() }); p.offset = p.line.length; return 2; },
      cont: () => 1, out: b => ({ t: "attr", raw: b.src.slice(1, -1).trim(), src: b.src }) },
    { name: "heading", layer: "commonmark", chars: "#", interrupts: true, oneLine: true,   /* ATX's; ### Heading {#id}: an anchor */
      test: r => r.match(/^(#{1,6})(?:[ \t]+(.*)|$)/),
      open(p, m) { p.closeUnmatched(); p.add(this, { level: m[1].length, text: (m[2] || "").replace(/^[ \t]*#+[ \t]*$/, "").replace(/[ \t]+#+[ \t]*$/, "") }); p.offset = p.line.length; return 2; },
      cont: () => 1,
      out(b) { const idm = b.text.match(/^(.*?)\s*\{#([\w-]+)\}\s*$/); return { t: "h", level: b.level, text: (idm ? idm[1] : b.text).trim(), ...(idm ? { id: idm[2] } : {}) }; } },
    /* setext's; under Capsule's layer a line of - is no heading: a --- divides */
    { name: "setext", layer: "commonmark", chars: "=-", interrupts: true,
      test: (r, p) => p.para && (/^=+[ \t]*$/.test(r) || !p.L.capsule && /^-+[ \t]*$/.test(r)) && { level: r[0] === "=" ? 1 : 2 } || null,
      open(p, m) {
        p.closeUnmatched();
        const b = p.tip;
        defined(b, p);
        if (!b.lines.length) { b.first = p.n; return 0; }   /* nothing but definitions above it: the line is words */
        b.rule = this; b.level = m.level; p.touch(b); p.finalize(b); p.offset = p.line.length;
        return 2;
      },
      out: b => ({ t: "h", level: b.level, text: b.lines.map(l => l.trim()).join("\n") }) },
    { name: "rule", layer: "commonmark", chars: "*_-", interrupts: true, oneLine: true,   /* a --- alone divides the text into pages, read by parse before any block */
      test: r => /^(?:(?:\*[ \t]*){3,}|(?:_[ \t]*){3,}|(?:-[ \t]*){3,})$/.test(r) || null,
      open(p) { p.closeUnmatched(); p.add(this); p.offset = p.line.length; return 2; },
      cont: () => 1, out: () => ({ t: "rule" }) },
    { name: "math", layer: "capsule", chars: "$", interrupts: true, accepts: true,   /* a line that is $$ alone, $$…$$ whole, or opens a formula, to a line ending in $$; "$$a$$ is the cost" is prose */
      test: r => /^\$\$/.test(r) && !(r.trim().slice(2).includes("$$") && !/\$\$\s*$/.test(r)) || null,
      open(p) { p.closeUnmatched(); p.toNonspace(); p.advance(2, false); p.add(this); return 2; },
      cont: () => 0,
      after(p, b) { if (/\$\$\s*$/.test(b.lines[b.lines.length - 1])) p.finalize(b); },
      out: b => ({ t: "math", tex: b.lines.join("\n").replace(/\$\$\s*$/, "").trim() }) },
    /* a table, GitHub's; Capsule's own besides: rows of | with no row of dashes, a table with no head */
    { name: "table", layer: "gfm", chars: "|", interrupts: true, accepts: true,
      test: r => r[0] === "|" || null,
      open(p) { p.closeUnmatched(); p.toNonspace(); p.add(this); return 2; },
      cont(p, b) {
        if (p.blank || p.indented) return 1;
        const r = p.line.slice(p.nextNonspace);
        if (r[0] === "|" || b.lines.length === 1 && DASHES.test(r) || b.lines.length > 1 && DASHES.test(b.lines[1].trim()) && !begins(r, false, p.L)) { p.toNonspace(); return 0; }
        return 1;
      },
      done(b, p) { b.table = tableOf(b.lines.map(l => l.trim()), p.L); },
      out: b => b.table.para ? PARAGRAPH.out(b) : { t: "table", head: b.table.head, rows: b.table.rows } },
    { name: "caption", layer: "capsule", chars: ":", interrupts: true, oneLine: true,
      test: r => /^:\s+/.test(r) || null,
      open(p) { p.closeUnmatched(); p.add(this, { text: p.line.slice(p.nextNonspace).replace(/^:\s+/, "").trim() }); p.offset = p.line.length; return 2; },
      cont: () => 1, out: b => ({ t: "caption", text: b.text }) },
    /* a picture alone on its line, with no title, is a figure; on a list item's own line it is the item's words */
    { name: "picture", layer: "capsule", chars: "!", interrupts: false, oneLine: true,
      test(r, p) {
        const t = r.trim(), n = !p.itemLine && t.startsWith("![") && marks(t, LINKS, p.L)[0];
        const braces = n && n.kind === "image" && n.from === 0 && n.title == null && t.slice(n.to).match(/^(?:\{([^{}]*)\})?\s*$/);
        return braces ? { alt: plain(t, n), url: n.url, braces: braces[1] } : null;
      },
      open(p, m) { p.closeUnmatched(); p.add(this, { m, src: p.line.trim() }); p.offset = p.line.length; return 2; },
      cont: () => 1, out: b => ({ t: "img", alt: b.m.alt, src: b.m.url, ...(b.m.braces != null ? pictureAttrs(b.m.braces, b.src) : {}) }) },
    /* an HTML block, CommonMark's seven kinds; Capsule's figures go with the sixth, which a caption ends too */
    { name: "html", layer: "commonmark", chars: "<", interrupts: true, accepts: true,
      test: (r, p) => { for (let k = 1; k <= 7; k++) if ((k === 6 && p.L.capsule ? HTML_FIGURES : HTML_OPEN[k]).test(r) && (k < 7 || !(p.para || p.lazy))) return { kind: k }; return null; },
      open(p, m) { p.closeUnmatched(); p.add(this, { kind: m.kind }); return 2; },
      cont: (p, b) => b.kind >= 6 && (p.blank || p.L.capsule && /^:\s+/.test(p.line.slice(p.nextNonspace))) ? 1 : 0,
      after(p, b) { if (b.kind <= 5 && HTML_CLOSE[b.kind].test(b.lines[b.lines.length - 1])) p.finalize(b); },
      out: b => ({ t: "html", html: b.lines.join("\n") }) },
    { name: "fence", layer: "commonmark", chars: "`~", interrupts: true, accepts: true,
      test: r => r.match(/^(?:`{3,}(?!.*`)|~{3,})/),
      open(p, m) { const offset = p.indent; p.closeUnmatched(); p.add(this, { char: m[0][0], length: m[0].length, offset }); p.toNonspace(); p.advance(m[0].length, false); return 2; },
      cont(p, b) {
        const m = p.indent <= 3 && p.line[p.nextNonspace] === b.char && p.line.slice(p.nextNonspace).match(/^(?:`{3,}|~{3,})(?=[ \t]*$)/);
        if (m && m[0].length >= b.length) { p.touch(b); p.finalize(b); return 2; }
        for (let k = b.offset; k > 0 && spaceOrTab(p.line[p.offset]); k--) p.advance(1, true);   /* as far in as its opening fence */
        return 0;
      },
      out(b) {
        const info = unescape(b.lines[0].trim()), braces = info.match(/\{([^{}]*)\}\s*$/), lang = (braces ? info.slice(0, braces.index) : info).trim().split(/\s+/)[0] || "";
        const mark = braces ? braces[1].replace(/\s+/g, "") : "", marked = /^\d+(-\d+)?(,\d+(-\d+)?)*$/.test(mark);
        if (braces && !marked) warn(`${b.char.repeat(b.length)}${info}: a listing's fence takes in braces the lines it is about, {4-5,8}; "{${braces[1]}}" is left out`);
        return { t: "code", code: b.lines.slice(1).join("\n"), lang, ...(marked ? { mark } : {}) };
      } },
    /* a list's item, CommonMark's: its first paragraph its text, a list right under it its list ({ text, list }), what
       follows its blocks ({ text, blocks }), a task { text, done } */
    { name: "list", layer: "commonmark", chars: "-*+0123456789", interrupts: true, holds: "items",
      test(r, p) {
        let m = r.match(/^[*+-]/), d;
        if (m) d = { bullet: m[0] };
        else if ((m = r.match(/^(\d{1,9})([.)])/)) && (!p.para || +m[1] === 1)) d = { start: +m[1], delim: m[2] };   /* a numbered list breaking into a paragraph begins at 1 */
        else return null;
        const after = r.slice(m[0].length);
        if (after && !spaceOrTab(after[0]) || p.para && !after.trim()) return null;   /* an empty item breaks into no paragraph */
        d.length = m[0].length;
        return d;
      },
      open(p, d) {
        const markerOffset = p.indent;
        p.toNonspace(); p.advance(d.length, true);
        const col = p.column, off = p.offset;
        do p.advance(1, true); while (p.column - col < 5 && spaceOrTab(p.line[p.offset]));
        const spaces = p.column - col;
        let padding = d.length + spaces;
        if (spaces >= 5 || spaces < 1 || p.offset >= p.line.length) { padding = d.length + 1; p.column = col; p.offset = off; if (spaceOrTab(p.line[p.offset])) p.advance(1, true); }
        p.closeUnmatched();
        const t = p.tip;
        if (t.rule !== this || t.bullet !== d.bullet || t.delim !== d.delim) p.add(this, { bullet: d.bullet, delim: d.delim, start: d.start });
        p.add(ITEM, { markerOffset, padding });
        return 1;
      },
      cont: () => 0,
      /* tight or loose, CommonMark's */
      done(b) { const apart = (a, next) => next && a.last !== next.first - 1; b.tight = !b.kids.some((it, i) => apart(it, b.kids[i + 1]) || it.kids.some((k, j) => apart(k, it.kids[j + 1]))); },
      item(it, c) {   /* an item's shape: its own alone, so that a list read a piece at a time (pageRead) is the same */
        const bs = c.convert(it.kids);
        const first = bs[0] && bs[0].t === "p" ? bs.shift() : null, text = first ? first.text : "", t = text.match(TASK);
        const item = t ? written({ text: t[2], done: t[1] !== " " }, [c.base + it.first, c.base + it.first]) : { text };
        if (bs[0] && bs[0].t === "list") { const l = bs.shift(); item.list = { ordered: l.ordered, ...(l.start != null ? { start: l.start } : {}), items: l.items }; }
        if (bs.length) item.blocks = bs;
        return item;
      },
      out(b, c) { return { t: "list", ordered: b.start != null, ...(b.start != null && b.start !== 1 ? { start: b.start } : {}), items: b.kids.map(it => this.item(it, c)) }; } },
    /* CommonMark's indented code, a listing with no language */
    { name: "indented", layer: "commonmark", chars: "", indented: true, interrupts: false, accepts: true,
      test: (r, p) => p.tip.rule !== PARAGRAPH && !p.blank || null,
      open(p) { p.advance(4, true); p.closeUnmatched(); p.add(this); return 2; },
      cont(p) {
        if (p.indent >= 4) p.advance(4, true);
        else if (p.blank) p.toNonspace();
        else return 1;
        return 0;
      },
      done(b) { let n = b.lines.length; while (n && !b.lines[n - 1].trim()) n--; b.lines.length = n; b.last = b.first + Math.max(0, n - 1); },
      out: b => ({ t: "code", code: b.lines.join("\n"), lang: "" }) },
    { name: "quote", layer: "commonmark", chars: ">", interrupts: true, holds: "blocks",
      test: r => r[0] === ">" || null,
      open(p) { p.toNonspace(); p.advance(1, false); if (spaceOrTab(p.line[p.offset])) p.advance(1, true); p.closeUnmatched(); p.add(this); return 1; },
      cont(p, b) {
        if (p.indented || p.line[p.nextNonspace] !== ">") return 1;
        p.toNonspace(); p.advance(1, false); if (spaceOrTab(p.line[p.offset])) p.advance(1, true);
        p.touch(b);
        return 0;
      },
      out: (b, c) => ({ t: "quote", blocks: c.kids() }) }
  ];
  const LIST = BLOCK_RULES.find(r => r.name === "list");
  const DASHES = /^\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/;   /* a table's row of dashes, under its head */
  const HTML_NAMES = "address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|h[1-6]|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|param|search|section|summary|table|tbody|td|tfoot|th|thead|title|tr|track|ul";
  const block6 = names => new RegExp(`^<\\/?(?:${names})(?:\\s|\\/?>|$)`, "i");
  const HTML_OPEN = [null, /^<(?:script|pre|style|textarea)(?:\s|>|$)/i, /^<!--/, /^<\?/, /^<![A-Za-z]/, /^<!\[CDATA\[/,
    block6(HTML_NAMES), new RegExp(`^(?:<${TAG_NAME}(?:${TAG_ATTR})*\\s*\\/?>|<\\/${TAG_NAME}\\s*>)\\s*$`)];
  const HTML_FIGURES = block6(HTML_NAMES + "|svg|video|img");   /* under Capsule's layer, each a figure */
  /* → { head, align, rows }, or { para: true } when its row of dashes has another number of cells than its head; a |
     inside $math$ is the cell's own under Capsule's layer */
  function tableOf(rows, L) {
    const cells = r => { const held = []; return r.replace(L.capsule ? /\$\$[\s\S]*?\$\$|\$[^$\n]+?\$|\\\|/g : /\\\|/g, m => { held.push(m === "\\|" ? "|" : m); return `\u0002${held.length - 1}\u0002`; }).replace(/^\|/, "").replace(/\|$/, "").split("|").map(c => c.trim().replace(/\u0002(\d+)\u0002/g, (x, n) => held[+n])); };
    if (rows.length > 1 && DASHES.test(rows[1])) {
      const head = cells(rows[0]), width = head.length, dashes = cells(rows[1]);
      if (dashes.length !== width) return { para: true };
      return { head, align: dashes.map(d => /^:-*:$/.test(d) ? "center" : /^:/.test(d) ? "left" : /:$/.test(d) ? "right" : ""),
        rows: rows.slice(2).map(r => { const c = cells(r).slice(0, width); while (c.length < width) c.push(""); return c; }) };
    }
    const sep = rows.findIndex(r => /^\|?\s*:?-{2,}/.test(r));
    return { head: [], align: [], rows: rows.slice(sep >= 0 ? sep + 1 : 0).map(cells) };
  }
  const HTML_CLOSE = [null, /<\/(?:script|pre|style|textarea)>/i, /-->/, /\?>/, />/, /\]\]>/];
  const ITEM = { name: "item", holds: "blocks",
    cont(p, b) {
      if (p.blank) { if (!b.kids.length) return 1; p.toNonspace(); }   /* an item begins with at most one blank line */
      else if (p.indent >= b.markerOffset + b.padding) p.advance(b.markerOffset + b.padding, true);
      else return 1;
      return 0;
    } };
  /* a line read alone, with no container around it: a list's item at any indent (another's, nested), the rest within
     three spaces */
  function begins(l, inParagraph = false, layers) {
    const r = l.trimStart(), c = r[0];
    if (c == null) return null;
    const L = lay(layers), p = { para: inParagraph, lazy: false, L }, deep = /^(?: {4}| {0,3}\t)/.test(l);
    for (const rule of L.rules) {
      if (inParagraph && !rule.interrupts || !rule.chars.includes(c) || deep && rule.name !== "list") continue;
      const match = rule.test(r, p);
      if (match) return { name: rule.name, layer: rule.layer, rule, match };
    }
    return null;
  }
  /* → the tree: { rule, kids, first, last (0-based from base), lines (a leaf's text), and each rule's own }. chunked
     (pageRead): read from its line from, the blocks read handed to its cut at a line before which nothing is left open
     or one beginning another item of a list open at the top, and ended before such a line where its stop(line, the
     list open or null) says the reading is as it was */
  function tree(lines, base, L, chunked) {
    const doc = { rule: DOCUMENT, parent: null, kids: [], open: true, first: 0, last: -1 };
    const p = {
      base, L, line: "", n: 0, offset: 0, column: 0, nextNonspace: 0, nextColumn: 0, indent: 0, indented: false, blank: false, partial: false,
      tip: doc, oldtip: doc, matched: doc, allClosed: true, para: false, lazy: false, itemLine: false,
      advance(count, columns) {   /* count characters, or columns (a tab its columns to the next stop, partly taken if need be) */
        while (count > 0 && p.offset < p.line.length) {
          if (p.line[p.offset] === "\t") {
            const toTab = 4 - (p.column % 4);
            if (columns) { p.partial = toTab > count; const n = Math.min(toTab, count); p.column += n; p.offset += p.partial ? 0 : 1; count -= n; }
            else { p.partial = false; p.column += toTab; p.offset++; count--; }
          } else { p.partial = false; p.offset++; p.column++; count--; }
        }
      },
      findNonspace() {
        let i = p.offset, cols = p.column, c;
        while ((c = p.line[i]) === " " || c === "\t") { i++; cols += c === " " ? 1 : 4 - (cols % 4); }
        p.blank = i >= p.line.length; p.nextNonspace = i; p.nextColumn = cols; p.indent = cols - p.column; p.indented = p.indent >= 4;
      },
      toNonspace() { p.offset = p.nextNonspace; p.column = p.nextColumn; p.partial = false; },
      touch(b) { for (; b !== doc; b = b.parent) b.last = p.n; },
      finalize(b) { b.open = false; if (b.rule.done) b.rule.done(b, p); p.tip = b.parent; },
      add(rule, data) {
        for (let h = p.tip.rule.holds; !(h === "items" ? rule === ITEM : h === "blocks" && rule !== ITEM); h = p.tip.rule.holds) p.finalize(p.tip);
        const b = { rule, parent: p.tip, kids: [], open: true, first: p.n, last: p.n, lines: rule.accepts ? [] : null };
        if (data) for (const k in data) b[k] = data[k];
        p.tip.kids.push(b); p.tip = b; p.touch(b);
        return b;
      },
      closeUnmatched() { if (!p.allClosed) { while (p.oldtip !== p.matched) { const up = p.oldtip.parent; p.finalize(p.oldtip); p.oldtip = up; } p.allClosed = true; } },
      text() {
        let t = p.line.slice(p.offset);
        if (p.partial) t = " ".repeat(4 - (p.column % 4)) + p.line.slice(p.offset + 1);   /* a tab partly taken: the rest of its columns as spaces */
        p.tip.lines.push(t); p.touch(p.tip);
        if (p.tip.rule.after) p.tip.rule.after(p, p.tip);
      }
    };
    let from = 0;
    if (chunked) {
      p.n = from = chunked.from;
      if (chunked.list) { const l = { rule: LIST, parent: doc, kids: [], open: true, first: from, last: from, lines: null, ...chunked.list, cont: true }; doc.kids.push(l); p.tip = l; }
    }
    const quiet = () => { const k = doc.kids[doc.kids.length - 1]; return !k || (!k.open || k.rule.oneLine) && k.rule.name !== "attr"; };
    const listOpen = () => { const k = doc.kids[doc.kids.length - 1]; return k && k.open && k.rule === LIST ? k : null; };
    /* L: a list left open, its items to upto handed over, the rest kept */
    const cut = (L, upto) => {
      const info = { s: from, list: null, cont: null, contLast: 0, kids: [], open: !!L };
      for (const k of doc.kids) {
        const its = k === L ? k.kids.slice(0, upto) : k.kids, last = k === L ? (its.length ? its[its.length - 1].last : k.first) : k.last;
        if (k.cont) { info.list = { bullet: k.bullet, delim: k.delim }; info.cont = its; info.contLast = last; }
        else if (k === L) info.kids.push({ ...k, kids: its, last });
        else { if (k.open) p.finalize(k); info.kids.push(k); }
      }
      chunked.cut(info);
      if (L) { L.kids = L.kids.slice(upto); L.cont = true; doc.kids = [L]; } else doc.kids = [];
      from = p.n;
    };
    const CHUNK = 8;   /* lines a chunk takes at least (one an item or a paragraph cost more to keep than to read again) */
    for (; p.n < lines.length; p.n++) {
      if (chunked) {
        if (quiet()) { const stop = chunked.stop(p.n, null); if (doc.kids.length && (stop || p.n - from >= CHUNK)) cut(null); if (stop) return doc; }
        else { const L = listOpen(); if (L && chunked.stop(p.n, L)) { while (p.tip !== L) p.finalize(p.tip); cut(L, L.kids.length); return doc; } }
      }
      p.line = lines[p.n]; p.offset = 0; p.column = 0; p.blank = false; p.partial = false; p.oldtip = p.tip; p.itemLine = false;
      let container = doc, done = false;
      while (container.kids.length && container.kids[container.kids.length - 1].open) {
        const b = container.kids[container.kids.length - 1];
        p.findNonspace();
        const r = b.rule.cont(p, b);
        if (r === 2) { done = true; break; }
        if (r === 1) break;
        container = b;
      }
      if (done) continue;
      p.allClosed = container === p.oldtip; p.matched = container;
      let leaf = container.rule.accepts && container.rule !== PARAGRAPH;
      while (!leaf) {
        p.findNonspace();
        const c = p.line[p.nextNonspace];
        if (!p.indented && !L.starts.has(c)) { p.toNonspace(); break; }
        p.para = container.rule === PARAGRAPH; p.lazy = !p.allClosed && !p.blank && p.tip.rule === PARAGRAPH;
        const r = p.line.slice(p.nextNonspace);
        let res = 0;
        for (const rule of L.rules) {
          if ((p.indented ? !rule.indented : !rule.chars.includes(c)) || !rule.interrupts && (p.para || p.lazy)) continue;
          const m = rule.test(r, p);
          if (m && (res = rule.open(p, m, container))) break;
        }
        if (!res) { p.toNonspace(); break; }
        container = p.tip;
        if (container.rule === ITEM) p.itemLine = true;
        if (res === 2) leaf = true;
      }
      if (!p.allClosed && !p.blank && p.tip.rule === PARAGRAPH) { p.text(); LAZY.push(base + p.n); }
      else {
        p.closeUnmatched();
        if (container.rule.accepts) p.text();
        else if (p.offset < p.line.length && !p.blank) { p.add(PARAGRAPH); p.toNonspace(); p.text(); }
      }
      if (chunked && p.n - from >= CHUNK) { const L = listOpen(); if (L && L.kids.length > 1 && L.kids[L.kids.length - 1].first === p.n) cut(L, L.kids.length - 1); }
    }
    while (p.tip !== doc) p.finalize(p.tip);
    if (chunked && doc.kids.length) cut(null);
    return doc;
  }
  const shapes = (list, base) => attach(list.filter(b => !b.gone).map(b => written(b.rule.out(b, { kids: () => shapes(b.kids, base), convert: l => shapes(l, base), base }), [base + b.first, base + b.last])));
  function blocks(lines, base = 0) { return shapes(tree(lines, base, lay()).kids, base); }

  /* ---------- a text read again after an edit (after Lezer's fragments) ----------
     A page's blocks are kept as chunks, each read between two lines where the reading can be taken up again: { s, its
     first line in the page; shapes, the blocks begun in it; cont, the items of a list begun before it, and contEnd, that
     list's last line so far; list, that list's mark; open, a list left open at its end; defs, the link definitions read
     in it, with their lines; lazy, its lazy lines }. A chunk taken whole says its definitions and lazy lines again
     (replay), so the document's are as a whole reading leaves them. */
  let DEFS = [];   /* the definitions read, in order: [definition, its lines] (define) */
  const moved = (x, d) => {   /* shapes cloned d lines further on (at, which is not enumerable, with them) */
    if (Array.isArray(x)) return x.map(y => moved(y, d));
    if (!x || typeof x !== "object") return x;
    const o = {};
    for (const k in x) o[k] = moved(x[k], d);
    return x.at ? written(o, [x.at[0] + d, x.at[1] + d]) : o;
  };
  const shifted = (c, ds, d) => d ? { ...c, s: c.s + ds, shapes: moved(c.shapes, d), cont: c.cont && moved(c.cont, d), contEnd: c.contEnd + d,
    defs: c.defs.map(([x, at]) => [x, [at[0] + d, at[1] + d]]), lazy: c.lazy.map(n => n + d) } : c;
  const NONE = Object.freeze([]);
  const replay = c => { c.defs.forEach(([x, at]) => define(x, at)); for (const n of c.lazy) LAZY.push(n); };
  const columns = l => { let c = 0; for (const ch of l) { if (ch === " ") c++; else if (ch === "\t") c += 4 - c % 4; else break; } return c; };
  function assemble(chunks) {
    const out = [];
    let open = null;
    const close = () => { if (open) { out[open.k] = written({ ...open.shape, items: open.items }, [open.shape.at[0], open.end]); open = null; } };
    for (const c of chunks) {
      if (c.cont && open) { for (const it of c.cont) open.items.push(it); open.end = c.contEnd; if (!c.open || c.shapes.length) close(); }
      for (const b of c.shapes) out.push(b);
      if (c.open && c.shapes.length) { const l = out[out.length - 1]; open = { k: out.length - 1, shape: l, items: l.items.slice(), end: l.at[1] }; }
    }
    close();
    return out;
  }
  /* a page's lines (its body: pl, from line b0 of the text, its rule at first and the next at end) → its memo
     { first, b0, end, n, chunks, read: the lines of the page read, [from, to), when any were }; old: what the last
     reading was and where the edit is (parse) */
  function pageRead(pl, first, b0, end, old) {
    const n = pl.length, chunks = [], take = c => { replay(c); chunks.push(c); };
    const was = old ? old.pages : [], find = (f, b, e, k) => was.find(m => m.first === f && m.b0 === b && m.end === e && m.n === k);
    let m, from = 0, list = null, stop = () => false, rest = -1, upto = n;
    if (old && end <= old.a && (m = find(first, b0, end, n))) { m.chunks.forEach(take); return { first, b0, end, n, chunks }; }
    if (old && first >= old.b + old.d && (m = find(first - old.d, b0 - old.d, end - old.d, n))) { m.chunks.forEach(c => take(shifted(c, 0, old.d))); return { first, b0, end, n, chunks }; }
    if (old && b0 <= old.a && (m = was.find(x => x.first === first && x.b0 === b0 && x.end + old.d === end && old.b <= x.end))) {
      const a = old.a - b0, d = old.d, after = old.b - b0 + d;
      /* inside a list, only from a line before the edit: the edited line itself may no longer begin an item */
      let k = 0; while (k + 1 < m.chunks.length && m.chunks[k + 1].s <= a) k++;
      while (k > 0 && m.chunks[k].cont && m.chunks[k].s >= a) k--;
      m.chunks.slice(0, k).forEach(take);
      if (m.chunks.length) { from = m.chunks[k].s; list = m.chunks[k].cont ? m.chunks[k].list : null; }
      /* to where a chunk began as far after the edit, the reading there as it was */
      const starts = new Map(m.chunks.map((c, j) => [c.s, j]));
      if (m.n + d === n) stop = (s, L) => {
        if (s < after || !starts.has(s - d)) return false;
        const j = starts.get(s - d), c = m.chunks[j];
        if (L ? !c.cont || c.list.bullet !== L.bullet || c.list.delim !== L.delim || !L.kids.length || columns(pl[s]) >= L.kids[L.kids.length - 1].markerOffset + L.kids[L.kids.length - 1].padding : c.cont) return false;
        rest = j; upto = s;
        return true;
      };
    }
    let d0 = DEFS.length, l0 = LAZY.length;
    const own = { convert: l => shapes(l, b0), base: b0 };
    tree(pl, b0, lay(), { from, list, stop, cut(info) {
      chunks.push({ s: info.s, list: info.list, cont: info.cont && info.cont.map(it => LIST.item(it, own)), contEnd: b0 + info.contLast, shapes: info.kids.length ? shapes(info.kids, b0) : NONE,
        open: info.open, defs: d0 < DEFS.length ? DEFS.slice(d0) : NONE, lazy: l0 < LAZY.length ? LAZY.slice(l0) : NONE });
      d0 = DEFS.length; l0 = LAZY.length;
    } });
    if (rest >= 0) m.chunks.slice(rest).forEach(c => take(shifted(c, old.d, old.d)));
    return { first, b0, end, n, chunks, read: [from, upto] };
  }
  /* braces after a picture are the picture's, as Pandoc writes them; height= is in the page's px, points on a poster */
  function pictureAttrs(raw, src) {
    const a = { opts: [] };
    (raw.match(/[\w.#-]+=(?:"[^"]*"|'[^']*'|\S+)|\S+/g) || []).forEach(t => {
      const word = t.replace(/^\./, "");
      if (t.startsWith("#") && !t.includes("=")) a.id = t.slice(1);
      else if (word in OPTIONS) a.opts.push(word);
      else if (/^height=\d+(\.\d+)?(px)?$/.test(t)) a.height = parseFloat(t.slice(7));
      else warn(`${src}: "${t}" is not an attribute a picture takes; it takes height=, #id and an option (${Object.keys(OPTIONS).join(", ")})`);
    });
    return { ...(a.id ? { id: a.id } : {}), ...(a.height ? { height: a.height } : {}), ...(a.opts.length ? { opts: a.opts } : {}) };
  }
  /* braces on a line of their own belong to the block after them */
  function attach(bs) {
    const OPTS = OPTIONS, out = []; let held = null;
    bs.forEach(b => {
      if (b.t === "attr") { if (held) warn(`${held.src}: these braces have no block after them`); held = b; return; }
      if (held) {
        const a = { opts: [] };
        (held.raw.match(/[\w.#-]+=(?:"[^"]*"|'[^']*'|\S+)|\S+/g) || []).forEach(t => {
          if (t.startsWith("#") && !t.includes("=")) a.id = t.slice(1);
          else if (t in OPTS) a.opts.push(t);
          else if (/^mark=/.test(t) && b.t === "code") {   /* the older spelling of a listing's lines */
            a.mark = t.slice(5).replace(/^["']|["']$/g, "");
            said("mark", `{${t}} before a listing is written on its fence since 2026-11-07, \`\`\`${b.lang || ""} {${a.mark}}; it is read as one`);
          }
          else warn(`${held.src}: "${t}" is not an attribute a block takes; it takes #id, an option (${Object.keys(OPTS).join(", ")}) and, on a listing, mark=`);
        });
        if (b.t === "div") { if (a.id && b.attrs.id == null) b.attrs.id = a.id; a.opts.forEach(o => { if (!b.opts.includes(o)) b.opts.push(o); }); }
        else if (b.t === "h") { if (a.id && !b.id) b.id = a.id; }
        else b.own = a;
        if (b.at && held.at) b.at = [held.at[0], b.at[1]];   /* the braces' line is the block's too */
        held = null;
      }
      out.push(b);
    });
    if (held) warn(`${held.src}: these braces have no block after them`);
    return out;
  }
  function parseAttrs(s) {
    /* "column" | "{.component name=x budget=3}" | "{.column flat}" → { cls, attrs, opts }; a bare word after the
       first is an option (flat), as is a class from the option list */
    const r = { cls: [], attrs: {}, opts: [] };
    const OPTS = OPTIONS;
    const inner = s.startsWith("{") ? s.slice(1, -1) : s;
    const toks = inner.match(/[\w.#-]+=(?:"[^"]*"|'[^']*'|\S+)|\S+/g) || [];   /* a value may be quoted, with spaces: at="#id right 0 24" */
    toks.forEach((tok, i) => {
      if (tok.startsWith(".")) { const c = tok.slice(1); if (c in OPTS) r.opts.push(c); else r.cls.push(c); }
      else if (tok.startsWith("#")) r.attrs.id = tok.slice(1);
      else if (tok.includes("=")) { const i = tok.indexOf("="); let v = tok.slice(i + 1); if (/^["']/.test(v)) v = v.slice(1, -1); r.attrs[tok.slice(0, i)] = /^["']/.test(tok.slice(i + 1)) ? v : scalar(v); }
      else if (i === 0 && !s.startsWith("{")) r.cls.push(tok);
      else if (tok in OPTS) r.opts.push(tok);
      else r.cls.push(tok);
    });
    return r;
  }

  /* ---------- blocks → a column: objects, each with a kind, top to bottom ---------- */
  /* the words of a paragraph, a heading or a list's item, drawn, unless the reader draws them itself (body, words) */
  let WORDS = true;
  const words = t => WORDS ? inline(t) : t;
  const worded = f => { const was = WORDS; WORDS = true; try { return f(); } finally { WORDS = was; } };
  function toColumn(bs, hint, attrs, opts, at) {
    /* hint: the fence's class (component, a data kind), attrs: its key=values, opts: its options (flat, …), at: the fence's lines */
    const objects = [];
    const last = () => objects[objects.length - 1];
    if (hint === "component") { const { name, ...params } = attrs || {}; objects.push(written({ kind: "component", name, params: Object.keys(params).length ? params : undefined }, at)); }
    bs.forEach(b => {
      const n0 = objects.length;
      place(b);
      objects.slice(n0).forEach(o => written(o, b.at));   /* an object is written where its block is; a fence's objects keep their own lines */
      if (b.own && objects.length > n0) { const o = objects[n0]; if (b.own.id) o.id = b.own.id; if (b.own.opts.length) o.opts = [...new Set([...(o.opts || []), ...b.own.opts])]; if (b.own.mark) o.mark = b.own.mark; }
    });
    function place(b) {
      if (b.t === "div" && b.cls[0] === "card") objects.push(card(b));
      else if (b.t === "div" && b.cls[0] === "logos") objects.push(logos(b));
      else if (b.t === "div" && b.cls[0] === "component") objects.push(...toColumn(b.blocks, "component", b.attrs, b.opts, b.at).blocks);
      else if (b.t === "div") objects.push(...toColumn(b.blocks, b.cls[0], b.attrs, b.opts, b.at).blocks);
      else if (b.t === "code" && hint && DATA_KINDS.includes(hint)) objects.push({ kind: hint, ...yaml(b.code.split("\n")) });
      else if (b.t === "code") objects.push({ kind: "code", text: b.code, ...(b.lang ? { lang: b.lang } : {}), ...(b.mark ? { mark: b.mark } : {}) });
      else if (b.t === "caption") { const o = last(); if (o && o.kind !== "heading" && o.kind !== "paragraph") { o.caption = (o.caption ? o.caption + "<br>" : "") + inline(b.text); if (o.at && b.at) o.at = [o.at[0], Math.max(o.at[1], b.at[1])]; } else objects.push({ kind: "paragraph", body: words(b.text) }); }
      else if (b.t === "h") objects.push({ kind: "heading", text: words(b.text), level: b.level, ...(b.id ? { id: b.id } : {}) });
      else if (b.t === "p") objects.push({ kind: "paragraph", body: words(b.text) });
      else if (b.t === "list") objects.push({ kind: "list", ...listMark(b), items: listItems(b.items) });
      else if (b.t === "quote") objects.push({ kind: "quote", blocks: toColumn(b.blocks, null, {}, []).blocks });
      else if (b.t === "math") objects.push({ kind: "formula", latex: b.tex });
      else if (b.t === "table") objects.push({ kind: "table", head: b.head.map(inline), rows: b.rows.map(r => r.map(inline)) });
      else if (b.t === "img") objects.push({ kind: "figure", src: src(b.src), alt: b.alt, ...(b.height ? { height: b.height } : {}), ...(b.id ? { id: b.id } : {}), ...(b.opts ? { opts: [...b.opts] } : {}) });
      else if (b.t === "html" && /^\s*<svg/i.test(b.html)) objects.push({ kind: "figure", svg: b.html });
      else if (b.t === "html") objects.push(Object.defineProperty({ kind: "paragraph", body: b.html }, "html", { value: true }));   /* html kept off its fields, as at is */
      else if (b.t === "rule") warn(`a rule (*** or ___) stands between a note's thoughts; in a page, a card or a quote it is left out`);
    }
    if (opts && opts.length) objects.forEach(o => { o.opts = [...new Set([...(o.opts || []), ...opts])]; });
    return { blocks: objects, ...(opts && opts.length ? { opts } : {}) };
  }
  /* a list's items: a string each, or { text, list }, { text, done } or { text, blocks } */
  const listItems = items => items.map(it => it.list || it.blocks || "done" in it ? written({ text: words(it.text), ...("done" in it ? { done: it.done } : {}), ...(it.list ? { list: { ...listMark(it.list), items: listItems(it.list.items) } } : {}), ...(it.blocks ? { blocks: toColumn(it.blocks, null, {}, []).blocks } : {}) }, it.at) : words(it.text));
  const listMark = l => l.ordered ? { ordered: true, ...(l.start != null ? { start: l.start } : {}) } : {};
  const logos = b => {
    const pictures = [];
    b.blocks.forEach(x => { if (x.t === "img") pictures.push({ src: src(x.src), alt: x.alt, ...(x.height ? { height: x.height } : {}), ...(x.opts ? { opts: [...x.opts] } : {}) }); else warn(`a logos block holds pictures, one a line: ${x.t === "p" ? `"${x.text.slice(0, 40)}"` : "a " + x.t} is not one, and is left out`); });
    return written({ kind: "logos", ...(b.attrs.id ? { id: b.attrs.id } : {}), pictures }, b.at);
  };
  const card = b => written({ kind: "card", ...(b.attrs.id ? { id: b.attrs.id } : {}), ...(b.attrs.tone ? { tone: String(b.attrs.tone) } : {}), ...(b.opts.length ? { opts: b.opts } : {}), blocks: worded(() => toColumn(b.blocks, null, {}, []).blocks) }, b.at);
  const paras = bs => bs.filter(b => b.t === "p").map(b => inline(b.text)).join("<br>");
  /* a page's presenter notes hold what makes a cue findable while speaking: paragraphs and lists */
  const cues = bs => {
    const list = l => `<${l.ordered ? "ol" : "ul"}${l.ordered && l.start != null && l.start !== 1 ? ` start="${l.start}"` : ""}>${l.items.map(it =>
      `<li${"done" in it ? ` class="task${it.done ? " done" : ""}"` : ""}>${inline(it.text)}${it.list ? list(it.list) : ""}${it.blocks ? run(it.blocks) : ""}</li>`).join("")}</${l.ordered ? "ol" : "ul"}>`;
    const run = some => some.map(b => {
      if (b.t === "p") return `<p>${inline(b.text)}</p>`;
      if (b.t === "list") return list(b);
      warn(`a page's notes hold paragraphs and lists: ${b.t === "h" ? `the heading "${String(b.text).slice(0, 40)}"` : `a ${b.t === "img" ? "picture" : b.t}`} is left out`);
      return "";
    }).join("");
    return run(bs);
  };
  /* a definition's body (a term's card): paragraphs, lists, math and headings as one html run */
  const rich = bs => bs.map(b => b.t === "p" ? `<p>${inline(b.text)}</p>` : b.t === "h" ? `<p class="label">${inline(b.text)}</p>` : b.t === "list" ? `<${b.ordered ? "ol" : "ul"} class="list"${b.start != null ? ` start="${b.start}"` : ""}>${b.items.map(i => `<li>${inline(i.text)}</li>`).join("")}</${b.ordered ? "ol" : "ul"}>` : b.t === "math" ? `<div class="formula">$$ ${b.tex} $$</div>` : b.t === "caption" ? `<p class="caption">${inline(b.text)}</p>` : "").join("");

  /* ---------- a body: a page's blocks → rows of columns ----------
     loose text inside a row is dropped; k, an object's place in objs, is what its element carries for the Editor */
  function body(bs, take = () => false, opts = {}) {
    const was = WORDS;
    WORDS = opts.words !== false;
    try { return rowsOf(bs, take); } finally { WORDS = was; }
  }
  function rowsOf(bs, take) {
    const rows = [];
    let loose = [];
    const flush = () => { if (loose.length) rows.push({ columns: [toColumn(loose, null, {})] }); loose = []; };
    const columnOf = b => {
      if (b.cls[0] === "region") { b.cls[0] = "column"; if (!oldWord) warn(`::: region is written ::: column since 2026-09-22 (a row of columns); it is read as one`); oldWord = true; }
      const cls = b.cls[0];
      const rg = cls === "card" ? { blocks: [card(b)] } : cls === "logos" ? { blocks: [logos(b)] }
        : cls === "component" && b.cls.includes("card") ? { blocks: [written({ kind: "card", blocks: worded(() => toColumn(b.blocks, "component", b.attrs, b.opts, b.at).blocks) }, b.at)] }   /* ::: {.component name=x card}: the component in a card */
        : toColumn(b.blocks, cls, b.attrs, b.opts, b.at);
      if (b.attrs.w != null) rg.w = +b.attrs.w;   /* w=2: the column's share of its row's width */
      if (b.opts.length && !rg.opts) rg.opts = b.opts;
      return rg;
    };
    bs.forEach(b => {
      if (take(b)) return;
      if (b.t !== "div") { loose.push(b); return; }
      flush();
      if (b.cls[0] === "row") rows.push({ columns: b.blocks.filter(c => c.t === "div" && !take(c)).map(columnOf), ...(b.opts.length ? { opts: b.opts } : {}) });
      else { const rg = columnOf(b); rows.push({ columns: [rg], ...(rg.opts && rg.opts.includes("foot") ? { opts: ["foot"] } : {}) }); }   /* its foot option is the row's */
    });
    flush();
    const objs = [], walk = list => (list || []).forEach(o => { Object.defineProperty(o, "k", { value: objs.length, writable: true }); objs.push(o); if (o.kind === "card") walk(o.blocks); });
    rows.forEach(r => r.columns.forEach(g => walk(g.blocks)));
    return { rows, objs };
  }

  /* ---------- the file: the document's block, its zone, then the pages ---------- */
  /* a picture's path is read against its document's own address, as Pandoc and every Markdown reader read it; the
     answer is the path from the app's root, which the page it is drawn in reads it against.
       LANGUAGE.src(src, base)   base: the document's address (a path or a URL); parse sets it for its own figures */
  let BASE = null;
  /* the document's link reference definitions, the first for a label winning: LINKS by labelKey, DEFINED their lines.
     inline's cache knows a text by its table (stamp: the same table, the same number) */
  let LINKS = Object.create(null), DEFINED = [], LAZY = [], stamped = null;   /* LAZY: the lines read as a paragraph's lazy continuation (blocks), for a note written live */
  const STAMPS = new Map();
  const define = (d, at) => { const k = labelKey(d.label); if (!(k in LINKS)) { LINKS[k] = d.title == null ? { url: d.url } : { url: d.url, title: d.title }; stamped = null; } DEFINED.push(at); DEFS.push([d, at]); };
  const stamp = () => {
    if (stamped == null) { const j = JSON.stringify(LINKS); if (j === "{}") stamped = ""; else { if (!STAMPS.has(j)) STAMPS.set(j, `${STAMPS.size + 1}\u0002`); stamped = STAMPS.get(j); } }
    return stamped;
  };
  function src(s, base = BASE) {
    if (!s || !base || /^([a-z][\w+.-]*:|\/|#)/i.test(s)) return s;
    try {   /* in a page, against the page's address; outside one (the parser's record, in node), a full address alone */
      const page = typeof location !== "undefined" ? location.href : null;
      const at = new URL(s, page ? new URL(base, page) : new URL(base)).href, root = page && new URL(".", page).href;
      return root && at.startsWith(root) ? at.slice(root.length) : at;
    } catch (e) { return s; }
  }
  /* the lines read, [from, to): after an edit, those of the pages read (a note written live redraws from them) */
  const spanOf = (read, old, n) => {
    if (!old) return [0, n];
    let lo = n, hi = 0;
    for (const r of read) if (r.read && r.read[1] > r.read[0]) { lo = Math.min(lo, r.b0 + r.read[0]); hi = Math.max(hi, r.b0 + r.read[1]); }
    return hi > lo ? [lo, hi] : [n, n];
  };
  /* parse(text, opts): the text read whole, or, given the reading of the text before an edit (opts.last: what parse
     gave, with the same opts), read again only where the edit reaches (pageRead): the same reading either way */
  function parse(text, opts = {}) {
    DATA_KINDS = opts.dataKinds || []; KIND = opts.kind || "document"; oldWord = false; oldSaid = new Set(); BASE = opts.path || null;
    LINKS = Object.create(null); DEFINED = []; LAZY = []; DEFS = []; stamped = "";
    if (text.includes("\r")) text = text.replace(/\r\n?/g, "\n");
    const lines = text.split("\n");
    /* the edit, from the lines: the old text's [a, b) are the new one's [a, b + d) */
    const key = JSON.stringify([KIND, !!opts.prose, BASE, opts.fields || null, DATA_KINDS]), was = opts.last && opts.last.memo;
    let old = null;
    if (was && was.key === key) {
      const o = was.lines, top = Math.min(o.length, lines.length);
      let a = 0, s = 0;
      while (a < top && o[a] === lines[a]) a++;
      while (s < top - a && o[o.length - 1 - s] === lines[lines.length - 1 - s]) s++;
      old = { pages: was.pages, a, b: o.length - s, d: lines.length - o.length };
    }
    let i = 0;
    const skipBlank = () => { while (i < lines.length && !lines[i].trim()) i++; };
    /* a --- inside a code fence is the listing's text, not a rule */
    const fenced = []; { let open = null; lines.forEach((l, n) => { const m = l.match(FENCE); if (open) { fenced[n] = true; if (closes(m, open)) open = null; } else if (m) { open = m[1]; fenced[n] = true; } }); }
    const rule = n => n < lines.length && !fenced[n] && /^ {0,3}---[ \t]*$/.test(lines[n]);   /* within three spaces of its margin, as CommonMark places a block: four in, it is code or words */
    /* a text ending in a line's end has no line after it, though it is counted, as an editor shows it */
    const own = (some, end) => end === lines.length && text.endsWith("\n") ? some.slice(0, -1) : some;
    const readYaml = () => { const buf = []; while (i < lines.length && !rule(i)) { buf.push(lines[i]); i++; } i++; return yaml(buf); };
    /* a page's block touches its rule and is all YAML to the next ---, so a page whose content is "a: b" is written by
       leaving a blank line. Text under the rule that begins with a known field but is no block is body, and warns */
    const YAMLISH = l => /^[\w.-]+:(\s|$)/.test(l) || /^-\s/.test(l) || /^\s+\S/.test(l);
    const FIELDS = () => new Set(["type", "id", ...(opts.fields || [])]);   /* the fields a page's block may begin with: the reader's (a deck's page types, a poster's window) */
    const looksYaml = () => {
      if (i >= lines.length) return false;
      if (!lines[i].trim()) {   /* settings left under a blank line are the habit of other tools, so say so */
        let j = i; while (j < lines.length && !lines[j].trim()) j++;
        const k = j < lines.length && (lines[j].match(/^([\w.-]+):(\s|$)/) || [])[1];
        if (k && FIELDS().has(k)) { let e = j; while (e < lines.length && lines[e].trim() && !rule(e) && YAMLISH(lines[e])) e++; if (rule(e)) warn(`line ${j + 1}: "${k}:" begins what reads as a page's block, but a blank line separates it from its rule; a block touches its rule, so it is read as body`); }
        return false;
      }
      const key = (lines[i].match(/^([\w.-]+):(\s|$)/) || [])[1];
      if (!key) return false;
      const miss = (j, why) => { if (FIELDS().has(key)) warn(`line ${j + 1}: the text under the rule at line ${i} begins "${key}:" like a page's block, but ${why}; it is read as body`); return false; };
      for (let j = i; j < lines.length; j++) {
        const l = lines[j];
        if (rule(j)) return true;
        if (!l.trim()) return miss(j, lines.slice(j).some((x, k) => rule(j + k)) ? "a blank line comes before its closing ---" : "it has no closing ---");
        if (!YAMLISH(l)) return miss(j, "this line is not YAML");
      }
      return miss(lines.length - 1, "it has no closing ---");
    };
    let meta = {};
    skipBlank();
    if (rule(i)) { i++; meta = readYaml(); }
    /* the zone, between the document's block and the first page rule: its definition blocks are the glossary */
    meta.definitions = {};
    let glossary = [];
    const zone = []; { let j = i; while (j < lines.length && !rule(j)) { zone.push(lines[j]); j++; }
      /* in notes, a zone beginning otherwise than a block of colons, braces or a link's definition is a first page */
      const head = zone.find(l => l.trim()), zb = head != null && (!opts.prose || /^ {0,3}[:[{]/.test(head)) ? blocks(own(zone, j)) : [], stray = zb.filter(b => !(b.t === "div" && b.cls[0] === "definition"));
      if (zb.length && !stray.length) {   /* drawn once every page is read: a [label] in it may be defined in one */
        i = j;
        glossary = zb;
      } else if (stray.length && !opts.prose) {
        const b = stray[0], what = b.t === "div" ? "::: " + (b.cls[0] || "block") : b.t === "h" ? "heading" : b.t === "p" ? "paragraph" : b.t;
        warn(`before the first page: a ${what} ("${(b.text || (b.blocks && b.blocks[0] && b.blocks[0].text) || b.tex || "").slice(0, 40)}") belongs to no page; the ${KIND}'s zone holds its definition blocks, and a page begins at the first ---. It is read as a page without a rule`);
      }
    }
    const pages = [], ranges = [], heads = [], read = [];   /* heads[i]: its rule's line and its block's closing rule (-1: no block) */
    while (i < lines.length) {
      skipBlank();
      if (i >= lines.length) break;
      const first = i;
      const ruled = rule(i);
      if (ruled) i++;
      let fields = {}, close = -1;
      if (ruled && looksYaml()) { fields = readYaml(); close = i - 1; }
      const rest = [], b0 = i;
      while (i < lines.length && !rule(i)) { rest.push(lines[i]); i++; }
      if (Object.keys(fields).length || rest.some(l => l.trim()) || opts.prose && ruled) {   /* in notes, a rule with nothing after it is still one */
        /* type: main night: the type word, then options */
        const words = String(fields.type || "").trim().split(/\s+/);
        const r = pageRead(own(rest, i), first, b0, i, old);
        read.push(r);
        pages.push({ fields, type: words[0] || null, opts: words.slice(1).filter(w => w in OPTIONS), blocks: assemble(r.chunks) });
        ranges.push([first, i - 1]); heads.push({ rule: ruled ? first : -1, close });
      }
    }
    /* a definition read otherwise than before (one written, changed or taken away) may change how what comes after it,
       kept, would read: then the text is read whole */
    const def = ([x]) => `${labelKey(x.label)}\u0001${x.url}\u0001${x.title}`;
    if (old && (DEFS.length !== was.defs.length || DEFS.some((x, k) => def(x) !== def(was.defs[k])))) return parse(text, { ...opts, last: null });
    glossary.forEach(b => { const name = b.attrs.name || b.attrs.id; if (name) meta.definitions[name] = rich(b.blocks); else warn(`a definition block before the first page has no name=`); });
    return Object.defineProperty({ meta, pages, source: text, lines: ranges, heads, links: LINKS, defined: DEFINED, lazy: LAZY },
      "memo", { value: { key, lines, pages: read, defs: DEFS, span: spanOf(read, old, lines.length) } });   /* what the next reading after an edit starts from (opts.last) */
  }

  /* ---------- a text by itself, in some layers ----------
     html() is what the CommonMark spec's examples are checked against (tools/commonmark.sh) */
  function read(text, opts = {}) {
    const L = lay(opts.layers || ["commonmark", "gfm"]);
    LINKS = Object.create(null); DEFINED = []; LAZY = []; DEFS = []; stamped = ""; BASE = opts.path || null; KIND = "text"; oldSaid = new Set();
    text = text.replace(/\r\n?/g, "\n").replace(/\0/g, "\uFFFD");
    const lines = text.split("\n");
    if (text.endsWith("\n")) lines.pop();   /* the line's end ends the last line: there is none after it */
    return { blocks: tree(lines, 0, L).kids, links: LINKS, defined: DEFINED, lazy: LAZY, layers: L };
  }
  function html(text, opts = {}) {
    const { blocks: top, links, layers: L } = read(text, opts);
    const esc = t => String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    const words = t => t.replace(/&(?!#\d{1,7};|#[xX][0-9a-fA-F]{1,6};|[A-Za-z][A-Za-z0-9]{1,31};)/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    const raw = t => L.gfm ? t.replace(/<(\/?)(title|textarea|style|xmp|iframe|noembed|noframes|script|plaintext)(?=[\s\/>]|$)/gi, "&lt;$1$2") : t;   /* GitHub's filter of raw HTML */
    const inl = s => {
      const run = (list, from, to) => { let out = "", at = from; for (const n of list) { out += words(s.slice(at, n.from)) + draw(n); at = n.to; } return out + words(s.slice(at, to)); };
      const draw = n => {
        if (n.kind === "code") return `<code>${esc(n.text)}</code>`;
        if (n.kind === "break") return "<br />\n";
        if (n.kind === "escape") return esc(n.text);
        if (n.kind === "html") return raw(s.slice(n.from, n.to));
        if (n.kind === "math" || n.kind === "cite") return words(s.slice(n.from, n.to));
        if (n.kind === "image") return `<img src="${esc(address(n.url))}" alt="${words(plain(s, n)).replace(/"/g, "&quot;")}"${n.title != null ? ` title="${esc(n.title)}"` : ""} />`;
        const body = run(n.children, n.content[0], n.content[1]);
        if (n.kind === "link") return `<a href="${esc(address(n.url))}"${n.title != null ? ` title="${esc(n.title)}"` : ""}>${body}</a>`;
        if (n.kind === "span") return `<span class="${esc(n.attrs.classes.join(" "))}">${body}</span>`;
        return `<${{ bold: "strong", italic: "em", strike: "del", highlight: "mark" }[n.kind]}>${body}</${{ bold: "strong", italic: "em", strike: "del", highlight: "mark" }[n.kind]}>`;
      };
      return run(marks(s, links, L), 0, s.length);
    };
    const para = b => b.lines.map((l, i, all) => i < all.length - 1 ? l.trimStart() : l.trim()).join("\n");
    const block = (b, tight) => {
      const kids = (list, t) => list.filter(k => !k.gone).map(k => block(k, t)).join("");
      switch (b.rule.name) {
        case "paragraph": return tight ? inl(para(b)) : `<p>${inl(para(b))}</p>\n`;
        case "heading": return `<h${b.level}>${inl(b.text.trim())}</h${b.level}>\n`;
        case "setext": return `<h${b.level}>${inl(b.lines.map(l => l.trim()).join("\n"))}</h${b.level}>\n`;
        case "rule": return "<hr />\n";
        case "fence": { const lang = unescape(b.lines[0].trim()).split(/\s+/)[0]; return `<pre><code${lang ? ` class="language-${esc(lang)}"` : ""}>${esc(b.lines.slice(1).map(l => l + "\n").join(""))}</code></pre>\n`; }
        case "indented": return `<pre><code>${esc(b.lines.map(l => l + "\n").join(""))}</code></pre>\n`;
        case "html": return raw(b.lines.join("\n")) + "\n";
        case "quote": return `<blockquote>\n${kids(b.kids, false)}</blockquote>\n`;
        case "list": {
          const tag = b.start != null ? "ol" : "ul";
          return `<${tag}${b.start != null && b.start !== 1 ? ` start="${b.start}"` : ""}>\n${b.kids.map(it => {
            let inner = kids(it.kids, b.tight);
            const first = it.kids[0], task = L.gfm && first && first.rule === PARAGRAPH && !first.gone && /^\[[ xX]\](?:[ \t]|$)/.test(first.lines[0].trimStart());
            if (task) { const done = !/^\[ \]/.test(first.lines[0].trimStart()), rest = { ...first, lines: [first.lines[0].trimStart().slice(3), ...first.lines.slice(1)] }; inner = `<input ${done ? 'checked="" ' : ""}disabled="" type="checkbox"> ` + (b.tight ? inl(para(rest)) : `<p>${inl(para(rest))}</p>\n`) + kids(it.kids.slice(1), b.tight); }
            return `<li>${inner}</li>\n`;
          }).join("")}</${tag}>\n`;
        }
        case "table": {
          const t = b.table;
          if (t.para) return `<p>${inl(para(b))}</p>\n`;
          const row = (cells, tag) => `<tr>\n${cells.map((c, i) => `<${tag}${t.align[i] ? ` align="${t.align[i]}"` : ""}>${inl(c)}</${tag}>\n`).join("")}</tr>\n`;
          return `<table>\n${t.head.length ? `<thead>\n${row(t.head, "th")}</thead>\n` : ""}${t.rows.length ? `<tbody>\n${t.rows.map(r => row(r, "td")).join("")}</tbody>\n` : ""}</table>\n`;
        }
        case "div": return `<div class="${esc(parseAttrs(b.head).cls.join(" "))}">\n${kids(b.kids, false)}</div>\n`;
        case "math": return `<p>$$${esc(b.lines.join("\n").replace(/\$\$\s*$/, "").trim())}$$</p>\n`;
        case "caption": return `<p>${inl(b.text)}</p>\n`;
        case "picture": return `<p><img src="${esc(address(b.m.url))}" alt="${esc(b.m.alt)}" /></p>\n`;
        default: return "";
      }
    };
    return top.filter(b => !b.gone).map(b => block(b, false)).join("");
  }

  return { parse, read, html, body, inline, marks, paras, rich, cues, yaml, src, begins, layers: LAYERS, blockRules: BLOCK_RULES.map(r => ({ name: r.name, layer: r.layer })), tones: TONES };
})();
