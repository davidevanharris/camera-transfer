// Language Animals "plus", game 1: Today's Hop (the daily path).
//
// One big button gives a short guided sitting with today's animal: up to three new words are met, then the child
// is asked about them and about older words that are ready, and the garden grows. There is one hop per tap and
// any number of hops a day. When today's new words are used up a hop is review only; when nothing is ready either,
// it is offered as "extra practice" (the store itself keeps a word from moving up twice in a day).
//
// The choosing is plain logic with no page (hopPool, hopSession, hopPlan), so it can be tested by itself.
// The rounds come from the shared runner; rounds from other games (Fill the gap, Build a sentence, Say it) are
// asked for through the registry only, and when a game is not there the stated fallback is used.
import { h, plant, wordBlock, speaker, runRounds, choiceRound, meetRound } from "./runner.js";
import { pickSession } from "./pick.js";
import * as registry from "./registry.js";
import { maxNewFor, earlyReading, lendAllowed } from "./level.js"; // "How much do you know?": what the child's level changes

export const HOP_SIZE = 8;
export const HOP_MAX_NEW = 3;
// The word for each kind of weather (a mood id from the app, a word id from the language file).
export const WEATHER_WORD = { sunny: "sun", clearNight: "moon", cloudy: "cloud", foggy: "fog", rainy: "rain", stormy: "storm", snowy: "snow", windy: "wind", hot: "heat", cold: "coldness" };
// Rounds where the child makes the words (says or builds them). Two of these never come one after the other.
const PRODUCTION = { sayit: true, build: true };

/** The words that fit today: the word for today's weather and what today's animals are wearing. */
export function relevantToday(ctx) {
  const out = [];
  const mood = ctx.weather && ctx.weather.mood;
  const wx = WEATHER_WORD[mood] ? "w:" + WEATHER_WORD[mood] : null;
  if (wx && ctx.get(wx)) out.push(wx);
  let outfit = null;
  try { outfit = ctx.outfit || null; } catch (e) { outfit = null; }
  if (outfit && ctx.get(outfit) && !out.includes(outfit)) out.push(outfit);
  return out;
}

/**
 * hopPool(ctx) -> keys, most fitting first: today's words, the other words of their groups (file order), today's
 * animals, the rest of the words (file order), the rest of the animals. No key twice.
 */
export function hopPool(ctx) {
  const words = ctx.keys("w"), animals = ctx.keys("a"), today = relevantToday(ctx);
  const groups = new Set(today.map((k) => ctx.get(k).group).filter(Boolean));
  const near = words.filter((k) => { const it = ctx.get(k); return !!it && groups.has(it.group); });
  const mine = (ctx.animalsToday || []).map((id) => "a:" + id).filter((k) => !!ctx.get(k));
  return Array.from(new Set([].concat(today, near, mine, words, animals)));
}

/**
 * hopSession(ctx, { now }) -> { keys, newKeys, dueKeys, mode }
 * mode: "learn" (there are new words), "review" (only words that are ready), "extra" (nothing is ready and no new
 * word is allowed today: practice for fun) or "empty" (nothing to ask at all).
 */
export function hopSession(ctx, { now } = {}) {
  const pool = hopPool(ctx);
  const keys = pickSession(ctx.code, pool, { size: HOP_SIZE, maxNew: Math.min(HOP_MAX_NEW, maxNewFor(ctx.code)), now, groupOf: (k) => { const it = ctx.get(k); return it ? it.group : null; } });
  const newKeys = keys.filter((k) => ctx.store.item(ctx.code, k).b === 0);
  let ready = [];
  try { ready = ctx.store.due(ctx.code, keys, { now }); } catch (e) { ready = []; }
  // A word moved up today counts as due again at once (box 2 waits 0 days) but cannot grow again until tomorrow,
  // so it is not "ready": with only such words and no new ones the hop is extra practice, not review.
  let today = null; try { today = typeof ctx.store.dayKey === "function" ? ctx.store.dayKey(now) : null; } catch (e) { today = null; }
  const dueKeys = keys.filter((k) => ready.includes(k) && (!today || ctx.store.item(ctx.code, k).up !== today));
  const mode = !keys.length ? "empty" : newKeys.length ? "learn" : dueKeys.length ? "review" : "extra";
  return { keys, newKeys, dueKeys, mode };
}

function speakingOn(ctx) {
  try { return !!ctx.speech && ctx.speech.mode() !== "off"; } catch (e) { return false; }
}
const meetStep = (ctx, key) => { const round = meetRound(ctx, key); return round ? { key, kind: "meet", production: false, round } : null; };
const choiceStep = (ctx, key, opts) => { const round = choiceRound(ctx, key, opts); return round ? { key, kind: "choice", production: false, round } : null; };
// Hear the word, tap its picture. (Where there is no voice the shared round shows a picture or the written word instead.)
const easyStep = (ctx, key) => choiceStep(ctx, key, { prompt: "hear", answers: "picture" }) || meetStep(ctx, key);
// What is asked when no other game lends a round.
function plainStep(ctx, key, box) {
  const harder = box >= 4 ? choiceStep(ctx, key, { prompt: "hear", answers: "text", mode: "sound" })
    : box === 3 ? choiceStep(ctx, key, { prompt: "picture", answers: "text" }) : null;
  return harder || easyStep(ctx, key);
}
// The question for a word the child has met, by its box.
function questionStep(ctx, key, box, borrow, production) {
  const lend = (id) => {
    if (PRODUCTION[id] && !production) return null;
    if (!lendAllowed(ctx.code, id, box)) return null; // the child's level (level.js); always allowed before the card
    let round = null;
    try { round = borrow(id, ctx, key); } catch (e) { round = null; }
    return round && typeof round.mount === "function" ? { key, kind: id, production: !!PRODUCTION[id], round } : null;
  };
  if (box <= 2 && !earlyReading(ctx.code, box)) return easyStep(ctx, key); // a child who knows some words reads sooner
  if (box <= 3) return lend("gap") || lend("build") || plainStep(ctx, key, box);
  return (speakingOn(ctx) ? lend("sayit") : null) || lend("build") || plainStep(ctx, key, box);
}

/**
 * hopPlan(ctx, session, { borrow }) -> steps: [{ key, kind, production, round }]
 * kind is "meet", "choice", or the game a round was borrowed from ("gap", "build", "sayit").
 * First every new word is met; then come the questions about the words already met, and last the questions about
 * the new words (so some time has passed since each was met). Box 1-2: hear it, tap the picture. Box 3: Fill the
 * gap, else Build a sentence, else see the picture and choose the written word. Box 4-5: Say it (when speaking is
 * on), else Build a sentence, else hear it and choose between written words that sound alike.
 * borrow(id, ctx, key) -> round | null asks another game; left out, the registry is asked.
 */
export function hopPlan(ctx, session, { borrow } = {}) {
  const ask = typeof borrow === "function" ? borrow : (id, c, key) => registry.makeRound(id, c, key);
  const keys = (session && session.keys) || [], fresh = new Set((session && session.newKeys) || []);
  const boxOf = (k) => ctx.store.item(ctx.code, k).b;
  const meets = keys.filter((k) => fresh.has(k)).map((k) => meetStep(ctx, k)).filter(Boolean);
  const met = new Set(meets.map((s) => s.key));
  const questions = [];
  for (const k of keys) if (!fresh.has(k)) { const s = questionStep(ctx, k, boxOf(k), ask, true); if (s) questions.push(s); }
  for (const k of keys) if (met.has(k)) { const s = choiceStep(ctx, k, { prompt: "hear", answers: "picture" }); if (s) questions.push(s); }
  // No two making rounds in a row: bring a later choosing round forward, or ask the second one the plain way.
  for (let i = 1; i < questions.length; i++) {
    if (!questions[i].production || !questions[i - 1].production) continue;
    const j = questions.findIndex((s, at) => at > i && !s.production);
    if (j > i) questions.splice(i, 0, questions.splice(j, 1)[0]);
    else { const k = questions[i].key; questions[i] = questionStep(ctx, k, boxOf(k), ask, false) || questions[i]; }
  }
  return meets.concat(questions);
}

/** hopRounds(ctx, { now, borrow }) -> { session, steps, rounds }: everything for one hop. */
export function hopRounds(ctx, opts = {}) {
  const session = hopSession(ctx, opts), steps = hopPlan(ctx, session, opts);
  return { session, steps, rounds: steps.map((s) => s.round) };
}

// ---------------- the screen ----------------
const LINES = {
  learn: "New words are waiting for you.",
  review: "Your plants are ready for some water.",
  extra: "Your garden is happy today. Would you like some extra practice?",
  empty: "There is nothing to practise just now.",
};
function gardenGame(ctx) {
  try { const g = registry.feature("garden"); return g && registry.available(ctx).includes(g) ? g : null; } catch (e) { return null; }
}
function metCount(ctx) {
  try { const s = ctx.store.summary(ctx.code, hopPool(ctx)); return s.total - s.levels[0]; } catch (e) { return 0; }
}

function mount(el, ctx) {
  let stopRun = null, stopGarden = null, watcher = null, gone = false, greeted = false;
  const root = h("div", { class: "lp-hopgame", "data-lp-hop": "1", dir: "ltr" });
  el.appendChild(root);

  function clear() {
    if (watcher) { watcher.disconnect(); watcher = null; }
    if (typeof stopRun === "function") { try { stopRun(); } catch (e) { /* leaving must always work */ } }
    if (typeof stopGarden === "function") { try { stopGarden(); } catch (e) { /* leaving must always work */ } }
    stopRun = null; stopGarden = null;
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    root.textContent = "";
  }

  function showGarden() {
    const g = gardenGame(ctx);
    if (!g || gone) return;
    clear();
    try { const u = g.mount(root, ctx); stopGarden = typeof u === "function" ? u : null; } catch (e) { startCard(); }
  }
  const gardenButton = (where) => h("button", { type: "button", class: "lp-next lp-quiet", "data-hop-garden": where, onclick: showGarden }, "See your garden");

  function startCard() {
    if (gone) return;
    clear();
    const session = hopSession(ctx), n = metCount(ctx);
    const who = (ctx.animalsToday || []).find((id) => !!ctx.get("a:" + id)) || null;
    let cell = 0; try { cell = Math.max(0, Math.min(9, Math.floor(Number(ctx.cell)) || 0)); } catch (e) { cell = 0; }
    const head = h("h2", { class: "lp-title", tabindex: "-1", text: "Today's hop" });
    const card = h("div", { class: "lp-card lp-hopstart", "data-hop-card": session.mode }, head);
    if (who) card.append(ctx.picture("animal:" + who + (cell ? ":" + cell : ""), 140), wordBlock(ctx, "a:" + who, { size: "mid" }));

    // The opening line: today's weather sentence with its sign (not shown for made-up sample weather).
    const mood = ctx.weather && ctx.weather.real !== false ? "m:" + ctx.weather.mood : null, line = mood ? ctx.get(mood) : null;
    if (line && line.t) {
      const english = h("p", { class: "la-en", hidden: true, text: line.en || "" });
      const noPeek = ctx.code === "en"; // learning English: the sentence is English already
      let always = false; try { always = !noPeek && ctx.store.settings().peek === "always"; } catch (e) { always = false; }
      const peek = line.en && !always && !noPeek ? h("button", { type: "button", class: "lp-tool lp-peek", "aria-label": "Peek at the English", "aria-expanded": "false",
        onclick: () => { english.hidden = !english.hidden; peek.setAttribute("aria-expanded", String(!english.hidden)); } }, h("span", { "aria-hidden": "true", text: "👀" })) : null;
      if (always && line.en) english.hidden = false;
      card.append(h("div", { class: "lp-row lp-hopweather", "data-hop-mood": mood }, ctx.picture(mood, 56), wordBlock(ctx, mood, { size: "mid", guide: !ctx.hasVoice }), speaker(ctx, mood), peek), english);
      if (!greeted) { greeted = true; try { ctx.say(mood); } catch (e) { /* no speech */ } } // said once, when the game opens
    }

    card.append(h("p", { class: "lp-ask", "data-hop-line": session.mode, text: LINES[session.mode] }));
    card.append(h("p", { class: "lp-note lp-hopcount", "data-hop-plants": n }, plant(n > 0 ? 2 : 0, 28), n === 0 ? " Your garden is waiting." : n === 1 ? " 1 plant in your garden" : ` ${n} plants in your garden`));
    const row = h("div", { class: "lp-row lp-two" });
    if (session.mode !== "empty") row.append(h("button", { type: "button", class: "lp-next lp-hopgo", "data-hop-start": session.mode, onclick: () => play() }, session.mode === "extra" ? "Extra practice" : "Hop!"));
    if (n > 0 && gardenGame(ctx)) row.append(gardenButton("start"));
    card.append(row);
    root.appendChild(card);
    try { head.focus(); } catch (e) { /* not focusable yet */ }
  }

  function play() {
    if (gone) return;
    const made = hopRounds(ctx);
    if (!made.rounds.length) return startCard();
    clear();
    // The runner draws the end card; "See your garden" is added under it when the garden game is there.
    if (typeof MutationObserver !== "undefined") {
      watcher = new MutationObserver(() => {
        const end = root.querySelector("[data-lp-endcard]");
        if (end && !end.querySelector("[data-hop-garden]") && gardenGame(ctx)) end.appendChild(gardenButton("end"));
      });
      watcher.observe(root, { childList: true, subtree: true });
    }
    stopRun = runRounds(root, ctx, made.rounds, {
      title: made.session.mode === "extra" ? "Extra practice" : "Today's hop",
      onAgain: () => play(),
      onDone: () => startCard(),
    });
  }

  startCard();
  return () => { gone = true; clear(); if (root.parentNode) root.parentNode.removeChild(root); };
}

export default {
  id: "hop",
  title: "Today's hop",
  icon: "animal:glass-manduriacu:1",
  order: 1,
  available: (ctx) => !!ctx && ctx.keys("w").length > 0,
  mount,
};
