// Language Animals "plus": choosing what to practise. Three helpers every game shares:
//   pickSession  which words to ask in one short sitting (ready-to-review first, then a few new ones)
//   distractors  the other choices beside the right answer
//   fill         a sentence pattern with words put in, split into tiles
// No page and no storage of its own: it reads the progress through store.js and the words through a context (ctx).
import * as S from "./store.js";
import { noSpaces, words, knownWords } from "./script.js";

// ---------------- groups, so two neighbours in a session are not from the same group ----------------
const groupLookups = new Map(); // code -> (key) => group id
// context.js calls this once per language so pickSession can tell which group a key belongs to.
export function registerGroups(code, fn) { if (typeof fn === "function") groupLookups.set(String(code), fn); }
function groupOf(code, key, given) {
  const fn = typeof given === "function" ? given : groupLookups.get(String(code));
  let g = null;
  try { g = fn ? fn(key) : null; } catch (e) { g = null; }
  return g == null ? String(key).split(":")[0] : g;
}
// Keeps the order as far as it can, but moves an item later when it would sit beside one of its own group.
export function spreadGroups(keys, group) {
  const left = keys.slice(), out = [];
  while (left.length) {
    const last = out.length ? group(out[out.length - 1]) : null;
    let i = left.findIndex((k) => group(k) !== last);
    if (i < 0) i = 0;
    out.push(left.splice(i, 1)[0]);
  }
  return out;
}

/**
 * pickSession(code, pool, { size = 8, maxNew = 3, now, groupOf }) -> keys
 * Due items first (oldest first), then new items (at most maxNew and at most what is left of today's allowance),
 * then the lowest-box items that are not due yet. Never the same key twice.
 */
export function pickSession(code, pool, { size = 8, maxNew = 3, now, groupOf: given } = {}) {
  const keys = Array.from(new Set(pool || []));
  const n = Math.max(0, Math.floor(size));
  const out = S.due(code, keys, { now, limit: n });
  const have = new Set(out);
  const room = n - out.length;
  const allow = Math.max(0, Math.min(Math.floor(maxNew), S.newLeftToday(code, now), room));
  if (allow > 0) for (const k of S.fresh(code, keys.filter((x) => !have.has(x)), allow)) { out.push(k); have.add(k); }
  if (out.length < n) {
    const rest = keys.map((k, i) => ({ k, i, it: S.item(code, k) })).filter((x) => !have.has(x.k) && x.it.b >= 1);
    rest.sort((a, b) => a.it.b - b.it.b || a.it.due - b.it.due || a.i - b.i);
    for (const x of rest) { if (out.length >= n) break; out.push(x.k); have.add(x.k); }
  }
  return spreadGroups(out, (k) => groupOf(code, k, given));
}

// ---------------- sound-alike comparison ----------------
const ARTICLES = {
  en: ["the", "a", "an", "some"],
  es: ["el", "la", "los", "las", "un", "una", "unos", "unas"],
  pt: ["o", "a", "os", "as", "um", "uma", "uns", "umas"],
  fr: ["le", "la", "les", "un", "une", "des", "du", "de la"],
  it: ["il", "lo", "la", "i", "gli", "le", "un", "uno", "una"],
  bzj: ["di", "wahn", "wan", "a"],
  de: ["der", "die", "das", "den", "dem", "ein", "eine", "einen"],
  pcm: ["di", "one"],
};
// A word made plain for comparing sounds only: lower case, no accents or vowel points, no leading article.
export function soundKey(text, code) {
  let s = String(text == null ? "" : text).toLowerCase().normalize("NFD").replace(/\p{M}/gu, "").replace(/[.,!?¡¿;:"«»()。、！？，：؟،؛।॥„“”]/g, "").replace(/\s+/g, " ").trim();
  const c = String(code || "").toLowerCase().split("-")[0];
  if (c === "fr" || c === "it") s = s.replace(/^(l|un|dell|d)['’ʼ]\s*/, "");
  for (const a of (ARTICLES[c] || []).slice().sort((x, y) => y.length - x.length)) {
    if (s.startsWith(a + " ") && s.length > a.length + 1) { s = s.slice(a.length + 1); break; }
  }
  return s;
}
export function editDistance(a, b) {
  const x = Array.from(String(a)), y = Array.from(String(b));
  if (!x.length) return y.length;
  if (!y.length) return x.length;
  let prev = y.map((_, j) => j + 1), row = [];
  prev.unshift(0);
  for (let i = 1; i <= x.length; i++) {
    row = [i];
    for (let j = 1; j <= y.length; j++) row[j] = Math.min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (x[i - 1] === y[j - 1] ? 0 : 1));
    prev = row;
  }
  return prev[y.length];
}
// 0 (the same) to 1 (nothing alike): the edit distance divided by the longer length.
export function soundDistance(ctx, keyA, keyB) {
  const a = ctx.get(keyA), b = ctx.get(keyB);
  if (!a || !b) return 1;
  const x = soundKey(a.t, ctx.code), y = soundKey(b.t, ctx.code), len = Math.max(Array.from(x).length, Array.from(y).length);
  return len ? editDistance(x, y) / len : 0;
}

function shuffled(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
const same = (a, b) => String(a == null ? "" : a).trim().toLowerCase() === String(b == null ? "" : b).trim().toLowerCase();

/**
 * distractors(ctx, key, n, mode, { needIcon } = {}) -> up to n other keys of the same kind
 * mode "meaning": for a word in box 0 to 2 the others come from other groups first (easy); from box 3 on, from
 *   the same group first (harder). No two choices share a picture, and none shares the target's picture.
 * mode "sound": the n nearest in sound (edit distance on the plain form of the word).
 * Never an item whose word (or English) is the same as the target's. needIcon keeps only items that have a picture.
 */
// Two words that a content file says must not be offered side by side as choices: "avoid": [ids] on either one
// (Spanish "nada", swims, beside "de nada", you're welcome).
const avoidOf = (x) => (x && Array.isArray(x.avoid) ? x.avoid : []);
export const clash = (a, b) => !!a && !!b && a.id != null && b.id != null && (avoidOf(a).includes(b.id) || avoidOf(b).includes(a.id));
export function distractors(ctx, key, n, mode = "meaning", { needIcon = false } = {}) {
  const target = ctx.get(key);
  if (!target || !(n > 0)) return [];
  const kind = String(key).split(":")[0];
  let pool = ctx.keys(kind).filter((k) => k !== key).map((k) => ctx.get(k)).filter((x) => x && x.t && !same(x.t, target.t) && !same(x.en, target.en) && !clash(x, target));
  if (needIcon) pool = pool.filter((x) => !!x.icon);
  if (mode === "sound") {
    const want = soundKey(target.t, ctx.code);
    const scored = pool.map((x, i) => ({ x, i, d: editDistance(want, soundKey(x.t, ctx.code)) })).filter((s) => soundKey(s.x.t, ctx.code) !== want);
    scored.sort((a, b) => a.d - b.d || a.i - b.i);
    const out = [], texts = new Set(), taken = [];
    for (const s of scored) { const t = s.x.t.trim().toLowerCase(); if (texts.has(t) || taken.some((y) => clash(y, s.x))) continue; texts.add(t); taken.push(s.x); out.push(s.x.key); if (out.length >= n) break; }
    return out;
  }
  const b = ctx.store.item(ctx.code, key).b;
  const inGroup = pool.filter((x) => x.group === target.group), outGroup = pool.filter((x) => x.group !== target.group);
  const order = b >= 3 ? shuffled(inGroup, ctx.rand).concat(shuffled(outGroup, ctx.rand)) : shuffled(outGroup, ctx.rand).concat(shuffled(inGroup, ctx.rand));
  const out = [], icons = new Set(target.icon ? [target.icon] : []), texts = new Set(), taken = [];
  for (const x of order) {
    const t = x.t.trim().toLowerCase();
    if (texts.has(t) || (x.icon && icons.has(x.icon)) || taken.some((y) => clash(y, x))) continue;
    texts.add(t); if (x.icon) icons.add(x.icon); taken.push(x);
    out.push(x.key);
    if (out.length >= n) break;
  }
  return out;
}

// ---------------- sentences ----------------
function upFirst(text, code) {
  const chars = Array.from(String(text || ""));
  if (!chars.length) return "";
  const i = chars.findIndex((c) => /\p{L}/u.test(c));
  if (i < 0) return chars.join("");
  let first; try { first = chars[i].toLocaleUpperCase(code); } catch (e) { first = chars[i].toUpperCase(); }
  chars[i] = first;
  return chars.join("");
}
// Splits a pattern such as "{animal} lleva {clothes}." into text and {name} parts.
function parts(pattern) {
  const out = [], re = /\{(\w+)\}/g, s = String(pattern || "");
  let at = 0, m;
  while ((m = re.exec(s))) { if (m.index > at) out.push({ text: s.slice(at, m.index) }); out.push({ slot: m[1] }); at = m.index + m[0].length; }
  if (at < s.length) out.push({ text: s.slice(at) });
  return out;
}
/**
 * fill(ctx, phraseId, { animal, clothes, action, word, name }) -> { id, t, en, tr, tokens: [{ t, key }] } or null
 * Each value is an item key ("a:golden", "w:scarf"), an item from ctx.get, or plain text. The pattern comes from the
 * language file's phrases, or from the plus file's prompts (whereIs, isIt, myNameIs). Tokens are the words of the
 * sentence in reading (logical) order, split on spaces (in Chinese and Japanese: at each slot and at the content's own
 * words, script.js), punctuation staying on its word; a token that came from an
 * item carries that item's key, the others have key null. `tr` is the romanised sentence when the pattern has one.
 */
export function fill(ctx, phraseId, values = {}) {
  const c = ctx.content || {}, plus = ctx.plus || {};
  const pat = (Array.isArray(c.phrases) && c.phrases.find((p) => p && p.id === phraseId)) || (plus.prompts && plus.prompts[phraseId]) || null;
  if (!pat || typeof pat.t !== "string") return null;
  const itemOf = (v) => {
    if (v == null) return null;
    if (typeof v === "object") return v;
    const got = /^[a-z]:/.test(String(v)) ? ctx.get(String(v)) : null;
    return got || { key: null, t: String(v), en: String(v), tr: String(v) };
  };
  const vals = {};
  for (const k of Object.keys(values || {})) vals[k] = itemOf(values[k]);
  const plain = (field) => {
    let out = "";
    for (const p of parts(pat[field])) out += p.slot ? String((vals[p.slot] && (vals[p.slot][field] || (field === "tr" ? vals[p.slot].t : ""))) || "") : p.text;
    return upFirst(out.replace(/\s+/g, " ").trim(), field === "en" ? "en" : ctx.code);
  };
  // Tokens: walk the sentence character by character, remembering which item each character came from.
  const chars = [], owner = [];
  for (const p of parts(pat.t)) {
    const text = p.slot ? String((vals[p.slot] && vals[p.slot].t) || "") : p.text, key = p.slot && vals[p.slot] ? vals[p.slot].key || null : null;
    for (const ch of Array.from(text)) { chars.push(ch); owner.push(key); }
  }
  const tokens = [];
  if (noSpaces(ctx.code)) {
    // Chinese and Japanese: no spaces to cut at. Each filled slot is a word of its own; the pattern's fixed text is cut
    // at the content's own words (script.js words()); punctuation stays on the word before it.
    const known = knownWords(c);
    for (const p of parts(pat.t)) {
      const v = p.slot ? vals[p.slot] : null, text = p.slot ? String((v && v.t) || "") : p.text, key = v ? v.key || null : null;
      const list = p.slot ? text.trim().split(/\s+/).filter(Boolean) : words(text, ctx.code, known);
      for (const w of list) {
        if (/^[^\p{L}\p{N}\p{M}]+$/u.test(w) && tokens.length) tokens[tokens.length - 1].t += w;
        else tokens.push({ t: w, key });
      }
    }
  } else {
    let cur = "", curKey = null;
    const push = () => { if (cur) tokens.push({ t: cur, key: curKey }); cur = ""; curKey = null; };
    chars.forEach((ch, i) => { if (/\s/.test(ch)) push(); else { cur += ch; if (curKey == null && owner[i]) curKey = owner[i]; } });
    push();
  }
  if (tokens.length) tokens[0].t = upFirst(tokens[0].t, ctx.code);
  const out = { id: phraseId, t: plain("t"), en: plain("en"), tokens };
  if (typeof pat.tr === "string") out.tr = plain("tr");
  return out;
}

// Words that are not the name of a thing: an action ("walks"), a greeting, a weather sentence, a command, a sound.
// "The answer is {word}", "Is it {word}?" and "Can you find {word}?" read badly with these.
const NOT_NAMING = new Set(["actions", "hello", "moods", "commands", "sounds"]);
/** isNaming(ctx, key) -> true when the item names a thing (an animal, a noun, a colour, a number). */
export function isNaming(ctx, key) {
  const it = ctx.get(key);
  return !!it && !NOT_NAMING.has(it.group);
}
/**
 * almostLine(ctx, key) -> { t, en, tr? } for a near miss, or null (then the caller shows the bare word).
 * A naming word fills the language's "almost" sentence. Any other word gets only the sentence's opening
 * ("Almost!") and then the word itself, so the line never reads "The answer is walks."
 */
export function almostLine(ctx, key) {
  if (isNaming(ctx, key)) return fill(ctx, "almost", { word: key });
  const it = ctx.get(key), c = ctx.content || {};
  const pat = Array.isArray(c.phrases) ? c.phrases.find((p) => p && p.id === "almost") : null;
  if (!it || !it.t || !pat || typeof pat.t !== "string") return null;
  const lead = (text) => { const m = /^([^{]*?[!.。])\s/u.exec(String(text || "")); return m ? m[1] : ""; };
  const open = lead(pat.t);
  if (!open) return null;
  const out = { id: "almost", t: open + " " + upFirst(it.t, ctx.code), en: ((lead(pat.en) || "Almost!") + " " + upFirst(it.en || "", "en")).trim() };
  if (typeof pat.tr === "string" && lead(pat.tr)) out.tr = lead(pat.tr) + " " + upFirst(it.tr || it.t, "en");
  return out;
}
