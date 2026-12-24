// Language Animals "plus": the path. The twelve level 2 units in order (data/lang/<code>.level2.json "units"), each
// with its guide animal on its habitat picture, its core words (and a few more), its sentences, its story, its chant
// and its little conversation. A unit opens when the one before it has been explored (every part opened once); the
// "How much do you know?" level opens later units at once (some: three, lots: six). Nothing is scored: a unit that is
// not open yet just says "Coming next".
// Kept: settings "units" = { <code>: { <unit id>: ["words", "phrases", "story", "chant", "talk"] } } (the parts opened).
// Styles: css/units.css, added to the page by this file the first time the path is opened.
import { h } from "./runner.js";
import { fillPhrase, candidates, liveValues } from "./level2.js";
import { graphemes } from "./script.js";

export const TITLE = "Animal path";
export const ICON = "land:panama";
export const SETTING = "units";
// How many units a level opens at once (before any is explored).
export const LEVEL_START = { new: 1, some: 3, lots: 6 };
export const PART_NAMES = { words: "Words", phrases: "Sentences", story: "Story", chant: "Chant", talk: "Talk" };
const CSS_ID = "luCss", CSS_HREF = "css/units.css";

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const str = (v) => (typeof v === "string" ? v : "");
const usableLine = (x) => isObj(x) && x.skip !== true && !!str(x.t).trim();

// ---------------- the path (pure) ----------------
const unitsOf = (doc) => (doc && Array.isArray(doc.units) ? doc.units.filter((u) => isObj(u) && str(u.id)) : []);
/** partsOf(doc, unit) -> the parts this unit has, in order ("story", "chant" and "talk" only when written for it). */
export function partsOf(doc, unit) {
  const id = unit && unit.id, out = ["words", "phrases"];
  if ((doc.stories || []).some((s) => s && s.unit === id)) out.push("story");
  if ((doc.chants || []).some((c) => c && c.unit === id)) out.push("chant");
  if ((doc.conversation || []).some((q) => q && q.unit === id)) out.push("talk");
  return out;
}
/** explored(doc, seen, unitId) -> true when every part of the unit has been opened. seen = { unitId: [parts] }. */
export function explored(doc, seen, unitId) {
  const u = unitsOf(doc).find((x) => x.id === unitId), got = isObj(seen) && Array.isArray(seen[unitId]) ? seen[unitId] : [];
  return !!u && partsOf(doc, u).every((p) => got.includes(p));
}
/** openCount(doc, seen, level) -> how many units are open: the level's start, or one past the explored run from the first unit. */
export function openCount(doc, seen, level) {
  const list = unitsOf(doc);
  let run = 0;
  while (run < list.length && explored(doc, seen, list[run].id)) run++;
  return Math.min(list.length, Math.max(LEVEL_START[level] || 1, run + 1));
}
/** openUnitIds(doc, seen, level) -> the ids of the open units, in order. */
export function openUnitIds(doc, seen, level) { return unitsOf(doc).slice(0, openCount(doc, seen, level)).map((u) => u.id); }
const settingsOf = (ctx) => { try { const s = ctx.store.settings(); return isObj(s) ? s : {}; } catch (e) { return {}; } };
/** What this child has opened in this language: { unitId: [parts] }. */
export function seenOf(ctx) { const m = settingsOf(ctx)[SETTING], v = isObj(m) ? m[ctx.code] : null; return isObj(v) ? v : {}; }
/** The level kept by the "How much do you know?" card, or null. */
export function levelOf(ctx) { const m = settingsOf(ctx).level, v = isObj(m) ? m[ctx.code] : null; return LEVEL_START[v] ? v : null; }
/** openUnits(doc, ctx) -> the open unit ids for this child (level2.js uses it to decide which words join the pack). */
export function openUnits(doc, ctx) { return openUnitIds(doc, seenOf(ctx), levelOf(ctx)); }
/** markSeen(ctx, unitId, part): remembers that a part was opened. Every other language and unit is kept. */
export function markSeen(ctx, unitId, part) {
  const all = isObj(settingsOf(ctx)[SETTING]) ? settingsOf(ctx)[SETTING] : {}, mine = isObj(all[ctx.code]) ? all[ctx.code] : {};
  const got = Array.isArray(mine[unitId]) ? mine[unitId] : [];
  if (got.includes(part)) return false;
  try { ctx.store.setSetting(SETTING, { ...all, [ctx.code]: { ...mine, [unitId]: got.concat(part) } }); } catch (e) { return false; }
  return true;
}

// ---------------- what a unit holds (pure) ----------------
/** taughtBy(doc, unitId, level1Ids) -> Set of word ids a child has met once this unit is done: level 1, and the words and extra words of this unit and every unit before it. */
export function taughtBy(doc, unitId, level1Ids = []) {
  const out = new Set(level1Ids);
  for (const u of unitsOf(doc)) { for (const id of [].concat(u.words || [], u.more || [])) out.add(id); if (u.id === unitId) break; }
  return out;
}
// A word this language really has (level 1, or a level 2 word that is not skipped or empty).
function hasWord(content, id) {
  const l2 = content && content.level2 && content.level2.words;
  return (l2 && !!l2[id]) || (Array.isArray(content.words) && content.words.some((w) => w && w.id === id && str(w.t)));
}
const level1Ids = (content) => (content.words || []).filter((w) => w && w.level !== 2).map((w) => w.id);
/** wordsOf(content, unit, "words" | "more") -> the unit's words this language has, as items { id, t, tr, say, en, icon, sure }. */
export function wordsOf(content, unit, which = "words") {
  const l2 = (content.level2 && content.level2.words) || {};
  return (unit[which] || []).map((id) => l2[id] || (content.words || []).find((w) => w && w.id === id) || null).filter((w) => w && str(w.t));
}
/**
 * storyPages(content, story) -> the pages that can be shown: written (not skipped or empty) and using only words this
 * language has that are taught by the story's own unit or an earlier one. A story with fewer than two such pages is not shown.
 */
export function storyPages(content, story) {
  const doc = content.level2 || {};
  if (!story || !Array.isArray(story.pages)) return [];
  const taught = taughtBy(doc, story.unit, level1Ids(content));
  const pages = story.pages.filter((p) => usableLine(p) && (p.words || []).every((id) => taught.has(id) && hasWord(content, id)));
  return pages.length >= 2 ? pages : [];
}
/** chantLines(chant) -> its four lines when every one is written, else [] (a chant with a missing line is not shown). */
export function chantLines(chant) {
  const lines = chant && Array.isArray(chant.lines) ? chant.lines : [];
  return lines.length && lines.every(usableLine) ? lines : [];
}
/** talkOf(content, unitId) -> the conversation exchanges of the unit whose question and answer are both written and whose words this language has. */
export function talkOf(content, unitId) {
  const doc = content.level2 || {};
  return (doc.conversation || []).filter((q) => q && q.unit === unitId && usableLine(q.q) && usableLine(q.a) && (q.words || []).every((id) => hasWord(content, id)));
}
/** exampleSentences(content, phraseId, { rand, live, max }) -> up to max filled sentences (only ones the filler accepts). */
export function exampleSentences(content, phraseId, { rand = Math.random, live = {}, max = 3 } = {}) {
  const list = candidates(content, phraseId, { live, limit: 200 });
  const out = [], used = new Set();
  for (let i = 0; i < list.length * 2 && out.length < max; i++) {
    const v = list[Math.floor(rand() * list.length) % list.length], s = v && fillPhrase(content, phraseId, v, { live });
    if (s && !used.has(s.t)) { used.add(s.t); out.push(s); }
  }
  return out;
}

// ---------------- the screen ----------------
function addStyles() {
  if (typeof document === "undefined" || document.getElementById(CSS_ID)) return;
  const link = document.createElement("link");
  link.id = CSS_ID; link.rel = "stylesheet"; link.href = CSS_HREF;
  document.head.appendChild(link);
}
const unsure = (x) => (x && x.sure === false ? h("span", { class: "la-unsure", role: "img", "aria-label": "still being checked", title: "still being checked" }) : null);

export function mount(el, ctx) {
  addStyles();
  const content = ctx.content, doc = content.level2;
  let gone = false, view = "path", unitId = null;
  const root = h("div", { class: "lu", "data-lu-view": "path", dir: "ltr" });
  el.appendChild(root);

  const voiced = () => { try { return ctx.hasVoice === true; } catch (e) { return false; } };
  // Hear it (a voice of this language only), or the sound guide for a grown-up to read.
  function hear(text, guide) {
    const wrap = h("span", { class: "lu-hear" });
    const big = h("span", { class: "lu-guide", hidden: true, text: guide || "" });
    const b = h("button", { type: "button", class: "la-speak lp-speak lu-speak", "aria-label": voiced() ? "Hear it" : "Sound guide" }, h("span", { "aria-hidden": "true", text: voiced() ? "🔊" : "abc" }));
    b.addEventListener("click", () => {
      if (voiced()) { try { ctx.say(text); } catch (e) { /* no speech */ } return; }
      if (!guide) return;
      big.hidden = !big.hidden;
    });
    if (!voiced() && !guide) b.disabled = true;
    wrap.append(b, big);
    return wrap;
  }
  const said = (x) => h("span", { class: "lu-line" }, ctx.text(x.t, "lu-t"), unsure(x), x.tr ? h("span", { class: "la-tr", text: x.tr }) : null);
  function meaning(en) {
    if (!en) return null;
    const p = h("span", { class: "lu-en", hidden: true, text: en });
    const b = h("button", { type: "button", class: "lu-peek", "aria-expanded": "false", text: "What does it mean?" });
    b.addEventListener("click", () => { p.hidden = !p.hidden; b.setAttribute("aria-expanded", String(!p.hidden)); });
    return h("span", { class: "lu-meaning" }, b, p);
  }
  const seen = () => seenOf(ctx), level = () => levelOf(ctx);
  const unitById = (id) => unitsOf(doc).find((u) => u.id === id) || null;
  const title = (u) => (u.title && str(u.title.t) && u.title.skip !== true ? u.title.t : (u.title && u.title.en) || u.id);

  function head(text, back) {
    const close = h("button", { type: "button", class: "lp-close lu-close", "aria-label": back ? "Back to the path" : "Close. Everything is saved.", onclick: () => (back ? showPath() : ctx.close()) },
      h("span", { "aria-hidden": "true", text: back ? "←" : "✕" }));
    return h("div", { class: "lu-head" }, close, h("h2", { class: "lu-title", tabindex: "-1", text }));
  }
  function focusTitle() { const t = root.querySelector(".lu-title"); if (t) { try { t.focus(); } catch (e) { /* ignore */ } } }

  function showPath() {
    view = "path"; unitId = null;
    root.dataset.luView = "path"; root.textContent = "";
    const lang = (content.language && content.language.en) || "";
    root.appendChild(head(TITLE + (lang ? " in " + lang : ""), false));
    const n = openCount(doc, seen(), level());
    const ol = h("ol", { class: "lu-path" });
    unitsOf(doc).forEach((u, i) => {
      const open = i < n, done = explored(doc, seen(), u.id);
      const pics = h("span", { class: "lu-pics" }, ctx.picture("land:" + u.habitat, 72), ctx.picture("animal:" + u.animal, 56));
      const label = h("span", { class: "lu-name" }, h("span", { class: "lu-num", text: String(i + 1) }), ctx.text(title(u), "lu-unit-t"),
        u.title && u.title.en ? h("span", { class: "lu-unit-en", text: u.title.en }) : null);
      const state = h("span", { class: "lu-state", text: done ? "Explored 🌿" : open ? "Open" : "Coming next" });
      const b = h("button", { type: "button", class: "lu-unit" + (open ? "" : " is-later") + (done ? " is-done" : ""), "data-lu-unit": u.id, "data-lu-open": open ? "1" : "0" }, pics, label, state);
      if (open) b.addEventListener("click", () => showUnit(u.id)); else b.setAttribute("aria-disabled", "true");
      ol.appendChild(h("li", null, b));
    });
    root.appendChild(ol);
    focusTitle();
  }

  function showUnit(id, part) {
    const u = unitById(id);
    if (!u) { showPath(); return; }
    view = "unit"; unitId = id;
    root.dataset.luView = "unit"; root.textContent = "";
    root.appendChild(head(title(u), true));
    root.appendChild(h("div", { class: "lu-hero" }, ctx.picture("land:" + u.habitat, 120), ctx.picture("animal:" + u.animal + ":4", 88)));
    const parts = partsOf(doc, u), got = seen()[id] || [];
    const tabs = h("div", { class: "lu-parts", role: "group", "aria-label": "Parts of this unit" });
    for (const p of parts) {
      const b = h("button", { type: "button", class: "lu-part" + (got.includes(p) ? " is-seen" : "") + (p === part ? " is-now" : ""), "data-lu-part": p, "aria-pressed": p === part ? "true" : "false", text: PART_NAMES[p] });
      b.addEventListener("click", () => showUnit(id, p));
      tabs.appendChild(b);
    }
    root.appendChild(tabs);
    const panel = h("div", { class: "lu-panel", "data-lu-panel": part || "" });
    root.appendChild(panel);
    if (!part) { panel.appendChild(h("p", { class: "lu-hint", text: "Tap a part to explore it." })); focusTitle(); return; }
    const wasDone = explored(doc, seen(), id);
    markSeen(ctx, id, part);
    ({ words: drawWords, phrases: drawPhrases, story: drawStory, chant: drawChant, talk: drawTalk })[part](panel, u);
    if (!wasDone && explored(doc, seen(), id)) {
      const list = unitsOf(doc), i = list.findIndex((x) => x.id === id), next = list[i + 1];
      panel.appendChild(h("p", { class: "lu-yay", role: "status", text: next ? "You explored this unit! The next one is open." : "You explored the whole path!" }));
    }
    const first = panel.querySelector("h3, button");
    if (first) { try { first.focus(); } catch (e) { /* ignore */ } }
  }

  function wordCard(w) {
    let pic = null; try { pic = ctx.picture(w.icon || null, 64); } catch (e) { pic = null; }
    if (pic && !w.icon) { const last = str(w.t).trim().split(/\s+/).pop() || ""; const ch = graphemes(last).find((c) => /\p{L}/u.test(c)) || "?"; pic.textContent = ch.toLocaleUpperCase(); }
    return h("li", { class: "lu-word", "data-lu-word": w.id }, pic, said(w), hear(w.t, w.say), meaning(w.en));
  }
  function drawWords(panel, u) {
    panel.appendChild(h("h3", { class: "lu-sub", tabindex: "-1", text: "Words" }));
    panel.appendChild(h("ul", { class: "lu-words" }, wordsOf(content, u, "words").map(wordCard)));
    const more = wordsOf(content, u, "more");
    if (more.length) { panel.appendChild(h("h3", { class: "lu-sub", text: "More words" })); panel.appendChild(h("ul", { class: "lu-words" }, more.map(wordCard))); }
  }
  function drawPhrases(panel, u) {
    panel.appendChild(h("h3", { class: "lu-sub", tabindex: "-1", text: "Sentences" }));
    let live = {};
    try { live = liveValues(ctx.weather && ctx.weather.real ? ctx.weather.mood : null, new Date()); } catch (e) { live = {}; }
    const ul = h("ul", { class: "lu-sentences" });
    for (const pid of u.phrases || []) {
      const p = (content.phrases || []).find((x) => x && x.id === pid);
      if (!p || p.sure === false || !str(p.t)) continue;
      const made = p.slots ? exampleSentences(content, pid, { rand: ctx.rand, live, max: 2 }) : [];
      // A pattern with no example the app can be sure of is shown with gaps, never filled with a guess.
      const items = made.length ? made : [{ t: String(p.t).replace(/\{\w+\}/g, "…"), tr: p.tr ? String(p.tr).replace(/\{\w+\}/g, "…") : null, en: String(p.en || "").replace(/\{\w+\}/g, "…"), sure: p.sure }];
      for (const s of items) ul.appendChild(h("li", { class: "lu-sentence", "data-lu-phrase": pid }, said(s), made.length ? hear(s.t, null) : null, meaning(s.en)));
    }
    panel.appendChild(ul);
  }
  function drawStory(panel, u) {
    const story = (doc.stories || []).find((s) => s && s.unit === u.id), pages = storyPages(content, story);
    panel.appendChild(h("h3", { class: "lu-sub", tabindex: "-1", text: story && story.title ? (str(story.title.t) || story.title.en) : "Story" }));
    if (!pages.length) { panel.appendChild(h("p", { class: "lu-hint", text: "This story is still being written." })); return; }
    let at = 0;
    const page = h("div", { class: "lu-page" });
    const count = h("p", { class: "lu-count" });
    const back = h("button", { type: "button", class: "lp-next lp-quiet lu-prev", text: "Back" });
    const next = h("button", { type: "button", class: "lp-next lu-next", text: "Next page" });
    const draw = () => {
      const p = pages[at];
      page.textContent = "";
      page.append(ctx.picture(p.picture || null, 120), said(p), hear(p.t, p.say), meaning(p.en));
      count.textContent = `Page ${at + 1} of ${pages.length}`;
      back.disabled = at === 0; next.textContent = at === pages.length - 1 ? "The end 🌿" : "Next page";
    };
    back.addEventListener("click", () => { if (at > 0) { at--; draw(); } });
    next.addEventListener("click", () => { if (at < pages.length - 1) { at++; draw(); } else showUnit(u.id); });
    panel.append(page, count, h("div", { class: "lu-turns" }, back, next));
    draw();
  }
  function drawChant(panel, u) {
    panel.appendChild(h("h3", { class: "lu-sub", tabindex: "-1", text: "Chant" }));
    for (const c of (doc.chants || []).filter((x) => x && x.unit === u.id)) {
      const lines = chantLines(c);
      if (!lines.length) continue;
      panel.appendChild(h("ol", { class: "lu-chant" }, lines.map((l) => h("li", { class: "lu-chantline is-" + (l.who === "response" ? "you" : "call") },
        h("span", { class: "lu-who", text: l.who === "response" ? "You say" : "Grown-up says" }), said(l), hear(l.t, l.say), meaning(l.gloss || l.en)))));
    }
    if (!panel.querySelector(".lu-chant")) panel.appendChild(h("p", { class: "lu-hint", text: "This chant is still being written." }));
  }
  function drawTalk(panel, u) {
    panel.appendChild(h("h3", { class: "lu-sub", tabindex: "-1", text: "Talk" }));
    const list = talkOf(content, u.id);
    if (!list.length) { panel.appendChild(h("p", { class: "lu-hint", text: "This talk is still being written." })); return; }
    const gap = (x) => ({ ...x, t: String(x.t).replace(/\{name\}/g, "…"), tr: x.tr ? String(x.tr).replace(/\{name\}/g, "…") : x.tr, en: String(x.en || "").replace(/\{name\}/g, "(your name)") });
    for (const q of list) {
      const a = gap(q.a), qq = gap(q.q);
      panel.appendChild(h("div", { class: "lu-talk", "data-lu-talk": q.id }, q.picture ? ctx.picture(q.picture, 64) : null,
        h("p", { class: "lu-q" }, h("span", { class: "lu-who", text: "Animal" }), said(qq), hear(qq.t, q.q.say), meaning(qq.en)),
        h("p", { class: "lu-a" }, h("span", { class: "lu-who", text: "You" }), said(a), hear(a.t, q.a.say), meaning(a.en))));
    }
  }

  showPath();
  const api = function unmount() {
    if (gone) return;
    gone = true;
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
  api.open = (id, part) => showUnit(id, part); api.path = showPath; api.state = () => ({ view, unitId });
  return api;
}

export function available(ctx) {
  const d = ctx && ctx.content && ctx.content.level2;
  return !!d && unitsOf(d).length > 0;
}

export default { id: "units", title: TITLE, icon: ICON, order: 2, available, mount };
