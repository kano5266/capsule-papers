/* the CodeMirror 5 editor vim.js is written against (CM5EditorInterface), over the primitives the Swift host lends it,
   after @replit/codemirror-vim's CodeMirror 6 adapter; it runs in JavaScriptCore, with no page. The text is mirrored
   here, as a call across the bridge for each line the engine reads would be slow; the selection too, as a native text
   view knows ranges but not which end is the head. Offsets are UTF-16 code units, as JavaScript and NSString count. */
(function (global) {
"use strict";

var native = global.__native;

/* ---------- what the engine expects of a browser ---------- */

global.window = global;
global.setTimeout = function (fn, ms) {
  var args = Array.prototype.slice.call(arguments, 2);
  return native.timer(function () { fn.apply(null, args); }, +ms || 0);
};
global.clearTimeout = function (id) { if (id) native.cancelTimer(id); };
var log = function () { native.log(Array.prototype.map.call(arguments, String).join(" ")); };
global.console = { log: log, warn: log, error: log, info: log };
global.navigator = {
  platform: "MacIntel", userAgent: "Plain",
  clipboard: {
    writeText: function (text) { native.clipboardWrite(String(text)); return Promise.resolve(); },
    readText: function () { return Promise.resolve(native.clipboardRead()); }
  }
};

/* the adapter reads a prompt's words back from it; nothing is drawn from it */
function Elt(tagName) {
  this.tagName = String(tagName).toUpperCase();
  this.nodeType = 1;
  this.childNodes = [];
  this.parentNode = null;
  this.style = {};
  this.attributes = {};
  this.className = "";
  this.value = "";
  this.selectionStart = this.selectionEnd = 0;
}
function TextNode(text) { this.nodeType = 3; this.data = text; this.parentNode = null; }
Object.defineProperty(TextNode.prototype, "textContent", {
  get: function () { return this.data; }, set: function (v) { this.data = String(v); }
});
TextNode.prototype.remove = function () { if (this.parentNode) this.parentNode.removeChild(this); };
Object.defineProperty(Elt.prototype, "children", {
  get: function () { return this.childNodes.filter(function (n) { return n.nodeType == 1; }); }
});
Object.defineProperty(Elt.prototype, "parentElement", { get: function () { return this.parentNode; } });
Object.defineProperty(Elt.prototype, "textContent", {
  get: function () { return this.childNodes.map(function (n) { return n.textContent; }).join(""); },
  set: function (v) {
    this.childNodes.forEach(function (n) { n.parentNode = null; });
    this.childNodes = [];
    if (v != null && v !== "") this.appendChild(new TextNode(String(v)));
  }
});
Object.defineProperty(Elt.prototype, "innerText", Object.getOwnPropertyDescriptor(Elt.prototype, "textContent"));
Elt.prototype.appendChild = function (n) {
  if (n.parentNode) n.parentNode.removeChild(n);
  n.parentNode = this;
  this.childNodes.push(n);
  return n;
};
Elt.prototype.removeChild = function (n) {
  var i = this.childNodes.indexOf(n);
  if (i > -1) { this.childNodes.splice(i, 1); n.parentNode = null; }
  return n;
};
Elt.prototype.replaceChild = function (n, old) {
  var i = this.childNodes.indexOf(old);
  if (i < 0) return old;
  if (n.parentNode) n.parentNode.removeChild(n);
  this.childNodes[i] = n; n.parentNode = this; old.parentNode = null;
  return old;
};
Elt.prototype.remove = function () { if (this.parentNode) this.parentNode.removeChild(this); };
Elt.prototype.setAttribute = function (k, v) {
  if (k == "class") this.className = String(v); else this.attributes[k] = String(v);
};
Elt.prototype.getAttribute = function (k) { return k == "class" ? this.className : this.attributes[k]; };
Elt.prototype.contains = function (n) { for (; n; n = n.parentNode) if (n == this) return true; return false; };
Elt.prototype.getElementsByTagName = function (tag) {
  var found = [], want = String(tag).toUpperCase();
  (function walk(n) {
    n.childNodes.forEach(function (c) { if (c.nodeType == 1) { if (c.tagName == want) found.push(c); walk(c); } });
  })(this);
  return found;
};
Elt.prototype.querySelector = function (sel) {
  var byClass = sel[0] == ".", name = byClass ? sel.slice(1) : sel.toUpperCase(), found = null;
  (function walk(n) {
    for (var i = 0; i < n.childNodes.length && !found; i++) {
      var c = n.childNodes[i];
      if (c.nodeType != 1) continue;
      if (byClass ? (" " + c.className + " ").indexOf(" " + name + " ") > -1 : c.tagName == name) found = c;
      else walk(c);
    }
  })(this);
  return found;
};
Elt.prototype.focus = function () { global.document.activeElement = this; };
Elt.prototype.blur = function () { if (global.document.activeElement == this) global.document.activeElement = null; };
Elt.prototype.select = function () { this.selectionStart = 0; this.selectionEnd = this.value.length; };
Elt.prototype.setSelectionRange = function (a, b) { this.selectionStart = a; this.selectionEnd = b; };
Elt.prototype.getBoundingClientRect = function () { return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0 }; };
Elt.prototype.dispatchEvent = function () { return true; };

global.document = {
  activeElement: null,
  body: new Elt("body"),
  createElement: function (tag) { return new Elt(tag); },
  createTextNode: function (text) { return new TextNode(String(text)); },
  getElementById: function () { return new Elt("div"); }
};

/* ---------- positions and the mapping of offsets through a change ---------- */

function Pos(line, ch, sticky) { this.line = line; this.ch = ch; if (sticky) this.sticky = sticky; }

var SIMPLE = 0, TRACK_DEL = 1, TRACK_AFTER = 2;
/* as CodeMirror 6's ChangeDesc.mapPos: TRACK_DEL loses an offset strictly inside a deletion (a mark), TRACK_AFTER one
   at or after its start (a line handle) */
function mapPos(pos, c, assoc, mode) {
  var to = c.from + c.removed;
  if (pos < c.from) return pos;
  if (pos > to) return pos + c.ins - c.removed;
  if (mode == TRACK_DEL && c.from < pos && pos < to) return null;
  if (mode == TRACK_AFTER && pos < to) return null;
  if (pos < to) return (pos == c.from || assoc < 0) ? c.from : c.from + c.ins;
  if (c.removed == 0 && assoc < 0) return c.from;
  return c.from + c.ins;
}
function mapRange(r, c) {
  if (r.anchor == r.head) { var p = mapPos(r.head, c, -1, SIMPLE); return { anchor: p, head: p }; }
  var fwd = r.anchor < r.head, from = mapPos(Math.min(r.anchor, r.head), c, 1, SIMPLE),
      to = Math.max(from, mapPos(Math.max(r.anchor, r.head), c, -1, SIMPLE));
  return fwd ? { anchor: from, head: to } : { anchor: to, head: from };
}
function rFrom(r) { return Math.min(r.anchor, r.head); }
function rTo(r) { return Math.max(r.anchor, r.head); }
/* as CodeMirror 6's EditorSelection.create */
function normalize(ranges, main) {
  var mainRange = ranges[main] || ranges[0];
  ranges = ranges.slice().sort(function (a, b) { return rFrom(a) - rFrom(b); });
  main = ranges.indexOf(mainRange);
  for (var i = 1; i < ranges.length; i++) {
    var r = ranges[i], prev = ranges[i - 1];
    if (r.anchor == r.head ? rFrom(r) <= rTo(prev) : rFrom(r) < rTo(prev)) {
      var f = Math.min(rFrom(prev), rFrom(r)), t = Math.max(rTo(r), rTo(prev));
      if (i <= main) main--;
      ranges.splice(--i, 2, r.anchor > r.head ? { anchor: t, head: f } : { anchor: f, head: t });
    }
  }
  return { ranges: ranges, main: Math.max(0, main) };
}

/* ---------- events, as CodeMirror's on, off and signal ---------- */

function on(emitter, type, f) {
  var map = emitter._handlers || (emitter._handlers = {});
  map[type] = (map[type] || []).concat(f);
}
function off(emitter, type, f) {
  var map = emitter._handlers, arr = map && map[type];
  if (!arr) return;
  var i = arr.indexOf(f);
  if (i > -1) map[type] = arr.slice(0, i).concat(arr.slice(i + 1));
}
function signal(emitter, type) {
  var handlers = emitter._handlers && emitter._handlers[type];
  if (!handlers) return;
  var args = Array.prototype.slice.call(arguments, 2);
  for (var i = 0; i < handlers.length; ++i) handlers[i].apply(null, args);
}
function signalTo(handlers) {
  if (!handlers) return;
  var args = Array.prototype.slice.call(arguments, 1);
  for (var i = 0; i < handlers.length; ++i) handlers[i].apply(null, args);
}

var wordChar;
try { wordChar = new RegExp("[\\w\\p{Alphabetic}\\p{Number}_]", "u"); } catch (_) { wordChar = /\w/; }

/* ---------- the editor ---------- */

/* called as a function, as the engine's test suite calls it, it asks CodeMirror.$factory for a fresh view */
function CodeMirror(host) {
  if (!(this instanceof CodeMirror)) return CodeMirror.$factory.apply(null, arguments);
  this.host = host;
  this.state = {};
  this.marks = Object.create(null);
  this.$mid = 0;
  this.curOp = null;
  this.options = {};
  this._handlers = {};
  this.$lastChangeEndOffset = 0;
  this.virtualSelection = null;
  this.$lineHandles = null;
  this.$text = String(host.text());
  this.$starts = null;
  this.$ranges = [{ anchor: 0, head: 0 }];
  this.$main = 0;
  this.$selDirty = false;
  this.$overlay = null;
  this.$overlayDirty = false;
  this.$dialog = null;
  this.$mode = "normal";
  this.$editing = 0;
  // vim listens on it for keydown (to record Backspace in insert mode) and paste
  this.$input = new Elt("textarea");
  this.$wrapper = new Elt("div");
  this.$wrapper.appendChild(this.$input);
  var cm = this;
  this.on("vim-mode-change", function (e) {
    cm.$mode = e.mode + (e.subMode ? (e.subMode == "linewise" ? " line" : " block") : "");
    if (cm.state.vim) cm.state.vim.status = "";
    cm.$refresh();
  });
  this.on("vim-command-done", function () {
    if (cm.state.vim) cm.state.vim.status = "";
    cm.$refresh();
  });
}

CodeMirror.prototype = {
  constructor: CodeMirror,

  /* the mirror */
  $lineStarts: function () {
    if (this.$starts) return this.$starts;
    var starts = [0], t = this.$text, i = -1;
    while ((i = t.indexOf("\n", i + 1)) > -1) starts.push(i + 1);
    return (this.$starts = starts);
  },
  $lineEnd: function (n, starts) {
    return n + 1 < starts.length ? starts[n + 1] - 1 : this.$text.length;
  },

  on: function (type, f) { on(this, type, f); },
  off: function (type, f) { off(this, type, f); },
  signal: function (type, e, handlers) { signal(this, type, e, handlers); },

  indexFromPos: function (pos) {
    var starts = this.$lineStarts(), line = pos.line, ch = pos.ch;
    if (line < 0) { line = 0; ch = 0; }
    if (line >= starts.length) { line = starts.length - 1; ch = Number.MAX_VALUE; }
    return Math.min(starts[line] + Math.max(0, ch || 0), this.$lineEnd(line, starts));
  },
  posFromIndex: function (offset) {
    var starts = this.$lineStarts();
    offset = Math.max(0, Math.min(offset, this.$text.length));
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      var mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= offset) lo = mid; else hi = mid - 1;
    }
    return new Pos(lo, offset - starts[lo]);
  },
  foldCode: function () {},
  firstLine: function () { return 0; },
  lastLine: function () { return this.$lineStarts().length - 1; },
  lineCount: function () { return this.$lineStarts().length; },

  /* the selection */
  setCursor: function (line, ch) {
    if (typeof line === "object") { ch = line.ch; line = line.line; }
    var offset = this.indexFromPos({ line: line, ch: ch || 0 }), outside = !this.curOp;
    this.$setRanges([{ anchor: offset, head: offset }], 0);
    if (this.curOp && !this.curOp.isVimOp && !this.curOp.$d) this.onBeforeEndOperation();
    // as CodeMirror 6's setCursor
    if (outside) this.scrollIntoView();
  },
  getCursor: function (p) {
    var r = this.$ranges[this.$main], offset =
      p == "head" || !p ? r.head : p == "anchor" ? r.anchor : p == "start" ? rFrom(r) : p == "end" ? rTo(r) : null;
    if (offset == null) throw new Error("Invalid cursor type");
    return this.posFromIndex(offset);
  },
  listSelections: function () {
    var cm = this;
    return this.$ranges.map(function (r) { return { anchor: cm.posFromIndex(r.anchor), head: cm.posFromIndex(r.head) }; });
  },
  setSelections: function (p, primIndex) {
    var cm = this;
    this.$setRanges(p.map(function (x) { return { anchor: cm.indexFromPos(x.anchor), head: cm.indexFromPos(x.head) }; }), primIndex || 0);
    if (this.curOp && !this.curOp.isVimOp && !this.curOp.$d) this.onBeforeEndOperation();
  },
  setSelection: function (anchor, head, options) {
    this.setSelections([{ anchor: anchor, head: head || anchor }], 0);
    if (options && options.origin == "*mouse") this.onBeforeEndOperation();
  },
  $setRanges: function (ranges, main) {
    var n = normalize(ranges, main);
    this.$ranges = n.ranges;
    this.$main = n.main;
    this.$selDirty = true;
    this.onSelectionChange();
  },
  $syncSelection: function () {
    if (!this.$selDirty) return;
    this.$selDirty = false;
    var flat = [];
    this.$ranges.forEach(function (r) { flat.push(r.anchor, r.head); });
    this.host.setSelections(flat, this.$main);
  },

  getLine: function (row) {
    var starts = this.$lineStarts();
    if (row < 0 || row >= starts.length) return "";
    return this.$text.slice(starts[row], this.$lineEnd(row, starts));
  },
  getLineHandle: function (row) {
    if (!this.$lineHandles) this.$lineHandles = [];
    var handle = { row: row, offset: this.indexFromPos(new Pos(row, 0)) };
    this.$lineHandles.push(handle);
    return handle;
  },
  getLineNumber: function (handle) {
    if (handle.offset == null) return null;
    var pos = this.posFromIndex(handle.offset);
    return pos.ch == 0 ? pos.line : null;
  },
  releaseLineHandles: function () { this.$lineHandles = null; },

  getRange: function (s, e) {
    var a = this.indexFromPos(s), b = this.indexFromPos(e);
    return this.$text.slice(Math.min(a, b), Math.max(a, b));
  },
  /* the host's report ($applyChange) updates the mirror before host.replace returns */
  $replace: function (from, to, text) {
    this.$editing++;
    try { this.host.replace(from, to, text); } finally { this.$editing--; }
    if (this.curOp && !this.curOp.isVimOp && !this.curOp.$d) this.onBeforeEndOperation();
  },
  replaceRange: function (text, s, e) {
    if (!e) e = s;
    var a = this.indexFromPos(s), b = this.indexFromPos(e);
    this.$replace(Math.min(a, b), Math.max(a, b), text);
  },
  replaceSelections: function (replacements) {
    var order = this.$ranges.map(function (r, i) { return { from: rFrom(r), to: rTo(r), text: replacements[i] || "" }; });
    order.sort(function (a, b) { return b.from - a.from; });
    var cm = this;
    this.operation(function () { order.forEach(function (c) { cm.$replace(c.from, c.to, c.text); }); });
  },
  /* as CodeMirror 6's replaceSelection */
  replaceSelection: function (text) {
    var ranges = this.$ranges.map(function (r) { return { from: rFrom(r), to: rTo(r) }; });
    var cm = this, main = this.$main;
    this.operation(function () {
      for (var i = ranges.length - 1; i >= 0; i--) cm.$replace(ranges[i].from, ranges[i].to, text);
      var shift = 0;
      cm.$setRanges(ranges.map(function (r) {
        var end = r.from + shift + text.length;
        shift += text.length - (r.to - r.from);
        return { anchor: end, head: end };
      }), main);
    });
  },
  getSelection: function () { return this.getSelections().join("\n"); },
  getSelections: function () {
    var t = this.$text;
    return this.$ranges.map(function (r) { return t.slice(rFrom(r), rTo(r)); });
  },
  somethingSelected: function () { return this.$ranges.some(function (r) { return r.anchor != r.head; }); },
  getInputField: function () { return this.$input; },
  clipPos: function (p) {
    var starts = this.$lineStarts(), line = p.line, ch = p.ch;
    if (line < 0) { line = 0; ch = 0; }
    if (line >= starts.length) { line = starts.length - 1; ch = Number.MAX_VALUE; }
    ch = Math.min(Math.max(0, ch), this.$lineEnd(line, starts) - starts[line]);
    return new Pos(line, ch);
  },
  getValue: function () { return this.$text; },
  setValue: function (text) {
    this.$replace(0, this.$text.length, String(text));
    this.$setRanges([{ anchor: 0, head: 0 }], 0);
    this.$syncSelection();
  },
  focus: function () { global.document.activeElement = this.$input; this.host.focus(); },
  blur: function () { if (global.document.activeElement == this.$input) global.document.activeElement = null; },
  defaultTextHeight: function () { return this.host.lineHeight(); },

  /* brackets, by scanning the text: there is no syntax tree to ask */
  findMatchingBracket: function (pos, options) {
    var line = this.getLine(pos.line), ch = line.charAt(pos.ch), match = MATCHING[ch];
    var re = (options && options.bracketRegex) || /[(){}[\]]/;
    if (!match || !re.test(ch)) return { to: undefined };
    var forward = match.charAt(1) == ">";
    var found = scanForBracket(this, new Pos(pos.line, pos.ch + (forward ? 1 : 0)), forward ? 1 : -1, undefined,
                               { bracketRegex: re });
    return { to: found && found.ch == match.charAt(0) ? found.pos : undefined };
  },
  scanForBracket: function (pos, dir, style, config) { return scanForBracket(this, pos, dir, style, config); },
  /* an empty line is left as it is, as Vim leaves it */
  indentLine: function (line, more) {
    var text = this.getLine(line), ws = /^[ \t]*/.exec(text)[0];
    if (more && ws.length == text.length) return;
    var tab = this.getOption("tabSize"), unit = this.getOption("indentUnit"), col = 0;
    for (var i = 0; i < ws.length; i++) col = ws[i] == "\t" ? col + tab - (col % tab) : col + 1;
    col = more ? col + unit : Math.max(0, col - unit);
    var next = this.getOption("indentWithTabs") ? "\t".repeat(Math.floor(col / tab)) + " ".repeat(col % tab) : " ".repeat(col);
    if (next != ws) {
      var start = this.indexFromPos(new Pos(line, 0));
      this.$replace(start, start + ws.length, next);
    }
  },
  execCommand: function (name) {
    if (CodeMirror.commands.hasOwnProperty(name) && CodeMirror.commands[name]) CodeMirror.commands[name](this);
    else if (name == "goLineLeft" || name == "goLineRight") {
      var head = this.$ranges[this.$main].head, c = this.host.coords(head);
      var offset = this.host.offsetAt(name == "goLineLeft" ? 0 : 1e7, (c[1] + c[2]) / 2);
      if (name == "goLineRight" && offset > 0 && offset < this.$text.length && this.$text[offset] != "\n") offset--;
      this.$setRanges([{ anchor: offset, head: offset }], 0);
    }
    else console.log(name + " is not implemented");
  },
  setBookmark: function (cursor, options) {
    return new Marker(this, this.indexFromPos(cursor), options && options.insertLeft ? 1 : -1);
  },

  /* the search's highlight */
  addOverlay: function (overlay) {
    var query = overlay.query;
    if (!(query instanceof RegExp)) return;
    this.$overlay = query;
    this.$highlight();
    return query;
  },
  removeOverlay: function () {
    if (!this.$overlay) return;
    this.$overlay = null;
    this.$highlight();
  },
  $highlight: function () {
    this.$overlayDirty = false;
    var flat = [], query = this.$overlay;
    if (query) {
      var re = new RegExp(query.source, query.flags.replace("g", "") + "g"), t = this.$text, m;
      while ((m = re.exec(t)) && flat.length < 40000) {
        if (m[0].length == 0) { re.lastIndex++; continue; }
        flat.push(m.index, m[0].length);
      }
    }
    this.host.highlight(flat);
  },

  /* as CodeMirror 6's search cursor */
  getSearchCursor: function (query, pos) {
    var cm = this, last = null, lastPos = null, afterEmptyMatch = false;
    if (pos.ch == undefined) pos.ch = Number.MAX_VALUE;
    var firstOffset = cm.indexFromPos(pos);
    if (!(query instanceof RegExp)) query = new RegExp(String(query).replace(/[-[\]/{}()*+?.\\^$|]/g, "\\$&"));
    var re = new RegExp(query.source, query.flags.replace("g", "") + "g");
    function nextMatch(from) {
      var t = cm.$text;
      if (from > t.length) return null;
      re.lastIndex = from;
      var m = re.exec(t);
      return m ? { from: m.index, to: m.index + m[0].length, match: m } : null;
    }
    function prevMatch(endAt) {
      if (endAt < 0) return null;
      var hay = cm.$text.slice(0, endAt);
      for (var size = 1;; size++) {
        var start = Math.max(0, endAt - size * 10000), best = null, lastTo = -1, m;
        re.lastIndex = start;
        while ((m = re.exec(hay)) && m.index < endAt) {
          // an empty match right where the one before it ended is no match, as CodeMirror 6's RegExpCursor has it
          if (m[0].length || m.index > lastTo) best = { from: m.index, to: m.index + m[0].length, match: m };
          lastTo = m.index + m[0].length;
          if (m[0].length == 0) { if (re.lastIndex >= hay.length) break; re.lastIndex++; }
        }
        if (best && (start == 0 || best.from > start + 10)) return best;
        if (start == 0) return null;
      }
    }
    return {
      findNext: function () { return this.find(false); },
      findPrevious: function () { return this.find(true); },
      find: function (back) {
        if (back) last = prevMatch(last ? (afterEmptyMatch ? last.to - 1 : last.from) : firstOffset);
        else last = nextMatch(last ? (afterEmptyMatch ? last.to + 1 : last.to) : firstOffset);
        lastPos = last && { from: cm.posFromIndex(last.from), to: cm.posFromIndex(last.to), match: last.match };
        afterEmptyMatch = last ? last.from == last.to : false;
        return last && last.match;
      },
      from: function () { return lastPos && lastPos.from; },
      to: function () { return lastPos && lastPos.to; },
      replace: function (text) {
        if (!last) return;
        cm.$replace(last.from, last.to, text);
        last.to = last.from + text.length;
        if (lastPos) lastPos.to = cm.posFromIndex(last.to);
      },
      get match() { return lastPos && lastPos.match; }
    };
  },

  /* geometry, asked of the view: coordinates are its own, top-left origin */
  findPosV: function (start, amount, unit, goalColumn) {
    var offset = this.indexFromPos(start), len = this.$text.length, c = this.host.coords(offset);
    var x = goalColumn != null ? goalColumn : c[0], lineHeight = (c[2] - c[1]) || this.defaultTextHeight();
    var y = (c[1] + c[2]) / 2, step = unit == "page" ? this.getScrollInfo().clientHeight : lineHeight;
    var count = Math.round(Math.abs(amount)), dir = amount > 0 ? 1 : -1;
    var top = this.host.coords(0)[1], bottom = this.host.coords(len)[2];   // the text's, inside the view's inset
    var res;
    if (unit == "page") {
      for (var i = 0; i < count; i++) y += dir * step;
      res = y < top ? 0 : y > bottom ? len : this.host.offsetAt(x, y);
    } else {   // from the line's edge: a step of a tall line's height (a heading written live) passed over a short line
               // under it
      var at = offset;
      for (var i = 0; i < count; i++) {
        var cc = this.host.coords(at), yy = dir > 0 ? cc[2] + 1 : cc[1] - 1;
        if (yy < top) { at = 0; break; }
        if (yy > bottom) { at = len; break; }
        at = this.host.offsetAt(x, yy);
      }
      res = at;
    }
    var pos = this.posFromIndex(res);
    if ((amount < 0 && res == 0 && goalColumn != 0 && start.line == 0 && start.ch != 0) ||
        (amount > 0 && res == len && pos.ch != goalColumn && start.line == pos.line)) pos.hitSide = true;
    return pos;
  },
  charCoords: function (pos) {
    var c = this.host.coords(this.indexFromPos(pos));
    return { left: c[0], top: c[1], bottom: c[2] };
  },
  coordsChar: function (coords) { return this.posFromIndex(this.host.offsetAt(coords.left, coords.top)); },
  getScrollInfo: function () {
    var s = this.host.scrollInfo();
    return { left: s[0], top: s[1], width: s[2], height: s[3], clientWidth: s[4], clientHeight: s[5] };
  },
  scrollTo: function (x, y) { this.host.scrollTo(x == null ? NaN : x, y == null ? NaN : y); },
  scrollIntoView: function (pos, margin) {
    this.host.scrollToOffset(pos ? this.indexFromPos(pos) : this.$ranges[this.$main].head, margin || 0);
  },
  getWrapperElement: function () { return this.$wrapper; },
  getMode: function () { return { name: this.getOption("mode") }; },
  /* the suite's, to test wrapped lines and pages */
  setSize: function (w, h) { this.host.setSize(w == null ? NaN : +w, h == null ? NaN : +h); },
  refresh: function () {},
  destroy: function () { this.removeOverlay(); },
  getLastEditEnd: function () { return this.posFromIndex(this.$lastChangeEndOffset); },

  /* the host's report of every change, the view's own too (typing, an input method, undo). origin: "+input" for
     typing, "*compose" while an input method composes (which vim does not record for its dot repeat), none for the
     engine's own edits, as CodeMirror 6 gives none */
  $applyChange: function (from, removed, text, origin) {
    var t = this.$text;
    // the text storage reports whole paragraphs (an h typed before a line's end as "\n" becoming "h\n"), and vim
    // would record all of it
    var old = t.slice(from, from + removed), end = 0;
    while (end < old.length && end < text.length && old[old.length - 1 - end] == text[text.length - 1 - end]) end++;
    var start = 0;
    while (start < old.length - end && start < text.length - end && old[start] == text[start]) start++;
    from += start;
    removed -= start + end;
    text = text.slice(start, text.length - end);
    if (!removed && !text) return;
    this.$text = t.slice(0, from) + text + t.slice(from + removed);
    this.$starts = null;
    var c = { from: from, removed: removed, ins: text.length };
    for (var id in this.marks) this.marks[id].update(c);
    if (this.$lineHandles) this.$lineHandles.forEach(function (h) {
      if (h.offset != null) h.offset = mapPos(h.offset, c, 1, TRACK_AFTER);
    });
    this.$ranges = this.$ranges.map(function (r) { return mapRange(r, c); });
    this.$selDirty = true;
    if (this.virtualSelection) this.virtualSelection.ranges = this.virtualSelection.ranges.map(function (r) { return r && mapRange(r, c); });
    var op = this.curOp = this.curOp || {};
    if (op.$changeStart == null || op.$changeStart > from) op.$changeStart = from;
    this.$lastChangeEndOffset = from + text.length;
    var change = { text: text.split("\n"), origin: origin || undefined };
    if (!op.lastChange) op.lastChange = op.change = change;
    else op.lastChange.next = op.lastChange = change;
    if (!op.changeHandlers) op.changeHandlers = this._handlers.change && this._handlers.change.slice();
    if (this.$overlay) this.$overlayDirty = true;
  },
  /* an input method's commit: the text holds it already, reported as composing, which vim does not record; told as
     "+input", the dot repeat records it */
  $commit: function (text) {
    if (!text) return;
    var op = this.curOp = this.curOp || {};
    var change = { text: text.split("\n"), origin: "+input" };
    if (!op.lastChange) op.lastChange = op.change = change;
    else op.lastChange.next = op.lastChange = change;
    if (!op.changeHandlers) op.changeHandlers = this._handlers.change && this._handlers.change.slice();
  },
  /* [location, length] pairs, which do not tell the head */
  $nativeSelection: function (flat) {
    var old = this.$ranges, ranges = [];
    for (var i = 0; i + 1 < flat.length; i += 2) {
      var from = flat[i], to = flat[i] + flat[i + 1], prev = old[i / 2];
      ranges.push(prev && rFrom(prev) == from && rTo(prev) == to ? prev : { anchor: from, head: to });
    }
    if (!ranges.length) return;
    var n = normalize(ranges, 0);
    this.$ranges = n.ranges;
    this.$main = n.main;
    this.onSelectionChange();
  },
  /* called by the host once the view's own event is over */
  $flush: function () {
    if (this.curOp && !this.curOp.isVimOp) this.onBeforeEndOperation();
    this.$syncSelection();
    if (this.$overlayDirty) this.$highlight();
    this.$refresh();
  },

  onChange: function () {},
  onSelectionChange: function () {
    var op = this.curOp = this.curOp || {};
    if (!op.cursorActivityHandlers) op.cursorActivityHandlers = this._handlers.cursorActivity && this._handlers.cursorActivity.slice();
    op.cursorActivity = true;
  },
  operation: function (fn) {
    if (!this.curOp) this.curOp = { $d: 0 };
    this.curOp.$d = (this.curOp.$d || 0) + 1;
    try { var result = fn(); }
    finally {
      if (this.curOp) {
        this.curOp.$d--;
        if (!this.curOp.$d) this.onBeforeEndOperation();
      }
    }
    return result;
  },
  onBeforeEndOperation: function () {
    var op = this.curOp, scroll = false;
    if (op) {
      if (op.change) signalTo(op.changeHandlers, this, op.change);
      if (op.cursorActivity) {
        signalTo(op.cursorActivityHandlers, this, null);
        if (op.isVimOp) scroll = true;
      }
      this.curOp = null;
    }
    this.$syncSelection();
    if (this.$overlayDirty) this.$highlight();
    if (scroll) this.scrollIntoView();
  },
  moveH: function (increment, unit) {
    if (unit == "char") { var cur = this.getCursor(); this.setCursor(cur.line, cur.ch + increment); }
  },
  setOption: function (name, val) { this.options[name] = val; if (name == "keyMap") this.state.keyMap = val; },
  getOption: function (name) {
    switch (name) {
      case "firstLineNumber": return 1;
      case "tabSize": return this.options.tabSize || 4;
      case "indentUnit": return this.options.indentUnit || 2;
      case "indentWithTabs": return !!this.options.indentWithTabs;
      case "readOnly": return !!this.options.readOnly;
      case "textwidth": return this.options.textwidth;
      case "keyMap": return this.state.keyMap || "vim";
    }
    return this.options[name];
  },
  toggleOverwrite: function (on) { this.state.overwrite = on; this.$refresh(); },
  getTokenTypeAt: function () { return ""; },
  overWriteSelection: function (text) {
    var t = this.$text;
    this.$setRanges(this.$ranges.map(function (r) {
      if (r.anchor == r.head && r.head < t.length && t[r.head] != "\n") return { anchor: r.head, head: r.head + 1 };
      return r;
    }), this.$main);
    this.replaceSelection(text);
  },

  /* several selections, as visual block makes */
  isInMultiSelectMode: function () { return this.$ranges.length > 1; },
  virtualSelectionMode: function () { return !!this.virtualSelection; },
  forEachSelection: function (command) {
    this.virtualSelection = { ranges: this.$ranges.slice(), main: this.$main };
    for (var i = 0; i < this.virtualSelection.ranges.length; i++) {
      var range = this.virtualSelection.ranges[i];
      if (!range) continue;
      this.$setRanges([range], 0);
      command();
      this.virtualSelection.ranges[i] = this.$ranges[0];
    }
    var v = this.virtualSelection;
    this.virtualSelection = null;
    this.$setRanges(v.ranges.filter(Boolean), v.main);
  },
  hardWrap: function (options) { return hardWrap(this, options); },

  /* ---------- what the host calls ---------- */

  /* as the CodeMirror 6 plugin's handleKey; false sends the key on to the view, and so to the input method */
  $handleKey: function (e) {
    e.preventDefault = e.stopPropagation = function () {};
    signal(this.$input, "keydown", e);
    var vim = this.state.vim;
    if (!vim) return false;
    var key = Vim.vimKeyFromEvent(e, vim);
    if (!key) return false;
    var cm = this, result;
    if (key == "<Esc>" && !vim.insertMode && !vim.visualMode && this.$overlay) {
      var searchState = vim.searchState_;
      if (searchState) { this.removeOverlay(searchState.getOverlay()); searchState.setOverlay(null); }
    }
    vim.status = (vim.status || "") + key;
    result = Vim.multiSelectHandleKey(this, key, "user");
    vim = Vim.maybeInitVimState_(this);
    if (!result && vim.insertMode && this.state.overwrite) {
      if (e.key && e.key.length == 1 && !/\n/.test(e.key)) { result = true; this.overWriteSelection(e.key); }
      else if (e.key == "Backspace") { result = true; CodeMirror.commands.cursorCharLeft(this); }
    }
    // a native view types at one caret; with several (an insert from visual block) the typing is done here, at each
    if (!result && vim.insertMode && this.$ranges.length > 1 && !e.ctrlKey && !e.metaKey) {
      if (e.key && e.key.length == 1) { result = true; this.replaceSelection(e.key); }
      else if (e.key == "Enter") { result = true; this.replaceSelection("\n"); }
      else if (e.key == "Tab") { result = true; this.replaceSelection("\t"); }
      else if (e.key == "Backspace" || e.key == "Delete") { result = true; CodeMirror.keys[e.key](this); }
    }
    if (result) signal(this, "vim-keypress", key);
    this.$flush();
    return !!result;
  },
  /* a key in the command line, as the CodeMirror 6 adapter's dialog handles one */
  $promptKey: function (type, e, value) {
    var d = this.$dialog;
    if (!d) return false;
    var stopped = false;
    e.preventDefault = function () { stopped = true; };
    e.stopPropagation = function () {};
    e.keyCode = e.key == "Enter" ? 13 : e.key == "Escape" ? 27 : 0;
    d.input.value = value;
    d.input.selectionStart = d.input.selectionEnd = value.length;
    e.target = d.input;
    if (type == "keydown") {
      if (!(d.options.onKeyDown && d.options.onKeyDown(e, d.input.value, d.close))) {
        if (e.keyCode == 13 && d.callback) d.callback(d.input.value);
        if (e.keyCode == 27 || (d.options.closeOnEnter !== false && e.keyCode == 13)) d.close();
      }
    } else if (d.options.onKeyUp) d.options.onKeyUp(e, d.input.value, d.close);
    this.$flush();
    return stopped;
  },
  $refresh: function () {
    var vim = this.state.vim, r = this.$ranges[this.$main], head = r.head, style = "bar";
    if (vim && (!vim.insertMode || this.state.overwrite)) {
      style = this.state.overwrite ? "underline" : vim.status ? "half" : "block";
      // in visual mode the head is past the last character selected, and the cursor is drawn on that character
      if (r.anchor < head && (head >= this.$text.length || this.$text[head] != "\n")) head--;
    }
    var status = vim && !vim.insertMode ? vim.status || "" : "";
    this.host.status(this.$mode, status, head, style);
  },

  openDialog: function (template, callback, options) { return openDialog(this, template, callback, options); },
  openNotification: function (template, options) { return openNotification(this, template, options); }
};

/* ---------- prompts and messages, shown by the view ---------- */

function closeNotification(cm, next) {
  if (cm.state.currentNotificationClose) cm.state.currentNotificationClose();
  cm.state.currentNotificationClose = next;
}
function openNotification(cm, template, options) {
  closeNotification(cm, close);
  cm.$wrapper.appendChild(template);
  var closed = false, timer, duration = options && typeof options.duration !== "undefined" ? options.duration : 5000;
  function close() {
    if (closed) return;
    closed = true;
    clearTimeout(timer);
    template.remove();
    if (cm.$message == template) { cm.$message = null; cm.host.message("", 0); }
  }
  cm.$message = template;
  cm.host.message(template.textContent, duration || -1);
  if (duration) timer = setTimeout(close, duration);
  return close;
}
/* a template with no input ("recording @a") is a message that stays until it is closed */
function openDialog(cm, template, callback, options) {
  options = options || {};
  closeNotification(cm, undefined);
  cm.$wrapper.appendChild(template);
  var input = template.getElementsByTagName("input")[0];
  if (!input) {
    var gone = false;
    cm.$sticky = template;
    cm.host.message(template.textContent, -1);
    return function () {
      if (gone) return;
      gone = true;
      template.remove();
      if (cm.$sticky == template) { cm.$sticky = null; cm.host.message("", 0); }
    };
  }
  var prefix = "", desc = "", seen = false;
  (function walk(n) {
    n.childNodes.forEach(function (c) {
      if (c == input) { seen = true; return; }
      if (c.nodeType == 3) { if (seen) desc += c.data; else prefix += c.data; }
      else walk(c);
    });
  })(template);
  var dialog = { template: template, input: input, callback: callback, options: options, closed: false };
  dialog.close = function (newVal) {
    if (typeof newVal == "string") {
      input.value = newVal;
      cm.host.setPromptValue(newVal);
      return;
    }
    if (dialog.closed) return;
    dialog.closed = true;
    template.remove();
    if (cm.$dialog == dialog) { cm.$dialog = null; cm.state.dialog = null; }
    cm.host.closePrompt();
    signal(cm, "dialog");
    if (!cm.state.dialog) cm.focus();
    if (options.onClose) options.onClose(template);
  };
  if (cm.$dialog) cm.$dialog.close();
  input.value = options.value || "";
  cm.$dialog = dialog;
  cm.state.dialog = template;
  global.document.activeElement = input;
  cm.host.openPrompt(prefix, input.value, desc.trim());
  signal(cm, "dialog");
  return dialog.close;
}

/* ---------- marks ---------- */

function Marker(cm, offset, assoc) {
  this.cm = cm;
  this.id = cm.$mid++;
  this.offset = offset;
  this.assoc = assoc;
  cm.marks[this.id] = this;
}
Marker.prototype.clear = function () { delete this.cm.marks[this.id]; };
Marker.prototype.find = function () { return this.offset == null ? null : this.cm.posFromIndex(this.offset); };
Marker.prototype.update = function (c) { if (this.offset != null) this.offset = mapPos(this.offset, c, this.assoc, TRACK_DEL); };

/* ---------- brackets and wrapping, as the CodeMirror 6 adapter has them ---------- */

var MATCHING = { "(": ")>", ")": "(<", "[": "]>", "]": "[<", "{": "}>", "}": "{<", "<": ">>", ">": "<<" };
function scanForBracket(cm, where, dir, style, config) {
  var maxScanLen = (config && config.maxScanLineLength) || 10000;
  var maxScanLines = (config && config.maxScanLines) || 1000;
  var stack = [], re = (config && config.bracketRegex) || /[(){}[\]]/;
  var lineEnd = dir > 0 ? Math.min(where.line + maxScanLines, cm.lastLine() + 1)
                        : Math.max(cm.firstLine() - 1, where.line - maxScanLines);
  for (var lineNo = where.line; lineNo != lineEnd; lineNo += dir) {
    var line = cm.getLine(lineNo);
    if (!line) continue;
    var pos = dir > 0 ? 0 : line.length - 1, end = dir > 0 ? line.length : -1;
    if (line.length > maxScanLen) continue;
    if (lineNo == where.line) pos = where.ch - (dir < 0 ? 1 : 0);
    for (; pos != end; pos += dir) {
      var ch = line.charAt(pos);
      if (re.test(ch)) {
        var match = MATCHING[ch];
        if (match && (match.charAt(1) == ">") == (dir > 0)) stack.push(ch);
        else if (!stack.length) return { pos: new Pos(lineNo, pos), ch: ch };
        else stack.pop();
      }
    }
  }
  return lineNo - dir == (dir > 0 ? cm.lastLine() : cm.firstLine()) ? false : null;
}
function hardWrap(cm, options) {
  var max = options.column || cm.getOption("textwidth") || 80;
  var allowMerge = options.allowMerge != false;
  var row = Math.min(options.from, options.to), endRow = Math.max(options.from, options.to);
  while (row <= endRow) {
    var line = cm.getLine(row);
    if (line.length > max) {
      var space = findSpace(line, max, 5);
      var indentation = /^\s*/.exec(line)[0];
      /* a break inside the indentation would be broken again for ever; such a line is left long, as Vim leaves it */
      if (space && space.end > indentation.length) {
        cm.replaceRange("\n" + indentation, new Pos(row, space.start), new Pos(row, space.end));
      }
      endRow++;
    } else if (allowMerge && /\S/.test(line) && row != endRow) {
      var nextLine = cm.getLine(row + 1);
      if (nextLine && /\S/.test(nextLine)) {
        var trimmedLine = line.replace(/\s+$/, ""), trimmedNextLine = nextLine.replace(/^\s+/, "");
        var mergedLine = trimmedLine + " " + trimmedNextLine;
        var space = findSpace(mergedLine, max, 5);
        if (space && space.start > trimmedLine.length || mergedLine.length < max) {
          cm.replaceRange(" ", new Pos(row, trimmedLine.length), new Pos(row + 1, nextLine.length - trimmedNextLine.length));
          row--; endRow--;
        } else if (trimmedLine.length < line.length) {
          cm.replaceRange("", new Pos(row, trimmedLine.length), new Pos(row, line.length));
        }
      }
    }
    row++;
  }
  return row;
  function findSpace(line, max, min) {
    if (line.length < max) return;
    var before = line.slice(0, max), after = line.slice(max);
    var spaceAfter = /^(?:(\s+)|(\S+)(\s+))/.exec(after), spaceBefore = /(?:(\s+)|(\s+)(\S+))$/.exec(before);
    var start = 0, end = 0;
    if (spaceBefore && !spaceBefore[2]) { start = max - spaceBefore[1].length; end = max; }
    if (spaceAfter && !spaceAfter[2]) { if (!start) start = max; end = max + spaceAfter[1].length; }
    if (start) return { start: start, end: end };
    if (spaceBefore && spaceBefore[2] && spaceBefore.index > min) return { start: spaceBefore.index, end: spaceBefore.index + spaceBefore[2].length };
    if (spaceAfter && spaceAfter[2]) { start = max + spaceAfter[2].length; return { start: start, end: start + spaceAfter[3].length }; }
  }
}

/* ---------- CodeMirror 5's StringStream, which the ex command parser reads with ---------- */

function StringStream(string, tabSize) {
  this.pos = this.start = 0;
  this.string = string;
  this.tabSize = tabSize || 8;
  this.lineStart = 0;
}
StringStream.prototype = {
  eol: function () { return this.pos >= this.string.length; },
  sol: function () { return this.pos == this.lineStart; },
  peek: function () { return this.string.charAt(this.pos) || undefined; },
  next: function () { if (this.pos < this.string.length) return this.string.charAt(this.pos++); },
  eat: function (match) {
    var ch = this.string.charAt(this.pos), ok;
    if (typeof match == "string") ok = ch == match;
    else ok = ch && (match.test ? match.test(ch) : match(ch));
    if (ok) { ++this.pos; return ch; }
  },
  eatWhile: function (match) { var start = this.pos; while (this.eat(match)) {} return this.pos > start; },
  eatSpace: function () {
    var start = this.pos;
    while (/[\s ]/.test(this.string.charAt(this.pos))) ++this.pos;
    return this.pos > start;
  },
  skipToEnd: function () { this.pos = this.string.length; },
  skipTo: function (ch) { var found = this.string.indexOf(ch, this.pos); if (found > -1) { this.pos = found; return true; } },
  backUp: function (n) { this.pos -= n; },
  column: function () { return countColumn(this.string, this.start, this.tabSize); },
  indentation: function () { return countColumn(this.string, /^\s*/.exec(this.string)[0].length, this.tabSize); },
  match: function (pattern, consume, caseInsensitive) {
    if (typeof pattern == "string") {
      var cased = function (s) { return caseInsensitive ? s.toLowerCase() : s; };
      if (cased(this.string.substr(this.pos, pattern.length)) == cased(pattern)) {
        if (consume !== false) this.pos += pattern.length;
        return true;
      }
    } else {
      var match = this.string.slice(this.pos).match(pattern);
      if (match && match.index > 0) return null;
      if (match && consume !== false) this.pos += match[0].length;
      return match;
    }
  },
  current: function () { return this.string.slice(this.start, this.pos); }
};
function countColumn(string, end, tabSize) {
  var n = 0;
  for (var i = 0; i < end; i++) n = string[i] == "\t" ? n + tabSize - (n % tabSize) : n + 1;
  return n;
}

/* ---------- the constructor's statics ---------- */

/* the view's undo manager, grouped by the host: a vim command, or an insert to its Esc, is one step; the cursor then
   goes to where the change began, as vim expects */
function runHistory(cm, undo) {
  if (cm.curOp) cm.curOp.$changeStart = undefined;
  if (undo) cm.host.undo(); else cm.host.redo();
  var start = cm.curOp && cm.curOp.$changeStart;
  if (start != null) cm.$setRanges([{ anchor: start, head: start }], 0);
}
function lineIndentation(cm, offset) {
  var pos = cm.posFromIndex(offset);
  return /^[ \t]*/.exec(cm.getLine(pos.line).slice(0, pos.ch))[0];
}
function deleteBy(cm, dir) {
  var t = cm.$text, ranges = cm.$ranges.slice();
  cm.operation(function () {
    for (var i = ranges.length - 1; i >= 0; i--) {
      var r = ranges[i], from = rFrom(r), to = rTo(r);
      if (from == to) {
        if (dir < 0) from = Math.max(0, from - (/[\uDC00-\uDFFF]/.test(t[from - 1]) && from > 1 ? 2 : 1));
        else to = Math.min(t.length, to + (/[\uD800-\uDBFF]/.test(t[to]) ? 2 : 1));
      }
      if (from != to) cm.$replace(from, to, "");
    }
  });
}

CodeMirror.isMac = true;
CodeMirror.version = "6-native";
CodeMirror.Pos = Pos;
CodeMirror.StringStream = StringStream;
CodeMirror.commands = {
  undo: function (cm) { runHistory(cm, true); },
  redo: function (cm) { runHistory(cm, false); },
  /* as CodeMirror 6 with no language */
  newlineAndIndent: function (cm) { cm.replaceSelection("\n" + lineIndentation(cm, cm.$ranges[cm.$main].head)); },
  cursorCharLeft: function (cm) {
    var head = cm.$ranges[cm.$main].head;
    var line = cm.posFromIndex(head);
    if (line.ch > 0) cm.$setRanges([{ anchor: head - 1, head: head - 1 }], 0);
  },
  indentAuto: function () {},
  toggleLineComment: function () {},
  newlineAndIndentContinueComment: undefined,
  save: function (cm) { cm.host.save(); }
};
CodeMirror.keys = {
  Backspace: function (cm) { deleteBy(cm, -1); },
  Delete: function (cm) { deleteBy(cm, 1); },
  Left: function (cm) { var h = Math.max(0, cm.$ranges[cm.$main].head - 1); cm.$setRanges([{ anchor: h, head: h }], 0); },
  Right: function (cm) { var h = Math.min(cm.$text.length, cm.$ranges[cm.$main].head + 1); cm.$setRanges([{ anchor: h, head: h }], 0); }
};
CodeMirror.isWordChar = function (ch) { return wordChar.test(ch); };
CodeMirror.addClass = function () {};
CodeMirror.rmClass = function () {};
CodeMirror.e_preventDefault = function (e) { if (e && e.preventDefault) e.preventDefault(); };
CodeMirror.e_stop = function (e) {
  if (e && e.stopPropagation) e.stopPropagation();
  if (e && e.preventDefault) e.preventDefault();
};
CodeMirror.lookupKey = function (key, map, handle) {
  var result = CodeMirror.keys[key];
  if (!result && /^Arrow/.test(key)) result = CodeMirror.keys[key.slice(5)];
  if (result) handle(result);
};
CodeMirror.on = on;
CodeMirror.off = off;
CodeMirror.signal = signal;
CodeMirror.findMatchingTag = function () { return null; };
CodeMirror.findEnclosingTag = function () { return undefined; };
CodeMirror.keyName = undefined;

var Vim = initVim(CodeMirror);
CodeMirror.Vim = Vim;
global.CodeMirror = CodeMirror;
global.Vim = Vim;

/* the host's way in */
CodeMirror.$make = function (host, options) {
  var cm = new CodeMirror(host);
  for (var k in options || {}) cm.options[k] = options[k];
  Vim.enterVimMode(cm);
  cm.$refresh();
  return cm;
};

})(this);
