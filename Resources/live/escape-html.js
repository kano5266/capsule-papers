/* escaping for HTML text and quoted attributes, not the Esc key; loaded first (index.html) */
window.esc = s => String(s ?? "").replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;");
