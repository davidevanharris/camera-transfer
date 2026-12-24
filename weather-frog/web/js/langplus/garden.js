// Language Animals "plus", game 3: The Garden.
//
// One plant for every word the child has met (seed, sprout, bud, flower: drawn in code by runner.js), in beds by
// word group. A plant that is ready to practise again shows a small watering can, and "Water the garden" asks about
// just those words (ten at most in one go). Tapping a plant opens its card: picture, word, sound guide, hear it.
//
// The garden only grows. When a word is missed its box goes down quietly in the store, but the plant keeps the
// tallest shape it has ever had (the store's `top` field, written by store.noteTop) and simply shows the watering
// can. There is no wilting, no count of missed days, no number above ten and no score.
//
// Everything goes through ctx (ctx.store, ctx.get, ctx.keys, ctx.say, ctx.picture); nothing here reads storage or
// the network. Styles: css/langplus-garden.css (added to the page by this file the first time it is used).
import { levelOfBox, LEVEL_NAMES } from "./store.js";
import { spreadGroups } from "./pick.js";
import { h, plant, wordBlock, speaker, choiceRound, meetRound, runRounds } from "./runner.js";
import { feature as findFeature } from "./registry.js";

/** At most this many words in one watering. */
export const REVIEW_LIMIT = 10;
const CSS_HREF = "css/langplus-garden.css";

const nowOr = (now) => (typeof now === "number" && Number.isFinite(now) ? now : Date.now());

/** The shape a plant is drawn with: its level now, or the tallest it has ever been, whichever is more (0 to 4). */
export function shapeLevel(level, top) {
  const clamp = (v) => Math.max(0, Math.min(4, Math.floor(Number(v) || 0)));
  return Math.max(clamp(level), clamp(top));
}

/**
 * bedsOf(ctx) -> [{ id, t, en, keys }]: the garden beds in order. One for each word group of the language (in the
 * file's order), one for words whose group is not listed, then the animals, the weather sentences and, when the
 * language has them, the "Frog says" commands. Letters and sounds are not plants. A bed with no words is left out.
 */
export function bedsOf(ctx) {
  const beds = [], used = new Set();
  const groups = Array.isArray(ctx.content && ctx.content.groups) ? ctx.content.groups : [];
  for (const g of groups) {
    if (!g || !g.id || used.has(g.id)) continue;
    used.add(g.id);
    beds.push({ id: String(g.id), t: g.t || "", en: g.en || "", keys: ctx.keys("w", g.id) });
  }
  const loose = ctx.keys("w").filter((k) => { const it = ctx.get(k); return !it || !used.has(it.group); });
  beds.push({ id: "other", t: "", en: "More words", keys: loose });
  beds.push({ id: "animals", t: "", en: "Animals", keys: ctx.keys("a") });
  beds.push({ id: "moods", t: "", en: "Today's weather", keys: ctx.keys("m") });
  beds.push({ id: "commands", t: "", en: "Frog says", keys: ctx.keys("c") });
  return beds.filter((b) => b.keys.length > 0);
}

/** Every key that can be a plant, in bed order, each once. */
export function gardenKeys(ctx) {
  const out = [], seen = new Set();
  for (const bed of bedsOf(ctx)) for (const k of bed.keys) { if (!seen.has(k) && ctx.get(k)) { seen.add(k); out.push(k); } }
  return out;
}

/**
 * modeFor(ctx, key) -> { prompt, answers } or null: how a word is asked about, by its box (the same table as
 * Listen and Tap). Boxes 0 to 2: hear it, tap the picture. Box 3: see the picture, choose the speaker that says it.
 * Boxes 4 and 5: hear it, tap the written word. A word with no picture is only ever asked with written answers.
 * With no voice for the language: see the picture, tap the written word.
 */
export function modeFor(ctx, key) {
  const it = ctx.get(key);
  if (!it) return null;
  if (!ctx.hasVoice) return { prompt: "picture", answers: "text" };
  if (!it.icon) return { prompt: "hear", answers: "text" };
  const b = ctx.store.item(ctx.code, key).b;
  if (b <= 2) return { prompt: "hear", answers: "picture" };
  if (b === 3) return { prompt: "picture", answers: "sound" };
  return { prompt: "hear", answers: "text" };
}

/** The words to water now: store.due over every plant, the longest-waiting first, ten at most. */
export function reviewKeys(ctx, now) {
  return ctx.store.due(ctx.code, gardenKeys(ctx), { now: nowOr(now), limit: REVIEW_LIMIT });
}

/**
 * reviewRounds(ctx, now) -> rounds for the runner: one choice round for each word to water, mixed so that two
 * neighbours are not from the same bed where that can be helped. A word nothing else can be offered beside is
 * shown as a "meet it again" card instead.
 */
export function reviewRounds(ctx, now) {
  const keys = spreadGroups(reviewKeys(ctx, now), (k) => { const it = ctx.get(k); return it ? it.group : null; });
  const rounds = [];
  for (const key of keys) {
    const m = modeFor(ctx, key);
    let r = null;
    try { r = m ? choiceRound(ctx, key, m) : null; } catch (e) { r = null; }
    if (!r) { try { r = meetRound(ctx, key); } catch (e) { r = null; } }
    if (r) rounds.push(r);
  }
  return rounds;
}

/** The line about watering. Never a number above ten, and nothing about days missed. */
export function thirstyLine(dueCount, met = 1) {
  const n = Math.max(0, Math.floor(Number(dueCount) || 0));
  if (n > REVIEW_LIMIT) return "Some plants are thirsty.";
  if (n > 1) return `${n} plants are ready to water.`;
  if (n === 1) return "1 plant is ready to water.";
  return met > 0 ? "Every plant has had a drink." : "";
}

/**
 * gardenModel(ctx, now) -> what the garden shows:
 *   { beds: [{ id, t, en, plants: [{ key, level, shape, thirsty }] }], met, shapes: [n0..n4], dueCount,
 *     line, week: [7 booleans, oldest first], review: [keys] }
 * Only words that have been met (box 1 or more) are plants. `shape` is what is drawn: never less than the plant
 * has been before. Working it out writes the store's `top` field for a plant that has grown (store.noteTop).
 */
export function gardenModel(ctx, now) {
  const t = nowOr(now), code = ctx.code, st = ctx.store;
  const beds = [], shapes = [0, 0, 0, 0, 0];
  let met = 0;
  for (const bed of bedsOf(ctx)) {
    const plants = [];
    for (const key of bed.keys) {
      if (!ctx.get(key)) continue;
      const it = st.item(code, key);
      if (it.b < 1) continue;
      const level = levelOfBox(it.b);
      let top = it.top;
      try { if (typeof st.noteTop === "function") top = st.noteTop(code, key); } catch (e) { top = it.top; }
      const shape = shapeLevel(level, top);
      plants.push({ key, level, shape, thirsty: it.due <= t });
      shapes[shape]++; met++;
    }
    if (plants.length) beds.push({ id: bed.id, t: bed.t, en: bed.en, plants });
  }
  const sum = st.summary(code, gardenKeys(ctx), t);
  const dueCount = sum.dueNow;
  return { beds, met, shapes, dueCount, line: thirstyLine(dueCount, met), week: sum.week.slice(), review: reviewKeys(ctx, t) };
}

/** What a screen reader says after the word: ", flower" or ", flower, ready to water". */
export function plantLabel(shape, thirsty) {
  return ", " + LEVEL_NAMES[shapeLevel(shape, 0)] + (thirsty ? ", ready to water" : "");
}

// ---------------- drawing ----------------
function addStyles() {
  try {
    if (document.querySelector("link[data-lg-css]")) return;
    const link = document.createElement("link");
    link.rel = "stylesheet"; link.href = CSS_HREF; link.setAttribute("data-lg-css", "1");
    document.head.appendChild(link);
  } catch (e) { /* the garden still works without its own styles */ }
}
function svg(className, inner, sizePx) {
  const el = h("span", { class: className, "aria-hidden": "true" });
  el.innerHTML = `<svg viewBox="0 0 24 24" width="${sizePx}" height="${sizePx}" aria-hidden="true" focusable="false">${inner}</svg>`;
  return el;
}
// A small watering can with three drops: a shape, so "ready to water" is never told by colour alone.
const CAN = `<path d="M7 9h8v10H7z" fill="currentColor"/><path d="M15 12l5-4 1.2 1.4L17 14z" fill="currentColor"/>` +
  `<path d="M7 11H5a2 2 0 0 0 0 4h2" fill="none" stroke="currentColor" stroke-width="1.8"/>` +
  `<path d="M20.5 12v1.6M22 13.5V15M19.4 14.4v1.6" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>`;
const DROP = `M12 3C12 3 5.5 10.6 5.5 15a6.5 6.5 0 0 0 13 0C18.5 10.6 12 3 12 3z`;
export const wateringCan = (sizePx = 22) => svg("lg-can", CAN, sizePx);
function raindrop(on, sizePx = 24) {
  return svg("lg-drop" + (on ? " is-on" : ""), on
    ? `<path d="${DROP}" fill="currentColor"/>`
    : `<path d="${DROP}" fill="none" stroke="currentColor" stroke-width="1.6" stroke-dasharray="2.5 2.5"/>`, sizePx);
}

/**
 * The game. mount(el, ctx, { now }) -> unmount. `now` (a number, or a function giving one) is for tests; the app
 * leaves it out.
 */
function mount(el, ctx, opts = {}) {
  addStyles();
  const clock = () => (typeof opts.now === "function" ? opts.now() : nowOr(opts.now));
  const noPeek = ctx.code === "en"; // English is the language being learned: there is no English line to show
  const always = () => { try { return noPeek ? false : ctx.settings ? ctx.settings().peek === "always" : ctx.store.settings().peek === "always"; } catch (e) { return false; } };
  const root = h("div", { class: "lg-root", dir: "ltr", "data-lg": "garden" });
  el.appendChild(root);
  let gone = false, stopInner = null;

  function clear(view) {
    if (typeof stopInner === "function") { try { stopInner(); } catch (e) { /* leaving must always work */ } }
    stopInner = null;
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    root.textContent = "";
    root.setAttribute("data-lg", view);
  }
  function topBar(title) {
    const close = h("button", { type: "button", class: "lp-close", "data-lg-close": "1", "aria-label": "Close the garden. Your words are saved.", onclick: () => ctx.close() },
      h("span", { "aria-hidden": "true", text: "✕" }));
    return h("div", { class: "lp-top" }, close, h("h2", { class: "lp-title", tabindex: "-1", "data-lg-title": "1", text: title }));
  }
  function focusOn(node) { if (node) { try { node.focus(); } catch (e) { /* not focusable */ } } }

  // ---- the garden ----
  function showGarden(focusKey) {
    if (gone) return;
    clear("garden");
    let model;
    try { model = gardenModel(ctx, clock()); } catch (e) { model = { beds: [], met: 0, shapes: [0, 0, 0, 0, 0], dueCount: 0, line: "", week: [], review: [] }; }
    root.appendChild(topBar("The Garden"));
    if (!model.met) { root.setAttribute("data-lg", "empty"); drawEmpty(); focusOn(root.querySelector("[data-lg-title]")); return; }

    // The week: seven raindrops, one for each of the last seven days; a full drop for a day with some play.
    const days = model.week.filter(Boolean).length;
    const strip = h("ol", { class: "lg-week", dir: "ltr", role: "img", "data-lg-week": model.week.map((d) => (d ? "1" : "0")).join(""),
      "aria-label": "This week's raindrops" + (days === 0 ? "" : days === 1 ? ": 1 day of play" : ": " + days + " days of play") });
    for (const on of model.week) strip.appendChild(h("li", { class: on ? "is-on" : "", "aria-hidden": "true" }, raindrop(on)));
    root.appendChild(strip);

    // The plants of each shape, as a small key to the shapes.
    const legend = h("ul", { class: "lg-legend", "aria-label": "Your plants" });
    for (let lv = 1; lv <= 4; lv++) {
      if (!model.shapes[lv]) continue;
      const p = plant(lv, 32); p.setAttribute("aria-hidden", "true");
      legend.appendChild(h("li", { "data-lg-count": lv }, p, h("span", { text: `${model.shapes[lv]} ${LEVEL_NAMES[lv]}${model.shapes[lv] === 1 ? "" : "s"}` })));
    }
    root.appendChild(legend);

    const water = h("div", { class: "lg-water" },
      h("p", { class: "lg-line", "data-lg-line": "1" }, model.dueCount > 0 ? wateringCan(26) : null, h("span", { text: model.line })));
    if (model.dueCount > 0) {
      water.appendChild(h("button", { type: "button", class: "lp-next lg-waterbtn", "data-lg-water": "1", onclick: () => startReview() }, wateringCan(26), h("span", { text: "Water the garden" })));
    }
    root.appendChild(water);

    const bedsEl = h("div", { class: "lg-beds" });
    for (const bed of model.beds) {
      const title = h("h3", { class: "lg-bedtitle" });
      if (bed.t) { title.appendChild(ctx.text(bed.t)); if (bed.en && always()) title.appendChild(h("span", { class: "la-en", text: bed.en })); }
      else title.textContent = bed.en;
      const list = h("ul", { class: "lg-plants" });
      for (const p of bed.plants) {
        const drawn = plant(p.shape, 56); drawn.setAttribute("aria-hidden", "true");
        const btn = h("button", { type: "button", class: "lg-plantbtn", "data-lg-plant": p.key, "data-lg-shape": p.shape, "data-lg-thirsty": p.thirsty ? "1" : "0", onclick: () => showCard(p.key) },
          h("span", { class: "lg-plantpic" }, drawn, p.thirsty ? wateringCan(22) : null),
          wordBlock(ctx, p.key),
          h("span", { class: "sr", text: plantLabel(p.shape, p.thirsty) }));
        list.appendChild(h("li", null, btn));
      }
      bedsEl.appendChild(h("section", { class: "lg-bed", "data-lg-bed": bed.id, "aria-label": bed.en || bed.t }, title, list));
    }
    // Arrow keys walk from plant to plant (never mirrored, also for Hebrew).
    bedsEl.addEventListener("keydown", (e) => {
      const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
      if (!step) return;
      const all = Array.from(bedsEl.querySelectorAll(".lg-plantbtn")), at = all.indexOf(document.activeElement);
      if (at < 0) return;
      e.preventDefault();
      all[(at + step + all.length) % all.length].focus();
    });
    root.appendChild(bedsEl);
    const back = focusKey ? Array.from(root.querySelectorAll("[data-lg-plant]")).find((b) => b.getAttribute("data-lg-plant") === focusKey) : null;
    focusOn(back || root.querySelector("[data-lg-title]"));
  }

  // ---- nothing planted yet ----
  function drawEmpty() {
    const p = plant(0, 96); p.setAttribute("aria-hidden", "true");
    const card = h("div", { class: "lp-card lg-empty", "data-lg-empty": "1" }, p, h("p", { class: "lp-ask", text: "Your garden is waiting." }));
    let hop = null;
    try { hop = findFeature("hop"); if (hop && typeof hop.available === "function" && hop.available(ctx) !== true) hop = null; } catch (e) { hop = null; }
    let left = 0;
    try { left = Math.min(3, ctx.store.newLeftToday(ctx.code, clock())); } catch (e) { left = 0; }
    const first = left > 0 ? ctx.store.fresh(ctx.code, ctx.keys("w"), left) : [];
    if (hop) card.appendChild(h("button", { type: "button", class: "lp-next", "data-lg-meet": "hop", onclick: () => openHop(hop) }, "Meet your first words"));
    else if (first.length) card.appendChild(h("button", { type: "button", class: "lp-next", "data-lg-meet": "own", onclick: () => meetFirst(first) }, "Meet your first words"));
    else card.appendChild(h("p", { class: "la-note", text: "Come back tomorrow to meet some words." }));
    root.appendChild(card);
  }
  // Today's Hop takes over this place; it leaves through ctx.close(), like any game.
  function openHop(hop) {
    clear("hop");
    try {
      const u = hop.mount(root, ctx);
      stopInner = typeof u === "function" ? u : null;
      focusOn(root.querySelector("h2, h3, button"));
    } catch (e) { showGarden(); }
  }
  // Without Today's Hop the garden introduces the first few words itself.
  function meetFirst(keys) {
    const rounds = keys.map((k) => meetRound(ctx, k)).filter(Boolean);
    if (!rounds.length) return;
    clear("review");
    stopInner = runRounds(root, ctx, rounds, { title: "Meet your first words", onDone: () => showGarden(), onClose: () => showGarden(), onAgain: () => showGarden() });
  }

  // ---- one plant's card ----
  function showCard(key) {
    const it = ctx.get(key);
    if (!it || gone) return;
    clear("card");
    const now = clock(), rec = ctx.store.item(ctx.code, key);
    let top = rec.top;
    try { if (typeof ctx.store.noteTop === "function") top = ctx.store.noteTop(ctx.code, key); } catch (e) { top = rec.top; }
    const shape = shapeLevel(levelOfBox(rec.b), top), thirsty = rec.b >= 1 && rec.due <= now;
    const drawn = plant(shape, 64); drawn.setAttribute("aria-hidden", "true");
    const back = h("button", { type: "button", class: "lp-next lp-quiet", "data-lg-back": "1", onclick: () => showGarden(key) }, "Back to the garden");
    const english = h("p", { class: "lp-peektext", "data-lg-english": "1", hidden: !always(), text: it.en || "" });
    const peek = it.en && !always() && !noPeek
      ? h("button", { type: "button", class: "lp-tool lp-peek", "aria-label": "Peek at the English", "aria-expanded": "false",
        onclick: (e) => { english.hidden = false; e.currentTarget.setAttribute("aria-expanded", "true"); } }, h("span", { "aria-hidden": "true", text: "👀" }))
      : null;
    const card = h("div", { class: "lp-card lg-card", "data-lg-card": key },
      ctx.picture(key, 140),
      wordBlock(ctx, key, { size: "big", guide: true }),
      h("div", { class: "lp-row" }, speaker(ctx, key), ctx.hasVoice ? speaker(ctx, key, { slow: true }) : null, peek),
      it.en ? english : null,
      h("p", { class: "lg-state", "data-lg-state": "1" }, drawn, h("span", { text: "This plant is a " + LEVEL_NAMES[shape] + "." }),
        thirsty ? wateringCan(24) : null, thirsty ? h("span", { text: "Ready to water." }) : null),
      back);
    root.append(topBar("The Garden"), card);
    focusOn(back);
    try { ctx.say(key); } catch (e) { /* no speech */ }
  }

  // ---- watering ----
  function startReview() {
    if (gone) return;
    let rounds = [];
    try { rounds = reviewRounds(ctx, clock()); } catch (e) { rounds = []; }
    if (!rounds.length) return showGarden();
    clear("review");
    stopInner = runRounds(root, ctx, rounds, { title: "Water the garden", onDone: () => showGarden(), onClose: () => showGarden(), onAgain: () => startReview() });
  }

  showGarden();
  return function unmount() {
    if (gone) return;
    gone = true;
    if (typeof stopInner === "function") { try { stopInner(); } catch (e) { /* ignore */ } }
    stopInner = null;
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "garden",
  title: "The Garden",
  icon: "wx:rainbow",
  order: 3,
  available: () => true,
  mount,
};
