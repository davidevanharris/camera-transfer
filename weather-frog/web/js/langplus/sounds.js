// Language Animals "plus", game 12: Sound Guide and Letters.
//
// The child looks through the special sounds and letters of the language, one card at a time. A card shows the
// letter or letters, what they sound like ("ny in canyon"), and two or three words with those letters marked;
// each word can be heard. Looking at a card is saved as "seen" for the sound ("s:<id>").
//   The cards come from the plus file (plus.sounds). Without them, a language that is not written in our letters
//   (Russian, Hebrew) still gets one card for each first letter in its word list, with words as examples and no
//   "sounds like" line (nothing is saved for those: there is no sound to save them under). Any other language
//   without plus.sounds does not get this game.
//   Cards whose example words the child has already met come first.
// "Find the letter" (only for a language that is not written in our letters): six rounds. A word the child has
//   met is heard and shown large with its first letter marked; the child taps that letter among three. It is
//   saved (reading) under the sound that has this letter when the plus file has one; otherwise nothing is saved.
// With no voice for the language (Belize Kriol, or a device without one) nothing is read aloud: the cards show
// the sound guides in large letters and the line "Read these aloud together."
// The marked letters are found in the word as written: the first place they come, capitals and small letters
// alike. A letter and the signs that sit on it (Hebrew vowel points, the stress mark over a Russian vowel) are
// one letter and are marked together; "ñ" is its own letter and is not found by "n". A Devanagari, Bengali or
// Telugu letter keeps its vowel sign; Chinese characters get no first-letter cards (each is a word, not a letter).
import { runRounds, h, speaker } from "./runner.js";
import { graphemes, isHan } from "./script.js";

export const TITLE = "Sounds and Letters";
export const GAME_TITLE = "Find the letter";
export const ICON = "animal:alala";
export const ROUNDS = 6;
export const CHOICES = 3;
export const MAX_EXAMPLES = 3;
export const GROWNUP_LINE = "Read these aloud together.";

const isMark = (ch) => /\p{M}/u.test(ch);
const isLetter = (ch) => /\p{L}/u.test(ch);
const isLatin = (ch) => /\p{Script=Latin}/u.test(ch);

/** The text as it is searched and shown: composed, so "ñ" is one character however the file wrote it. */
export const norm = (text) => String(text == null ? "" : text).normalize("NFC");

/**
 * clusters(text) -> [{ t, base, marks, at, end }]
 * The letters as a reader sees them: a character with the signs that sit on it. base is the character in small
 * letters; at and end are places in norm(text) (end is one past the last sign).
 */
export function clusters(text) {
  const out = [];
  let at = 0;
  // Grapheme clusters (script.js): the first character is the letter, the rest (vowel signs, points, a consonant
  // joined by a virama) are its signs.
  for (const g of graphemes(norm(text))) {
    const chars = Array.from(g), last = out[out.length - 1];
    if (isMark(chars[0]) && last) { last.t += g; last.marks.push(...chars); last.end = at + g.length; }
    else out.push({ t: g, base: chars[0].toLowerCase(), marks: chars.slice(1), at, end: at + g.length });
    at += g.length;
  }
  return out;
}
// A letter in a word matches a wanted letter when it is the same character and carries every sign the wanted one
// has (it may carry more: a Hebrew letter keeps its vowel points, a Russian vowel its stress mark).
const matches = (have, want) => have.base === want.base && want.marks.every((m) => have.marks.includes(m));
// "Ш ш" or "ch, tch" in a file: each spelling is looked for.
const variants = (letters) => String(letters == null ? "" : letters).split(/[\s,/]+/).filter(Boolean);

/**
 * findLetters(text, letters) -> { start, end, before, match, after } or null
 * Where the letters first come in the text (capitals and small letters alike). start and end are places in
 * norm(text); before + match + after is norm(text). Null when the letters are not there or there are none.
 */
export function findLetters(text, letters) {
  const s = norm(text), hay = clusters(s);
  let best = null;
  for (const v of variants(letters)) {
    const want = clusters(v);
    if (!want.length) continue;
    for (let i = 0; i + want.length <= hay.length; i++) {
      if (!want.every((c, j) => matches(hay[i + j], c))) continue;
      const start = hay[i].at, end = hay[i + want.length - 1].end;
      if (!best || start < best.start) best = { start, end };
      break;
    }
  }
  return best ? { start: best.start, end: best.end, before: s.slice(0, best.start), match: s.slice(best.start, best.end), after: s.slice(best.end) } : null;
}

/** firstLetter(text) -> { t, plain, marks, at, end } for the first letter of the text (plain: the bare letter, small), or null. */
export function firstLetter(text) {
  const c = clusters(text).find((x) => isLetter(x.base));
  return c ? { t: c.t, plain: c.base, marks: c.marks, at: c.at, end: c.end } : null;
}

const scripts = new WeakMap();
/** True when the language's words are not written in our (Latin) letters: Russian, Hebrew. */
export function isNonLatin(ctx) {
  const content = (ctx && ctx.content) || {};
  if (scripts.has(content)) return scripts.get(content);
  let other = 0, all = 0;
  for (const w of content.words || []) {
    const f = w && w.t ? firstLetter(w.t) : null;
    if (!f) continue;
    all++;
    if (!isLatin(f.plain)) other++;
  }
  const out = all > 0 && other * 2 > all;
  scripts.set(content, out);
  return out;
}

function wordKeys(ctx) { try { return ctx.keys("w") || []; } catch (e) { return []; } }
function met(ctx, key) { try { return ctx.store.item(ctx.code, key).b >= 1; } catch (e) { return false; } }

/**
 * letterList(ctx) -> [{ letter, words }]: the different first letters of the word list, in the order they first
 * come, each with the words that start with it. Empty for a language written in our letters.
 */
export function letterList(ctx) {
  if (!isNonLatin(ctx)) return [];
  const by = new Map();
  for (const key of wordKeys(ctx)) {
    const it = ctx.get(key), f = it && it.t ? firstLetter(it.t) : null;
    // A Chinese character (or a kanji) is a whole word, not a letter: no first-letter card for it.
    if (!f || isLatin(f.plain) || isHan(f.plain)) continue;
    if (!by.has(f.plain)) by.set(f.plain, []);
    by.get(f.plain).push(key);
  }
  return Array.from(by, ([letter, words]) => ({ letter, words }));
}

/** The usable entries of plus.sounds: those with an id and letters. */
export function soundEntries(ctx) {
  const list = ctx && ctx.plus && Array.isArray(ctx.plus.sounds) ? ctx.plus.sounds : [];
  return list.filter((s) => s && typeof s.id === "string" && s.id && typeof s.letters === "string" && s.letters.trim() !== "");
}

/**
 * cards(ctx) -> [{ id, key, letters, like, words, met }]
 * key is "s:<id>" for a card from the plus file and null for a first-letter card. words: up to three example
 * words that are in the language file, the ones the child has met first. Cards with a met example word come
 * first; otherwise the file's order is kept.
 */
export function cards(ctx) {
  const entries = soundEntries(ctx);
  const raw = entries.length
    ? entries.map((s) => ({ id: s.id, key: "s:" + s.id, letters: s.letters.trim(), like: typeof s.like === "string" ? s.like.trim() : "", all: Array.isArray(s.words) ? s.words : [] }))
    : letterList(ctx).map((l) => ({ id: "letter:" + l.letter, key: null, letters: l.letter, like: "", all: l.words }));
  const out = raw.map((c) => {
    const real = c.all.filter((k, i) => typeof k === "string" && k.startsWith("w:") && c.all.indexOf(k) === i && !!ctx.get(k) && !!ctx.get(k).t);
    const known = real.filter((k) => met(ctx, k));
    return { id: c.id, key: c.key, letters: c.letters, like: c.like, words: known.concat(real.filter((k) => !known.includes(k))).slice(0, MAX_EXAMPLES), met: known.length > 0 };
  });
  return out.filter((c) => c.met).concat(out.filter((c) => !c.met));
}

/** The sound ("s:<id>") whose letters are this one letter, or null. With several, the one that names the most signs. */
export function soundKeyFor(ctx, letter) {
  const have = typeof letter === "string" ? firstLetter(letter) : letter;
  if (!have) return null;
  const mine = { base: have.plain != null ? have.plain : have.base, marks: have.marks || [] };
  let best = null, most = -1;
  for (const s of soundEntries(ctx)) {
    for (const v of variants(s.letters)) {
      const want = clusters(v);
      if (want.length !== 1 || !matches(mine, want[0]) || want[0].marks.length <= most) continue;
      best = "s:" + s.id; most = want[0].marks.length;
    }
  }
  return best;
}

function shuffle(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)) % (i + 1); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}

/** True when "Find the letter" can be played: not our letters, three different first letters, and a word already met. */
export function canPlay(ctx) {
  const list = letterList(ctx);
  return list.length >= CHOICES && list.some((l) => l.words.some((k) => met(ctx, k)));
}

/**
 * letterPlan(ctx, { rounds = 6 }) -> [{ word, letter, key, choices }]
 * word: a word the child has met; letter: its first letter (bare, small); key: the sound to save under, or null;
 * choices: that letter and two other first letters, mixed. Different letters are asked before one comes twice,
 * and no word is asked twice. Empty when the game cannot be played.
 */
export function letterPlan(ctx, { rounds = ROUNDS } = {}) {
  if (!canPlay(ctx)) return [];
  const list = letterList(ctx), letters = list.map((l) => l.letter);
  const pool = shuffle(wordKeys(ctx).filter((k) => met(ctx, k)).map((k) => ({ word: k, f: firstLetter(ctx.get(k) ? ctx.get(k).t : "") })).filter((x) => x.f && letters.includes(x.f.plain)), ctx.rand);
  const used = new Set(), picked = [];
  for (const x of pool) if (!used.has(x.f.plain)) { used.add(x.f.plain); picked.push(x); }
  for (const x of pool) if (!picked.includes(x)) picked.push(x);
  return picked.slice(0, Math.max(0, Math.floor(rounds))).map((x) => {
    const others = shuffle(letters.filter((l) => l !== x.f.plain), ctx.rand).slice(0, CHOICES - 1);
    return { word: x.word, letter: x.f.plain, key: soundKeyFor(ctx, x.f), choices: shuffle([x.f.plain].concat(others), ctx.rand) };
  });
}

// ---------------- drawing ----------------
const STYLE_ID = "lpSoundsStyle";
const CSS = `
.sn-card{width:100%}
.sn-letters{margin:0;text-align:center}
.sn-letters .lp-t{font:700 3.5rem/1.15 var(--round)}
.sn-like{margin:0;font:600 1.125rem/1.35 var(--round);text-align:center}
.sn-examples{width:100%;display:flex;flex-direction:column;gap:10px}
.sn-examples li{display:flex;align-items:center;gap:12px;padding:10px 12px;border-radius:16px;background:var(--group);border:2px solid var(--rule)}
.sn-examples .lp-word{flex:1 1 auto;align-items:flex-start;text-align:start}
.sn-examples .lp-guidebig{text-align:start}
.sn-hl{background:color-mix(in srgb,var(--accent) 22%,transparent);color:inherit;font-weight:800;text-decoration:underline;text-decoration-thickness:3px;text-underline-offset:4px;border-radius:6px;padding:0 1px}
.sn-tile .lp-t{font:700 2.5rem/1.1 var(--round)}
.sn-find .lp-word.lp-big{font-size:2.5rem}
.sn-count{margin:0;color:var(--muted);font-size:.9375rem;text-align:center}
`;
function addStyle() {
  if (typeof document === "undefined" || document.getElementById(STYLE_ID)) return;
  const s = document.createElement("style");
  s.id = STYLE_ID; s.textContent = CSS;
  document.head.appendChild(s);
}

/** The text in the language (marked with its language and direction) with the found letters inside a <mark>. */
export function markedText(ctx, text, found) {
  const el = ctx.text("");
  if (!found) { el.textContent = norm(text); return el; }
  if (found.before) el.appendChild(document.createTextNode(found.before));
  el.appendChild(h("mark", { class: "sn-hl", text: found.match }));
  if (found.after) el.appendChild(document.createTextNode(found.after));
  return el;
}
// A word with its letters marked, its spelling in our letters when it has one, and its sound guide (large when
// there is no voice to say it).
function markedWord(ctx, key, found, { size = "", big = false } = {}) {
  const it = ctx.get(key);
  const box = h("span", { class: "lp-word" + (size ? " lp-" + size : "") });
  box.appendChild(markedText(ctx, it.t, found));
  if (it.tr) box.appendChild(h("span", { class: "la-tr", text: it.tr }));
  if (it.say) box.appendChild(h("span", { class: big ? "lp-guidebig" : "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), it.say));
  return box;
}

/**
 * letterRound(ctx, { word, letter, key, choices }) -> round or null
 * The round for the shared runner: the word is said and shown with its first letter marked; three letter tiles.
 * Skill "r". With no sound to save under (key null) the runner saves nothing.
 */
export function letterRound(ctx, step) {
  const it = step && step.word ? ctx.get(step.word) : null, f = it && it.t ? firstLetter(it.t) : null;
  if (!f || !Array.isArray(step.choices) || !step.choices.includes(f.plain) || step.choices.length < 2) return null;
  const s = norm(it.t), found = { start: f.at, end: f.end, before: s.slice(0, f.at), match: s.slice(f.at, f.end), after: s.slice(f.end) };
  const round = {
    key: step.key || null, skill: "r", kind: "letter", word: step.word, letter: f.plain, choices: step.choices.slice(), peek: it.en || "",
    mount(el, api) {
      addStyle();
      let missed = false, done = false;
      const buttons = new Map();
      const pick = (l) => {
        if (done) return;
        const btn = buttons.get(l);
        if (l === f.plain) {
          done = true;
          btn.classList.remove("lp-glow"); btn.classList.add("is-right");
          for (const [ll, bb] of buttons) if (ll !== l) { bb.disabled = true; bb.classList.add("lp-faded"); }
          api.answer(missed ? "wrong" : "right");
          return;
        }
        if (missed) return;
        missed = true;
        btn.classList.add("lp-wobble");
        for (const [ll, bb] of buttons) {
          if (ll === f.plain) bb.classList.add("lp-glow");
          else { bb.disabled = true; if (bb !== btn) bb.classList.add("lp-faded"); }
        }
        setTimeout(() => btn.classList.add("lp-faded"), 500);
        ctx.say(step.word);
        api.note("Almost! Look at the marked letter, then tap the same one.");
        const right = buttons.get(f.plain);
        if (right) right.focus();
      };
      const list = h("ul", { class: "lp-choices lp-n" + round.choices.length + " lp-text", "aria-label": "Letters" });
      for (const l of round.choices) {
        const btn = h("button", { type: "button", class: "lp-choice sn-tile", "data-sn-pick": l, "aria-label": l, lang: ctx.code, onclick: () => pick(l) }, ctx.text(l));
        buttons.set(l, btn);
        list.appendChild(h("li", null, btn));
      }
      list.addEventListener("keydown", (e) => {
        const move = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
        if (!move) return;
        const live = Array.from(list.querySelectorAll(".lp-choice")).filter((x) => !x.disabled);
        const at = live.indexOf(document.activeElement);
        if (at < 0 || !live.length) return;
        e.preventDefault();
        live[(at + move + live.length) % live.length].focus();
      });
      el.appendChild(h("div", { class: "lp-choiceround sn-find", "data-lp-key": round.key || "", "data-sn-word": step.word, "data-sn-letter": f.plain },
        h("p", { class: "lp-ask", text: "Which letter does the word start with?" }),
        h("div", { class: "lp-prompt" }, speaker(ctx, step.word, { label: ctx.hasVoice ? "Hear the word" : "Sound guide" }), markedWord(ctx, step.word, found, { size: "big" })),
        list));
      api.setReplay((o) => ctx.say(step.word, o));
      ctx.say(step.word);
    },
  };
  if (!round.key) round.record = false;
  return round;
}

/** makeRounds(ctx, { rounds }) -> the rounds of one "Find the letter" sitting. */
export function makeRounds(ctx, opts = {}) {
  return letterPlan(ctx, opts).map((p) => letterRound(ctx, p)).filter(Boolean);
}

function available(ctx) {
  try { return !!ctx && cards(ctx).length > 0; } catch (e) { return false; }
}
function peekAlways(ctx) { try { return (ctx.settings ? ctx.settings() : ctx.store.settings()).peek === "always"; } catch (e) { return false; } }

function mount(el, ctx) {
  addStyle();
  let gone = false, stop = null, at = 0;
  const list = cards(ctx), viewed = new Set();
  const root = h("div", { class: "lp-sounds-game", "data-sn-game": "1" });
  el.appendChild(root);
  const endRun = () => { if (typeof stop === "function") { try { stop(); } catch (e) { /* leaving must not fail */ } } stop = null; };

  function play() {
    if (gone) return;
    endRun();
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    root.textContent = "";
    const rounds = makeRounds(ctx);
    if (!rounds.length) { show(at); return; }
    root.setAttribute("data-sn-view", "game");
    stop = runRounds(root, ctx, rounds, { title: GAME_TITLE, onAgain: play, onDone: () => show(at), onClose: () => show(at) });
  }

  function show(i, focus = "title") {
    if (gone) return;
    endRun();
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    root.textContent = ""; root.setAttribute("data-sn-view", "cards");
    at = Math.max(0, Math.min(list.length - 1, i));
    const card = list[at], voice = ctx.hasVoice;
    if (!card) return;
    // Looking at a card is "seen" for its sound, once in a visit.
    if (card.key && !viewed.has(card.id)) {
      viewed.add(card.id);
      try { ctx.store.record(ctx.code, card.key, { result: "seen" }); } catch (e) { /* saving must not stop the cards */ }
    }
    const noPeek = ctx.code === "en", always = peekAlways(ctx);
    const english = [];
    const examples = h("ul", { class: "sn-examples", "aria-label": "Words with this sound" });
    for (const k of card.words) {
      const it = ctx.get(k);
      const en = !noPeek && it.en ? h("span", { class: "la-en", hidden: !always, text: it.en }) : null;
      if (en) english.push(en);
      const word = markedWord(ctx, k, findLetters(it.t, card.letters), { size: "mid", big: !voice });
      if (en) word.appendChild(en);
      examples.appendChild(h("li", { "data-sn-word": k }, ctx.picture(k, 56), word,
        voice ? h("div", { class: "lp-row" }, speaker(ctx, k), speaker(ctx, k, { slow: true })) : null));
    }
    const peek = english.length && !always
      ? h("button", { type: "button", class: "lp-tool lp-peek", "data-sn": "peek", "aria-label": "Peek at the English", "aria-expanded": "false",
          onclick: () => { for (const e of english) e.hidden = false; peek.setAttribute("aria-expanded", "true"); } }, h("span", { "aria-hidden": "true", text: "👀" }))
      : null;
    const dots = h("ol", { class: "lp-dots", dir: "ltr", "aria-label": `Sound ${at + 1} of ${list.length}` });
    list.forEach((c, n) => dots.appendChild(h("li", { class: n < at ? "is-done" : n === at ? "is-now" : "" })));
    const prev = at > 0 ? h("button", { type: "button", class: "lp-next lp-quiet", "data-sn": "prev", onclick: () => show(at - 1, "prev") }, "Go back") : null;
    const next = at < list.length - 1 ? h("button", { type: "button", class: "lp-next", "data-sn": "next", onclick: () => show(at + 1, "next") }, "Next sound") : null;
    const game = canPlay(ctx) ? h("button", { type: "button", class: "lp-next" + (next ? " lp-quiet" : ""), "data-sn": "game", onclick: play }, "Play “Find the letter”") : null;
    const wait = !game && isNonLatin(ctx) ? h("p", { class: "lp-note", "data-sn": "wait", text: "Meet a few words first. Then you can play “Find the letter”." }) : null;
    const title = h("h2", { class: "lp-title", tabindex: "-1", text: TITLE });
    root.appendChild(h("div", { class: "lp-card sn-card", "data-sn-card": card.id, "data-sn-index": at, "data-lp-key": card.key || "" },
      title, list.length > 1 ? dots : null,
      h("p", { class: "sn-letters" }, ctx.text(card.letters)),
      card.like ? h("p", { class: "sn-like", "data-sn": "like", text: "Sounds like " + card.like }) : null,
      voice ? null : h("p", { class: "lp-note sn-grownup", "data-sn": "grownup", text: GROWNUP_LINE }),
      card.words.length ? examples : null,
      peek,
      prev || next ? h("div", { class: "lp-row lp-two" }, prev, next) : null,
      game, wait,
      h("button", { type: "button", class: "lp-next lp-quiet", "data-sn": "done", onclick: () => ctx.close() }, "Done")));
    const to = focus === "next" ? (next || title) : focus === "prev" ? (prev || title) : title;
    try { to.focus(); } catch (e) { /* not on the page */ }
    if (voice && card.words.length) ctx.say(card.words[0]);
  }

  show(0);
  return () => {
    if (gone) return;
    gone = true; endRun();
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "sounds",
  title: TITLE,
  icon: ICON,
  order: 12,
  available,
  mount,
  // One "Find the letter" round for a sound ("s:<id>"): a word the child has met that starts with its letter.
  // Null for any other key, for a language written in our letters, and when no such word has been met.
  makeRound(ctx, key) {
    if (!String(key).startsWith("s:") || !canPlay(ctx)) return null;
    const letters = letterList(ctx).map((l) => l.letter);
    for (const k of wordKeys(ctx)) {
      const it = ctx.get(k), f = it && it.t ? firstLetter(it.t) : null;
      if (!f || !met(ctx, k) || soundKeyFor(ctx, f) !== key) continue;
      const others = shuffle(letters.filter((l) => l !== f.plain), ctx.rand).slice(0, CHOICES - 1);
      return letterRound(ctx, { word: k, letter: f.plain, key, choices: shuffle([f.plain].concat(others), ctx.rand) });
    }
    return null;
  },
};
