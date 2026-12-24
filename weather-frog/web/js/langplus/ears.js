// Language Animals "plus", game 9: Careful Ears (sound-alike listening).
//
// Two small listening games made from words the child has already met:
//   "Which one is it?"     hear one word and choose between two that sound alike (pictures first, written
//                          words once the word is a flower, box 4 or more). The shared choice round does this.
//   "Same or different?"   hear two words, one after the other, and tap "Same" or "Different".
// The pairs are worked out here from the words themselves (pick.js: distractors in "sound" mode and
// soundDistance); no new content is needed. With fewer than four pairs the game says "Meet a few more words
// first". Where the device has no voice for the language the game is not offered at all: it is all listening,
// and a language is never read with another language's voice.
//
// Kind rules for "Same or different?": a right answer is saved as "right" (listening) for the first word; the
// other answer is saved as "helped", never "wrong", so a word never loses a box here. Telling close sounds apart
// is hard. After the other answer both words are shown with their pictures and said again.
// The second word is always said at the slow rate, in "same" rounds and in "different" rounds alike: a word said
// twice is then not the very same sound twice, and the speed of the second word gives nothing away.
import { distractors, soundDistance } from "./pick.js";
import { runRounds, choiceRound, h, wordBlock, speaker } from "./runner.js";

export const THRESHOLD = 0.5; // two words are "sound-alikes" when their distance (0 the same, 1 nothing alike) is at most this
export const MAX_PAIRS = 12;  // the closest pairs kept
export const MIN_PAIRS = 4;   // fewer than this: "Meet a few more words first"
export const ROUNDS = 6;      // rounds in one sitting, at most
export const GAP_MS = 450;    // the quiet moment between the two words
const TITLE = "Careful ears";

function shuffled(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
const levelOf = (ctx, key) => { try { return ctx.store.level(ctx.code, key); } catch (e) { return 0; } };

/** seenWords(ctx) -> the word keys the child has met (level 1 or more), in file order. */
export function seenWords(ctx) {
  return ctx.keys("w").filter((k) => levelOf(ctx, k) >= 1);
}

/**
 * buildPairs(ctx) -> [{ a, b, d }]: the sound-alike pairs among the words the child has met.
 * For each met word, its nearest sound-alike among the other met words; kept when the distance is at most
 * THRESHOLD. A pair is listed once whichever word found it (a comes before b in the file), closest pairs first,
 * at most MAX_PAIRS. Words that are written the same, or sound the same once accents are taken off, never pair.
 */
export function buildPairs(ctx) {
  const all = ctx.keys("w"), order = new Map(all.map((k, i) => [k, i])), seen = new Set(seenWords(ctx));
  const found = new Map();
  for (const key of all) {
    if (!seen.has(key)) continue;
    const near = distractors(ctx, key, all.length, "sound").find((k) => seen.has(k));
    if (!near) continue;
    const d = soundDistance(ctx, key, near);
    if (!(d > 0) || d > THRESHOLD) continue;
    const [a, b] = order.get(key) <= order.get(near) ? [key, near] : [near, key];
    if (!found.has(a + "|" + b)) found.set(a + "|" + b, { a, b, d });
  }
  return Array.from(found.values())
    .sort((x, y) => x.d - y.d || order.get(x.a) - order.get(y.a) || order.get(x.b) - order.get(y.b))
    .slice(0, MAX_PAIRS);
}

/** enoughPairs(ctx) -> true when there are pairs to play with. */
export const enoughPairs = (ctx) => buildPairs(ctx).length >= MIN_PAIRS;

// Up to ROUNDS { first, second } from the pairs, in a mixed order, no word first twice: each pair once with one
// of its words first, then (when more are needed) the pairs again the other way round.
function firsts(ctx, pairs) {
  const turned = shuffled(pairs, ctx.rand).map((p) => (ctx.rand() < 0.5 ? [p.a, p.b] : [p.b, p.a]));
  const out = [], used = new Set();
  for (const pass of [0, 1]) {
    for (const t of turned) {
      if (out.length >= ROUNDS) break;
      const first = t[pass], second = t[1 - pass];
      if (used.has(first)) continue;
      used.add(first);
      out.push({ first, second });
    }
  }
  return out;
}

// ---------------- game A: which one is it? ----------------
/** targetsA(ctx, pairs) -> up to six word keys to ask, each one a word of a pair, none twice. */
export function targetsA(ctx, pairs = buildPairs(ctx)) {
  return firsts(ctx, pairs).map((x) => x.first);
}

/**
 * whichRound(ctx, key) -> a round for the shared runner, or null: hear the word and choose between two that
 * sound alike. Pictures up to box 3, written words from box 4. Null when the device has no voice.
 */
export function whichRound(ctx, key) {
  if (!ctx.hasVoice || !ctx.get(key)) return null;
  let b = 0;
  try { b = ctx.store.item(ctx.code, key).b; } catch (e) { b = 0; }
  const inner = choiceRound(ctx, key, { prompt: "hear", answers: b >= 4 ? "text" : "picture", mode: "sound", count: 2 });
  return inner ? { ...inner, game: "which" } : null;
}

/** roundsA(ctx, pairs) -> the rounds for one sitting of "Which one is it?". */
export function roundsA(ctx, pairs = buildPairs(ctx)) {
  return targetsA(ctx, pairs).map((k) => whichRound(ctx, k)).filter(Boolean);
}

// ---------------- game B: same or different? ----------------
/**
 * planB(ctx, pairs) -> [{ key, other, same }]: an even number of rounds (six when there are words enough), half
 * "same" (other === key: the word is said twice) and half "different" (the word, then its sound-alike), mixed.
 */
export function planB(ctx, pairs = buildPairs(ctx)) {
  let picks = firsts(ctx, pairs);
  if (picks.length % 2) picks = picks.slice(0, picks.length - 1);
  const half = picks.length / 2;
  const kinds = shuffled(picks.map((_, i) => i < half), ctx.rand);
  return picks.map((p, i) => ({ key: p.first, other: kinds[i] ? p.first : p.second, same: kinds[i] }));
}

/** resultFor(same, saidSame, peeked) -> what is saved: "right" for the right answer, otherwise "helped". Never "wrong". */
export function resultFor(same, saidSame, peeked = false) {
  return !!same === !!saidSame && !peeked ? "right" : "helped";
}

/**
 * sameRound(ctx, { key, other, same }) -> a round for the shared runner, or null.
 * The round saves its own answer (record: false tells the runner not to), because the runner's own "helped"
 * moves straight on and here both words are shown and said again first.
 */
export function sameRound(ctx, spec) {
  const key = spec && spec.key, same = !!(spec && spec.same), other = same ? key : spec && spec.other;
  const a = ctx.get(key), b = ctx.get(other);
  if (!a || !b || !ctx.hasVoice || (!same && other === key)) return null;
  return {
    key, other, same, skill: "l", kind: "samediff", game: "same", record: false,
    peek: "", // the English would give the answer away; it can be peeked at once the answer is in
    mount(el, api) {
      let turn = 0, timer = 0, done = false;
      const stopPlay = () => { turn++; clearTimeout(timer); };
      // The first word, a quiet moment, then the second word slowly.
      const play = async ({ slow = false } = {}) => {
        stopPlay();
        const mine = turn;
        try { ctx.stopSaying(); } catch (e) { /* no speech */ }
        await ctx.say(key, slow ? { slow: true } : {});
        if (mine !== turn) return;
        await new Promise((r) => { timer = setTimeout(r, GAP_MS); });
        if (mine !== turn) return;
        await ctx.say(other, { slow: true });
      };
      const tile = (k) => h("li", { class: "ears-word", "data-ears-word": k, style: "display:flex;flex-direction:column;align-items:center;gap:6px" },
        ctx.picture(k, 96), wordBlock(ctx, k, { size: "mid", guide: !!ctx.get(k).tr }), speaker(ctx, k));
      const shown = h("ul", { class: "lp-row ears-shown", hidden: true, "aria-label": same ? "The word" : "The two words",
        style: "list-style:none;padding:0;justify-content:center;gap:16px" }, tile(key), same ? null : tile(other));
      const again = h("button", { type: "button", class: "lp-next lp-quiet", "data-ears-hear": "1", onclick: () => play() }, "Hear them again");
      const next = h("button", { type: "button", class: "lp-next", "data-ears-next": "1", hidden: true, onclick: () => api.answer("seen") }, "Next");
      const buttons = {};
      const choose = (saidSame) => {
        if (done) return;
        done = true;
        const ok = saidSame === same, res = resultFor(same, saidSame, api.peeked());
        if (api.scored !== false) {
          try { ctx.store.record(ctx.code, key, { skill: "l", result: res }); } catch (e) { /* saving must not stop the game */ }
        }
        const right = buttons[same ? "same" : "different"], tapped = buttons[saidSame ? "same" : "different"];
        for (const b2 of Object.values(buttons)) b2.disabled = true;
        right.classList.add("is-right"); right.setAttribute("aria-label", (same ? "Same" : "Different") + ". This one.");
        if (!ok) tapped.classList.add("lp-faded");
        box.setAttribute("data-ears-result", res);
        shown.hidden = false;
        api.setPeek(same ? a.en : [a.en, b.en].filter(Boolean).join(" / "));
        if (ok) { stopPlay(); api.answer("right"); return; } // the runner gives the kind words and the "Next" button
        api.note(same ? "Listen once more. It was the same word, two times." : "Listen once more. They were two different words.");
        next.hidden = false;
        try { next.focus(); } catch (e) { /* not focusable */ }
        play();
      };
      const pick = (id, label, sign) => {
        const btn = h("button", { type: "button", class: "lp-choice", "data-ears-pick": id, onclick: () => choose(id === "same") },
          h("span", { "aria-hidden": "true", style: "display:block;font-size:2rem;line-height:1.2", text: sign }), h("span", { class: "lp-mid", text: label }));
        buttons[id] = btn;
        return h("li", null, btn);
      };
      // The two answers differ in shape, not in colour: two dots, or a dot and a triangle.
      const list = h("ul", { class: "lp-choices lp-n2 lp-text", "aria-label": "Choices" }, pick("same", "Same", "● ●"), pick("different", "Different", "● ▲"));
      list.addEventListener("keydown", (e) => {
        const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
        if (!step) return;
        const live = Object.values(buttons).filter((x) => !x.disabled), at = live.indexOf(document.activeElement);
        if (at < 0) return;
        e.preventDefault();
        live[(at + step + live.length) % live.length].focus();
      });
      const box = h("div", { class: "lp-choiceround ears-same", "data-lp-key": key, "data-ears-other": other, "data-ears-same": same ? "1" : "0" },
        h("p", { class: "lp-ask", text: "Listen to the two words. Are they the same word, or different?" }),
        h("div", { class: "lp-row" }, again), list, shown, h("div", { class: "lp-row" }, next));
      el.appendChild(box);
      api.setReplay((o) => play(o || {}));
      try { buttons.same.focus({ preventScroll: true }); } catch (e) { /* not focusable */ }
      play();
      return stopPlay;
    },
  };
}

/** roundsB(ctx, pairs) -> the rounds for one sitting of "Same or different?". */
export function roundsB(ctx, pairs = buildPairs(ctx)) {
  return planB(ctx, pairs).map((s) => sameRound(ctx, s)).filter(Boolean);
}

// ---------------- the screen ----------------
const GAMES = [
  { id: "which", title: "Which one is it?", hint: "Hear a word. Tap the one you heard.", sign: "👂", rounds: roundsA },
  { id: "same", title: "Same or different?", hint: "Hear two words. Are they the same?", sign: "● ▲", rounds: roundsB },
];

function mount(el, ctx) {
  let stopRun = null, gone = false;
  const root = h("div", { class: "lp-ears", dir: "ltr", "data-ears-view": "menu" });
  el.appendChild(root);
  const endRun = () => { if (typeof stopRun === "function") { try { stopRun(); } catch (e) { /* leaving must always work */ } } stopRun = null; };
  const clear = () => { endRun(); try { ctx.stopSaying(); } catch (e) { /* no speech */ } root.textContent = ""; };

  function showMenu(focusGame) {
    if (gone) return;
    clear();
    root.removeAttribute("data-ears-playing");
    const pairs = buildPairs(ctx), ready = pairs.length >= MIN_PAIRS;
    root.setAttribute("data-ears-view", ready ? "menu" : "wait");
    root.setAttribute("data-ears-pairs", String(pairs.length));
    const back = h("button", { type: "button", class: "lp-close", "aria-label": "Back to the games", onclick: () => ctx.close() }, h("span", { "aria-hidden": "true", text: "✕" }));
    const head = h("h2", { class: "lp-title", id: "earsTitle", tabindex: "-1", text: TITLE });
    const section = h("section", { class: "lp-hub", "aria-labelledby": "earsTitle" }, h("div", { class: "lp-top" }, back, head));
    if (!ready) {
      const ok = h("button", { type: "button", class: "lp-next", "data-ears-back": "1", onclick: () => ctx.close() }, "Back to the games");
      section.appendChild(h("div", { class: "lp-card", role: "status" },
        h("p", { class: "lp-ask", text: "Meet a few more words first." }),
        h("p", { class: "lp-note", text: "This game uses words that sound alike. It opens when you know some more." }), ok));
      root.appendChild(section);
      try { head.focus(); } catch (e) { /* ignore */ }
      return;
    }
    const list = h("ul", { class: "lp-tiles", "aria-label": "Two listening games" });
    for (const g of GAMES) {
      list.appendChild(h("li", null, h("button", { type: "button", class: "lp-tile", "data-ears-game": g.id, onclick: () => play(g.id) },
        h("span", { "aria-hidden": "true", style: "display:block;font-size:2.25rem;line-height:1.3", text: g.sign }),
        h("span", { class: "lp-tiletitle", text: g.title }), h("span", { style: "display:block;font-size:.875rem", text: g.hint }))));
    }
    list.addEventListener("keydown", (e) => {
      const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
      if (!step) return;
      const tiles = Array.from(list.querySelectorAll(".lp-tile")), at = tiles.indexOf(document.activeElement);
      if (at < 0) return;
      e.preventDefault();
      tiles[(at + step + tiles.length) % tiles.length].focus();
    });
    section.append(h("p", { class: "lp-ask", text: "Some words sound nearly the same. Listen carefully!" }), list);
    root.appendChild(section);
    const again = focusGame ? list.querySelector(`[data-ears-game="${focusGame}"]`) : null;
    try { (again || head).focus(); } catch (e) { /* ignore */ }
  }

  function play(gameId) {
    if (gone) return;
    const game = GAMES.find((g) => g.id === gameId);
    const rounds = game ? game.rounds(ctx) : [];
    if (!rounds.length) return showMenu(gameId);
    clear();
    root.setAttribute("data-ears-view", "rounds"); root.setAttribute("data-ears-playing", gameId);
    stopRun = runRounds(root, ctx, rounds, {
      title: game.title,
      onDone: () => showMenu(gameId),
      onAgain: () => play(gameId), // a fresh mix of pairs
      onClose: () => showMenu(gameId),
    });
  }

  showMenu(null);
  return function unmount() {
    if (gone) return;
    clear(); gone = true;
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "ears",
  title: TITLE,
  icon: "wx:wind",
  order: 9,
  // All listening: not offered where the device has no voice for the language (Belize Kriol).
  available(ctx) { return !!ctx.hasVoice && ctx.keys("w").length >= 2; },
  mount,
  makeRound: whichRound,
};
