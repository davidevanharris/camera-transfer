// Language Animals "plus", game 6: Story Time. A tiny picture story about today's animal and today's weather,
// made here from the words and sentence patterns the language file already has (nothing new is downloaded and no
// new picture is used). A language's plus file may also bring a few stories written by hand ("stories").
//
// Each page is read aloud by a voice of the language (never by another language's voice). Where the voice tells
// the browser which word it has reached, that word lights up; where it does not, the whole sentence is lit and no
// timing is made up. Tapping a word says it and shows its picture. A peek button shows the English for the page.
// At the end come two gentle picture questions ("who was it? what was it?") through the shared round runner.
// Looking at a page, or tapping a word, saves "seen" for the words on it: once for each page in one reading.
//
// Which words go into today's story: the ones that are ready to be looked at again first, then well-known ones,
// then other met ones. At most two word cards that have never been met are used in one story, and those show
// their picture without being tapped. The animals' names and the weather sentence are set by the day, so they do
// not count towards the two.
import { h, wordBlock, runRounds, choiceRound } from "./runner.js";
import { fill } from "./pick.js";
import { words as wordsOf, knownWords, joiner } from "./script.js";

export const MAX_NEW_WORDS = 2;
export const MIN_PAGES = 3;
export const SELF_SETTING = "storySelf"; // "I'll read it myself", kept with the other Language Animals settings

// What the animals wear in each kind of weather (the same table as animals.js restCell), as word ids, and the
// picture cell that shows it. Cloudy, foggy and windy days have nothing to wear, so the story has no such page.
const CLOTHES_FOR = { sunny: "sunhat", hot: "sunhat", rainy: "leafumbrella", stormy: "leafumbrella", snowy: "scarf", cold: "scarf", clearNight: "nightcap" };
const CLOTHES_CELL = { sunhat: 6, leafumbrella: 7, scarf: 8, nightcap: 9 };
const PICTURE = /^(animal|land|wx|swatch|dots):.+/;

// ---------------- small text helpers ----------------
// Stress marks printed over Russian vowels help a reader but must not reach the voice.
const plain = (text) => String(text == null ? "" : text).normalize("NFC").replace(/\u0301/g, "");
// A line that already ends a sentence: also the Chinese and Japanese full stop, the Arabic question mark and the
// danda (।) that ends a sentence in Hindi, Marathi and Bengali.
const ENDS = /[.!?…。！？؟।॥]["»”」)]?$/u;
const closed = (text) => (ENDS.test(text) ? text : text + ".");
function upFirst(text, code) {
  const chars = Array.from(String(text || "")), i = chars.findIndex((c) => /\p{L}/u.test(c));
  if (i < 0) return chars.join("");
  try { chars[i] = chars[i].toLocaleUpperCase(code); } catch (e) { chars[i] = chars[i].toUpperCase(); }
  return chars.join("");
}
const bare = (text) => plain(text).toLowerCase().replace(/[.,!?¡¿;:"«»“”()…。、！？，：「」؟،؛।॥]/gu, "").trim();
// Words at spaces; in Chinese and Japanese at the content's own words (script.js).
const splitWords = (text, ctx) => wordsOf(text, ctx && ctx.code, ctx ? knownWords(ctx.content) : []);
const uniq = (list) => Array.from(new Set(list));

/**
 * spokenOf(page) -> { text, starts }. The words a voice is given for a page, and where each word of the page
 * starts in that text (so a "word reached" event from the voice can be matched to the word on screen).
 */
export function spokenOf(page) {
  let text = ""; const starts = [];
  for (const line of (page && page.lines) || []) {
    line.tokens.forEach((tok, i) => {
      if (text) text += " ";
      starts.push(text.length);
      const t = plain(tok.t);
      text += i === line.tokens.length - 1 ? closed(t) : t;
    });
  }
  return { text, starts };
}
/** tokenAt(starts, charIndex) -> the index of the word that holds that character, or -1. */
export function tokenAt(starts, charIndex) {
  let at = -1; const c = Number(charIndex);
  if (!isFinite(c)) return -1;
  for (let i = 0; i < starts.length; i++) if (starts[i] <= c) at = i;
  return at;
}

// ---------------- building a page ----------------
function makePage(id, lines, picture, more = {}) {
  const good = lines.filter((l) => l && l.tokens && l.tokens.length);
  if (!good.length) return null;
  const words = uniq(good.flatMap((l) => l.tokens.map((t) => t.key).filter(Boolean)).concat(more.words || []));
  return {
    id, lines: good, picture: picture || null,
    t: good.map((l) => closed(l.tokens.map((t) => t.t).join(joiner(more.ctx && more.ctx.code)))).join(joiner(more.ctx && more.ctx.code)),
    en: good.map((l) => (l.en ? closed(l.en) : "")).filter(Boolean).join(" "),
    tr: good.every((l) => l.tr) ? good.map((l) => closed(l.tr)).join(" ") : "",
    say: more.say || guideOf(more.ctx, good),
    words, show: uniq(more.show || []),
  };
}
// With no voice of the language a grown-up reads the page: the sound guides of the page's words, in reading order
// ("la RA-na · som-BRE-ro"). Empty when none of its words has one.
function guideOf(ctx, lines) {
  if (!ctx || typeof ctx.get !== "function") return "";
  const out = [];
  for (const l of lines) for (const tok of l.tokens) {
    if (!tok.key) continue;
    const it = ctx.get(tok.key), say = it && typeof it.say === "string" ? it.say.trim() : "";
    if (say && out[out.length - 1] !== say) out.push(say);
  }
  return out.join(" · ");
}
// One word card on a line of its own ("Hola").
function wordLine(ctx, key) {
  const it = ctx.get(key);
  if (!it || !it.t) return null;
  const tokens = splitWords(it.t, ctx).map((t) => ({ t, key }));
  if (!tokens.length) return null;
  tokens[0].t = upFirst(tokens[0].t, ctx.code);
  return { tokens, en: upFirst(it.en || "", "en"), tr: it.tr ? upFirst(it.tr, "en") : "" };
}
// A pattern the story may build a sentence from: one the translators marked as not yet sure is not used.
function patternOf(ctx, id) {
  const pat = ((ctx.content && ctx.content.phrases) || []).find((p) => p && p.id === id);
  return pat && typeof pat.t === "string" && pat.sure !== false ? pat : null;
}
function patternLine(ctx, id, values) {
  if (!patternOf(ctx, id)) return null;
  const f = fill(ctx, id, values);
  if (!f || !f.tokens.length || /[{}]/.test(f.t)) return null;
  return { tokens: f.tokens, en: f.en || "", tr: f.tr || "" };
}

/**
 * buildStory(ctx, { now, moveOf, outfit }) -> story or null
 * "Today's story": up to six pages.
 *   here    a hello word, and "<today's animal> is here."
 *   mood    today's weather sentence, with the weather sign
 *   wears   "<animal> is wearing <clothes>." with the clothes that suit the weather (none on a cloudy day)
 *   does    "<animal> <action>." (left out for an animal in the plus file's noAction list)
 *   friend  a second animal of today, "… is here.", and a colour or number word with its swatch or dots
 *   bye     a goodbye word
 * A page whose words or pattern the language does not have is left out; fewer than three pages give null.
 * story = { id: "today", title: { t, en }, pages, keys (every item in it), fresh (never-met word cards used) }
 * page  = { id, lines: [{ tokens: [{ t, key }], en, tr }], t, en, tr, say, picture, words, show }
 *   words  the items saved as "seen" when the page is looked at
 *   show   the items whose picture is on the page without a tap (never-met words, and the colour or number)
 * moveOf(animalId) -> "w:hops" and outfit ("w:sunhat" or null) are for tests; the app's own are used otherwise.
 */
export function buildStory(ctx, opts = {}) {
  if (!ctx || !ctx.content || typeof ctx.get !== "function") return null;
  const now = typeof opts.now === "number" ? opts.now : Date.now();
  const rand = typeof ctx.rand === "function" ? ctx.rand : Math.random;
  const weather = ctx.weather || {}, mood = weather.mood || "sunny", night = weather.isDay === false || mood === "clearNight";
  const today = (ctx.animalsToday || []).filter((id) => { const it = ctx.get("a:" + id); return !!it && !!it.t; });
  if (!today.length) return null;
  const who = today[0], whoKey = "a:" + who, whoItem = ctx.get(whoKey);

  const itemOf = (key) => { try { return ctx.store.item(ctx.code, key) || { b: 0, due: 0 }; } catch (e) { return { b: 0, due: 0 }; } };
  const isNew = (key) => !(itemOf(key).b >= 1);
  // 0 ready to look at again, 1 well known, 2 met, 3 never met
  const rank = (key) => { const it = itemOf(key); return !(it.b >= 1) ? 3 : it.due <= now ? 0 : it.b >= 3 ? 1 : 2; };
  let newLeft = MAX_NEW_WORDS; const fresh = [];
  // The best of the candidates that the language has; a never-met word only while the story has room for one.
  function pick(candidates, mix) {
    const have = uniq(candidates.filter(Boolean)).filter((k) => { const it = ctx.get(k); return !!it && !!it.t && (newLeft > 0 || !isNew(k)); });
    if (!have.length) return null;
    const best = Math.min(...have.map(rank)), top = have.filter((k) => rank(k) === best);
    const key = mix && top.length > 1 ? top[Math.floor(rand() * top.length) % top.length] : top[0];
    if (isNew(key)) { newLeft--; fresh.push(key); }
    return key;
  }

  // What matters most for today is chosen first, so the two never-met words go to the weather and the animal.
  let wear = null;
  if (opts.outfit !== undefined) wear = opts.outfit;
  else if ("outfit" in ctx) { try { wear = ctx.outfit; } catch (e) { wear = null; } } else if (CLOTHES_FOR[mood]) wear = "w:" + CLOTHES_FOR[mood];
  const clothes = patternOf(ctx, "wears") ? pick([wear]) : null;
  const moveOf = typeof opts.moveOf === "function" ? opts.moveOf : typeof ctx.moveOf === "function" ? (id) => ctx.moveOf(id) : () => null;
  const noAction = ctx.plus && Array.isArray(ctx.plus.noAction) ? ctx.plus.noAction : [];
  let move = null; try { move = noAction.includes(who) ? null : moveOf(who); } catch (e) { move = null; }
  const action = patternOf(ctx, "does") ? pick([move]) : null;
  const hello = pick(["w:hi"]);
  const others = patternOf(ctx, "here") ? today.slice(1).map((id) => "a:" + id) : [];
  const extra = others.length ? pick(ctx.keys("w", "colours").concat(ctx.keys("w", "numbers")), true) : null;
  const bye = pick(night ? ["w:goodnight", "w:bye", "w:seeyou"] : ["w:bye", "w:seeyou"]);
  const showIf = (key) => (key && fresh.includes(key) ? [key] : []);

  const pages = [];
  const add = (p) => { if (p) pages.push(p); };
  const here = patternLine(ctx, "here", { animal: whoKey });
  add(makePage("here", [hello ? wordLine(ctx, hello) : null, here], `animal:${who}:0`, { ctx, show: showIf(hello), words: [whoKey] }));

  const moodItem = ctx.get("m:" + mood);
  if (moodItem && moodItem.t) {
    add(makePage("mood", [{ tokens: splitWords(moodItem.t, ctx).map((t) => ({ t, key: null })), en: moodItem.en || "", tr: moodItem.tr || "" }],
      moodItem.icon || null, { words: ["m:" + mood], say: moodItem.say || "" }));
  }
  if (clothes) {
    const cell = CLOTHES_CELL[clothes.slice(2)] || 0;
    const line = patternLine(ctx, "wears", { animal: whoKey, clothes });
    if (line) add(makePage("wears", [line], `animal:${who}:${cell}`, { ctx, show: showIf(clothes) }));
  }
  if (action) {
    // Beside a feminine animal an action word takes its feminine form, in the languages that have one (Hebrew).
    const w = ctx.get(action);
    const form = whoItem.g === "f" && w.tf ? { ...w, t: w.tf, tr: w.trf || w.tr, say: w.sayf || w.say } : w;
    const line = patternLine(ctx, "does", { animal: whoKey, action: form });
    if (line) add(makePage("does", [line], `animal:${who}:1`, { ctx, show: showIf(action) }));
  }
  if (others.length) {
    const best = Math.min(...others.map(rank)), friend = others.find((k) => rank(k) === best);
    const line = patternLine(ctx, "here", { animal: friend });
    if (line) add(makePage("friend", [line, extra ? wordLine(ctx, extra) : null], `animal:${friend.slice(2)}:0`, { ctx, show: extra ? [extra] : [] }));
  }
  if (bye) add(makePage("bye", [wordLine(ctx, bye)], `animal:${who}:${night ? 5 : 0}`, { ctx, show: showIf(bye) }));

  if (pages.length < MIN_PAGES) return null;
  const todayLine = ctx.plus && ctx.plus.prompts && ctx.plus.prompts.today;
  return {
    id: "today", title: { t: todayLine && todayLine.t ? upFirst(todayLine.t, ctx.code) : "", en: "Today's story" },
    pages, keys: uniq(pages.flatMap((p) => p.words)), fresh: fresh.filter((k) => pages.some((p) => p.words.includes(k))),
  };
}

// ---------------- stories written by hand (the plus file) ----------------
/**
 * validateStory(ctx, raw) -> a list of what is wrong, in plain words; empty when the story can be shown.
 * A story may only use word cards the language file has ("w:<id>"), so every word can be tapped, heard and saved.
 */
export function validateStory(ctx, raw) {
  const bad = [];
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return ["the story is not an object"];
  if (typeof raw.id !== "string" || !raw.id) bad.push("the story has no id");
  if (!Array.isArray(raw.pages) || !raw.pages.length) { bad.push("the story has no pages"); return bad; }
  if (raw.pages.length > 12) bad.push("the story has more than 12 pages");
  raw.pages.forEach((p, i) => {
    const n = "page " + (i + 1);
    if (!p || typeof p !== "object") { bad.push(n + " is not an object"); return; }
    if (typeof p.t !== "string" || !p.t.trim()) bad.push(n + " has no words in the language");
    if (p.picture != null && (typeof p.picture !== "string" || !PICTURE.test(p.picture))) bad.push(n + " has a picture the app does not have");
    if (p.words != null && !Array.isArray(p.words)) bad.push(n + ": words is not a list");
    for (const k of Array.isArray(p.words) ? p.words : []) {
      if (typeof k !== "string" || !k.startsWith("w:") || !ctx.get(k)) bad.push(n + " uses a word that is not in the language file: " + String(k));
    }
  });
  return bad;
}
// Marks the words of the sentence that belong to a word card, so a tap can show its picture. A card's words are
// looked for as they are written; when the sentence drops the card's first word ("un", "la"), the rest is tried.
function linkTokens(ctx, text, keys) {
  const tokens = splitWords(text, ctx).map((t) => ({ t, key: null })), loose = [];
  for (const key of keys) {
    const it = ctx.get(key), want = splitWords(bare(it.t), ctx);
    const tries = want.length > 1 ? [want, want.slice(1)] : [want];
    let hit = false;
    for (const run of tries) {
      for (let i = 0; i + run.length <= tokens.length && !hit; i++) {
        if (run.every((w, j) => !tokens[i + j].key && bare(tokens[i + j].t) === w)) { run.forEach((_, j) => { tokens[i + j].key = key; }); hit = true; }
      }
      if (hit) break;
    }
    if (!hit) loose.push(key);
  }
  return { tokens, loose };
}
/** authoredStories(ctx) -> the plus file's stories that pass validateStory, ready to show (same shape as buildStory's). */
export function authoredStories(ctx) {
  const list = ctx && ctx.plus && Array.isArray(ctx.plus.stories) ? ctx.plus.stories : [], out = [], ids = new Set();
  for (const raw of list) {
    let ok = false; try { ok = validateStory(ctx, raw).length === 0; } catch (e) { ok = false; }
    if (!ok || ids.has(raw.id)) continue;
    const pages = [];
    for (const [i, p] of raw.pages.entries()) {
      const keys = uniq(Array.isArray(p.words) ? p.words : []);
      const { tokens, loose } = linkTokens(ctx, p.t.trim(), keys);
      const isNew = (k) => { try { return !(ctx.store.item(ctx.code, k).b >= 1); } catch (e) { return true; } };
      const page = makePage("p" + (i + 1), [{ tokens, en: typeof p.en === "string" ? p.en : "", tr: typeof p.tr === "string" ? p.tr : "" }], p.picture || null,
        { ctx, words: keys, say: typeof p.say === "string" ? p.say : "", show: loose.concat(keys.filter((k) => !loose.includes(k) && isNew(k))) });
      if (page) pages.push(page);
    }
    if (!pages.length) continue;
    ids.add(raw.id);
    const title = raw.title && typeof raw.title === "object" ? raw.title : {};
    out.push({ id: raw.id, title: { t: typeof title.t === "string" ? title.t : "", en: typeof title.en === "string" ? title.en : "" },
      pages, keys: uniq(pages.flatMap((p) => p.words)), fresh: [] });
  }
  return out;
}

/**
 * questionRounds(ctx, story) -> up to two picture questions about the story: who was in it (an animal), and what
 * was in it (a word card with a picture). They are the runner's ordinary rounds and are saved in the ordinary way.
 */
export function questionRounds(ctx, story) {
  const out = [], tried = new Set();
  const ask = (key) => {
    if (out.length >= 2 || tried.has(key)) return;
    tried.add(key);
    const it = ctx.get(key);
    if (!it || !it.icon) return;
    let r = null; try { r = choiceRound(ctx, key, { prompt: "hear", answers: "picture" }); } catch (e) { r = null; }
    if (r) out.push(r);
  };
  const animals = story.keys.filter((k) => k.startsWith("a:")), words = story.keys.filter((k) => k.startsWith("w:"));
  if (animals.length) ask(animals[0]);
  for (const k of words) ask(k);
  for (const k of animals.slice(1)) ask(k);
  return out;
}

// ---------------- reading aloud ----------------
let speakModule; // undefined until asked for; null when it cannot be had
async function speakHelper() {
  if (speakModule === undefined) { try { speakModule = await import("../speak.js"); } catch (e) { speakModule = null; } }
  return speakModule;
}
// The voice of this language on this device, chosen by the app's own rule (speak.js pickVoice), or null.
function voiceOf(ctx, m) {
  try {
    if (!m || typeof m.pickVoice !== "function" || !window.speechSynthesis || typeof window.SpeechSynthesisUtterance === "undefined") return null;
    const wanted = (ctx.content.language && ctx.content.language.voices) || [];
    return m.pickVoice(window.speechSynthesis.getVoices() || [], wanted) || null;
  } catch (e) { return null; }
}
/**
 * narrate(ctx, page, { slow, onWord(index), onEnd() }) -> cancel()
 * Reads the page. onWord is called only when the voice itself says which word it has reached; a voice that says
 * nothing about words leaves the whole sentence lit. Without a voice of the language nothing is said at all.
 */
function narrate(ctx, page, { slow, onWord, onEnd }) {
  let done = false, timer = 0;
  const finish = () => { if (done) return; done = true; clearTimeout(timer); onEnd(); };
  const sp = spokenOf(page);
  let slowly = slow === true;
  if (slow == null) { try { slowly = ctx.store.settings().slow === true; } catch (e) { slowly = false; } }
  (async () => {
    let voice = null;
    if (ctx.hasVoice) { const m = await speakHelper(); if (done) return; voice = voiceOf(ctx, m); }
    if (!voice) {
      try { await ctx.say(sp.text, { slow: slowly }); } catch (e) { /* nothing was said */ }
      finish();
      return;
    }
    try {
      ctx.stopSaying();
      const u = new window.SpeechSynthesisUtterance(sp.text);
      u.voice = voice; u.lang = voice.lang; u.rate = slowly ? 0.6 : 0.9; u.pitch = 1;
      u.onboundary = (e) => {
        if (done || !e || (e.name && e.name !== "word")) return;
        const i = tokenAt(sp.starts, e.charIndex);
        if (i >= 0) onWord(i);
      };
      u.onend = finish; u.onerror = finish;
      finish.utterance = u; // kept so the browser does not drop it before it ends
      window.speechSynthesis.speak(u);
      timer = setTimeout(finish, 8000 + sp.text.length * (slowly ? 350 : 200)); // some browsers never say "ended"
    } catch (e) { finish(); }
  })();
  return () => { if (done) return; done = true; clearTimeout(timer); try { ctx.stopSaying(); } catch (e) { /* no speech */ } };
}

// ---------------- the screen ----------------
const CSS = `
.lp-story{background:var(--group);border-radius:18px;padding:12px 14px 16px}
.lp-story-menu{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:10px;width:100%}
.lp-story-pick{width:100%;min-height:120px;padding:12px 8px;border-radius:18px;background:color-mix(in srgb,var(--accent) 8%,var(--group));border:2px solid var(--rule);color:inherit;
  display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;text-align:center;font:700 1.0625rem/1.25 var(--round)}
.lp-story-page{display:flex;flex-direction:column;align-items:center;gap:10px}
.lp-story-text{width:100%;border-radius:16px;padding:6px 4px;border:3px solid transparent}
.lp-story-text.is-reading{border-color:var(--accent);border-style:dashed;background:color-mix(in srgb,var(--accent) 9%,var(--group))}
.lp-story-line{display:flex;flex-wrap:wrap;justify-content:center;gap:6px;margin:0 0 4px}
.lp-story-word{min-height:48px;min-width:44px;padding:4px 10px;border-radius:12px;background:transparent;color:inherit;border:2px solid transparent;
  font:700 1.5rem/1.2 var(--round);text-decoration:underline dotted;text-underline-offset:6px;overflow-wrap:anywhere}
.lp-story-word.is-now{border-color:var(--accent);background:color-mix(in srgb,var(--accent) 16%,var(--group));text-decoration:underline solid}
.lp-story-word[aria-pressed="true"]{border-color:var(--rule)}
.lp-story-tr{margin:0 0 6px;text-align:center}
.lp-story-pop{min-height:1.5em;width:100%}
.lp-story-card{display:flex;align-items:center;justify-content:center;gap:12px;padding:10px 12px;border-radius:14px;background:color-mix(in srgb,var(--accent) 10%,var(--group))}
.lp-story-show{display:flex;flex-wrap:wrap;justify-content:center;gap:10px;width:100%}
.lp-story-show li{display:flex;flex-direction:column;align-items:center;gap:4px;padding:8px 10px;border-radius:14px;border:2px solid var(--rule)}
.lp-story-self,.lp-story-check{min-height:48px;padding:0 14px;border-radius:14px;background:transparent;color:var(--accent);box-shadow:inset 0 0 0 2px var(--accent);font:700 1rem/1.2 var(--round)}
.lp-story-self[aria-pressed="true"]{background:var(--accent);color:var(--accent-ink)}
.lp-story-guide{font:700 1.375rem/1.25 var(--round);text-align:center;margin:0}
.lp-story-nav{display:flex;gap:12px;width:100%}
.lp-story-nav>*{flex:1 1 120px}
@media (prefers-reduced-motion:no-preference){html:not(.calm) .lp-story-word{transition:background-color .15s,border-color .15s}}
`;
function ensureCss() {
  if (typeof document === "undefined" || document.getElementById("lpStoryCss")) return;
  const st = document.createElement("style"); st.id = "lpStoryCss"; st.textContent = CSS; document.head.appendChild(st);
}
const SPEAKER_SVG = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 10v4h3.5l4.5 4V6L7.5 10z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg>`;

function mount(el, ctx) {
  ensureCss();
  let gone = false, leaveView = null;
  const root = h("div", { class: "lp-story", dir: "ltr", "data-lp-story": "1" });
  el.appendChild(root);
  const setting = (name) => { try { return ctx.store.settings()[name]; } catch (e) { return undefined; } };
  const noPeek = ctx.code === "en"; // learning English: the page is English already
  const peekAlways = () => !noPeek && setting("peek") === "always";
  const closeBtn = () => h("button", { type: "button", class: "lp-close", "aria-label": "Close. Your words are saved.", onclick: () => ctx.close() }, h("span", { "aria-hidden": "true", text: "✕" }));
  function clear() {
    if (typeof leaveView === "function") { try { leaveView(); } catch (e) { /* leaving must always work */ } }
    leaveView = null;
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    root.textContent = "";
  }
  const titleOf = (story) => (story.title.t ? ctx.text(story.title.t) : story.title.en || "A story");

  // ---- choosing a story (only when the language brings its own as well) ----
  function menu() {
    clear();
    const today = buildStory(ctx), mine = authoredStories(ctx);
    const head = h("h2", { class: "lp-title", tabindex: "-1", text: "Story time" });
    const list = h("ul", { class: "lp-story-menu" });
    if (today) {
      list.appendChild(h("li", null, h("button", { type: "button", class: "lp-story-pick", "data-lp-story-pick": "today", onclick: () => read(today, true) },
        ctx.picture(today.pages[0].picture, 72), h("span", { text: "Today's story" }))));
    }
    for (const s of mine) {
      list.appendChild(h("li", null, h("button", { type: "button", class: "lp-story-pick", "data-lp-story-pick": s.id, onclick: () => read(s, true) },
        ctx.picture(s.pages[0].picture || (s.keys[0] || null), 72), h("span", null, titleOf(s)))));
    }
    root.append(h("div", { class: "lp-top" }, closeBtn(), head));
    if (list.children.length) root.append(list);
    else root.append(h("p", { class: "lp-ask", text: "The story is not ready today. Look again tomorrow." }));
  }

  // ---- reading ----
  function read(story, fromMenu) {
    clear();
    let at = 0, cancel = null, self = setting(SELF_SETTING) === true, heard = false;
    const started = Date.now(), saved = new Set();
    let canSelf = false;
    try { canSelf = story.keys.some((k) => ctx.store.level(ctx.code, k) >= 3); } catch (e) { canSelf = false; }
    if (!canSelf) self = false;

    const dots = h("ol", { class: "lp-dots", dir: "ltr" });
    const body = h("div", { class: "lp-story-page" });
    const peekBox = h("p", { class: "lp-peektext", hidden: true });
    const guideBox = h("p", { class: "lp-story-guide", hidden: true });
    const replayBtn = h("button", { type: "button", class: "lp-tool lp-replay", "aria-label": "Hear the page", onclick: () => hear(false) });
    replayBtn.innerHTML = SPEAKER_SVG;
    const slowBtn = h("button", { type: "button", class: "lp-tool lp-turtlebtn", "aria-label": "Hear the page slowly", onclick: () => hear(true) }, h("span", { "aria-hidden": "true", text: "🐢" }));
    const guideBtn = h("button", { type: "button", class: "lp-tool lp-story-guidebtn", "aria-label": "Sound guide", "aria-expanded": "false",
      onclick: () => { guideBox.hidden = !guideBox.hidden; guideBtn.setAttribute("aria-expanded", String(!guideBox.hidden)); } }, h("span", { "aria-hidden": "true", class: "lp-abc", text: "abc" }));
    const peekBtn = h("button", { type: "button", class: "lp-tool lp-peek", "aria-label": "Peek at the English", "aria-expanded": "false",
      onclick: () => { peekBox.hidden = !peekBox.hidden; peekBtn.setAttribute("aria-expanded", String(!peekBox.hidden)); } }, h("span", { "aria-hidden": "true", text: "👀" }));
    const checkBtn = h("button", { type: "button", class: "lp-story-check", "data-lp-story-check": "1", hidden: true, onclick: () => { heard = true; tools(); hear(false); } }, "I read it. Now let me hear it");
    const selfBtn = h("button", { type: "button", class: "lp-story-self", "data-lp-story-self": "1", "aria-pressed": String(self), hidden: !canSelf,
      onclick: () => {
        self = !self; heard = false;
        try { ctx.store.setSetting(SELF_SETTING, self); } catch (e) { /* the choice still holds for this story */ }
        selfBtn.setAttribute("aria-pressed", String(self));
        if (self) hush(); tools();
      } }, "I'll read it myself");
    const back = h("button", { type: "button", class: "lp-next lp-quiet", "data-lp-story-nav": "back", onclick: () => go(at - 1) }, "Back");
    const next = h("button", { type: "button", class: "lp-next", "data-lp-story-nav": "next", onclick: () => (at + 1 < story.pages.length ? go(at + 1) : finish()) }, "Next");
    root.append(
      h("div", { class: "lp-top" }, closeBtn(), h("h2", { class: "lp-title", tabindex: "-1" }, titleOf(story)), dots),
      h("div", { class: "lp-tools" }, selfBtn, checkBtn, replayBtn, slowBtn, guideBtn, peekBtn),
      peekBox, guideBox, body, h("div", { class: "lp-story-nav" }, back, next));

    let textBox = null, wordEls = [], pop = null;
    const flat = () => story.pages[at].lines.flatMap((l) => l.tokens);
    function light(i) {
      if (!textBox) return;
      textBox.classList.toggle("is-reading", i === "all");
      wordEls.forEach((b, j) => b.classList.toggle("is-now", j === i));
    }
    function hush() { if (cancel) { cancel(); cancel = null; } light(-1); }
    function tools() {
      const page = story.pages[at], voice = ctx.hasVoice, hidden = self && !heard;
      replayBtn.hidden = !voice || hidden; slowBtn.hidden = !voice || hidden;
      checkBtn.hidden = !voice || !hidden;
      guideBtn.hidden = voice || !page.say;
      peekBtn.hidden = !page.en || peekAlways() || noPeek;
    }
    function hear(slow) {
      hush();
      const mine = at;
      light("all"); // the whole sentence, until the voice itself says which word it is on
      cancel = narrate(ctx, story.pages[at], {
        slow: slow ? true : null,
        onWord: (i) => { if (!gone && mine === at) light(i); },
        onEnd: () => { cancel = null; if (!gone && mine === at) light(-1); },
      });
    }
    // "Seen" is saved once for each item on each page in one reading, however often the page is heard or tapped.
    function seen(key) {
      const id = at + "|" + key;
      if (!key || saved.has(id)) return;
      saved.add(id);
      try { ctx.store.record(ctx.code, key, { result: "seen" }); } catch (e) { /* saving must not stop the story */ }
    }
    function tap(i) {
      const tokens = flat(), tok = tokens[i];
      if (!tok) return;
      hush();
      wordEls.forEach((b, j) => b.setAttribute("aria-pressed", String(j === i)));
      // A name of several words is said whole.
      let a = i, b = i;
      if (tok.key) { while (a > 0 && tokens[a - 1].key === tok.key) a--; while (b + 1 < tokens.length && tokens[b + 1].key === tok.key) b++; }
      const words = tokens.slice(a, b + 1).map((t) => t.t).join(joiner(ctx.code));
      pop.textContent = "";
      const it = tok.key ? ctx.get(tok.key) : null;
      if (it) {
        seen(tok.key);
        pop.appendChild(h("div", { class: "lp-story-card", "data-lp-key": tok.key }, it.icon ? ctx.picture(tok.key, 88) : null, wordBlock(ctx, tok.key, { size: "mid", guide: true })));
      } else pop.appendChild(h("div", { class: "lp-story-card" }, ctx.text(bare(words) ? words : tok.t, "lp-mid")));
      ctx.say(plain(words));
    }
    function draw() {
      const page = story.pages[at];
      body.textContent = "";
      dots.textContent = "";
      story.pages.forEach((p, i) => dots.appendChild(h("li", { class: i < at ? "is-done" : i === at ? "is-now" : "" })));
      dots.setAttribute("aria-label", `Page ${at + 1} of ${story.pages.length}`);
      wordEls = [];
      textBox = h("div", { class: "lp-story-text", "aria-live": "polite", "data-lp-story-page": page.id });
      for (const line of page.lines) {
        const p = h("p", { class: "lp-story-line", lang: ctx.code, dir: ctx.dir });
        for (const tok of line.tokens) {
          const b = h("button", { type: "button", class: "lp-story-word", lang: ctx.code, dir: ctx.dir, "data-lp-token": wordEls.length, "data-lp-key": tok.key || null, "aria-pressed": "false" }, tok.t);
          const i = wordEls.length;
          b.addEventListener("click", () => tap(i));
          wordEls.push(b); p.appendChild(b);
        }
        textBox.appendChild(p);
        if (line.tr) textBox.appendChild(h("p", { class: "la-tr lp-story-tr", text: line.tr }));
      }
      // Arrow keys step through the words in reading order (for Hebrew the next word is to the left).
      textBox.addEventListener("keydown", (e) => {
        const fwd = ctx.dir === "rtl" ? "ArrowLeft" : "ArrowRight", bwd = ctx.dir === "rtl" ? "ArrowRight" : "ArrowLeft";
        const step = e.key === fwd || e.key === "ArrowDown" ? 1 : e.key === bwd || e.key === "ArrowUp" ? -1 : 0;
        const from = wordEls.indexOf(document.activeElement);
        if (!step || from < 0) return;
        e.preventDefault();
        wordEls[(from + step + wordEls.length) % wordEls.length].focus();
      });
      pop = h("div", { class: "lp-story-pop", role: "status", "aria-live": "polite" });
      const show = h("ul", { class: "lp-story-show", "aria-label": "Words on this page" });
      for (const k of page.show) {
        if (!ctx.get(k)) continue;
        show.appendChild(h("li", { "data-lp-show": k }, ctx.picture(k, 72), wordBlock(ctx, k, { guide: true })));
      }
      body.append(...[page.picture ? ctx.picture(page.picture, 150) : null, textBox, pop, show.children.length ? show : null].filter(Boolean));
      peekBox.textContent = page.en || ""; peekBox.hidden = !(page.en && peekAlways());
      peekBtn.setAttribute("aria-expanded", String(!peekBox.hidden));
      guideBox.textContent = page.say || ""; guideBox.hidden = true; guideBtn.setAttribute("aria-expanded", "false");
      back.hidden = at === 0 && !fromMenu;
      back.textContent = at === 0 ? "Stories" : "Back";
      next.textContent = at + 1 < story.pages.length ? "Next" : "The end";
      heard = false; tools();
      for (const k of page.words) seen(k);
      if (!self && ctx.hasVoice) hear(false);
    }
    function go(to) {
      hush();
      if (to < 0) { if (fromMenu) menu(); return; }
      at = Math.max(0, Math.min(story.pages.length - 1, to));
      draw();
    }
    function finish() {
      const rounds = questionRounds(ctx, story);
      clear();
      const again = () => { const s = story.id === "today" ? buildStory(ctx) || story : story; read(s, fromMenu); };
      if (!rounds.length) {
        const head = h("h3", { class: "lp-endtitle", tabindex: "-1", text: "The end" });
        root.append(h("div", { class: "lp-top" }, closeBtn(), h("h2", { class: "lp-title" }, titleOf(story))),
          h("div", { class: "lp-card lp-end", "data-lp-story-end": "1" }, head, h("p", { class: "lp-ask", text: "You read the whole story." }),
            h("div", { class: "lp-row lp-two" },
              h("button", { type: "button", class: "lp-next lp-quiet", "data-lp-end": "again", onclick: again }, "Again"),
              h("button", { type: "button", class: "lp-next", "data-lp-end": "done", onclick: () => ctx.close() }, "Done"))));
        try { head.focus(); } catch (e) { /* ignore */ }
        return;
      }
      const stop = runRounds(root, ctx, rounds, { title: "Who was it? What was it?", onAgain: again, onDone: () => ctx.close(), onClose: () => ctx.close() });
      leaveView = stop;
    }

    leaveView = () => {
      hush();
      try { ctx.store.addTime(ctx.code, Math.min(20 * 60, Math.round((Date.now() - started) / 1000))); } catch (e) { /* never break leaving */ }
    };
    draw();
  }

  const mine = authoredStories(ctx), today = buildStory(ctx);
  if (mine.length || !today) menu(); else read(today, false);

  return () => {
    if (gone) return;
    gone = true;
    clear();
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "story",
  title: "Story time",
  icon: "wx:rainbow",
  order: 6,
  // There is a story to tell when today's can be made or the language brings one of its own.
  available(ctx) {
    try { return !!buildStory(ctx) || authoredStories(ctx).length > 0; } catch (e) { return false; }
  },
  mount,
};
