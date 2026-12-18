/* Capsule Papers' button: what the page shows (page.js, run in the page) sent to Papers, which decides
   (mac/Papers/Retrieval/Inbox.swift); nothing is decided here, and what a site needs fetched Papers says first (/plan). */
const PAPERS = "http://127.0.0.1:23120";
/* Safari names the extensions' API browser, Chrome chrome */
const api = globalThis.browser ?? globalThis.chrome;
/* Chrome's popup is an opaque window, with no glass to frame the card: its ground there is Papers' wash (popup.html).
   Told by the page's own address, as Chrome names its API browser too */
if (location.protocol === "chrome-extension:") document.documentElement.classList.add("chrome");
const $ = id => document.getElementById(id);
/* the words in the browser's language (_locales/<language>/messages.json) */
const t = (key, ...subs) => api.i18n.getMessage(key, subs.map(String)) || key;
/* a step Papers tells (Saving.Step's key), in words */
const stepWords = p => t("step" + p.step[0].toUpperCase() + p.step.slice(1), ...(p.service ? [p.service] : []));
/* the save as a track of four stages: done a blue check, now a ring that
   pulses, to come hollow, a PDF the page did not give a grey minus, a stop in the tags' soft orange; the words of what
   Papers does under it (Inbox's /progress, asked every 0.4 s), the seconds from 5 s. Shown only after 0.3 s, so a
   quicker save goes straight to the paper; once saved, it gives way to the paper in one motion */
const STAGES = ["Page", "PDF", "Record", "Saved"], LABEL = { Page: "stagePage", PDF: "stagePDF", Record: "stageRecord", Saved: "stageSaved" };
const ICON = {
  Page: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2.5" width="12" height="11" rx="2"/><path d="M2 6h12M5 9h6M5 11.2h4"/></svg>',
  PDF: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4 1.8h5.5L12.5 5v9.2H4z"/><path d="M9.5 1.8V5h3M6 8.5h4.5M6 11h3"/></svg>',
  Record: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><circle cx="7" cy="7" r="4.3"/><path d="M10.2 10.2l3.6 3.6"/></svg>',
  Saved: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3 2.5h2.5v11H3zM6.8 2.5h2.5v11H6.8z"/><path d="M10.6 3.3l2.3-.6 2.4 10.2-2.3.6z"/></svg>',
};
const MARK = {
  done: '<svg viewBox="0 0 10 10" width="13" height="13" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2.2 5.3l1.9 1.9 3.8-4.2"/></svg>',
  skip: '<svg viewBox="0 0 10 10" width="10" height="10" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round"><path d="M2.8 5h4.4"/></svg>',
  fail: '<svg viewBox="0 0 10 10" width="12" height="12" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3 3l4 4M7 3l-4 4"/></svg>',
};
const track = {
  start: Date.now(), pdf: false, stage: 0,
  draw() {
    $("track").textContent = "";
    const rail = document.createElement("div"); rail.className = "rail";
    const fill = document.createElement("div"); fill.className = "fill"; rail.append(fill); $("track").append(rail);
    STAGES.forEach(name => {
      const n = document.createElement("div"); n.className = "node pending";
      const m = document.createElement("div"); m.className = "mark"; m.innerHTML = ICON[name];
      const l = document.createElement("div"); l.className = "label"; l.textContent = t(LABEL[name]);
      n.append(m, l); $("track").append(n);
    });
    setTimeout(() => $("progress").classList.remove("hidden"), 300);
    this.clock = setInterval(() => { const n = Math.floor((Date.now() - this.start) / 1000); $("secs").textContent = n >= 5 ? t("seconds", n) : ""; }, 250);
  },
  set(i, state) {
    const n = $("track").querySelectorAll(".node")[i], m = n.querySelector(".mark");
    n.className = "node " + state;
    m.innerHTML = MARK[state] || ICON[STAGES[i]];
    const reached = [...$("track").querySelectorAll(".node")].reduce((k, x, j) => /done|skip/.test(x.className) ? j : k, -1);
    $("track").querySelector(".fill").style.width = Math.max(0, Math.min(3, reached)) / 3 * 100 + "%";
  },
  /* stage i under way: those before it done, a PDF never asked for passed over */
  at(i, words) {
    this.stage = i;
    STAGES.forEach((_, j) => this.set(j, j < i ? (j === 1 && !this.pdf ? "skip" : "done") : j === i ? "now" : "pending"));
    if (words) $("words").textContent = words;
  },
  stop() { clearInterval(this.clock); clearInterval(this.asking); $("secs").textContent = ""; },
  failed(i, words, hint = "") {
    this.stop(); this.at(i); this.set(i, "fail");
    $("words").textContent = words; $("more").textContent = hint;
    $("progress").classList.remove("hidden");
  },
  /* the paper in the track's place, in one motion: the card's height from the one to the other */
  saved(status, fill) {
    this.stop();
    STAGES.forEach((_, j) => this.set(j, j === 1 && !this.pdf ? "skip" : "done"));
    const card = $("card"), shown = !$("progress").classList.contains("hidden");
    $("status").textContent = status; fill();
    if (!shown) { $("progress").hidden = true; $("paper").hidden = false; return; }
    setTimeout(() => {
      const from = card.offsetHeight;
      $("progress").hidden = true; $("paper").hidden = false;
      const to = card.offsetHeight;
      $("progress").hidden = false;
      card.style.height = from + "px"; card.classList.add("moving");
      $("paper").style.opacity = "0"; $("paper").style.transform = "translateY(8px)";
      card.offsetHeight;
      card.style.height = to + "px";
      $("progress").style.opacity = "0"; $("progress").style.transform = "translateY(-8px)";
      $("paper").style.opacity = "1"; $("paper").style.transform = "none";
      setTimeout(() => {
        card.classList.remove("moving"); card.style.height = ""; $("progress").hidden = true;
        $("paper").style.opacity = ""; $("paper").style.transform = "";
      }, 360);
    }, 350);
  },
};

/* Papers' answer, as a message's key */
const said = { new: "added", updated: "updated", unchanged: "unchanged", published: "published", kept: "kept", none: "none", failed: "failed" };

/* the paper's tags, and those Papers offers it, chosen here as it is saved, drawn as Papers' Info draws them: a click
   puts one on or takes it off at once, so a popup closed loses nothing, and a tag taken off stays, faint, to be put
   back; the + types any tag, the library's holding
   what is typed offered under it (Tab takes the first, Return adds, Esc leaves) */
const TINTS = {   /* Papers' tag tints (Tags.swift, TagTint): plain by day, plain at night, the dot */
  red: ["ffd9d4", "66322f", "ed756e"], orange: ["ffddc4", "623818", "e48233"], yellow: ["f1e7bd", "504307", "bc9c00"],
  green: ["d0f1d0", "284e29", "5bb661"], mint: ["c3f3e1", "03503d", "00bb90"], teal: ["bcf2f2", "005050", "00babb"],
  cyan: ["bef0ff", "004c5f", "00b2de"], blue: ["d0e8ff", "29446b", "609efa"], indigo: ["dee3ff", "3c3e6b", "8d92f9"],
  purple: ["f2ddff", "503861", "bb82e3"], pink: ["ffd8eb", "613249", "e274ab"], brown: ["f6e2d3", "543f2e", "bf9572"]
};
const night = matchMedia("(prefers-color-scheme: dark)");

function tagging(j) {
  let tags = j.tags || [], typing = null;
  const known = j.known || [], colors = j.colors || {}, why = {};
  (j.suggested || []).forEach(o => { why[o.tag] = o.why; });
  /* every tag shown stays in the row, on (full) or off (faint), so a click takes it off or puts it back */
  const shown = [...tags, ...(j.suggested || []).map(o => o.tag).filter(t => !tags.includes(t))];
  const set = async next => {
    try {
      const r = await fetch(`${PAPERS}/tags`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ key: j.key, tags: next }) });
      if (r.ok) tags = (await r.json()).tags;
    } catch (e) {}
    draw();
  };
  const chip = (name, kind, why) => {
    const t = TINTS[colors[name]], b = document.createElement("span");
    b.className = "tag " + kind;
    b.style.setProperty("--plain", t ? "#" + t[night.matches ? 1 : 0] : "color-mix(in srgb, CanvasText 8%, transparent)");
    if (t) b.style.setProperty("--mark", "#" + t[2]);
    const dot = document.createElement("span"); dot.className = "dot" + (t ? "" : " none");
    b.append(dot, document.createTextNode(name));
    if (why) b.title = why;
    b.onclick = () => set(kind === "on" ? tags.filter(x => x !== name) : [...tags, name]);
    return b;
  };
  const add = () => {
    const name = (typing || "").trim().split("/").map(p => p.trim()).filter(Boolean).join("/").replace(/,/g, " ");
    typing = null;
    if (name && !shown.includes(name)) shown.push(name);
    if (name && !tags.includes(name)) set([...tags, name]); else draw();
  };
  const matches = () => typing ? known.filter(t => t.toLowerCase().includes(typing.trim().toLowerCase()) && !tags.includes(t)).slice(0, 6) : [];
  const draw = () => {
    const row = $("tags"); row.textContent = "";
    shown.forEach(t => row.append(chip(t, tags.includes(t) ? "on" : "offered", why[t])));
    if (typing === null) {
      const plus = document.createElement("button"); plus.className = "plus"; plus.textContent = "+"; plus.title = t("addTag");
      plus.onclick = () => { typing = ""; draw(); };
      row.append(plus);
    } else {
      const f = document.createElement("input"); f.className = "field"; f.placeholder = t("tag"); f.value = typing;
      f.oninput = () => { typing = f.value; drawTyped(); };
      f.onkeydown = e => {
        if (e.key === "Enter") add();
        else if (e.key === "Escape") { e.preventDefault(); typing = null; draw(); }
        else if (e.key === "Tab" && matches().length) { e.preventDefault(); typing = matches()[0]; add(); }
      };
      row.append(f); f.focus();
    }
    drawTyped();
  };
  const drawTyped = () => {
    const row = $("typed"); row.textContent = "";
    matches().forEach(t => { const c = chip(t, "match"); c.onmousedown = e => { e.preventDefault(); typing = t; add(); }; row.append(c); });
  };
  night.onchange = draw;
  draw();
}

(async () => {
  track.draw(); track.at(0, t("stepReadingPage"));
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  let sent, plan = {};
  try { plan = await (await fetch(`${PAPERS}/plan?url=${encodeURIComponent(tab.url || "")}`)).json(); }
  catch (e) { track.failed(0, t("notOpen"), t("notOpenHint")); return; }
  try {
    await api.scripting.executeScript({ target: { tabId: tab.id }, files: ["page.js"] });
    const [{ result }] = await api.scripting.executeScript({ target: { tabId: tab.id }, func: p => gather(p), args: [plan] });
    sent = result;
  } catch (e) {   /* a page the button cannot read (Safari's own PDF view): its address alone */
    const pdf = /\.pdf($|[?#])/i.test(tab.url || "") ? { data: null, from: tab.url } : null;
    sent = { statements: [{ meta: [], on: tab.url }], pdf };
  }
  if (sent.pdf && sent.pdf.data) track.pdf = true;   /* the PDF the page gave, read here with the page */
  track.asking = setInterval(async () => {
    try {
      const p = await (await fetch(`${PAPERS}/progress`)).json();
      if (p.stage === undefined) return;
      track.pdf = track.pdf || p.pdf;
      track.at(p.stage, p.step ? stepWords(p) : "");
    } catch (e) {}
  }, 400);
  try {
    const r = await fetch(`${PAPERS}/save`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(sent) });
    const j = await r.json();
    if (!j.key) { track.failed(Math.max(track.stage, 2), t(said[j.status] || "failed")); return; }
    track.pdf = track.pdf || !!j.pdf;
    track.saved(t(said[j.status] || "failed"), () => {
      $("title").textContent = j.title || "";
      $("byline").textContent = [j.byline, j.pdf ? "" : t("noPDF")].filter(Boolean).join(" · ");
      tagging(j);
    });
  } catch (e) {
    track.failed(track.stage, t("notOpen"), t("notOpenHint"));
  }
})();
