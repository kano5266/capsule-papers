/* Capsule Papers' button, in the page: what the page shows, as the user sees it, gathered for Papers, which decides
   (mac/Papers/Retrieval/Inbox.swift). It knows no site: what a site needs fetched, Papers says (plan: Inbox's /plan,
   from mac/Papers/Core/Sources/PapersCore/Retrieval/sites.json). Function declarations alone, so the file may be put in a page again at
   each click. */

/* the page's own paper, as a Material: its meta tags and the page; what the plan asks fetched, the first answer; the
   PDF, the tab's own or the one the page names, else a link of the page's to a PDF (guessed: Papers keeps it only when
   it is the page's paper), fetched with the user's session, and where it is either way */
async function gather(plan) {
  /* every tag, as Papers reads a page it fetches itself: Papers decides which say what */
  const tags = [...document.querySelectorAll("meta[name], meta[property]")]
    .map(m => [m.getAttribute("name") || m.getAttribute("property"), m.getAttribute("content") || ""])
    .filter(([n, v]) => n && v);
  /* schema.org's JSON-LD, written for search engines as the tags are, each script whole */
  for (const sc of document.querySelectorAll('script[type="application/ld+json"]')) tags.push(["application/ld+json", sc.textContent.slice(0, 200000)]);
  const statements = [{ meta: tags, on: location.href }];
  /* the page's text, read by Papers for a DOI its tags do not state (IEEE's) */
  if (document.body) statements.push({ text: document.body.innerText.slice(0, 200000), on: location.href });
  const isPDF = document.contentType === "application/pdf";
  const unless = new Set(((plan && plan.unless) || []).map(n => n.toLowerCase()));
  if (plan && plan.site && !tags.some(([n]) => unless.has(n.toLowerCase()))) {
    for (const u of plan.fetch || []) {
      try {
        const r = await fetch(u, { credentials: "include" });
        if (r.ok) { statements.push({ site: plan.site, answer: await r.text(), on: location.href }); break; }
      } catch (e) {}
    }
  }
  const namedPDF = tags.find(([n]) => /citation_pdf_url$/i.test(n));
  const from = isPDF ? location.href : namedPDF ? new URL(namedPDF[1], location.href).href : null;
  if (from) return { statements, pdf: { data: await pdfAt(from), from } };
  /* none named: the page's own links to a PDF, the first of three that answers with one, and how many there were (a
     page of one paper has few, a list many) */
  const all = pdfLinks(tags), guesses = all.slice(0, 3), among = all.length;
  for (const u of guesses) {
    const data = await pdfAt(u);
    if (data) return { statements, pdf: { data, from: u, guessed: true, among } };
  }
  return { statements, pdf: guesses.length ? { data: null, from: guesses[0], guessed: true, among } : null };
}

/* a PDF's bytes as base64, fetched with the user's session; null for anything that is not a PDF by its bytes (a
   sign-in page sent as one) */
async function pdfAt(u) {
  try {
    const r = await fetch(u, { credentials: "include" });
    const bytes = new Uint8Array(await r.arrayBuffer());
    if (!String.fromCharCode(...bytes.slice(0, 1024)).includes("%PDF-")) return null;
    let s = "";
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(s);
  } catch (e) { return null; }
}

/* the page's links to a PDF, where it names none for indexers (ACM's pages): an alternate typed as a PDF, then links
   labelled PDF or going to one (ending .pdf, through /pdf/ or /epdf/); those naming the page's own DOI first (ACM's
   /doi/pdf/<doi>). Guesses: a page lists other papers' PDFs too, so Papers keeps one only when it is the page's paper,
   or, on a page that names none, when the page has few. Papers' own rule for a page it fetches (Fetch.links), the same
   written in the page's language */
function pdfLinks(tags) {
  const doi = (tags.map(([, v]) => (v.match(/10\.\d{4,9}\/[^\s"<>]+/) || [])[0]).find(Boolean) || "").toLowerCase();
  const seen = new Set([location.href]), out = [];
  const add = (href, rank) => {
    try {
      const u = new URL(href, location.href);
      if (!/^https?:$/.test(u.protocol) || seen.has(u.href)) return;
      seen.add(u.href);
      const own = doi && decodeURIComponent(u.href).toLowerCase().includes(doi);
      out.push([own ? rank - 10 : rank, out.length, u.href]);
    } catch (e) {}
  };
  for (const l of document.querySelectorAll('link[type="application/pdf"][href]')) add(l.getAttribute("href"), 0);
  for (const a of document.querySelectorAll("a[href]")) {
    const label = [a.textContent, a.title, a.getAttribute("aria-label")].join(" ");
    if (/\bpdf\b/i.test(label) || /\.pdf$|\/e?pdf(\/|$)/i.test(a.pathname || "")) add(a.getAttribute("href"), 1);
  }
  return out.sort((x, y) => x[0] - y[0] || x[1] - y[1]).map(x => x[2]);
}
