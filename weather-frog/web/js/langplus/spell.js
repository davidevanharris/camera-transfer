// Language Animals "plus", game 16: Spelling. The child builds a word they have met, one letter tile at a time.
// It grows with the word's box in the store:
//   box 0-1  "copy"      Look and copy: picture, the word shown, hear it; tap the tiles in order.
//   box 2-3  "missing"   Missing letter: the word with one gap (box 2) or two (box 3), three letter choices each.
//   box 4    "scramble"  Scrambled: the word's letters mixed up with up to two extra letters.
//   box 5    "memory"    From memory: picture and sound only; "Peek at the word" turns the answer into "helped".
// A right tile locks in place. A wrong one wobbles and goes back: the first miss makes the round "helped", a
// second miss on the same letter makes the right tile pulse. There is no mark, no cross and no count of misses.
// Scored through the store with skill "b" (building) on the word's key.
//
// Letters are what a reader sees as one letter, not code units: a Hebrew letter keeps its vowel points, an
// accented letter is one tile, the stress marks printed over Russian vowels are left out. Spaces, hyphens and
// apostrophes stay where they are and are not tiles. A leading "the" / "la" / "un" is already filled in.
import { runRounds, h } from "./runner.js";
import { graphemes, plainLetter } from "./script.js";

export const MIN_LETTERS = 2, MAX_LETTERS = 12;
export const MODES = ["copy", "missing", "scramble", "memory"];
const SESSION_SIZE = 6, MAX_UNMET = 3;

// Leading words that are filled in for the child, so they spell the noun. Russian has none; the Hebrew and Arabic
// articles are part of the word and are spelled with it.
export const ARTICLES = {
  en: ["the", "a", "an", "some"],
  es: ["el", "la", "los", "las", "un", "una", "unos", "unas"],
  pt: ["o", "a", "os", "as", "um", "uma", "uns", "umas"],
  fr: ["le", "la", "les", "un", "une", "des"],
  it: ["il", "lo", "la", "i", "gli", "le", "un", "uno", "una", "dei", "degli", "delle"],
  bzj: ["di", "wahn", "wan"],
  de: ["der", "die", "das", "den", "dem", "ein", "eine", "einen"],
  pcm: ["di", "one"],
};
const ELIDED = { fr: /^(l|d)['’ʼ]/, it: /^(l|un|dell)['’ʼ]/ };

const isMark = (ch) => /\p{M}/u.test(ch);
const isLetter = (ch) => /[\p{L}\p{N}]/u.test(ch);
const isCyrillic = (ch) => /\p{Script=Cyrillic}/u.test(ch);
const baseCode = (code) => String(code || "").toLowerCase().split(/[-_]/)[0];

/** The text ready to be cut into letters: composed (á is one character), single spaces, Russian stress marks gone. */
export function tidy(text) {
  const s = String(text == null ? "" : text).normalize("NFC").replace(/\s+/g, " ").trim();
  let out = "", afterCyrillic = false;
  for (const ch of s) {
    if ((ch === "\u0301" || ch === "\u0300") && afterCyrillic) continue;
    if (!isMark(ch)) afterCyrillic = isCyrillic(ch);
    out += ch;
  }
  return out;
}
/** How a tile is compared: lower case; a Hebrew letter by the letter alone, without its vowel points. */
export function plainOf(tileText) {
  // Hebrew and Arabic letters are compared without their vowel marks; Devanagari, Bengali and Telugu keep their
  // vowel signs (कि and का are different letters for a reader).
  return plainLetter(tileText);
}
/**
 * splitLetters(text) -> [{ kind: "letter", t, plain } | { kind: "fixed", t }]
 * One entry for each letter as a reader sees it (a letter and the marks that follow it are one entry) and one
 * for each space, hyphen, apostrophe or other sign. In logical order, also for Hebrew.
 */
export function splitLetters(text) {
  const out = [];
  // Grapheme clusters (script.js): a letter with its vowel signs, a joined consonant (क्ष), one Chinese character or kana.
  for (const g of graphemes(tidy(text))) {
    const last = out[out.length - 1], first = Array.from(g)[0];
    if (isMark(first)) { if (last && last.kind === "letter") last.t += g; continue; }
    out.push(isLetter(first) ? { kind: "letter", t: g } : { kind: "fixed", t: g });
  }
  for (const p of out) if (p.kind === "letter") p.plain = plainOf(p.t);
  return out;
}
/** How many characters at the start of the tidied text are a leading article (with its space or apostrophe); 0 for none. */
export function articleLength(text, code) {
  const s = tidy(text), lower = s.toLowerCase(), c = baseCode(code);
  let n = 0;
  const el = ELIDED[c] ? ELIDED[c].exec(lower) : null;
  if (el) n = el[0].length;
  else {
    for (const a of (ARTICLES[c] || []).slice().sort((x, y) => y.length - x.length)) {
      if (lower.startsWith(a + " ")) { n = a.length + 1; break; }
    }
  }
  // An article with nothing after it is the word itself.
  return n > 0 && splitLetters(s.slice(n)).some((p) => p.kind === "letter") ? n : 0;
}
/**
 * spellWord(text, code) -> { parts, count }
 * parts: the letters and signs of the whole text; those of a leading article carry given: true (they are shown
 * already filled in). count: the letters the child spells.
 */
export function spellWord(text, code) {
  const s = tidy(text), n = articleLength(s, code);
  // Cut the whole text once (cutting the article on its own would trim away the space after it), then mark the
  // parts that fall inside the article as given.
  let used = 0;
  const parts = splitLetters(s).map((p) => { const given = used < n; used += p.t.length; return { ...p, given }; });
  return { parts, count: parts.filter((p) => p.kind === "letter" && !p.given).length };
}
export const eligibleCount = (n) => n >= MIN_LETTERS && n <= MAX_LETTERS;
/** The way of playing for a box: 0-1 copy, 2-3 missing letter, 4 scrambled, 5 from memory. */
export function modeForBox(box) {
  const b = Math.max(0, Math.min(5, Math.floor(Number(box) || 0)));
  return b <= 1 ? "copy" : b <= 3 ? "missing" : b === 4 ? "scramble" : "memory";
}
/** Gaps in the missing-letter game: one at box 2 and below, two from box 3. */
export const gapsForBox = (box) => (Math.floor(Number(box) || 0) >= 3 ? 2 : 1);

// ---------------- the language's words and letters, worked out once for each content file ----------------
const lexicons = new WeakMap();
function lexicon(ctx) {
  const content = ctx.content || {};
  if (lexicons.has(content)) return lexicons.get(content);
  const words = [], alphabet = new Map();
  (content.words || []).forEach((w, i) => {
    if (!w || !w.id || !w.t) return;
    const sw = spellWord(w.t, ctx.code);
    const letters = sw.parts.filter((p) => p.kind === "letter" && !p.given);
    for (const p of letters) if (!alphabet.has(p.plain)) alphabet.set(p.plain, p.t.toLowerCase());
    words.push({ key: "w:" + w.id, i, count: sw.count, plains: letters.map((p) => p.plain), joined: letters.map((p) => p.plain).join("\u0001") });
  });
  const lex = { words, alphabet, byKey: new Map(words.map((w) => [w.key, w])) };
  lexicons.set(content, lex);
  return lex;
}
function shuffle(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)) % (i + 1); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
function countOf(list) { const m = new Map(); for (const x of list) m.set(x, (m.get(x) || 0) + 1); return m; }
function fits(wordCounts, tileCounts) { for (const [k, n] of wordCounts) if ((tileCounts.get(k) || 0) < n) return false; return true; }

/**
 * pickExtras(ctx, key, n, rand) -> [{ t, plain }]: up to n letters of the language that are not in the word.
 * A letter is left out when, with it on the tray, the tiles could build another word of the language that the
 * word's own letters could not: the extra letters never make a second word possible.
 */
export function pickExtras(ctx, key, n, rand) {
  const lex = lexicon(ctx), me = lex.byKey.get(key);
  if (!me || n <= 0) return [];
  const others = lex.words.filter((w) => w.joined !== me.joined && w.count > 0).map((w) => countOf(w.plains));
  const tiles = countOf(me.plains), out = [];
  for (const plain of shuffle(Array.from(lex.alphabet.keys()), rand)) {
    if (out.length >= n) break;
    if (tiles.has(plain)) continue;
    const withIt = new Map(tiles); withIt.set(plain, 1);
    if (others.some((w) => fits(w, withIt) && !fits(w, tiles))) continue;
    tiles.set(plain, 1);
    out.push({ t: lex.alphabet.get(plain), plain });
  }
  return out;
}
/**
 * Two wrong letters for a gap. Neither is the right letter, and neither would turn the word into another word of
 * the language when put in the gap.
 */
export function gapChoices(ctx, key, letterIndex, rand, n = 2) {
  const lex = lexicon(ctx), me = lex.byKey.get(key);
  if (!me) return [];
  const taken = new Set(lex.words.map((w) => w.joined)), out = [];
  for (const plain of shuffle(Array.from(lex.alphabet.keys()), rand)) {
    if (out.length >= n) break;
    if (plain === me.plains[letterIndex]) continue;
    const tried = me.plains.slice(); tried[letterIndex] = plain;
    if (taken.has(tried.join("\u0001"))) continue;
    out.push({ t: lex.alphabet.get(plain), plain });
  }
  return out;
}
/**
 * patternFor(ctx, key) -> the positions (among the letters the child spells, 0-based) of the spelling pattern the
 * plus file lists this word under ("sh" in "shoes"), or []. The first sound that lists the word is used; the
 * match is the first place its letters appear, whatever the case.
 */
export function patternFor(ctx, key) {
  const lex = lexicon(ctx), me = lex.byKey.get(key);
  const sounds = ctx.plus && Array.isArray(ctx.plus.sounds) ? ctx.plus.sounds : [];
  if (!me) return [];
  for (const s of sounds) {
    if (!s || !Array.isArray(s.words) || !s.words.includes(key) || !s.letters) continue;
    const want = splitLetters(s.letters).filter((p) => p.kind === "letter").map((p) => p.plain);
    if (!want.length) continue;
    for (let i = 0; i + want.length <= me.plains.length; i++) {
      if (want.every((x, j) => me.plains[i + j] === x)) return want.map((x, j) => i + j);
    }
  }
  return [];
}

function boxOf(ctx, key) {
  try { const it = ctx.store.item(ctx.code, key); return Math.max(0, Math.min(5, Math.floor(Number(it && it.b) || 0))); } catch (e) { return 0; }
}
/** True when the word can be offered: a word card with 2 to 12 letters after its article. */
export function eligible(ctx, key) {
  const w = lexicon(ctx).byKey.get(key);
  return !!w && eligibleCount(w.count) && !!ctx.get(key);
}

/**
 * makeModel(ctx, key, { mode, box, gaps, rand }) -> the round without its screen, or null for a word that cannot
 * be spelled here.
 *   mode, parts, slots (indexes into parts the child fills, in order), tiles [{ id, t, plain, used, slot }],
 *   pattern (Set of indexes into parts), showsWord, next, done, helped,
 *   tray() the tiles that can be tapped now, tap(id) -> { ok, done, part, pulse, ignored }, peek(), result().
 */
export function makeModel(ctx, key, opts = {}) {
  const it = ctx.get(key);
  if (!it || !eligible(ctx, key)) return null;
  const rand = typeof opts.rand === "function" ? opts.rand : typeof ctx.rand === "function" ? ctx.rand : Math.random;
  const box = opts.box != null ? Math.max(0, Math.min(5, Math.floor(Number(opts.box) || 0))) : boxOf(ctx, key);
  let mode = MODES.includes(opts.mode) ? opts.mode : modeForBox(box);
  // From memory needs something to remember the word by: its sound or its picture.
  if (mode === "memory" && !ctx.hasVoice && !it.icon) mode = "scramble";
  const { parts } = spellWord(it.t, ctx.code);
  const letterParts = []; // indexes into parts of the letters the child could spell
  parts.forEach((p, i) => { if (p.kind === "letter" && !p.given) letterParts.push(i); });
  const pat = patternFor(ctx, key);
  const pattern = new Set(pat.map((j) => letterParts[j]));

  let slots, tiles = [], id = 0;
  if (mode === "missing") {
    const want = Math.max(1, Math.min(opts.gaps != null ? Math.floor(Number(opts.gaps) || 1) : gapsForBox(box), letterParts.length - 1));
    // The spelling pattern is the part worth looking at, so the gaps fall there first.
    const order = shuffle(pat, rand).concat(shuffle(letterParts.map((_, j) => j).filter((j) => !pat.includes(j)), rand));
    const gaps = order.slice(0, want).sort((a, b) => a - b);
    slots = gaps.map((j) => letterParts[j]);
    gaps.forEach((j, n) => {
      const right = parts[letterParts[j]];
      const three = [{ t: right.t.toLowerCase(), plain: right.plain }].concat(gapChoices(ctx, key, j, rand, 2));
      for (const c of shuffle(three, rand)) tiles.push({ id: id++, t: c.t, plain: c.plain, used: false, slot: n });
    });
  } else {
    slots = letterParts.slice();
    const own = slots.map((i) => ({ t: parts[i].t.toLowerCase(), plain: parts[i].plain }));
    const extra = mode === "copy" ? [] : pickExtras(ctx, key, mode === "memory" ? 4 : own.length >= 4 ? 2 : 1, rand);
    let mixed = shuffle(own.concat(extra), rand);
    // A tray that already reads as the word is no puzzle: mix again a few times when that happens.
    for (let n = 0; n < 6 && own.length > 1 && own.every((o, i) => mixed[i] && mixed[i].plain === o.plain); n++) mixed = shuffle(own.concat(extra), rand);
    tiles = mixed.map((c) => ({ id: id++, t: c.t, plain: c.plain, used: false, slot: null }));
  }

  let next = 0, misses = 0, helped = false;
  const model = {
    key, mode, box, parts, slots, tiles, pattern,
    showsWord: mode === "copy",
    get next() { return next; },
    get done() { return next >= slots.length; },
    get helped() { return helped; },
    tray() { return tiles.filter((t) => !t.used && (mode !== "missing" || t.slot === next)); },
    tap(tileId) {
      if (model.done) return { ok: false, done: true, ignored: true, part: null, pulse: null };
      const tile = model.tray().find((t) => t.id === tileId);
      if (!tile) return { ok: false, done: false, ignored: true, part: null, pulse: null };
      const part = slots[next];
      if (tile.plain === parts[part].plain) {
        tile.used = true; next++; misses = 0;
        return { ok: true, done: model.done, ignored: false, part, pulse: null };
      }
      helped = true; misses++;
      const right = misses >= 2 ? model.tray().find((t) => t.plain === parts[part].plain) : null;
      return { ok: false, done: false, ignored: false, part, pulse: right ? right.id : null };
    },
    peek() { if (!model.done) helped = true; },
    result() { return helped ? "helped" : "right"; },
  };
  return model;
}

// ---------------- which words ----------------
/** Every word of the language that can be spelled, in the file's order: [{ key, count }]. */
export function candidates(ctx) {
  return lexicon(ctx).words.filter((w) => eligibleCount(w.count) && !!ctx.get(w.key)).map((w) => ({ key: w.key, count: w.count, i: w.i }));
}
/**
 * sessionKeys(ctx, { size, now }) -> word keys for one sitting. Words the child has met (level 1 and up): those
 * ready for review first, then the lowest boxes; shortest first within each. When fewer than `size` have been
 * met, up to three words not met yet are added, shortest first (they are played as "Look and copy").
 */
export function sessionKeys(ctx, { size = SESSION_SIZE, now } = {}) {
  const all = candidates(ctx);
  const byLength = (a, b) => a.count - b.count || a.i - b.i;
  const met = all.filter((c) => boxOf(ctx, c.key) >= 1), unmet = all.filter((c) => boxOf(ctx, c.key) < 1);
  let due = new Set();
  try { due = new Set(ctx.store.due(ctx.code, met.map((c) => c.key), { now }) || []); } catch (e) { due = new Set(); }
  const ready = met.filter((c) => due.has(c.key)).sort(byLength);
  const later = met.filter((c) => !due.has(c.key)).sort((a, b) => boxOf(ctx, a.key) - boxOf(ctx, b.key) || byLength(a, b));
  const out = ready.concat(later).slice(0, size);
  if (out.length < size) out.push(...unmet.sort(byLength).slice(0, Math.min(MAX_UNMET, size - out.length)));
  return out.map((c) => c.key);
}

// ---------------- the screen ----------------
const ASK = { copy: "Look and copy the word", missing: "Which letter is missing?", scramble: "Build the word", memory: "Spell it from memory" };
const STYLE_ID = "lpSpellStyle";
const CSS = `
.lp-spell{display:flex;flex-direction:column;align-items:center;gap:14px}
.lp-spell-line,.lp-spell-tray,.lp-spell-model{display:flex;flex-wrap:wrap;justify-content:center;gap:6px;margin:0;padding:0}
.lp-spell-cell{box-sizing:border-box;min-width:40px;min-height:48px;padding:0 6px;display:inline-flex;align-items:center;justify-content:center;font-size:1.6rem;font-weight:700;line-height:1.5;border-bottom:3px solid currentColor;border-radius:8px 8px 0 0}
.lp-spell-model[hidden]{display:none}
.lp-spell-model .lp-spell-cell{min-width:0;padding:0 2px;border-bottom-color:transparent}
.lp-spell-cell.is-open{background:rgba(127,127,127,.2)}
.lp-spell-cell.is-now{outline:3px dashed currentColor;outline-offset:2px}
.lp-spell-cell.is-given,.lp-spell-cell.is-fixed{border-bottom-color:transparent}
.lp-spell-cell.is-fixed{min-width:16px;padding:0}
.lp-spell-cell.is-pattern{text-decoration:underline;text-decoration-thickness:3px;text-underline-offset:6px}
.lp-spell-cell.is-open.is-pattern{border-bottom-style:double;border-bottom-width:6px}
.lp-spell-tile{box-sizing:border-box;min-width:52px;min-height:52px;padding:0 10px;font:inherit;font-size:1.6rem;font-weight:700;line-height:1.5;border-radius:14px;border:2px solid #12352e;background:#fff;color:#12352e;cursor:pointer}
.lp-spell-tile.is-used{visibility:hidden}
.lp-spell-tile:focus-visible{outline:3px solid #1f5f9e;outline-offset:3px}
.lp-spell-peek{min-height:48px;padding:0 16px;font:inherit;border-radius:24px;border:2px solid currentColor;background:transparent;color:inherit;cursor:pointer}
@keyframes lp-spell-wobble{0%,100%{transform:translateX(0) rotate(0)}25%{transform:translateX(-6px) rotate(-6deg)}75%{transform:translateX(6px) rotate(6deg)}}
@keyframes lp-spell-fade{50%{opacity:.35}}
@keyframes lp-spell-pulse{50%{transform:scale(1.14);box-shadow:0 0 0 6px rgba(31,95,158,.35)}}
.lp-spell-wobble{animation:lp-spell-wobble .35s ease-in-out 1}
.lp-spell-fade{animation:lp-spell-fade .5s ease 1}
.lp-spell-pulse{animation:lp-spell-pulse .9s ease-in-out infinite;border-width:4px}
html.calm .lp-spell-pulse{animation:none;outline:4px solid #1f5f9e;outline-offset:2px}
@media (prefers-reduced-motion: reduce){.lp-spell-wobble{animation-name:lp-spell-fade}.lp-spell-pulse{animation:none;outline:4px solid #1f5f9e;outline-offset:2px}}
`;
function addStyle() {
  if (typeof document === "undefined" || document.getElementById(STYLE_ID)) return;
  const s = document.createElement("style");
  s.id = STYLE_ID; s.textContent = CSS;
  document.head.appendChild(s);
}
// A soft click made here in code, for a language with no voice to name the letter. No sound file.
let audio = null;
function softClick() {
  try {
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    audio = audio || new AC();
    const t = audio.currentTime, o = audio.createOscillator(), g = audio.createGain();
    o.type = "sine";
    o.frequency.setValueAtTime(640, t); o.frequency.exponentialRampToValueAtTime(320, t + 0.05);
    g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.07, t + 0.006); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.07);
    o.connect(g); g.connect(audio.destination);
    o.start(t); o.stop(t + 0.08);
  } catch (e) { /* silence is fine */ }
}
/** Names the letter with the language's own voice (in English: "ess", "aitch"); a soft click where there is no voice. */
function letterSound(ctx, text) {
  let said = false;
  try { if (ctx.hasVoice) { ctx.say(String(text).toLowerCase()); said = true; } } catch (e) { said = false; }
  if (!said) softClick();
}

/**
 * spellRound(ctx, key, { mode, box, gaps }) -> a round for the runner, or null for a word that cannot be spelled.
 * Skill "b". The round sends "right" (no miss, no peek) or "helped"; never "wrong".
 */
export function spellRound(ctx, key, opts = {}) {
  const probe = makeModel(ctx, key, opts);
  if (!probe) return null;
  const fixed = { ...opts, mode: probe.mode, box: probe.box };
  return {
    key, skill: "b", kind: "spell", mode: probe.mode,
    mount(el, api) {
      addStyle();
      const m = makeModel(ctx, key, fixed), it = ctx.get(key);
      const rtl = ctx.dir === "rtl";
      let gone = false, sent = false, timer = 0, wordShown = m.showsWord;
      const status = h("p", { class: "sr", role: "status", "aria-live": "polite" });
      const line = h("div", { class: "lp-spell-line", dir: ctx.dir, lang: ctx.code, role: "group", "aria-label": "Your word" });
      const tray = h("div", { class: "lp-spell-tray", dir: ctx.dir, role: "group", "aria-label": "Letters to choose from" });
      const model = h("p", { class: "lp-spell-model", dir: ctx.dir, lang: ctx.code, hidden: !wordShown, "data-lp-spell-word": "1" });
      m.parts.forEach((p, i) => model.appendChild(h("span", { class: "lp-spell-cell" + (p.kind === "fixed" ? " is-fixed" : "") + (m.pattern.has(i) ? " is-pattern" : ""), text: p.t })));
      model.setAttribute("aria-label", it.t);
      const peek = m.mode === "memory" ? h("button", { type: "button", class: "lp-spell-peek", "data-lp-spell-peek": "1", "aria-expanded": "false", onclick: () => {
        m.peek(); api.hint(); wordShown = true; model.hidden = false; peek.setAttribute("aria-expanded", "true");
      } }, "Peek at the word") : null;
      const guide = !ctx.hasVoice && it.say ? h("p", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), it.say) : null;
      const root = h("div", { class: "lp-spell", "data-lp-key": key, "data-lp-spell": m.mode },
        h("p", { class: "lp-ask", text: ASK[m.mode] }),
        ctx.picture(key, 120), model, guide, line, tray, peek, status);
      el.appendChild(root);

      function drawLine() {
        line.textContent = "";
        const now = m.done ? -1 : m.slots[m.next];
        m.parts.forEach((p, i) => {
          const at = m.slots.indexOf(i);
          let cls = "lp-spell-cell", text = p.t;
          if (p.kind === "fixed") cls += " is-fixed";
          else if (at < 0) cls += " is-given";
          else if (at < m.next) cls += " is-locked";
          else { cls += " is-open" + (i === now ? " is-now" : ""); text = ""; }
          // The pattern is pointed out where the word itself is on show: look and copy, and missing letter.
          if (m.pattern.has(i) && (m.mode === "copy" || m.mode === "missing")) cls += " is-pattern";
          line.appendChild(h("span", { class: cls, "data-lp-part": i, text }));
        });
        const sofar = m.parts.map((p, i) => { const at = m.slots.indexOf(i); return at >= 0 && at >= m.next ? "_" : p.t; }).join("");
        line.setAttribute("aria-label", "Your word so far: " + sofar);
      }
      function drawTray() {
        tray.textContent = "";
        const shown = m.mode === "missing" ? m.tray() : m.tiles;
        for (const t of shown) {
          const b = h("button", { type: "button", class: "lp-spell-tile" + (t.used ? " is-used" : ""), "data-lp-tile": t.id, lang: ctx.code, text: t.t });
          if (t.used) { b.disabled = true; b.setAttribute("aria-hidden", "true"); }
          b.addEventListener("click", () => tap(t.id));
          tray.appendChild(b);
        }
      }
      const open = () => Array.from(tray.querySelectorAll(".lp-spell-tile:not(.is-used)"));
      function finish() {
        const res = m.result();
        const send = () => { if (sent || gone) return; sent = true; clearTimeout(timer); api.answer(res); };
        model.hidden = false; // the whole word, to read once more
        status.textContent = it.t;
        if (ctx.hasVoice) {
          timer = setTimeout(send, 2500); // a voice that never says it has finished must not hold the child up
          Promise.resolve().then(() => ctx.say(key)).then(send, send);
        } else send();
      }
      function tap(tileId) {
        if (gone || m.done) return;
        const hadFocus = root.contains(document.activeElement); // the tray is drawn again below, which drops the focus
        const tile = m.tiles.find((t) => t.id === tileId);
        const r = m.tap(tileId);
        if (r.ignored || !tile) return;
        if (r.ok) {
          if (!r.done) letterSound(ctx, tile.t);
          drawLine(); drawTray();
          if (r.done) return finish();
          status.textContent = "";
          const first = open()[0];
          if (first && hadFocus) { try { first.focus(); } catch (e) { /* ignore */ } }
          return;
        }
        letterSound(ctx, tile.t);
        api.hint(); // help was needed: a finished word is saved as "helped"
        const b = tray.querySelector(`[data-lp-tile="${tileId}"]`);
        if (b) {
          const cls = ctx.reduceMotion ? "lp-spell-fade" : "lp-spell-wobble";
          b.classList.remove("lp-spell-wobble", "lp-spell-fade");
          void b.offsetWidth; // start the little wobble again
          b.classList.add(cls);
        }
        if (r.pulse != null) {
          const right = tray.querySelector(`[data-lp-tile="${r.pulse}"]`);
          if (right) right.classList.add("lp-spell-pulse");
          status.textContent = "Look for the letter that is glowing.";
        } else status.textContent = "Try another letter.";
      }
      function onKey(e) {
        if (gone || m.done || e.ctrlKey || e.metaKey || e.altKey) return;
        const tiles = open();
        if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
          if (!tiles.length) return;
          const at = tiles.indexOf(document.activeElement);
          const step = (e.key === "ArrowRight") !== rtl ? 1 : -1;
          const to = tiles[(Math.max(0, at) + (at < 0 ? 0 : step) + tiles.length) % tiles.length];
          try { to.focus(); } catch (err) { /* ignore */ }
          e.preventDefault();
          return;
        }
        // A letter typed on a keyboard picks the tile with that letter.
        if (Array.from(e.key).length !== 1 || !isLetter(e.key)) return;
        const want = plainOf(e.key), hit = m.tray().find((t) => t.plain === want);
        if (hit) { e.preventDefault(); tap(hit.id); }
      }
      root.addEventListener("keydown", onKey);
      drawLine(); drawTray();
      api.setReplay((o) => ctx.say(key, o));
      try { ctx.say(key); } catch (e) { /* no speech */ }
      return () => { gone = true; clearTimeout(timer); root.removeEventListener("keydown", onKey); };
    },
  };
}

function sessionRounds(ctx) {
  return sessionKeys(ctx).map((k) => spellRound(ctx, k)).filter(Boolean);
}

export default {
  id: "spell",
  title: "Spelling",
  icon: "w:hi",
  order: 16,
  available(ctx) { try { return candidates(ctx).length > 0; } catch (e) { return false; } },
  mount(el, ctx) {
    let stop = null;
    const begin = () => {
      if (stop) stop();
      stop = runRounds(el, ctx, sessionRounds(ctx), { title: "Spelling", onDone: () => ctx.close(), onAgain: begin });
    };
    begin();
    return () => { if (stop) stop(); stop = null; };
  },
  makeRound(ctx, key) { return spellRound(ctx, key); },
};
