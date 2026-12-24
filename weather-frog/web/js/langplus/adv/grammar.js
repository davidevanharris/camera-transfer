// Language Animals levels 3 to 6: grammar points and the grammar reference (spec section 6, screen 4).
// The reference lists every point of the levels the learner may see, grouped by level, with a search box that
// ignores accents and case. Levels not opened yet are listed from the framework's plan; opening a point fetches
// its level file. A point shows its explanation in English and in the language, its table, its examples and
// "Practise this" (drills made from its table).
import { h, tx, en, both, speaker, focus, dirOf } from "./ui.js";
import { searchGrammar, tableDrills } from "./core.js";

/** pointView(ctx, entry, { onPractise }) -> an element for one grammar point of a level file. */
export function pointView(ctx, g, { onPractise, plan } = {}) {
  const code = ctx.code;
  const box = h("section", { class: "lpa-point", "data-lpa-point": g.id || "" });
  box.appendChild(h("h4", { class: "lpa-h4", tabindex: "-1" }, both(code, g.title)));
  if (plan && plan.note) box.appendChild(h("p", { class: "lpa-small", text: plan.note }));
  if (g.explain) {
    if (g.explain.en) box.appendChild(h("p", { class: "lpa-explain" }, en(g.explain.en)));
    if (g.explain.t && g.explain.t !== g.explain.en) box.appendChild(h("details", { class: "lpa-details" }, h("summary", { text: "The same in the language" }), h("p", { class: "lpa-explain", lang: code, dir: dirOf(code) }, tx(code, g.explain.t))));
  }
  const t = g.table && typeof g.table === "object" ? g.table : null;
  if (t) {
    const table = h("table", { class: "lpa-table" });
    const cap = t.caption ? [t.caption.en, t.caption.t].filter(Boolean)[0] : "";
    if (cap) table.appendChild(h("caption", { text: cap }));
    table.appendChild(h("thead", null, h("tr", null, h("th", null, ""), (t.cols || []).map((c) => h("th", { scope: "col" }, tx(code, typeof c === "object" && c ? c.t : c))))));
    table.appendChild(h("tbody", null, (t.rows || []).map((r) => h("tr", null, h("th", { scope: "row" }, tx(code, r && r.h)),
      ((r && r.cells) || []).map((c) => h("td", null, tx(code, typeof c === "object" && c ? c.t : c, null, typeof c === "object" && c ? { tr: c.tr } : null)))))));
    box.appendChild(h("div", { class: "lpa-tablewrap" }, table));
  }
  const ex = Array.isArray(g.examples) ? g.examples.filter((e) => e && e.t) : [];
  if (ex.length) box.appendChild(h("ul", { class: "lpa-examples" }, ex.map((e) => h("li", null, h("span", { class: "lpa-ex-t" }, tx(code, e.t, null, { tr: e.tr }), speaker(ctx, e.t, "Hear the example")), e.en ? h("span", { class: "lpa-ex-en" }, en(e.en)) : null))));
  if (t && typeof onPractise === "function" && tableDrills(g, 1, Math.random).length) box.appendChild(h("button", { type: "button", class: "lpa-go", "data-lpa-practise": g.id, onclick: () => onPractise(g) }, "Practise this"));
  return box;
}

/**
 * mountReference(host, ctx, { levels, framework, loadLevel, loaded, onPractise, query }) -> cleanup.
 * levels: the offered study levels; loaded: level documents already in memory; loadLevel(n) -> Promise<doc|null>.
 */
export function mountReference(host, ctx, { levels = [], framework = null, loadLevel, loaded = [], onPractise, query = "" } = {}) {
  const code = ctx.code;
  let docs = loaded.slice(), gone = false;
  const root = h("section", { class: "lpa-ref", "aria-labelledby": "lpaRefTitle" });
  const title = h("h3", { class: "lpa-h", id: "lpaRefTitle", tabindex: "-1", text: "Grammar reference" });
  const search = h("input", { type: "search", class: "lpa-input lpa-search", id: "lpaRefSearch", "aria-label": "Search the grammar", placeholder: "Search, in English or the language", autocomplete: "off" });
  search.value = query;
  const count = h("p", { class: "lpa-sr", role: "status", "aria-live": "polite" });
  const list = h("div", { class: "lpa-reflist" });
  const view = h("div", { class: "lpa-refview", hidden: true });
  root.append(title, h("label", { class: "lpa-label", for: "lpaRefSearch", text: "Search" }), search, count, list, view);
  host.appendChild(root);

  function draw() {
    if (gone) return;
    const allowed = new Set(levels.map(Number));
    const res = searchGrammar(docs, framework, search.value, code).filter((r) => allowed.has(r.level));
    list.textContent = "";
    count.textContent = search.value.trim() ? (res.length ? "Points found are listed below." : "Nothing found. Try fewer words.") : "";
    for (const n of levels.slice().sort((a, b) => a - b)) {
      const mine = res.filter((r) => r.level === n);
      if (!mine.length) continue;
      list.appendChild(h("h4", { class: "lpa-h4", text: `Level ${n}` }));
      list.appendChild(h("ul", { class: "lpa-refitems" }, mine.map((r) => h("li", null, h("button", { type: "button", class: "lpa-refitem", "data-lpa-ref": r.id, onclick: () => open(r) },
        r.entry && r.entry.title ? both(code, r.entry.title) : en((r.plan && r.plan.en) || r.id))))));
    }
  }
  async function open(r) {
    view.hidden = false; view.textContent = "";
    view.appendChild(h("p", { class: "lpa-small", text: "Getting it ready…" }));
    let entry = r.entry;
    if (!entry && typeof loadLevel === "function") {
      const doc = await loadLevel(r.level);
      if (gone) return;
      if (doc) {
        if (!docs.includes(doc)) docs.push(doc);
        for (const u of doc.units || []) for (const g of u.grammar || []) if (g && g.id === r.id) entry = g;
      }
    }
    view.textContent = "";
    const back = h("button", { type: "button", class: "lpa-soft", onclick: () => { view.hidden = true; list.hidden = false; search.hidden = false; draw(); const b = list.querySelector(`[data-lpa-ref="${r.id}"]`); focus(b || search); } }, "Back to the list");
    view.appendChild(back);
    if (entry) view.appendChild(pointView(ctx, entry, { onPractise, plan: r.plan }));
    else view.append(h("h4", { class: "lpa-h4", text: (r.plan && r.plan.en) || r.id }), r.plan && r.plan.note ? h("p", { text: r.plan.note }) : null, h("p", { class: "lpa-small", text: "This level is not ready yet, so only the plan is shown." }));
    list.hidden = true; search.hidden = true;
    focus(view.querySelector("h4"));
  }
  search.addEventListener("input", draw);
  draw();
  focus(title);
  return () => { gone = true; };
}
