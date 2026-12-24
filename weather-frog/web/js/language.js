// Language Animals: learn words in another language with the app's own animals.
// Everything comes from data/lang/<code>.json (one file per language, listed in data/lang/index.json). A language whose
// file is missing or broken is simply not offered. Nothing leaves the device: the only requests are for those files,
// speech uses the browser's own voices, and "My words" is kept in this browser's storage.
//
// Four parts: Today (today's weather and animals in the language), Word cards (tap to flip), Match it (a gentle game
// with no score, no timer and no way to fail) and My words (what the child has heard or flipped, per language).
import { S, currentWeather } from "./state.js";
import { $, esc, store } from "./util.js";
import { animalById, dayPlan, todayNumber, restCell, spriteStyle, rng } from "./animals.js";
import { moodFor, nowOf } from "./brain.js";
import { artStyle } from "./artstyles.js";
import "./speak.js"; // draws the grown-up "speaking" switch in Settings
import { draw as drawPic, has as hasPic } from "./langpics.js"; // the weather signs and word pictures, drawn in code
import { showQuizStage, quizStage } from "./langplus/stage.js"; // Match it: a strip of the animated scene; right answers make the animals do things
import { notCheckedHTML, unsureMark } from "./language-honesty.js"; // "not yet checked by speakers" line, dotted mark on unsure words
import { NAMES, VOICES, isRTL, isVoiceless, graphemes } from "./langplus/script.js"; // names, direction and voices of every language the app knows

const params = new URLSearchParams(location.search);
const KEY_LANG = "wf-lang", KEY_WORDS = "wf-lang-words";
const VIEWS = [["today", "Today"], ["cards", "Word cards"], ["match", "Match it"], ["mine", "My words"]];
// What an animal is wearing (its sprite cell, see animals.js) and how it moves, as word ids in the language files.
const WEAR_WORD = { 6: "sunhat", 7: "leafumbrella", 8: "scarf", 9: "nightcap" };
const MOVE_WORD = { hop: "hops", climb: "climbs", walk: "walks", run: "runs", fly: "flies", slither: "slithers" };
const MOOD_WX = { sunny: "sun", clearNight: "moon", cloudy: "cloud", foggy: "fog", rainy: "rain", stormy: "storm", snowy: "snow", windy: "wind", hot: "hot", cold: "cold" };
const TILE_COLOURS = ["#0f7a6b", "#1f5f9e", "#8a4fa3", "#b5541c", "#2e7d32", "#a33a5c"];

const L = {
  docs: new Map(),   // language code -> its file
  order: [],         // codes on offer, in the order of index.json
  code: null,        // the chosen language
  view: "today",
  group: null,       // the open group of word cards, or null for the list of groups
  flipped: new Set(), // word ids showing their English side
  round: null,       // the Match it round on screen
  roundNo: 0,
  rand: null,
  loaded: false, failed: false, loading: null,
};

// ---------------- Loading ----------------
function valid(doc, code) {
  return !!doc && doc.language && doc.language.code === code && doc.animals && typeof doc.animals === "object" &&
    Array.isArray(doc.groups) && Array.isArray(doc.words) && doc.words.length > 0 && doc.moods && typeof doc.moods === "object" && Array.isArray(doc.phrases);
}
async function getJSON(url) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(url + ": " + r.status);
  return r.json();
}
// A file may leave out its names, direction or voices: the app's own table (langplus/script.js) fills them in.
// A language with no computer voice anywhere (Belize Kriol, Nigerian Pidgin, Egyptian Arabic, Hausa) never gets one.
function withDefaults(d, code) {
  const l = d.language, known = NAMES[code] || {};
  if (!l.en) l.en = known.en || code.toUpperCase();
  if (!l.own) l.own = known.own || l.en;
  if (l.dir !== "rtl" && l.dir !== "ltr") l.dir = isRTL(code) ? "rtl" : "ltr";
  if (!Array.isArray(l.voices)) l.voices = (VOICES[code] || []).slice();
  if (isVoiceless(code)) l.voices = [];
  return d;
}
export function loadLanguages() {
  if (L.loading) return L.loading;
  L.loading = (async () => {
    let codes = ["es"];
    try { const idx = await getJSON("data/lang/index.json"); if (idx && Array.isArray(idx.languages)) codes = idx.languages.filter((c) => /^[a-z]{2,3}$/.test(String(c))); } catch (e) { /* Spanish alone */ }
    const got = await Promise.all(codes.map((c) => getJSON(`data/lang/${c}.json`).then((d) => (valid(d, c) ? d : null)).catch(() => null)));
    codes.forEach((c, i) => { if (got[i] && !L.docs.has(c)) { L.docs.set(c, withDefaults(got[i], c)); L.order.push(c); } });
    const want = store.get(KEY_LANG, "es");
    L.code = L.docs.has(want) ? want : L.docs.has("es") ? "es" : L.order[0] || null;
    L.loaded = true; L.failed = !L.code;
  })();
  return L.loading;
}
const doc = () => L.docs.get(L.code) || null;
const wordById = (d, id) => d.words.find((w) => w.id === id) || null;
const phrase = (d, id) => d.phrases.find((p) => p.id === id) || null;

// ---------------- Words in the language ----------------
// Every string in the language carries lang (so a screen reader changes voice) and dir (Hebrew runs right to left).
const dirOf = (d) => (d.language.dir === "rtl" ? "rtl" : "ltr");
function T(d, text, cls = "") {
  return `<span class="la-t${cls ? " " + cls : ""}" lang="${esc(d.language.code)}" dir="${dirOf(d)}">${esc(text)}</span>`;
}
function upFirst(text, code) {
  const s = String(text || ""); if (!s) return s;
  const chars = [...s];
  let first; try { first = chars[0].toLocaleUpperCase(code); } catch (e) { first = chars[0].toUpperCase(); }
  return first + chars.slice(1).join("");
}
// Fills a sentence pattern. `field` is "t" (the language) or "en". A name that opens the sentence gets a capital letter.
// Hebrew verbs agree with the animal: beside an animal marked "g": "f", an action gives its feminine form
// (tf / trf / sayf) in place of t / tr / say.
function fill(d, pat, field, parts) {
  let out = String((pat && pat[field]) || "");
  const fem = parts.animal && parts.animal.g === "f";
  for (const k of Object.keys(parts)) {
    const p = parts[k];
    const v = p ? String((k === "action" && fem && field !== "en" && p[field + "f"]) || p[field] || "") : "";
    out = out.split(`{${k}}`).join(v);
  }
  return upFirst(out.trim(), field === "en" ? "en" : d.language.code);
}
// Russian words carry stress marks (U+0301) to help a reader. They stay on screen, but are taken out before a word
// is spoken or compared with another.
export const plain = (text) => String(text || "").normalize("NFC").replace(/\u0301/g, "");
// Groups whose words are things ("the sun", "a scarf"): only these fit "Almost! It is ...".
const NOUN_GROUPS = new Set(["weather", "clothes", "body", "nature"]);
// The English line under a word or sentence. When the language being learned is English the line above it already
// says the same thing, so it is left out.
const isEnglish = (d) => d.language.code === "en";
const enLine = (d, text, tag = "span", cls = "la-en") => (isEnglish(d) ? "" : `<${tag} class="${cls}">${esc(text)}</${tag}>`);
// The small helper lines under a word: its romanised spelling (Russian, Hebrew) and how to say it (for a grown-up).
function helpLines(item) {
  return (item.tr ? `<span class="la-tr">${esc(item.tr)}</span>` : "") + (item.say ? `<span class="la-sayguide"><span class="sr">Say it like this: </span>${esc(item.say)}</span>` : "");
}

// ---------------- Pictures: only ones the app already has, or shapes drawn here ----------------
function letterOf(text) {
  const words = String(text || "").split(/\s+/).filter(Boolean), last = words[words.length - 1] || "";
  const ch = graphemes(last).find((c) => /\p{L}/u.test(c)) || "?"; // a whole letter with its vowel sign
  return ch.toLocaleUpperCase();
}
function hash(s) { let h = 0; for (const c of String(s)) h = (h * 31 + c.codePointAt(0)) >>> 0; return h; }
function pic(icon, item, d) {
  const [kind, a, b] = String(icon || "").split(":");
  if (kind === "animal") {
    const s = animalById(a);
    if (s) return `<span class="la-pic la-sprite" aria-hidden="true" style="${spriteStyle(s, Math.max(0, Math.min(9, Number(b) || 0)))}"></span>`;
  }
  if (kind === "land" && /^[a-z0-9-]+$/.test(a || "")) return `<span class="la-pic la-land" aria-hidden="true" style="background-image:url(sprites/land-${a}.webp)"></span>`;
  if ((kind === "wx" || kind === "pic") && hasPic(icon)) return `<span class="la-pic la-drawn${kind === "wx" ? " la-wx" : ""}" aria-hidden="true">${drawPic(icon)}</span>`;
  if (kind === "swatch" && /^#[0-9a-f]{6}$/i.test(a || "")) return `<span class="la-pic la-swatch" aria-hidden="true" style="background:${a}"></span>`;
  if (kind === "dots" && Number(a) >= 1 && Number(a) <= 10) return `<span class="la-pic la-dots" aria-hidden="true">${"<i></i>".repeat(Number(a))}</span>`;
  const t = item ? item.t : "";
  return `<span class="la-pic la-letter" aria-hidden="true" style="background:${TILE_COLOURS[hash(item ? item.id || t : "") % TILE_COLOURS.length]}"${d ? ` lang="${esc(d.language.code)}"` : ""}>${esc(letterOf(t))}</span>`;
}
// True when a word has a real picture (never a letter tile, which would show the word's first letter).
function hasPicture(w) {
  const [kind, a] = String((w && w.icon) || "").split(":");
  if (kind === "animal") return !!animalById(a);
  if (kind === "land") return /^[a-z0-9-]+$/.test(a || "");
  if (kind === "wx" || kind === "pic") return hasPic(w.icon);
  if (kind === "swatch") return /^#[0-9a-f]{6}$/i.test(a || "");
  if (kind === "dots") return Number(a) >= 1 && Number(a) <= 10;
  return false;
}

// ---------------- Speech: only ever with a voice of the language itself ----------------
function voiceFor(d) {
  try {
    if (!d || typeof window.speechSynthesis === "undefined" || typeof window.SpeechSynthesisUtterance === "undefined") return null;
    const voices = window.speechSynthesis.getVoices() || [];
    for (const want of d.language.voices || []) {
      const w = String(want).toLowerCase();
      // Only a voice that lives on the device: a voice that works over the internet (localService false) would send the word away.
      const v = voices.find((x) => { if (!x || x.localService === false) return false; const l = String(x.lang || "").replace(/_/g, "-").toLowerCase(); return l === w || l.startsWith(w + "-"); });
      if (v) return v;
    }
  } catch (e) { /* no speech */ }
  return null;
}
function speak(text) {
  const d = doc(), v = voiceFor(d);
  if (!v || !text) return false;
  try {
    const u = new window.SpeechSynthesisUtterance(plain(text));
    u.voice = v; u.lang = v.lang; u.rate = 0.85;
    window.speechSynthesis.cancel();
    window.speechSynthesis.speak(u);
    return true;
  } catch (e) { return false; }
}
// A speaker button. It is in the page either way and hidden when the device has no voice for this language,
// so it can appear if the voices arrive late (browsers load them a moment after the page).
function speaker(d, text, heard = "") {
  return `<button type="button" class="la-speak" data-la-say="${esc(text)}"${heard ? ` data-la-heard="${esc(heard)}"` : ""}${voiceFor(d) ? "" : " hidden"}>` +
    `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 10v4h3.5l4.5 4V6L7.5 10z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg>` +
    `<span class="sr">Hear it in ${esc(d.language.en)}: </span><span class="sr" lang="${esc(d.language.code)}" dir="${dirOf(d)}">${esc(text)}</span></button>`;
}
function refreshSpeakers() {
  const d = doc(); if (!d) return;
  const on = !!voiceFor(d);
  document.querySelectorAll("#laRoot .la-speak").forEach((b) => { b.hidden = !on; });
}

// ---------------- My words (kept on this device, one list per language) ----------------
function allSeen() { const v = store.get(KEY_WORDS, {}); return v && typeof v === "object" && !Array.isArray(v) ? v : {}; }
function seen(code = L.code) { const v = allSeen()[code]; return Array.isArray(v) ? v.filter((x) => typeof x === "string") : []; }
function remember(key) {
  if (!key || !L.code) return;
  const all = allSeen(), list = seen();
  if (list.includes(key)) return;
  list.push(key); all[L.code] = list; store.set(KEY_WORDS, all);
}
export function clearMyWords() { store.del(KEY_WORDS); if (S.tab === "language") render(); }

// ---------------- Today ----------------
function todayState() {
  const w = currentWeather(), real = !!w && (S.demo || w.source !== "sample");
  const mood = real ? (S.demo ? S.demoMood : moodFor(w.current, w.units)) : null;
  const date = new Date((S.demo || !w ? Date.now() : nowOf(w)) + (S.demoOffset || 0) * 3600e3);
  const list = dayPlan(todayNumber(date)).animals;
  // In the lifelike art style the animals wear nothing, so no "is wearing" sentence there.
  const cell = mood && artStyle(S.art).set !== "photo" ? restCell(mood) : 0;
  return { mood, list, cell };
}
function todayHTML(d) {
  const { mood, list, cell } = todayState(), out = [];
  const m = mood && d.moods[mood];
  out.push(`<section class="la-box" aria-labelledby="la-h-wx"><h2 id="la-h-wx">Today's weather in ${esc(d.language.en)}</h2>`);
  if (m) {
    out.push(`<div class="la-line">${pic("wx:" + MOOD_WX[mood])}<p class="la-sentence" id="laWeather" data-la-mood="${esc(mood)}"><span class="la-big">${T(d, m.t)}</span>${helpLines(m)}${enLine(d, m.en)}</p>${speaker(d, m.t)}</div>`);
  } else {
    out.push(`<p class="la-note" id="laNoWeather">Add a place on the Places tab to see today's weather here.</p>`);
  }
  out.push(`</section><section class="la-box" aria-labelledby="la-h-an"><h2 id="la-h-an">Today's animals in ${esc(d.language.en)}</h2><ul class="la-animals">`);
  for (const s of list) {
    const a = d.animals[s.id];
    if (!a) continue;
    const wear = cell ? wordById(d, WEAR_WORD[cell]) : null, act = wordById(d, MOVE_WORD[s.move]);
    const pat = wear ? phrase(d, "wears") : act ? phrase(d, "does") : phrase(d, "here");
    const parts = { animal: a, clothes: wear, action: act };
    const st = pat ? fill(d, pat, "t", parts) : "", se = pat ? fill(d, pat, "en", parts) : "";
    const str = pat && pat.tr && a.tr ? fill(d, pat, "tr", parts) : "";
    out.push(`<li class="la-animal" data-la-animal="${esc(s.id)}"><span class="la-pic la-sprite big" aria-hidden="true" style="${spriteStyle(s, cell)}"></span><div class="la-abody">` +
      `<h3 class="la-aname">${T(d, upFirst(a.t, d.language.code))}${unsureMark(a)}</h3>${helpLines(a)}` +
      `<p class="la-aen">${esc(s.common)} <i lang="la">${esc(s.latin)}</i></p>` +
      `<div class="la-arow">${speaker(d, a.t, "a:" + s.id)}</div>` +
      (st ? `<div class="la-line la-says"><p class="la-sentence" data-la-phrase="${esc(pat.id)}"><span class="la-mid">${T(d, st)}</span>${str ? `<span class="la-tr">${esc(str)}</span>` : ""}${enLine(d, se)}</p>${speaker(d, st, "a:" + s.id)}</div>` : "") +
      `</div></li>`);
  }
  out.push(`</ul></section>`);
  return out.join("");
}

// ---------------- Word cards ----------------
function groupPic(d, g) {
  const ws = d.words.filter((w) => w.group === g.id), w = ws.find((x) => x.icon) || ws[0];
  return w ? pic(w.icon, w, d) : pic(null, g, d);
}
function faceHTML(d, w, english) {
  return english
    ? (isEnglish(d) && w.say ? `<span class="la-word la-enword">${esc(w.say)}</span><span class="la-side">Say it like this</span>` : `<span class="la-word la-enword">${esc(w.en)}</span><span class="la-side">English</span>`)
    : `<span class="la-word">${T(d, w.t)}</span>${helpLines(w)}<span class="la-side">${esc(d.language.en)}</span>`;
}
function cardHTML(d, w) {
  const en = L.flipped.has(w.id);
  return `<li class="la-card" data-la-card="${esc(w.id)}">${unsureMark(w)}<button type="button" class="la-flip" data-la-flip="${esc(w.id)}" data-la-side="${en ? "en" : "t"}" aria-describedby="laFlipHelp">` +
    `${pic(w.icon, w, d)}<span class="la-face">${faceHTML(d, w, en)}</span></button>${speaker(d, w.t, "w:" + w.id)}</li>`;
}
function cardsHTML(d) {
  const g = d.groups.find((x) => x.id === L.group);
  if (!g) {
    return `<h2 class="la-h" id="la-h-groups">Pick a group</h2><ul class="la-grid la-groups" aria-labelledby="la-h-groups">` + d.groups.filter((x) => d.words.some((w) => w.group === x.id)).map((x) =>
      `<li><button type="button" class="la-group" data-la-group="${esc(x.id)}">${groupPic(d, x)}<span class="la-word">${T(d, x.t)}</span>${x.tr ? `<span class="la-tr">${esc(x.tr)}</span>` : ""}${enLine(d, x.en)}</button></li>`).join("") + `</ul>`;
  }
  const words = d.words.filter((w) => w.group === g.id);
  return `<button type="button" class="la-backgroups" data-la-group="">‹ All groups</button>` +
    `<h2 class="la-h" id="la-h-cards">${T(d, g.t)} ${enLine(d, g.en, "span", "la-hen")}</h2>` +
    `<p class="la-note" id="laFlipHelp">Tap a card to turn it over.</p>` +
    `<ul class="la-grid la-cards" aria-labelledby="la-h-cards">${words.map((w) => cardHTML(d, w)).join("")}</ul>`;
}

// ---------------- Match it: no score, no timer, nothing to lose ----------------
function seedNow() {
  const s = Number(params.get("seed"));
  return Number.isFinite(s) && params.get("seed") !== null && params.get("seed") !== "" ? Math.floor(s) : (Date.now() ^ 0x5f3759df) >>> 0;
}
function shuffle(list, rand) {
  const a = list.slice();
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rand() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
function newRound(d) {
  if (!L.rand) L.rand = rng(seedNow() + hash(d.language.code));
  const last = L.round ? L.round.word.id : null;
  // The choices are pictures alone, so only words with a real picture play, and no two choices share a picture.
  const drawn = d.words.filter(hasPicture);
  // "avoid": [ids] on a word names words that must not sit beside it as choices (Spanish "nada" and "de nada").
  const avoids = (a, b) => Array.isArray(a.avoid) && a.avoid.includes(b.id);
  const differs = (w, from) => w.id !== from.id && w.en !== from.en && w.icon !== from.icon && !avoids(w, from) && !avoids(from, w);
  const pool = drawn.filter((w) => w.id !== last);
  const word = pool[Math.floor(L.rand() * pool.length)] || drawn[0];
  // Two other pictures from the same group when it has enough, so the three choices look alike in kind.
  const rest = word ? drawn.filter((w) => differs(w, word)) : [];
  const same = rest.filter((w) => w.group === word.group);
  const mixed = shuffle(same.length >= 2 ? same : rest, L.rand);
  const first = mixed[0], second = first && (mixed.find((w) => differs(w, first)) || rest.find((w) => differs(w, first)));
  if (!second) { L.round = null; return; } // fewer than three pictures: no game
  L.round = { word, choices: shuffle([word, first, second], L.rand), picked: null };
  L.roundNo++;
}
function matchHTML(d) {
  if (!L.round) newRound(d);
  if (!L.round) return `<section class="la-box la-match"><h2>Which picture is it?</h2><p class="la-note" id="laNoMatch">There are not enough pictures for this game yet.</p></section>`;
  const r = L.round, w = r.word, done = r.picked != null, right = done && r.picked === w.id;
  let fb = "";
  if (done) {
    // "Almost! It is ..." reads right only before a thing; for a greeting, a verb, a colour or a number the answer stands alone.
    const pat = right ? phrase(d, "yes") : NOUN_GROUPS.has(w.group) ? phrase(d, "almost") : null;
    const t = pat ? fill(d, pat, "t", { word: w }) : w.t, en = pat ? fill(d, pat, "en", { word: w }) : w.en;
    const tr = pat ? (pat.tr ? fill(d, pat, "tr", { word: w }) : "") : w.tr || "";
    fb = `<div class="la-feedback ${right ? "ok" : "near"}" id="laFeedback"${pat ? ` data-la-phrase="${esc(pat.id)}"` : ""}><p class="la-mid">${T(d, t)}</p>${tr ? `<p class="la-tr">${esc(tr)}</p>` : ""}${enLine(d, en, "p")}</div>` +
      `<button type="button" class="la-next" id="laNext" data-la-next="1">Next word</button>`;
  }
  return `<section class="la-box la-match" aria-labelledby="la-h-match" data-la-round="${L.roundNo}"><h2 id="la-h-match">Which picture is it?</h2>` +
    `<div class="la-line la-prompt"><p class="la-sentence" id="laPrompt" tabindex="-1" data-la-word="${esc(w.id)}"><span class="la-big">${T(d, w.t)}</span>${helpLines(w)}</p>${speaker(d, w.t, "w:" + w.id)}</div>` +
    `<ul class="la-grid la-choices" aria-label="Choices">${r.choices.map((c) => {
      const cls = !done ? "" : c.id === w.id ? " is-right" : c.id === r.picked ? " is-picked" : " is-other";
      // A choice is its picture alone: any English would turn the game into reading English. A screen reader hears the
      // word in the language being learned. The English comes under each picture once the child has answered.
      return `<li><button type="button" class="la-choice${cls}" data-la-pick="${esc(c.id)}"${done ? ` aria-disabled="true"` : ""}>${pic(c.icon, c, d)}${T(d, c.t, "sr")}` +
        (done ? `<span class="la-enword">${esc(isEnglish(d) ? c.t : c.en)}</span>` : "") +
        (done && c.id === w.id ? `<span class="sr"> (this is the one)</span>` : "") + `</button></li>`;
    }).join("")}</ul>` +
    `<div id="laAfter" role="status" aria-live="polite">${fb}</div></section>`;
}

// ---------------- My words ----------------
function mineHTML(d) {
  const keys = seen();
  const items = keys.map((k) => {
    if (k.startsWith("w:")) { const w = wordById(d, k.slice(2)); return w ? { key: k, t: w.t, en: w.en, tr: w.tr, icon: w.icon, item: w } : null; }
    if (k.startsWith("a:")) { const id = k.slice(2), a = d.animals[id], s = animalById(id); return a && s ? { key: k, t: a.t, en: s.common, tr: a.tr, icon: "animal:" + id, item: a } : null; }
    return null;
  }).filter(Boolean);
  if (!items.length) return `<section class="la-box"><h2>My words</h2><p class="la-note" id="laMineEmpty">No words yet. Turn over a word card or tap a speaker, and the word will wait for you here.</p></section>`;
  return `<section class="la-box" aria-labelledby="la-h-mine"><h2 id="la-h-mine">My words in ${esc(d.language.en)}</h2>` +
    `<ul class="la-grid la-mine" id="laMine">${items.map((x) => `<li class="la-mineitem" data-la-mine="${esc(x.key)}">${pic(x.icon, x.item, d)}<span class="la-word">${T(d, x.t)}</span>${x.tr ? `<span class="la-tr">${esc(x.tr)}</span>` : ""}${enLine(d, x.en)}</li>`).join("")}</ul>` +
    `<p class="la-note">These words stay on this device. A grown-up can clear them in Settings.</p></section>`;
}

// ---------------- The screen ----------------
function chooserHTML() {
  if (L.order.length < 2) return "";
  // In the order of data/lang/index.json (by number of speakers); a language whose file is missing is not listed.
  return `<div class="la-langs" role="group" aria-label="Language">${L.order.map((c) => { const l = L.docs.get(c).language; return `<button type="button" class="la-lang" data-la-lang="${esc(c)}" aria-pressed="${c === L.code}"><span class="la-own" lang="${esc(c)}" dir="${l.dir === "rtl" ? "rtl" : "ltr"}">${esc(l.own)}</span><span class="la-langen">${esc(l.en)}</span></button>`; }).join("")}</div>`;
}
function render(focus) {
  const root = $("laRoot"); if (!root) return;
  if (!L.loaded) { root.innerHTML = `<p class="la-note" role="status">Getting the words ready…</p>`; root.dataset.ready = "0"; return; }
  const d = doc();
  if (!d) { root.innerHTML = `<p class="la-note" role="status" id="laFailed">The words couldn't load. Check the internet, then open Language Animals again.</p>`; root.dataset.ready = "0"; return; }
  const body = L.view === "cards" ? cardsHTML(d) : L.view === "match" ? matchHTML(d) : L.view === "mine" ? mineHTML(d) : todayHTML(d);
  root.innerHTML = chooserHTML() + notCheckedHTML(d) +
    `<div class="la-views" role="group" aria-label="Parts of Language Animals">${VIEWS.map(([id, name]) => `<button type="button" class="la-view" data-la-view="${id}" aria-pressed="${id === L.view}">${name}</button>`).join("")}</div>` +
    `<p class="sr" id="laLive" aria-live="polite"></p>` +
    `<div class="la-body" id="laBody" data-la-view="${L.view}">${body}</div>`;
  root.dataset.ready = "1"; root.dataset.lang = L.code; root.dataset.langName = d.language.en; // the name is for langplus/level.js
  // On a phone the chooser scrolls sideways (css/language.css): keep the chosen language in view, without moving the page.
  const strip = root.querySelector(".la-langs"), on = strip && strip.querySelector('.la-lang[aria-pressed="true"]');
  if (strip && on && strip.scrollWidth > strip.clientWidth + 1) {
    const left = on.offsetLeft - strip.offsetLeft, right = left + on.offsetWidth;
    if (left < strip.scrollLeft || right > strip.scrollLeft + strip.clientWidth) strip.scrollLeft = Math.max(0, left - 8);
  }
  // Match it has the stage at its top (langplus/stage.js); it keeps its animals while this screen draws itself again.
  showQuizStage(L.view === "match" ? root.querySelector(".la-match") : null, () => { const t = todayState(); return { animals: t.list.map((s) => s.id), mood: t.mood || "sunny", night: t.mood === "clearNight", code: d.language.code, dir: dirOf(d), name: (id) => (d.animals[id] && d.animals[id].t) || "" }; });
  if (focus) { const el = root.querySelector(focus); if (el) el.focus(); }
}
function say(html) { const live = $("laLive"); if (live) live.innerHTML = html; }

function onClick(e) {
  const t = e.target.closest("button"); if (!t || !$("laRoot").contains(t)) return;
  const d = doc(), ds = t.dataset; if (!d) return;
  if (ds.laLang) {
    if (!L.docs.has(ds.laLang) || ds.laLang === L.code) return;
    L.code = ds.laLang; store.set(KEY_LANG, L.code);
    L.group = null; L.flipped.clear(); L.round = null; L.rand = null;
    try { if (window.speechSynthesis) window.speechSynthesis.cancel(); } catch (err) { /* no speech */ }
    return render(`[data-la-lang="${L.code}"]`);
  }
  if (ds.laView) { L.view = ds.laView; if (L.view === "match" && !L.round) newRound(d); render(`[data-la-view="${L.view}"]`); if (L.view === "match" && L.round) speak(L.round.word.t); return; }
  if (ds.laGroup != null && (t.classList.contains("la-group") || t.classList.contains("la-backgroups"))) {
    const was = L.group; L.group = ds.laGroup || null; L.flipped.clear();
    return render(L.group ? ".la-backgroups" : `[data-la-group="${was}"]`);
  }
  if (ds.laFlip) {
    const w = wordById(d, ds.laFlip); if (!w) return;
    const en = !L.flipped.has(w.id);
    if (en) L.flipped.add(w.id); else L.flipped.delete(w.id);
    t.dataset.laSide = en ? "en" : "t";
    t.querySelector(".la-face").innerHTML = faceHTML(d, w, en);
    remember("w:" + w.id);
    say(en ? (isEnglish(d) && w.say ? `Say it like this: ${esc(w.say)}` : `English: ${esc(w.en)}`) : `${esc(d.language.en)}: ${T(d, w.t)}`);
    return;
  }
  if (ds.laSay) { speak(ds.laSay); if (ds.laHeard) remember(ds.laHeard); return; }
  if (ds.laPick) {
    const r = L.round; if (!r || r.picked != null) return;
    r.picked = ds.laPick; remember("w:" + r.word.id);
    render("#laNext");
    const st = quizStage();   // right: one step up the ladder (hop, flip, special move, a friend, a party); wrong: the animals only look at the right picture
    if (st) { if (r.picked === r.word.id) st.right(); else st.look($("laRoot").querySelector(".la-choice.is-right")); }
    return;
  }
  if (ds.laNext) { newRound(d); render("#laPrompt"); if (L.round) speak(L.round.word.t); return; }
}

// Called by app.js whenever the screen is shown.
export function showLanguage() {
  render();
  if (!L.loaded) loadLanguages().then(() => { if (S.tab === "language") render(); });
}

// The grown-up's "Clear My words" button in Settings: two taps, so one stray tap clears nothing.
function wireClear() {
  const b = $("laClearWords"), note = $("laClearNote"); if (!b) return;
  const label = b.textContent;
  let armed = false;
  const reset = () => { armed = false; b.textContent = label; };
  b.addEventListener("click", () => {
    if (!armed) { armed = true; b.textContent = "Tap again to clear every word"; if (note) note.textContent = ""; return; }
    clearMyWords(); reset();
    if (note) note.textContent = "My words is empty now.";
  });
  b.addEventListener("blur", reset);
}

export function initLanguage() {
  const root = $("laRoot"); if (!root) return;
  root.addEventListener("click", onClick);
  const p = $("h-language"); if (p) p.setAttribute("tabindex", "-1");
  wireClear();
  try { if (window.speechSynthesis && window.speechSynthesis.addEventListener) window.speechSynthesis.addEventListener("voiceschanged", refreshSpeakers); } catch (e) { /* no speech */ }
  // Today follows the forecast: when the header on Forecast changes (new weather, another place), draw Today again.
  const hdr = $("hdr");
  if (hdr && typeof MutationObserver !== "undefined") {
    let t = 0;
    new MutationObserver(() => { if (S.tab !== "language" || L.view !== "today" || !L.loaded) return; clearTimeout(t); t = setTimeout(() => { if (S.tab === "language" && L.view === "today" && !$("laRoot").contains(document.activeElement)) render(); }, 150); })
      .observe(hdr, { childList: true, characterData: true, subtree: true });
  }
  // For tests: what is loaded and which word the game is asking for.
  window.__wfLanguage = () => ({ loaded: L.loaded, code: L.code, languages: L.order.slice(), view: L.view, group: L.group, round: L.round ? { no: L.roundNo, word: L.round.word.id, choices: L.round.choices.map((c) => c.id), picked: L.round.picked } : null, seen: seen() });
}
