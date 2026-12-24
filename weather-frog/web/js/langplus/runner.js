// Language Animals "plus": the round runner every game shares, and two ready-made rounds.
//
// A round is { key, skill, mount(el, api) }. runRounds shows them one at a time with a row of progress dots, a
// replay button, a slow button (turtle), a peek button (shows the English) and a close button. There is no timer,
// no score and no way to fail: a wrong tap wobbles once and fades, the right answer glows, the word is said again,
// and the child taps the right one to go on. That word comes back a little later in the same sitting.
// Leaving at any moment loses nothing: every answer is saved as it is given.
import { choicesForBox, levelOfBox, LEVEL_NAMES } from "./store.js";
import { distractors, fill, isNaming, almostLine } from "./pick.js";
import { isKey } from "./context.js";
import { mountStage, stageOptions } from "./stage.js";   // the strip of the animated scene above every quiz: right answers make the animals do things

export const REST_AFTER_MS = 15 * 60 * 1000;
let visitStart = 0, restShown = false;

// ---------------- small DOM helpers (shared with the games) ----------------
/** h("button", { class: "x", onclick: fn, "aria-label": "…" }, child, "text") -> element. A null child is skipped. */
export function h(tagName, attrs, ...children) {
  const el = document.createElement(tagName);
  for (const k of Object.keys(attrs || {})) {
    const v = attrs[k];
    if (v == null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else if (k === "class") el.className = v;
    else if (k === "text") el.textContent = v;
    else if (k === "hidden") el.hidden = !!v;
    else el.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of children.flat()) { if (c == null || c === false) continue; el.appendChild(typeof c === "object" ? c : document.createTextNode(String(c))); }
  return el;
}
function shuffle(list, rand) {
  const a = list.slice(), r = typeof rand === "function" ? rand : Math.random;
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}
const SPEAKER_SVG = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 10v4h3.5l4.5 4V6L7.5 10z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg>`;

/**
 * plant(level 0-4, sizePx) -> a small drawing made here in code: bare soil, seed, sprout, bud, flower.
 * The levels differ in shape, not only in colour.
 */
export function plant(level, sizePx = 40) {
  const lv = Math.max(0, Math.min(4, Math.floor(Number(level) || 0)));
  const soil = `<path d="M4 34q16-9 32 0v4H4z" fill="#8d6e63"/>`;
  const stem = (top) => `<path d="M20 33V${top}" stroke="#2e7d32" stroke-width="2.5" stroke-linecap="round" fill="none"/>`;
  const leaves = (y) => `<path d="M20 ${y}q-8-1-9-8q8 0 9 8zM20 ${y}q8-1 9-8q-8 0-9 8z" fill="#43a047"/>`;
  const shapes = [
    soil,
    soil + `<ellipse cx="20" cy="29" rx="4" ry="3" fill="#5d4037"/>`,
    soil + stem(22) + leaves(26),
    soil + stem(14) + leaves(28) + `<path d="M20 5q5 5 0 11q-5-6 0-11z" fill="#ec407a"/>`,
    soil + stem(16) + leaves(29) + [0, 72, 144, 216, 288].map((a) => `<ellipse cx="20" cy="6" rx="3.4" ry="5" fill="#ec407a" transform="rotate(${a} 20 12)"/>`).join("") + `<circle cx="20" cy="12" r="3.2" fill="#fbc02d"/>`,
  ];
  const el = h("span", { class: "lp-plant", role: "img", "aria-label": LEVEL_NAMES[lv], "data-lp-level": lv });
  el.style.width = sizePx + "px"; el.style.height = sizePx + "px";
  el.innerHTML = `<svg viewBox="0 0 40 40" width="${sizePx}" height="${sizePx}" aria-hidden="true">${shapes[lv]}</svg>`;
  return el;
}

/**
 * wordBlock(ctx, keyOrText, { size: "big" | "mid" | "", guide: true | false }) -> element
 * The word in the language (marked with its language and direction), its romanised spelling when it has one, and,
 * when guide is true, the sound guide a grown-up can read aloud.
 */
export function wordBlock(ctx, keyOrText, { size = "", guide = false } = {}) {
  const it = isKey(keyOrText) ? ctx.get(keyOrText) : null;
  const box = h("span", { class: "lp-word" + (size ? " lp-" + size : "") });
  box.appendChild(ctx.text(it ? it.t : keyOrText));
  if (it && it.tr) box.appendChild(h("span", { class: "la-tr", text: it.tr }));
  if (it && it.say && guide) box.appendChild(h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), it.say));
  return box;
}

/**
 * speaker(ctx, keyOrText, { slow, label }) -> element holding a round speaker button.
 * With a voice for the language it says the word. Without one (Belize Kriol, or a device with no such voice) it
 * becomes a "sound guide" button that shows the sound guide in large letters: nothing is ever read by another
 * language's voice.
 */
export function speaker(ctx, keyOrText, { slow = false, label } = {}) {
  const it = isKey(keyOrText) ? ctx.get(keyOrText) : null;
  const voice = ctx.hasVoice;
  const wrap = h("span", { class: "lp-speakwrap" });
  const big = h("span", { class: "lp-guidebig", hidden: true, text: it && it.say ? it.say : "" });
  const b = h("button", { type: "button", class: "la-speak lp-speak" + (slow ? " lp-slow" : "") + (voice ? "" : " lp-guidebtn"), "aria-expanded": voice ? null : "false" });
  b.innerHTML = (voice ? (slow ? `<span aria-hidden="true" class="lp-turtle">🐢</span>` : SPEAKER_SVG) : `<span aria-hidden="true" class="lp-abc">abc</span>`) +
    `<span class="sr"></span>`;
  b.querySelector(".sr").textContent = label || (voice ? (slow ? "Hear it slowly" : "Hear it") : "Sound guide");
  b.addEventListener("click", () => {
    if (ctx.hasVoice) { ctx.say(keyOrText, { slow }); return; }
    if (!big.textContent) return;
    big.hidden = !big.hidden;
    b.setAttribute("aria-expanded", String(!big.hidden));
  });
  wrap.append(b, big);
  return wrap;
}

// ---------------- ready-made rounds ----------------
/**
 * meetRound(ctx, key) -> round. First meeting with a word: picture, word, sound guide, hear it, hear it slowly.
 * Nothing is asked; it records "seen".
 */
export function meetRound(ctx, key) {
  const it = ctx.get(key);
  if (!it) return null;
  return {
    key, skill: null, kind: "meet", peek: it.en,
    mount(el, api) {
      const next = h("button", { type: "button", class: "lp-next", "data-lp-next": "meet", onclick: () => api.answer("seen") }, "Next");
      el.appendChild(h("div", { class: "lp-meet", "data-lp-key": key },
        h("p", { class: "lp-ask", text: "A new word!" }),
        ctx.picture(key, 140),
        wordBlock(ctx, key, { size: "big", guide: true }),
        h("div", { class: "lp-row" }, speaker(ctx, key), ctx.hasVoice ? speaker(ctx, key, { slow: true }) : null),
        next));
      api.setReplay((o) => ctx.say(key, o));
      ctx.say(key);
    },
  };
}

/**
 * choiceRound(ctx, key, { prompt: "hear" | "picture" | "text", answers: "picture" | "text" | "sound",
 *                         mode: "meaning" | "sound", count, lead }) -> round or null
 * The number of choices follows the word's box (2, 3 or 4) unless count is given. lead names a prompt in the plus
 * file ("whereIs") that is spoken with the word in it instead of the bare word. Where the device has no voice for
 * the language, hearing prompts become picture or text prompts and speaker tiles become text tiles. A word with no
 * picture is never asked with picture answers. Returns null when there is nothing else to choose from.
 * Skill: "r" when reading is involved (text prompt or text answers), else "l".
 */
export function choiceRound(ctx, key, opts = {}) {
  const target = ctx.get(key);
  if (!target) return null;
  let prompt = ["hear", "picture", "text"].includes(opts.prompt) ? opts.prompt : "hear";
  let answers = ["picture", "text", "sound"].includes(opts.answers) ? opts.answers : "picture";
  const mode = opts.mode === "sound" ? "sound" : "meaning";
  const voice = ctx.hasVoice;
  if (answers === "picture" && !target.icon) answers = "text";
  if (prompt === "picture" && !target.icon) prompt = "hear";
  if (!voice) {
    if (answers === "sound") answers = "text";
    if (prompt === "hear") prompt = answers === "picture" ? "text" : target.icon ? "picture" : "english";
  }
  if (prompt === "text" && answers === "text") prompt = target.icon ? "picture" : voice ? "hear" : "english";
  if (prompt === "picture" && answers === "picture") answers = "text";
  const b = ctx.store.item(ctx.code, key).b;
  const n = Math.max(2, Math.min(4, Math.floor(opts.count) || choicesForBox(b)));
  const others = distractors(ctx, key, n - 1, mode, { needIcon: answers === "picture" });
  if (!others.length) return null;
  const choices = shuffle([key].concat(others), ctx.rand);
  const lead = opts.lead && ctx.plus && ctx.plus.prompts && ctx.plus.prompts[opts.lead] ? opts.lead : null;
  const showGuide = !voice || (levelOfBox(b) <= 2 && !!target.tr);

  return {
    key, skill: prompt === "text" || answers === "text" ? "r" : "l", kind: "choice", prompt, answers, mode, choices, peek: target.en,
    mount(el, api) {
      let missed = false, done = false;
      // "Can you find {word}?" only before the name of a thing; an action or a greeting is said on its own.
      const sayPrompt = (o) => { const line = lead && isNaming(ctx, key) ? fill(ctx, lead, { word: key }) : null; return ctx.say(line ? line.t : key, o); };
      const ask = answers === "picture" ? "Which picture is it?" : answers === "sound" ? "Which one says it?" : "Which word is it?";
      const head = h("div", { class: "lp-prompt", "data-lp-prompt": prompt });
      const hidden = wordBlock(ctx, key, { size: "big", guide: showGuide });
      if (prompt === "hear") {
        head.append(speaker(ctx, key, { label: "Hear the word" }));
        hidden.hidden = answers !== "picture"; // with text or speaker answers the written word would give it away
        head.append(hidden);
      } else if (prompt === "picture") head.append(ctx.picture(key, 120));
      else if (prompt === "text") head.append(wordBlock(ctx, key, { size: "big", guide: showGuide }));
      else head.append(h("p", { class: "lp-english", text: target.en }));
      const list = h("ul", { class: "lp-choices lp-n" + choices.length + " lp-" + answers, "aria-label": "Choices" });
      const buttons = new Map();
      const pick = (k) => {
        if (done) return;
        const btn = buttons.get(k);
        if (k === key) {
          done = true;
          btn.classList.remove("lp-glow"); btn.classList.add("is-right");
          for (const [kk, bb] of buttons) if (kk !== key) { bb.disabled = true; bb.classList.add("lp-faded"); }
          hidden.hidden = false;
          api.setReplay((o) => ctx.say(key, o));
          api.answer(missed ? "wrong" : "right");
          return;
        }
        if (missed) return;
        missed = true;
        btn.classList.add("lp-wobble");
        for (const [kk, bb] of buttons) {
          if (kk === key) bb.classList.add("lp-glow");
          else { bb.disabled = true; if (bb !== btn) bb.classList.add("lp-faded"); }
        }
        setTimeout(() => btn.classList.add("lp-faded"), 500);
        ctx.say(key);
        api.almost(key);
        const right = buttons.get(key);
        if (right) right.focus();
      };
      choices.forEach((k, i) => {
        const it = ctx.get(k);
        let btn;
        if (answers === "sound") {
          btn = h("button", { type: "button", class: "lp-choice lp-choose", "data-lp-pick": k, "aria-label": "Choose number " + (i + 1), onclick: () => pick(k) }, "Choose");
          list.appendChild(h("li", { class: "lp-soundtile" }, speaker(ctx, k, { label: "Hear number " + (i + 1) }), btn));
        } else {
          btn = h("button", { type: "button", class: "lp-choice", "data-lp-pick": k, onclick: () => pick(k) });
          if (answers === "picture") { btn.appendChild(ctx.picture(k, 96)); btn.setAttribute("aria-label", it.t); btn.setAttribute("lang", ctx.code); }
          else btn.appendChild(wordBlock(ctx, k, { size: "mid", guide: showGuide }));
          list.appendChild(h("li", null, btn));
        }
        buttons.set(k, btn);
      });
      // Arrow keys move between the choices (never mirrored, also for Hebrew).
      list.addEventListener("keydown", (e) => {
        const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
        if (!step) return;
        const live = Array.from(list.querySelectorAll(".lp-choice")).filter((x) => !x.disabled);
        const at = live.indexOf(document.activeElement);
        if (at < 0 || !live.length) return;
        e.preventDefault();
        live[(at + step + live.length) % live.length].focus();
      });
      el.appendChild(h("div", { class: "lp-choiceround", "data-lp-key": key }, h("p", { class: "lp-ask", text: ask }), head, list));
      if (prompt === "hear") { api.setReplay(sayPrompt); sayPrompt(); } else api.setReplay(null);
    },
  };
}

// ---------------- the runner ----------------
/**
 * runRounds(el, ctx, rounds, { title, onDone, onAgain, onClose }) -> stop()
 * Draws into el and returns a function that takes everything down again (safe to call twice).
 *   onDone({ keys, outcomes, asked })  the "Done" button on the end card; without it ctx.close() is called
 *   onAgain()                          the "Again" button; without it the same rounds are asked once more
 *   onClose()                          the close button; without it ctx.close() is called
 * api given to round.mount(el, api):
 *   answer(result)   "right" | "wrong" | "helped" | "seen". The first call counts; it saves through the store once
 *                    (not at all for a word that has come back, or when round.record === false).
 *   say(textOrKey, { slow })   the model voice (ctx.say)
 *   almost(key)      shows the language's "almost" sentence for the word
 *   note(text)       a kind line of your own in the feedback place (read out politely by screen readers)
 *   hint()           marks that help was given: a later "right" is saved as "helped"
 *   peeked()         true once the English was looked at or a hint was given
 *   setReplay(fn)    what the replay and turtle buttons do: fn({ slow }); null hides them
 *   setPeek(text)    the English that "peek" shows (default: the word's own English)
 *   scored           false when this round is a word coming back
 *   ctx
 * A round's mount may return a function; it is called when the round is taken down.
 */
export function runRounds(el, ctx, rounds, { title = "", onDone, onAgain, onClose } = {}) {
  const first = (rounds || []).filter((r) => r && typeof r.mount === "function");
  if (!visitStart) visitStart = Date.now(); // one "visit" lasts until the page is closed
  let queue = [], at = -1, stopped = false, cleanup = null, timer = 0;
  let peeked = false, answered = false, replayFn = null, peekText = "", started = Date.now(), timed = false;
  let touched = new Map(), comeBack = new Map();

  const live = h("div", { class: "lp-feedback", role: "status", "aria-live": "polite" });
  const stage = h("div", { class: "lp-stage" });
  const dots = h("ol", { class: "lp-dots", dir: "ltr" });
  const peekBox = h("p", { class: "lp-peektext", hidden: true });
  const replayBtn = h("button", { type: "button", class: "lp-tool lp-replay", "aria-label": "Hear it again", onclick: () => { if (replayFn) replayFn({ slow: false }); } });
  replayBtn.innerHTML = SPEAKER_SVG;
  const slowBtn = h("button", { type: "button", class: "lp-tool lp-turtlebtn", "aria-label": "Hear it slowly", onclick: () => { if (replayFn) replayFn({ slow: true }); } }, h("span", { "aria-hidden": "true", text: "🐢" }));
  const peekBtn = h("button", { type: "button", class: "lp-tool lp-peek", "aria-label": "Peek at the English", "aria-expanded": "false", onclick: () => showPeek(true) }, h("span", { "aria-hidden": "true", text: "👀" }));
  const nextBtn = h("button", { type: "button", class: "lp-next", "data-lp-next": "round", hidden: true, onclick: () => go() }, "Next");
  const closeBtn = h("button", { type: "button", class: "lp-close", "aria-label": "Close. Your words are saved.", onclick: () => { if (typeof onClose === "function") onClose(); else ctx.close(); } }, h("span", { "aria-hidden": "true", text: "✕" }));
  const tools = h("div", { class: "lp-tools" }, replayBtn, slowBtn, peekBtn);
  const root = h("div", { class: "lp-run", dir: "ltr", "data-lp-run": "1" },
    h("div", { class: "lp-top" }, closeBtn, h("h2", { class: "lp-title", text: title || "" }), dots),
    tools, peekBox, stage, live, nextBtn);
  el.appendChild(root);
  let scene = null;   // the stage (stage.js). A quiz must work without it, so nothing here may throw.
  try { scene = mountStage(root, stageOptions(ctx), { before: tools }); } catch (e) { scene = null; }

  const noPeek = ctx.code === "en"; // the screen is in English already: there is nothing to peek at
  const always = () => { try { return noPeek ? false : ctx.settings ? ctx.settings().peek === "always" : ctx.store.settings().peek === "always"; } catch (e) { return false; } };
  function showPeek(byTap) {
    if (!peekText || noPeek) return;
    peekBox.textContent = peekText; peekBox.hidden = false;
    peekBtn.setAttribute("aria-expanded", "true");
    if (byTap && !answered) peeked = true;
  }
  function refreshTools() {
    const canHear = !!replayFn && ctx.hasVoice;
    replayBtn.hidden = !canHear; slowBtn.hidden = !canHear;
    peekBtn.hidden = !peekText || always() || noPeek;
  }
  function drawDots() {
    dots.textContent = "";
    queue.forEach((q, i) => dots.appendChild(h("li", { class: i < at ? "is-done" : i === at ? "is-now" : "" })));
    dots.setAttribute("aria-label", at >= 0 && at < queue.length ? `Step ${at + 1} of ${queue.length}` : "All done");
  }
  function takeDown() {
    clearTimeout(timer);
    if (typeof cleanup === "function") { try { cleanup(); } catch (e) { /* a round must not stop the next one */ } }
    cleanup = null;
    stage.textContent = ""; live.textContent = ""; nextBtn.hidden = true;
    peekBox.hidden = true; peekBox.textContent = ""; peekBtn.setAttribute("aria-expanded", "false");
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
  }
  function addTime() {
    if (timed) return; timed = true;
    try { ctx.store.addTime(ctx.code, Math.min(20 * 60, Math.round((Date.now() - started) / 1000))); } catch (e) { /* never break leaving */ }
  }
  function praise() {
    const list = ctx.plus && Array.isArray(ctx.plus.praise) ? ctx.plus.praise.filter((p) => p && p.t) : [];
    const p = list.length ? list[Math.floor(ctx.rand() * list.length) % list.length] : fill(ctx, "yes", {});
    live.textContent = "";
    const who = (ctx.animalsToday || [])[0];
    const pic = who ? ctx.picture("animal:" + who, 64) : null;
    if (pic) pic.classList.add("lp-fadein");   // the hop itself is done by the animal on the stage
    if (scene) scene.right();                  // one step up the ladder: hop, flip, special move, a friend, a party
    const line = h("p", { class: "lp-praise" }, pic, p && p.t ? ctx.text(p.t, "lp-mid") : "Well done!");
    live.appendChild(line);
    if (p && p.en && always()) live.appendChild(h("p", { class: "la-en", text: p.en }));
    if (p && p.t) ctx.say(p.t);
  }
  const api = {
    ctx, scored: true,
    say: (t, o) => ctx.say(t, o),
    answer,
    almost(key) {
      const line = almostLine(ctx, key);   // the full sentence for the name of a thing, "Almost!" and the word otherwise
      if (scene) scene.look(stage.querySelector(".lp-glow"));   // the animals look toward the right answer; nothing else happens
      live.textContent = "";
      live.appendChild(h("p", { class: "lp-almost" }, line && line.t ? ctx.text(line.t, "lp-mid") : wordBlock(ctx, key, { size: "mid" })));
      if (line && line.en && always()) live.appendChild(h("p", { class: "la-en", text: line.en }));
    },
    note(text) { live.textContent = ""; live.appendChild(h("p", { class: "lp-note", text: String(text || "") })); },
    hint() { if (!answered) peeked = true; },
    peeked: () => peeked,
    setReplay(fn) { replayFn = typeof fn === "function" ? fn : null; refreshTools(); },
    setPeek(text) { peekText = String(text || ""); refreshTools(); if (always()) showPeek(false); },
  };

  function answer(result) {
    if (stopped || answered || at < 0 || at >= queue.length) return;
    answered = true;
    const q = queue[at], r = q.round;
    let res = ["right", "wrong", "helped", "seen"].includes(result) ? result : "seen";
    if (res === "right" && peeked) res = "helped";
    if (q.scored && r.key && r.record !== false) {
      try { touched.set(r.key, ctx.store.record(ctx.code, r.key, { skill: r.skill || undefined, result: res })); } catch (e) { /* saving must not stop the game */ }
    } else if (r.key && !touched.has(r.key)) touched.set(r.key, null);
    if (res === "wrong" && scene) scene.look(stage.querySelector(".is-right, .lp-glow"));   // the ladder quietly starts again
    if (res === "wrong" && r.key) {
      const times = comeBack.get(r.key) || 0;
      if (times < 2) {
        comeBack.set(r.key, times + 1);
        queue.splice(Math.min(queue.length, at + 3), 0, { round: r, scored: false }); // after at least two other rounds
        drawDots();
      }
    }
    if (res === "right" || res === "helped") {
      praise();
      nextBtn.hidden = false;
      try { nextBtn.focus(); } catch (e) { /* not focusable yet */ }
    } else {
      timer = setTimeout(go, res === "wrong" ? 900 : 0);
    }
  }

  function restCard() {
    restShown = true;
    takeDown(); tools.hidden = true;
    const keep = h("button", { type: "button", class: "lp-next", "data-lp-rest": "keep", onclick: () => { tools.hidden = false; go(true); } }, "Keep playing");
    const stop = h("button", { type: "button", class: "lp-next", "data-lp-rest": "stop", onclick: () => { if (typeof onClose === "function") onClose(); else ctx.close(); } }, "Stop for now");
    stage.appendChild(h("div", { class: "lp-card lp-rest" }, h("p", { class: "lp-ask", text: "The animals are having a rest. Come back later?" }), h("div", { class: "lp-row lp-two" }, keep, stop)));
    try { keep.focus(); } catch (e) { /* ignore */ }
  }
  function endCard() {
    takeDown(); addTime();
    if (scene) scene.finish();   // the end of the set: the party, then a bow
    tools.hidden = true; at = queue.length; drawDots();
    const keys = Array.from(touched.keys()), n = keys.length;
    const items = h("ul", { class: "lp-grew" });
    for (const k of keys) {
      if (!ctx.get(k)) continue;
      let lv = 0; try { lv = ctx.store.level(ctx.code, k); } catch (e) { lv = 0; }
      items.appendChild(h("li", { "data-lp-key": k }, plant(lv, 44), wordBlock(ctx, k)));
    }
    const again = h("button", { type: "button", class: "lp-next lp-quiet", "data-lp-end": "again", onclick: () => { if (typeof onAgain === "function") onAgain(); else start(); } }, "Again");
    const done = h("button", { type: "button", class: "lp-next", "data-lp-end": "done", onclick: () => {
      const outcomes = {}; touched.forEach((v, k) => { outcomes[k] = v; });
      if (typeof onDone === "function") onDone({ keys, outcomes, asked: first.length }); else ctx.close();
    } }, "Done");
    const head = h("h3", { class: "lp-endtitle", tabindex: "-1", text: n === 0 ? "You looked after your garden" : n === 1 ? "You helped 1 plant grow" : `You helped ${n} plants grow` });
    stage.appendChild(h("div", { class: "lp-card lp-end", "data-lp-endcard": "1" }, head, items, h("div", { class: "lp-row lp-two" }, again, done)));
    try { head.focus(); } catch (e) { /* ignore */ }
  }

  function go(afterRest) {
    if (stopped) return;
    if (!afterRest && !restShown && at >= 0 && Date.now() - visitStart >= REST_AFTER_MS && at + 1 < queue.length) return restCard();
    at++;
    takeDown();
    if (at >= queue.length) return endCard();
    const q = queue[at], r = q.round;
    peeked = false; answered = false; replayFn = null;
    api.scored = q.scored;
    const it = r.key ? ctx.get(r.key) : null;
    peekText = typeof r.peek === "string" ? r.peek : it && it.en ? it.en : "";
    drawDots(); refreshTools();
    if (always()) showPeek(false);
    try {
      const c = r.mount(stage, api);
      cleanup = typeof c === "function" ? c : null;
    } catch (e) {
      cleanup = null; answered = true; // a broken round is passed over, never shown half-made
      timer = setTimeout(go, 0);
    }
  }
  function start() {
    queue = first.map((round) => ({ round, scored: true }));
    at = -1; touched = new Map(); comeBack = new Map(); started = Date.now(); timed = false;
    if (scene) scene.reset();
    tools.hidden = false;
    go();
  }
  start();

  return function stop() {
    if (stopped) return;
    stopped = true;
    takeDown(); addTime();
    if (scene) scene.unmount();
    try { if (ctx.speech) { ctx.speech.stop(); ctx.speech.drop(); } } catch (e) { /* ignore */ }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}
// For tests: start the "visit" clock again.
export function _resetVisit() { visitStart = 0; restShown = false; }
