// Language Animals "plus": the context (ctx) every game is given. It wraps what the app already has, so a game
// never touches storage, the weather, the animal data or the speech code directly:
//   words and sentences   data/lang/<code>.json and the optional data/lang/<code>.plus.json
//   progress              store.js
//   the model voice       js/speak.js when it is there (say, pickVoice), else the browser's speech used directly
//   the microphone        js/speak.js (record, analyse, playBack). On the web this is only ever "compare" mode:
//                         record and listen to yourself. The browser's speech-to-text is never used.
//   today's weather and animals   state.js, brain.js, animals.js (the same sums as the Today part of language.js)
// A language is only ever read aloud by a voice of that language that lives on the device.
import * as progress from "./store.js";
import { registerGroups } from "./pick.js";
import { isRTL, isVoiceless, VOICES, graphemes } from "./script.js";
import { S, currentWeather } from "../state.js";
import { animalById, dayPlan, todayNumber, restCell, spriteStyle } from "../animals.js";
import { moodFor, nowOf } from "../brain.js";
import { artStyle } from "../artstyles.js";
import { draw as drawPic, has as hasPic } from "../langpics.js"; // the weather signs and word pictures, drawn in code

export const MOOD_WX = { sunny: "sun", clearNight: "moon", cloudy: "cloud", foggy: "fog", rainy: "rain", stormy: "storm", snowy: "snow", windy: "wind", hot: "hot", cold: "cold" };
export const WX = { sun: "☀️", moon: "🌙", star: "⭐", cloud: "☁️", rain: "🌧️", snow: "🌨️", wind: "🌬️", storm: "⛈️", fog: "🌫️", rainbow: "🌈", hot: "🌡️", cold: "❄️" };
// What an animal is wearing (its sprite cell) as a word id in the language files: the same table as language.js.
export const WEAR_WORD = { 6: "sunhat", 7: "leafumbrella", 8: "scarf", 9: "nightcap" };
export const MOVE_WORD = { hop: "hops", climb: "climbs", walk: "walks", run: "runs", fly: "flies", slither: "slithers" };
const TILE_COLOURS = ["#0f7a6b", "#1f5f9e", "#8a4fa3", "#b5541c", "#2e7d32", "#a33a5c"];
const KINDS = { w: "w", a: "a", m: "m", c: "c", s: "s", word: "w", words: "w", animal: "a", animals: "a", mood: "m", moods: "m", command: "c", commands: "c", sound: "s", sounds: "s" };
const KEY = /^([wamcs]):(.+)$/;
export const isKey = (v) => typeof v === "string" && KEY.test(v);

// ---------------- loading the two files ----------------
const contentCache = new Map(), plusCache = new Map();
function validContent(doc, code) {
  return !!doc && doc.language && doc.language.code === code && doc.animals && typeof doc.animals === "object" &&
    Array.isArray(doc.groups) && Array.isArray(doc.words) && doc.words.length > 0 && doc.moods && typeof doc.moods === "object" && Array.isArray(doc.phrases);
}
async function getJSON(url) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(url + ": " + r.status);
  return r.json();
}
export async function loadContent(code) {
  if (!/^[a-z]{2,3}$/.test(String(code))) return null;
  if (!contentCache.has(code)) contentCache.set(code, getJSON(`data/lang/${code}.json`).then((d) => (validContent(d, code) ? d : null)).catch(() => null));
  return contentCache.get(code);
}
// Which languages have a plus file: the "plus" list in data/lang/index.json. A plus file is only asked for when it
// is named there, because asking for a file that is not there puts a "404" error in the browser console.
let plusListed = null;
function plusCodes() {
  if (!plusListed) plusListed = getJSON("data/lang/index.json").then((idx) => (idx && Array.isArray(idx.plus) ? idx.plus.map(String) : [])).catch(() => []);
  return plusListed;
}
// The plus file is optional: not listed, missing, broken or for another language all give null, and the games do less.
export async function loadPlus(code) {
  if (!/^[a-z]{2,3}$/.test(String(code))) return null;
  if (!(await plusCodes()).includes(code)) return null;
  if (!plusCache.has(code)) plusCache.set(code, getJSON(`data/lang/${code}.plus.json`).then((d) => (d && typeof d === "object" && !Array.isArray(d) && d.code === code ? d : null)).catch(() => null));
  return plusCache.get(code);
}

// ---------------- speech: js/speak.js when it loads, else the browser directly ----------------
let SPK = null, spkTried = false;
async function loadSpeak() {
  if (spkTried) return SPK;
  spkTried = true;
  try {
    const m = await import("../speak.js");
    if (m && typeof m.say === "function" && typeof m.pickVoice === "function" && typeof m.stopSaying === "function") SPK = m;
  } catch (e) { SPK = null; }
  return SPK;
}
let speechFactory = null;
// The speaking helpers may give their own speech object: registerSpeech((ctx) => ({ mode, attempt, playback })).
// It replaces the built-in one; the rules "off until a grown-up turns the microphone on" and "no more than one
// star in compare mode" are still applied on top of it.
export function registerSpeech(factory) { speechFactory = typeof factory === "function" ? factory : null; }

const tag = (s) => String(s || "").replace(/_/g, "-").toLowerCase().replace(/^iw(-|$)/, "he$1");
function installedVoices() {
  try {
    if (typeof window === "undefined" || !window.speechSynthesis || typeof window.SpeechSynthesisUtterance === "undefined") return [];
    return window.speechSynthesis.getVoices() || [];
  } catch (e) { return []; }
}
// The first voice on this device for the language's list, or null. Never a voice of another language.
function voiceFor(wanted) {
  const all = installedVoices();
  if (SPK) { try { return SPK.pickVoice(all, wanted) || null; } catch (e) { /* fall through */ } }
  const pool = all.filter((v) => v && v.lang && v.localService !== false);
  for (const want of wanted || []) {
    const w = tag(want); if (!w) continue;
    const hit = pool.find((v) => (w.includes("-") ? tag(v.lang) === w : tag(v.lang).split("-")[0] === w));
    if (hit) return hit;
  }
  return null;
}
let stopOwn = null;
function ownSay(text, voice, slow) {
  if (stopOwn) stopOwn();
  return new Promise((resolve) => {
    let done = false, timer = 0;
    const finish = () => { if (done) return; done = true; clearTimeout(timer); if (stopOwn === finish) stopOwn = null; resolve(); };
    try {
      const u = new window.SpeechSynthesisUtterance(text);
      u.voice = voice; u.lang = voice.lang; u.rate = slow ? 0.6 : 0.9; u.pitch = 1;
      u.onend = finish; u.onerror = finish;
      finish.utterance = u; // kept so the browser does not drop it before it ends
      stopOwn = finish;
      window.speechSynthesis.cancel();
      window.speechSynthesis.speak(u);
      timer = setTimeout(finish, 6000 + text.length * (slow ? 350 : 200)); // some browsers never say "ended"
    } catch (e) { finish(); }
  });
}

// ---------------- pictures: only ones the app already has, or shapes drawn here ----------------
function letterOf(text) {
  const words = String(text || "").split(/\s+/).filter(Boolean), last = words[words.length - 1] || "";
  const ch = graphemes(last).find((c) => /\p{L}/u.test(c)) || "?"; // a whole letter with its vowel sign (कि, not क)
  return ch.toLocaleUpperCase();
}
function hash(s) { let h = 0; for (const c of String(s)) h = (h * 31 + c.codePointAt(0)) >>> 0; return h; }
function pictureEl(icon, item, code, sizePx) {
  const size = Math.max(24, Math.round(Number(sizePx) || 72));
  const el = document.createElement("span");
  el.className = "la-pic lp-pic";
  el.setAttribute("aria-hidden", "true");
  el.style.width = size + "px"; el.style.height = size + "px";
  const [kind, a, b] = String(icon || "").split(":");
  const sprite = kind === "animal" ? animalById(a) : null;
  if (sprite) {
    el.classList.add("la-sprite");
    el.style.cssText += ";" + spriteStyle(sprite, Math.max(0, Math.min(9, Number(b) || 0)));
  } else if (kind === "land" && /^[a-z0-9-]+$/.test(a || "")) {
    el.classList.add("la-land");
    el.style.backgroundImage = `url(sprites/land-${a}.webp)`;
  } else if ((kind === "wx" || kind === "pic") && hasPic(icon)) {
    el.classList.add("la-drawn");
    if (kind === "wx") el.classList.add("la-wx");
    el.innerHTML = drawPic(icon, size);
  } else if (kind === "swatch" && /^#[0-9a-f]{6}$/i.test(a || "")) {
    el.classList.add("la-swatch");
    el.style.background = a;
  } else if (kind === "dots" && Number(a) >= 1 && Number(a) <= 10) {
    el.classList.add("la-dots");
    for (let i = 0; i < Number(a); i++) el.appendChild(document.createElement("i"));
  } else {
    const t = item ? item.t : "";
    el.classList.add("la-letter");
    el.style.background = TILE_COLOURS[hash(item ? item.key || item.id || t : "") % TILE_COLOURS.length];
    el.style.fontSize = Math.round(size * 0.5) + "px";
    if (code) el.setAttribute("lang", code);
    el.textContent = letterOf(t);
  }
  return el;
}

// ---------------- today ----------------
function todayNow() {
  let w = null;
  try { w = currentWeather(); } catch (e) { w = null; }
  const real = !!w && (S.demo || w.source !== "sample");
  let mood = null;
  try { mood = real ? (S.demo ? S.demoMood : moodFor(w.current, w.units)) : null; } catch (e) { mood = null; }
  const date = new Date((S.demo || !w ? Date.now() : nowOf(w)) + (S.demoOffset || 0) * 3600e3);
  let list = [];
  try { list = dayPlan(todayNumber(date)).animals || []; } catch (e) { list = []; }
  const cur = (w && w.current) || {};
  const temp = typeof cur.temp === "number" && isFinite(cur.temp) ? cur.temp : null;
  return { real, mood, list, cur, tempC: temp == null ? null : w.units === "metric" ? temp : (temp - 32) * 5 / 9 };
}

/**
 * makeContext({ code, content, plus, store, weather, animalsToday, rand, close, speech }) -> ctx
 * Everything but code and content is optional. Tests pass their own store, weather, animalsToday, rand and speech
 * (a ready-made speech object, or null); the app leaves them out and gets the real ones.
 */
export function makeContext({ code, content, plus = null, store = progress, weather, animalsToday, rand, close, speech } = {}) {
  const lang = (content && content.language) || {};
  const dir = lang.dir === "rtl" ? "rtl" : lang.dir === "ltr" ? "ltr" : isRTL(code) ? "rtl" : "ltr";
  // A language with no computer voice anywhere (Belize Kriol, Nigerian Pidgin, Egyptian Arabic, Hausa) is never read
  // aloud, whatever its file says; a file that leaves its voices out gets the app's own list (script.js).
  const voices = isVoiceless(code) ? [] : Array.isArray(lang.voices) ? lang.voices : (VOICES[code] || []);
  const words = new Map((content.words || []).map((w) => [w.id, w]));
  const commands = new Map(((plus && Array.isArray(plus.commands) ? plus.commands : [])).filter((c) => c && c.id).map((c) => [c.id, c]));
  const sounds = new Map(((plus && Array.isArray(plus.sounds) ? plus.sounds : [])).filter((s) => s && s.id).map((s) => [s.id, s]));
  const made = new Map();

  function get(key) {
    if (made.has(key)) return made.get(key);
    const m = KEY.exec(String(key)); let out = null;
    if (m) {
      const [, kind, id] = m;
      if (kind === "w" && words.has(id)) { const w = words.get(id); out = { ...w, key, icon: w.icon || null, group: w.group || null }; }
      else if (kind === "a" && content.animals[id]) { const a = content.animals[id]; out = { ...a, key, id, icon: "animal:" + id, group: "animals" }; }
      else if (kind === "m" && content.moods[id]) { const mo = content.moods[id]; out = { ...mo, key, id, icon: MOOD_WX[id] ? "wx:" + MOOD_WX[id] : null, group: "moods" }; }
      else if (kind === "c" && commands.has(id)) { const c = commands.get(id), w = isKey(c.word) && c.word.startsWith("w:") ? words.get(c.word.slice(2)) : null; out = { ...c, key, icon: (w && w.icon) || null, group: "commands" }; }
      else if (kind === "s" && sounds.has(id)) { const s = sounds.get(id); out = { ...s, key, t: s.letters || "", en: s.like || "", icon: null, group: "sounds" }; }
      if (out) for (const f of ["t", "tr", "en", "say"]) if (out[f] == null) out[f] = f === "t" || f === "en" ? "" : null;
    }
    made.set(key, out);
    return out;
  }
  function keys(kind, group) {
    const k = KINDS[kind];
    if (k === "w") return (content.words || []).filter((w) => w && w.id && (group == null || w.group === group)).map((w) => "w:" + w.id);
    if (k === "a") return Object.keys(content.animals || {}).map((id) => "a:" + id);
    if (k === "m") return Object.keys(content.moods || {}).map((id) => "m:" + id);
    if (k === "c") return Array.from(commands.keys()).map((id) => "c:" + id);
    if (k === "s") return Array.from(sounds.keys()).map((id) => "s:" + id);
    return [];
  }
  registerGroups(code, (key) => { const it = get(key); return it ? it.group : null; });

  const settings = () => store.settings();
  const textOf = (v) => { const it = isKey(v) ? get(v) : null; return it ? it.t : String(v == null ? "" : v); };

  // ---- the model voice ----
  function say(textOrKey, { slow } = {}) {
    const text = textOf(textOrKey).trim();
    const slowly = slow == null ? settings().slow === true : slow === true;
    if (!text) return Promise.resolve(false);
    if (SPK) return Promise.resolve().then(() => SPK.say(text, voices, { slow: slowly })).catch(() => false);
    const v = voiceFor(voices);
    if (!v) return Promise.resolve(false);
    return ownSay(text, v, slowly).then(() => true);
  }
  function stopSaying() {
    if (SPK) { try { SPK.stopSaying(); } catch (e) { /* ignore */ } }
    try { if (window.speechSynthesis) window.speechSynthesis.cancel(); } catch (e) { /* no speech */ }
    if (stopOwn) stopOwn();
  }

  // ---- the microphone (web: record and listen to yourself; never speech-to-text) ----
  const micOn = () => settings().mic === true || (!!SPK && typeof SPK.speakingOn === "function" && SPK.speakingOn());
  let take = null; // the last recording, in memory only
  const builtIn = SPK && typeof SPK.record === "function" && typeof SPK.playBack === "function" ? {
    mode() { return typeof SPK.micProblem === "function" && SPK.micProblem() ? "off" : "compare"; },
    async attempt(keyOrText) {
      take = null;
      // record() itself refuses unless the app's own grown-up switch is on; a grown-up who turned the microphone on
      // in the Language Animals grown-up area has passed the same check, so that switch follows.
      try { if (settings().mic === true && !SPK.speakingOn() && typeof SPK.setSpeaking === "function") SPK.setSpeaking(true); } catch (e) { /* record() will say why */ }
      try {
        const rec = await SPK.record({ maxSeconds: 5 });
        take = rec;
        let spoke = false, rhythm = null;
        try {
          const a = SPK.analyse(rec); spoke = !!(a && a.spoke);
          const it = isKey(keyOrText) ? get(keyOrText) : null;
          rhythm = SPK.compare(SPK.expected(textOf(keyOrText), code, it ? { tr: it.tr || "", say: it.say || "" } : undefined), a);
        } catch (e) { /* the rhythm picture is an extra */ }
        // This try's recording as a take a game may keep in memory and play later (Weather Reporter's broadcast); release() lets it go.
        const own = { rec, play() { return own.rec ? SPK.playBack(own.rec) : Promise.resolve(false); }, release() { own.rec = null; } };
        return { mode: "compare", stars: spoke ? 1 : 0, heard: "", rhythm, take: own };
      } catch (e) {
        return { mode: "off", stars: 0, heard: "", error: (e && e.code) || "unavailable" };
      }
    },
    playback() { return take ? SPK.playBack(take) : Promise.resolve(false); },
    stop() { try { SPK.stopRecording(); SPK.stopPlayBack(); } catch (e) { /* ignore */ } },
    drop() { take = null; },
  } : null;
  let inner = builtIn;
  if (speech !== undefined) inner = speech;
  else if (speechFactory) { try { inner = speechFactory({ code, content, plus, get, say }) || builtIn; } catch (e) { inner = builtIn; } }
  const guarded = inner ? {
    mode() {
      if (!micOn()) return "off";
      let m = "off";
      try { m = inner.mode(); } catch (e) { m = "off"; }
      return m === "asr" || m === "compare" ? m : "off";
    },
    async attempt(keyOrText) {
      const mode = guarded.mode();
      if (mode === "off") return { mode: "off", stars: 0, heard: "" };
      let r = null;
      try { r = await inner.attempt(keyOrText); } catch (e) { r = null; }
      if (!r || typeof r !== "object") return { mode, stars: 0, heard: "" };
      let stars = Math.max(0, Math.min(3, Math.floor(Number(r.stars) || 0)));
      const used = r.mode === "asr" || r.mode === "compare" || r.mode === "off" ? r.mode : mode;
      if (used !== "asr") stars = Math.min(1, stars); // without recognition nothing above "I heard you"
      return { ...r, mode: used, stars, heard: typeof r.heard === "string" ? r.heard : "" };
    },
    playback() { try { return Promise.resolve(inner.playback ? inner.playback() : false); } catch (e) { return Promise.resolve(false); } },
    stop() { try { if (inner.stop) inner.stop(); } catch (e) { /* ignore */ } },
    drop() { try { if (inner.drop) inner.drop(); } catch (e) { /* ignore */ } },
  } : null;

  const ctx = {
    code, dir, content, plus: plus || null, store,
    get, keys, say, stopSaying,
    get hasVoice() { return !!voiceFor(voices); },
    picture(specOrKey, sizePx) {
      const it = isKey(specOrKey) ? get(specOrKey) : null;
      return pictureEl(it ? it.icon : isKey(specOrKey) ? null : specOrKey, it, code, sizePx);
    },
    // A piece of text in the language, marked with its language and direction (Hebrew runs right to left).
    text(textOrKey, className) {
      const el = document.createElement("bdi");
      el.lang = code; el.dir = dir;
      el.className = "lp-t" + (className ? " " + className : "");
      el.textContent = textOf(textOrKey);
      return el;
    },
    speech: guarded,
    get weather() {
      if (weather) return weather;
      const t = todayNow(), mood = t.mood && content.moods[t.mood] ? t.mood : "sunny";
      return { mood, isDay: t.real && !S.demo ? t.cur.isDay !== false : mood !== "clearNight", tempC: t.tempC, real: t.real };
    },
    get animalsToday() {
      if (animalsToday) return animalsToday;
      return todayNow().list.map((s) => s.id).filter((id) => !!content.animals[id]);
    },
    // The sprite cell today's animals rest in (0 = wearing nothing) and the clothes word for it, or null.
    get cell() {
      let style = null; try { style = artStyle(S.art); } catch (e) { style = null; }
      return style && style.set === "photo" ? 0 : restCell(ctx.weather.mood);
    },
    get outfit() { const id = WEAR_WORD[ctx.cell]; return id && words.has(id) ? "w:" + id : null; },
    // The action word for how an animal moves ("w:hops"), or null.
    moveOf(animalId) { const s = animalById(animalId), id = s ? MOVE_WORD[s.move] : null; return id && words.has(id) ? "w:" + id : null; },
    get reduceMotion() {
      try {
        return document.documentElement.classList.contains("calm") || (typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches);
      } catch (e) { return false; }
    },
    settings,
    rand: typeof rand === "function" ? rand : Math.random,
    close: typeof close === "function" ? close : () => {},
  };
  return ctx;
}

/** buildContext(code, { close }) -> Promise<ctx or null>. Fetches the language file (null when it cannot be read) and the optional plus file. */
export async function buildContext(code, opts = {}) {
  const [content, plus] = await Promise.all([loadContent(code), loadPlus(code), loadSpeak()]);
  if (!content) return null;
  return makeContext({ ...opts, code, content, plus });
}
