// Language Animals "plus", game 10: Weather Reporter.
//
// The child is the weather reporter for today's real weather, with today's animal:
//   studio    the animal behind a desk (drawn here in code), with today's weather sign
//   weather   choose the weather card for today among three pictures
//   second    choose what the animal is wearing (or, when it wears nothing today, what it does)
//   script    the report: hello, the weather sentence, the animal sentence, goodbye. Hear it.
//   air       say it line by line: hear the line, then say it
//   done      "Play my report" where the takes could be kept, then Again or Done
// What is saved: the weather card as "right" or "helped" on "m:<mood>" (reading); the clothes card the same way on
// its word; an action card as "seen"; each spoken line as stars through store.recordSpeak on the line's main item,
// or "seen" when the child says it out loud with the microphone off. Nothing else.
//
// The microphone is only ever used through ctx.speech, which stays "off" until a grown-up turns it on in the
// grown-up area. This file does no recording of its own. A take is kept only when ctx.speech.attempt() hands one
// back as `take: { play() -> Promise, release()? }`; takes live in memory, are never saved or shared, and are let
// go when the game is closed or played again. There is no export button and no link out.
import { h, wordBlock, speaker } from "./runner.js";
import { fill } from "./pick.js";

export const MAX_TRIES = 3;
export const FEEDBACK = {
  3: "The animal understood you!",
  2: "So close. Listen once more.",
  1: "I heard you! Let's listen again.",
  0: "I didn't catch that. Try a bit louder?",
};
export const HEARD_YOU = "I heard you!";
export const GROWN_UP_NOTE = "Grown-ups: the microphone can be turned on in the grown-up area.";
export const MIC_GONE_NOTE = "The microphone is not available just now. A grown-up can check it in the grown-up area.";
// Weather that can be true on the same day: never offered beside each other as "the other choice".
const ALIKE = [["sunny", "hot"], ["snowy", "cold"], ["rainy", "stormy"], ["cloudy", "foggy"]];
const MIC_SVG = `<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21M8.5 21h7"/></svg>`;
const DESK_SVG = `<svg class="wr-desk" viewBox="0 0 240 70" aria-hidden="true"><rect x="6" y="8" width="228" height="16" rx="8" fill="#8d6e63"/><rect x="20" y="24" width="200" height="42" rx="6" fill="#6d4c41"/><rect x="92" y="34" width="56" height="20" rx="4" fill="#fff8e1"/><path d="M100 41h40M100 47h28" stroke="#6d4c41" stroke-width="2.5" stroke-linecap="round"/><path d="M196 8V-6" stroke="#455a64" stroke-width="3" stroke-linecap="round"/><rect x="190" y="-20" width="12" height="18" rx="6" fill="#455a64"/></svg>`;

const held = new Set(); // every take in memory just now, over all open games
/** For tests: how many takes are held in memory just now. Zero once every game is closed. */
export function _takesHeld() { return held.size; }

function ensureCss() {
  try {
    if (typeof document === "undefined" || document.getElementById("lpReporterCss")) return;
    const s = document.createElement("style");
    s.id = "lpReporterCss";
    s.textContent = `
.wr{display:flex;flex-direction:column;align-items:center;gap:14px;width:100%}
.wr-body{display:flex;flex-direction:column;align-items:center;gap:14px;width:100%}
.wr-set{position:relative;display:flex;flex-direction:column;align-items:center;width:min(100%,280px);padding-top:8px}
.wr-set .wr-sky{position:absolute;top:0;inset-inline-start:0}
.wr-set .wr-who{margin-bottom:-18px}
.wr-desk{width:100%;height:auto;overflow:visible;position:relative}
.wr-script{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:8px;width:100%}
.wr-script li{display:flex;flex-direction:column;gap:2px;padding:10px 12px;border-radius:14px;border:2px solid transparent;background:color-mix(in srgb,var(--accent,#0f7a6b) 7%,var(--group,#f4f4f4))}
.wr-script li.is-now{border-color:var(--accent,#0f7a6b)}
.wr-script li.is-now::before{content:"▶ ";font-weight:700}
.wr-line{display:flex;align-items:center;gap:10px;flex-wrap:wrap}
.wr-onair{display:inline-flex;align-items:center;gap:8px;padding:6px 14px;border-radius:999px;border:2px solid currentColor;font:700 1rem/1.2 var(--round,inherit);letter-spacing:.06em}
.wr-onair i{width:14px;height:14px;border-radius:50%;border:2px solid currentColor;display:inline-block}
.wr-onair.is-on{background:#b3261e;color:#fff;border-color:#b3261e}
.wr-onair.is-on i{background:#fff;border-color:#fff}
.wr-mic{display:inline-flex;flex-direction:column;align-items:center;justify-content:center;gap:4px;min-width:120px;min-height:120px;border-radius:50%;border:3px solid var(--accent,#0f7a6b);background:transparent;color:inherit;font:700 1rem/1.2 var(--round,inherit);cursor:pointer}
.wr-mic svg{width:40px;height:40px;fill:none;stroke:currentColor;stroke-width:1.8;stroke-linecap:round}
.wr-mic.is-listening{background:var(--accent,#0f7a6b);color:#fff}
.wr-says{min-height:1.5em;text-align:center;font:700 1.1rem/1.3 var(--round,inherit);margin:0}
.wr-card{display:flex;flex-direction:column;align-items:center;gap:6px}
.wr-skip{background:none;border:0;min-height:48px;padding:0 16px;font:inherit;text-decoration:underline;color:inherit;cursor:pointer}
`;
    document.head.appendChild(s);
  } catch (e) { /* the game still works unstyled */ }
}

const starCount = (v) => Math.max(0, Math.min(3, Math.floor(Number(v) || 0)));
function shuffled(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
function upFirst(text, code) {
  const chars = Array.from(String(text || "")), i = chars.findIndex((c) => /\p{L}/u.test(c));
  if (i < 0) return chars.join("");
  try { chars[i] = chars[i].toLocaleUpperCase(code); } catch (e) { chars[i] = chars[i].toUpperCase(); }
  return chars.join("");
}
const boxOf = (ctx, key) => { try { return ctx.store.item(ctx.code, key).b; } catch (e) { return 0; } };

/** speechMode(ctx) -> "asr" | "compare" | "off". "off" when there is no speaking helper or a grown-up has not turned the microphone on. */
export function speechMode(ctx) {
  try {
    const m = ctx.speech ? ctx.speech.mode() : "off";
    return m === "asr" || m === "compare" ? m : "off";
  } catch (e) { return "off"; }
}

/**
 * plan(ctx) -> what today's report is about:
 *   { mood: "m:rainy" | null, pretend, animal: "a:golden" | null, cell, second: null | { kind: "wears" | "does", key }, hello, bye }
 * second is what the animal wears today (the app's own outfit) or, when it wears nothing, how it moves; null when
 * the language has neither sentence or word. pretend is true when the app has no real weather to report.
 */
export function plan(ctx) {
  const w = ctx.weather || {};
  const mood = w.mood && ctx.get("m:" + w.mood) && ctx.get("m:" + w.mood).t ? "m:" + w.mood : null;
  const id = (ctx.animalsToday || []).find((a) => !!ctx.get("a:" + a)) || null;
  const animal = id ? "a:" + id : null;
  const has = (k) => !!k && !!ctx.get(k) && !!ctx.get(k).t;
  const first = (list) => list.find(has) || null;
  let second = null;
  if (animal) {
    let outfit = null, move = null;
    try { outfit = ctx.outfit || null; } catch (e) { outfit = null; }
    try { move = typeof ctx.moveOf === "function" ? ctx.moveOf(id) : null; } catch (e) { move = null; }
    const noAction = ctx.plus && Array.isArray(ctx.plus.noAction) ? ctx.plus.noAction : [];
    if (has(outfit) && fill(ctx, "wears", { animal, clothes: outfit })) second = { kind: "wears", key: outfit };
    else if (has(move) && !noAction.includes(id) && fill(ctx, "does", { animal, action: move })) second = { kind: "does", key: move };
  }
  let cell = 0;
  try { cell = Number(ctx.cell) || 0; } catch (e) { cell = 0; }
  return {
    mood, pretend: w.real === false, animal, cell: second && second.kind === "wears" ? cell : 0, second,
    hello: first(["w:hi", "w:goodmorning"]),
    bye: first(w.isDay === false ? ["w:goodnight", "w:bye", "w:seeyou"] : ["w:bye", "w:seeyou", "w:goodnight"]),
  };
}

/** weatherCards(ctx, moodKey) -> up to three weather keys with pictures, mixed up, today's among them. */
export function weatherCards(ctx, moodKey) {
  const target = ctx.get(moodKey);
  if (!target || !target.icon) return [];
  const id = String(moodKey).slice(2), near = new Set(ALIKE.filter((p) => p.includes(id)).flat());
  const icons = new Set([target.icon]), others = [];
  for (const k of shuffled(ctx.keys("m").filter((k) => k !== moodKey && !near.has(k.slice(2))), ctx.rand)) {
    const it = ctx.get(k);
    if (!it || !it.t || !it.icon || icons.has(it.icon) || it.t === target.t) continue;
    icons.add(it.icon); others.push(k);
    if (others.length >= 2) break;
  }
  return others.length ? shuffled([moodKey].concat(others), ctx.rand) : [];
}

/** secondCards(ctx, second, cell) -> up to three word keys of the same group (clothes or actions), mixed up, the right one among them. */
export function secondCards(ctx, second, cell = 0) {
  const target = second ? ctx.get(second.key) : null;
  if (!target) return [];
  const texts = new Set([target.t.trim().toLowerCase()]), icons = new Set(target.icon ? [target.icon] : []), others = [];
  // Another word drawn with the same clothes on (a hat that also shows the scarf) would be a second right answer.
  const sameCell = (icon) => second.kind === "wears" && cell > 0 && new RegExp(":" + cell + "$").test(String(icon || ""));
  for (const k of shuffled(ctx.keys("w", target.group).filter((k) => k !== second.key), ctx.rand)) {
    const it = ctx.get(k), t = it && it.t ? it.t.trim().toLowerCase() : "";
    if (!t || texts.has(t) || (it.icon && icons.has(it.icon)) || sameCell(it.icon)) continue;
    if (second.kind === "does" && !it.icon) continue;
    texts.add(t); if (it.icon) icons.add(it.icon); others.push(k);
    if (others.length >= 2) break;
  }
  return others.length ? shuffled([second.key].concat(others), ctx.rand) : [];
}

/**
 * reportLines(ctx, p = plan(ctx)) -> the script, two to four lines in order:
 *   [{ id: "hello" | "weather" | "wears" | "does" | "bye", key, t, en, tr, say }]
 * key is the line's main item (the hello word, "m:<mood>", the clothes or action word, the goodbye word): what a
 * spoken line is saved on. say is the sound guide a grown-up can read aloud ("" when the language file has none).
 */
export function reportLines(ctx, p = plan(ctx)) {
  const out = [];
  const word = (id, key) => {
    const it = key ? ctx.get(key) : null;
    if (it && it.t) out.push({ id, key, t: upFirst(it.t, ctx.code), en: upFirst(it.en, "en"), tr: it.tr ? upFirst(it.tr, "en") : "", say: it.say || "" });
  };
  word("hello", p.hello);
  if (p.mood) { const it = ctx.get(p.mood); out.push({ id: "weather", key: p.mood, t: it.t, en: it.en || "", tr: it.tr || "", say: it.say || "" }); }
  if (p.second && p.animal) {
    const line = fill(ctx, p.second.kind, p.second.kind === "wears" ? { animal: p.animal, clothes: p.second.key } : { animal: p.animal, action: p.second.key });
    if (line && line.t) {
      const a = ctx.get(p.animal), b = ctx.get(p.second.key);
      out.push({ id: p.second.kind, key: p.second.key, t: line.t, en: line.en || "", tr: line.tr || "", say: [a && a.say, b && b.say].filter(Boolean).join(" · ") });
    }
  }
  word("bye", p.bye);
  return out;
}

function mountReporter(el, ctx) {
  ensureCss();
  let dead = false, turn = 0, started = Date.now();
  let p = null, lines = [], takes = [], mode = "off", micNote = "";
  const always = () => { try { return ctx.code !== "en" && ctx.store.settings().peek === "always"; } catch (e) { return false; } };
  const says = h("p", { class: "wr-says", role: "status", "aria-live": "polite" });
  const body = h("div", { class: "wr-body" });
  const closeBtn = h("button", { type: "button", class: "lp-close", "data-wr": "close", "aria-label": "Close. Your words are saved.", onclick: () => ctx.close() }, h("span", { "aria-hidden": "true", text: "✕" }));
  const root = h("div", { class: "wr lp-run", dir: "ltr", "data-wr-step": "" },
    h("div", { class: "lp-top" }, closeBtn, h("h2", { class: "lp-title", text: "Weather reporter" })), body, says);
  el.appendChild(root);

  const btn = (label, name, fn, quiet) => h("button", { type: "button", class: "lp-next" + (quiet ? " lp-quiet" : ""), "data-wr": name, onclick: fn }, label);
  const quiet = () => { try { ctx.stopSaying(); } catch (e) { /* no speech */ } };
  const micOff = () => { try { if (ctx.speech) ctx.speech.stop(); } catch (e) { /* ignore */ } };
  const save = (key, skill, result) => { try { ctx.store.record(ctx.code, key, { skill: skill || undefined, result }); } catch (e) { /* saving must not stop the game */ } };
  const release = (i) => {
    const t = takes[i];
    takes[i] = null;
    if (!t) return;
    held.delete(t);
    try { if (typeof t.release === "function") t.release(); } catch (e) { /* ignore */ }
  };
  const releaseAll = () => {
    for (let i = 0; i < takes.length; i++) release(i);
    takes = [];
    try { if (ctx.speech) { ctx.speech.stop(); ctx.speech.drop(); } } catch (e) { /* ignore */ }
  };
  function show(step, focusEl) {
    turn++; quiet(); micOff();
    root.setAttribute("data-wr-step", step);
    says.textContent = "";
    if (focusEl) { try { focusEl.focus(); } catch (e) { /* ignore */ } }
  }
  const ask = (text) => h("p", { class: "lp-ask", tabindex: "-1", text });
  const praise = () => {
    const list = ctx.plus && Array.isArray(ctx.plus.praise) ? ctx.plus.praise.filter((x) => x && x.t) : [];
    const line = list.length ? list[Math.floor(ctx.rand() * list.length) % list.length] : fill(ctx, "yes", {});
    says.textContent = "";
    if (line && line.t) { says.appendChild(ctx.text(line.t)); ctx.say(line.t); } else says.textContent = "Well done!";
  };
  const peekRow = (english, onPeek) => {
    if (!english || ctx.code === "en") return null;
    const text = h("p", { class: "lp-peektext", hidden: !always(), text: english });
    if (always()) return text;
    const b = h("button", { type: "button", class: "lp-tool lp-peek", "data-wr": "peek", "aria-label": "Peek at the English", "aria-expanded": "false",
      onclick: () => { text.hidden = false; b.setAttribute("aria-expanded", "true"); if (onPeek) onPeek(); } }, h("span", { "aria-hidden": "true", text: "👀" }));
    return h("div", { class: "wr-card" }, b, text);
  };
  // The script as a list; `now` marks the line being said or played.
  function scriptList(now = -1, { english = false } = {}) {
    const voice = ctx.hasVoice;
    const ol = h("ol", { class: "wr-script", "data-wr-script": "1" });
    lines.forEach((line, i) => {
      const li = h("li", { class: i === now ? "is-now" : "", "data-wr-line": line.id },
        h("span", { class: "wr-line" }, voice ? speaker(ctx, line.t, { label: "Hear line " + (i + 1) }) : null, ctx.text(line.t, "lp-mid")),
        line.tr ? h("span", { class: "la-tr", text: line.tr }) : null,
        line.say && (!voice || line.tr) ? h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), line.say) : null,
        line.en && ctx.code !== "en" ? h("span", { class: "la-en", hidden: !(english || always()), text: line.en }) : null);
      ol.appendChild(li);
    });
    return ol;
  }
  const mark = (ol, i) => Array.from(ol.children).forEach((li, j) => li.classList.toggle("is-now", j === i));

  // ---- the studio ----
  function studio() {
    releaseAll();
    p = plan(ctx); lines = []; mode = speechMode(ctx); micNote = "";
    body.textContent = "";
    const a = ask("You are the weather reporter today!");
    const who = p.animal ? ctx.picture("animal:" + p.animal.slice(2) + (p.cell ? ":" + p.cell : ""), 120) : null;
    if (who) who.classList.add("wr-who");
    const sky = p.mood && !p.pretend && ctx.get(p.mood).icon ? ctx.picture(p.mood, 56) : null;
    if (sky) sky.classList.add("wr-sky");
    const set = h("div", { class: "wr-set", role: "img", "aria-label": "The weather studio" }, sky, who);
    set.insertAdjacentHTML("beforeend", DESK_SVG);
    body.append(a, set, btn("Start the report", "start", () => weather()));
    show("studio", null);
  }

  // ---- a row of cards: one is right; a miss wobbles and fades, the right one glows, and the child taps it to go on ----
  function cards(keys, right, { withWord, withPicture, onDone }) {
    let missed = false, done = false, peeked = false;
    const buttons = new Map();
    const list = h("ul", { class: "lp-choices lp-n" + keys.length + (withWord ? " lp-text" : " lp-picture"), "aria-label": "Choices" });
    const pick = (k) => {
      if (done) return;
      const b = buttons.get(k);
      if (right == null || k === right) {
        done = true;
        b.classList.remove("lp-glow"); b.classList.add("is-right");
        for (const [kk, bb] of buttons) if (kk !== k) { bb.disabled = true; bb.classList.add("lp-faded"); }
        onDone(k, missed || peeked ? "helped" : "right");
        return;
      }
      if (missed) return;
      missed = true;
      b.classList.add("lp-wobble");
      for (const [kk, bb] of buttons) {
        if (kk === right) bb.classList.add("lp-glow");
        else { bb.disabled = true; if (bb !== b) bb.classList.add("lp-faded"); }
      }
      setTimeout(() => b.classList.add("lp-faded"), 500);
      says.textContent = "";
      says.appendChild(ctx.text(right));
      ctx.say(right);
      const r = buttons.get(right);
      if (r) { try { r.focus(); } catch (e) { /* ignore */ } }
    };
    for (const k of keys) {
      const it = ctx.get(k);
      const b = h("button", { type: "button", class: "lp-choice", "data-wr-pick": k, onclick: () => pick(k) });
      if (withWord) {
        if (withPicture && it.icon) b.appendChild(ctx.picture(k, 72));
        b.appendChild(wordBlock(ctx, k, { size: "mid", guide: !ctx.hasVoice || !!it.tr }));
        list.appendChild(h("li", { class: "wr-card" }, ctx.hasVoice ? speaker(ctx, k, { label: "Hear this word" }) : null, b));
      } else {
        b.appendChild(ctx.picture(k, 96)); b.setAttribute("aria-label", it.t); b.setAttribute("lang", ctx.code);
        list.appendChild(h("li", null, b));
      }
      buttons.set(k, b);
    }
    // Arrow keys move between the cards (never mirrored, also for Hebrew).
    list.addEventListener("keydown", (e) => {
      const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
      if (!step) return;
      const live = Array.from(list.querySelectorAll(".lp-choice")).filter((x) => !x.disabled);
      const at = live.indexOf(document.activeElement);
      if (at < 0 || !live.length) return;
      e.preventDefault();
      live[(at + step + live.length) % live.length].focus();
    });
    return { list, peek: () => { if (!done) peeked = true; } };
  }

  // ---- step 1: the weather card ----
  function weather() {
    const keys = p.mood ? weatherCards(ctx, p.mood) : [];
    if (keys.length < 2) { if (p.mood) save(p.mood, null, "seen"); return second(); }
    body.textContent = "";
    const it = ctx.get(p.mood);
    const a = ask(p.pretend ? "Choose the weather for your report." : "What is the weather today?");
    const c = cards(keys, p.pretend ? null : p.mood, { withWord: false, onDone: (k, result) => {
      if (p.pretend) { p.mood = k; save(k, null, "seen"); } else save(p.mood, "r", result);
      praise();
      const next = btn("Next", "next", () => second());
      body.appendChild(next);
      try { next.focus(); } catch (e) { /* ignore */ }
    } });
    body.append(a);
    if (!p.pretend) {
      body.append(h("div", { class: "lp-prompt" }, ctx.hasVoice ? speaker(ctx, p.mood, { label: "Hear the weather" }) : null,
        wordBlock(ctx, p.mood, { size: "big", guide: !ctx.hasVoice || !!it.tr })));
      const pk = peekRow(it.en, c.peek);
      if (pk) body.append(pk);
    }
    body.append(c.list);
    show("weather", a);
    if (!p.pretend) ctx.say(p.mood);
  }

  // ---- step 2: what the animal wears (or does) ----
  function second() {
    const s = p.second, keys = s ? secondCards(ctx, s, p.cell) : [];
    if (!s || keys.length < 2) { if (s) save(s.key, null, "seen"); return script(); }
    body.textContent = "";
    const wears = s.kind === "wears";
    const a = ask(wears ? "What is the animal wearing today?" : "What does the animal do?");
    // Clothes cards are words only (the picture of the animal already shows the answer); action cards have their pictures.
    const c = cards(keys, s.key, { withWord: true, withPicture: !wears, onDone: (k, result) => {
      // Clothes are read from words against the picture: a real answer. How an animal moves is general knowledge: only "seen".
      save(s.key, wears ? "r" : null, wears ? result : "seen");
      save(p.animal, null, "seen");
      praise();
      const next = btn("Next", "next", () => script());
      body.appendChild(next);
      try { next.focus(); } catch (e) { /* ignore */ }
    } });
    const pic = ctx.picture("animal:" + p.animal.slice(2) + (p.cell ? ":" + p.cell : ""), 140);
    pic.setAttribute("role", "img"); pic.removeAttribute("aria-hidden");
    pic.setAttribute("aria-label", ctx.get(p.animal).t); pic.setAttribute("lang", ctx.code);
    body.append(a, pic, wordBlock(ctx, p.animal, { size: "mid", guide: !ctx.hasVoice }), c.list);
    show("second", a);
  }

  // ---- step 3: the script ----
  function script() {
    lines = reportLines(ctx, p);
    if (!lines.length) return done();
    body.textContent = "";
    const a = ask("Here is your report.");
    const ol = scriptList();
    const mine = turn + 1;
    const hear = ctx.hasVoice ? btn("Hear the report", "hear", async () => {
      for (let i = 0; i < lines.length; i++) {
        if (dead || mine !== turn) return;
        mark(ol, i);
        try { await ctx.say(lines[i].t); } catch (e) { /* keep going */ }
      }
      if (!dead && mine === turn) mark(ol, -1);
    }, true) : null;
    // One peek shows the English under every line.
    const pk = ctx.code !== "en" && !always() && lines.some((l) => l.en) ? h("button", { type: "button", class: "lp-tool lp-peek", "data-wr": "peek", "aria-label": "Peek at the English", "aria-expanded": "false",
      onclick: () => { ol.querySelectorAll(".la-en").forEach((x) => { x.hidden = false; }); pk.setAttribute("aria-expanded", "true"); } }, h("span", { "aria-hidden": "true", text: "👀" })) : null;
    body.append(a, ol);
    if (!ctx.hasVoice) body.append(h("p", { class: "la-note", text: "A grown-up can read the sound guide aloud." }));
    body.append(h("div", { class: "lp-row" }, hear, btn("On air!", "air", () => air(0))));
    if (pk) body.append(pk);
    show("script", a);
  }

  // ---- step 4: on air, line by line ----
  function air(i) {
    if (i >= lines.length) return done();
    const line = lines[i];
    body.textContent = "";
    let tries = 0, best = -1, busy = false;
    const mine = turn + 1;
    const on = mode !== "off" && !!ctx.speech;
    const a = ask(on ? "Hear your line. Then tap the microphone and say it." : "Hear your line. Then say it out loud!");
    const light = h("span", { class: "wr-onair", "data-wr-onair": "off", role: "img", "aria-label": "On air light: off" }, h("i"), "ON AIR");
    const block = h("div", { class: "wr-card", "data-wr-air": line.id },
      ctx.text(line.t, "lp-word lp-big"),
      line.tr ? h("span", { class: "la-tr", text: line.tr }) : null,
      line.say && (!ctx.hasVoice || line.tr) ? h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), line.say) : null,
      ctx.hasVoice ? h("div", { class: "lp-row" }, speaker(ctx, line.t, { label: "Hear the line" }), speaker(ctx, line.t, { slow: true, label: "Hear the line slowly" })) : null);
    const pk = peekRow(line.en, null);
    const after = h("div", { class: "lp-row", hidden: true });
    const count = h("p", { class: "lp-note", text: `Line ${i + 1} of ${lines.length}` });
    const go = () => air(i + 1);
    body.append(count, a, light, block);
    if (pk) body.append(pk);
    if (!on) {
      body.append(btn("Next", "next", () => { save(line.key, null, "seen"); go(); }), h("p", { class: "la-note wr-grown", text: micNote || GROWN_UP_NOTE }));
    } else {
      const label = h("span", { text: "Tap to talk" });
      const mic = h("button", { type: "button", class: "wr-mic", "data-wr": "mic", "aria-pressed": "false", onclick: () => listen() });
      mic.innerHTML = MIC_SVG; mic.appendChild(label);
      const skip = h("button", { type: "button", class: "wr-skip", "data-wr": "skip", onclick: go }, "Skip");
      const listening = (yes) => {
        light.classList.toggle("is-on", yes);
        light.setAttribute("data-wr-onair", yes ? "on" : "off");
        light.setAttribute("aria-label", "On air light: " + (yes ? "on" : "off"));
        mic.classList.toggle("is-listening", yes);
        mic.setAttribute("aria-pressed", String(yes));
        label.textContent = yes ? "Listening. Tap to stop" : tries ? "Try again" : "Tap to talk";
        if (yes) says.textContent = "On air! Listening.";
      };
      async function listen() {
        if (dead || mine !== turn) return;
        if (busy) { micOff(); return; }            // a second tap ends the listening early
        if (tries >= MAX_TRIES) return;
        busy = true; quiet();
        after.hidden = true;
        listening(true);
        let r = null;
        try { r = await ctx.speech.attempt(line.t); } catch (e) { r = null; }
        if (dead || mine !== turn) { if (r && r.take) drop(r.take); return; }
        busy = false; listening(false);
        if (!r || r.mode === "off") {               // refused or missing: no try was made, nothing is saved
          mode = "off"; micNote = MIC_GONE_NOTE;
          return air(i);
        }
        tries++;
        let s = starCount(r.stars);
        if (r.mode !== "asr") s = Math.min(1, s);   // without recognition nothing above "I heard you"
        try { ctx.store.recordSpeak(ctx.code, line.key, s); } catch (e) { /* saving must not stop the game */ }
        best = Math.max(best, s);
        if (r.take && typeof r.take.play === "function") { release(i); takes[i] = r.take; held.add(r.take); }
        says.textContent = r.mode === "asr" ? FEEDBACK[s] : s >= 1 ? HEARD_YOU : FEEDBACK[0];
        after.textContent = ""; after.hidden = false;
        const hearMe = s >= 1 ? btn("Hear me", "me", () => { quiet(); try { if (takes[i]) takes[i].play(); else ctx.speech.playback(); } catch (e) { /* ignore */ } }, true) : null;
        const next = btn(i + 1 < lines.length ? "Next line" : "Finish", "next", go);
        after.append(...[hearMe, next].filter(Boolean));
        mic.hidden = tries >= MAX_TRIES || best >= 3;
        skip.hidden = true;
        if (mic.hidden) { try { next.focus(); } catch (e) { /* ignore */ } }
      }
      body.append(mic, after, skip);
    }
    show("air", a);
    if (ctx.hasVoice) ctx.say(line.t);
  }
  // A take that came back after the game moved on is let go at once.
  function drop(take) { try { held.delete(take); if (typeof take.release === "function") take.release(); } catch (e) { /* ignore */ } }

  // ---- the end ----
  function done() {
    body.textContent = "";
    const head = h("h3", { class: "lp-endtitle", tabindex: "-1", text: "That was the weather. Thank you for your report!" });
    const ol = scriptList();
    const have = lines.map((_, i) => i).filter((i) => takes[i] && typeof takes[i].play === "function");
    const mine = turn + 1;
    let playing = false;
    const play = have.length ? btn("Play my report", "play", async () => {
      if (playing) return;
      playing = true; quiet();
      root.setAttribute("data-wr-playing", "1");
      for (const i of have) {
        if (dead || mine !== turn || !takes[i]) break;
        mark(ol, i);
        try { await takes[i].play(); } catch (e) { /* the next take still plays */ }
      }
      playing = false;
      if (!dead && mine === turn) { mark(ol, -1); root.removeAttribute("data-wr-playing"); }
    }) : null;
    const who = p && p.animal ? ctx.picture(p.animal, 64) : null;
    if (who) who.classList.add(ctx.reduceMotion ? "lp-fadein" : "lp-hop");
    body.append(...[head, who, ol, play, h("div", { class: "lp-row lp-two" }, btn("Again", "again", () => studio(), true), btn("Done", "done", () => ctx.close()))].filter(Boolean));
    show("done", head);
  }

  studio();
  return () => {
    if (dead) return;
    dead = true; turn++;
    quiet();
    releaseAll(); // nothing of the child's voice is left behind
    try { ctx.store.addTime(ctx.code, Math.min(20 * 60, Math.round((Date.now() - started) / 1000))); } catch (e) { /* never break leaving */ }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "reporter",
  title: "Weather reporter",
  icon: "wx:cloud",
  order: 10,
  // Needs today's weather sentence in the language; everything else is optional and the report gets shorter.
  available(ctx) { try { return !!plan(ctx).mood; } catch (e) { return false; } },
  mount(el, ctx) { return mountReporter(el, ctx); },
};
