// Language Animals "plus": level 2 of a language (web/data/lang/<code>.level2.json, made from level2-template.json).
//
// Two halves:
//   1. mergeLevel2(content, doc, { units })  (pure) puts the level 2 words, groups, phrases, extra forms
//      (moreForms), animal forms (gender, object form) and facts into a copy of the level 1 pack, the one every game
//      gets as ctx.content. Rules from the template's notes: an entry or chunk marked "skip" (or left empty) is left out;
//      a level 2 id never replaces a level 1 id; words that share a picture are marked "avoid" so a matching game never
//      offers them as rival answers; "sure": false is kept on the item (the screens show the "still being checked"
//      mark) and a phrase pattern marked "sure": false is never used, as everywhere else in the app.
//   2. The sentence filler (pure): fillPhrase / candidates / sentence. It fills the level 2 phrase patterns for the
//      four "fill" kinds and refuses (returns null) whenever it cannot be sure the sentence is true and grammatical:
//        any       any allowed word, in the slot's stored form ("obj", "loc", "to", "inf", "me", "when"); never a word
//                  without that form, never a word in the phrase's "not" list; "whenwear" only pairs sensible clothes
//        live      only today's real weather or today's real day, given by the caller
//        facts     only animal + word pairs listed in "facts" (so nothing untrue is said about an animal)
//        authored  never: those patterns appear only in the written stories and conversations
//      Gender: a word with a feminine form "f" is used only when the animal's grammatical gender (animalForms "g")
//      is known; the pattern's own "f" follows the animal or the speaker as its "fFor" says.
//   3. buildLevel2Context(code, opts) (browser): the level 1 context, with level 2 merged in when the language is
//      named in data/lang/index.json "level2". A language without level 2 asks for nothing more.
// Nothing here touches storage except reading the settings the units path keeps (store.js "units", level.js "level").

const CHUNKS = ["loc", "to", "inf", "me", "when", "obj", "f"];
const NOUN_START = /^(the|a|an|some|my)\s/i;
// The level 1 groups a level 2 slot may name.
export const WHEN_WEAR = {
  iscold: ["scarf", "coat", "gloves", "winterhat", "boots"],
  issnowing: ["scarf", "coat", "gloves", "winterhat", "boots"],
  israining: ["raincoat", "boots", "leafumbrella"],
  issunny: ["sunhat"],
  ishot: ["sunhat"],
  iswindy: ["coat", "scarf"],
};
// Today's weather (the app's mood names) as the level 2 'it is ...' word, for "Today {weather}."
export const MOOD_WORD = { sunny: "issunny", cloudy: "iscloudy", rainy: "israining", snowy: "issnowing", windy: "iswindy", foggy: "isfoggy", stormy: "isstormy", hot: "ishot", cold: "iscold" };
export const DAY_WORD = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
// Which "facts" list answers which phrase slot.
const FACT_OF = { iscolour: { colour: "colours" }, animalcan: { activity: "does" }, isquality: { quality: "is" }, livesin: { home: "home" }, isat: { home: "home" }, eatsfood: { food: "eats" }, drinks: { food: "drinks" }, doesat: { action: "does", home: "home" } };

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const str = (v) => (typeof v === "string" ? v : "");

// ---------------- normalising one entry ----------------
// A chunk ({ en, t, say, tr, f, skip, sure }) or null when it is skipped or empty. Hebrew writes the feminine both as
// "f": { t, tr, say } and as flat "tf" / "trf" / "sayf": both are read.
function chunk(c) {
  if (!isObj(c) || c.skip === true || !str(c.t).trim()) return null;
  const out = { t: c.t };
  for (const k of ["en", "tr", "say"]) if (str(c[k])) out[k] = c[k];
  if (c.sure === false) out.sure = false;
  const f = isObj(c.f) ? c.f : str(c.tf) ? { t: c.tf, tr: c.trf, say: c.sayf } : null;
  if (f && f.skip !== true && str(f.t).trim()) { out.f = { t: f.t }; if (str(f.tr)) out.f.tr = f.tr; if (str(f.say)) out.f.say = f.say; }
  if (isObj(c.obj)) { const o = chunk(c.obj); if (o) out.obj = o; }
  return out;
}
function word(w) {
  if (!isObj(w) || !str(w.id) || !str(w.group)) return null;
  const base = chunk(w);
  if (!base) return null;
  const out = { id: w.id, group: w.group, en: str(w.en), icon: str(w.icon) || null, ...base, say: str(w.say) || null };
  for (const k of ["loc", "to", "inf", "me", "when"]) { const c = chunk(w[k]); if (c) out[k] = c; }
  if (Array.isArray(w.avoid)) out.avoid = w.avoid.slice();
  return out;
}
function phrase(p) {
  if (!isObj(p) || !str(p.id) || p.skip === true || !str(p.t).trim()) return null;
  const out = { ...p };
  const f = isObj(p.f) ? p.f : str(p.tf) ? { t: p.tf, tr: p.trf } : null;
  if (f && str(f.t).trim()) out.f = { t: f.t, ...(str(f.tr) ? { tr: f.tr } : {}) }; else delete out.f;
  delete out.tf; delete out.trf;
  return out;
}

/** Is this a usable level 2 file for this language? */
export function validLevel2(doc, code) {
  return isObj(doc) && doc.code === code && Number(doc.level) === 2 && Array.isArray(doc.words) && Array.isArray(doc.phrases);
}

/** unitWordIds(doc, unitIds) -> Set of every word id ("words" and "more") of those units. */
export function unitWordIds(doc, unitIds) {
  const want = new Set(unitIds || []), out = new Set();
  for (const u of (doc && Array.isArray(doc.units) ? doc.units : [])) if (u && want.has(u.id)) for (const id of [].concat(u.words || [], u.more || [])) out.add(id);
  return out;
}

/**
 * mergeLevel2(content, doc, { units }) -> a new content object (content itself is never changed).
 *   units  null: every level 2 word; an array of unit ids: only the level 2 words of those units ("words" and
 *          "more"), so a child meets level 2 as the path opens. Phrases, forms and facts are always merged.
 * content.level2 = { code, units, stories, chants, conversation, words (every usable level 2 word by id, also those
 * of units not open yet), open, dropped (ids that were left out because they clash with level 1 or repeat) }.
 */
export function mergeLevel2(content, doc, { units = null } = {}) {
  if (!isObj(content) || !Array.isArray(content.words)) return content;
  if (!isObj(doc) || !Array.isArray(doc.words)) return content;
  const l1 = new Set(content.words.map((w) => w && w.id));
  const dropped = [], all = {}, unitOf = {};
  for (const u of (Array.isArray(doc.units) ? doc.units : [])) for (const id of [].concat((u && u.words) || [], (u && u.more) || [])) if (!unitOf[id]) unitOf[id] = u.id;
  for (const raw of doc.words) {
    const w = word(raw);
    if (!w) continue;
    if (l1.has(w.id) || all[w.id]) { dropped.push(w.id); continue; }
    all[w.id] = { ...w, level: 2, unit: unitOf[w.id] || null };
  }
  const keep = units == null ? null : unitWordIds(doc, units);
  const l2words = Object.values(all).filter((w) => !keep || keep.has(w.id));

  // Level 1 words get the extra forms the level 2 file gives them (dictionary forms, where-chunks, feminine colours, objects).
  const more = isObj(doc.moreForms) ? doc.moreForms : {};
  const l1words = content.words.map((w) => {
    if (!w || !isObj(more[w.id])) return w;
    const add = {};
    for (const k of CHUNKS) {
      const c = k === "f" ? chunk({ t: "x", f: more[w.id].f }) : chunk(more[w.id][k]);
      if (k === "f") { if (c && c.f) add.f = c.f; } else if (c) add[k] = c;
    }
    return Object.keys(add).length ? { ...w, ...add } : w;
  }).filter(Boolean);

  // Same picture, never rival answers.
  const words = l1words.concat(l2words);
  const byIcon = new Map();
  for (const w of words) if (w && w.icon) { if (!byIcon.has(w.icon)) byIcon.set(w.icon, []); byIcon.get(w.icon).push(w); }
  const withAvoid = words.map((w) => {
    if (!w || !w.icon) return w;
    const mates = byIcon.get(w.icon).filter((x) => x !== w && (x.level === 2 || w.level === 2)).map((x) => x.id);
    if (!mates.length) return w;
    return { ...w, avoid: Array.from(new Set([].concat(w.avoid || [], mates))) };
  });

  const groupIds = new Set((content.groups || []).map((g) => g && g.id));
  const usedGroups = new Set(l2words.map((w) => w.group));
  const groups = (content.groups || []).slice();
  for (const g of (Array.isArray(doc.groups) ? doc.groups : [])) {
    if (!isObj(g) || !str(g.id) || groupIds.has(g.id) || !usedGroups.has(g.id)) continue;
    groupIds.add(g.id);
    groups.push({ id: g.id, en: str(g.en), t: g.skip === true ? "" : str(g.t), say: str(g.say) || null, ...(str(g.tr) ? { tr: g.tr } : {}), level: 2 });
  }

  const phraseIds = new Set((content.phrases || []).map((p) => p && p.id));
  const phrases = (content.phrases || []).slice();
  for (const raw of doc.phrases) { const p = phrase(raw); if (!p) continue; if (phraseIds.has(p.id)) { dropped.push("phrase:" + p.id); continue; } phraseIds.add(p.id); phrases.push({ ...p, level: 2 }); }

  const forms = isObj(doc.animalForms) ? doc.animalForms : {};
  const animals = {};
  for (const id of Object.keys(content.animals || {})) {
    const a = content.animals[id], f = forms[id];
    if (!isObj(f)) { animals[id] = a; continue; }
    const add = {};
    if (["m", "f", "n"].includes(f.g)) add.g = f.g;
    const o = chunk(f.obj);
    if (o) add.obj = o;
    animals[id] = { ...a, ...add };
  }

  return {
    ...content, words: withAvoid, groups, phrases, animals,
    animalForms: forms, facts: isObj(doc.facts) ? doc.facts : {},
    level2: {
      code: doc.code, units: Array.isArray(doc.units) ? doc.units : [], stories: Array.isArray(doc.stories) ? doc.stories : [],
      chants: Array.isArray(doc.chants) ? doc.chants : [], conversation: Array.isArray(doc.conversation) ? doc.conversation : [],
      groups: Array.isArray(doc.groups) ? doc.groups : [], words: all, open: units == null ? null : units.slice(), dropped,
    },
  };
}

// ---------------- the sentence filler (pure) ----------------
const slotNames = (s) => { const out = [], re = /\{(\w+)\}/g; let m; while ((m = re.exec(String(s || "")))) out.push(m[1]); return out; };
function upFirst(text, code) {
  const chars = Array.from(String(text || ""));
  const i = chars.findIndex((c) => /\p{L}/u.test(c));
  if (i < 0) return chars.join("");
  try { chars[i] = chars[i].toLocaleUpperCase(code); } catch (e) { chars[i] = chars[i].toUpperCase(); }
  return chars.join("");
}
const findPhrase = (pack, id) => ((pack && Array.isArray(pack.phrases)) ? pack.phrases.find((p) => p && p.id === id) : null) || null;
const wordById = (pack, id) => ((pack && Array.isArray(pack.words)) ? pack.words.find((w) => w && w.id === id) : null) || null;
// The language uses feminine forms / object forms at all (then a missing one is a gap, not "same as the card").
const objSeen = new WeakMap();
const usesObj = (pack) => { if (!objSeen.has(pack)) objSeen.set(pack, (pack.words || []).some((w) => w && w.obj) || Object.values(pack.animals || {}).some((a) => a && a.obj)); return objSeen.get(pack); };

/** A pattern the filler may use: level 2, not skipped, not "not sure yet", and each slot of the English once in "t" (and "f"). */
export function usablePattern(p) {
  if (!p || p.skip === true || p.sure === false || !str(p.t).trim() || !isObj(p.slots)) return false;
  const want = slotNames(p.en).sort().join(","), names = Object.keys(p.slots).sort().join(",");
  if (want !== names) return false;
  for (const t of [p.t].concat(p.f ? [p.f.t] : [])) if (slotNames(t).sort().join(",") !== want) return false;
  return true;
}

/** slotChoices(pack, phraseId, slotName) -> ids that may fill this slot in principle (before forms and facts). */
export function slotChoices(pack, phraseId, slotName) {
  const p = findPhrase(pack, phraseId), s = p && p.slots && p.slots[slotName];
  if (!s) return [];
  const not = new Set(Array.isArray(p.not) ? p.not : []);
  let ids;
  if (s.from === "animals") ids = Object.keys(pack.animals || {});
  else if (Array.isArray(s.ids)) ids = s.ids.filter((id) => !!wordById(pack, id));
  else if (Array.isArray(s.groups)) ids = (pack.words || []).filter((w) => w && s.groups.includes(w.group) && (s.only !== "nouns" || NOUN_START.test(str(w.en)))).map((w) => w.id);
  else ids = [];
  return ids.filter((id) => !not.has(id));
}

// The text of one slot value in the stored form, or null. gender: "m" | "f" | "n" | null (unknown).
function formOf(pack, item, isAnimal, form, gender) {
  if (!item) return null;
  let c;
  if (isAnimal) {
    if (form === "obj") c = item.obj || (usesObj(pack) ? null : item);
    else if (form === "t") c = item;
    else return null;
  } else if (form === "t") c = item;
  else if (form === "obj") c = item.obj || (usesObj(pack) ? null : item);
  else c = item[form] || null;
  if (!c || !str(c.t).trim() || c.skip === true) return null;
  if (c.f) {
    if (gender === "f") c = { ...c, ...c.f, en: c.en };
    else if (gender !== "m" && gender !== "n") return null; // it changes with gender and the gender is not known
  }
  return c;
}

/**
 * fillPhrase(pack, phraseId, values, { live, speaker, noAction }) -> { id, t, en, tr?, alt?, sure? } or null
 *   values   { slot: id } (a word id, or an animal id for animal slots)
 *   live     { weather, day } today's real weather word id and day word id (only these may fill "live" phrases)
 *   speaker  "m" (default) or "f": who is talking, for patterns and "me" forms that change with the speaker.
 *            The result's alt is the same sentence said by a girl when that differs.
 * Null whenever the sentence could be untrue or ungrammatical: an empty or skipped slot, a word not allowed in that
 * slot or listed in "not", a form the word does not have, a gender that is not known, a pair not in "facts", an
 * "authored" phrase, a "live" phrase with anything but today's real value.
 */
export function fillPhrase(pack, phraseId, values = {}, opts = {}) {
  const p = findPhrase(pack, phraseId);
  if (!usablePattern(p)) return null;
  const fill = p.fill || "any";
  if (fill === "authored") return null;
  const live = opts.live || {}, speaker = opts.speaker === "f" ? "f" : "m";
  const names = Object.keys(p.slots);
  const animalSlot = names.find((n) => p.slots[n].from === "animals" && n === "animal") || names.find((n) => p.slots[n].from === "animals") || null;
  const animalId = animalSlot ? values[animalSlot] : null;
  const animal = animalId ? (pack.animals || {})[animalId] : null;
  if (animalSlot && !animal) return null;
  const animalVals = names.filter((n) => p.slots[n].from === "animals").map((n) => values[n]);
  if (new Set(animalVals).size !== animalVals.length) return null; // "the frog and the frog"
  if (animal && Array.isArray(opts.noAction) && opts.noAction.includes(animalId) && (phraseId === "doesat" || phraseId === "doeswhen")) return null;
  const aGender = animal ? (["m", "f", "n"].includes(animal.g) ? animal.g : null) : null;

  // Facts: only listed pairs.
  if (fill === "facts") {
    const facts = (pack.facts || {})[animalId], need = FACT_OF[phraseId];
    if (!isObj(facts) || !need) return null;
    for (const slot of Object.keys(need)) { const list = facts[need[slot]]; if (!Array.isArray(list) || !list.includes(values[slot])) return null; }
  }
  if (fill === "live") {
    for (const n of names) { const v = values[n]; if (!v || (v !== live.weather && v !== live.day)) return null; }
  }
  if (phraseId === "whenwear") { const ok = WHEN_WEAR[values.weather]; if (!ok || !ok.includes(values.clothes)) return null; }

  // The pattern's own feminine: by the animal or by the speaker ("fFor"; with no fFor, the animal if there is one).
  const fFor = p.fFor || (animalSlot ? "animal" : "speaker");
  const patFor = (spk) => {
    if (!p.f) return { t: p.t, tr: p.tr };
    if (fFor === "animal") { if (aGender === "f") return p.f; if (aGender === "m" || aGender === "n") return { t: p.t, tr: p.tr }; return null; }
    return spk === "f" ? p.f : { t: p.t, tr: p.tr };
  };

  const build = (spk) => {
    const pat = patFor(spk);
    if (!pat || !str(pat.t).trim()) return null;
    const parts = {};
    let sure = true;
    for (const n of names) {
      const v = values[n];
      if (!v || !slotChoices(pack, phraseId, n).includes(v)) return null;
      const s = p.slots[n], isAnimal = s.from === "animals";
      const item = isAnimal ? pack.animals[v] : wordById(pack, v);
      // Who a changing word agrees with: the animal of the sentence; with no animal, only a "me" form follows the
      // speaker, and every other word keeps its plain (citation) form ('my friend', a bare colour name).
      const g = isAnimal ? "m" : animal ? aGender : (s.form === "me" ? spk : "m");
      const c = formOf(pack, item, isAnimal, s.form || "t", g);
      if (!c || !str(c.t).trim()) return null;
      if (c.sure === false || item.sure === false) sure = false;
      parts[n] = { t: c.t, tr: str(c.tr) || null, en: str(c.en) || str(item.en) };
    }
    const sub = (s, field) => String(s).replace(/\{(\w+)\}/g, (_, n) => (parts[n] ? parts[n][field] || "" : ""));
    const t = upFirst(sub(pat.t, "t").replace(/\s+/g, " ").trim(), pack.language && pack.language.code);
    const en = upFirst(sub(p.en, "en").replace(/\s+/g, " ").trim(), "en");
    if (!t || /\{|\}/.test(t) || names.some((n) => !parts[n].t.trim())) return null;
    const out = { id: phraseId, t, en };
    if (str(pat.tr) && names.every((n) => parts[n].tr)) out.tr = upFirst(sub(pat.tr, "tr").replace(/\s+/g, " ").trim(), "en");
    if (!sure) out.sure = false;
    return out;
  };
  const main = build(speaker);
  if (!main) return null;
  const other = build(speaker === "f" ? "m" : "f");
  if (other && other.t !== main.t) main.alt = other;
  return main;
}

/**
 * candidates(pack, phraseId, opts) -> every values object that fillPhrase accepts (at most opts.limit, default 400).
 * "facts" phrases walk the facts; "live" ones use only opts.live; "any" ones walk the allowed words.
 */
export function candidates(pack, phraseId, opts = {}) {
  const p = findPhrase(pack, phraseId);
  if (!usablePattern(p) || p.fill === "authored") return [];
  const limit = Math.max(1, Number(opts.limit) || 400);
  const names = Object.keys(p.slots);
  const lists = names.map((n) => slotChoices(pack, phraseId, n));
  const out = [];
  const walk = (i, acc) => {
    if (out.length >= limit) return;
    if (i === names.length) { if (fillPhrase(pack, phraseId, acc, opts)) out.push({ ...acc }); return; }
    for (const v of lists[i]) { if (names.slice(0, i).some((n) => p.slots[n].from === "animals" && acc[n] === v)) continue; acc[names[i]] = v; walk(i + 1, acc); if (out.length >= limit) return; }
    delete acc[names[i]];
  };
  if (p.fill === "facts") {
    const animalSlot = names.find((n) => p.slots[n].from === "animals");
    for (const a of lists[names.indexOf(animalSlot)] || []) {
      const facts = (pack.facts || {})[a], need = FACT_OF[phraseId] || {};
      if (!isObj(facts)) continue;
      const rest = names.filter((n) => n !== animalSlot);
      const vals = rest.map((n) => (need[n] && Array.isArray(facts[need[n]]) ? facts[need[n]] : []));
      const go = (j, acc) => {
        if (out.length >= limit) return;
        if (j === rest.length) { if (fillPhrase(pack, phraseId, acc, opts)) out.push({ ...acc }); return; }
        for (const v of vals[j]) { acc[rest[j]] = v; go(j + 1, acc); }
      };
      go(0, { [animalSlot]: a });
    }
    return out;
  }
  if (p.fill === "live") {
    const live = opts.live || {};
    const v = {};
    for (const n of names) v[n] = (p.slots[n].ids || []).includes(live.weather) ? live.weather : (p.slots[n].ids || []).includes(live.day) ? live.day : null;
    return fillPhrase(pack, phraseId, v, opts) ? [v] : [];
  }
  walk(0, {});
  return out;
}

/** sentence(pack, phraseId, rand, opts) -> one filled sentence chosen at random among the candidates, or null. */
export function sentence(pack, phraseId, rand = Math.random, opts = {}) {
  const list = candidates(pack, phraseId, opts);
  if (!list.length) return null;
  const pick = list[Math.floor((typeof rand === "function" ? rand() : Math.random()) * list.length) % list.length];
  return fillPhrase(pack, phraseId, pick, opts);
}

/** liveValues(mood, date) -> { weather, day } for today's real weather mood and date (weather null for a clear night). */
export function liveValues(mood, date) {
  const d = date instanceof Date ? date : new Date(date == null ? Date.now() : date);
  return { weather: MOOD_WORD[mood] || null, day: isNaN(d.getTime()) ? null : DAY_WORD[d.getDay()] };
}

// ---------------- loading (browser) ----------------
let listed = null;
const docCache = new Map();
async function getJSON(url) { const r = await fetch(url); if (!r.ok) throw new Error(url + ": " + r.status); return r.json(); }
/** The languages named in data/lang/index.json "level2": only those files are ever asked for. */
export function level2Codes() {
  if (!listed) listed = getJSON("data/lang/index.json").then((i) => (i && Array.isArray(i.level2) ? i.level2.map(String) : [])).catch(() => []);
  return listed;
}
/** loadLevel2(code) -> the level 2 file, or null (not listed, missing, broken or for another language). */
export async function loadLevel2(code) {
  if (!/^[a-z]{2,3}$/.test(String(code))) return null;
  if (!(await level2Codes()).includes(code)) return null;
  if (!docCache.has(code)) docCache.set(code, getJSON(`data/lang/${code}.level2.json`).then((d) => (validLevel2(d, code) ? d : null)).catch(() => null));
  return docCache.get(code);
}
/** For tests: forget what was loaded. */
export function _forget() { listed = null; docCache.clear(); }

/**
 * buildLevel2Context(code, opts) -> Promise<ctx or null>: the usual context (context.js buildContext); when the
 * language has level 2, a context made again from the merged pack, holding the level 2 words of the units that are
 * open on the path (units.js openUnits). ctx.content.level2 carries the units, stories, chants and conversation.
 */
export async function buildLevel2Context(code, opts = {}) {
  const Cx = await import("./context.js");
  const [base, doc] = await Promise.all([Cx.buildContext(code, opts), loadLevel2(code)]);
  if (!base || !doc) return base;
  let open = null;
  try { const U = await import("./units.js"); open = U.openUnits(doc, base); } catch (e) { open = []; }
  const content = mergeLevel2(base.content, doc, { units: open });
  return Cx.makeContext({ ...opts, code, content, plus: base.plus });
}
