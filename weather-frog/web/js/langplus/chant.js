// Language Animals "plus", game 13: Count and Colour Chant.
//
// The animals chant the numbers 1 to 10 (the dots appear one by one), the colours (the swatches light up) and,
// when the plus file has one, a four-line rhyme, over a soft beat made here in code (80 beats a minute; no sound
// files). Each chant has three passes:
//   1 "listen"    every word is said and its picture lit
//   2 "together"  the same again, for saying along with the animals
//   3 "my turn"   every second word is left silent for one beat with only its dots or swatch showing, so the child
//                 can say it, and is then said as the answer
// Nothing is right or wrong and nothing is counted. A word is saved as "seen" once each time a chant is opened.
// Speech is never forced onto the beat (a computer voice starts when it likes): one word is said, the chant waits
// for it to end, then waits for the next beat. The drum pad is pure play. With the beat sound off, with no sound
// at all, or with no voice for the language (then a grown-up chants from the sound guide), the chant still runs
// on screen. Nothing here reads a clock: the beat is a chain of timers, so a pass cannot run fast or get stuck.
import { h, wordBlock } from "./runner.js";
import { graphemes } from "./script.js";

export const BPM = 80;
export const BEAT_MS = Math.round(60000 / BPM); // 750
export const PASSES = ["listen", "together", "mine"];
export const MAX_NUMBERS = 10;
export const MAX_LINES = 4;
export const MIN_WORDS = 2;     // a chant of one word is not a chant
export const QUIET_BEATS = 2;   // how long a word stays lit when nothing could be spoken
export const ICON = "dots:3";
const PASS_NAME = { listen: "Listen", together: "Together", mine: "My turn" };
const PASS_SAYS = {
  listen: "Listen to the animals.",
  together: "Say it together with the animals!",
  mine: "Your turn! When a word is missing, you say it.",
};
const AFTER = {
  listen: "Now let's say it together!",
  together: "Now it's your turn!",
  mine: "You chanted with the animals!",
};
let beatSound = true; // the "Beat sound" switch, remembered while the page is open

// ---------------- what there is to chant ----------------
function groupKeys(ctx, group) {
  let keys = [];
  try { keys = ctx.keys("w", group) || []; } catch (e) { keys = []; }
  return keys.filter((k) => { const it = ctx.get(k); return !!it && typeof it.t === "string" && it.t.trim() !== ""; });
}
/** The number words in counting order (by their dots picture when every one has one, else file order), ten at most. */
export function numberKeys(ctx) {
  const list = groupKeys(ctx, "numbers").map((k, i) => { const m = /^dots:(\d+)$/.exec(String(ctx.get(k).icon || "")); return { k, i, n: m ? Number(m[1]) : null }; });
  if (list.length && list.every((x) => x.n != null)) list.sort((a, b) => a.n - b.n || a.i - b.i);
  return list.slice(0, MAX_NUMBERS).map((x) => x.k);
}
/** The colour words, in file order. */
export const colourKeys = (ctx) => groupKeys(ctx, "colours");
/** The lines of the rhyme in the plus file (four at most); none when the file has no rhyme. */
export function rhymeLines(ctx) {
  const list = ctx && ctx.plus && Array.isArray(ctx.plus.chant) ? ctx.plus.chant : [];
  return list.filter((l) => l && typeof l.t === "string" && l.t.trim() !== "").slice(0, MAX_LINES)
    .map((l) => ({ key: null, t: l.t.trim(), en: typeof l.en === "string" ? l.en : "", say: l.say || null, tr: l.tr || null, icon: null }));
}
function wordItem(ctx, key) {
  const it = ctx.get(key);
  return { key, t: it.t, en: it.en || "", say: it.say || null, tr: it.tr || null, icon: it.icon || null };
}
/**
 * chants(ctx) -> [{ id: "numbers" | "colours" | "rhyme", title, icon, items: [{ key, t, en, say, tr, icon }] }]
 * Only the chants this language can do. A rhyme line has key null: lines are not words and are never saved.
 */
export function chants(ctx) {
  const out = [];
  const nums = numberKeys(ctx), cols = colourKeys(ctx), lines = rhymeLines(ctx);
  if (nums.length >= MIN_WORDS) out.push({ id: "numbers", title: "Numbers", icon: ICON, items: nums.map((k) => wordItem(ctx, k)) });
  if (cols.length >= MIN_WORDS) { const items = cols.map((k) => wordItem(ctx, k)); out.push({ id: "colours", title: "Colours", icon: items[0].icon || cols[0], items }); }
  if (lines.length) {
    const who = ((ctx && ctx.animalsToday) || [])[0];
    out.push({ id: "rhyme", title: "Rhyme", icon: who ? "animal:" + who : ICON, items: lines });
  }
  return out;
}
/** How many beats a "my turn" gap lasts: one for a word, one for each word of a line (two at least). */
export function gapBeats(item) {
  if (item && item.key) return 1;
  const t = String((item && item.t) || ""), words = t.split(/\s+/).filter(Boolean).length;
  // Chinese and Japanese lines have no spaces: one beat for about every two characters.
  const spaceless = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]/u.test(t) ? Math.ceil(graphemes(t).filter((g) => /\p{L}/u.test(g)).length / 2) : 0;
  return Math.max(2, words, spaceless);
}
/**
 * sequence(items, pass) -> [{ index, key, gap, beats }] in chanting order.
 * "listen" and "together": no gaps. "mine": every second item (the 2nd, 4th, …) is a gap: silent for `beats`
 * beats with its picture showing, then said as the answer. Every item is said in every pass.
 */
export function sequence(items, pass) {
  const mine = pass === "mine";
  return (items || []).map((it, index) => {
    const gap = mine && index % 2 === 1;
    return { index, key: (it && it.key) || null, gap, beats: gap ? gapBeats(it) : 0 };
  });
}

// ---------------- the beat ----------------
/**
 * makeBeat({ beatMs, AudioCtx, onBeat }) -> the beat: short soft ticks made with Web Audio oscillators.
 *   start()        tick now, then one tick every beatMs      stop()   no more ticks; every sounding node is stopped
 *   wait(n)        Promise that ends n ticks from now (at once when the beat is not running)
 *   drum()         one low tap for the drum pad              setSound(on) / soundOn()
 *   close()        stop() and give the audio back to the device; nothing can sound after it
 *   live() / count() / running()   for tests
 * Without Web Audio (or when it fails) every call still works; there is just no sound.
 */
export function makeBeat({ beatMs = BEAT_MS, AudioCtx = null, onBeat = null } = {}) {
  const ms = Math.max(1, Number(beatMs) || BEAT_MS);
  const live = new Set();
  let ac = null, timer = 0, count = 0, running = false, sound = true, closed = false, waiters = [];

  function audio() {
    if (ac || closed) return ac;
    const C = AudioCtx || (typeof window !== "undefined" && (window.AudioContext || window.webkitAudioContext)) || null;
    if (!C) return null;
    try { ac = new C(); } catch (e) { ac = null; }
    return ac;
  }
  function drop(node) {
    live.delete(node);
    try { node.o.disconnect(); } catch (e) { /* already gone */ }
    try { node.g.disconnect(); } catch (e) { /* already gone */ }
  }
  function silence() {
    for (const node of Array.from(live)) {
      try { node.o.onended = null; node.o.stop(); } catch (e) { /* never started or already over */ }
      drop(node);
    }
  }
  function tone(freq, peak, len, type) {
    if (!sound || closed) return false;
    const a = audio();
    if (!a) return false;
    try {
      if (a.state === "suspended" && typeof a.resume === "function") { const p = a.resume(); if (p && typeof p.catch === "function") p.catch(() => {}); }
      const o = a.createOscillator(), g = a.createGain(), t = Number(a.currentTime) || 0;
      o.type = type || "sine";
      o.frequency.setValueAtTime(freq, t);
      g.gain.setValueAtTime(0.0001, t);
      g.gain.exponentialRampToValueAtTime(peak, t + 0.008);
      g.gain.exponentialRampToValueAtTime(0.0001, t + len);
      o.connect(g); g.connect(a.destination);
      const node = { o, g };
      live.add(node);
      o.onended = () => drop(node);
      o.start(t); o.stop(t + len + 0.02);
      return true;
    } catch (e) { return false; }
  }
  function tick() {
    count++;
    tone(count % 4 === 1 ? 660 : 520, 0.05, 0.07); // the first of every four is a little higher
    const due = [];
    waiters = waiters.filter((w) => { w.left--; if (w.left <= 0) { due.push(w); return false; } return true; });
    for (const w of due) w.resolve();
    if (typeof onBeat === "function") { try { onBeat(count); } catch (e) { /* the pulse is only decoration */ } }
  }
  function loop() { timer = setTimeout(() => { if (!running) return; tick(); loop(); }, ms); }
  function stop() {
    running = false;
    clearTimeout(timer); timer = 0;
    const left = waiters; waiters = [];
    for (const w of left) w.resolve();
    silence();
  }
  return {
    start() { stop(); if (closed) return; running = true; count = 0; tick(); loop(); },
    stop,
    wait(n = 1) {
      if (!running) return Promise.resolve();
      return new Promise((resolve) => waiters.push({ left: Math.max(1, Math.floor(Number(n)) || 1), resolve }));
    },
    drum() { return tone(165, 0.09, 0.13, "triangle"); },
    setSound(on) { sound = on !== false; if (!sound) silence(); },
    soundOn: () => sound,
    close() {
      stop(); closed = true;
      if (ac && typeof ac.close === "function") { try { const p = ac.close(); if (p && typeof p.catch === "function") p.catch(() => {}); } catch (e) { /* already closed */ } }
      ac = null;
    },
    live: () => live.size, count: () => count, running: () => running,
  };
}

// ---------------- how it looks (added to the page once; no file of its own to fetch) ----------------
const CSS = `
.chant-card,.chant-play{display:flex;flex-direction:column;align-items:center;gap:12px;background:var(--group);border-radius:18px;padding:12px 14px 16px}
.chant-picks{display:grid;grid-template-columns:repeat(auto-fill,minmax(120px,1fr));gap:10px;width:100%}
.chant-pick{width:100%;min-height:120px;padding:10px 8px;border-radius:18px;background:color-mix(in srgb,var(--accent) 8%,var(--group));border:2px solid var(--rule);color:inherit;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;font:700 1rem/1.25 var(--round)}
.chant-top{display:flex;align-items:center;gap:10px;width:100%}
.chant-top h2{flex:1 1 auto;min-width:0;margin:0;font:700 1.125rem/1.25 var(--round)}
.chant-passes{display:flex;gap:8px;width:100%;direction:ltr}
.chant-passes li{flex:1 1 0;min-width:0}
.chant-pass{width:100%;min-height:52px;padding:4px 6px;border-radius:14px;background:transparent;color:var(--accent);box-shadow:inset 0 0 0 2px var(--accent);font:700 1rem/1.2 var(--round)}
.chant-pass[aria-pressed="true"]{background:var(--accent);color:var(--accent-ink)}
.chant-pass.chant-nextup{box-shadow:inset 0 0 0 4px var(--accent)}
.chant-pass.chant-nextup::after{content:" ▶"}
.chant-now{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;min-height:200px;width:100%;text-align:center}
.chant-line{font:700 1.5rem/1.3 var(--round);overflow-wrap:anywhere}
.chant-yourturn{display:inline-flex;align-items:center;gap:6px;padding:6px 14px;border-radius:999px;border:3px dashed var(--accent);font:700 1.125rem/1.2 var(--round)}
.chant-items{display:flex;flex-wrap:wrap;justify-content:center;gap:8px;width:100%}
.chant-item{min-width:56px;min-height:56px;padding:4px;border-radius:14px;border:3px solid transparent;background:transparent;color:inherit;display:flex;align-items:center;justify-content:center}
.chant-item.is-wait{opacity:.4}
.chant-play[data-chant-open="numbers"] .chant-item.is-wait{opacity:1}
.chant-play[data-chant-open="numbers"] .chant-item.is-wait .la-pic>*{visibility:hidden}
.chant-item.is-lit{border-color:var(--accent);border-style:solid;background:color-mix(in srgb,var(--accent) 14%,var(--group))}
.chant-item.is-lit.is-gap{border-style:dashed}
.chant-item.is-done{border-color:var(--rule)}
.chant-linetile{flex:1 1 100%;justify-content:flex-start;padding:8px 10px;font:600 1rem/1.3 var(--round);text-align:start}
.chant-tools{display:flex;flex-wrap:wrap;align-items:center;justify-content:center;gap:12px;width:100%}
.chant-drum{width:96px;height:96px;border-radius:48px;background:var(--accent);color:var(--accent-ink);font-size:2.5rem;line-height:1;display:inline-flex;align-items:center;justify-content:center}
.chant-switch{min-height:48px;padding:0 14px;border-radius:24px;background:transparent;color:var(--plain-ink);box-shadow:inset 0 0 0 2px var(--rule);font:600 .9375rem/1.2 var(--round)}
.chant-status{min-height:1.5em;margin:0;text-align:center;font:600 1.0625rem/1.3 var(--round)}
.chant-en{margin:0;color:var(--muted)}
@media (prefers-reduced-motion:no-preference){
  html:not(.calm) .chant-pulse{animation:chant-pulse .28s ease-out 1}
  html:not(.calm) .chant-item{transition:opacity .25s,border-color .2s,background-color .2s}
}
@keyframes chant-pulse{0%{transform:scale(1)}40%{transform:scale(1.08)}100%{transform:scale(1)}}
`;
function addStyles() {
  try {
    if (document.querySelector("style[data-chant-css]")) return;
    const s = document.createElement("style");
    s.setAttribute("data-chant-css", "1");
    s.textContent = CSS;
    document.head.appendChild(s);
  } catch (e) { /* the chant still works without its own styles */ }
}

// ---------------- the game ----------------
function settingsOf(ctx) { try { return (ctx.settings ? ctx.settings() : ctx.store.settings()) || {}; } catch (e) { return {}; } }

/**
 * mountChant(el, ctx, { beatMs }) -> unmount function (safe to call twice).
 * Shows the chooser (numbers, colours, rhyme); choosing one starts its "listen" pass.
 */
export function mountChant(el, ctx, { beatMs = BEAT_MS } = {}) {
  addStyles();
  const started = Date.now();
  let gone = false, turn = 0, chant = null, seen = new Set(), tiles = [], view = null, peekOpen = false, shown = -1;
  const root = h("div", { class: "lp-chant", "data-chant-game": "1" });
  el.appendChild(root);
  const calm = () => { try { return ctx.reduceMotion === true; } catch (e) { return false; } };
  const pulse = (node) => {
    if (!node || calm()) return;
    node.classList.remove("chant-pulse");
    void node.offsetWidth; // so the same little bounce can play again
    node.classList.add("chant-pulse");
  };
  const beat = makeBeat({ beatMs, onBeat: () => { if (view) pulse(view.drum); } });
  beat.setSound(beatSound);
  const always = () => ctx.code !== "en" && settingsOf(ctx).peek === "always";

  // A word is saved as "seen" once each time a chant is opened; a line of the rhyme is never saved.
  function note(it) {
    if (!it || !it.key || seen.has(it.key)) return;
    seen.add(it.key);
    try { ctx.store.record(ctx.code, it.key, { result: "seen" }); } catch (e) { /* saving must not stop the chant */ }
  }
  // Never hand a word to another language's voice: with no voice for this language nothing is said at all.
  function speak(x) {
    let voice = false;
    try { voice = ctx.hasVoice === true; } catch (e) { voice = false; }
    if (!voice) return Promise.resolve(false);
    try { return Promise.resolve(ctx.say(x)).catch(() => false); } catch (e) { return Promise.resolve(false); }
  }
  function stopPass() {
    turn++;
    beat.stop();
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
  }

  function wordOf(it, guide) {
    if (it.key) return wordBlock(ctx, it.key, { size: "big", guide });
    const box = h("span", { class: "lp-word chant-line" }, ctx.text(it.t));
    if (it.tr) box.appendChild(h("span", { class: "la-tr", text: it.tr }));
    if (it.say && guide) box.appendChild(h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), it.say));
    return box;
  }
  // The big middle of the screen: the picture and the word being chanted. In a gap only the picture shows.
  function showNow(index, gap) {
    if (!view) return;
    const it = chant.items[index];
    shown = index;
    view.now.textContent = "";
    if (!it) return;
    const guide = !ctx.hasVoice || !!it.tr;
    if (it.key || it.icon) view.now.appendChild(ctx.picture(it.key || it.icon, 120));
    const word = wordOf(it, guide);
    word.classList.add("chant-word");
    word.hidden = !!gap && !!it.key; // a line has no picture to go on, so its words stay
    view.now.appendChild(word);
    if (gap) {
      const p = ctx.plus && ctx.plus.prompts && ctx.plus.prompts.yourTurn;
      view.now.appendChild(h("p", { class: "chant-yourturn", "data-chant-yourturn": "1" }, h("span", { "aria-hidden": "true", text: "⭐" }),
        p && typeof p.t === "string" && p.t.trim() ? ctx.text(p.t) : "Your turn!"));
    }
    const en = h("p", { class: "la-en chant-en", text: it.en || "", hidden: !(it.en && (peekOpen || always())) || (!!gap && !!it.key) });
    view.now.appendChild(en);
  }
  function mark(index, state, gap) {
    const t = tiles[index];
    if (!t) return;
    t.classList.remove("is-wait", "is-lit", "is-done", "is-gap");
    t.classList.add("is-" + state);
    if (gap) t.classList.add("is-gap");
    if (state === "lit") { t.setAttribute("aria-current", "true"); pulse(t); } else t.removeAttribute("aria-current");
  }
  function setState(state, pass) {
    view.box.setAttribute("data-chant-state", state);
    if (pass) view.box.setAttribute("data-chant-pass", pass);
    for (const p of PASSES) {
      const b = view.passBtns[p];
      b.setAttribute("aria-pressed", String(p === pass && state !== "ready"));
      b.classList.remove("chant-nextup");
    }
  }

  async function runPass(pass) {
    if (gone || !chant || !view) return;
    stopPass();
    const my = turn, alive = () => !gone && my === turn && !!view;
    const steps = sequence(chant.items, pass), gaps = [];
    tiles.forEach((_, i) => mark(i, "wait"));
    view.box.setAttribute("data-chant-gaps", "");
    setState("playing", pass);
    view.status.textContent = PASS_SAYS[pass];
    beat.start();
    for (const s of steps) {
      const it = chant.items[s.index];
      mark(s.index, "lit", s.gap);
      showNow(s.index, s.gap);
      view.box.setAttribute("data-chant-step", String(s.index));
      if (s.gap) {
        gaps.push(s.index);
        view.box.setAttribute("data-chant-gaps", gaps.join(","));
        await beat.wait(s.beats);          // the child's turn: silent, only the dots or swatch showing
        if (!alive()) return;
        showNow(s.index, false);           // then the answer, written and said
      }
      note(it);
      let spoke = false;
      try { spoke = (await speak(it.key || it.t)) !== false; } catch (e) { spoke = false; }
      if (!alive()) return;
      await beat.wait(spoke ? 1 : QUIET_BEATS); // on to the next beat; longer when nothing could be said
      if (!alive()) return;
      mark(s.index, "done");
    }
    beat.stop();
    setState("done", pass);
    view.status.textContent = AFTER[pass];
    const next = PASSES[PASSES.indexOf(pass) + 1];
    if (next) { const b = view.passBtns[next]; b.classList.add("chant-nextup"); try { b.focus(); } catch (e) { /* ignore */ } }
    else {
      const list = ctx.plus && Array.isArray(ctx.plus.praise) ? ctx.plus.praise.filter((p) => p && typeof p.t === "string" && p.t.trim()) : [];
      const p = list.length ? list[Math.floor(ctx.rand() * list.length) % list.length] : null;
      if (p) { view.status.textContent = ""; view.status.append(ctx.text(p.t, "lp-mid"), " " + AFTER[pass]); speak(p.t); }
      try { view.passBtns.listen.focus(); } catch (e) { /* ignore */ }
    }
  }

  function openChant(id) {
    const c = chants(ctx).find((x) => x.id === id);
    if (gone || !c) return;
    stopPass();
    chant = c; seen = new Set(); peekOpen = false; shown = -1;
    root.textContent = "";
    const voice = ctx.hasVoice;
    const back = h("button", { type: "button", class: "lp-close", "data-chant": "chooser", "aria-label": "Back to the chants", onclick: () => chooser() }, h("span", { "aria-hidden": "true", text: "←" }));
    const passBtns = {};
    const passes = h("ol", { class: "chant-passes", dir: "ltr", "aria-label": "The three parts of the chant" });
    PASSES.forEach((p, i) => {
      passBtns[p] = h("button", { type: "button", class: "chant-pass", "data-chant-pass-btn": p, "aria-pressed": "false", onclick: () => runPass(p) }, `${i + 1} ${PASS_NAME[p]}`);
      passes.appendChild(h("li", null, passBtns[p]));
    });
    const now = h("div", { class: "chant-now" });
    const list = h("ol", { class: "chant-items", dir: ctx.dir, "aria-label": c.title });
    tiles = c.items.map((it, i) => {
      const b = h("button", { type: "button", class: "chant-item is-wait" + (it.key ? "" : " chant-linetile"), "data-chant-item": i, "data-chant-key": it.key || null, lang: ctx.code,
        onclick: () => { if (view && view.box.getAttribute("data-chant-state") === "playing") return; showNow(i, false); note(it); speak(it.key || it.t); } });
      if (it.key) { b.appendChild(ctx.picture(it.key, 48)); b.setAttribute("aria-label", it.t); } else b.appendChild(ctx.text(it.t));
      list.appendChild(h("li", null, b));
      return b;
    });
    const drum = h("button", { type: "button", class: "chant-drum", "data-chant": "drum", "aria-label": "Drum. Tap the beat.", onclick: () => { beat.drum(); pulse(drum); } }, h("span", { "aria-hidden": "true", text: "🥁" }));
    const soundBtn = h("button", { type: "button", class: "chant-switch", "data-chant": "sound", "aria-pressed": String(beatSound),
      onclick: () => { beatSound = !beatSound; beat.setSound(beatSound); soundBtn.setAttribute("aria-pressed", String(beatSound)); soundBtn.textContent = beatSound ? "Beat sound: on" : "Beat sound: off"; } }, beatSound ? "Beat sound: on" : "Beat sound: off");
    const peekBtn = ctx.code === "en" || always() ? null : h("button", { type: "button", class: "chant-switch", "data-chant": "peek", "aria-expanded": "false",
      onclick: () => { peekOpen = !peekOpen; peekBtn.setAttribute("aria-expanded", String(peekOpen)); if (shown >= 0) { const en = now.querySelector(".chant-en"), w = now.querySelector(".chant-word"); if (en) en.hidden = !(en.textContent && peekOpen) || (w && w.hidden); } } },
      h("span", { "aria-hidden": "true", text: "👀 " }), "Peek at the English");
    const status = h("p", { class: "chant-status", role: "status", "aria-live": "polite" });
    const box = h("div", { class: "chant-play", dir: "ltr", "data-chant-open": c.id, "data-chant-state": "ready", "data-chant-calm": calm() ? "1" : "0" },
      h("div", { class: "chant-top" }, back, h("h2", { tabindex: "-1", text: c.title + " chant" })),
      passes, now,
      voice ? null : h("p", { class: "la-note", "data-chant-novoice": "1", text: "A grown-up can chant the words aloud. The sound guide shows how to say them." }),
      list, h("div", { class: "chant-tools" }, drum, soundBtn, peekBtn), status);
    root.appendChild(box);
    view = { box, now, status, passBtns, drum };
    runPass("listen");
  }

  function chooser() {
    stopPass();
    view = null; chant = null; tiles = [];
    root.textContent = "";
    const list = chants(ctx);
    const picks = h("ul", { class: "chant-picks" });
    for (const c of list) {
      picks.appendChild(h("li", null, h("button", { type: "button", class: "chant-pick", "data-chant-pick": c.id, onclick: () => openChant(c.id) }, ctx.picture(c.icon, 64), c.title)));
    }
    const head = h("h2", { class: "lp-title", tabindex: "-1", text: "Count and Colour Chant" });
    root.appendChild(h("div", { class: "chant-card", "data-chant-card": "choose" },
      head,
      h("p", { class: "lp-ask", text: list.length ? "Which chant shall we do?" : "There is nothing to chant in this language yet." }),
      picks,
      ctx.hasVoice ? null : h("p", { class: "la-note", "data-chant-novoice": "1", text: "A grown-up can chant the words aloud. The sound guide shows how to say them." }),
      h("button", { type: "button", class: "lp-next lp-quiet", "data-chant": "back", onclick: () => ctx.close() }, "Back")));
  }
  chooser();

  return function unmount() {
    if (gone) return;
    gone = true;
    stopPass();
    beat.close();
    view = null; tiles = [];
    try { const sec = Math.min(20 * 60, Math.round((Date.now() - started) / 1000)); if (sec > 0) ctx.store.addTime(ctx.code, sec); } catch (e) { /* never break leaving */ }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

function available(ctx) {
  try { return !!ctx && chants(ctx).length > 0; } catch (e) { return false; }
}

export default {
  id: "chant",
  title: "Count and Colour Chant",
  icon: ICON,
  order: 13,
  available,
  mount: (el, ctx) => mountChant(el, ctx),
};
