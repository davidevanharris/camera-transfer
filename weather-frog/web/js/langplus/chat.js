// Language Animals "plus", game 11: Chat with an Animal (question, pause, answer).
//
// A short pretend chat with today's animal. Each turn goes: the animal says something (spoken, and in a speech
// bubble), then there is a quiet gap for the child to answer out loud, then the animal says the answer so the
// child can hear how it goes. The chat is: hello; one friendly question ("How are you?" or "What is your name?");
// two "What is it?" turns about a picture; goodbye.
//
// Two ways to answer:
//   bubbles   two answer bubbles (picture and word); the child taps one. Used for words that are not yet a bud
//             (level below 3). Saved through store.record, skill "l" (listening).
//   say       the gap: three dots fill slowly over four seconds. It is not a countdown: there is no number, "More
//             time" adds four seconds, and nothing happens to the child when it ends; the animal simply answers.
//             Where the device listens for words on its own ("asr") it listens during the gap and the stars go to
//             store.recordSpeak. Everywhere else the chat asks "Did you say it?" afterwards ("Yes" or "I'll say
//             it now"); both are saved as "seen".
// The microphone is only ever reached through ctx.speech, which stays "off" until a grown-up turns it on. What
// the device thought it heard is never shown. The child's name is never asked for, typed, recorded or kept: in the
// name turn the animal gives its own name as the pattern, and the microphone is not used for that turn at all.
// Without the plus file the chat is only hello and goodbye, and "What is it?" becomes a picture and a wait.
import { h } from "./runner.js";
import { distractors, fill, almostLine, isNaming } from "./pick.js";

export const GAP_MS = 4000;
export const FEEDBACK = { 3: "The animal understood you!", 1: "I heard you!", 0: "" };
export const SAID_QUESTION = "Did you say it?";
export const TITLE = "Chat with an animal";

let gapMs = GAP_MS;
/** For tests: a shorter gap (no argument puts the four seconds back). */
export function _setGap(ms) { gapMs = ms > 0 ? Number(ms) : GAP_MS; }

const SPEAKER_SVG = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 10v4h3.5l4.5 4V6L7.5 10z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg>`;

function ensureCss() {
  try {
    if (document.getElementById("lpChatCss")) return;
    const link = document.createElement("link");
    link.id = "lpChatCss"; link.rel = "stylesheet"; link.href = "css/langplus-chat.css";
    document.head.appendChild(link);
  } catch (e) { /* the game still works unstyled */ }
}

/** speechMode(ctx) -> "asr" | "compare" | "off". "off" when there is no speaking helper or a grown-up has not turned the microphone on. */
export function speechMode(ctx) {
  try {
    const m = ctx.speech ? ctx.speech.mode() : "off";
    return m === "asr" || m === "compare" ? m : "off";
  } catch (e) { return "off"; }
}

// One thing to say, from an item key ("w:hi") or from a line of the plus file: { t, en, tr, say, key }.
function lineOf(ctx, v) {
  if (!v) return null;
  if (typeof v === "string") {
    const it = ctx.get(v);
    return it && it.t ? { t: it.t, en: it.en || "", tr: it.tr || null, say: it.say || null, key: v } : null;
  }
  return typeof v.t === "string" && v.t.trim() ? { t: v.t, en: v.en || "", tr: v.tr || null, say: v.say || null, key: null } : null;
}
function prompts(ctx) {
  const p = (ctx.plus && ctx.plus.prompts && typeof ctx.plus.prompts === "object" && ctx.plus.prompts) || {};
  const plain = (name) => lineOf(ctx, p[name]);
  const pattern = (name, slot) => (p[name] && typeof p[name].t === "string" && p[name].t.includes("{" + slot + "}") ? p[name] : null);
  return { howAreYou: plain("howAreYou"), imFine: plain("imFine"), whatIsIt: plain("whatIsIt"), yes: plain("yes"), no: plain("no"),
    whatsYourName: plain("whatsYourName"), isIt: pattern("isIt", "word"), myNameIs: pattern("myNameIs", "name") };
}
/** The animal the child chats with: today's first animal, else the first one in the language file. */
export function animalOf(ctx) {
  const today = (ctx.animalsToday || []).find((id) => !!ctx.get("a:" + id));
  if (today) return today;
  const first = ctx.keys("a")[0];
  return first ? first.slice(2) : null;
}
function upFirst(text, code) {
  const chars = Array.from(String(text || ""));
  const i = chars.findIndex((c) => /\p{L}/u.test(c));
  if (i < 0) return chars.join("");
  try { chars[i] = chars[i].toLocaleUpperCase(code); } catch (e) { chars[i] = chars[i].toUpperCase(); }
  return chars.join("");
}
const boxOf = (ctx, key) => { try { return ctx.store.item(ctx.code, key).b; } catch (e) { return 0; } };
const levelOf = (ctx, key) => { try { return ctx.store.level(ctx.code, key); } catch (e) { return 0; } };

/**
 * whatKeys(ctx, n, now) -> up to n keys for the "What is it?" turns: words and animals with a picture that are a
 * sprout or more (box 2 and up), those ready for review first (longest waiting first), then the best known. When
 * there are not enough, words the child has met at least once fill the places. A word never met is not asked.
 */
export function whatKeys(ctx, n = 2, now) {
  const pool = ctx.keys("w").concat(ctx.keys("a")).filter((k) => { const it = ctx.get(k); return !!it && !!it.t && !!it.icon && it.group !== "hello" && isNaming(ctx, k); });
  const boxes = new Map(pool.map((k) => [k, boxOf(ctx, k)]));
  const known = pool.filter((k) => boxes.get(k) >= 2);
  let ready = [];
  try { ready = ctx.store.due(ctx.code, known, { now }); } catch (e) { ready = []; }
  const first = new Set(ready);
  const rest = known.map((k, i) => ({ k, i, b: boxes.get(k) })).filter((x) => !first.has(x.k)).sort((x, y) => y.b - x.b || x.i - y.i).map((x) => x.k);
  const met = pool.filter((k) => boxes.get(k) === 1);
  return ready.concat(rest, met).slice(0, Math.max(0, n));
}

/**
 * buildScript(ctx, { now }) -> the turns of one chat, in order. Empty when the language has no hello words.
 * A turn is { kind, key, speakKey, ask, picture, answer, then, mode, bubbles, right, listen, tip }:
 *   kind      "greet" | "how" | "name" | "what" | "isit" | "show" | "bye"
 *   key       the item this turn is about (its progress is saved), or null for the friendly question
 *   speakKey  the item that gets the stars when the device listens, or null (yes/no answers, sentences)
 *   ask       what the animal says: { t, en, tr, say }, or null for "show" (a picture and a wait)
 *   picture   the key whose picture the animal holds up, or null
 *   answer    what the animal says after the gap (the model answer); then: a key said after it ("No." + the word)
 *   mode      "bubbles" (tap one of two) or "say" (the gap); bubbles: [{ id, line, picture }], right: the id to tap
 *   listen    false when the microphone must not be used for this turn (the name turn)
 *   tip       an extra line for the child in the gap, or ""
 */
export function buildScript(ctx, { now } = {}) {
  const hello = ctx.keys("w", "hello").filter((k) => !!lineOf(ctx, k));
  if (!hello.length) return [];
  const rand = typeof ctx.rand === "function" ? ctx.rand : Math.random;
  const hi = hello.find((k) => k === "w:hi") || hello[0];
  const bye = hello.find((k) => k === "w:bye") || hello.find((k) => k === "w:seeyou") || hello.slice().reverse().find((k) => k !== hi) || null;
  const P = prompts(ctx), who = animalOf(ctx);
  const two = (a, b) => (rand() < 0.5 ? [b, a] : [a, b]);
  const base = { key: null, speakKey: null, ask: null, picture: null, answer: null, then: null, mode: "say", bubbles: [], right: null, listen: true, tip: "" };
  const withMode = (t) => { t.mode = t.key && t.bubbles.length === 2 && levelOf(ctx, t.key) < 3 ? "bubbles" : "say"; return t; };
  const wordBubble = (k) => ({ id: k, line: lineOf(ctx, k), picture: ctx.get(k) && ctx.get(k).icon ? k : null });
  const wordTurn = (kind, k, other) => withMode({ ...base, kind, key: k, speakKey: k, ask: lineOf(ctx, k), answer: lineOf(ctx, k),
    bubbles: other ? two(wordBubble(k), wordBubble(other)) : [], right: k });
  const turns = [wordTurn("greet", hi, bye)];

  // One friendly question, when the plus file has the lines for it.
  const social = [];
  if (P.howAreYou && P.imFine) social.push("how");
  if (P.whatsYourName && P.myNameIs && who) social.push("name");
  if (social.length) {
    const kind = social[Math.floor(rand() * social.length) % social.length];
    if (kind === "how") turns.push({ ...base, kind, ask: P.howAreYou, answer: P.imFine });
    else {
      // {name} is the animal's own kind word ("Rana"). The child's name is never asked for here, typed or kept.
      const a = ctx.get("a:" + who), name = upFirst(a.kind || a.t, ctx.code);
      const mine = fill(ctx, "myNameIs", { name: { key: null, t: name, en: upFirst(String(a.en || name).replace(/^(the|a|an)\s+/i, ""), "en") } });
      if (mine && mine.t) turns.push({ ...base, kind, ask: P.whatsYourName, answer: { t: mine.t, en: mine.en, tr: mine.tr || null, say: null, key: null }, listen: false,
        tip: "The animal tells you its name. Then you can say yours the same way!" });
      else if (P.howAreYou && P.imFine) turns.push({ ...base, kind: "how", ask: P.howAreYou, answer: P.imFine });
    }
  }

  // Two "What is it?" turns. The second may be "Is it …?" with a yes or no answer.
  whatKeys(ctx, 2, now).forEach((k, i) => {
    const other = distractors(ctx, k, 1, "meaning", { needIcon: true })[0] || null;
    if (!P.whatIsIt) { turns.push(withMode({ ...base, kind: "show", key: k, speakKey: k, picture: k, answer: lineOf(ctx, k), bubbles: other ? two(wordBubble(k), wordBubble(other)) : [], right: k })); return; }
    if (i === 1 && P.isIt && P.yes && P.no) {
      const truth = !other || rand() < 0.5, asked = fill(ctx, "isIt", { word: truth ? k : other });
      if (asked && asked.t) {
        const pic = (id) => (ctx.get("w:" + id) && ctx.get("w:" + id).icon ? "w:" + id : null);
        turns.push(withMode({ ...base, kind: "isit", key: k, picture: k, ask: { t: asked.t, en: asked.en, tr: asked.tr || null, say: null, key: null },
          answer: truth ? P.yes : P.no, then: truth ? null : k, truth,
          bubbles: [{ id: "yes", line: P.yes, picture: pic("yes") }, { id: "no", line: P.no, picture: pic("no") }], right: truth ? "yes" : "no" }));
        return;
      }
    }
    turns.push(withMode({ ...base, kind: "what", key: k, speakKey: k, picture: k, ask: P.whatIsIt, answer: lineOf(ctx, k), bubbles: other ? two(wordBubble(k), wordBubble(other)) : [], right: k }));
  });

  if (bye) turns.push(wordTurn("bye", bye, hi));
  return turns;
}

/**
 * startGap(onEnd) -> { el, more(), end(), stop(), total() }. The quiet gap, drawn as three dots that fill one by
 * one. There is no number and no clock face. more() adds one more gap's worth of time; end() finishes now
 * (onEnd is called once); stop() takes it down without calling onEnd.
 */
export function startGap(onEnd) {
  // The time gone is counted from the timer's own steps, not the wall clock (which can stand still or jump).
  let total = gapMs, done = false, timer = 0, gone = 0;
  const dots = [0, 1, 2].map(() => h("i", { class: "ch-dot" }));
  const el = h("span", { class: "ch-gap", role: "img", "aria-label": "Waiting for you. Take your time.", "data-ch-gap": total }, dots);
  const finish = (call) => {
    if (done) return; done = true; clearTimeout(timer);
    dots.forEach((d) => d.classList.add("is-full"));
    el.setAttribute("data-ch-gap-done", "1");
    if (call && typeof onEnd === "function") onEnd();
  };
  const tick = () => {
    if (done) return;
    dots.forEach((d, i) => d.classList.toggle("is-full", gone >= (total * (i + 1)) / 3));
    if (gone >= total) return finish(true);
    const step = Math.max(20, Math.min(100, total - gone));
    clearTimeout(timer);
    timer = setTimeout(() => { gone += step; tick(); }, step);
  };
  tick();
  return {
    el,
    more() { if (!done) { total += gapMs; el.setAttribute("data-ch-gap", total); tick(); } },
    end() { finish(true); },
    stop() { finish(false); },
    total: () => total,
  };
}

/**
 * runChat(el, ctx, script, { onAgain }) -> stop(). Draws the chat into el and plays the turns one after another.
 * Leaving at any moment loses nothing: each answer is saved when it is given.
 */
export function runChat(el, ctx, script, { onAgain } = {}) {
  ensureCss();
  const turns = (script || []).filter((t) => t && t.answer && t.answer.t);
  const who = animalOf(ctx), noPeek = ctx.code === "en";
  const always = () => { try { return !noPeek && ctx.store.settings().peek === "always"; } catch (e) { return false; } };
  let dead = false, run = 0, at = -1, gap = null, peeked = false, answered = false, timed = false;
  const started = Date.now();

  const dots = h("ol", { class: "lp-dots", dir: "ltr" });
  const log = h("ol", { class: "ch-log", "aria-label": "The chat" });
  const panel = h("div", { class: "ch-panel" });
  const says = h("p", { class: "ch-says", role: "status", "aria-live": "polite" });
  const peekBtn = h("button", { type: "button", class: "lp-tool lp-peek", "data-ch": "peek", "aria-label": "Peek at the English", "aria-expanded": "false", onclick: () => showEnglish(true) }, h("span", { "aria-hidden": "true", text: "👀" }));
  const closeBtn = h("button", { type: "button", class: "lp-close", "data-ch": "close", "aria-label": "Close. Your words are saved.", onclick: () => ctx.close() }, h("span", { "aria-hidden": "true", text: "✕" }));
  const friend = who ? h("div", { class: "ch-friend" }, ctx.picture("animal:" + who, 96)) : null;
  const root = h("div", { class: "ch-chat", dir: "ltr", "data-ch-chat": "1", "data-ch-mode": "" },
    h("div", { class: "lp-top" }, closeBtn, h("h2", { class: "lp-title", text: TITLE }), dots),
    h("div", { class: "lp-tools" }, peekBtn), friend, log, panel, says);
  el.appendChild(root);

  const quiet = () => { try { ctx.stopSaying(); } catch (e) { /* no speech */ } };
  const micOff = () => { try { if (ctx.speech) ctx.speech.stop(); } catch (e) { /* ignore */ } };
  const sayIt = (text, o) => { try { return Promise.resolve(ctx.say(text, o)).catch(() => false); } catch (e) { return Promise.resolve(false); } };
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const btn = (label, name, fn, soft) => h("button", { type: "button", class: "lp-next" + (soft ? " lp-quiet" : ""), "data-ch": name, onclick: fn }, label);
  const save = (fn) => { try { fn(); } catch (e) { /* saving must not stop the chat */ } };
  const addTime = () => { if (timed) return; timed = true; save(() => ctx.store.addTime(ctx.code, Math.min(20 * 60, Math.round((Date.now() - started) / 1000)))); };

  // The words of a line in the language (marked with its language and direction), its romanised spelling, and the
  // sound guide where there is no voice to say it or the script is not Latin.
  function words(line, size) {
    const box = h("span", { class: "lp-word" + (size ? " lp-" + size : "") });
    box.appendChild(ctx.text(line.t));
    if (line.tr) box.appendChild(h("span", { class: "la-tr", text: line.tr }));
    if (line.say && (!ctx.hasVoice || line.tr)) box.appendChild(h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), line.say));
    return box;
  }
  function hear(line, slow) {
    if (!ctx.hasVoice) return null; // never another language's voice: the sound guide is in the bubble instead
    const b = h("button", { type: "button", class: "la-speak lp-speak" + (slow ? " lp-slow" : ""), "data-ch": slow ? "slow" : "hear", onclick: () => sayIt(line.t, { slow: !!slow }) });
    b.innerHTML = (slow ? `<span aria-hidden="true" class="lp-turtle">🐢</span>` : SPEAKER_SVG) + `<span class="sr"></span>`;
    b.querySelector(".sr").textContent = slow ? "Hear it slowly" : "Hear it";
    return b;
  }
  // A speech bubble in the chat. side "animal" sits at the start, "model" (the answer to copy) at the end. The
  // bubble follows the language's direction, so Hebrew text lines up on the right; the chat itself is never mirrored.
  function bubble(side, line, pictureKey) {
    const en = line && line.en && !noPeek ? h("p", { class: "la-en ch-en", hidden: !(always() || peeked), text: line.en }) : null;
    const body = h("div", { class: "ch-bubble ch-" + side + (ctx.dir === "rtl" ? " ch-rtl" : ""), dir: ctx.dir, "data-ch-bubble": side },
      pictureKey ? ctx.picture(pictureKey, 96) : null, line ? words(line, "mid") : null,
      line ? h("span", { class: "ch-hear", dir: "ltr" }, hear(line), side === "model" ? hear(line, true) : null) : null, en);
    const li = h("li", { class: "ch-line ch-line-" + side }, h("span", { class: "sr", text: side === "animal" ? "The animal says: " : "The answer: " }), body);
    log.appendChild(li);
    try { li.scrollIntoView({ block: "nearest" }); } catch (e) { /* not laid out */ }
    return li;
  }
  function showEnglish(byTap) {
    if (noPeek) return;
    for (const p of log.querySelectorAll(".ch-line.is-now .ch-en")) p.hidden = false;
    peekBtn.setAttribute("aria-expanded", "true");
    if (byTap && !answered) peeked = true;
  }
  function drawDots() {
    dots.textContent = "";
    turns.forEach((t, i) => dots.appendChild(h("li", { class: i < at ? "is-done" : i === at ? "is-now" : "" })));
    dots.setAttribute("aria-label", at >= 0 && at < turns.length ? `Step ${at + 1} of ${turns.length}` : "All done");
  }
  function clearPanel() {
    if (gap) { gap.stop(); gap = null; }
    panel.textContent = ""; says.textContent = "";
  }
  const focusOn = (node) => { try { if (node) node.focus(); } catch (e) { /* ignore */ } };

  function next() {
    if (dead) return;
    run++; quiet(); micOff(); clearPanel();
    for (const li of log.querySelectorAll(".ch-line.is-now")) li.classList.remove("is-now");
    at++;
    if (at >= turns.length) return endCard();
    play(turns[at], run);
  }

  async function play(turn, mine) {
    const live = () => !dead && mine === run;
    peeked = false; answered = false;
    peekBtn.hidden = noPeek || always(); peekBtn.setAttribute("aria-expanded", "false");
    root.setAttribute("data-ch-mode", turn.mode); root.setAttribute("data-ch-kind", turn.kind);
    drawDots();
    // 1. The animal speaks (or, with no question to ask, holds up the picture).
    const asked = bubble("animal", turn.ask, turn.picture);
    asked.classList.add("is-now");
    if (turn.ask) await sayIt(turn.ask.t);
    if (!live()) return;
    // 2. The child's turn.
    if (turn.mode === "bubbles") return pickBubbles(turn, mine);
    let heard = null;
    const listens = turn.listen !== false && speechMode(ctx) === "asr";
    const ask = h("p", { class: "lp-ask", tabindex: "-1", text: turn.kind === "show" ? "What is it? Say it out loud!" : "Your turn! Say your answer out loud." });
    const tip = turn.tip ? h("p", { class: "la-note ch-tip", text: turn.tip }) : null;
    const ended = new Promise((resolve) => { gap = startGap(resolve); });
    const more = btn("More time", "more", () => { if (gap) gap.more(); }, true);
    panel.append(...[ask, tip, gap.el, listens ? h("p", { class: "ch-listening", text: "Listening" }) : null, more].filter(Boolean));
    focusOn(ask);
    if (listens) {
      let got = null;
      try { got = Promise.resolve(ctx.speech.attempt(turn.speakKey || turn.answer.t)).catch(() => null); } catch (e) { got = Promise.resolve(null); }
      const first = await Promise.race([ended.then(() => "gap"), got.then((r) => ({ r }))]);
      if (!live()) return;
      if (first === "gap") { micOff(); heard = await Promise.race([got, wait(1500).then(() => null)]); } else heard = first.r;
    } else await ended;
    if (!live()) return;
    clearPanel();
    // 3. The animal gives the answer. 4. What happens next depends on whether the device listened.
    await model(turn, mine);
    if (!live()) return;
    answered = true;
    if (heard && heard.mode === "asr") {
      const stars = Math.max(0, Math.min(3, Math.floor(Number(heard.stars) || 0)));
      if (turn.speakKey) save(() => ctx.store.recordSpeak(ctx.code, turn.speakKey, stars));
      else if (turn.key) save(() => ctx.store.record(ctx.code, turn.key, { result: "seen" }));
      says.textContent = stars >= 3 ? FEEDBACK[3] : stars >= 1 ? FEEDBACK[1] : FEEDBACK[0];
      root.setAttribute("data-ch-stars", String(stars));
      const go = btn("Next", "next", next);
      panel.appendChild(go); focusOn(go);
      return;
    }
    // No listening: the child is the judge, and either answer is fine.
    let saved = false;
    const seen = () => { if (saved) return; saved = true; if (turn.key) save(() => ctx.store.record(ctx.code, turn.key, { result: "seen" })); };
    const question = h("p", { class: "lp-ask", tabindex: "-1", text: SAID_QUESTION });
    const yes = btn("Yes", "yes", () => { seen(); next(); });
    const now = btn("I'll say it now", "now", () => {
      seen();
      panel.textContent = "";
      const said = btn("I said it", "said", next);
      panel.append(h("p", { class: "lp-ask", text: "Say it out loud!" }), said);
      focusOn(said);
      sayIt(turn.answer.t);
    }, true);
    panel.append(question, h("div", { class: "lp-row lp-two" }, yes, now));
    focusOn(question);
  }

  // The model answer: shown in a bubble and said by the animal.
  async function model(turn, mine) {
    const li = bubble("model", turn.answer, turn.kind === "name" || !turn.picture || turn.then ? null : turn.picture);
    li.classList.add("is-now");
    await sayIt(turn.answer.t);
    if (dead || mine !== run || !turn.then) return;
    const line = (function () { const it = ctx.get(turn.then); return it ? { t: it.t, en: it.en || "", tr: it.tr || null, say: it.say || null } : null; })();
    if (!line) return;
    bubble("model", line, turn.then).classList.add("is-now");
    await sayIt(line.t);
  }

  // Two answer bubbles. A wrong tap wobbles once and fades, the right one glows and is said, and the child taps it to go on.
  function pickBubbles(turn, mine) {
    let missed = false, done = false;
    const ask = h("p", { class: "lp-ask", tabindex: "-1", text: "Tap your answer." });
    const list = h("ul", { class: "ch-picks", "aria-label": "Answers" });
    const buttons = new Map();
    const rightLine = (turn.bubbles.find((b) => b.id === turn.right) || {}).line || turn.answer;
    const pick = async (id) => {
      if (done || dead || mine !== run) return;
      const b = buttons.get(id);
      if (id !== turn.right) {
        if (missed) return;
        missed = true;
        b.classList.add(ctx.reduceMotion ? "lp-faded" : "lp-wobble"); b.disabled = true;
        setTimeout(() => b.classList.add("lp-faded"), 500);
        const right = buttons.get(turn.right);
        if (right) { right.classList.add("lp-glow"); focusOn(right); }
        const almost = turn.speakKey ? almostLine(ctx, turn.speakKey) : null; // never "It is hello."
        says.textContent = "";
        says.appendChild(almost && almost.t ? ctx.text(almost.t, "lp-mid") : ctx.text(rightLine.t, "lp-mid"));
        sayIt(rightLine.t);
        return;
      }
      done = true; answered = true;
      b.classList.remove("lp-glow"); b.classList.add("is-right");
      for (const [k, x] of buttons) if (k !== id) { x.disabled = true; x.classList.add("lp-faded"); }
      const result = missed ? "wrong" : peeked ? "helped" : "right";
      root.setAttribute("data-ch-result", result);
      if (turn.key) save(() => ctx.store.record(ctx.code, turn.key, { skill: "l", result }));
      quiet();
      says.textContent = "";
      if (!missed) {
        const list2 = ctx.plus && Array.isArray(ctx.plus.praise) ? ctx.plus.praise.filter((p) => p && p.t) : [];
        const p = list2.length ? list2[Math.floor(ctx.rand() * list2.length) % list2.length] : fill(ctx, "yes", {});
        if (p && p.t) says.appendChild(ctx.text(p.t, "lp-mid")); else says.textContent = "You listened carefully!";
      }
      await model(turn, mine);
      if (dead || mine !== run) return;
      ask.hidden = true;
      const go = btn("Next", "next", next);
      panel.appendChild(go); focusOn(go);
    };
    for (const opt of turn.bubbles) {
      const b = h("button", { type: "button", class: "ch-pick ch-bubble ch-me" + (ctx.dir === "rtl" ? " ch-rtl" : ""), dir: ctx.dir, "data-ch-pick": opt.id, onclick: () => pick(opt.id) },
        opt.picture ? ctx.picture(opt.picture, 72) : null, words(opt.line, "mid"));
      buttons.set(opt.id, b);
      list.appendChild(h("li", null, b));
    }
    // Arrow keys move between the two bubbles (never mirrored, also for Hebrew).
    list.addEventListener("keydown", (e) => {
      const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
      if (!step) return;
      const open = Array.from(buttons.values()).filter((x) => !x.disabled), i = open.indexOf(document.activeElement);
      if (i < 0 || !open.length) return;
      e.preventDefault();
      focusOn(open[(i + step + open.length) % open.length]);
    });
    panel.append(ask, list);
    focusOn(ask);
  }

  function endCard() {
    addTime();
    root.setAttribute("data-ch-mode", "end"); root.removeAttribute("data-ch-kind");
    peekBtn.hidden = true; drawDots();
    const head = h("h3", { class: "lp-endtitle", tabindex: "-1", text: "What a nice chat!" });
    const again = btn("Again", "again", () => { if (typeof onAgain === "function") onAgain(); }, true);
    const done = btn("Done", "done", () => ctx.close());
    panel.appendChild(h("div", { class: "lp-card ch-end", "data-ch-end": "1" }, head, h("p", { class: "lp-ask", text: "You talked with the animal. Come and chat again soon!" }),
      h("div", { class: "lp-row lp-two" }, typeof onAgain === "function" ? again : null, done)));
    focusOn(head);
  }

  drawDots();
  next();

  return function stop() {
    if (dead) return;
    dead = true; run++;
    if (gap) { gap.stop(); gap = null; }
    quiet(); addTime();
    try { if (ctx.speech) { ctx.speech.stop(); ctx.speech.drop(); } } catch (e) { /* ignore */ } // nothing heard is kept
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "chat",
  title: TITLE,
  icon: "pic:hi",
  order: 11,
  // A chat needs hello words; everything else is optional.
  available(ctx) { try { return ctx.keys("w", "hello").some((k) => { const it = ctx.get(k); return !!it && !!it.t; }); } catch (e) { return false; } },
  mount(el, ctx) {
    let stop = null;
    const start = () => {
      if (stop) stop();
      stop = null; el.textContent = "";
      const script = buildScript(ctx);
      if (!script.length) {
        el.appendChild(h("div", { class: "lp-card ch-empty" }, h("h2", { class: "lp-title", text: TITLE }),
          h("p", { class: "lp-ask", text: "The animals are learning to say hello in this language. Try another game for now!" }),
          h("button", { type: "button", class: "lp-next", "data-ch": "back", onclick: () => ctx.close() }, "Back")));
        return;
      }
      stop = runChat(el, ctx, script, { onAgain: start });
    };
    start();
    return () => { if (stop) stop(); stop = null; el.textContent = ""; };
  },
};
