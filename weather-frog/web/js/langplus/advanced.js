// Language Animals: study levels 3 to 6 for older learners (docs/language-advanced-spec.md; plan in
// data/lang/advanced-framework.json). A registry feature that is available only when the device's band is
// 11 to 13, 14 to 17, University or Graduate, and the language has a level above 2. Young children never see it:
// with the default band (under 11) this file's tile is not drawn and no level file is asked for.
//
// Screens, all inside the element the registry gives to mount():
//   track    the offered levels with their plain subtitle, "What will I be able to do?", "Saved for offline use"
//   level    ten unit cards, "Grammar reference", "Word list"
//   unit     four tabs: Read, Grammar, Practise, Write
//   and the grammar reference, the reader, the drill engine, the writing desk (files in ./adv/).
// The pure functions are in adv/core.js and are exported again from here for tests.
import { h, tx, en, both, addStyle, notChecked, focus, live, NAMES } from "./adv/ui.js";
import { offeredLevels, trackOrder, buildSet, wordIndex, fold, tableDrills, formDrills, OLDER, LANG_LEVELS, STOP_AT_4_NOTE } from "./adv/core.js";
import { isVoiceless } from "./script.js";
import { loadFramework, loadLevel, loadBasics, levelsListed, isSaved, loadIndex, loadedLevels } from "./adv/load.js";
import { band, advOf, unitState, isMine, toggleMine, record, clearDrafts, draftCount, markGrammar, markSet } from "./adv/state.js";
import { mountDrills } from "./adv/drill.js";
import { mountReader } from "./adv/reader.js";
import { mountReference, pointView } from "./adv/grammar.js";
import { mountDesk } from "./adv/write.js";

export * from "./adv/core.js";
export { loadFramework, loadLevel, loadBasics, levelsListed, isSaved } from "./adv/load.js";

export const TITLE = "Study levels";
export const ICON = "land:panama";
const SUBTITLE = { 3: "Everyday language", 4: "Telling, explaining, giving reasons", 5: "Articles and argument", 6: "Graduate reading and writing" };
const KIND = { dialogue: "Dialogue", message: "Message", reading: "Reading", fieldnote: "Field notes", article: "Article", opinion: "Opinion", datanote: "Data note", essay: "Essay", abstract: "Abstract" };
const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);

let listedCache = null; // index.json "levels", once read (available() must answer at once)
loadIndex().then((i) => { listedCache = i && isObj(i.levels) ? i.levels : {}; }).catch(() => { listedCache = {}; });

/** available(ctx): only for an older band, and only when the language has a level above 2. */
export function available(ctx) {
  let b = "u11";
  try { const s = ctx && ctx.store && typeof ctx.store.settings === "function" ? ctx.store.settings() : null; b = s && isObj(s.learner) && OLDER.includes(s.learner.band) ? s.learner.band : band(); } catch (e) { b = band(); }
  if (!OLDER.includes(b)) return false;
  const code = ctx && ctx.code;
  const listed = listedCache && Array.isArray(listedCache[code]) ? listedCache[code] : listedCache ? [] : LANG_LEVELS[code] || [];
  return offeredLevels(b, code, null, listedCache ? listed : undefined).some((n) => n >= 3);
}

function mount(el, ctx) {
  addStyle();
  const code = ctx.code, lang = NAMES[code] || code;
  let gone = false, cleanup = null, fw = null, present = [];
  const hist = []; // a stack of views: { name, ...args }
  const root = h("div", { class: "lpa-root", "data-lpa-code": code });
  const top = h("div", { class: "lpa-top" });
  const main = h("div", { class: "lpa-main" });
  const say = live();
  root.append(top, main, say);
  el.appendChild(root);

  const levels = () => offeredLevels(band(), code, fw, present);
  const study = () => trackOrder(band(), levels());

  function go(view, replace = false) { if (replace) hist.pop(); hist.push(view); render(); }
  function back() { if (hist.length > 1) { hist.pop(); render(); } else close(); }
  function close() { try { ctx.close(); } catch (e) { /* ignore */ } }
  function clear() { if (typeof cleanup === "function") { try { cleanup(); } catch (e) { /* ignore */ } } cleanup = null; main.textContent = ""; try { ctx.stopSaying(); } catch (e) { /* ignore */ } }
  function render() {
    if (gone) return;
    clear();
    const v = hist[hist.length - 1];
    root.setAttribute("data-lpa-view", v.name);
    top.textContent = "";
    top.append(
      h("button", { type: "button", class: "lpa-close", id: "lpaClose", "aria-label": "Close study levels", onclick: close }, "✕"),
      hist.length > 1 ? h("button", { type: "button", class: "lpa-back", id: "lpaBack", onclick: back }, "‹ Back") : null);
    const fn = VIEWS[v.name] || VIEWS.track;
    const r = fn(v);
    if (r && typeof r.then === "function") r.catch(() => { main.textContent = ""; main.appendChild(h("p", { text: "Something went wrong. Go back and try again." })); });
  }

  const VIEWS = {
    // ---------------- 1. track ----------------
    track() {
      const title = h("h2", { class: "lpa-h", id: "lpaTrackTitle", tabindex: "-1", text: `Study levels in ${lang}` });
      main.appendChild(title);
      const list = study();
      if (!list.length) { main.appendChild(h("p", { text: "There is no study level for this language and age yet." })); return; }
      const ul = h("ul", { class: "lpa-levels" });
      const plan = (n) => (fw ? (fw.levels || []).find((L) => L && L.level === n) : null);
      for (const n of list) {
        const p = plan(n), mine = advOf(code);
        const saved = h("span", { class: "lpa-saved", "data-lpa-saved": String(n) });
        isSaved(code, n).then((ok) => { if (ok) saved.textContent = "Saved for offline use"; });
        const cando = p && Array.isArray(p.cando) ? p.cando.filter((c) => c && c.en) : [];
        ul.appendChild(h("li", { class: "lpa-level" + (mine && mine.level === n ? " is-mine" : ""), "data-lpa-level": String(n) },
          h("button", { type: "button", class: "lpa-levelbtn", "data-lpa-open-level": String(n), onclick: () => go({ name: "level", n }) },
            h("span", { class: "lpa-levelname", text: `Level ${n}` }), h("span", { class: "lpa-levelsub", text: (p && p.plain) || SUBTITLE[n] || "" }),
            mine && mine.level === n ? h("span", { class: "lpa-small", text: "Your starting level" }) : null),
          saved,
          cando.length ? h("details", { class: "lpa-details" }, h("summary", { text: "What will I be able to do?" }), h("ul", null, cando.map((c) => h("li", { text: c.en })))) : null));
      }
      main.appendChild(ul);
      if (code === "bzj") main.appendChild(h("p", { class: "lpa-note", text: "Belize Kriol goes up to level 4. For reading and writing about science, carry on in English: choose English on the Language Animals screen." }));
      else if (STOP_AT_4_NOTE[code]) main.appendChild(h("p", { class: "lpa-note", text: STOP_AT_4_NOTE[code].short }));
      main.appendChild(h("div", { class: "lpa-row" },
        h("button", { type: "button", class: "lpa-soft", id: "lpaFoundations", onclick: () => go({ name: "words", n: 0 }) }, "Foundations: the words of levels 1 and 2"),
        h("button", { type: "button", class: "lpa-soft", id: "lpaRef", onclick: () => go({ name: "ref" }) }, "Grammar reference"),
        h("button", { type: "button", class: "lpa-soft", id: "lpaChange", onclick: () => go({ name: "older" }) }, "Change my age or level"),
        h("button", { type: "button", class: "lpa-soft", id: "lpaAbout", onclick: () => go({ name: "about" }) }, "About these levels")));
      if (draftCount(code)) main.appendChild(clearWriting());
      focus(title);
    },
    // ---------------- 2. level ----------------
    async level({ n }) {
      const title = h("h2", { class: "lpa-h", tabindex: "-1", text: `Level ${n}` });
      main.append(title, h("p", { class: "lpa-small", id: "lpaLoading", text: "Getting this level ready…" }));
      focus(title);
      const doc = await loadLevel(code, n);
      if (gone || cur() !== "level") return;
      main.querySelector("#lpaLoading")?.remove();
      if (!doc) { main.appendChild(h("p", { class: "lpa-note", id: "lpaNotReady", text: "This level is not ready yet." })); return; }
      main.appendChild(h("p", { class: "lpa-levelsub", text: SUBTITLE[n] || "" }));
      const nc = notChecked(doc, code); if (nc) main.appendChild(nc);
      const saved = h("p", { class: "lpa-small lpa-saved" });
      main.appendChild(saved);
      setTimeout(() => isSaved(code, n).then((ok) => { if (ok) saved.textContent = "Saved for offline use"; }), 200);
      main.appendChild(h("div", { class: "lpa-row" },
        h("button", { type: "button", class: "lpa-soft", id: "lpaLevelRef", onclick: () => go({ name: "ref" }) }, "Grammar reference"),
        h("button", { type: "button", class: "lpa-soft", id: "lpaLevelWords", onclick: () => go({ name: "words", n }) }, "Word list")));
      const ul = h("ul", { class: "lpa-units" });
      for (const u of doc.units) {
        const s = unitState(code, u.id);
        const ticks = [s.read.length ? "Read" : null, s.grammar.length ? "Grammar" : null, s.sets ? "Practised" : null, s.wrote.length ? "Wrote" : null].filter(Boolean);
        let pics = null;
        try { pics = h("span", { class: "lpa-unitpics", "aria-hidden": "true" }, ctx.picture("land:" + u.habitat, 64), ctx.picture("animal:" + u.animal, 48)); } catch (e) { pics = null; }
        ul.appendChild(h("li", null, h("button", { type: "button", class: "lpa-unit", "data-lpa-unit": u.id, onclick: () => go({ name: "unit", n, id: u.id, tab: "read" }) },
          pics, h("span", { class: "lpa-unittext" }, h("span", { class: "lpa-unitnum", text: `Unit ${Number(u.id.slice(-2))}` }), both(code, u.title),
            ticks.length ? h("span", { class: "lpa-ticks", text: ticks.map((t) => "✓ " + t).join("  ") }) : null))));
      }
      main.appendChild(ul);
    },
    // ---------------- 3. unit ----------------
    async unit({ n, id, tab }) {
      const doc = await loadLevel(code, n);
      if (gone || cur() !== "unit") return;
      const u = doc && doc.units.find((x) => x.id === id);
      if (!u) { main.appendChild(h("p", { text: "This level is not ready yet." })); return; }
      const title = h("h2", { class: "lpa-h", tabindex: "-1" }, h("span", { class: "lpa-unitnum", text: `Level ${n}, unit ${Number(id.slice(-2))}` }), both(code, u.title));
      main.appendChild(title);
      if (u.topic) main.appendChild(h("p", { class: "lpa-small", text: String(u.topic) }));
      const tabs = [["read", "Read"], ["grammar", "Grammar"], ["practise", "Practise"], ["write", "Write"]];
      const bar = h("div", { class: "lpa-tabs", role: "tablist", "aria-label": "Parts of the unit" });
      const panel = h("div", { class: "lpa-panel", role: "tabpanel", id: "lpaPanel", tabindex: "-1" });
      tabs.forEach(([k, label], i) => {
        const b = h("button", { type: "button", role: "tab", class: "lpa-tab", id: "lpaTab-" + k, "aria-selected": String(k === tab), tabindex: k === tab ? "0" : "-1", "aria-controls": "lpaPanel",
          onclick: () => { hist[hist.length - 1].tab = k; render(); setTimeout(() => focus(document.getElementById("lpaTab-" + k)), 0); },
          onkeydown: (e) => { if (e.key === "ArrowRight" || e.key === "ArrowLeft") { const j = (i + (e.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length; hist[hist.length - 1].tab = tabs[j][0]; render(); setTimeout(() => focus(document.getElementById("lpaTab-" + tabs[j][0])), 0); } } }, label);
        bar.appendChild(b);
      });
      main.append(bar, panel);
      const nc = notChecked(doc, code);
      if (tab === "read") {
        if (nc) panel.appendChild(nc);
        const texts = (u.texts || []).filter((t) => t && Array.isArray(t.body));
        if (!texts.length) panel.appendChild(h("p", { text: "No texts in this unit yet." }));
        const s = unitState(code, u.id);
        panel.appendChild(h("ul", { class: "lpa-texts" }, texts.map((t) => h("li", null, h("button", { type: "button", class: "lpa-textbtn", "data-lpa-open-text": t.id, onclick: () => go({ name: "reader", n, id, text: t.id }) },
          h("span", { class: "lpa-kind", text: KIND[t.kind] || "Text" }), both(code, t.title), s.read.includes(t.id) ? h("span", { class: "lpa-ticks", text: "✓ Read" }) : null)))));
      } else if (tab === "grammar") {
        const gs = (u.grammar || []).filter((g) => g && g.id);
        if (!gs.length) panel.appendChild(h("p", { text: "No grammar points in this unit yet." }));
        for (const g of gs) { panel.appendChild(pointView(ctx, g, { onPractise: (x) => go({ name: "drill", n, id, grammar: x.id }) })); markGrammar(code, u.id, g.id); }
      } else if (tab === "practise") {
        panel.append(h("p", { text: "Sets of ten. Wrong answers come back once later in the set." }),
          h("button", { type: "button", class: "lpa-go", id: "lpaStartSet", onclick: () => go({ name: "drill", n, id }) }, "Start a set"));
        if (!ctx.hasVoice || isVoiceless(code)) panel.appendChild(h("p", { class: "lpa-small", text: "This device has no voice for this language, so listening items are shown as text instead." }));
      } else if (tab === "write") {
        const ws = (u.writing || []).filter((w) => w && w.id);
        if (!ws.length) panel.appendChild(h("p", { text: "No writing task in this unit yet." }));
        panel.appendChild(h("ul", { class: "lpa-texts" }, ws.map((w) => h("li", null, h("button", { type: "button", class: "lpa-textbtn", "data-lpa-open-writing": w.id, onclick: () => go({ name: "desk", n, id, w: w.id }) },
          w.prompt && w.prompt.en ? en(w.prompt.en) : w.id)))));
      }
      if (hist[hist.length - 1].focusTitle !== false) focus(title);
    },
    async reader({ n, id, text }) {
      const doc = await loadLevel(code, n);
      if (gone || cur() !== "reader") return;
      const u = doc && doc.units.find((x) => x.id === id), t = u && (u.texts || []).find((x) => x.id === text);
      if (!t) { main.appendChild(h("p", { text: "This text is not ready yet." })); return; }
      const nc = notChecked(doc, code); if (nc) main.appendChild(nc);
      const index = await indexFor(n);
      if (gone || cur() !== "reader") return;
      cleanup = mountReader(main, ctx, { text: t, unitId: id, level: n, index, doc });
    },
    async drill({ n, id, grammar }) {
      const doc = await loadLevel(code, n);
      if (gone || cur() !== "drill") return;
      const u = doc && doc.units.find((x) => x.id === id);
      if (!u) { main.appendChild(h("p", { text: "This level is not ready yet." })); return; }
      let items;
      if (grammar) { const g = (u.grammar || []).find((x) => x.id === grammar) || findPoint(doc, grammar); items = tableDrills(g, 5, ctx.rand || Math.random); }
      else items = buildSet(u, { size: 10, hasVoice: ctx.hasVoice === true, rng: ctx.rand || Math.random, code, framework: fw, level: n });
      cleanup = mountDrills(main, ctx, items, { level: n, title: grammar ? "Practise this table" : "Practise", onFinish: () => markSet(code, id), onAgain: () => render(), onBack: back });
    },
    async desk({ n, id, w }) {
      const doc = await loadLevel(code, n);
      if (gone || cur() !== "desk") return;
      const u = doc && doc.units.find((x) => x.id === id), wr = u && (u.writing || []).find((x) => x.id === w);
      if (!wr) { main.appendChild(h("p", { text: "This writing task is not ready yet." })); return; }
      cleanup = mountDesk(main, ctx, { writing: wr, unit: u });
    },
    // ---------------- 4. grammar reference ----------------
    async ref() {
      const lv = study();
      const loaded = await loadedLevels(code, lv);
      if (gone || cur() !== "ref") return;
      cleanup = mountReference(main, ctx, { levels: lv, framework: fw, loaded, loadLevel: (n) => loadLevel(code, n),
        onPractise: (g) => { const n = levelOfPoint(g.id); const items = tableDrills(g, 5, ctx.rand || Math.random); go({ name: "drillItems", items, n, title: "Practise this table" }); } });
    },
    drillItems({ items, n, title }) { cleanup = mountDrills(main, ctx, items, { level: n, title, onBack: back, onAgain: () => render() }); },
    // ---------------- word lists (a level, or Foundations: levels 1 and 2) ----------------
    async words({ n }) {
      const title = h("h2", { class: "lpa-h", tabindex: "-1", text: n ? `Level ${n}: word list` : "Foundations: levels 1 and 2" });
      main.append(title);
      focus(title);
      let words = [], docs = [];
      if (n) { const doc = await loadLevel(code, n); if (doc) { docs = [doc]; for (const u of doc.units) for (const w of u.words || []) words.push({ w, key: `v${n}:${w.id}`, unit: u.id }); } }
      else { docs = await loadBasics(code); for (const d of docs) for (const w of d.words || []) if (w && w.t) words.push({ w, key: `w:${w.id}` }); }
      if (gone || cur() !== "words") return;
      if (!words.length) { main.appendChild(h("p", { text: n ? "This level is not ready yet." : "No words found." })); return; }
      const nc = notChecked(docs[0], code); if (nc) main.appendChild(nc);
      const search = h("input", { type: "search", class: "lpa-input lpa-search", id: "lpaWordSearch", "aria-label": "Search the words", placeholder: "Search, in English or the language", autocomplete: "off" });
      const onlyMine = h("input", { type: "checkbox", id: "lpaOnlyMine" });
      const list = h("ul", { class: "lpa-wordlist" });
      const status = h("p", { class: "lpa-sr", role: "status", "aria-live": "polite" });
      main.append(h("label", { class: "lpa-label", for: "lpaWordSearch", text: "Search" }), search, h("p", null, onlyMine, h("label", { for: "lpaOnlyMine", text: " Only my words" })), status,
        h("div", { class: "lpa-row" }, h("button", { type: "button", class: "lpa-go", id: "lpaWordPractise", onclick: () => practiseWords() }, "Practise these words")), list);
      const shown = () => { const q = fold(search.value, code); return words.filter(({ w, key }) => (!onlyMine.checked || isMine(code, key)) && (!q || fold([w.t, w.en, w.tr || "", ...(isObj(w.forms) ? Object.values(w.forms).filter((v) => typeof v === "string") : [])].join(" "), code).includes(q))); };
      const draw = () => {
        list.textContent = "";
        const got = shown();
        status.textContent = search.value.trim() ? (got.length ? "" : "Nothing found.") : "";
        for (const { w, key } of got.slice(0, 400)) {
          const btn = h("button", { type: "button", class: "lpa-soft lpa-mine", "aria-pressed": String(isMine(code, key)), "aria-label": `${isMine(code, key) ? "In my words" : "Add to my words"}: ${w.en || w.t}`, onclick: () => { const on = toggleMine(code, key); if (on) record(code, key, "seen"); draw(); } }, isMine(code, key) ? "★" : "☆");
          list.appendChild(h("li", { "data-lpa-word": w.id || "" }, h("span", { class: "lpa-wt" }, tx(code, w.t, null, { tr: w.tr })), h("span", { class: "lpa-wen" }, en(w.en || "")), w.pos ? h("span", { class: "lpa-small", text: ` ${w.pos}` }) : null, btn));
        }
        if (got.length > 400) list.appendChild(h("li", { class: "lpa-small", text: "Search to see more." }));
      };
      search.addEventListener("input", draw); onlyMine.addEventListener("change", draw);
      draw();
      function practiseWords() {
        const pool = shown().map((x) => x.w).filter((w) => w.t && w.en);
        const rng = ctx.rand || Math.random;
        const pick = pool.slice().sort(() => rng() - 0.5).slice(0, 12);
        const items = [];
        for (let i = 0; i + 4 <= pick.length && items.length < 3; i += 4) items.push({ type: "match", id: `m-${i}`, kind: "word-en", pairs: pick.slice(i, i + 4).map((w) => [w.t, w.en]) });
        for (const w of pick.slice(0, 4)) items.push({ type: "lookcover", id: `lc-${w.id}`, t: w.t, tr: w.tr, en: w.en, w: n ? w.id : null });
        if (n) for (const w of pick) { const f = formDrills(w, code, fw, n); if (f.length) items.push(f[0]); if (items.length >= 10) break; }
        go({ name: "drillItems", items: items.slice(0, 10), n: n || null, title: "Practise these words" });
      }
    },
    // ---------------- the older-learner card again ----------------
    async older() {
      const host = h("div");
      main.appendChild(host);
      const m = await import("./adv/older.js");
      if (gone || cur() !== "older") return;
      m.openOlderCard(host, code, { start: "know", back: () => back(), done: () => { hist.length = 0; go({ name: "track" }); } });
    },
    about() {
      const title = h("h2", { class: "lpa-h", tabindex: "-1", text: "About these levels" });
      main.append(title, h("ul", { class: "lpa-about" }, ABOUT.map((t) => h("li", { text: t }))));
      if (STOP_AT_4_NOTE[code]) main.appendChild(h("p", { text: STOP_AT_4_NOTE[code].why }));
      if (code === "bzj") main.appendChild(h("p", { text: "Belize Kriol stops at level 4. Published Kriol is a dictionary, one grammar, a New Testament and a little other writing, and we know of no Kriol words agreed for science, so levels 5 and 6 would have to be made up. They are not offered." }));
      focus(title);
    },
  };
  const cur = () => (hist.length ? hist[hist.length - 1].name : null);
  function findPoint(doc, id) { for (const u of doc.units || []) for (const g of u.grammar || []) if (g && g.id === id) return g; return null; }
  function levelOfPoint(id) { const m = /^g(\d)\./.exec(String(id)); return m ? Number(m[1]) : null; }
  const indexCache = new Map();
  async function indexFor(n) {
    if (indexCache.has(n)) return indexCache.get(n);
    const docs = [...(await loadedLevels(code, study().filter((x) => x <= n))), ...(await loadBasics(code))];
    const idx = wordIndex(docs);
    indexCache.set(n, idx);
    return idx;
  }
  function clearWriting() {
    const zone = h("div", { class: "lpa-row", id: "lpaClearZone" });
    const start = h("button", { type: "button", class: "lpa-soft", id: "lpaClearWriting", onclick: () => {
      zone.textContent = "";
      const keep = h("button", { type: "button", class: "lpa-go", onclick: () => render() }, "Keep my writing");
      zone.append(h("p", { text: `Remove every draft you wrote in ${lang} from this device? It cannot be brought back.` }), keep,
        h("button", { type: "button", class: "lpa-soft", id: "lpaClearYes", onclick: () => { clearDrafts(code); say.textContent = "Your writing is cleared."; render(); } }, "Clear my writing"));
      focus(keep);
    } }, "Clear my writing");
    zone.appendChild(start);
    return zone;
  }

  Promise.all([loadFramework(), levelsListed(code)]).then(([f, p]) => {
    fw = f; present = p;
    if (gone) return;
    go({ name: "track" });
  });
  main.appendChild(h("p", { class: "lpa-small", text: "Getting ready…" }));
  root.__lpa = { go, back, view: () => cur(), hist };
  return () => { gone = true; clear(); };
}

// Our own words (spec section 1, "said honestly"). Writing is never marked by the app.
export const ABOUT = [
  "The levels are named Level 3 to Level 6. Their CEFR letters (A2 to C1) describe the kind of task, not a certificate: the app never tells you what level you are.",
  "All six levels together teach about 3,430 words. Published estimates of the words needed for B2 and C1 vary a great deal, and several are much higher, so levels 5 and 6 mean B2 and C1 tasks inside this app's own subjects (ecology, climate, conservation, geography), not general fluency.",
  "Drills have right answers. Writing has a checklist and a model answer; nothing in the app marks it as good or bad.",
  "Every level file stays marked as not yet checked until a fluent speaker has read it.",
  "Everything stays on this device: your answers, your words and your drafts.",
];

export default { id: "advanced", title: TITLE, icon: ICON, order: 20, available, mount };
