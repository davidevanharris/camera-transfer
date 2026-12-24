// Language Animals: "How much do you know?" One calm card the first time a language is opened, then a short
// game that finds out a little more, so nobody has to sit through words they already know.
//
//   1. The card      three big picture choices (a seed, a sprout, a flower), each with a speaker. No wrong choice.
//   2. The game      6 to 14 quick rounds that get harder after two right answers and easier after two misses.
//                    It is never called a test, shows no score and cannot be failed. "I don't know" is always there.
//   3. The result    a kind line and a plant for the child; the plain result is kept for the grown-up area.
//
// What is kept (in the shared settings, key "wf-lang-settings:v1", this browser only):
//   level:      { "<code>": "new" | "some" | "lots" }   what the game found (until it is played: what was chosen)
//   said:       { "<code>": "new" | "some" | "lots" }   what the child chose on the card
//   levelCheck: { "<code>": { said, level, tier, knownGroups, knownNames, readsWell, listening, rounds, day } }
// Words answered right on the first try are placed in box 2 through store.place(); nothing is ever lowered or erased.
//
// Everyone asks one pure function what a level means: levelPlan(level).
// This file loads by itself (its own <script type="module"> in index.html) and needs nothing from language.js but
// the marks it already puts on #laRoot (data-ready, data-lang). The settings go through store.js; if that file is
// not there, the same key is read and written through util.js `store`, and the card still works (without the game).
import { store as ls } from "../util.js";
import { NAMES as LANG_NAMES } from "./script.js";

export const LEVELS = ["new", "some", "lots"];
export const SETTINGS_KEY = "wf-lang-settings:v1";
export const CHECK = { min: 6, max: 14, opening: 4, stable: 3 };
// Which plant stands for which choice (the garden's levels: 1 seed, 2 sprout, 4 flower).
export const PLANT_OF = { new: 1, some: 2, lots: 4 };
const PLANT_NAME = { new: "a seed", some: "a sprout", lots: "a flower" };
// Every language the app knows, by number of speakers (script.js); a file's own "language.en" wins where there is one.
const NAMES = Object.fromEntries(Object.entries(LANG_NAMES).map(([c, n]) => [c, n.en]));

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const norm = (v) => (LEVELS.includes(v) ? v : null);

// ---------------- the other langplus files, when they are there ----------------
let St = null, Cx = null;
export const ready = Promise.all([
  import("./store.js").then((m) => { if (m && typeof m.settings === "function" && typeof m.setSetting === "function") St = m; }).catch(() => {}),
  import("./context.js").then((m) => { if (m && typeof m.buildContext === "function") Cx = m; }).catch(() => {}),
]).then(() => true);

function readSettings() {
  if (St) { try { return St.settings(); } catch (e) { /* fall through */ } }
  let s = null;
  try { s = ls.get(SETTINGS_KEY, null); } catch (e) { s = null; }
  return isObj(s) ? s : {};
}
function writeSetting(name, value) {
  if (St) { try { St.setSetting(name, value); return; } catch (e) { /* fall through */ } }
  const s = readSettings();
  s[name] = value;
  try { ls.set(SETTINGS_KEY, s); } catch (e) { /* storage is full or off: the choice lasts for this visit only */ }
}
const mapOf = (name) => { const m = readSettings()[name]; return isObj(m) ? m : {}; };
function setIn(name, code, value) {
  const m = { ...mapOf(name) };
  if (value == null) delete m[code]; else m[code] = value;
  writeSetting(name, m);
}

// ---------------- what is kept ----------------
/** The level for a language ("new", "some", "lots"), or null when the card has not been answered yet. */
export const levelOf = (code) => norm(mapOf("level")[String(code || "")]);
/** What the child chose on the card, or null. */
export const saidOf = (code) => norm(mapOf("said")[String(code || "")]);
export const hasLevel = (code) => levelOf(code) != null;
/** The last game's plain result for the grown-up area, or null. */
export function checkResult(code) { const r = mapOf("levelCheck")[String(code || "")]; return isObj(r) ? r : null; }
/**
 * setLevel(code, level, { said, raise }) stores the level (and, when given, what the child chose). It only ever writes
 * settings: no word's progress is touched. A level whose plan asks for more new words a day raises that setting
 * (never lowers it; a grown-up's later choice stands). raise: false leaves that setting alone (the card uses it until the
 * game has found the real level).
 */
export function setLevel(code, level, { said, raise = true } = {}) {
  const c = String(code || ""), lv = norm(level);
  if (!c || !lv) return null;
  if (norm(said)) setIn("said", c, norm(said));
  setIn("level", c, lv);
  const want = raise ? levelPlan(lv).newPerDay : null, have = Number(readSettings().newPerDay);
  if (want && !(have >= want)) writeSetting("newPerDay", want);
  return lv;
}
/** Forget the level of one language (the grown-up's "reset this language"): the card is shown again next time. */
export function clearLevel(code) { const c = String(code || ""); for (const n of ["level", "said", "levelCheck"]) if (mapOf(n)[c] != null) setIn(n, c, null); }

// ---------------- what a level changes (pure) ----------------
const PLANS = {
  // Just starting: nothing is placed ahead, three new words a sitting, pictures and listening until a word is a sprout.
  new: { level: "new", startTier: 1, placement: false, sampleSize: 0, perGroup: false, maxNew: 3, newPerDay: null, readFrom: 2, buildFrom: 2, spellFrom: 2, english: "tap", soundGuide: "always" },
  // Knows some words: Quick Peek with 10 words; reading from the first level.
  some: { level: "some", startTier: 2, placement: true, sampleSize: 10, perGroup: false, maxNew: 3, newPerDay: null, readFrom: 1, buildFrom: 2, spellFrom: 2, english: "tap", soundGuide: "setting" },
  // Knows a lot: Quick Peek with 16 words and its "8 or more right" rule group by group; nine new words a day;
  // reading, building and spelling from the start.
  lots: { level: "lots", startTier: 3, placement: true, sampleSize: 16, perGroup: true, maxNew: 3, newPerDay: 9, readFrom: 0, buildFrom: 0, spellFrom: 0, english: "tap", soundGuide: "setting" },
};
/**
 * levelPlan(level) -> { level, startTier, placement, sampleSize, perGroup, maxNew, newPerDay, readFrom, buildFrom,
 *                       spellFrom, english, soundGuide }
 *   placement / sampleSize / perGroup   Quick Peek: whether words are placed ahead, how many it samples, and whether
 *                                       its "8 or more right" rule is applied to each group by itself
 *   maxNew        new words in one sitting (pickSession's maxNew)
 *   newPerDay     new words a day, or null to leave the grown-up's setting alone
 *   readFrom, buildFrom, spellFrom      the word level (0 to 4) from which reading, building and spelling rounds
 *                                       may be offered for that word
 *   english       "tap": English is hidden until it is asked for (a grown-up's "always" still wins)
 *   soundGuide    "always", or "setting" to follow the grown-up's choice
 * An unknown level gives the plan for "new" (with level null), which is how the app behaves before the card.
 */
export function levelPlan(level) {
  const lv = norm(level);
  return lv ? { ...PLANS[lv] } : { ...PLANS.new, level: null };
}
export const planFor = (code) => levelPlan(levelOf(code));
/** May a round of this kind ("listen", "picture", "read", "build", "spell") be offered for a word at this level (0 to 4)? */
export function allows(level, kind, wordLevel = 0) {
  const p = levelPlan(level), lv = Math.max(0, Math.min(4, Math.floor(Number(wordLevel) || 0)));
  if (kind === "read") return lv >= p.readFrom;
  if (kind === "build") return lv >= p.buildFrom;
  if (kind === "spell") return lv >= p.spellFrom;
  return true;
}
export const readingAllowed = (code, wordLevel) => allows(levelOf(code), "read", wordLevel);
const levelOfBox = (b) => [0, 1, 2, 3, 4, 4][Math.max(0, Math.min(5, Math.floor(Number(b) || 0)))];
/** Today's Hop: may a word in this box be asked with reading rounds earlier than the app's own rule (box 3)? Only once a level is kept. */
export function earlyReading(code, box) { const lv = levelOf(code); return !!lv && allows(lv, "read", levelOfBox(box)); }
/** Today's Hop: may a round be borrowed from this game ("gap" reads, "build" builds, "spell" spells) for a word in this box? Always yes before the card. */
export function lendAllowed(code, id, box) {
  const lv = levelOf(code), kind = id === "gap" ? "read" : id === "build" ? "build" : id === "spell" ? "spell" : null;
  return !lv || !kind || allows(lv, kind, levelOfBox(box));
}
export const maxNewFor = (code) => planFor(code).maxNew;

// ---------------- the wording (the same words as the iPhone app) ----------------
export function wording(code, name) {
  const lang = name || NAMES[code] || "this language";
  const english = code === "en";
  return {
    title: english ? "How much can you read and spell?" : `How much ${lang} do you know?`,
    choices: english
      ? { new: "I'm learning my letters", some: "I can read some words", lots: "I can read a lot" }
      : { new: "I'm just starting", some: "I know some words", lots: "I know a lot" },
    help: "Ask a grown-up if you are not sure",
    notSure: "Not sure",
    keep: "Keep it as it is",
    change: "Change level",
    game: "Let's see which words the animals already know with you",
    idk: "I don't know",
    next: "Next",
    stop: "Stop the game",
    go: "Let's go!",
    result: {
      new: "Great! We'll start with some new words.",
      some: "You know some words already! Let's learn more.",
      lots: "You know lots already! Let's go further.",
    },
    ask: {
      hear: "Listen. Which picture is it?",
      text: "Read the word. Which picture is it?",
      read: "Read the word. Which picture is it?",
      hearSentence: "Listen. Which picture fits?",
      readSentence: "Read it. Which picture fits?",
      gap: "Which word is missing?",
      build: "Put the words in order.",
      spell: "Spell the word.",
    },
  };
}

// ---------------- the game's rules (pure) ----------------
export const startTier = (level) => levelPlan(level).startTier;
const READING = new Set(["text", "read", "readSentence", "gap", "build", "spell"]);
const tierOf = (v) => Math.max(1, Math.min(3, Math.floor(Number(v) || 1)));

/** newCheck(saidLevel) -> the game's state. Tier 1 for "new", 2 for "some", 3 for "lots". */
export function newCheck(said) {
  return { start: norm(said) || "new", tier: startTier(said), n: 0, rightRun: 0, missRun: 0, still: 0, done: false, why: null, answers: [] };
}
/**
 * stepCheck(state, { key, group, kind, right, idk }) -> state (changed in place)
 * Two right in a row: up a tier. Two misses in a row: down a tier. Two misses in a row at tier 1 end the game
 * (once the four opening rounds have been asked). It also ends after 14 rounds, or from 6 rounds on once three
 * answers have been given at one tier with no move.
 */
export function stepCheck(state, answer) {
  if (!state || state.done) return state;
  const a = answer || {}, right = a.right === true;
  state.answers.push({ key: a.key || null, group: a.group || null, kind: a.kind || null, tier: state.tier, right, idk: a.idk === true });
  state.n++; state.still++;
  if (right) { state.rightRun++; state.missRun = 0; } else { state.missRun++; state.rightRun = 0; }
  let moved = false;
  if (state.rightRun >= 2 && state.tier < 3) { state.tier++; moved = true; }
  else if (state.missRun >= 2 && state.tier > 1) { state.tier--; moved = true; }
  if (moved) { state.rightRun = 0; state.missRun = 0; state.still = 0; }
  if (!moved && state.tier === 1 && state.missRun >= 2 && state.n >= CHECK.opening) { state.done = true; state.why = "floor"; }
  else if (state.n >= CHECK.max) { state.done = true; state.why = "max"; }
  else if (state.still >= CHECK.stable && state.n >= CHECK.min) { state.done = true; state.why = "stable"; }
  return state;
}
/**
 * assess(answers) -> { level: "new" | "some" | "lots", tier, knownGroups: [group ids], readsWell: boolean }
 * answers: [{ key, group, kind, tier, right }] in the order given. The tier is where the game ended up.
 *   lots   ended at tier 3 with two or more right there
 *   some   ended at tier 2 or 3 with two or more right at tier 2 or above, or at least three right and half of all
 *   new    anything else (and when nothing was asked)
 * A group is known when two or more of its sampled items were right at tier 2 or above and none was missed.
 * readsWell: two or more right answers in rounds that need reading, and at least two in three of those right.
 */
export function assess(answers) {
  const list = (Array.isArray(answers) ? answers : []).filter(isObj);
  let tier = list.length ? tierOf(list[0].tier) : 1, rr = 0, mr = 0;
  for (const a of list) {
    if (a.right === true) { rr++; mr = 0; } else { mr++; rr = 0; }
    if (rr >= 2 && tier < 3) { tier++; rr = 0; mr = 0; } else if (mr >= 2 && tier > 1) { tier--; rr = 0; mr = 0; }
  }
  const rights = list.filter((a) => a.right === true);
  const r3 = rights.filter((a) => tierOf(a.tier) === 3).length, r2 = rights.filter((a) => tierOf(a.tier) >= 2).length;
  const level = tier === 3 && r3 >= 2 ? "lots" : (tier >= 2 && r2 >= 2) || (rights.length >= 3 && rights.length * 2 >= list.length) ? "some" : "new";
  const groups = new Map();
  for (const a of list) {
    if (!a.group) continue;
    const g = groups.get(a.group) || { high: 0, missed: false };
    if (a.right !== true) g.missed = true; else if (tierOf(a.tier) >= 2) g.high++;
    groups.set(a.group, g);
  }
  const knownGroups = Array.from(groups.keys()).filter((id) => { const g = groups.get(id); return !g.missed && g.high >= 2; });
  const reading = list.filter((a) => READING.has(a.kind)), readRight = reading.filter((a) => a.right === true).length;
  return { level, tier, knownGroups, readsWell: readRight >= 2 && readRight * 3 >= reading.length * 2 };
}

// ---------------- choosing what to ask (needs a context, no page) ----------------
const kindsFor = (tier, voice, code) => (tier <= 1 ? [voice ? "hear" : "text"] : tier === 2 ? ["read", voice ? "hearSentence" : "readSentence"] : code === "en" ? ["spell", "gap", "build"] : ["gap", "build"]);
const same = (a, b) => String(a == null ? "" : a).trim().toLowerCase() === String(b == null ? "" : b).trim().toLowerCase();
// "avoid": [ids] on a word: words that must not be offered beside it as choices (Spanish "nada" and "de nada").
const clash = (a, b) => (Array.isArray(a.avoid) && a.avoid.includes(b.id)) || (Array.isArray(b.avoid) && b.avoid.includes(a.id));
function upFirst(text, code) {
  const chars = Array.from(String(text || "")), i = chars.findIndex((c) => /\p{L}/u.test(c));
  if (i < 0) return chars.join("");
  try { chars[i] = chars[i].toLocaleUpperCase(code); } catch (e) { chars[i] = chars[i].toUpperCase(); }
  return chars.join("");
}
function patternParts(pattern) {
  const out = [], re = /\{(\w+)\}/g, s = String(pattern || "");
  let at = 0, m;
  while ((m = re.exec(s))) { if (m.index > at) out.push({ text: s.slice(at, m.index) }); out.push({ slot: m[1] }); at = m.index + m[0].length; }
  if (at < s.length) out.push({ text: s.slice(at) });
  return out;
}
/**
 * A sentence about an animal from the language file's own patterns ("wears" with a clothes word, "does" with an
 * action word): { t, tr, en, gap, gapTr, chunks, form }. `gap` is the sentence with the word left out, `chunks` the
 * sentence in pieces for building, `form` the word as it stands in the sentence (an action beside a feminine animal
 * takes its feminine form, as in language.js).
 */
export function sentenceFor(ctx, phraseId, animalId, wordKey) {
  const pat = ((ctx.content && ctx.content.phrases) || []).find((p) => p && p.id === phraseId);
  const a = ctx.get("a:" + animalId), w = ctx.get(wordKey);
  if (!pat || pat.sure === false || typeof pat.t !== "string" || !a || !w || !a.t || !w.t) return null; // not-yet-sure patterns are not used
  const slot = phraseId === "wears" ? "clothes" : "action";
  const fem = slot === "action" && a.g === "f";
  const form = (f) => String((fem && f !== "en" && w[f + "f"]) || w[f] || "");
  const value = (name, f) => (name === "animal" ? String(a[f] || "") : name === slot ? form(f) : "");
  const line = (f, hole) => upFirst(patternParts(pat[f]).map((p) => (p.slot ? (hole && p.slot === slot ? "___" : value(p.slot, f)) : p.text)).join("").replace(/\s+/g, " ").trim(), f === "en" ? "en" : ctx.code);
  const chunks = [];
  for (const p of patternParts(pat.t)) {
    const text = (p.slot ? value(p.slot, "t") : p.text).replace(/\s+/g, " ").trim();
    if (!text) continue;
    if (!/\p{L}/u.test(text) && chunks.length) chunks[chunks.length - 1] += text; else chunks.push(text);
  }
  if (chunks.length) chunks[0] = upFirst(chunks[0], ctx.code);
  const hasTr = typeof pat.tr === "string" && !!a.tr && !!form("tr");
  return { t: line("t"), tr: hasTr ? line("tr") : "", en: line("en"), gap: line("t", true), gapTr: hasTr ? line("tr", true) : "", chunks, form: { t: form("t"), tr: form("tr") } };
}
const iconAnimal = (icon) => { const p = String(icon || "").split(":"); return p[0] === "animal" && p[1] ? p[1] : null; };

/**
 * makeSampler(ctx, saidLevel) -> { next(tier, n) -> round or null, voice }
 * Words come two from each group (the first two for "new", two from the middle for "some", the last two for
 * "lots"), groups taking turns so neighbours differ. No item is asked twice. A round is
 *   { mode: "choice", kind, key, group, say, word, text, picture, choices: [{ id, picture | text, tr }], answer }
 *   { mode: "tiles",  kind, key, group, say, en, picture, tiles: [in the right order], shown: [tile indexes as laid out] }
 * Without a voice for the language nothing is ever "heard": tier 1 shows the word, sentences are read.
 */
export function makeSampler(ctx, said) {
  const start = norm(said) || "new", content = ctx.content || {}, code = ctx.code;
  const rand = typeof ctx.rand === "function" ? ctx.rand : Math.random;
  const voice = ctx.hasVoice === true, used = new Set(), asked = { 1: 0, 2: 0, 3: 0 };
  const noAction = new Set(ctx.plus && Array.isArray(ctx.plus.noAction) ? ctx.plus.noAction : []);
  const shuffle = (list) => { const x = list.slice(); for (let i = x.length - 1; i > 0; i--) { const j = Math.floor(rand() * (i + 1)); [x[i], x[j]] = [x[j], x[i]]; } return x; };
  const mixed = (n) => { const base = Array.from({ length: n }, (_, i) => i); let out = base; for (let i = 0; i < 6 && n > 1 && out.every((v, j) => v === j); i++) out = shuffle(base); if (n > 1 && out.every((v, j) => v === j)) out = base.slice(1).concat(0); return out; };
  const withPic = (k) => { const it = ctx.get(k); return !!it && !!it.t && !!it.icon; };

  const pairs = [], rest = [];
  for (const g of (content.groups || []).map((x) => x && x.id).filter(Boolean)) {
    const ks = ctx.keys("w", g).filter(withPic);
    if (ks.length < 2) { rest.push(ks); continue; }
    const i0 = start === "lots" ? ks.length - 2 : start === "some" ? Math.max(0, Math.floor(ks.length / 2) - 1) : 0;
    pairs.push(ks.slice(i0, i0 + 2));
    rest.push(ks.filter((k, i) => i < i0 || i > i0 + 1));
  }
  const queue = [];
  for (let i = 0; i < pairs.length; i += 2) { const a = pairs[i], b = pairs[i + 1]; queue.push(a[0]); if (b) queue.push(b[0]); queue.push(a[1]); if (b) queue.push(b[1]); }
  for (let i = 0, more = true; more; i++) { more = false; for (const r of rest) if (i < r.length) { queue.push(r[i]); more = true; } }

  const take = (keys, ok) => { const k = keys.find((x) => !used.has(x) && (!ok || ok(x))); if (k) used.add(k); return k || null; };
  // Other items to stand beside the right one: different words, different English, and different pictures.
  function others(key, n, pool, { icons = true, near = false } = {}) {
    const t = ctx.get(key), out = [], taken = [], seenText = new Set(), seenIcon = new Set(t.icon ? [t.icon] : []);
    const cands = pool.filter((k) => k !== key).map((k) => ctx.get(k)).filter((x) => x && x.t && !same(x.t, t.t) && !same(x.en, t.en) && !clash(x, t) && (!icons || x.icon));
    const inG = shuffle(cands.filter((x) => x.group === t.group)), outG = shuffle(cands.filter((x) => x.group !== t.group));
    for (const x of near ? inG.concat(outG) : outG.concat(inG)) {
      const text = x.t.trim().toLowerCase();
      if (seenText.has(text) || (icons && seenIcon.has(x.icon)) || taken.some((y) => clash(y, x))) continue;
      seenText.add(text); if (x.icon) seenIcon.add(x.icon); taken.push(x);
      out.push(x.key);
      if (out.length >= n) break;
    }
    return out;
  }
  const pictures = (keys) => shuffle(keys).map((k) => ({ id: k, picture: k }));

  function wordRound(kind, tier, n) {
    const key = take(queue); if (!key) return null;
    const count = tier === 1 && start === "new" && n < CHECK.opening ? 2 : 3;
    const more = others(key, count - 1, ctx.keys("w"), { near: tier >= 2 });
    if (!more.length) return null;
    return { mode: "choice", kind, key, group: ctx.get(key).group, say: kind === "hear" ? key : null, word: kind === "hear" ? null : key, text: null, picture: null, choices: pictures([key, ...more]), answer: key };
  }
  // The clothes or action word for a sentence: one whose picture is an animal the language file has a name for.
  const sentenceWord = (group, needIcon) => take(ctx.keys("w", group), (k) => {
    const it = ctx.get(k), id = it ? iconAnimal(it.icon) : null;
    if (!it || !it.t) return false;
    if (!id) return !needIcon && group === "clothes" && !!fallbackAnimal();
    return !!ctx.get("a:" + id) && !(group === "actions" && noAction.has(id));
  });
  const fallbackAnimal = () => (ctx.animalsToday || []).find((id) => !!ctx.get("a:" + id)) || (ctx.keys("a")[0] || "").slice(2) || null;
  function sentenceRound(kind) {
    const turn = asked[2] >> 1; // every second tier-2 round is a sentence
    for (let i = 0; i < 3; i++) {
      const type = ["mood", "wears", "does"][(turn + i) % 3];
      if (type === "mood") {
        const key = take(ctx.keys("m"), withPic); if (!key) continue;
        const more = others(key, 2, ctx.keys("m"));
        if (more.length < 1) continue;
        const it = ctx.get(key);
        return { mode: "choice", kind, key, group: it.group, say: kind === "hearSentence" ? it.t : null, word: null, text: kind === "readSentence" ? { t: it.t, tr: it.tr || "" } : null, picture: null, choices: pictures([key, ...more]), answer: key };
      }
      const group = type === "wears" ? "clothes" : "actions";
      const key = sentenceWord(group, true); if (!key) continue;
      const s = sentenceFor(ctx, type, iconAnimal(ctx.get(key).icon), key), more = others(key, 2, ctx.keys("w", group), { near: true });
      if (!s || more.length < 1) continue;
      return { mode: "choice", kind, key, group, say: kind === "hearSentence" ? s.t : null, word: null, text: kind === "readSentence" ? { t: s.t, tr: s.tr } : null, picture: null, choices: pictures([key, ...more]), answer: key };
    }
    return null;
  }
  function gapRound() {
    for (let i = 0; i < 2; i++) {
      const type = ["wears", "does"][(asked[3] + i) % 2], group = type === "wears" ? "clothes" : "actions";
      const key = sentenceWord(group, false); if (!key) continue;
      const animal = iconAnimal(ctx.get(key).icon) || fallbackAnimal();
      const s = sentenceFor(ctx, type, animal, key), more = others(key, 2, ctx.keys("w", group), { icons: false, near: true });
      if (!s || more.length < 1) continue;
      const choice = (k) => { const f = k === key ? s : sentenceFor(ctx, type, animal, k); return { id: k, text: f ? f.form.t : ctx.get(k).t, tr: f ? f.form.tr : ctx.get(k).tr || "" }; };
      return { mode: "choice", kind: "gap", key, group, say: null, word: null, text: { t: s.gap, tr: s.gapTr }, picture: ctx.get(key).icon ? key : null, en: s.en, choices: shuffle([key, ...more]).map(choice), answer: key };
    }
    return null;
  }
  function buildRound() {
    const key = sentenceWord("clothes", false); if (!key) return null;
    const s = sentenceFor(ctx, "wears", iconAnimal(ctx.get(key).icon) || fallbackAnimal(), key);
    if (!s || s.chunks.length !== 3 || new Set(s.chunks).size !== 3) return null;
    return { mode: "tiles", kind: "build", key, group: "clothes", say: voice ? s.t : null, en: s.en, picture: ctx.get(key).icon ? key : null, tiles: s.chunks, shown: mixed(3), answerText: s.t };
  }
  // English only: a short word (three to five letters, its article left off) from letter tiles.
  const bare = (k) => String(ctx.get(k).t || "").trim().replace(/^(the|an|a)\s+/i, "");
  function spellRound() {
    const key = take(queue, (k) => /^[a-z]{3,5}$/i.test(bare(k))); if (!key) return null;
    const word = bare(key).toLowerCase(), tiles = Array.from(word);
    return { mode: "tiles", kind: "spell", key, group: ctx.get(key).group, say: voice ? word : null, en: null, picture: key, tiles, shown: mixed(tiles.length), answerText: word, letters: true };
  }
  const makers = {
    hear: (t, n) => wordRound("hear", t, n), text: (t, n) => wordRound("text", t, n), read: (t, n) => wordRound("read", t, n),
    hearSentence: () => sentenceRound("hearSentence"), readSentence: () => sentenceRound("readSentence"),
    gap: gapRound, build: buildRound, spell: spellRound,
  };
  return {
    voice,
    next(tierNow, n = 0) {
      const tier = tierOf(tierNow), kinds = kindsFor(tier, voice, code);
      let round = null;
      for (let i = 0; i < kinds.length && !round; i++) round = makers[kinds[(asked[tier] + i) % kinds.length]](tier, n);
      if (!round && tier > 1) round = wordRound("read", tier, n);          // nothing harder is left: a word to read
      if (!round) round = wordRound(voice ? "hear" : "text", tier, n);
      asked[tier]++;
      return round;
    },
  };
}

/**
 * finishCheck(ctx, said, answers) -> the stored result. Places the rest of every known group in box 2 (never
 * lowering a box), stores the measured level beside what the child chose, and keeps the plain result for the
 * grown-up area. `listening` is false when the language has no voice on this device, so listening was not checked.
 */
export function finishCheck(ctx, said, answers) {
  const code = ctx.code, res = assess(answers), store = ctx.store || St;
  for (const g of res.knownGroups) {
    for (const k of g === "moods" ? ctx.keys("m") : ctx.keys("w", g)) { try { store.place(code, k, 2); } catch (e) { /* placing is an extra */ } }
  }
  const names = res.knownGroups.map((id) => { const g = ((ctx.content && ctx.content.groups) || []).find((x) => x && x.id === id); return g && g.en ? g.en : id === "moods" ? "Weather sentences" : id; });
  let day = null; try { day = St ? St.dayKey() : null; } catch (e) { day = null; }
  const kept = { said: norm(said) || "new", level: res.level, tier: res.tier, knownGroups: res.knownGroups, knownNames: names, readsWell: res.readsWell, listening: ctx.hasVoice === true, rounds: (answers || []).length, day };
  setLevel(code, res.level, { said: kept.said });
  setIn("levelCheck", code, kept);
  const placed = mapOf("placed");
  if (placed[code] !== true) writeSetting("placed", { ...placed, [code]: true }); // Quick Peek's own first question is not needed now
  return kept;
}

// ---------------- the page ----------------
function h(tagName, attrs, ...children) {
  const el = document.createElement(tagName);
  for (const k of Object.keys(attrs || {})) {
    const v = attrs[k];
    if (v == null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else if (k === "class") el.className = v;
    else if (k === "text") el.textContent = v;
    else el.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of children.flat()) { if (c == null || c === false) continue; el.appendChild(typeof c === "object" ? c : document.createTextNode(String(c))); }
  return el;
}
/** A plant drawn here in code, the same shapes as the garden's: 1 a seed, 2 a sprout, 4 a flower. Decorative. */
export function plantPicture(level, sizePx = 72) {
  const lv = PLANT_OF[level] || 1;
  const soil = `<path d="M4 34q16-9 32 0v4H4z" fill="#8d6e63"/>`;
  const stem = (top) => `<path d="M20 33V${top}" stroke="#2e7d32" stroke-width="2.5" stroke-linecap="round" fill="none"/>`;
  const leaves = (y) => `<path d="M20 ${y}q-8-1-9-8q8 0 9 8zM20 ${y}q8-1 9-8q-8 0-9 8z" fill="#43a047"/>`;
  const shape = lv === 1 ? soil + `<ellipse cx="20" cy="29" rx="4" ry="3" fill="#5d4037"/>`
    : lv === 2 ? soil + stem(22) + leaves(26)
      : soil + stem(16) + leaves(29) + [0, 72, 144, 216, 288].map((a) => `<ellipse cx="20" cy="6" rx="3.4" ry="5" fill="#ec407a" transform="rotate(${a} 20 12)"/>`).join("") + `<circle cx="20" cy="12" r="3.2" fill="#fbc02d"/>`;
  const el = h("span", { class: "lv-plant", "aria-hidden": "true", "data-lv-plant": lv });
  el.innerHTML = `<svg viewBox="0 0 40 40" width="${sizePx}" height="${sizePx}" focusable="false">${shape}</svg>`;
  return el;
}
const SPEAKER_SVG = `<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="M4 10v4h3.5l4.5 4V6L7.5 10z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg>`;
// The card's own words are English, so they are read by an English voice that lives on the device, or not at all.
function englishVoice() {
  try {
    if (!window.speechSynthesis || typeof window.SpeechSynthesisUtterance === "undefined") return null;
    return (window.speechSynthesis.getVoices() || []).find((v) => v && /^en([-_]|$)/i.test(String(v.lang || "")) && v.localService !== false) || null;
  } catch (e) { return null; }
}
function sayEnglish(text) {
  const v = englishVoice();
  if (!v || !text) return false;
  try {
    const u = new window.SpeechSynthesisUtterance(String(text));
    u.voice = v; u.lang = v.lang; u.rate = 0.9;
    window.speechSynthesis.cancel();
    window.speechSynthesis.speak(u);
    return true;
  } catch (e) { return false; }
}
function hush() { try { if (window.speechSynthesis) window.speechSynthesis.cancel(); } catch (e) { /* no speech */ } }
// A speaker for a line of English. It is in the page either way and hidden while the device has no English voice.
function englishSpeaker(text) {
  const b = h("button", { type: "button", class: "la-speak lv-say", "data-lv-say": text, "aria-label": "Hear it: " + text, onclick: (e) => { e.stopPropagation(); sayEnglish(text); } });
  b.innerHTML = SPEAKER_SVG;
  b.hidden = !englishVoice();
  return b;
}

const CSS = `
#tab-language[data-lv-open] #laRoot,#tab-language[data-lv-open] #laPlusRoot{display:none!important}
#laLevelRoot{padding:0 16px;color:var(--plain-ink)}
#laLevelRoot:empty{display:none}
#laLevelRoot [hidden]{display:none!important}
#laLevelRoot ul,#laLevelRoot ol{list-style:none;margin:0;padding:0}
.lv-bar{display:flex;justify-content:flex-end;margin:0 0 8px}
.lv-change{display:inline-flex;align-items:center;gap:8px;min-height:48px;padding:4px 14px 4px 8px;border-radius:24px;background:var(--group);border:2px solid var(--rule);color:inherit;font:700 1rem/1.2 var(--round)}
.lv-card{background:var(--group);border-radius:18px;padding:16px;margin:4px 0 16px;display:flex;flex-direction:column;gap:12px}
.lv-head{display:flex;align-items:center;gap:10px}
.lv-title{flex:1 1 auto;min-width:0;font:700 1.375rem/1.25 var(--round);margin:0}
.lv-title:focus{outline:none}
.lv-list{display:grid;gap:10px;grid-template-columns:repeat(auto-fit,minmax(150px,1fr))}
.lv-item{display:flex;flex-direction:column;align-items:center;gap:8px}
.lv-choice{width:100%;min-height:150px;padding:12px 10px;border-radius:18px;background:color-mix(in srgb,var(--accent) 8%,var(--group));border:2px solid var(--rule);color:inherit;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;text-align:center;font:700 1.125rem/1.25 var(--round)}
.lv-choice[aria-pressed="true"]{border:4px solid var(--accent)}
.lv-choice[aria-pressed="true"]::after{content:"✓";color:var(--accent);font-size:1.25rem;line-height:1}
.lv-plant{display:inline-flex;flex:none}
.lv-help{margin:0;font:400 1rem/1.4 var(--round);display:flex;align-items:center;gap:10px}
.lv-row{display:flex;flex-wrap:wrap;gap:10px}
.lv-soft{min-height:48px;padding:8px 18px;border-radius:24px;background:transparent;border:2px solid var(--rule);color:inherit;font:700 1rem/1.2 var(--round)}
.lv-go{min-height:56px;padding:8px 28px;border-radius:28px;background:var(--accent);color:var(--accent-ink);font:700 1.125rem/1.2 var(--round);align-self:center}
.lv-close{flex:none;width:48px;height:48px;border-radius:24px;background:transparent;color:inherit;box-shadow:inset 0 0 0 2px var(--rule);font-size:1.25rem}
.lv-stage{display:flex;flex-direction:column;align-items:center;gap:12px}
.lv-ask{margin:0;font:700 1.125rem/1.3 var(--round);display:flex;align-items:center;gap:10px;text-align:center}
.lv-ask:focus{outline:none}
.lv-prompt{display:flex;flex-wrap:wrap;align-items:center;justify-content:center;gap:14px}
.lv-word{font:700 1.75rem/1.2 var(--round);text-align:center;display:flex;flex-direction:column;gap:2px}
.lv-word .la-tr,.lv-choice-text .la-tr{font:italic 400 1rem/1.2 var(--round)}
.lv-english{margin:0;font:400 1rem/1.3 var(--round);text-align:center}
.lv-choice-text{font:700 1.125rem/1.25 var(--round);display:flex;flex-direction:column;gap:2px}
.lv-built,.lv-tiles{display:flex;flex-wrap:wrap;justify-content:center;gap:8px;min-height:56px;width:100%}
.lv-built{padding:6px;border-radius:14px;border:2px dashed var(--rule)}
.lv-built li,.lv-tile{min-height:48px;min-width:48px;padding:8px 14px;border-radius:14px;background:var(--group);border:2px solid var(--rule);color:inherit;font:700 1.25rem/1.2 var(--round);display:inline-flex;align-items:center;justify-content:center}
.lv-built li{border-color:var(--accent)}
.lv-idk{min-height:56px;padding:8px 28px;border-radius:28px;background:transparent;border:2px solid var(--rule);color:inherit;font:700 1.125rem/1.2 var(--round);align-self:center}
.lv-resultline{margin:0;font:700 1.375rem/1.3 var(--round);text-align:center}
.lv-result{align-items:center}
.lv-grown{display:flex;flex-direction:column;gap:6px}
.lv-grown p{margin:0}
`;
function addStyle() {
  if (document.getElementById("lvStyle")) return;
  const s = document.createElement("style");
  s.id = "lvStyle"; s.textContent = CSS;
  document.head.appendChild(s);
}

const G = { code: null, mode: null, turn: 0, run: null, cleanup: null };
const rootEl = () => document.getElementById("laRoot");
const screenEl = () => document.getElementById("tab-language");
function hostEl() {
  let el = document.getElementById("laLevelRoot");
  const root = rootEl();
  if (!el && root && root.parentNode) { el = h("div", { id: "laLevelRoot" }); root.parentNode.insertBefore(el, root); }
  return el;
}
function nameOf(code) {
  const root = rootEl();
  if (root && root.dataset.lang === code && root.dataset.langName) return root.dataset.langName;
  const b = root && root.querySelector(`.la-lang[data-la-lang="${code}"] .la-langen`);
  return (b && b.textContent.trim()) || NAMES[code] || code;
}
function cover(on) {
  const s = screenEl();
  if (s) { if (on) s.setAttribute("data-lv-open", G.mode || "1"); else s.removeAttribute("data-lv-open"); }
}
function takeDown() {
  if (typeof G.cleanup === "function") { try { G.cleanup(); } catch (e) { /* leaving must always work */ } }
  G.cleanup = null; G.run = null;
  hush();
}
function refreshSpeakers() {
  const on = !!englishVoice();
  document.querySelectorAll("#laLevelRoot .lv-say").forEach((b) => { b.hidden = !on; });
}

// The small "Change level" button above the language chooser: the current plant and the words.
function drawBar() {
  const host = hostEl(); if (!host) return;
  takeDown();
  G.mode = null; cover(false);
  host.textContent = "";
  const code = G.code, root = rootEl();
  if (!code || !hasLevel(code) || (root && root.hidden)) return;
  const lv = levelOf(code), W = wording(code, nameOf(code));
  host.appendChild(h("div", { class: "lv-bar" },
    h("button", { type: "button", class: "lv-change", id: "laLevelChange", "data-lv-level": lv, onclick: () => openLevelCard(code) },
      plantPicture(lv, 36), h("span", { text: W.change }), h("span", { class: "sr", text: `. Now: ${W.choices[lv]} (${PLANT_NAME[lv]})` }))));
}

/** openLevelCard(code): shows the card for a language. The first time there is no way round it but "Not sure". */
export function openLevelCard(code = G.code) {
  const host = hostEl(); if (!host || !code) return;
  addStyle(); takeDown();
  const first = !hasLevel(code), now = saidOf(code) || levelOf(code), W = wording(code, nameOf(code));
  G.code = code; G.mode = "card"; cover(true);
  const title = h("h2", { class: "lv-title", id: "lvTitle", tabindex: "-1", text: W.title });
  const list = h("ul", { class: "lv-list" }, LEVELS.map((lv) => h("li", { class: "lv-item" },
    h("button", { type: "button", class: "lv-choice", "data-lv-level": lv, "aria-pressed": first ? null : String(lv === now), onclick: () => choose(code, lv) },
      plantPicture(lv, 72), h("span", { class: "lv-label", text: W.choices[lv] })),
    englishSpeaker(W.choices[lv]))));
  const card = h("section", { class: "lv-card", id: "lvCard", "aria-labelledby": "lvTitle", "data-lv-code": code },
    h("div", { class: "lv-head" }, title, englishSpeaker(W.title)),
    list,
    // Older learners (docs/language-advanced-spec.md 2): one plain text line, no picture, no speaker; a grown-up can hide it.
    readSettings().learnerLine === false ? null : h("button", { type: "button", class: "lv-soft lv-older", id: "lvOlder", onclick: () => import("./adv/older.js").then((m) => m.openOlderCard(host, code, {
      back: () => openLevelCard(code), done: () => { G.mode = null; drawBar(); focusChange(); } })).catch(() => {}) }, "I am 11 or older"),
    h("p", { class: "lv-help" }, h("span", { text: W.help }), englishSpeaker(W.help)),
    h("div", { class: "lv-row" },
      h("button", { type: "button", class: "lv-soft", id: "lvNotSure", onclick: () => choose(code, "new") }, W.notSure),
      first ? null : h("button", { type: "button", class: "lv-soft", id: "lvKeep", onclick: () => { drawBar(); focusChange(); } }, W.keep)));
  host.textContent = "";
  host.appendChild(card);
  try { title.focus(); } catch (e) { /* ignore */ }
}
function focusChange() { const b = document.getElementById("laLevelChange"); if (b) { try { b.focus(); } catch (e) { /* ignore */ } } }

// A choice on the card: kept at once (so the card is not shown again), then the game.
function choose(code, said) {
  setLevel(code, said, { said, raise: false });
  startCheck(code, said);
}

async function startCheck(code, said) {
  const mine = ++G.turn, host = hostEl();
  takeDown();
  G.mode = "check"; cover(true);
  if (host) host.textContent = "";
  await ready;
  let ctx = null;
  try { ctx = Cx && St && typeof St.place === "function" ? await Cx.buildContext(code, {}) : null; } catch (e) { ctx = null; }
  if (mine !== G.turn || G.code !== code) return;
  const sampler = ctx ? makeSampler(ctx, said) : null, state = newCheck(said);
  const firstRound = sampler ? sampler.next(state.tier, 0) : null;
  if (!firstRound) { setLevel(code, said, { said }); return showResult(code, said, null); } // no game here: what the child chose stands
  runCheck(host, ctx, sampler, state, firstRound, said);
}

function runCheck(host, ctx, sampler, state, firstRound, said) {
  const code = ctx.code, W = wording(code, nameOf(code));
  let round = null, answered = false, timer = 0, stopped = false;
  const title = h("h2", { class: "lv-title", id: "lvCheckTitle", text: W.game });
  const stage = h("div", { class: "lv-stage", id: "lvStage" });
  const live = h("p", { class: "sr", role: "status", "aria-live": "polite" });
  const idk = h("button", { type: "button", class: "lv-idk", id: "lvIdk", onclick: () => settle(false, true) }, W.idk);
  const next = h("button", { type: "button", class: "lv-go", id: "lvNext", hidden: true, onclick: () => advance() }, W.next);
  const card = h("section", { class: "lv-card lv-check", id: "lvCheck", "aria-labelledby": "lvCheckTitle", "data-lv-code": code },
    h("div", { class: "lv-head" }, title, englishSpeaker(W.game),
      h("button", { type: "button", class: "lv-close", id: "lvStop", "aria-label": W.stop, onclick: () => { stop(); drawBar(); focusChange(); } }, h("span", { "aria-hidden": "true", text: "✕" }))),
    stage, idk, next, live);
  host.textContent = "";
  host.appendChild(card);

  const sayIt = (r) => { if (r && r.say) { try { ctx.say(r.say); } catch (e) { /* no speech */ } } };
  const wordEl = (key, text, tr) => {
    const box = h("span", { class: "lv-word" }, ctx.text(key || text));
    const it = key ? ctx.get(key) : null, roman = it ? it.tr : tr;
    if (roman) box.appendChild(h("span", { class: "la-tr", text: roman }));
    if (it && it.say && !sampler.voice) box.appendChild(h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), it.say));
    return box;
  };
  function stop() {
    stopped = true; clearTimeout(timer);
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
  }
  G.cleanup = stop;

  // The answer is in: keep it, show the right one, and nothing else. A right answer moves on by itself.
  function settle(right, gaveUp) {
    if (answered || stopped || !round) return;
    answered = true;
    const r = round;
    if (right) { try { ctx.store.place(code, r.key, 2); } catch (e) { /* placing is an extra */ } }
    stepCheck(state, { key: r.key, group: r.group, kind: r.kind, right, idk: gaveUp === true });
    reveal(r, right);
    idk.hidden = true;
    if (right) timer = setTimeout(advance, ctx.reduceMotion ? 400 : 800);
    else { next.hidden = false; try { next.focus(); } catch (e) { /* ignore */ } }
  }
  function reveal(r, right) {
    if (r.mode === "choice") {
      stage.querySelectorAll("[data-lv-pick]").forEach((b) => {
        b.setAttribute("aria-disabled", "true");
        if (b.dataset.lvPick === r.answer) { b.classList.add(right ? "is-right" : "lp-glow"); b.appendChild(h("span", { class: "sr", text: " (this is the one)" })); }
        else b.classList.add("lp-faded");
      });
    } else {
      const built = stage.querySelector(".lv-built"), tiles = stage.querySelector(".lv-tiles");
      if (built) { built.textContent = ""; r.tiles.forEach((t) => built.appendChild(h("li", { lang: code, text: t }))); }
      if (tiles) tiles.hidden = true;
    }
    live.textContent = r.mode === "tiles" ? r.answerText : "";
  }
  function advance() {
    if (stopped) return;
    clearTimeout(timer);
    const r = state.done ? null : sampler.next(state.tier, state.n);
    if (!r) { stop(); G.cleanup = null; return showResult(code, said, finishCheck(ctx, said, state.answers)); }
    show(r);
  }
  function show(r) {
    round = r; answered = false;
    G.run = { state, round: r };
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    idk.hidden = false; next.hidden = true; live.textContent = "";
    stage.textContent = "";
    stage.setAttribute("data-lv-kind", r.kind); stage.setAttribute("data-lv-tier", String(state.tier)); stage.setAttribute("data-lv-round", String(state.n + 1));
    const ask = h("p", { class: "lv-ask", tabindex: "-1" }, h("span", { text: W.ask[r.kind] || "" }), englishSpeaker(W.ask[r.kind] || ""));
    const prompt = h("div", { class: "lv-prompt" });
    if (r.say) {
      const again = h("button", { type: "button", class: "la-speak lv-hear", id: "lvHear", "aria-label": "Hear it again", onclick: () => sayIt(r) });
      again.innerHTML = SPEAKER_SVG;
      prompt.appendChild(again);
    }
    if (r.picture) prompt.appendChild(ctx.picture(r.picture, 120));
    if (r.word) prompt.appendChild(wordEl(r.word));
    if (r.text) prompt.appendChild(wordEl(null, r.text.t, r.text.tr));
    stage.append(ask, prompt);
    if (r.mode === "tiles" && !r.say && r.en) stage.appendChild(h("p", { class: "lv-english", text: r.en }));
    if (r.mode === "choice") {
      const list = h("ul", { class: "lp-choices lp-n" + r.choices.length, "aria-label": "Choices" });
      for (const c of r.choices) {
        const b = h("button", { type: "button", class: "lp-choice", "data-lv-pick": c.id, onclick: () => { if (!answered) settle(c.id === r.answer, false); } });
        if (c.picture) {
          const it = ctx.get(c.picture);
          b.appendChild(ctx.picture(c.picture, 96));
          b.setAttribute("aria-label", (it && it.en) || "Picture");
        } else {
          const t = h("span", { class: "lv-choice-text" }, ctx.text(c.text));
          if (c.tr) t.appendChild(h("span", { class: "la-tr", text: c.tr }));
          b.appendChild(t);
        }
        list.appendChild(h("li", null, b));
      }
      stage.appendChild(list);
    } else {
      // Tiles are tapped in order. The first tile out of place ends the round, kindly: the answer is simply shown.
      let at = 0;
      const built = h("ol", { class: "lv-built", "aria-label": "Your answer", dir: r.letters ? "ltr" : ctx.dir });
      const tiles = h("ul", { class: "lv-tiles", "aria-label": r.letters ? "Letters" : "Words", dir: r.letters ? "ltr" : ctx.dir });
      for (const i of r.shown) {
        const b = h("button", { type: "button", class: "lv-tile", "data-lv-tile": String(i), lang: code, text: r.tiles[i] });
        b.addEventListener("click", () => {
          if (answered || b.disabled) return;
          if (r.tiles[i] !== r.tiles[at]) return settle(false, false);
          b.disabled = true; b.hidden = true;
          built.appendChild(h("li", { lang: code, text: r.tiles[at] }));
          at++;
          if (at >= r.tiles.length) settle(true, false);
          else { const more = tiles.querySelector(".lv-tile:not([hidden])"); if (more) { try { more.focus(); } catch (e) { /* ignore */ } } }
        });
        tiles.appendChild(h("li", null, b));
      }
      stage.append(built, tiles);
    }
    sayIt(r);
    try { ask.focus(); } catch (e) { /* ignore */ }
  }
  show(firstRound);
}

// The child's result: a kind line and their plant. No numbers.
function showResult(code, said, kept) {
  const host = hostEl(); if (!host) return;
  const level = (kept && kept.level) || levelOf(code) || said, W = wording(code, nameOf(code));
  G.mode = "result"; G.run = null; cover(true);
  const line = h("p", { class: "lv-resultline", id: "lvResultLine", tabindex: "-1", text: W.result[level] });
  host.textContent = "";
  host.appendChild(h("section", { class: "lv-card lv-result", id: "lvResult", "aria-labelledby": "lvResultLine", "data-lv-level": level },
    plantPicture(level, 120), h("div", { class: "lv-head" }, line, englishSpeaker(W.result[level])),
    h("button", { type: "button", class: "lv-go", id: "lvGo", onclick: () => { drawBar(); const root = rootEl(), to = document.getElementById("laLevelChange") || (root && root.querySelector("button")); if (to) { try { to.focus(); } catch (e) { /* ignore */ } } } }, W.go)));
  try { line.focus(); } catch (e) { /* ignore */ }
}

/**
 * levelRow(code, { name }) -> an element for the grown-up area: what the child chose, what the game found, the
 * word groups that seem known, and a button to play the game again. Plain words; it is a rough guide.
 */
export function levelRow(code, { name } = {}) {
  const lang = name || nameOf(code), W = wording(code, lang), lv = levelOf(code), said = saidOf(code), r = checkResult(code);
  const box = h("div", { class: "lv-grown", "data-lv-grown": code });
  box.appendChild(h("p", { class: "lv-grownhead" }, h("b", { text: `Level for ${lang}` })));
  if (!lv) box.appendChild(h("p", { text: "Not chosen yet. The question is asked the first time this language is opened." }));
  else {
    box.appendChild(h("p", { "data-lv-grown-said": said || "" }, `Your child chose: “${W.choices[said || lv]}”.`));
    if (r) {
      box.appendChild(h("p", { "data-lv-grown-level": lv }, `The level game found: “${W.choices[r.level] || W.choices[lv]}”.`));
      box.appendChild(h("p", { "data-lv-grown-groups": (r.knownGroups || []).join(",") }, (r.knownNames || []).length ? `Word groups that seem known: ${r.knownNames.join(", ")}.` : "No word group stood out as known yet."));
      box.appendChild(h("p", { text: r.readsWell ? "Reading the words went well." : "Reading the words is still new." }));
      if (r.listening === false) box.appendChild(h("p", { "data-lv-grown-nolisten": "1", text: `Listening could not be checked: this device has no ${lang} voice.` }));
      box.appendChild(h("p", { text: "This is a rough guide from a few questions, not a test result." }));
    } else box.appendChild(h("p", { "data-lv-grown-level": lv }, "The level game has not been finished yet, so the level is what was chosen."));
  }
  box.appendChild(h("button", { type: "button", class: "lv-soft", "data-lv-grown-again": code, onclick: () => openLevelCard(code) }, lv ? "Play the level game again" : "Choose a level"));
  return box;
}

/**
 * initLevelGate(): keeps the card in step with the first-version screen. language.js marks #laRoot with
 * data-ready="1" and data-lang="<code>" once its words are on screen; a language with no level then gets the card
 * before anything else. Tests of other things set window.__wfLangLevelCard = false to go straight to the words.
 */
export function initLevelGate() {
  const root = rootEl(), host = hostEl(), screen = screenEl();
  if (!root || !host || host.dataset.lvInit === "1" || typeof MutationObserver === "undefined") return;
  host.dataset.lvInit = "1";
  addStyle();
  const sync = () => {
    const want = root.dataset.ready === "1" && root.dataset.lang ? root.dataset.lang : null;
    if (want !== G.code) { G.turn++; takeDown(); G.code = want; G.mode = null; }
    else if (G.mode) return; // a card, the game or the result is on screen for this language: leave it be
    if (want && !hasLevel(want) && window.__wfLangLevelCard !== false) openLevelCard(want); else drawBar();
  };
  new MutationObserver(sync).observe(root, { attributes: true, attributeFilter: ["data-ready", "data-lang", "hidden"] });
  // Leaving the Language Animals screen stops the game where it is (every answer is already kept).
  if (screen) new MutationObserver(() => { if (screen.hidden && G.mode && G.mode !== "card") { G.turn++; drawBar(); } }).observe(screen, { attributes: true, attributeFilter: ["hidden"] });
  try { if (window.speechSynthesis && window.speechSynthesis.addEventListener) window.speechSynthesis.addEventListener("voiceschanged", refreshSpeakers); } catch (e) { /* no speech */ }
  ready.then(() => { if (St && typeof St.onChange === "function") St.onChange((c, key) => { if (c == null && key === "setting:level" && !G.mode) drawBar(); }); });
  sync();
  // For tests: what is on screen, and the round being asked (with its right answer).
  window.__wfLangLevel = () => {
    const run = G.run, r = run && run.round;
    return { code: G.code, mode: G.mode, level: G.code ? levelOf(G.code) : null, said: G.code ? saidOf(G.code) : null,
      tier: run ? run.state.tier : null, n: run ? run.state.n : 0, answers: run ? run.state.answers.map((a) => ({ ...a })) : [],
      round: r ? { mode: r.mode, kind: r.kind, key: r.key, group: r.group, answer: r.answer || null, tiles: r.tiles || null, shown: r.shown || null, choices: r.choices ? r.choices.map((c) => c.id) : null } : null };
  };
}

if (typeof document !== "undefined") {
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", initLevelGate, { once: true }); else initLevelGate();
}
