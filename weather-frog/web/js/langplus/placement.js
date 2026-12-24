// Language Animals "plus", game 14: Quick Peek (a gentle start for a child who already knows some words).
//
// The child is asked "Do you know some words already?". After "Yes" come ten quick hear-and-tap rounds, shown
// as "Which ones do the animals already know with you?". It is not a test and it never shows a score:
//   right on the first try   the word starts as a sprout (box 2, ready again tomorrow) through store.place().
//                            It does not count as one of today's new words, and a box is never lowered.
//   a miss                   nothing is saved and nothing is said about it: the right picture is shown, the
//                            child taps it and the next word comes. The word does not come back in this game.
//   three misses in a row    the game stops early with "Great, let's meet some new words!".
//   8 or more right          the other words of every group whose two asked words were both right start as
//                            sprouts too.
// Afterwards settings.placed[<code>] is true, and the tile is gone until a grown-up asks for the game again.
//
// settings.placed[<code>] has three meanings here:
//   missing   never played: the tile is offered when the device has a voice for the language
//   false     a grown-up asked for it again (see again()): offered even with no voice, then with written words
//   true      done, or answered "Not yet"
// The "How much do you know?" card (level.js) asks the same first question in its own way. When it has been
// answered, the question is not asked twice: "new" hides this game, "some" plays it with 10 words, and "lots"
// with up to 16 words and the group rule applied group by group (the same numbers as level.js levelPlan).
//
// The rounds are the shared choice rounds from runner.js, but they are not run by the shared runner: the runner
// would save every answer in the usual way, bring a missed word back, and end with a list of plants.
import { h, choiceRound, speaker } from "./runner.js";
import { fill } from "./pick.js";

export const SIZE = 10;        // words asked, at most
export const PER_GROUP = 2;    // words asked from one group, at most
export const CHOICES = 3;      // pictures to choose from
export const STOP_AFTER = 3;   // misses in a row that end the game early
export const PASS = 8;         // right answers (out of ten) from which whole groups are placed
export const BOX = 2;          // where a known word starts
export const MIN_WORDS = 4;    // with fewer words to ask there is no game
export const PAUSE_MS = 900;   // how long the kind word stays before the next round
export const TITLE = "Quick peek";
export const WORDS = {
  ask: "Do you know some words already?",
  yes: "Yes, some",
  no: "Not yet",
  game: "Which ones do the animals already know with you?",
  early: "Great, let's meet some new words!",
  end: "Thank you! Now the animals know where to start.",
  done: "Done",
  close: "Close. Nothing is lost.",
};

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const settingsOf = (ctx) => { try { const s = ctx.store.settings(); return isObj(s) ? s : {}; } catch (e) { return {}; } };
const boxOf = (ctx, key) => { try { return Number(ctx.store.item(ctx.code, key).b) || 0; } catch (e) { return 0; } };

// ---------------- what is kept ----------------
/** placedState(ctx) -> "never" | "asked" (a grown-up asked for the game again) | "done". */
export function placedState(ctx) {
  const p = settingsOf(ctx).placed, v = isObj(p) ? p[ctx.code] : undefined;
  return v === true ? "done" : v === false ? "asked" : "never";
}
/** Writes settings.placed[code] (true: done). Every other language's mark is kept. */
export function markPlaced(ctx, value = true) {
  const p = settingsOf(ctx).placed, cur = isObj(p) ? p : {};
  if (cur[ctx.code] === value) return;
  try { ctx.store.setSetting("placed", { ...cur, [ctx.code]: value }); } catch (e) { /* storage is off: it lasts for this visit only */ }
}
/** For the grown-up area ("Run Quick Peek again"): the tile comes back, also where the language has no voice. */
export function again(ctx) { markPlaced(ctx, false); }

/** The level kept by the "How much do you know?" card for this language ("new", "some", "lots"), or null. */
export function levelOf(ctx) {
  const lv = settingsOf(ctx).level, v = isObj(lv) ? lv[ctx.code] : null;
  return v === "new" || v === "some" || v === "lots" ? v : null;
}
/**
 * plan(ctx) -> { size, perGroup, ask }
 *   size       how many words are asked at most (10; 16 for a child who said "I know lots")
 *   perGroup   true: a group is placed when its two asked words were both right, whatever the total
 *   ask        true: the first question ("Do you know some words already?") is still to be asked
 */
export function plan(ctx) {
  const lv = levelOf(ctx);
  return { size: lv === "lots" ? 16 : SIZE, perGroup: lv === "lots", ask: lv == null && placedState(ctx) === "never" };
}

// ---------------- choosing the words (pure) ----------------
/**
 * sample(ctx, { size = 10, perGroup = 2 }) -> word keys to ask
 * One or two words from each group, the earliest in the file: first one word from every group in the file's
 * order, then a second one from every group, until there are `size`. Only words that have a picture, and only
 * words that are not sprouts yet (box 0 or 1): what is already known is not asked again.
 */
export function sample(ctx, { size = SIZE, perGroup = PER_GROUP } = {}) {
  const byGroup = new Map();
  for (const g of (ctx.content && Array.isArray(ctx.content.groups) ? ctx.content.groups : [])) if (g && g.id && !byGroup.has(g.id)) byGroup.set(g.id, []);
  for (const k of ctx.keys("w")) {
    const it = ctx.get(k);
    if (!it || !it.t || !it.icon || !it.group || boxOf(ctx, k) >= BOX) continue;
    if (!byGroup.has(it.group)) byGroup.set(it.group, []);
    const list = byGroup.get(it.group);
    if (list.length < perGroup) list.push(k);
  }
  const out = [], n = Math.max(0, Math.floor(Number(size) || 0));
  for (let pass = 0; pass < perGroup; pass++) {
    for (const list of byGroup.values()) if (pass < list.length && out.length < n) out.push(list[pass]);
  }
  return out;
}
/** One hear-and-tap round with three pictures (a written word instead of the voice where there is no voice), or null. */
export function makeRound(ctx, key) {
  return choiceRound(ctx, key, { prompt: "hear", answers: "picture", mode: "meaning", count: CHOICES });
}
/** The rounds for one game: sample() with the size from plan(), without the words that have nothing to choose from. */
export function buildRounds(ctx) {
  return sample(ctx, { size: plan(ctx).size }).map((k) => makeRound(ctx, k)).filter(Boolean);
}

// ---------------- the game (pure, apart from store.place) ----------------
/** newGame(keys) -> { keys, at, right, missed, run, over, early }. `run` is the number of misses in a row. */
export function newGame(keys) {
  const list = Array.from(new Set(keys || []));
  return { keys: list, at: 0, right: [], missed: [], run: 0, over: list.length === 0, early: false };
}
/** step(game, wasRight): notes the answer to the word in front and moves on. Three misses in a row end the game. */
export function step(game, wasRight) {
  if (!game || game.over) return game;
  const k = game.keys[game.at];
  if (wasRight) { game.right.push(k); game.run = 0; } else { game.missed.push(k); game.run++; }
  game.at++;
  if (game.run >= STOP_AFTER) { game.over = true; game.early = true; }
  else if (game.at >= game.keys.length) game.over = true;
  return game;
}
/**
 * answer(ctx, game, wasRight, now) -> the store's outcome for a right answer, else null.
 * Right on the first try: the word is placed in box 2 (never lowered). A miss saves nothing at all.
 */
export function answer(ctx, game, wasRight, now) {
  if (!game || game.over) return null;
  const k = game.keys[game.at];
  let out = null;
  if (wasRight) { try { out = ctx.store.place(ctx.code, k, BOX, now); } catch (e) { out = null; } }
  step(game, !!wasRight);
  return out;
}
/** How many right answers it takes before whole groups are placed: 8 of ten (four fifths of a shorter game). */
export const passMark = (asked) => (asked >= SIZE ? PASS : Math.max(1, Math.ceil(asked * 0.8)));
/**
 * knownGroups(ctx, game, { perGroup }) -> group ids, in the file's order, whose two asked words were both right.
 * Without perGroup the list is empty unless enough of the whole game was right (passMark).
 */
export function knownGroups(ctx, game, { perGroup = false } = {}) {
  if (!game) return [];
  const right = new Set(game.right);
  if (!perGroup && right.size < passMark(game.keys.length)) return [];
  const tally = new Map();
  for (const k of game.keys.slice(0, game.at)) {
    const it = ctx.get(k), g = it ? it.group : null;
    if (!g) continue;
    const t = tally.get(g) || { asked: 0, right: 0 };
    t.asked++; if (right.has(k)) t.right++;
    tally.set(g, t);
  }
  return Array.from(tally.keys()).filter((g) => { const t = tally.get(g); return t.asked >= PER_GROUP && t.right === t.asked; });
}
/**
 * finish(ctx, game, { perGroup, now }) -> { groups, extra, early }
 * Places the other words of every known group in box 2 (extra lists the ones that really moved: a higher box
 * stays as it is) and marks the language as placed.
 */
export function finish(ctx, game, { perGroup = false, now } = {}) {
  const groups = knownGroups(ctx, game, { perGroup }), right = new Set(game ? game.right : []), extra = [];
  for (const g of groups) {
    for (const k of ctx.keys("w", g)) {
      if (right.has(k)) continue;
      try { const o = ctx.store.place(ctx.code, k, BOX, now); if (o && o.promoted) extra.push(k); } catch (e) { /* placing is an extra */ }
    }
  }
  markPlaced(ctx, true);
  return { groups, extra, early: !!(game && game.early) };
}

/** Is the game offered as a tile? See the top of this file for the three meanings of settings.placed[code]. */
export function available(ctx) {
  const state = placedState(ctx);
  if (state === "done") return false;
  if (state === "never" && (!ctx.hasVoice || levelOf(ctx) === "new")) return false;
  return sample(ctx, { size: MIN_WORDS }).length >= MIN_WORDS;
}

// ---------------- the page ----------------
/**
 * start(el, ctx, { pause }) -> unmount function. The registry calls it as mount(el, ctx); the grown-up area may call
 * it directly (after again(ctx), or as it is). pause is how long a kind word stays, in ms (tests pass 0).
 */
export function start(el, ctx, { pause = PAUSE_MS } = {}) {
  let gone = false, timer = 0, game = null, rounds = [], cleanup = null, began = 0, timed = false, opts = plan(ctx);
  const head = h("h2", { class: "lp-title", tabindex: "-1", text: TITLE });
  const dots = h("ol", { class: "lp-dots", dir: "ltr" });
  const closeBtn = h("button", { type: "button", class: "lp-close", "aria-label": WORDS.close, onclick: () => ctx.close() }, h("span", { "aria-hidden": "true", text: "✕" }));
  const tools = h("div", { class: "lp-tools" });
  const stage = h("div", { class: "lp-stage" });
  const live = h("div", { class: "lp-feedback", role: "status", "aria-live": "polite" });
  const root = h("div", { class: "lp-run lp-placement", dir: "ltr", "data-pl-view": "ask" },
    h("div", { class: "lp-top" }, closeBtn, head, dots), tools, stage, live);
  el.appendChild(root);

  const focus = (node) => { if (node) { try { node.focus({ preventScroll: true }); } catch (e) { /* not focusable */ } } };
  function takeDown() {
    clearTimeout(timer);
    if (typeof cleanup === "function") { try { cleanup(); } catch (e) { /* a round must not stop the next one */ } }
    cleanup = null;
    stage.textContent = ""; live.textContent = ""; tools.textContent = "";
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
  }
  function addTime() {
    if (timed || !began) return; timed = true;
    try { ctx.store.addTime(ctx.code, Math.min(20 * 60, Math.round((Date.now() - began) / 1000))); } catch (e) { /* never break leaving */ }
  }
  function drawDots() {
    dots.textContent = "";
    if (!game || game.over) { dots.removeAttribute("aria-label"); return; }
    // Where the child is in the game, and nothing about right or wrong.
    game.keys.forEach((k, i) => dots.appendChild(h("li", { class: i < game.at ? "is-done" : i === game.at ? "is-now" : "" })));
    dots.setAttribute("aria-label", `Word ${game.at + 1} of ${game.keys.length}`);
  }
  const animal = () => { const who = (ctx.animalsToday || [])[0]; try { return who ? ctx.picture("animal:" + who, 96) : null; } catch (e) { return null; } };

  function showAsk() {
    takeDown(); drawDots();
    root.setAttribute("data-pl-view", "ask");
    const yes = h("button", { type: "button", class: "lp-next", "data-pl-answer": "yes", onclick: () => play() }, WORDS.yes);
    // Both answers look the same: neither is the "right" one.
    const no = h("button", { type: "button", class: "lp-next", "data-pl-answer": "no", onclick: () => { markPlaced(ctx, true); showEnd(true); } }, WORDS.no);
    stage.appendChild(h("div", { class: "lp-card", "data-pl-card": "ask" },
      h("div", { class: "lp-row" }, animal()),
      h("p", { class: "lp-ask", text: WORDS.ask }),
      h("div", { class: "lp-row lp-two" }, yes, no)));
    focus(head);
  }

  function play() {
    if (gone) return;
    rounds = buildRounds(ctx);
    game = newGame(rounds.map((r) => r.key));
    began = Date.now(); timed = false;
    if (game.over) return done();
    showRound();
  }

  function showRound() {
    if (gone) return;
    takeDown(); drawDots();
    root.setAttribute("data-pl-view", "rounds");
    const r = rounds[game.at];
    let answered = false;
    const api = {
      ctx, scored: false,
      say: (t, o) => ctx.say(t, o),
      answer(result) {
        if (answered || gone) return;
        answered = true;
        const wasRight = result === "right";
        answer(ctx, game, wasRight);
        if (wasRight) {
          let line = null; try { line = fill(ctx, "yes", {}); } catch (e) { line = null; }
          live.textContent = "";
          live.appendChild(h("p", { class: "lp-praise" }, line && line.t ? ctx.text(line.t, "lp-mid") : "Well done!"));
        }
        // After a miss the child has just tapped the right picture: that was the feedback, so the next word comes at once.
        timer = setTimeout(next, wasRight ? Math.max(0, pause) : 0);
      },
      almost() { /* nothing is said about a miss here: the right picture is shown, and that is all */ },
      note() {}, hint() {}, peeked: () => false, setReplay() {}, setPeek() {},
    };
    stage.appendChild(h("p", { class: "lp-ask", "data-pl-line": "game", text: WORDS.game }));
    try {
      const c = r.mount(stage, api);
      cleanup = typeof c === "function" ? c : null;
    } catch (e) {
      // A round that cannot be drawn is passed over as if it had not been asked: nothing is saved for it.
      cleanup = null; game.keys.splice(game.at, 1); rounds.splice(game.at, 1);
      if (game.at >= game.keys.length) game.over = true;
      timer = setTimeout(next, 0);
      return;
    }
    if (ctx.hasVoice && r.prompt === "hear") tools.appendChild(speaker(ctx, r.key, { slow: true }));
    focus(stage.querySelector(".lp-choices button"));
  }

  function next() {
    if (gone) return;
    if (game.over) done(); else showRound();
  }

  function done() {
    const res = finish(ctx, game, { perGroup: opts.perGroup });
    addTime();
    showEnd(res.early);
  }

  // The end: kind words and the way back. No list, no numbers, nothing about what was right.
  function showEnd(early) {
    takeDown(); game = game && { ...game, over: true }; drawDots();
    root.setAttribute("data-pl-view", "end");
    const title = h("h3", { class: "lp-endtitle", tabindex: "-1", text: early ? WORDS.early : WORDS.end });
    const ok = h("button", { type: "button", class: "lp-next", "data-pl-end": "done", onclick: () => ctx.close() }, WORDS.done);
    stage.appendChild(h("div", { class: "lp-card lp-end", "data-pl-card": early ? "early" : "end" }, h("div", { class: "lp-row" }, animal()), title, ok));
    focus(title);
  }

  if (opts.ask) showAsk(); else play();

  return function unmount() {
    if (gone) return;
    // Leaving in the middle keeps what was answered; the first question is not asked a second time.
    if (game && !game.over && game.at > 0) markPlaced(ctx, true);
    takeDown(); addTime(); gone = true;
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "placement",
  title: TITLE,
  icon: "wx:sun",
  order: 14,
  available,
  mount: (el, ctx) => start(el, ctx),
};
