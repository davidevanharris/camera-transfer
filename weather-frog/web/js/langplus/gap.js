// Language Animals "plus", game 8: Fill the Gap (a sentence with one word missing, and a picture).
//
// The child sees a picture and a sentence with one word missing (the gap is drawn as a lily pad), hears the
// sentence with a short quiet pause where the word belongs, and picks the missing word from 2 to 4 tiles.
// Nothing is timed or counted against the child: the shared runner gives the kind feedback and saves each answer.
//
// Which sentence a word gets:
//   a clothes word   "{animal} wears {clothes}."  The animal is the one in the word's own picture, so the picture
//                    and the sentence always agree. A clothes word with no picture cannot be asked here.
//   an action word   "{animal} {action}."  The same rule. Animals listed in the plus file's noAction are left out,
//                    and where the language has a feminine form of the action (Hebrew) it follows the animal.
//   an animal        the same two sentences with the animal's name missing, only once the animal is in box 4 or 5.
//   a weather sentence ("m:sunny")  one word of the sentence is missing. The other tiles are the words that stand
//                    in the same place in the language's other weather sentences ("Hace sol / viento / calor"), so
//                    every tile makes a real sentence and only one matches the weather sign.
//   a weather word   ("w:sun")  the weather sentence with the same sign, when the missing word is that word.
// Colours, numbers, body, nature and hello words have no sentence here: makeRound gives null for them.
//
// The other tiles always come from the same kind of word, so every choice is good grammar, and never one that
// would also be true of the picture (the same picture, or the same outfit on another animal).
//
// Tiles: written words (reading, skill "r") or speaker tiles (listening, skill "l"). With a voice: speaker tiles
// in boxes 0-1 (a child who cannot read yet can still play), written words in box 2, and from box 3 the two take
// turns. With no voice for the language (Belize Kriol): written words with the sound guide under each.
import { choicesForBox, levelOfBox } from "./store.js";
import { pickSession, distractors, fill } from "./pick.js";
import { runRounds, h, speaker } from "./runner.js";
import { words, knownWords, joiner } from "./script.js";

export const TITLE = "Fill the gap";
export const SIZE = 6;             // rounds in one sitting, at most
export const GAP_PAUSE_MS = 600;   // the quiet moment where the missing word belongs
export const ANIMAL_GAP_BOX = 4;   // an animal's name is only ever the missing word from this box on
const SLOT_GROUP = { clothes: "clothes", action: "actions" };

// ---------------- small helpers ----------------
const START_MARKS = /^[¡¿«"“„(\[]+/u, END_MARKS = /[.,!?;:…»"”)\]]+$/u;
/** bare("¡sol!") -> { lead: "¡", core: "sol", trail: "!" }: a word with the marks around it taken off. */
export function bare(token) {
  let s = String(token == null ? "" : token), lead = "", trail = "";
  const a = START_MARKS.exec(s); if (a) { lead = a[0]; s = s.slice(lead.length); }
  const b = END_MARKS.exec(s); if (b && b[0].length < s.length) { trail = b[0]; s = s.slice(0, s.length - trail.length); }
  return { lead, core: s, trail };
}
const norm = (s) => bare(s).core.normalize("NFC").toLowerCase();
const hasLetter = (s) => /\p{L}/u.test(String(s || ""));
// Words of a line: at spaces, or in Chinese and Japanese at the content's own words (script.js).
const split = (s, ctx) => words(s, ctx && ctx.code, ctx ? knownWords(ctx.content) : []);
function boxOf(ctx, key) { try { return Math.max(0, Math.min(5, Math.floor(Number(ctx.store.item(ctx.code, key).b) || 0))); } catch (e) { return 0; } }
function shuffle(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
/** iconParts("animal:golden:6") -> { kind: "animal", id: "golden", cell: 6 }; null for no picture. */
export function iconParts(icon) {
  const p = String(icon || "").split(":");
  if (p.length < 2 || !p[1]) return null;
  return { kind: p[0], id: p[1], cell: p[0] === "animal" ? Math.max(0, Math.min(9, Number(p[2]) || 0)) : null };
}
const noAction = (ctx) => (ctx.plus && Array.isArray(ctx.plus.noAction) ? ctx.plus.noAction : []);

/** slotOf(ctx, key) -> "clothes" | "action" | "weather" | "animal" | "mood" | null: the kind of sentence a key can have here. */
export function slotOf(ctx, key) {
  const it = ctx.get(key);
  if (!it || !it.t) return null;
  const kind = String(key).split(":")[0];
  if (kind === "a") return "animal";
  if (kind === "m") return "mood";
  if (kind !== "w") return null;
  return it.group === "clothes" ? "clothes" : it.group === "actions" ? "action" : it.group === "weather" ? "weather" : null;
}

// A word as it stands beside this animal: where the language has a feminine form of an action (Hebrew: tf, trf,
// sayf) and the animal is marked "g": "f", that form is used.
function formFor(ctx, wordKey, animalKey) {
  const w = ctx.get(wordKey), a = animalKey ? ctx.get(animalKey) : null;
  if (!w) return null;
  if (w.group === "actions" && a && a.g === "f" && w.tf) return { ...w, t: w.tf, tr: w.trf || w.tr || null, say: w.sayf || w.say || null };
  return w;
}

// Turns a filled sentence into a cloze: finds the run of tokens that belong to `key`.
function finish(base, filled, ctx) {
  const sep = joiner(ctx && ctx.code);
  const tokens = (filled && filled.tokens) || [];
  const at = [];
  tokens.forEach((t, i) => { if (t.key === base.key) at.push(i); });
  if (!at.length) return null;
  const gapStart = at[0], gapEnd = at[at.length - 1] + 1;
  if (gapEnd - gapStart !== at.length) return null;      // the missing word must be one unbroken run
  if (tokens.length === at.length) return null;          // something of the sentence has to be left
  const lead = bare(tokens[gapStart].t).lead, trail = bare(tokens[gapEnd - 1].t).trail;
  const words = tokens.slice(gapStart, gapEnd).map((t) => t.t);
  words[0] = words[0].slice(lead.length);
  const last = words.length - 1; words[last] = words[last].slice(0, words[last].length - trail.length);
  const before = tokens.slice(0, gapStart).map((t) => t.t).join(sep), after = tokens.slice(gapEnd).map((t) => t.t).join(sep);
  return { ...base, t: filled.t, en: filled.en || "", tr: filled.tr || null, tokens, gapStart, gapEnd, lead, trail, answer: words.join(sep),
    before: hasLetter(before) ? before : "", after: hasLetter(after) ? after : "" };
}

function sentenceCloze(ctx, { key, slot, phraseId, animalKey, wordKey, picture }) {
  const pat = ((ctx.content && ctx.content.phrases) || []).find((p) => p && p.id === phraseId);
  const name = phraseId === "wears" ? "clothes" : "action";
  if (!pat || typeof pat.t !== "string" || !pat.t.includes("{animal}") || !pat.t.includes(`{${name}}`)) return null;
  const animal = ctx.get(animalKey), word = formFor(ctx, wordKey, animalKey);
  if (!animal || !animal.t || !word || !word.t) return null;
  return finish({ key, slot, picture, phraseId, animalKey, wordKey }, fill(ctx, phraseId, { animal: animalKey, [name]: word }), ctx);
}

function wordCloze(ctx, key, slot) {
  const it = ctx.get(key), pic = iconParts(it.icon);
  if (!pic || pic.kind !== "animal") return null;                     // no picture of an animal with it: no sentence
  if (slot === "action" && noAction(ctx).includes(pic.id)) return null;
  return sentenceCloze(ctx, { key, slot, phraseId: slot === "clothes" ? "wears" : "does", animalKey: "a:" + pic.id, wordKey: key, picture: it.icon });
}

function animalCloze(ctx, key, anyBox) {
  if (!anyBox && boxOf(ctx, key) < ANIMAL_GAP_BOX) return null;
  const id = String(key).slice(2), skip = noAction(ctx).includes(id);
  // A clothes or action word whose own picture shows this animal.
  for (const group of ["clothes", "actions"]) {
    if (group === "actions" && skip) continue;
    for (const wk of ctx.keys("w", group)) {
      const w = ctx.get(wk), p = w ? iconParts(w.icon) : null;
      if (!p || p.kind !== "animal" || p.id !== id) continue;
      const c = sentenceCloze(ctx, { key, slot: "animal", phraseId: group === "clothes" ? "wears" : "does", animalKey: key, wordKey: wk, picture: w.icon });
      if (c) return c;
    }
  }
  // Otherwise how the animal moves, beside its plain picture.
  let move = null;
  try { move = !skip && typeof ctx.moveOf === "function" ? ctx.moveOf(id) : null; } catch (e) { move = null; }
  return move ? sentenceCloze(ctx, { key, slot: "animal", phraseId: "does", animalKey: key, wordKey: move, picture: "animal:" + id }) : null;
}

// A weather sentence with one word missing. The word is the one place where this sentence differs from the most
// other weather sentences; those sentences' words become the other tiles. scoreKey is the item the answer is
// saved under: the sentence itself ("m:sunny"), or a weather word ("w:sun") when that is the missing word.
function moodCloze(ctx, moodKey, scoreKey = moodKey) {
  const me = ctx.get(moodKey);
  if (!me || !me.t || !me.icon) return null;
  const mine = split(me.t, ctx);
  if (mine.length < 2) return null;                                   // a one-word sentence would be all gap
  const others = ctx.keys("m").filter((k) => k !== moodKey).map((k) => ctx.get(k)).filter((x) => x && x.t && x.icon && x.icon !== me.icon)
    .map((item) => ({ item, toks: split(item.t, ctx) })).filter((x) => x.toks.length === mine.length);
  let best = -1, mates = [];
  for (let i = 0; i < mine.length; i++) {
    const m = others.filter((o) => o.toks.every((t, j) => (j === i ? !!norm(t) && norm(t) !== norm(mine[i]) : norm(t) === norm(mine[j]))));
    if (m.length && m.length >= mates.length) { best = i; mates = m; }
  }
  if (best < 0 || !norm(mine[best])) return null;
  const tokens = mine.map((t, i) => ({ t, key: i === best ? scoreKey : null }));
  const c = finish({ key: scoreKey, slot: "mood", picture: me.icon, moodKey }, { t: me.t, en: me.en, tr: me.tr, tokens }, ctx);
  if (!c) return null;
  const seen = new Set([norm(c.answer)]), icons = new Set([me.icon]);
  c.mates = [];
  for (const o of mates) {
    const t = bare(o.toks[best]).core;
    if (seen.has(norm(t)) || icons.has(o.item.icon)) continue;
    seen.add(norm(t)); icons.add(o.item.icon);
    c.mates.push({ id: o.item.key, t, icon: o.item.icon });
  }
  return c.mates.length ? c : null;
}

function weatherCloze(ctx, key) {
  const w = ctx.get(key);
  if (!w.icon) return null;
  const want = norm(split(w.t, ctx).pop());
  for (const mk of ctx.keys("m")) {
    const m = ctx.get(mk);
    if (!m || m.icon !== w.icon) continue;
    const c = moodCloze(ctx, mk, key);
    if (c && want && norm(c.answer) === want) return { ...c, slot: "weather" };
  }
  return null;
}

/**
 * buildCloze(ctx, key, { anyBox }) -> the sentence with its gap, or null when the key has no usable sentence.
 *   { key, slot, picture (an icon spec), t, en, tr, tokens: [{ t, key }], gapStart, gapEnd (the gap is the tokens
 *     gapStart ..< gapEnd, all of them carrying `key`), lead, trail (marks around the gap that stay on screen),
 *     answer (the words that go in the gap), before, after (what is said either side of the pause; "" when there
 *     is nothing to say), and for weather sentences mates: [{ id, t, icon }] }
 * anyBox lets an animal's name be the gap whatever its box (for tests and for the game's own tile check).
 */
export function buildCloze(ctx, key, { anyBox = false } = {}) {
  const slot = slotOf(ctx, key);
  try {
    if (slot === "clothes" || slot === "action") return wordCloze(ctx, key, slot);
    if (slot === "animal") return animalCloze(ctx, key, anyBox);
    if (slot === "mood") return moodCloze(ctx, key);
    if (slot === "weather") return weatherCloze(ctx, key);
  } catch (e) { return null; }
  return null;
}

/** fitsPicture(ctx, cloze, item) -> true when this other word would also be true of the picture, so it must not be offered. */
export function fitsPicture(ctx, cloze, item) {
  if (!item) return true;
  if (item.icon && item.icon === cloze.picture) return true;
  const pic = iconParts(cloze.picture), other = iconParts(item.icon);
  // Cells 6 to 9 are outfits: the same cell on another animal shows the same clothes.
  if (cloze.slot === "clothes" && pic && other && pic.kind === "animal" && other.kind === "animal" && pic.cell === other.cell) return true;
  if (cloze.slot === "animal") {
    const me = ctx.get(cloze.key), id = String(item.key || "").slice(2);
    if (pic && pic.kind === "animal" && pic.id === id) return true;
    if (me && me.kind && item.kind && me.kind === item.kind) return true;   // two frogs look like one answer
  }
  return false;
}

/**
 * gapOptions(ctx, cloze, count) -> [{ id, t, tr, say, right }] in the order shown, the right one among them, or
 * null when there is nothing else to offer. count defaults to 2, 3 or 4 by the item's box.
 */
export function gapOptions(ctx, cloze, count) {
  const n = Math.max(2, Math.min(4, Math.floor(count) || choicesForBox(boxOf(ctx, cloze.key))));
  let others;
  if (cloze.slot === "mood" || cloze.slot === "weather") {
    others = shuffle(cloze.mates || [], ctx.rand).slice(0, n - 1).map((m) => ({ id: m.id, t: m.t, tr: null, say: null, right: false }));
  } else {
    const target = ctx.get(cloze.key);
    others = distractors(ctx, cloze.key, 999, "meaning")
      .map((k) => ctx.get(k)).filter((x) => x && x.group === target.group && !fitsPicture(ctx, cloze, x))
      .slice(0, n - 1).map((x) => { const f = cloze.slot === "action" ? formFor(ctx, x.key, cloze.animalKey) : x; return { id: x.key, t: f.t, tr: f.tr || null, say: f.say || null, right: false }; });
  }
  if (!others.length) return null;
  const own = cloze.slot === "mood" || cloze.slot === "weather" ? { t: cloze.answer, tr: null, say: null }
    : cloze.slot === "action" ? formFor(ctx, cloze.key, cloze.animalKey) : ctx.get(cloze.key);
  return shuffle([{ id: cloze.key, t: own.t, tr: own.tr || null, say: own.say || null, right: true }].concat(others), ctx.rand);
}

/** tileMode(ctx, key) -> "text" (written tiles, reading) or "sound" (speaker tiles, listening). */
export function tileMode(ctx, key) {
  if (!ctx.hasVoice) return "text";
  const b = boxOf(ctx, key);
  if (b <= 1) return "sound";
  if (b === 2) return "text";
  let n = 0; try { n = Math.floor(Number(ctx.store.item(ctx.code, key).n) || 0); } catch (e) { n = 0; }
  return n % 2 === 0 ? "text" : "sound";                 // from box 3 the two take turns
}

// ---------------- the look (kept here so no shared file needs a change) ----------------
const CSS = `
.lp-gapround{width:100%}
.lp-gapline{margin:0;font:700 1.5rem/1.6 var(--round);text-align:center;overflow-wrap:anywhere}
.lp-gapslot{white-space:nowrap}
.lp-gappad{display:inline-block;min-width:3.4em;height:1.3em;vertical-align:-0.3em;margin:0 .12em;border-radius:50%;background:#2e7d32;
  clip-path:polygon(50% 50%,100% 24%,100% 0,0 0,0 100%,100% 100%,100% 58%)}
.lp-gappad.lp-gaphum{background:#43a047;box-shadow:inset 0 0 0 3px #1b5e20}
.lp-gappad.is-filled{height:auto;min-width:0;vertical-align:baseline;border-radius:10px;clip-path:none;padding:0 .3em;color:inherit;
  background:color-mix(in srgb,var(--accent) 14%,var(--group));box-shadow:inset 0 -3px 0 var(--accent)}
.lp-gaptr{margin:0;text-align:center}
.lp-gapempty{padding:16px;border-radius:18px;background:var(--group)}
.lp-gapempty h2{font:700 1.25rem/1.3 var(--round);margin:0}
.lp-gapempty p{margin:0;text-align:center}
@media (prefers-reduced-motion:no-preference){html:not(.calm) .lp-gappad.lp-gaphum{animation:lp-gaphum .6s ease-in-out 1}}
@keyframes lp-gaphum{0%,100%{transform:scale(1)}50%{transform:scale(1.12)}}
`;
function ensureStyle() {
  if (typeof document === "undefined" || document.getElementById("lpGapStyle")) return;
  const s = document.createElement("style");
  s.id = "lpGapStyle"; s.textContent = CSS;
  document.head.appendChild(s);
}

// A soft, low "hmm" made here in code for the gap. It is only tried once the child has touched the page (browsers
// keep sound off until then); when it cannot be made the pause is simply quiet.
function makeHum() {
  let ac = null;
  return {
    play() {
      try {
        const AC = window.AudioContext || window.webkitAudioContext;
        if (!AC || !navigator.userActivation || !navigator.userActivation.hasBeenActive) return;
        if (!ac) ac = new AC();
        if (ac.state !== "running") return;
        const t = ac.currentTime, o = ac.createOscillator(), g = ac.createGain();
        o.type = "sine"; o.frequency.setValueAtTime(196, t); o.frequency.linearRampToValueAtTime(175, t + 0.42);
        g.gain.setValueAtTime(0.0001, t); g.gain.linearRampToValueAtTime(0.045, t + 0.08); g.gain.linearRampToValueAtTime(0.0001, t + 0.45);
        o.connect(g); g.connect(ac.destination);
        o.start(t); o.stop(t + 0.5);
      } catch (e) { /* quiet is fine */ }
    },
    close() { try { if (ac) ac.close(); } catch (e) { /* ignore */ } ac = null; },
  };
}

// ---------------- the round ----------------
/**
 * makeRound(ctx, key, { mode, count, anyBox }) -> a round for the shared runner, or null when the key has no
 * usable sentence here (colours, numbers, a word with no picture, an animal below box 4, nothing else to offer).
 * Today's Hop borrows rounds through this (registry makeRound("gap", ctx, key)).
 */
export function makeRound(ctx, key, opts = {}) {
  if (!ctx || typeof ctx.get !== "function") return null;
  const cloze = buildCloze(ctx, key, opts);
  if (!cloze) return null;
  const options = gapOptions(ctx, cloze, opts.count);
  if (!options) return null;
  const mode = opts.mode === "text" || !ctx.hasVoice ? "text" : opts.mode === "sound" ? "sound" : tileMode(ctx, key);
  const b = boxOf(ctx, key);

  return {
    key, skill: mode === "sound" ? "l" : "r", kind: "gap", slot: cloze.slot, mode, cloze, options, choices: options.map((o) => o.id), peek: cloze.en,
    mount(el, api) {
      ensureStyle();
      const voice = !!ctx.hasVoice, sound = mode === "sound" && voice, hum = makeHum();
      let alive = true, run = 0, missed = false, done = false;
      const wait = (ms) => new Promise((r) => setTimeout(r, ms));

      // The sentence, in reading order, with the lily pad where the word is missing.
      const pad = h("span", { class: "lp-gappad", "data-lp-gap": "1", role: "img", lang: "en", "aria-label": "missing word" });
      const line = h("p", { class: "lp-gapline lp-t", lang: ctx.code, dir: ctx.dir, "data-lp-gapline": "1" });
      cloze.tokens.forEach((tok, i) => {
        if (i > cloze.gapStart && i < cloze.gapEnd) return;
        if (line.childNodes.length && joiner(ctx.code)) line.appendChild(document.createTextNode(" ")); // no spaces in Chinese, Japanese
        if (i === cloze.gapStart) line.appendChild(h("span", { class: "lp-gapslot", "data-lp-gapslot": "1" }, cloze.lead || null, pad, cloze.trail || null));
        else line.appendChild(h("span", { class: "lp-gaptok", text: tok.t }));
      });
      const trLine = cloze.tr ? h("p", { class: "la-tr lp-gaptr", hidden: true, text: cloze.tr }) : null;

      // What is said: the part before the gap, a quiet moment (the lily pad shows it), then the rest.
      const sayGapped = async (o) => {
        const me = ++run;
        pad.classList.remove("lp-gaphum");
        try {
          if (cloze.before) await ctx.say(cloze.before, o);
          if (me !== run || !alive) return;
          pad.classList.add("lp-gaphum"); hum.play();
          await wait(GAP_PAUSE_MS);
          pad.classList.remove("lp-gaphum");
          if (me !== run || !alive) return;
          if (cloze.after) await ctx.say(cloze.after, o);
        } catch (e) { /* speech is an extra */ }
      };
      const fillGap = () => {
        pad.classList.remove("lp-gaphum"); pad.classList.add("is-filled");
        pad.removeAttribute("role"); pad.removeAttribute("aria-label"); pad.setAttribute("lang", ctx.code);
        pad.textContent = cloze.answer;
        if (trLine) trLine.hidden = false;
      };

      const showGuide = !voice || (levelOfBox(b) <= 2 && options.some((o) => !!o.tr));
      const list = h("ul", { class: "lp-choices lp-n" + options.length + " lp-" + (sound ? "sound" : "text"), "aria-label": "Choices" });
      const buttons = new Map();
      const pick = (o) => {
        if (done) return;
        const btn = buttons.get(o.id);
        if (o.right) {
          done = true; run++;
          btn.classList.remove("lp-glow"); btn.classList.add("is-right");
          for (const [id, bb] of buttons) if (id !== o.id) { bb.disabled = true; bb.classList.add("lp-faded"); }
          fillGap();
          api.setReplay((opt) => { run++; return ctx.say(cloze.t, opt); });
          api.answer(missed ? "wrong" : "right");
          if (!missed) ctx.say(cloze.t);                 // the whole sentence, now that it is whole
          return;
        }
        if (missed) return;
        missed = true; run++;
        btn.classList.add("lp-wobble");
        for (const [id, bb] of buttons) {
          const right = options.find((x) => x.id === id).right;
          if (right) bb.classList.add("lp-glow");
          else { bb.disabled = true; if (bb !== btn) bb.classList.add("lp-faded"); }
        }
        setTimeout(() => btn.classList.add("lp-faded"), 500);
        const own = options.find((x) => x.right);
        ctx.say(own.t);                                  // the word is said again
        if (/^[wa]:/.test(key)) api.almost(key); else api.note("Almost! Have another look.");
        const rightBtn = buttons.get(own.id);
        if (rightBtn) rightBtn.focus();
      };
      options.forEach((o, i) => {
        let btn;
        if (sound) {
          btn = h("button", { type: "button", class: "lp-choice lp-choose", "data-lp-pick": o.id, "aria-label": "Choose number " + (i + 1), onclick: () => pick(o) }, "Choose");
          list.appendChild(h("li", { class: "lp-soundtile" }, speaker(ctx, o.t, { label: "Hear number " + (i + 1) }), btn));
        } else {
          btn = h("button", { type: "button", class: "lp-choice", "data-lp-pick": o.id, onclick: () => pick(o) },
            h("span", { class: "lp-word lp-mid" }, ctx.text(o.t),
              o.tr ? h("span", { class: "la-tr", text: o.tr }) : null,
              o.say && showGuide ? h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), o.say) : null));
          list.appendChild(h("li", null, btn));
        }
        buttons.set(o.id, btn);
      });
      // A speaker tile's own word must not be talked over by the rest of the sentence.
      list.addEventListener("click", () => { run++; pad.classList.remove("lp-gaphum"); }, true);
      // Arrow keys move between the choices (never mirrored, also for Hebrew).
      list.addEventListener("keydown", (e) => {
        const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
        if (!step) return;
        const live = Array.from(list.querySelectorAll(".lp-choice")).filter((x) => !x.disabled);
        const at = live.indexOf(document.activeElement);
        if (at < 0 || !live.length) return;
        e.preventDefault();
        live[(at + step + live.length) % live.length].focus();
      });

      el.appendChild(h("div", { class: "lp-choiceround lp-gapround", "data-lp-key": key, "data-lp-gapmode": sound ? "sound" : "text", "data-lp-slot": cloze.slot },
        h("p", { class: "lp-ask", text: sound ? "Which one is the missing word?" : "Which word is missing?" }),
        ctx.picture(cloze.picture, 140), line, trLine, list));
      if (voice) { api.setReplay(sayGapped); sayGapped(); } else api.setReplay(null);
      return () => { alive = false; run++; hum.close(); };
    },
  };
}

// ---------------- the game ----------------
/** poolKeys(ctx, { anyBox }) -> every key that has a usable sentence here, in the content's order: clothes, actions, weather words, weather sentences, animals. */
export function poolKeys(ctx, { anyBox = false } = {}) {
  const all = ctx.keys("w", "clothes").concat(ctx.keys("w", "actions"), ctx.keys("w", "weather"), ctx.keys("m"), ctx.keys("a"));
  return all.filter((k) => { const c = buildCloze(ctx, k, { anyBox }); return !!c && !!gapOptions(ctx, c, 2); });
}

/** sessionRounds(ctx) -> the rounds for one sitting: only words the child has already met, ready ones first. */
export function sessionRounds(ctx) {
  const pool = poolKeys(ctx).filter((k) => boxOf(ctx, k) >= 1);
  return pickSession(ctx.code, pool, { size: SIZE, maxNew: 0 }).map((k) => makeRound(ctx, k)).filter(Boolean);
}

const canPlay = new WeakMap();
function available(ctx) {
  if (!ctx || typeof ctx.get !== "function") return false;
  if (!canPlay.has(ctx)) {
    let ok = false;
    try { ok = ctx.keys("w", "clothes").concat(ctx.keys("w", "actions"), ctx.keys("m")).some((k) => { const c = buildCloze(ctx, k); return !!c && !!gapOptions(ctx, c, 2); }); } catch (e) { ok = false; }
    canPlay.set(ctx, ok);
  }
  return canPlay.get(ctx);
}

function mount(el, ctx) {
  ensureStyle();
  let stop = null;
  const start = () => {
    if (stop) { stop(); stop = null; }
    el.textContent = "";
    const rounds = sessionRounds(ctx);
    if (!rounds.length) {
      // Nothing met yet: a sentence with a hole in it is no way to meet a word for the first time.
      el.appendChild(h("div", { class: "lp-card lp-gapempty", "data-lp-gapempty": "1" },
        h("h2", { text: TITLE }),
        ctx.picture(feature.icon, 96),
        h("p", { class: "lp-ask", text: "Meet a few more words first. Then come back and find the missing words." }),
        h("button", { type: "button", class: "lp-next", "data-lp-gapback": "1", onclick: () => ctx.close() }, "Back")));
      return;
    }
    stop = runRounds(el, ctx, rounds, { title: TITLE, onAgain: start });
  };
  start();
  return () => { if (stop) stop(); stop = null; el.textContent = ""; };
}

const feature = { id: "gap", title: TITLE, icon: "animal:glass-manduriacu:7", order: 8, available, mount, makeRound: (ctx, key) => makeRound(ctx, key) };
export default feature;
