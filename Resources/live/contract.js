/* the contract between a document and a theme: what an object on a page or a poster's sheet is, where a theme says how
   each is drawn, and how its CSS is put in the document. The deck's page types are Slides' (page-types.js).

   A theme registers:  CONTENT.register(kind, { render(block, ctx), css?, mount?(el, block, ctx) })  (as it loads: THEMES)
   A layout asks:      CONTENT.render(block, ctx) per object, and at mount CONTENT.mount(block, el, ctx) with
                       the column's element (a mount finds its own objects inside it); ctx.theme names the theme
   A program brings:   CONTENT.commands(desk)

   COMPONENTS: a deck's interactive elements, each in components/<name>.js, loaded when a block names it (or the meta's
   components: lists it, first), which registers:
     COMPONENTS.register(name, { css?, example?, render(params, ctx) → html, mount?(el, params, ctx) })
   example: the parameters a first use would write ("card w=2"), what Assets' Copy gives, since nothing records which deck
   used it. The theme's renderer puts the html in its frame and calls mount once the page has geometry; a component draws
   with the page's tokens (--page-*). */
/* ---------- themes ----------
   A theme is one folder, themes/<id>/: its base and a part for each kind it serves (docs/THEMES.md). A document's root
   carries data-theme and data-kind, and every rule a theme brings is bound to them. The fallback is the app's own, not a
   setting.
     THEMES.add(manifest)      from themes/<id>/theme.js: { id, name, version, appearance?, hot?,
                               base: { styles, scripts }, slides?|poster?|notes?: { styles, scripts?, documents?, hot? } }
     THEMES.get(id), THEMES.all(): the manifests loaded so far, the fallback first, then by id
     THEMES.fallback           the theme of a document that names none, or one with no look for its kind
     THEMES.documents(part)    every theme's own documents of a kind, named with their theme, since two themes may each
                               have a template → [{ path, name, theme }]: themes/capsule/slides/template.deck.md is
                               capsule/template.deck
     THEMES.nameOf(path)       that name, from a path under themes/, else null
     THEMES.of(el) → { m, kind } of the document el is in
     THEMES.hot(el): what the highlight may lift there, innermost first (the part's, else the theme's) */
window.THEMES = (() => {
  const items = {};
  let loading = null, part = null;
  const fallback = "capsule";
  const all = () => Object.values(items).sort((a, b) => (b.id === fallback) - (a.id === fallback) || a.id.localeCompare(b.id));
  const nameOf = path => { const m = String(path).match(/^themes\/([^/]+)\/(?:[^/]+\/)*([^/]+?)(?:\.md)?$/); return m ? `${m[1]}/${m[2]}` : null; };
  const documents = kind => all().flatMap(m => ((m[kind] || {}).documents || []).map(f => { const path = `themes/${m.id}/${f}`; return { path, name: nameOf(path), theme: m.id }; }));
  const of = el => { const p = el && el.closest && el.closest(".page[data-theme]"), m = p && items[p.dataset.theme]; return m ? { m, kind: p.dataset.kind } : null; };
  return {
    add(m) { items[m.id] = m; },
    get: id => items[id],
    all, fallback, documents, nameOf,
    of,
    hot: el => { const t = of(el); return t ? ((t.m[t.kind] || {}).hot || t.m.hot || "") : ""; },
    get loading() { return loading; }, set loading(id) { loading = id; },
    get part() { return part; }, set part(p) { part = p; }
  };
})();
/* a theme's CSS, and a component's, is nested in :where(.page[data-theme~="<theme>"][data-kind="<part>"]): :where weighs
   nothing, so no rule wins or loses by being scoped; the page itself is & (&.show-columns .row). @keyframes and @property
   stand outside, since a name is the document's */
window.pageStyle = (what, name, css) => {
  if (!css) return;
  const theme = THEMES.loading, part = theme && THEMES.part, key = theme ? `${theme}${part ? `/${part}` : ""}:${name}` : name;
  let st = document.querySelector(`style[data-${what}="${key}"]`);
  if (!st) { st = document.createElement("style"); st.dataset[what] = key; document.head.appendChild(st); }
  const named = [], plain = css.replace(/\/\*[\s\S]*?\*\//g, "");
  let body = "", i = 0;
  while (i < plain.length) {
    const m = plain.slice(i).match(/^\s*@(?:keyframes|property)\b[^{]*\{/);
    if (!m) { body += plain[i++]; continue; }
    let depth = 0, j = i + m[0].length - 1;
    for (; j < plain.length; j++) { if (plain[j] === "{") depth++; else if (plain[j] === "}" && --depth === 0) break; }
    named.push(plain.slice(i, j + 1).trim()); i = j + 1;
  }
  st.textContent = `:where(.page${theme ? `[data-theme~="${theme}"]${part ? `[data-kind="${part}"]` : ""}` : ""}) {\n${body}\n}\n${named.join("\n")}`;
};
/* ---------- sheets ----------
   A document that is one surface (a poster, notes) is laid out by its program's sheet, whatever the theme.
     SHEETS.engine(kind, { render(doc, ctx) → html, mount(sheetEl, doc, ctx), … })   kind: "poster" | "notes"
     SHEETS.get(kind, theme)                           the sheet, once the theme's part for it is loaded; else undefined */
window.SHEETS = (() => {
  const own = {};
  return {
    engine(kind, def) { own[kind] = def; },
    get: (kind, theme) => ((THEMES.get(theme) || {}).loaded || {})[kind] ? own[kind] : undefined
  };
})();
/* ---------- a component's lifecycle: its state as data, drawn wherever it is shown ----------
   A component with state(params) → plain data is mounted with a store: mount(el, params, ctx, store); store.set(patch |
   state => state), and store.watch(draw) is called on every change in every place it is shown. The deck keeps one store
   per component per page (ctx.stores), so the projector and the presenter's view draw from one state; what must happen
   once (a timer) happens in the store's lead (store.lead: the deck's own). A component without state is shown in the
   view as a picture of the deck's.
     COMPONENTS.mount(def, el, block, ctx, lead = true) → dispose()     what a theme calls; with ctx.still (a picture of a
                                                                          document) nothing is run
     COMPONENTS.live(pageEl, slide, ctx) → dispose()                     the page's stateful components, live, not leading */
window.COMPONENTS = (function () {
  const items = {};
  function makeStore(first) {
    const fresh = () => JSON.parse(JSON.stringify(first));
    let state = fresh(); const watchers = new Set();
    const tell = () => watchers.forEach(f => { try { f(state); } catch (e) { console.warn(`a component drawing its state: ${e.message}`); } });
    return {
      get: () => state,
      set(patch) { state = typeof patch === "function" ? patch(state) : { ...state, ...patch }; tell(); },
      watch(f) { watchers.add(f); return () => watchers.delete(f); },
      reset() { state = fresh(); tell(); }
    };
  }
  function placed(store, lead) {
    const mine = [];
    return { get: store.get, set: store.set, lead, watch: f => { const off = store.watch(f); mine.push(off); return off; }, dispose: () => mine.splice(0).forEach(off => off()) };
  }
  function storeFor(def, block, ctx) {
    const key = `${ctx.id || ""}:${block.k}`, all = ctx.stores;
    if (!all) return makeStore(def.state(block.params || {}));   /* where nothing keeps stores (a note) */
    if (!all.has(key)) all.set(key, makeStore(def.state(block.params || {})));
    return all.get(key);
  }
  function mount(def, el, block, ctx, lead = true) {
    if (!def || !def.mount || !el) return () => {};
    if (ctx && ctx.still) return () => {};
    if (!def.state) { def.mount(el, block.params || {}, ctx); return () => {}; }
    const kept = storeFor(def, block, ctx);
    if (lead && kept.first == null) kept.first = el.innerHTML;   /* the drawing before its mount, citations resolved and math set: the view starts from it */
    const store = placed(kept, lead);
    def.mount(el, block.params || {}, ctx, store);
    return store.dispose;
  }
  function live(pageEl, slide, ctx) {
    const found = [], walk = v => { if (Array.isArray(v)) v.forEach(walk); else if (v && typeof v === "object") { if (v.kind === "component") found.push(v); Object.values(v).forEach(walk); } };
    walk(slide);
    const offs = [];
    for (const b of found) {
      const def = items[b.name]; if (!def || !def.state || b.k == null) continue;
      const frame = pageEl.querySelector(`[data-k="${b.k}"]`), body = frame && (frame.querySelector(".component-body") || frame);
      if (!body) continue;
      const kept = ctx.stores && ctx.stores.get(`${ctx.id || ""}:${b.k}`);
      body.innerHTML = kept && kept.first != null ? kept.first : def.render(b.params || {}, ctx);   /* a clone carries no listeners: drawn afresh, from the page's first drawing */
      offs.push(mount(def, body, b, ctx, false));
    }
    return () => offs.forEach(off => off());
  }
  return {
    register(name, def) {
      items[name] = def;
      pageStyle("component", name, def.css);
    },
    get: name => items[name],
    has: name => !!items[name],
    mount, live
  };
})();
/* Any object may also carry id (a name, from {#name} on the line before its block) and opts, beside its kind's own fields. */
/* the data kinds, written as YAML: whoever reads a text is told them (LANGUAGE.parse: dataKinds) */
/* for a program's About (CAPSULE.program: about); the desk merges the programs' rows, so a part is named once */
window.libraryAbout = () => [
  ["Built with", [window.typesetMath && typesetMath.credit, window.CODE && CODE.credit, window.makeSourcePane && makeSourcePane.credit].flat().filter(Boolean)],
  ["Themes", THEMES.all().map(t => `${t.name}${t.version ? ` ${t.version}` : ""}`)]
];
window.DATA_KINDS = ["palette", "specimen"];
window.CONTENT_KINDS = {
  heading:   ["text", "id", "level"],           /* level: its #s (3 for ###) */
  paragraph: ["body"],                       
  list:      ["items", "ordered", "start"],     /* ["…" | { text, list }]; start when not 1 */
  figure:    ["svg", "src", "alt", "caption", "height", "id"],  /* svg: inline markup, which the theme's colours reach; opts may hold label: its alt shown under it */
  table:     ["head", "rows", "caption"],       /* head: ["…"], rows: [["…"]] */
  code:      ["text", "lang", "mark", "caption"],   /* lang: Prism's grammar; mark: the lines it is about, "4-5,8" */
  formula:   ["latex", "caption"],           
  component: ["name", "params", "caption"],  
  card:      ["id", "tone", "blocks"],       
  quote:     ["blocks"],                     
  logos:     ["id", "pictures"],                /* the institutions' marks, [{ src, alt, height?, opts? }] */
  /* the style guide's data kinds */
  palette:   ["groups"],                        /* groups: [{ label, swatches: [{ token, name, soft? }] }], painted from the live tokens */
  specimen:  ["passage", "rows"]                /* passage: { kicker, h2, lead, body, label, mono }; rows: [{ label, cls, tag, text }]: the type scale */
};

window.CONTENT = (function () {
  const items = {};
  let offered = false;
  return {
    register(kind, def) {   /* by the theme loading (THEMES.loading) */
      if (!CONTENT_KINDS[kind]) console.warn(`content: "${kind}" is not a content kind Capsule defines`);
      (items[THEMES.loading] = items[THEMES.loading] || {})[kind] = def;
      pageStyle("content", kind, def.css);
    },
    render(block, ctx) {
      if (!block) return "";
      const kind = block.kind || "paragraph", def = (items[ctx.theme] || {})[kind];
      if (!def) return `<p class="small">The theme ${ctx.theme} has no renderer for the content kind "${kind}".</p>`;
      /* data-k: the Editor finds the lines an element was written on through it (core/programs/slides/slides.js) */
      const html = def.render(block, ctx);
      return block.k == null ? html : html.replace(/^(\s*<[a-zA-Z][\w-]*)/, `$1 data-k="${block.k}"`);
    },
    mount(block, el, ctx) {
      const def = block && (items[ctx.theme] || {})[block.kind || "paragraph"];
      if (def && def.mount) def.mount(el, block, ctx);
    },
    has: (theme, kind) => !!(items[theme] || {})[kind],
    kinds: () => Object.keys(CONTENT_KINDS),
    /* Escape closes what an object opened before the key is the desk's: the opened thing carries data-dismiss and
       hears "dismiss", so a theme never listens for a key */
    commands(desk) {
      const opened = () => document.querySelector(".page [data-dismiss]");
      if (!offered) desk.commands.add({ id: "page:dismiss", key: "Escape", label: "Close what the page has opened", when: opened, run: () => opened().dispatchEvent(new Event("dismiss")) });
      offered = true;
    }
  };
})();
