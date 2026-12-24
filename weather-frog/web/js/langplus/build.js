// Language Animals "plus", game 5: Build a Sentence.
//
// The child sees a picture (an animal in its clothes, or doing something), hears the sentence, and taps word
// tiles in order to build it. Tapping a tile says that word. A tile that is the next word locks into the line;
// any other tile wobbles and goes back. There is no way to fail: the first miss only means the sentence counts
// as "built with help", and a second miss on the same gap makes the right tile pulse.
//
// Everything comes from what the language file already has: the "wears", "does" and "here" sentence patterns,
// the animal names, and the clothes and action words. Only words the child already knows a little (box 2 and
// up) are used. Nothing is typed, nothing leaves the device, and nothing is read from storage except through ctx.
//
// The first half of this file is plain logic (which sentence, which picture, which tiles, how taps are judged)
// and is what the tests drive; the second half draws the round.
import { fill } from "./pick.js";
import { WEAR_WORD } from "./context.js";
import { runRounds, h } from "./runner.js";
import { joiner, words as wordsOf, knownWords } from "./script.js";

export const CLOTHES_GROUP = "clothes", ACTIONS_GROUP = "actions";
/** A word must be at least this box (level 2, a sprout) before it is used here. */
export const MIN_BOX = 2;
/** From this box a name of several words is split into one tile per word. */
export const SPLIT_BOX = 4;
const SESSION_SIZE = 5;

// ---------------- small helpers ----------------
const boxOf = (ctx, key) => { try { return ctx.store.item(ctx.code, key).b || 0; } catch (e) { return 0; } };
const builtTimes = (ctx, key) => { try { const it = ctx.store.item(ctx.code, key); return (it.sk && it.sk.b && it.sk.b[1]) || 0; } catch (e) { return 0; } };
const animalId = (key) => String(key).slice(2);
/** "animal:golden:6" -> { id: "golden", cell: 6 }; anything else -> null. */
export function animalIcon(icon) {
  const [kind, id, cell] = String(icon || "").split(":");
  return kind === "animal" && id ? { id, cell: Math.max(0, Math.min(9, Number(cell) || 0)) } : null;
}
/** A tile's words made plain for comparing only: lower case, no punctuation at either end. */
export const plainText = (t) => String(t == null ? "" : t).normalize("NFC").toLowerCase().replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}\p{M}]+$/gu, "").replace(/\s+/g, " ").trim();
const tailOf = (t) => { const m = /[^\p{L}\p{N}\p{M}]+$/u.exec(String(t || "")); return m ? m[0] : ""; };
function shuffled(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
const pickOne = (list, rand) => (list.length ? list[Math.min(list.length - 1, Math.floor((typeof rand === "function" ? rand() : Math.random()) * list.length))] : null);
// The sprite cell that shows a piece of clothing on every animal (6 sun hat, 7 leaf umbrella, 8 scarf, 9 nightcap).
const WEAR_CELL = {};
for (const cell of Object.keys(WEAR_WORD)) WEAR_CELL[WEAR_WORD[cell]] = Number(cell);

/** The sentence pattern, unless the language has none or its translators marked it "not sure yet". */
function pattern(ctx, id) {
  const list = (ctx.content && Array.isArray(ctx.content.phrases)) ? ctx.content.phrases : [];
  const p = list.find((x) => x && x.id === id);
  return p && typeof p.t === "string" && p.t && p.sure !== false ? p : null;
}
/** "clothes", "action" or "animal" for a key this game can build a sentence around; null for anything else. */
export function slotOf(ctx, key) {
  const it = ctx.get(key);
  if (!it || !it.t) return null;
  if (String(key).startsWith("a:")) return "animal";
  if (!String(key).startsWith("w:")) return null;
  return it.group === CLOTHES_GROUP ? "clothes" : it.group === ACTIONS_GROUP ? "action" : null;
}
const noAction = (ctx) => new Set(ctx.plus && Array.isArray(ctx.plus.noAction) ? ctx.plus.noAction.map(String) : []);

/**
 * The action word as it is said beside this animal. Hebrew action words have a second form for a feminine
 * animal (tf / trf / sayf). Null when the word has two forms and the file does not say which the animal takes.
 */
export function actionForm(word, animal) {
  if (!word || !animal) return null;
  if (!word.tf) return word;
  if (animal.g === "f") return { ...word, t: word.tf, tr: word.trf || word.tr || null, say: word.sayf || word.say || null };
  return animal.g === "m" ? word : null;
}

/**
 * The animals a sentence may be about, best first: today's animals the child knows (box 2 and up), other known
 * animals, today's animals, then any. `allowed` filters ids. One is picked from the best group that has any.
 */
function chooseAnimal(ctx, allowed) {
  const all = ctx.keys("a").map(animalId).filter((id) => { const a = ctx.get("a:" + id); return a && a.t && (!allowed || allowed(id, a)); });
  if (!all.length) return null;
  const today = new Set((ctx.animalsToday || []).map(String));
  const known = (id) => boxOf(ctx, "a:" + id) >= MIN_BOX;
  const tiers = [all.filter((id) => today.has(id) && known(id)), all.filter(known), all.filter((id) => today.has(id)), all];
  return pickOne(tiers.find((t) => t.length) || [], ctx.rand);
}

/**
 * scene(ctx, key, { animal }) -> { phrase, key, animal, word, picture, form } or null
 * Which sentence and which picture go with a word. `key` is a clothes word ("w:scarf": the "wears" pattern), an
 * action word ("w:hops": "does") or an animal ("a:golden": "here"). `animal` (an id) fixes the animal for tests.
 *   clothes  the four pieces every animal can wear are drawn on the chosen animal; any other clothes word is
 *            shown with the animal in its own picture; a clothes word with no animal picture cannot be used.
 *   action   an animal that really moves that way (its own moving picture); else the animal in the word's
 *            picture; else any animal, shown resting. Animals in the plus file's noAction list are never used,
 *            nor is an animal whose form of the word is not known.
 */
export function scene(ctx, key, { animal } = {}) {
  const slot = slotOf(ctx, key);
  if (!slot) return null;
  if (slot === "animal") {
    return pattern(ctx, "here") ? { phrase: "here", key, animal: key, word: null, picture: "animal:" + animalId(key) + ":0", form: null } : null;
  }
  const word = ctx.get(key), icon = animalIcon(word.icon);
  const has = (id) => { const a = ctx.get("a:" + id); return !!(a && a.t); };
  if (slot === "clothes") {
    if (!pattern(ctx, "wears")) return null;
    const cell = WEAR_CELL[String(key).slice(2)];
    if (cell != null) {
      const id = animal && has(animal) ? animal : chooseAnimal(ctx);
      return id ? { phrase: "wears", key, animal: "a:" + id, word: key, picture: `animal:${id}:${cell}`, form: word } : null;
    }
    if (!icon || (animal && animal !== icon.id)) return null;
    return has(icon.id) ? { phrase: "wears", key, animal: "a:" + icon.id, word: key, picture: word.icon, form: word } : null;
  }
  if (!pattern(ctx, "does")) return null;
  const barred = noAction(ctx);
  const ok = (id, a) => !barred.has(id) && !!actionForm(word, a || ctx.get("a:" + id));
  const made = (id, picture) => ({ phrase: "does", key, animal: "a:" + id, word: key, picture, form: actionForm(word, ctx.get("a:" + id)) });
  const moves = (id) => { try { return typeof ctx.moveOf === "function" && ctx.moveOf(id) === key; } catch (e) { return false; } };
  if (animal) {
    if (!has(animal) || !ok(animal)) return null;
    return made(animal, moves(animal) ? `animal:${animal}:1` : icon && icon.id === animal ? word.icon : `animal:${animal}:0`);
  }
  const mover = chooseAnimal(ctx, (id, a) => ok(id, a) && moves(id));
  if (mover) return made(mover, `animal:${mover}:1`);
  if (icon && has(icon.id) && ok(icon.id)) return made(icon.id, word.icon);
  const any = chooseAnimal(ctx, ok);
  return any ? made(any, `animal:${any}:0`) : null;
}

/** True when the picture would also be a fair picture of this other word, so it must not be offered as a wrong tile. */
export function fitsPicture(ctx, picture, key) {
  const it = ctx.get(key);
  if (!it) return false;
  if (it.icon && it.icon === picture) return true;
  const pic = animalIcon(picture), own = animalIcon(it.icon);
  if (!pic) return false;
  // The same clothes cell on another animal is the same clothes (the scarf picture also shows the woolly hat).
  if (it.group === CLOTHES_GROUP && own && own.cell >= 6 && own.cell === pic.cell) return true;
  if (it.group === ACTIONS_GROUP) {
    if (pic.cell === 1) { try { if (typeof ctx.moveOf === "function" && ctx.moveOf(pic.id) === key) return true; } catch (e) { /* not a mover */ } }
    if (own && own.id === pic.id && own.cell === pic.cell) return true;
  }
  return false;
}

/**
 * tilesOf(ctx, tokens) -> [{ t, key, whole, tr, say }]
 * The sentence as tiles, in reading (logical) order. Words of the pattern are one tile each. A name of several
 * words ("un paraguas de hoja") is ONE tile while its item is in box 3 or lower, and one tile per word from box 4.
 * Punctuation stays on its word, capitals stay as written.
 */
export function tilesOf(ctx, tokens, forms = {}) {
  const out = [];
  let i = 0;
  while (i < tokens.length) {
    const tok = tokens[i];
    if (!tok.key) { out.push({ t: tok.t, key: null, whole: false, tr: null, say: null }); i++; continue; }
    let j = i;
    while (j < tokens.length && tokens[j].key === tok.key) j++;
    const run = tokens.slice(i, j), it = forms[tok.key] || ctx.get(tok.key) || {};
    if (run.length === 1 || boxOf(ctx, tok.key) < SPLIT_BOX) out.push({ t: run.map((x) => x.t).join(joiner(ctx.code)), key: tok.key, whole: true, tr: it.tr || null, say: it.say || null });
    else for (const x of run) out.push({ t: x.t, key: tok.key, whole: false, tr: null, say: null });
    i = j;
  }
  return out;
}

/**
 * How many extra (wrong) tiles to add: none the first time a pattern is ever built, one after that, two once the
 * word is in box 4 or 5. "Ever built" is read from the progress itself (the building counts of that pattern's words).
 */
export function extraCount(ctx, sc) {
  const group = sc.phrase === "wears" ? ctx.keys("w", CLOTHES_GROUP) : sc.phrase === "does" ? ctx.keys("w", ACTIONS_GROUP) : ctx.keys("a");
  if (!group.some((k) => builtTimes(ctx, k) > 0)) return 0;
  return boxOf(ctx, sc.key) >= SPLIT_BOX ? 2 : 1;
}

/**
 * Extra tiles: words of the same kind as the gap (other clothes for "wears", other actions for "does"; clothes
 * for "here", which cannot make a sentence there). Never one the picture would also fit, never one that reads
 * the same as a tile already there. They copy the gap's punctuation so the full stop gives nothing away.
 */
export function extraTiles(ctx, sc, target, n) {
  if (!(n > 0)) return [];
  const pool = sc.phrase === "does" ? ctx.keys("w", ACTIONS_GROUP) : ctx.keys("w", CLOTHES_GROUP);
  const animal = ctx.get(sc.animal);
  const taken = new Set(target.map((x) => plainText(x.t)));
  // A "here" sentence has no clothes or action gap (sc.word is null): never match the pattern's own words (key null).
  const own = sc.word ? target.filter((x) => x.key === sc.word) : [], split = own.length > 1 || (own.length === 1 && !own[0].whole);
  const tail = own.length ? tailOf(own[own.length - 1].t) : "";
  const out = [];
  for (const k of shuffled(pool.filter((x) => x !== sc.word), ctx.rand)) {
    if (out.length >= n) break;
    let it = ctx.get(k);
    if (!it || !it.t || fitsPicture(ctx, sc.picture, k)) continue;
    if (sc.phrase === "does") { it = actionForm(it, animal); if (!it) continue; }
    const words = wordsOf(it.t, ctx.code, knownWords(ctx.content));
    // When the word itself is in separate tiles, so is the extra: its last word that is not already on the table.
    let text = it.t, whole = true;
    if (split && words.length > 1) { const free = words.filter((w) => !taken.has(plainText(w))); if (!free.length) continue; text = free[free.length - 1]; whole = false; }
    if (taken.has(plainText(text))) continue;
    taken.add(plainText(text));
    out.push({ t: text + tail, key: k, whole, tr: whole ? it.tr || null : null, say: whole ? it.say || null : null, extra: true });
  }
  return out;
}

/**
 * plan(ctx, key, { animal, extras }) -> the whole round, worked out before anything is drawn, or null:
 *   { phrase, key, animal, word, picture, filled: { t, en, tr?, tokens }, target: [tile], tray: [tile], extras }
 * target is the sentence in reading order (for Hebrew: first word first, whatever side it is drawn on); tray is
 * target plus the extra tiles, mixed. `extras` forces the number of extra tiles (tests).
 */
export function plan(ctx, key, opts = {}) {
  const sc = scene(ctx, key, opts);
  if (!sc) return null;
  const values = sc.phrase === "wears" ? { animal: sc.animal, clothes: sc.form } : sc.phrase === "does" ? { animal: sc.animal, action: sc.form } : { animal: sc.animal };
  const filled = fill(ctx, sc.phrase, values);
  if (!filled || filled.tokens.length < 2 || /[{}]/.test(filled.t)) return null;
  const target = tilesOf(ctx, filled.tokens, sc.word && sc.form ? { [sc.word]: sc.form } : {});
  if (target.length < 2) return null;
  const want = opts.extras == null ? extraCount(ctx, sc) : Math.max(0, Math.floor(opts.extras));
  const extra = extraTiles(ctx, sc, target, want);
  let tray = shuffled(target.concat(extra), ctx.rand);
  // A tray that already reads as the answer is no puzzle: turn it round.
  if (tray.slice(0, target.length).every((x, i) => x.t === target[i].t)) tray = tray.slice(1).concat(tray.slice(0, 1));
  return { ...sc, filled, target, tray, extras: extra.length };
}

/**
 * board(plan) -> the judge for one round, with no screen:
 *   tap(i)   i is a place in plan.tray. -> { ok: true, slot, done } when that tile is the next word (it is then
 *            used up), or { ok: false, slot, pulse } where pulse is the tray place of the right tile from the
 *            second miss on the same gap (else null). Tiles are compared by their words, in reading order, so
 *            two tiles that read the same may stand in for each other. A used tile, or a tap after the end, is ignored.
 *   result() "right" with no miss at all, otherwise "helped". Never "wrong".
 */
export function board(pl) {
  const used = new Set();
  let slot = 0, misses = 0, here = 0;
  const done = () => slot >= pl.target.length;
  return {
    get slot() { return slot; }, get misses() { return misses; }, get done() { return done(); },
    used: (i) => used.has(i),
    result: () => (misses === 0 ? "right" : "helped"),
    tap(i) {
      if (done() || used.has(i) || !pl.tray[i]) return { ok: false, ignored: true, slot, pulse: null };
      if (pl.tray[i].t === pl.target[slot].t) { used.add(i); slot++; here = 0; return { ok: true, slot: slot - 1, done: done() }; }
      misses++; here++;
      const right = here >= 2 ? pl.tray.findIndex((x, j) => !used.has(j) && x.t === pl.target[slot].t) : -1;
      return { ok: false, slot, pulse: right >= 0 ? right : null };
    },
  };
}

/** The words this game can use now: clothes and action words in box 2 or higher that have a sentence and a picture. */
export function candidates(ctx) {
  const keys = ctx.keys("w", CLOTHES_GROUP).concat(ctx.keys("w", ACTIONS_GROUP));
  return keys.filter((k) => boxOf(ctx, k) >= MIN_BOX && !!scene(ctx, k));
}

/** The plans for one sitting: words that are ready to review first, then the rest mixed, and one "here" sentence when an animal is known. */
export function session(ctx, size = SESSION_SIZE) {
  const pool = candidates(ctx);
  let due = [];
  try { due = ctx.store.due(ctx.code, pool, { limit: size }); } catch (e) { due = []; }
  const keys = due.concat(shuffled(pool.filter((k) => !due.includes(k)), ctx.rand)).slice(0, size);
  const plans = keys.map((k) => plan(ctx, k)).filter(Boolean);
  // One "is here" sentence about an animal the child already knows, when there is one.
  if (plans.length) {
    const isKnown = (k) => boxOf(ctx, k) >= MIN_BOX && !!ctx.get(k);
    const today = (ctx.animalsToday || []).map((id) => "a:" + id).filter(isKnown);
    const who = pickOne(today.length ? today : ctx.keys("a").filter(isKnown), ctx.rand);
    const p = who ? plan(ctx, who) : null;
    if (p) plans.splice(Math.min(1, plans.length), 0, p);
  }
  return plans;
}

// ---------------- the round on screen ----------------
const STYLE_ID = "lpBuildStyle";
function addStyle() {
  if (typeof document === "undefined" || document.getElementById(STYLE_ID)) return;
  const s = document.createElement("style");
  s.id = STYLE_ID;
  s.textContent = `
.lpb{display:flex;flex-direction:column;align-items:center;gap:14px}
.lpb-picwrap{display:inline-block}
.lpb-line,.lpb-tray{display:flex;flex-wrap:wrap;justify-content:center;gap:8px;list-style:none;margin:0;padding:0;width:100%}
.lpb-line{min-height:60px;padding:8px;border-radius:18px;border:2px dashed var(--rule,#8a8a8a)}
.lpb-line.is-done{border-style:solid;border-color:var(--accent,#0f7a6b)}
.lpb-slot{min-width:56px;min-height:48px;padding:8px 12px;border-radius:14px;display:flex;flex-direction:column;align-items:center;justify-content:center;font:700 1.15rem/1.25 var(--round,inherit)}
.lpb-slot.is-empty{border-bottom:4px solid var(--rule,#8a8a8a);border-radius:0}
.lpb-slot.is-now{border-bottom-color:var(--accent,#0f7a6b)}
.lpb-slot.is-full{background:color-mix(in srgb,var(--accent,#0f7a6b) 14%,var(--group,#fff));border:2px solid var(--accent,#0f7a6b)}
.lpb-tile{min-width:56px;min-height:52px;padding:8px 14px;border-radius:14px;background:var(--group,#fff);border:2px solid var(--rule,#8a8a8a);color:inherit;
  font:700 1.15rem/1.25 var(--round,inherit);display:flex;flex-direction:column;align-items:center;justify-content:center;cursor:pointer;touch-action:manipulation}
.lpb-tile[disabled]{visibility:hidden}
.lpb-tile.lpb-pulse{border:4px dashed var(--accent,#0f7a6b);background:color-mix(in srgb,var(--accent,#0f7a6b) 12%,var(--group,#fff))}
.lpb-tile.lpb-back{opacity:.45}
.lpb-tile .la-tr,.lpb-slot .la-tr{font-weight:400;font-size:.85rem}
.lpb-guide{margin:0;font:700 1.4rem/1.3 var(--round,inherit);text-align:center}
.lpb-whole{margin:0;text-align:center}
@media (prefers-reduced-motion:no-preference){
  html:not(.calm) .lpb-tile{transition:opacity .3s,background-color .2s,border-color .2s}
  html:not(.calm) .lpb-tile.lpb-pulse{animation:lpb-pulse .9s ease-in-out 3}
}
@keyframes lpb-pulse{0%,100%{transform:scale(1)}50%{transform:scale(1.08)}}`;
  document.head.appendChild(s);
}

const LONG_PRESS_MS = 550, SPEAK_WAIT_MS = 9000;

/**
 * buildRound(ctx, plan) -> a round for the runner: { key, skill: "b", kind: "build", peek, plan, mount }.
 * Finishing with no miss is "right" for the clothes or action word (for a "here" sentence, for the animal);
 * any miss, or a peek at the English, makes it "helped". The animal in a clothes or action sentence is noted as "seen".
 */
export function buildRound(ctx, pl) {
  if (!pl || !pl.target || pl.target.length < 2) return null;
  return {
    key: pl.key, skill: "b", kind: "build", peek: pl.filled.en, plan: pl,
    mount(el, api) {
      addStyle();
      const judge = board(pl);
      let gone = false, finished = false, told = false, saved = false, pressTimer = 0, longPressed = false;
      const timers = new Set();
      const later = (fn, ms) => { const t = setTimeout(() => { timers.delete(t); if (!gone) fn(); }, ms); timers.add(t); };

      const pic = ctx.picture(pl.picture, 150);
      const picWrap = h("div", { class: "lpb-picwrap", "data-lpb-picture": pl.picture }, pic);
      const line = h("ol", { class: "lpb-line", dir: ctx.dir, lang: ctx.code, "aria-label": "Your sentence", "data-lpb-line": "1" });
      const slots = pl.target.map((x, i) => {
        const li = h("li", { class: "lpb-slot is-empty" + (i === 0 ? " is-now" : ""), "data-lpb-slot": i, "aria-label": "Empty place " + (i + 1) });
        line.appendChild(li);
        return li;
      });
      const tray = h("ul", { class: "lpb-tray", dir: ctx.dir, "aria-label": "Word tiles", "data-lpb-tray": "1" });
      const guide = h("p", { class: "lpb-guide", hidden: true, "data-lpb-guide": "1" });
      const whole = h("div", { class: "lpb-whole", hidden: true, "data-lpb-whole": "1" });
      const face = (x) => [ctx.text(x.t), x.tr ? h("span", { class: "la-tr", text: x.tr }) : null];

      const showGuide = (x) => {
        if (!x.say) return;
        guide.textContent = "";
        guide.append(h("span", { class: "sr", text: "Say it like this: " }), x.say);
        guide.hidden = false;
      };
      const buttons = pl.tray.map((x, i) => {
        const b = h("button", { type: "button", class: "lpb-tile", "data-lpb-tile": i, "data-lpb-t": x.t, lang: ctx.code }, face(x));
        // Without a voice for the language, a long press shows the sound guide in large letters.
        b.addEventListener("pointerdown", () => { longPressed = false; clearTimeout(pressTimer); if (!ctx.hasVoice && x.say) pressTimer = setTimeout(() => { longPressed = true; showGuide(x); }, LONG_PRESS_MS); });
        for (const ev of ["pointerup", "pointerleave", "pointercancel"]) b.addEventListener(ev, () => clearTimeout(pressTimer));
        b.addEventListener("contextmenu", (e) => { if (!ctx.hasVoice && x.say) { e.preventDefault(); showGuide(x); } });
        b.addEventListener("click", () => { if (longPressed) { longPressed = false; return; } tap(i); });
        tray.appendChild(h("li", null, b));
        return b;
      });
      const focusNext = () => { const b = buttons.find((x) => !x.disabled); if (b) { try { b.focus(); } catch (e) { /* ignore */ } } };

      function tap(i) {
        if (finished || gone) return;
        const x = pl.tray[i], r = judge.tap(i);
        if (r.ignored) return;
        ctx.say(x.t); // tapping a tile says that word (nothing when the device has no voice for the language)
        if (r.ok) {
          const li = slots[r.slot];
          li.className = "lpb-slot is-full"; li.textContent = ""; li.append(...face(x).filter(Boolean)); li.removeAttribute("aria-label");
          buttons[i].disabled = true;
          for (const b of buttons) b.classList.remove("lpb-pulse");
          if (slots[r.slot + 1]) slots[r.slot + 1].classList.add("is-now");
          if (r.done) finish(); else focusNext();
          return;
        }
        // Not the next word: the tile wobbles (or dims, when movement is turned down) and stays in the tray.
        api.hint();
        const b = buttons[i], cls = ctx.reduceMotion ? "lpb-back" : "lp-wobble";
        b.classList.remove(cls); void b.offsetWidth; b.classList.add(cls);
        later(() => b.classList.remove(cls), 600);
        if (!told) { told = true; api.note("Nearly! Try another tile."); }
        if (r.pulse != null) { buttons[r.pulse].classList.add("lpb-pulse"); try { buttons[r.pulse].focus(); } catch (e) { /* ignore */ } }
      }

      function save() {
        if (saved) return;
        saved = true;
        // The animal in the picture was looked at and heard, not asked about.
        if (api.scored && pl.word && pl.animal !== pl.key) { try { ctx.store.record(ctx.code, pl.animal, { result: "seen" }); } catch (e) { /* saving must not stop the game */ } }
        api.answer(judge.result());
      }
      function finish() {
        finished = true;
        line.classList.add("is-done");
        tray.hidden = true; guide.hidden = true;
        whole.hidden = false;
        if (pl.filled.tr) whole.appendChild(h("p", { class: "la-tr", text: pl.filled.tr }));
        if (!ctx.hasVoice) {
          // No voice: the sentence is shown, not spoken, with the sound guides a grown-up can read aloud.
          const says = pl.target.filter((x) => x.whole && x.say).map((x) => x.say);
          const keys = Array.from(new Set(pl.target.map((x) => x.key).filter(Boolean)));
          const guides = says.length ? says : keys.map((k) => (k === pl.word && pl.form ? pl.form.say : (ctx.get(k) || {}).say)).filter(Boolean);
          if (guides.length) whole.appendChild(h("p", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), guides.join(" … ")));
        }
        pic.classList.add(ctx.reduceMotion ? "lp-fadein" : "lp-hop");
        // The finished sentence is spoken first; the kind words from the runner follow it.
        let waited = false;
        const go = () => { if (waited || gone) return; waited = true; save(); };
        later(go, SPEAK_WAIT_MS);
        Promise.resolve().then(() => ctx.say(pl.filled.t)).then(go, go);
      }

      // Arrow keys move between the tiles that are left (never mirrored, also for Hebrew).
      tray.addEventListener("keydown", (e) => {
        const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
        if (!step) return;
        const live = buttons.filter((b) => !b.disabled), at = live.indexOf(document.activeElement);
        if (at < 0 || !live.length) return;
        e.preventDefault();
        live[(at + step + live.length) % live.length].focus();
      });

      el.appendChild(h("div", { class: "lpb", "data-lp-key": pl.key, "data-lpb-phrase": pl.phrase },
        h("p", { class: "lp-ask", text: "Tap the words to build the sentence." }), picWrap, line, whole, tray, guide));
      api.setReplay((o) => ctx.say(pl.filled.t, o));
      ctx.say(pl.filled.t);

      return () => {
        // Leaving while the finished sentence is still being said: it was built, so it is saved.
        if (finished && !saved && api.scored) {
          saved = true;
          try {
            if (pl.word && pl.animal !== pl.key) ctx.store.record(ctx.code, pl.animal, { result: "seen" });
            ctx.store.record(ctx.code, pl.key, { skill: "b", result: api.peeked() ? "helped" : judge.result() });
          } catch (e) { /* never block leaving */ }
        }
        gone = true;
        clearTimeout(pressTimer);
        for (const t of timers) clearTimeout(t);
        timers.clear();
      };
    },
  };
}

/** A round about one word or animal, for Today's Hop. Null for anything that has no sentence here (colours, numbers). */
export function makeRound(ctx, key) {
  return buildRound(ctx, plan(ctx, key));
}

function mount(el, ctx) {
  let stop = null, gone = false;
  const start = () => {
    if (gone) return;
    if (stop) { stop(); stop = null; }
    el.textContent = "";
    const rounds = session(ctx).map((p) => buildRound(ctx, p)).filter(Boolean);
    if (!rounds.length) {
      // Nothing is ready yet (the tile is normally not shown then): say so kindly and offer the way back.
      el.appendChild(h("div", { class: "lp-card", "data-lpb-empty": "1" },
        h("h2", { class: "lp-title", text: "Build a Sentence" }),
        h("p", { class: "lp-ask", text: "Your clothes and action words are still seeds. Play with them a little more, then come back to build sentences." }),
        h("button", { type: "button", class: "lp-next", onclick: () => ctx.close() }, "Back")));
      return;
    }
    stop = runRounds(el, ctx, rounds, { title: "Build a Sentence", onAgain: start });
  };
  start();
  return () => { gone = true; if (stop) stop(); stop = null; el.textContent = ""; };
}

export default {
  id: "build",
  title: "Build a Sentence",
  icon: "animal:golden:6",
  order: 5,
  available(ctx) {
    try { return candidates(ctx).length > 0; } catch (e) { return false; }
  },
  mount,
  makeRound,
};
