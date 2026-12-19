/* =========================================================
   Capsule's editor, live: the host the desk's live rules run in, natively (LiveText.swift). The desk writes a note live with
   CodeMirror 6 (core/programs/notes/live.js); its rules, which marks to hide, which lines to dress, what to draw in a
   mark's place, are read from the note's text and the selection alone. Here they run unchanged in JavaScriptCore,
   against a stand-in for the few parts of CodeMirror they ask of, which records each decoration as data for the native
   view to apply, as vim.js runs against adapter.js. Loaded after the desk's language (escape-html.js, contract.js,
   language.js, notes/document.js) and live.js.

     __live.decorate(text, from, to) → JSON: [{ from, to, kind, cls, block, style, tone, widget }] in UTF-16 offsets (tone: a
       highlight's, as written, ==words=={tone=pink}); a citation's widget its keys and each one's locator ("" for none); an object's
       widget carries its kind and what it is drawn from (a listing's text and language, a picture's path, a table's or
       any object's own lines, raw)
     The text is handed over whole only to decorate; this side keeps it, and an edit is applied to it here, so that a
     keystroke on a long note does not carry the whole note across (121,000 characters on English mistakes) nor read its
     lines again. null from restyle or update: what is kept here is not the view's text, and the view decorates whole.
     __live.restyle(length, wasFrom, wasTo, from, to) → JSON: { spans: [[from, to]], decos: [...] } or null, a caret moved
       over the same text: the one or two spans that can look different (the lines either selection touches, widened to
       whole objects) and only the decorations starting in them; the text's parse kept from the call before
     __live.update(length, from, to, editFrom, editTo, editDelta, inserted, lines, linesAt) → JSON: { edit: [from, oldTo,
       newTo], spans, decos } or null, the text edited since the last dressing given, as the view tells it: the changed
       characters [editFrom, editTo) of the new text, which are inserted, the text editDelta longer than before; checked
       by its length and by the edited lines as the view has them (lines, from linesAt): the edit's place in the old
       text and the new, and the lines whose decorations differ from before (the edited lines among them, each widened
       to the whole of what starts on it, new or old) with theirs. Only what the edit reaches is worked out: the text
       read again where the language says (its last reading kept), the note's context made again there (live.js), and
       only those lines, the edit's and the selection's dressed and compared, each line's decorations kept here by its
       place in the note, from its start, so that the lines after an edit are kept as they are
     __live.text() → the text kept, for tools/live-bench.sh
     Each of these takes the view's id first (decorate(id, text, from, to), …): every view keeps its own text and parse
     here; __live.release(id) lets a view's go
     __live.tokens(code, lang) → JSON: [[text, type]], a listing read by Prism (vendored, loaded into the same context with
       its grammars on demand through __prism(name), the host's), the innermost token's type, or none; [] without it
   ========================================================= */
(function (global) {
"use strict";

/* CodeMirror, as far as live.js asks of it: decorations recorded, state fields kept as their definitions */
var CM = (function () {
  function Range(from, to, value) { this.from = from; this.to = to; this.value = value; }
  function Deco(kind, spec) { this.kind = kind; this.spec = spec || {}; }
  Deco.prototype.range = function (a, b) { return new Range(a, b === undefined ? a : b, this); };
  var Decoration = {
    replace: function (s) { return new Deco("replace", s); }, mark: function (s) { return new Deco("mark", s); },
    line: function (s) { return new Deco("line", s); }, widget: function (s) { return new Deco("widget", s); },
    set: function (a) { return a; }
  };
  function WidgetType() {}
  var facet = { of: function () { return null; }, from: function () { return null; } };
  function Compartment() {}
  Compartment.prototype.of = function (x) { return x; };
  Compartment.prototype.reconfigure = function (x) { return x; };
  return {
    Decoration: Decoration, WidgetType: WidgetType, Compartment: Compartment,
    StateField: { define: function (cfg) { return cfg; } },
    StateEffect: { define: function () { return { of: function () { return { is: function () { return false; } }; } }; } },
    EditorView: { decorations: facet, editorAttributes: facet, contentAttributes: facet, updateListener: facet },
    EditorState: { transactionFilter: facet },
    EditorSelection: { cursor: function (p) { return { from: p, to: p, head: p, empty: true }; } }
  };
})();

/* CodeMirror's document, as live.js reads it: lines numbered from 1, offsets in UTF-16 units, as the text view's */
function Doc(text, given) {
  var starts = given;
  if (!starts) { starts = [0]; for (var i = 0; i < text.length; i++) if (text.charCodeAt(i) === 10) starts.push(i + 1); }
  function line(n) { var from = starts[n - 1], to = n < starts.length ? starts[n] - 1 : text.length; return { number: n, from: from, to: to, text: text.slice(from, to) }; }
  return {
    lines: starts.length, line: line,
    toString: function () { return text; }, sliceString: function (a, b) { return text.slice(a, b); }, starts: starts,
    lineAt: function (pos) { var lo = 0, hi = starts.length - 1; while (lo < hi) { var m = (lo + hi + 1) >> 1; if (starts[m] <= pos) lo = m; else hi = m - 1; } return line(lo + 1); }
  };
}

/* a document edited: [from, oldTo) of the old text replaced by what is inserted, its lines' starts kept where they were
   before the edit, moved by it after, and the new ones within it added, rather than the whole text read again */
function edited(doc, text, from, oldTo, inserted) {
  var old = doc.starts, delta = inserted.length - (oldTo - from), out = [], i = 0;
  while (i < old.length && old[i] <= from) out.push(old[i++]);   /* a line's start is the place after a newline: one at from stays */
  for (var k = 0; k < inserted.length; k++) if (inserted.charCodeAt(k) === 10) out.push(from + k + 1);
  while (i < old.length && old[i] <= oldTo) i++;                /* the newlines removed */
  while (i < old.length) out.push(old[i++] + delta);
  return Doc(text, out);
}

var live = null;
/* the YAML head folded, an object (live.js, foldHead), when the app asks (LiveRules.foldHead: Capsule Notes) */
function foldHead() { return global.__liveFoldHead === true; }
/* what the rules are made with, wherever they are made: no look (the view draws its own), citations drawn by the view */
function rulesOptions() { return { look: function () { return ""; }, path: function () { return ""; }, foldHead: foldHead, cites: true }; }
/* the text kept: its lines (doc), what the language made of it (parsed), and each line's decorations as the view was
   last given them (lines[n], from 1: { rs: [[from, to, value]] from the line's start, key, reach: how far past its start
   the furthest goes }, or none: not dressed yet), and the selection they were dressed for (sel) */
var last = { text: null, doc: null, parsed: null, lines: [], sel: null };
function kept(text, doc) { return { text: text, doc: doc, parsed: null, lines: [], sel: null }; }
/* the editor's state as live.js reads it: the text kept, its parse, a selection */
function stateFor(from, to) {
  var parsedField = live.extension[0];
  return { doc: last.doc, selection: { ranges: [{ from: from, to: to }], main: { head: to, from: from, to: to, empty: from === to } },
           field: function (f) { return f === parsedField ? last.parsed : undefined; } };
}
function data(r) {
  var s = r.value.spec, w = s.widget, o = w && w.o;
  return { from: r.from, to: r.to, kind: r.value.kind, cls: s.class || s.tagName || null, block: !!s.block,
           style: (s.attributes && s.attributes.style) || null, tone: (s.attributes && s.attributes["data-tone"]) || null,
           widget: w ? { type: w.constructor.name, tex: w.tex || (o && o.latex) || null, keys: w.keys || null, locators: w.locators || null, mark: w.kind || null, depth: w.depth, n: w.n, done: w.done,
                         obj: (o && o.kind) || null, src: (o && o.src) || w.src || null, text: (o && typeof o.text === "string") ? o.text : null,
                         lang: (o && o.lang) || null, alt: (o && o.alt) || w.alt || null, height: (o && o.height != null) ? String(o.height) : null,
                         raw: (w.key && o) ? w.key.split("\n").slice(1).join("\n") : null } : null };
}
/* a decoration's value as it looks from anywhere: what it is, made once a value (a paragraph's decorations kept by
   live.js keep their values) */
function valueKey(v) {
  if (v.key === undefined) {
    var s = v.spec, a = s.attributes;
    v.key = v.kind + "|" + (s.class || s.tagName || "") + "|" + (s.block ? 1 : 0) + "|" + ((a && a.style) || "") + "|" +
      ((a && a["data-tone"]) || "") + "|" + (s.widget ? JSON.stringify(data({ from: 0, to: 0, value: v }).widget) : "");
  }
  return v.key;
}
var BARE = { rs: [], key: "", reach: 0 };   /* a line dressed, with nothing on it */
/* a line's decorations as one key: everything but where the line is, so that a line moved by an edit above it, dressed
   the same, compares the same */
function keyOf(e) {
  if (!e) return "";
  if (e.key === null) { var s = ""; for (var i = 0; i < e.rs.length; i++) s += e.rs[i][0] + "," + e.rs[i][1] + "|" + valueKey(e.rs[i][2]) + "\n"; e.key = s; }
  return e.key;
}
/* the decorations of lines a to b, as dressed (each starts on one of them), kept a line each in lines */
function keep(lines, ranges, a, b) {
  var doc = last.doc, by = {};
  ranges.forEach(function (r) { var n = doc.lineAt(r.from).number; (by[n] || (by[n] = [])).push(r); });
  for (var n = a; n <= b; n++) {
    var rs = by[n];
    if (!rs) { lines[n] = BARE; continue; }
    var at = doc.line(n).from, e = { rs: [], key: null, reach: 0 };
    rs.forEach(function (r) { e.rs.push([r.from - at, r.to - at, r.value]); if (r.to - at > e.reach) e.reach = r.to - at; });
    lines[n] = e;
  }
}
/* the decorations kept on the lines of some spans (characters, whole lines), where they are now */
function given(spans) {
  var doc = last.doc, out = [];
  spans.forEach(function (s) {
    for (var n = doc.lineAt(s[0]).number, z = doc.lineAt(s[1]).number; n <= z; n++) {
      var e = last.lines[n]; if (!e) continue;
      var at = doc.line(n).from;
      for (var i = 0; i < e.rs.length; i++) out.push(data({ from: at + e.rs[i][0], to: at + e.rs[i][1], value: e.rs[i][2] }));
    }
  });
  return out;
}
/* lines widened to the whole of every text read as one and every object they meet (a mark may run from one line onto
   the next, so a line restyled alone would lose the part of a mark begun on the line above; an object is drawn whole),
   as live.js reads them; by characters, whole lines */
function reach(state, from, to) {
  var doc = last.doc, w = live.around(state, doc.lineAt(from).number, doc.lineAt(to).number);
  return [doc.line(w[0]).from, doc.line(w[1]).to];
}
/* spans of whole lines (characters) made one where they meet or touch, in order */
function merged(spans) {
  spans.sort(function (x, y) { return x[0] - y[0]; });
  var out = [];
  spans.forEach(function (s) { var p = out[out.length - 1]; if (p && s[0] <= p[1] + 1) p[1] = Math.max(p[1], s[1]); else out.push([s[0], s[1]]); });
  return out;
}
/* the whole text dressed, for a selection: the view is given all of it */
function dressed(text, from, to) {
  live = live || NOTES_LIVE(CM, rulesOptions());
  if (last.text !== text) last = kept(text, Doc(text));
  var state = stateFor(from, to);
  if (!last.parsed) last.parsed = live.extension[0].create(state);
  var ranges = live.extension[1].create(state);
  last.lines = []; keep(last.lines, ranges, 1, last.doc.lines); last.sel = [from, to];
  return ranges;
}
/* the lines an edit changed the look of. The text read again where the edit reaches (the language's last reading kept),
   the note's context made again there (live.js, context: its window), and only these lines dressed: those, the edit's
   own with a line either side, and the lines the selection was on and is on now, each widened to whole texts and
   objects. Each compared with the line's decorations before (a line after the edit found by its shift): the edited
   lines, and every line whose decorations differ, widened to the whole of anything that starts on it (an object's
   lines), new or old */
function changed(was, text, from, to, edit, newDoc) {
  var oldDoc = was.doc, old = was.text;
  /* where the text changed: as the view says it was edited (the same text pasted twice is told apart only so), else
     found by comparing the two texts */
  var p, oldEnd, newEnd;
  if (edit && edit[0] >= 0 && edit[1] >= edit[0] && edit[1] - edit[2] >= edit[0] && text.length - edit[1] === old.length - (edit[1] - edit[2])) {
    p = edit[0]; newEnd = edit[1]; oldEnd = edit[1] - edit[2];
  } else {
    var c = Math.min(old.length, text.length), s = 0;
    p = 0;
    while (p < c && old.charCodeAt(p) === text.charCodeAt(p)) p++;
    while (s < c - p && old.charCodeAt(old.length - 1 - s) === text.charCodeAt(text.length - 1 - s)) s++;
    oldEnd = old.length - s; newEnd = text.length - s;
  }
  var delta = newEnd - oldEnd;
  live = live || NOTES_LIVE(CM, rulesOptions());
  last = kept(text, newDoc || Doc(text));
  var doc = last.doc, state = stateFor(from, to), L = doc.lines;
  last.parsed = was.parsed ? live.extension[0].update(was.parsed, { docChanged: true, state: state }) : live.extension[0].create(state);
  var e0 = doc.lineAt(p).number, e1 = doc.lineAt(newEnd).number, e1old = oldDoc.lineAt(oldEnd).number, dl = e1 - e1old;
  var ctx = live.context(state, { doc: oldDoc, from: e0, oldTo: e1old, newTo: e1 });
  /* each line's decorations before, where the line is now: before the edit as they were, after it moved, the edited
     lines none */
  var lines = was.lines.slice(0, e0).concat(new Array(e1 - e0 + 1), was.lines.slice(e1old + 1));
  /* an old place in the new text: before the edit as it was, after it shifted, inside it the edit's end */
  var oldLineOfEditStart = oldDoc.lineAt(p).from, oldLineOfEditEnd = oldDoc.lineAt(oldEnd).to;
  function movedTo(at) { return at <= oldLineOfEditStart ? at : at > oldLineOfEditEnd ? at + delta : newEnd; }
  function moved(at) { return at < p ? at : at >= oldEnd ? at + delta : p; }
  var parts = [];
  if (ctx.window) {
    parts.push([Math.min(ctx.window[0], e0 - 1), Math.max(ctx.window[1], e1 + 1)]);
    if (was.sel) parts.push([doc.lineAt(moved(was.sel[0])).number, doc.lineAt(moved(was.sel[1])).number]);
    parts.push([doc.lineAt(from).number, doc.lineAt(to).number]);
  } else parts.push([1, L]);
  parts = merged(parts.map(function (w) { var a = live.around(state, w[0], w[1]); return [a[0], a[1]]; }));
  var dirty = [], reachOf = {};
  parts.forEach(function (w) {
    var now = []; keep(now, live.dressRange(state, w[0], w[1]), w[0], w[1]);
    for (var n = w[0]; n <= w[1]; n++) {
      var before = lines[n], edited = n >= e0 && n <= e1, at = doc.line(n).from;
      if (edited || keyOf(before) !== keyOf(now[n])) {
        dirty.push(n);
        var r = at + now[n].reach;
        if (before && before.reach) { var on = n < e0 ? n : n - dl; r = Math.max(r, movedTo(oldDoc.line(on).from + before.reach)); }
        reachOf[n] = r;
      }
      lines[n] = now[n];
    }
  });
  last.lines = lines; last.sel = [from, to];
  var spans = merged(dirty.map(function (n) {
    var hi = Math.max(doc.line(n).to, doc.lineAt(Math.min(reachOf[n], text.length)).to);
    return reach(state, doc.line(n).from, hi);
  }));
  return { edit: [p, oldEnd, newEnd], spans: spans, decos: given(spans) };
}
global.__live = {
  decorate: function (text, from, to) { return JSON.stringify(dressed(text, from, to).map(data)); },

  /* a note put in to be dressed a part at a time (the view's opening: the part on screen first, the rest over the next
     frames): its text kept and read, nothing dressed yet. What is kept dressed grows with each part, and a caret move or
     an edit meanwhile compares with it as it stands, a line not yet dressed being one that looks different */
  begin: function (text, from, to) {
    /* the rules made anew for each note put in: what they keep of the texts read (live.js's marksRead) is let go only by
       a whole dressing, which on the Mac comes only with an edit, so reading note after note kept every paragraph of
       every note read (docs/NOTES-REVIEW.md 4.2) */
    live = NOTES_LIVE(CM, rulesOptions());
    last = kept(text, Doc(text));
    var state = stateFor(from, to);
    last.parsed = live.extension[0].create(state);
    live.context(state);
    last.sel = [from, to];
    return true;
  },
  /* the lines from `from` to `to` dressed, widened to whole paragraphs and objects (as a caret move's are), as the whole
     note's dressing dresses them: the span dressed and its decorations. null: the text kept here is not the view's */
  part: function (length, selFrom, selTo, from, to) {
    if (last.text === null || last.text.length !== length || !last.parsed) return JSON.stringify(null);
    var state = stateFor(selFrom, selTo), doc = last.doc, s = reach(state, from, to), a = doc.lineAt(s[0]).number, b = doc.lineAt(s[1]).number;
    keep(last.lines, live.dressRange(state, a, b), a, b);
    return JSON.stringify({ spans: [s], decos: given([s]) });
  },

  /* a caret moved over the same text, which is not handed over again (its length is, as a check): the spans that can
     look different (where it was and where it is, one span when they meet) and the decorations inside them, the rest of
     the note left as it is. null: the text kept here is not the view's, which then dresses the whole of it */
  restyle: function (length, wasFrom, wasTo, from, to) {
    if (last.text === null || last.text.length !== length || !last.parsed) return JSON.stringify(null);
    /* only those lines dressed, from the note's context kept for its text (the rules' dress of a range, the very one the
       whole note is dressed by), not the whole note dressed and the rest thrown away; and of them, only the lines that
       look different from what the view shows, each widened to its paragraph or object, as the view restyles whole
       ones: a caret moving along a line whose look does not change (holding l in a sentence) restyles nothing */
    var state = stateFor(from, to), doc = last.doc, changedSpans = [];
    merged([reach(state, wasFrom, wasTo), reach(state, from, to)]).forEach(function (s) {
      var a = doc.lineAt(s[0]).number, b = doc.lineAt(s[1]).number, now = [];
      keep(now, live.dressRange(state, a, b), a, b);
      for (var n = a; n <= b; n++) {
        if (keyOf(last.lines[n]) !== keyOf(now[n])) changedSpans.push(reach(state, doc.line(n).from, doc.line(n).to));
        last.lines[n] = now[n];   /* all of them kept, as dressed for this selection: an edit after compares with these */
      }
    });
    last.sel = [from, to];
    changedSpans = merged(changedSpans);
    return JSON.stringify({ spans: changedSpans, decos: given(changedSpans) });
  },

  /* the text edited since the view was last given a dressing (by decorate, restyle or update): where the edit is, in
     the old text's places and the new's, and the lines whose look it changed with their decorations */
  update: function (length, from, to, editFrom, editTo, editDelta, inserted, lines, linesAt) {
    if (last.text === null || !last.doc) return JSON.stringify(null);
    /* the edit applied to the text kept here, as the view tells it ([editFrom, editTo) of the new text, editDelta longer
       than the old), not the whole text handed over again: checked by the length, and by the edited lines as the view
       has them; anything amiss, null, and the view dresses the whole of it */
    var old = last.text, oldTo = editTo - editDelta;
    if (editFrom < 0 || oldTo < editFrom || oldTo > old.length || inserted.length !== editTo - editFrom) return JSON.stringify(null);
    var text = old.slice(0, editFrom) + inserted + old.slice(oldTo);
    if (text.length !== length || text.slice(linesAt, linesAt + lines.length) !== lines) return JSON.stringify(null);
    var was = last;
    return JSON.stringify(changed(was, text, from, to, [editFrom, editTo, editDelta], edited(was.doc, text, editFrom, oldTo, inserted)));
  },

  /* the text kept here, for tools/live-bench.sh to compare with the view's */
  text: function () { return last.text; },

  /* a listing's tokens, by Prism: its language's grammar and those it builds on loaded first (the autoloader's map) */
  tokens: function (code, lang) {
    var P = global.Prism;
    if (!P || !P.languages || !lang) return "[]";
    var name = (global.__prismAliases && global.__prismAliases[lang]) || lang;
    function load(n) {
      if (P.languages[n]) return;
      var deps = global.__prismDeps && global.__prismDeps[n];
      (deps ? [].concat(deps) : []).forEach(load);
      var src = global.__prism(n);
      if (src) (0, eval)(src);
    }
    try { load(name); } catch (e) { return "[]"; }
    var g = P.languages[name];
    if (!g) return "[]";
    var out = [];
    function flat(list, type) {
      list.forEach(function (t) {
        if (typeof t === "string") { out.push([t, type]); return; }
        var ty = t.alias ? (Array.isArray(t.alias) ? t.alias[0] : t.alias) : t.type;
        flat(Array.isArray(t.content) ? t.content : [t.content], ty);
      });
    }
    flat(P.tokenize(code, g), null);
    return JSON.stringify(out);
  }
};

/* one state a view: the rules, the text kept, its parse and its lines' decorations (live, last), each view's its
   own, put in place by the view's id before each of its calls. Kept once for the app, two views dressing at once (two
   of Text's windows, a note left half dressed) undid each other's text, so each switch dressed a note whole again, and
   two notes of one length could be dressed with the other's decorations, the check being the length alone
   (docs/NOTES-REVIEW.md 4.1, 5.1). The calls above take the view's id first; release lets a view's state go */
var slots = {}, current = null;
function use(id) {
  if (id === current) return;
  if (current !== null) slots[current] = { live: live, last: last };
  var s = slots[id];
  if (s) { live = s.live; last = s.last; }
  else { live = null; last = kept(null, null); }
  current = id;
}
["decorate", "begin", "part", "restyle", "update", "text"].forEach(function (name) {
  var call = global.__live[name];
  global.__live[name] = function (id) { use(id); return call.apply(null, Array.prototype.slice.call(arguments, 1)); };
});
global.__live.release = function (id) {
  delete slots[id];
  if (id === current) { current = null; live = null; last = kept(null, null); }
};
})(this);
