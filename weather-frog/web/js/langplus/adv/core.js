// Language Animals, levels 3 to 6 for older learners: the pure part (docs/language-advanced-spec.md sections 2, 5, 6).
// No page, no storage, no requests: every function here can be run in a test with plain objects.
// Every input may be missing or the wrong shape; nothing here throws on bad data, it returns an empty answer instead.

export const BANDS = ["u11", "s1", "s2", "ug", "gr"];
export const OLDER = ["s1", "s2", "ug", "gr"];
// Used only when the framework file cannot be read. The framework's own lists win when it is there.
export const BAND_LEVELS = { u11: [1, 2], s1: [1, 2, 3, 4], s2: [1, 2, 3, 4, 5], ug: [1, 2, 3, 4, 5, 6], gr: [1, 2, 3, 4, 5, 6] };
export const LANG_LEVELS = { en: [3, 4, 5, 6], es: [3, 4, 5, 6], fr: [3, 4, 5, 6], pt: [3, 4, 5, 6], ru: [3, 4, 5, 6], it: [3, 4, 5, 6], he: [3, 4, 5, 6], bzj: [3, 4] };
export const VOICE_TYPES = ["dictation", "minpair", "listen", "spell"];
export const PLACEMENT = { min: 12, max: 20, hold: 4 };

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const arr = (v) => (Array.isArray(v) ? v : []);
const str = (v) => (typeof v === "string" ? v : v == null ? "" : String(v));
const cellText = (c) => (isObj(c) ? str(c.t) : str(c));

// ---------------- who sees what (section 2.1) ----------------
/**
 * offeredLevels(band, code, framework, present?) -> the level numbers to list, lowest first.
 * A level is offered only if the band and the language both list it. Under 11 (or no band) is always [1, 2].
 * Belize Kriol never goes above 4. `present` (from data/lang/index.json "levels") limits levels 3+ to files that exist.
 */
export function offeredLevels(band, code, framework, present) {
  const b = BANDS.includes(band) ? band : "u11";
  if (b === "u11") return [1, 2];
  const fb = isObj(framework) && isObj(framework.learner) ? arr(framework.learner.bands).find((x) => isObj(x) && x.id === b) : null;
  const bandList = fb && Array.isArray(fb.levels) ? fb.levels : BAND_LEVELS[b];
  const fl = isObj(framework) && isObj(framework.languages) && isObj(framework.languages[code]) ? framework.languages[code].levels : null;
  const langList = Array.isArray(fl) ? fl : LANG_LEVELS[code] || [];
  const out = [];
  for (const n0 of bandList) {
    const n = Number(n0);
    if (!Number.isInteger(n) || n < 1 || n > 6 || out.includes(n)) continue;
    if (n <= 2) { out.push(n); continue; }
    if (!langList.map(Number).includes(n)) continue;
    if (code === "bzj" && n > 4) continue;
    if (Array.isArray(present) && !present.map(Number).includes(n)) continue;
    out.push(n);
  }
  return out.sort((a, c) => a - c);
}
/** The order of the track screen: Graduate lists level 6 first, everyone else lowest first. */
export function trackOrder(band, levels) {
  const list = arr(levels).filter((n) => n >= 3).sort((a, b) => a - b);
  return band === "gr" ? list.slice().sort((a, b) => b - a) : list;
}

// ---------------- answers (section 5, framework answerRules) ----------------
/** normalise(text, code): NFC, spaces, lower case, one apostrophe and quote, no final . ! ?, per-language rules. */
export function normalise(text, code) {
  let s = str(text);
  if (code === "he") s = s.replace(/\u05BE/g, "-").replace(/\u05F3/g, "'").replace(/\u05F4/g, '"').replace(/[\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4\u05C5\u05C7]/g, "");
  if (code === "ru") s = s.normalize("NFD").replace(/[\u0300\u0301]/g, "").normalize("NFC").replace(/ё/g, "е").replace(/Ё/g, "Е");
  s = s.normalize("NFC")
    .replace(/[\u2018\u2019\u201A\u201B\u02BC\u0060\u00B4\u2032]/g, "'")
    .replace(/[\u201C\u201D\u201E\u201F\u00AB\u00BB\u2033]/g, '"')
    .replace(/[\u2010\u2011]/g, "-")
    .replace(/\u00A0/g, " ");
  if (code === "es") s = s.replace(/[¿¡]/g, "");
  s = s.replace(/\s+/g, " ").trim().toLowerCase();
  s = s.replace(/[\s.!?…]+$/u, "").trim();
  return s;
}
/** A looser key for sentences: commas, colons, brackets and quotation marks do not decide an answer. */
export function loose(text, code) {
  return normalise(text, code).replace(/[,;:"()«»\[\]]/g, " ").replace(/\s+[-–—]\s+/g, " ").replace(/\s+/g, " ").trim();
}
/** Accents taken off (Russian й and Hebrew letters are kept as they are). */
export function stripAccents(text, code) {
  const s = str(text).normalize("NFD");
  const out = code === "ru" ? s.replace(/[\u0300-\u0305\u0307-\u036f]/g, "") : s.replace(/[\u0300-\u036f]/g, "");
  return out.normalize("NFC");
}
/** For searching: normalised, accents off, light punctuation off. */
export function fold(text, code) { return stripAccents(loose(text, code), code); }

// The accepted texts for one gap or answer: a list, and each entry may hold alternatives split by " / ".
function variants(list) {
  const out = [];
  for (const a of arr(list)) for (const part of str(a).split(/\s+\/\s+|\//)) { const p = part.trim(); if (p && !out.includes(p)) out.push(p); }
  return out;
}
// "right", "helped" (accents only) or null, for one typed text against accepted texts.
function matchOne(given, accepted, code) {
  const g = loose(given, code);
  if (!g) return null;
  for (const a of accepted) if (loose(a, code) === g) return { result: "right", hit: a };
  const ga = stripAccents(g, code);
  for (const a of accepted) if (stripAccents(loose(a, code), code) === ga) return { result: "helped", hit: a };
  return null;
}
/** Where two texts first part company (for dictation): index in the normalised texts and the two pieces from there. */
export function firstDifference(given, want, code) {
  const a = normalise(given, code), b = normalise(want, code);
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  if (i === a.length && i === b.length) return null;
  return { at: i, got: a.slice(i, i + 12), want: b.slice(i, i + 12) };
}
const ACCENT_NOTE = "Check the accents.";

/**
 * checkAnswer(drill, given, code) -> { result: "right" | "helped" | "wrong" | "judge", show, note, diff? }
 * `given` is a string for typed answers, a list of strings for gaps and hidden cells, a list of indexes for
 * reorder, a list of [left, right] pairs for match, an option index for listen, "a" or "b" for minpair.
 * "judge" means the app does not know the answer: show the accepted ones and let the learner decide.
 */
export function checkAnswer(drill, given, code) {
  const d = isObj(drill) ? drill : {};
  const type = str(d.type);
  const none = { result: "wrong", show: "", note: "" };
  switch (type) {
    case "cloze":
    case "table":
    case "forms": {
      const gaps = arr(d.answers).map((g) => variants(Array.isArray(g) ? g : [g]));
      const list = Array.isArray(given) ? given : [given];
      if (!gaps.length) return none;
      let worst = "right";
      for (let i = 0; i < gaps.length; i++) {
        const m = matchOne(list[i], gaps[i], code);
        if (!m) { worst = "wrong"; break; }
        if (m.result === "helped") worst = "helped";
      }
      const show = type === "cloze" ? fillGaps(d.t, gaps.map((g) => g[0] || "")) : gaps.map((g) => g[0] || "").join(", ");
      return { result: worst, show, note: worst === "helped" ? ACCENT_NOTE : "" };
    }
    case "translate":
    case "rephrase":
    case "transform": {
      const accept = variantsKeepSlash(d.accept);
      const show = accept.join("\n");
      const m = matchOne(given, accept, code);
      if (m) return { result: m.result, show: m.hit, note: m.result === "helped" ? ACCENT_NOTE : "" };
      for (const n of arr(d.near)) {
        if (!isObj(n)) continue;
        const mn = matchOne(given, [str(n.t)], code);
        if (mn) return { result: "helped", show: accept[0] || "", note: isObj(n.note) ? str(n.note.en) : str(n.note) };
      }
      if (!loose(given, code)) return { result: "wrong", show, note: "" };
      return { result: "judge", show, note: "" };
    }
    case "fix": {
      const accept = variantsKeepSlash(d.accept);
      const m = matchOne(given, accept, code);
      const why = isObj(d.why) ? str(d.why.en) : str(d.why);
      if (m) return { result: m.result, show: m.hit, note: m.result === "helped" ? ACCENT_NOTE : why };
      return { result: "wrong", show: accept[0] || "", note: why };
    }
    case "dictation":
    case "lookcover": {
      const want = str(d.t);
      const accept = [want, ...variantsKeepSlash(d.accept)].filter(Boolean);
      const m = matchOne(given, accept, code);
      if (m) return { result: m.result, show: want, note: m.result === "helped" ? ACCENT_NOTE : "" };
      return { result: "wrong", show: want, note: "", diff: firstDifference(given, want, code) };
    }
    case "spell": {
      const want = str(d.t || d.answer);
      const ok = str(given).normalize("NFC").trim() === want.normalize("NFC").trim();
      return { result: ok ? "right" : "wrong", show: want, note: str(d.tricky) };
    }
    case "reorder": {
      const tokens = arr(d.tokens).map(str);
      const picked = arr(given).map(Number);
      const text = (idx) => idx.map((i) => tokens[i]).join(" ");
      const acc = arr(d.accept).filter(Array.isArray);
      const ok = picked.length === tokens.length && acc.some((a) => loose(text(a), code) === loose(text(picked), code));
      return { result: ok ? "right" : "wrong", show: acc.length ? text(acc[0]) : "", note: "" };
    }
    case "match": {
      const pairs = arr(d.pairs).filter((p) => Array.isArray(p) && p.length >= 2);
      const got = new Map();
      for (const p of arr(given)) if (Array.isArray(p)) got.set(normalise(p[0], code), normalise(p[1], code));
      const missed = pairs.filter((p) => got.get(normalise(p[0], code)) !== normalise(p[1], code));
      return { result: pairs.length && !missed.length ? "right" : "wrong", show: pairs.map((p) => `${p[0]} — ${p[1]}`).join("\n"), note: "", missed: missed.map((p) => p[0]) };
    }
    case "listen":
    case "choice": {
      const ok = Number(given) === Number(d.answer) && given !== "" && given != null;
      const opt = arr(d.options)[Number(d.answer)];
      return { result: ok ? "right" : "wrong", show: str(opt), note: "" };
    }
    case "minpair": {
      const spoken = d.spoken === "b" ? "b" : "a";
      const ok = given === spoken;
      const it = isObj(d[spoken]) ? d[spoken] : {};
      return { result: ok ? "right" : "wrong", show: str(it.t), note: str(it.en) };
    }
    default:
      return none;
  }
}
function variantsKeepSlash(list) { return arr(list).map(str).map((s) => s.trim()).filter((s, i, a) => s && a.indexOf(s) === i); }
/** The sentence of a cloze with its gaps filled. */
export function fillGaps(t, fills) {
  let i = 0;
  return str(t).replace(/_{2,}/g, () => { const f = fills[i++]; return f == null ? "___" : f; });
}
/** How many gaps a cloze sentence has (at least one when it has answers). */
export const gapCount = (d) => Math.max((str(d && d.t).match(/_{2,}/g) || []).length, arr(d && d.answers).length ? 1 : 0);

/** The reader's questions: choice, truefalse, order, short. */
export function checkQuestion(q, given, code) {
  const x = isObj(q) ? q : {};
  if (x.type === "choice") return checkAnswer({ type: "choice", options: x.options, answer: x.answer }, given, code);
  if (x.type === "truefalse") { const ok = given === x.answer || String(given) === String(x.answer); return { result: ok ? "right" : "wrong", show: x.answer === true ? "True" : "False", note: "" }; }
  if (x.type === "order") {
    const want = arr(x.answer).map(Number), got = arr(given).map(Number);
    const ok = want.length > 0 && want.length === got.length && want.every((v, i) => v === got[i]);
    return { result: ok ? "right" : "wrong", show: want.map((i) => str(arr(x.options)[i])).join(" → "), note: "" };
  }
  if (x.type === "short") {
    const acc = variantsKeepSlash(x.answer);
    const m = matchOne(given, acc, code);
    if (m) return { result: m.result, show: m.hit, note: m.result === "helped" ? ACCENT_NOTE : "" };
    if (!loose(given, code)) return { result: "wrong", show: acc.join(" / "), note: "" };
    return { result: "judge", show: acc.join("\n"), note: "" };
  }
  return { result: "wrong", show: "", note: "" };
}

// ---------------- generated drills ----------------
// A small, repeatable random source for tests: rng = seeded(7).
export function seeded(seed = 1) { let s = Math.abs(Math.floor(seed)) % 2147483647 || 1; return () => { s = (s * 16807) % 2147483647; return (s - 1) / 2147483646; }; }
function shuffle(list, rng) { const a = list.slice(); for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rng() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; } return a; }
const EMPTY_CELL = /^\s*(|[-–—…]|n\/a)\s*$/i;

/**
 * tableDrills(grammarEntry, count, rng, hideCount?) -> up to `count` drills, each hiding `hideCount` cells (4 by
 * default) of the entry's table. Shape: { type: "table", id, grammar, g, table, hide: [[row, col]], answers: [[text]] }.
 */
export function tableDrills(entry, count = 1, rng = Math.random, hideCount = 4, idBase) {
  const g = isObj(entry) ? entry : {};
  const t = isObj(g.table) ? g.table : null;
  if (!t) return [];
  const cells = [];
  arr(t.rows).forEach((r, ri) => arr(isObj(r) ? r.cells : null).forEach((c, ci) => { const v = cellText(c); if (!EMPTY_CELL.test(v)) cells.push([ri, ci]); }));
  if (!cells.length) return [];
  const n = Math.max(1, Math.min(Math.floor(hideCount) || 4, cells.length));
  const out = [];
  for (let k = 0; k < Math.max(0, Math.floor(count)); k++) {
    const hide = shuffle(cells, rng).slice(0, n).sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    out.push({ type: "table", id: `${idBase || str(g.id) + "-tab"}-${k + 1}`, grammar: str(g.id), g: str(g.id), table: t, title: g.title,
      hide, answers: hide.map(([r, c]) => [cellText(t.rows[r].cells[c])]) });
  }
  return out;
}

const NOT_ASKED = ["g", "anim", "asp", "pair", "root", "binyan", "family", "syll", "tricky", "noun", "cs", "cpl"];
const TENSE = { pres: "present", pret: "preterite (simple past)", impf: "imperfect", fut: "future", subj: "present subjunctive", subjfut: "future subjunctive", past: "past", imp: "imperative", short: "short form" };
const PERSON = { "1s": "I", "2s": "you, one person", "3s": "he or she", "1p": "we", "2p": "you, more than one", "3p": "they",
  ms: "masculine singular", fs: "feminine singular", mp: "masculine plural", fp: "feminine plural", "3ms": "he", "3fs": "she", m: "masculine", f: "feminine", n: "neuter", p: "plural" };
const CASE = { nom: "nominative", gen: "genitive", dat: "dative", acc: "accusative", ins: "instrumental", pre: "prepositional" };
const SIMPLE = { inf: "infinitive", pl: "plural", f: "feminine", fpl: "feminine plural", comp: "comparative", sup: "superlative", ger: "gerund", pp: "past participle", ppr: "present participle",
  aux: "helping verb (avoir or être)", "3s": "he/she/it form", past: "simple past", ing: "-ing form", mp: "masculine plural", fp: "feminine plural", m: "masculine", n: "neuter", p: "plural" };
/** A plain English name for a key of words[].forms ("pres.1s" -> "present, I"). */
export function formLabel(key, code) {
  const k = str(key);
  if (code === "it" && k === "aux") return "helping verb (avere or essere)";
  if (SIMPLE[k] && !k.includes(".")) return SIMPLE[k];
  const [a, b] = k.split(".");
  if (CASE[a]) return `${CASE[a]} ${b === "p" ? "plural" : "singular"}`;
  if (TENSE[a]) return b ? `${TENSE[a]}, ${PERSON[b] || b}` : TENSE[a];
  return k;
}
/** The form keys a language allows for a part of speech (framework formKeys), or null when unknown (then any key goes). */
function allowedKeys(framework, code, pos) {
  const fk = isObj(framework) && isObj(framework.formKeys) ? framework.formKeys : null;
  if (!fk) return null;
  const lang = isObj(fk[code]) ? fk[code] : {}, all = isObj(fk.all) ? fk.all : {};
  return [...arr(lang[pos]), ...arr(lang.any), ...arr(all[pos])];
}
/**
 * formDrills(word, code, framework, level?) -> one drill per askable form of a word:
 * { type: "forms", id, word, key, label, prompt, en, answers: [[form]] }.
 */
export function formDrills(word, code, framework, level) {
  const w = isObj(word) ? word : {};
  if (!isObj(w.forms) || !str(w.t)) return [];
  const ok = allowedKeys(framework, code, str(w.pos));
  const out = [];
  for (const key of Object.keys(w.forms)) {
    const v = w.forms[key];
    if (NOT_ASKED.includes(key) || typeof v !== "string" || !v.trim() || EMPTY_CELL.test(v)) continue;
    if (ok && ok.length && !ok.includes(key)) continue;
    out.push({ type: "forms", id: `${str(w.id)}-f-${key}`, word: str(w.id), w: str(w.id), key, label: formLabel(key, code), prompt: str(w.t), tr: str(w.tr), en: str(w.en),
      answers: [variants([v])], level: level || null });
  }
  return out;
}

/**
 * buildSet(unit, { size, kinds, hasVoice, rng, code, framework, level }) -> a mixed set of drills ready to show.
 * Authored "table" and "forms" entries become real items; voice types are swapped for their fallbacks when there
 * is no voice (dictation and spell -> lookcover, listen -> shown as text, minpair -> left out); "translate" is not
 * used for English. When the unit has too few drills, table and form drills are made from its grammar and words.
 */
export function buildSet(unit, opts = {}) {
  const u = isObj(unit) ? unit : {};
  const { size = 10, kinds = null, hasVoice = false, rng = Math.random, code = "", framework = null, level = null } = opts;
  const voice = hasVoice === true && code !== "bzj";
  const grammar = arr(u.grammar).filter(isObj), words = arr(u.words).filter(isObj);
  const gById = new Map(grammar.map((g) => [str(g.id), g])), wById = new Map(words.map((w) => [str(w.id), w]));
  const want = Array.isArray(kinds) && kinds.length ? kinds : null;
  const items = [];
  for (const d0 of arr(u.drills)) {
    if (!isObj(d0)) continue;
    let d = { ...d0 };
    if (d.type === "translate" && code === "en") continue;
    if (d.type === "table") {
      const g = gById.get(str(d.grammar));
      const list = tableDrills(g, 1, rng, Array.isArray(d.hide) ? d.hide.length : d.hideCount || 4, str(d.id) || undefined);
      if (!list.length) continue;
      d = { ...list[0], id: str(d.id) || list[0].id };
      if (Array.isArray(d0.hide) && d0.hide.length && g && isObj(g.table)) {
        const t = g.table, hide = d0.hide.filter((p) => Array.isArray(p) && t.rows[p[0]] && arr(t.rows[p[0]].cells)[p[1]] != null);
        if (hide.length) { d.hide = hide; d.answers = hide.map(([r, c]) => [cellText(t.rows[r].cells[c])]); }
      }
    } else if (d.type === "forms") {
      const w = wById.get(str(d.word));
      let list = formDrills(w, code, null, level);
      if (Array.isArray(d.ask) && d.ask.length) list = list.filter((x) => d.ask.includes(x.key));
      if (!list.length) continue;
      d = { ...list[Math.floor(rng() * list.length)], id: str(d0.id) || list[0].id };
    } else if (d.type === "dictation" && !voice) d = { ...d, type: "lookcover", from: "dictation" };
    else if (d.type === "spell" && !voice) {
      const w = wById.get(str(d.word));
      if (!w && !d.t) continue;
      d = { ...d, type: "lookcover", from: "spell", t: str(d.t || (w && w.t)) };
    } else if (d.type === "spell") {
      const w = wById.get(str(d.word));
      if (!w && !d.t) continue;
      d = { ...d, t: str(d.t || w.t), tricky: w && isObj(w.forms) ? str(w.forms.tricky) : "" };
    } else if (d.type === "listen" && !voice) d = { ...d, asText: true };
    else if (d.type === "minpair") { if (!voice) continue; d = { ...d, spoken: rng() < 0.5 ? "a" : "b" }; }
    if (want && !want.includes(d.type) && !want.includes(d0.type)) continue;
    if (!usable(d)) continue;
    items.push(d);
  }
  // Too few: make more from the unit's tables and word forms.
  if (items.length < size && (!want || want.includes("table") || want.includes("forms"))) {
    const extra = [];
    if (!want || want.includes("table")) for (const g of grammar) extra.push(...tableDrills(g, 1, rng));
    if (!want || want.includes("forms")) for (const w of words) { const f = formDrills(w, code, framework, level); if (f.length) extra.push(f[Math.floor(rng() * f.length)]); }
    for (const x of shuffle(extra, rng)) { if (items.length >= size * 2) break; if (!items.some((y) => y.id === x.id)) items.push(x); }
  }
  // A mix: take the kinds in turn, each kind shuffled.
  const byType = new Map();
  for (const d of shuffle(items, rng)) { if (!byType.has(d.type)) byType.set(d.type, []); byType.get(d.type).push(d); }
  const order = shuffle(Array.from(byType.keys()), rng), out = [];
  while (out.length < size && order.some((t) => byType.get(t).length)) for (const t of order) { const l = byType.get(t); if (l.length && out.length < size) out.push(l.shift()); }
  return out;
}
/** A drill the engine can show: it has what its type needs. */
export function usable(d) {
  if (!isObj(d)) return false;
  switch (d.type) {
    case "cloze": return !!str(d.t) && arr(d.answers).length > 0;
    case "reorder": return arr(d.tokens).length > 1 && arr(d.accept).some((a) => Array.isArray(a) && a.length === d.tokens.length);
    case "match": return arr(d.pairs).filter((p) => Array.isArray(p) && p.length >= 2).length >= 2;
    case "table": return isObj(d.table) && arr(d.hide).length > 0;
    case "forms": return !!str(d.prompt) && arr(d.answers).length > 0;
    case "translate": case "rephrase": case "transform": return !!str(d.prompt) && arr(d.accept).length > 0;
    case "fix": return !!str(d.t) && arr(d.accept).length > 0;
    case "dictation": case "lookcover": case "spell": return !!str(d.t);
    case "minpair": return isObj(d.a) && isObj(d.b) && !!str(d.a.t) && !!str(d.b.t);
    case "listen": return !!str(d.t) && arr(d.options).length > 1 && Number.isInteger(Number(d.answer));
    default: return false;
  }
}

// ---------------- the reader's tap-to-gloss ----------------
const ARTICLES = {
  es: ["el", "la", "los", "las", "un", "una", "unos", "unas"], fr: ["le", "la", "les", "l'", "un", "une", "des", "se", "s'"], it: ["il", "lo", "la", "i", "gli", "le", "l'", "un", "uno", "una", "un'"],
  pt: ["o", "a", "os", "as", "um", "uma"], en: ["the", "a", "an", "to"], bzj: ["di", "wahn"], ru: [], he: [],
};
const HE_PREFIX = /^[והבלמשכ]/;
/** The keys a word is found under: its text and each form, lower-cased, with and without a leading article. */
export function lookupKeys(text, code) {
  const out = [];
  for (const piece of str(text).split(/\s*\/\s*|\s*;\s*/)) {
    const k = normalise(piece.replace(/\s*\(.*?\)\s*/g, " "), code);
    if (!k) continue;
    out.push(k);
    for (const a of ARTICLES[code] || []) {
      if (a.endsWith("'") && k.startsWith(a)) out.push(k.slice(a.length));
      else if (k.startsWith(a + " ")) out.push(k.slice(a.length + 1));
    }
    if (code === "he" && k.startsWith("ה") && k.length > 2) out.push(k.slice(1));
  }
  return Array.from(new Set(out));
}
/**
 * wordIndex(levelFiles) -> Map(key -> [{ word, level, form? }]). levelFiles is a list of level documents: level 3 to 6
 * files (units[].words and core[]) and level 1 and 2 files (words[]). Each document's `code` (or `language.code`) is used.
 */
export function wordIndex(levelFiles) {
  const map = new Map();
  const add = (key, entry) => { if (!key) return; if (!map.has(key)) map.set(key, []); const l = map.get(key); if (!l.some((x) => x.word === entry.word && x.level === entry.level)) l.push(entry); };
  for (const doc of arr(levelFiles)) {
    if (!isObj(doc)) continue;
    const code = str(doc.code || (isObj(doc.language) && doc.language.code));
    const level = Number(doc.level) || (Array.isArray(doc.units) ? 0 : 1);
    const words = [...arr(doc.words), ...arr(doc.core)];
    for (const u of arr(doc.units)) if (isObj(u)) words.push(...arr(u.words));
    for (const w of words) {
      if (!isObj(w) || !str(w.t)) continue;
      for (const k of lookupKeys(w.t, code)) add(k, { word: w, level });
      if (isObj(w.forms)) for (const f of Object.keys(w.forms)) {
        if (NOT_ASKED.includes(f) || typeof w.forms[f] !== "string") continue;
        for (const k of lookupKeys(w.forms[f], code)) add(k, { word: w, level, form: f });
      }
    }
  }
  return map;
}
const TOKEN = /[\p{L}\p{M}\p{N}]+(?:['’\-־][\p{L}\p{M}\p{N}]+)*/gu;
/** The words of a paragraph with where each starts and ends. */
export function tokens(paragraph) {
  const out = [], s = str(paragraph);
  let m;
  TOKEN.lastIndex = 0;
  while ((m = TOKEN.exec(s))) out.push({ text: m[0], start: m.index, end: m.index + m[0].length });
  return out;
}
/**
 * glossAt(text, paragraph, offset, index, code?) -> what to show for a tap at `offset` in body[paragraph]:
 * { from: "gloss", a, en, w, n, start, end } for the longest gloss entry covering the place, else
 * { from: "words", word, level, form, start, end } from the word index, else null.
 */
export function glossAt(text, paragraph, offset, index, code) {
  const t = isObj(text) ? text : {};
  const body = str(arr(t.body)[paragraph]);
  if (!body) return null;
  const lang = code || str(t.code);
  const at = Math.max(0, Math.min(body.length - 1, Math.floor(Number(offset) || 0)));
  const low = body.toLowerCase();
  let best = null;
  for (const g of arr(t.gloss)) {
    if (!isObj(g) || !str(g.a)) continue;
    const a = str(g.a).toLowerCase();
    let from = low.indexOf(a);
    while (from >= 0) {
      const end = from + a.length;
      if (from <= at && at < end && (!best || a.length > best.end - best.start)) best = { from: "gloss", a: str(g.a), en: str(g.en), w: str(g.w), n: isObj(g.n) ? str(g.n.en) : str(g.n), start: from, end };
      from = low.indexOf(a, from + 1);
    }
  }
  if (best) return best;
  if (!(index instanceof Map)) return null;
  const toks = tokens(body);
  const i = toks.findIndex((k) => k.start <= at && at < k.end);
  if (i < 0) return null;
  // Longest run first: three words, then two, then the word alone (each run must hold the tapped word).
  for (let len = 3; len >= 1; len--) {
    for (let s = Math.max(0, i - len + 1); s <= i && s + len <= toks.length; s++) {
      const run = toks.slice(s, s + len), phrase = body.slice(run[0].start, run[len - 1].end);
      const hit = findWord(phrase, index, lang);
      if (hit) return { from: "words", word: hit.word, level: hit.level, form: hit.form || null, start: run[0].start, end: run[len - 1].end };
    }
  }
  return null;
}
function findWord(phrase, index, code) {
  const tries = [normalise(phrase, code)];
  if (code === "he") {
    let k = tries[0];
    for (let n = 0; n < 2 && HE_PREFIX.test(k) && k.length > 2; n++) { k = k.slice(1); tries.push(k); }
  }
  if (code === "ru") tries.push(tries[0].replace(/ё/g, "е"));
  for (const k of tries) { const l = index.get(k); if (l && l.length) return l.slice().sort((a, b) => b.level - a.level)[0]; }
  // Accents typed differently in the text and the word list: a last, accent-blind look.
  const bare = stripAccents(tries[0], code);
  if (bare !== tries[0]) { const l = index.get(bare); if (l && l.length) return l[0]; }
  return null;
}

// ---------------- the grammar reference ----------------
const textsOf = (o) => (isObj(o) ? [str(o.en), str(o.t), str(o.tr)] : [str(o)]);
/**
 * searchGrammar(levelFiles, framework, query, code?) -> [{ level, id, unit, entry, plan, where, score }], lowest level
 * first, best match first inside a level. Accents and case are ignored. `entry` is the level file's full point
 * (null when that level is not loaded: then `plan` is the framework's line for it). An empty query lists every point.
 */
export function searchGrammar(levelFiles, framework, query, code) {
  const lang = code || str((arr(levelFiles).find((d) => isObj(d) && d.code) || {}).code);
  const q = fold(query, lang);
  const words = q ? q.split(" ").filter(Boolean) : [];
  const out = new Map();
  const hit = (level, id, unit, entry, plan, fields) => {
    const key = level + ":" + id;
    let best = null, score = 0;
    if (!words.length) { best = "all"; score = 1; }
    else for (const [where, list, weight] of fields) {
      const hay = fold(list.join(" "), lang);
      if (words.every((w) => hay.includes(w))) { const s = weight + (hay.includes(q) ? 1 : 0); if (s > score) { score = s; best = where; } }
    }
    if (!best) return;
    const prev = out.get(key);
    if (!prev || score > prev.score) out.set(key, { level, id, unit: unit || (prev && prev.unit) || null, entry: entry || (prev && prev.entry) || null, plan: plan || (prev && prev.plan) || null, where: best, score });
    else { if (entry && !prev.entry) prev.entry = entry; if (unit && !prev.unit) prev.unit = unit; }
  };
  for (const L of isObj(framework) ? arr(framework.levels) : []) {
    if (!isObj(L)) continue;
    for (const g of arr(L.grammar)) {
      if (!isObj(g) || !str(g.id)) continue;
      const note = isObj(g.notes) ? str(g.notes[lang]) : "";
      const unit = (arr(L.units).find((u) => isObj(u) && arr(u.grammar).includes(g.id)) || {}).id || null;
      hit(Number(L.level), str(g.id), unit, null, { en: str(g.en), note }, [["title", [str(g.en)], 3], ["explain", [note], 1]]);
    }
  }
  for (const doc of arr(levelFiles)) {
    if (!isObj(doc)) continue;
    const level = Number(doc.level);
    for (const u of arr(doc.units)) {
      if (!isObj(u)) continue;
      for (const g of arr(u.grammar)) {
        if (!isObj(g) || !str(g.id)) continue;
        const t = isObj(g.table) ? g.table : {};
        const cells = [];
        for (const r of arr(t.rows)) if (isObj(r)) { cells.push(str(r.h)); for (const c of arr(r.cells)) cells.push(...textsOf(c)); }
        hit(level, str(g.id), str(u.id), g, null, [
          ["title", textsOf(g.title), 3], ["explain", textsOf(g.explain), 1],
          ["table", [...textsOf(t.caption), ...arr(t.cols).map(str), ...cells], 2],
          ["example", arr(g.examples).flatMap((e) => textsOf(e)), 2],
        ]);
      }
    }
  }
  return Array.from(out.values()).sort((a, b) => a.level - b.level || b.score - a.score);
}

// ---------------- the writing desk's mirror ----------------
const SENTENCE_END = /[.!?…。]+["'”»)]*\s+|\n+/u;
/** Words in a text (letters and numbers, with inner apostrophes and hyphens). */
export const wordsIn = (text) => tokens(text).map((t) => t.text);
/**
 * mirror(draft, writing, code) -> { count, min, max, place: "under" | "within" | "over" | null, used: [..],
 * longest: [{ text, words }] (three), repeats: [{ word, n }] (four times or more) }. It never judges.
 */
export function mirror(draft, writing, code) {
  const w = isObj(writing) ? writing : {};
  const text = str(draft);
  const words = wordsIn(text), count = words.length;
  const range = Array.isArray(w.words) && w.words.length >= 2 ? w.words.map(Number) : null;
  const min = range && Number.isFinite(range[0]) ? range[0] : null, max = range && Number.isFinite(range[1]) ? range[1] : null;
  const place = min == null || max == null ? null : count < min ? "under" : count > max ? "over" : "within";
  const flat = " " + fold(text.replace(/[^\p{L}\p{M}\p{N}'’\-־\s]/gu, " "), code) + " ";
  const look = isObj(w.look) ? w.look : {};
  const used = [];
  for (const x of [...arr(look.words), ...arr(look.connectors)]) {
    const k = fold(str(x).replace(/[^\p{L}\p{M}\p{N}'’\-־\s]/gu, " "), code);
    if (k && flat.includes(" " + k + " ") && !used.includes(str(x))) used.push(str(x));
  }
  const sentences = text.split(SENTENCE_END).map((s) => s.trim()).filter(Boolean).map((s) => ({ text: s, words: wordsIn(s).length }));
  const longest = sentences.slice().sort((a, b) => b.words - a.words).slice(0, 3).filter((s) => s.words > 0);
  const counts = new Map();
  for (const x of words) { const k = fold(x, code); if (k.length < 3) continue; counts.set(k, (counts.get(k) || 0) + 1); }
  const repeats = Array.from(counts.entries()).filter(([, n]) => n >= 4).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([word, n]) => ({ word, n }));
  return { count, min, max, place, used, longest, repeats, sentences: sentences.length };
}

// ---------------- the level check (section 2.2) ----------------
/** newPlacement(start, levels): levels are the offered study levels (3 and up); 2 stands for "levels 1 and 2". */
export function newPlacement(start, levels) {
  const list = Array.from(new Set([2, ...arr(levels).map(Number).filter((n) => n >= 3 && n <= 6)])).sort((a, b) => a - b);
  const s = list.includes(Number(start)) ? Number(start) : list[list.length > 1 ? 1 : 0];
  return { level: s, start: s, levels: list, n: 0, runRight: 0, runWrong: 0, held: 0, done: s === 2, log: [] };
}
/** stepPlacement(state, right): two right in a row move up a level, two misses move down; returns the state. */
export function stepPlacement(state, right) {
  const st = state;
  if (!isObj(st) || st.done) return st;
  st.n++;
  st.log.push({ level: st.level, right: right === true });
  if (right === true) { st.runRight++; st.runWrong = 0; } else { st.runWrong++; st.runRight = 0; }
  const i = st.levels.indexOf(st.level);
  if (st.runRight >= 2 && i < st.levels.length - 1) { st.level = st.levels[i + 1]; st.runRight = 0; st.held = 0; }
  else if (st.runWrong >= 2 && i > 0) { st.level = st.levels[i - 1]; st.runWrong = 0; st.held = 0; }
  else st.held++;
  if (st.level === 2 || st.n >= PLACEMENT.max || (st.n >= PLACEMENT.min && st.held >= PLACEMENT.hold)) st.done = true;
  return st;
}
/** placementResult(state) -> { level, line }: one plain line, no score. */
export function placementResult(state) {
  const level = isObj(state) ? Number(state.level) || 2 : 2;
  return { level, line: level <= 2 ? "Levels 1 and 2 look like a good place to start" : `Level ${level} looks like a good place to start` };
}

// ---------------- the loader's checks ----------------
/**
 * checkLevelFile(doc, code, n, framework) -> { ok, why }. What the loader insists on: version 1, the right level
 * and language, exactly ten units with the ids l<N>u01..l<N>u10 in order (and in the framework's order), and in Kriol
 * no level above 4 and no drill that needs a voice.
 */
export function checkLevelFile(doc, code, n, framework) {
  const no = (why) => ({ ok: false, why });
  if (!isObj(doc)) return no("not an object");
  if (doc.version !== 1) return no("version");
  if (Number(doc.level) !== Number(n)) return no("level");
  if (str(doc.code) !== str(code)) return no("code");
  if (code === "bzj" && Number(n) > 4) return no("Kriol stops at level 4");
  const units = arr(doc.units);
  if (units.length !== 10) return no("ten units");
  const plan = isObj(framework) ? arr(framework.levels).find((L) => isObj(L) && Number(L.level) === Number(n)) : null;
  const planIds = plan ? arr(plan.units).map((u) => isObj(u) && u.id) : null;
  for (let i = 0; i < 10; i++) {
    const u = units[i], id = `l${n}u${String(i + 1).padStart(2, "0")}`;
    if (!isObj(u) || u.id !== id) return no("unit " + id);
    if (planIds && planIds.length === 10 && planIds[i] !== id) return no("framework order");
    for (const f of ["words", "texts", "drills", "writing", "grammar"]) if (u[f] != null && !Array.isArray(u[f])) return no(id + " " + f);
    if (code === "bzj" && arr(u.drills).some((d) => isObj(d) && VOICE_TYPES.includes(d.type))) return no("voice drill in Kriol");
  }
  return { ok: true, why: "" };
}
