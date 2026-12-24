// Language Animals "plus", part 15: the grown-up area.
//
// A grown-up first answers the app's own small multiplication (the same question, wording and "rest after three
// misses" rule as js/gate.js, in a dialog of this file's own: gate.js's dialog is for links out). Only then are
// the progress and the controls put on the page; before that they do not exist, so a child cannot reach them.
//
//   1. Progress       what has been met and how well it is known, in plain words. No grades, no percentages.
//   2. Microphone     the one switch that turns the microphone on (settings.mic, off by default).
//   3. Options        new words a day, English, sound guide, tricky mode, the "how much do you know" card, reset.
//   4. Tips           six lines for playing together.
//   5. Limits         what the app can and cannot tell you about speaking.
//
// Nothing here leaves the device: no export, no share, no link out. Everything is read and written through
// ctx.store. Settings this file writes: mic, newPerDay, peek, guide ("always" | "tap"), tricky (true | false).
import { h, plant, wordBlock } from "./runner.js";
import { dayKey, LEVEL_NAMES } from "./store.js";
import { NAMES as LANG_NAMES } from "./script.js";
import { randomProblem, question, TRIES_BEFORE_REST, REST_SECONDS, RESTING, WRONG } from "../gate.js";

export const NEW_PER_DAY = [3, 6, 9];
export const GUIDE_SETTING = "guide";   // "always" (default) or "tap"
export const TRICKY_SETTING = "tricky"; // the same name frogsays.js reads
export const MIC_LABEL = "Let my child practise speaking with the microphone";
export const MIC_TEXT = "Sounds are checked on this device. Nothing is recorded to keep, and nothing is sent anywhere.";
export const MODE_ASR = "Listens for the word (on this device)";
export const MODE_COMPARE = "Records so your child can hear themselves";
export const STARS_NOTE = "Stars are a rough guide and encouragement, not an assessment.";
export const TIPS = [
  "Sit together for the first few visits.",
  "Use the new words during the day: at breakfast, on a walk, at bedtime.",
  "Belize Kriol, Nigerian Pidgin, Egyptian Arabic and Hausa have no computer voice yet. Read the sound guide aloud together.",
  "Five minutes a day does more than one long session.",
  "Praise trying and careful listening, not getting it right.",
  "The stars are a rough guide. A good try can get one star.",
];
export const LIMITS = {
  can: [
    "Where the device can listen for words by itself, the app can tell whether it heard the word your child was trying to say, or something near it. That means the word was clear to a general listening program made mostly from adult voices.",
    "Everywhere else, the app records a short try and plays it back next to the animal's voice. It can say whether the two were about the same length and rhythm. Hearing yourself is what does the teaching.",
  ],
  cannot: [
    "It cannot tell which sound was wrong.",
    "It cannot judge accent, vowels, a rolled r, or which part of a word is stressed.",
    "It hears children's voices, short words, names and noisy rooms less well. A child who said the word right will sometimes get one star, and a different word that sounds alike may get three.",
    "The animal's voice is a computer voice, not a recording of a person, and it says some words imperfectly. Belize Kriol, Nigerian Pidgin, Egyptian Arabic and Hausa have no voice at all.",
    "Listening for words does not work in every language or on every device. The app checks each time.",
  ],
  note: "The microphone is off until a grown-up turns it on. Sounds are handled on this device, and are not kept or sent anywhere. " + STARS_NOTE,
};
// Every language the app knows, by number of speakers (script.js); a file's own "language.en" wins where there is one.
const NAMES = Object.fromEntries(Object.entries(LANG_NAMES).map(([c, n]) => [c, n.en]));
const SKILL_NAMES = { l: "Listening", r: "Reading", s: "Speaking", b: "Building sentences" };

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const count = (v) => { const n = Math.floor(Number(v)); return Number.isFinite(n) && n > 0 ? n : 0; };
const times = (n) => (n === 1 ? "once" : `${n} times`);
const settingsOf = (ctx) => { try { const s = ctx.store.settings(); return isObj(s) ? s : {}; } catch (e) { return {}; } };

/** The language's English name ("Spanish"). */
export function languageName(ctx) {
  const lang = ctx && ctx.content && ctx.content.language;
  return (lang && typeof lang.en === "string" && lang.en) || NAMES[ctx.code] || String(ctx.code || "");
}
/** Every key of the language that can be practised: words, animals, weather sentences, commands, sounds. */
export function allKeys(ctx) {
  const out = [], seen = new Set();
  for (const kind of ["w", "a", "m", "c", "s"]) {
    let list = [];
    try { list = ctx.keys(kind) || []; } catch (e) { list = []; }
    for (const k of list) if (!seen.has(k)) { seen.add(k); out.push(k); }
  }
  return out;
}

/**
 * report(ctx, now) -> what section 1 shows for ctx's language. Every number comes from ctx.store:
 *   summary     store.summary(code, allKeys(ctx), now) as it is
 *   total, met, levels[5], dueNow, week[7], visits
 *   secWeek, minutesWeek            time in the last seven days
 *   practised { l, r, b, s }        answers given in each skill (s: speaking tries on the days still kept)
 *   enjoy [{ key, t, tr, say, lapses }]   the five words that needed the most help (most first; none if no word did)
 *   speaking { tries, triesWeek, best, starred: [words with 1, 2, 3 stars] }
 */
export function report(ctx, now) {
  const t = typeof now === "number" && Number.isFinite(now) ? now : Date.now();
  const code = ctx.code, store = ctx.store, keys = allKeys(ctx);
  const s = store.summary(code, keys, t);
  let days = {};
  try { const p = store.load(code); if (p && isObj(p.days)) days = p.days; } catch (e) { days = {}; }
  const base = new Date(t);
  let secWeek = 0, triesWeek = 0, tries = 0;
  for (let i = 0; i < 7; i++) {
    const d = days[dayKey(new Date(base.getFullYear(), base.getMonth(), base.getDate() - i, 12).getTime())];
    if (isObj(d)) { secWeek += count(d.sec); triesWeek += count(d.spk); }
  }
  for (const k of Object.keys(days)) if (isObj(days[k])) tries += count(days[k].spk);
  const hard = [], starred = [0, 0, 0];
  let best = 0;
  keys.forEach((key, i) => {
    const it = store.item(code, key);
    if (it.lapses > 0) hard.push({ key, lapses: it.lapses, i });
    if (it.stars >= 1 && it.stars <= 3) { starred[it.stars - 1]++; best = Math.max(best, it.stars); }
  });
  hard.sort((a, b) => b.lapses - a.lapses || a.i - b.i);
  const enjoy = hard.slice(0, 5).map((x) => { const it = ctx.get(x.key) || {}; return { key: x.key, t: it.t || "", tr: it.tr || null, say: it.say || null, lapses: x.lapses }; });
  return {
    code, summary: s, total: s.total, met: s.total - s.levels[0], levels: s.levels.slice(), dueNow: s.dueNow,
    week: s.week.slice(), visits: s.week.filter(Boolean).length, secWeek, minutesWeek: Math.round(secWeek / 60),
    practised: { l: s.skills.l[1], r: s.skills.r[1], b: s.skills.b[1], s: tries },
    enjoy, speaking: { tries, triesWeek, best, starred },
  };
}
/** The other languages that have something saved: [{ code, name, met, dueNow }]. Only counts; their words are not loaded. */
export function otherLanguages(ctx, now) {
  const out = [];
  for (const code of Object.keys(NAMES)) {
    if (code === ctx.code) continue;
    try {
      const p = ctx.store.load(code), keys = p && isObj(p.items) ? Object.keys(p.items) : [];
      if (!keys.length) continue;
      const s = ctx.store.summary(code, keys, now);
      const met = s.total - s.levels[0];
      if (met > 0) out.push({ code, name: NAMES[code], met, dueNow: s.dueNow });
    } catch (e) { /* a damaged record is simply not listed */ }
  }
  return out;
}

/**
 * deviceMode(ctx) -> { mode: "asr" | "compare" | "none", line, why }: what the microphone would do on this device
 * for this language. The speech object answers "off" while the switch is off, so until then the answer is what
 * the web app always does: record and play back (it never uses a browser's speech-to-text).
 */
export function deviceMode(ctx) {
  const lang = languageName(ctx), sp = ctx.speech;
  if (!sp || typeof sp.mode !== "function") {
    return { mode: "none", line: "The microphone cannot be used in this browser.",
      why: "Speaking games still work: your child listens, says the words out loud, and taps “I said it”." };
  }
  let m = "off";
  try { m = sp.mode(); } catch (e) { m = "off"; }
  if (m === "asr") return { mode: "asr", line: MODE_ASR, why: `This device can listen for ${lang} words by itself, so nothing has to be sent anywhere.` };
  if (m === "off" && settingsOf(ctx).mic === true) {
    return { mode: "none", line: "The microphone cannot be used right now.",
      why: "The browser may have been told not to allow it, or the page may not be on a secure address. Speaking games still work without it." };
  }
  return { mode: "compare", line: MODE_COMPARE,
    why: "A browser's own listening can send sound to a server, so the app never uses it. " +
      "Instead it records a short try, plays it back next to the animal's voice, and then lets it go." +
      (ctx.hasVoice ? "" : ` This device has no ${lang} voice, so your child hears only their own try.`) };
}

/** True only when the typed text is the right whole number (spaces around it are fine). */
export function checkAnswer(typed, a, b) {
  const v = String(typed == null ? "" : typed).trim();
  return /^\d+$/.test(v) && Number(v) === a * b;
}
/** Turns the microphone switch on or off (call only after the check). The app's older switch in speak.js follows. */
export function setMic(ctx, on) {
  const want = on === true;
  ctx.store.setSetting("mic", want);
  return import("../speak.js").then((m) => {
    if (m && typeof m.setSpeaking === "function" && typeof m.speakingOn === "function" && m.speakingOn() !== want) m.setSpeaking(want);
    return want;
  }).catch(() => want);
}
/**
 * Lets the "Do you know some words already?" game (Quick peek, placement.js) be played again for this language.
 * placed[code] = false is placement.js's "a grown-up asked for it again": its tile comes back, also where the device
 * has no voice for the language. Nothing learnt is lost.
 */
export function forgetPlacement(ctx) {
  const placed = { ...(isObj(settingsOf(ctx).placed) ? settingsOf(ctx).placed : {}) };
  placed[ctx.code] = false;
  ctx.store.setSetting("placed", placed);
}

// ---------------- the check: kept for the whole visit, so closing and opening again does not skip the rest ----------------
let misses = 0, restingUntil = 0;
/** For tests: start the check afresh, or set when the rest ends (ms). */
export function _gate(reset = true, until = 0) { if (reset) misses = 0; restingUntil = until; return { misses, restingUntil }; }

const STYLE_ID = "lpGrownStyle";
function addStyle() {
  if (typeof document === "undefined" || document.getElementById(STYLE_ID)) return;
  const s = document.createElement("style");
  s.id = STYLE_ID;
  s.textContent = `
.lpg{background:var(--group,#fff);border-radius:18px;padding:12px 14px 18px;color:var(--plain-ink,inherit)}
.lpg h3{font:700 1.125rem/1.3 var(--round,inherit);margin:18px 0 8px}
.lpg h4{font:700 1rem/1.3 var(--round,inherit);margin:14px 0 6px}
.lpg p{margin:0 0 8px;line-height:1.45}
.lpg-small{color:var(--muted,inherit);font-size:.9375rem}
.lpg-list{display:flex;flex-direction:column;gap:6px;margin:0 0 8px}
.lpg-list.lpg-bullets li{padding-left:1.1em;text-indent:-1.1em}
.lpg-list.lpg-bullets li::before{content:"• "}
.lpg-levels{display:flex;flex-wrap:wrap;gap:10px;margin:0 0 8px}
.lpg-levels li{display:flex;align-items:center;gap:6px;padding:6px 10px;border-radius:12px;background:color-mix(in srgb,var(--accent,#0f7a6b) 8%,var(--group,#fff))}
.lpg-week{display:flex;gap:8px;align-items:center;margin:0 0 4px;direction:ltr}
.lpg-week li{width:18px;height:18px;border-radius:50%;border:2px solid var(--muted,#666);box-sizing:border-box}
.lpg-week li.is-on{background:var(--accent,#0f7a6b);border-color:var(--accent,#0f7a6b);border-radius:4px}
.lpg-enjoy{display:grid;grid-template-columns:repeat(auto-fill,minmax(140px,1fr));gap:10px}
.lpg-enjoy li{padding:8px;border-radius:14px;border:2px solid var(--rule,#bbb);display:flex;flex-direction:column;align-items:center;gap:4px}
.lpg-switch,.lpg-opt{display:flex;align-items:center;gap:12px;min-height:48px;padding:4px 0;font:600 1rem/1.3 var(--round,inherit)}
.lpg-switch input,.lpg-opt input{flex:none;width:28px;height:28px;margin:0 4px;accent-color:var(--accent,#0f7a6b)}
.lpg fieldset{border:0;margin:0 0 10px;padding:0;min-width:0}
.lpg legend{font:700 1rem/1.3 var(--round,inherit);padding:0;margin:0 0 2px}
.lpg-btn{display:inline-flex;align-items:center;justify-content:center;min-height:48px;padding:0 16px;margin:4px 8px 8px 0;border-radius:14px;background:transparent;color:var(--accent,#0f7a6b);box-shadow:inset 0 0 0 2px var(--accent,#0f7a6b);font:700 1rem/1.2 var(--round,inherit)}
.lpg-btn.lpg-strong{background:var(--accent,#0f7a6b);color:var(--accent-ink,#fff);box-shadow:none}
.lpg-confirm{padding:12px;border-radius:14px;border:2px solid var(--rule,#bbb);margin:0 0 10px}
.lpg-gate{border:0;border-radius:18px;padding:18px;max-width:min(440px,92vw);background:var(--group,#fff);color:var(--plain-ink,#111)}
.lpg-gate::backdrop{background:rgba(0,0,0,.45)}
.lpg-gate h2{font:700 1.25rem/1.3 var(--round,inherit);margin:0 0 8px}
.lpg-q{font:700 1.25rem/1.3 var(--round,inherit)}
.lpg-gate input{display:block;width:100%;box-sizing:border-box;min-height:48px;padding:0 12px;border-radius:12px;border:2px solid var(--rule,#888);font:inherit;font-size:1.25rem;margin:0 0 8px}
.lpg-msg{min-height:1.5em;font-weight:700}
`;
  document.head.appendChild(s);
}

// ---------------- the screen ----------------
function mount(el, ctx) {
  addStyle();
  const code = ctx.code, lang = languageName(ctx);
  let gone = false, open = false, restTimer = 0, offStore = null, dialog = null, drawProgress = null;
  const root = h("div", { class: "lpg", "data-lpg": code, "data-lpg-open": "0" });
  el.appendChild(root);
  const live = h("p", { class: "sr", role: "status", "aria-live": "polite" });
  const leave = () => { try { ctx.close(); } catch (e) { /* the tiles come back when the screen is left */ } };

  // ---- the check ----
  function showGate() {
    let [a, b] = randomProblem();
    const q = h("p", { class: "lpg-q", id: "lpgQ", text: question(a, b) });
    const input = h("input", { id: "lpgAnswer", type: "text", inputmode: "numeric", autocomplete: "off", "aria-labelledby": "lpgQ", "aria-describedby": "lpgMsg" });
    const msg = h("p", { class: "lpg-msg", id: "lpgMsg", role: "status", "aria-live": "polite" });
    const go = h("button", { type: "submit", class: "lpg-btn lpg-strong", id: "lpgGo" }, "Open the grown-up area");
    const resting = () => restingUntil > Date.now();
    const showRest = () => {
      const on = resting();
      go.disabled = on;
      if (on) {
        msg.textContent = RESTING; input.setAttribute("aria-invalid", "true");
        clearTimeout(restTimer);
        restTimer = setTimeout(() => {
          if (gone || resting()) return;
          restingUntil = 0; go.disabled = false;
          if (msg.textContent === RESTING) { msg.textContent = ""; input.removeAttribute("aria-invalid"); }
        }, Math.max(0, restingUntil - Date.now()) + 50);
      }
    };
    const form = h("form", { novalidate: true, onsubmit: (e) => {
      e.preventDefault();
      if (resting()) { input.value = ""; showRest(); return; }
      if (checkAnswer(input.value, a, b)) { misses = 0; closeGate(); showArea(); return; }
      misses += 1;
      msg.textContent = WRONG; input.setAttribute("aria-invalid", "true");
      [a, b] = randomProblem(); q.textContent = question(a, b);
      input.value = "";
      if (misses >= TRIES_BEFORE_REST) { misses = 0; restingUntil = Date.now() + REST_SECONDS * 1000; showRest(); }
      try { input.focus(); } catch (err) { /* ignore */ }
    } },
      h("h2", { id: "lpgGateTitle", text: "Ask a grown-up" }),
      h("p", { text: `This part is for grown-ups: ${lang} progress, the microphone and the options. A grown-up can type the answer to open it.` }),
      q, input, msg, go,
      h("button", { type: "button", class: "lpg-btn", id: "lpgCancel", onclick: () => { closeGate(); leave(); } }, "Not now"));
    dialog = h("dialog", { class: "lpg-gate", id: "lpgGate", "aria-labelledby": "lpgGateTitle" }, form);
    dialog.addEventListener("cancel", (e) => { e.preventDefault(); closeGate(); leave(); }); // the Escape key
    root.appendChild(dialog);
    try { dialog.showModal(); } catch (e) { dialog.setAttribute("open", ""); }
    showRest();
    try { input.focus(); } catch (e) { /* ignore */ }
  }
  function closeGate() {
    clearTimeout(restTimer);
    const d = dialog; dialog = null;
    if (!d) return;
    try { if (d.open && typeof d.close === "function") d.close(); } catch (e) { /* ignore */ }
    if (d.parentNode) d.parentNode.removeChild(d);
  }

  // ---- section 1: progress ----
  function progressSection() {
    const box = h("section", { class: "lpg-sec", "data-lpg-section": "progress", "aria-labelledby": "lpgProgressTitle" });
    drawProgress = () => {
      const r = report(ctx);
      box.textContent = "";
      box.appendChild(h("h3", { id: "lpgProgressTitle", text: `${lang}: how it is going` }));
      box.appendChild(h("p", { "data-lpg-met": r.met, "data-lpg-total": r.total }, `Words and sentences met: ${r.met} of ${r.total}.`));
      box.appendChild(h("ul", { class: "lpg-levels", "aria-label": "How well they are known" }, [1, 2, 3, 4].map((lv) =>
        h("li", { "data-lpg-level": lv, "data-lpg-count": r.levels[lv] }, plant(lv, 32), `${LEVEL_NAMES[lv]}: ${r.levels[lv]}`))));
      box.appendChild(h("p", { class: "lpg-small", text: "A seed has just been met. A sprout, then a bud, then a flower: remembered again after a longer and longer wait." }));
      box.appendChild(h("p", { "data-lpg-due": r.dueNow }, r.dueNow ? `Ready to practise again now: ${r.dueNow}.` : "Nothing is waiting to be practised right now."));
      box.appendChild(h("ol", { class: "lpg-week", "aria-hidden": "true" }, r.week.map((on) => h("li", { class: on ? "is-on" : null }))));
      box.appendChild(h("p", { "data-lpg-visits": r.visits }, `Days played in the last seven: ${r.visits}.`));
      box.appendChild(h("p", { "data-lpg-minutes": r.minutesWeek }, r.secWeek <= 0 ? "Time played in the last seven days: none yet."
        : r.minutesWeek < 1 ? "Time played in the last seven days: less than a minute."
        : `Time played in the last seven days: about ${r.minutesWeek} ${r.minutesWeek === 1 ? "minute" : "minutes"}.`));
      box.appendChild(h("ul", { class: "lpg-list" }, ["l", "r", "s", "b"].map((s) =>
        h("li", { "data-lpg-skill": s, "data-lpg-times": r.practised[s] }, `${SKILL_NAMES[s]}: ${r.practised[s] ? "practised " + times(r.practised[s]) : "not practised yet"}.`))));

      box.appendChild(h("h4", { text: "Words to enjoy together" }));
      if (!r.enjoy.length) box.appendChild(h("p", { "data-lpg-enjoy": "", text: "No word has needed extra help yet." }));
      else {
        box.appendChild(h("p", { class: "lpg-small", text: "These have needed the most help. Say them together when the moment comes up." }));
        box.appendChild(h("ul", { class: "lpg-enjoy", "data-lpg-enjoy": r.enjoy.map((x) => x.key).join(",") }, r.enjoy.map((x) =>
          h("li", { "data-lpg-word": x.key }, ctx.picture(x.key, 56), wordBlock(ctx, x.key, { guide: true })))));
      }

      box.appendChild(h("h4", { text: "Speaking" }));
      const sp = r.speaking;
      box.appendChild(h("p", { "data-lpg-tries": sp.tries, "data-lpg-best": sp.best },
        sp.tries ? `Tries with the microphone: ${sp.tries}${sp.triesWeek !== sp.tries ? ` (${sp.triesWeek} in the last seven days)` : ""}. ` +
          (sp.best ? `Most stars on one word so far: ${sp.best} of 3.` : "No stars yet, which is fine.")
          : "No tries with the microphone yet."));
      box.appendChild(h("p", { class: "lpg-small", text: STARS_NOTE + " See “What this app can and cannot tell you” below." }));

      const others = otherLanguages(ctx);
      if (others.length) {
        box.appendChild(h("h4", { text: "Other languages" }));
        box.appendChild(h("ul", { class: "lpg-list", "data-lpg-others": others.map((o) => o.code).join(",") }, others.map((o) =>
          h("li", { "data-lpg-other": o.code }, `${o.name}: ${o.met} met${o.dueNow ? `, ${o.dueNow} ready to practise again` : ""}. Choose ${o.name} on the Language Animals screen to see more.`))));
      }
    };
    drawProgress();
    return box;
  }

  // ---- section 2: speaking and the microphone ----
  function micSection() {
    const box = h("section", { class: "lpg-sec", "data-lpg-section": "mic", "aria-labelledby": "lpgMicTitle" }, h("h3", { id: "lpgMicTitle", text: "Speaking and the microphone" }));
    const sw = h("input", { type: "checkbox", role: "switch", id: "lpgMic", "aria-describedby": "lpgMicText" });
    sw.checked = settingsOf(ctx).mic === true;
    const modeLine = h("p", { id: "lpgMode" }), why = h("p", { class: "lpg-small", id: "lpgModeWhy" }), ask = h("p", { class: "lpg-small", id: "lpgMicAsk" });
    const draw = () => {
      const m = deviceMode(ctx);
      modeLine.setAttribute("data-lpg-mode", m.mode);
      modeLine.textContent = (m.mode === "none" ? "" : "With the microphone on, this device: ") + m.line + (m.mode === "none" ? "" : ".");
      why.textContent = m.why;
      ask.textContent = sw.checked && m.mode !== "none" ? "The browser asks for permission the first time your child records." : "";
    };
    sw.addEventListener("change", () => {
      const on = sw.checked === true;
      live.textContent = on ? "The microphone is on for speaking practice." : "The microphone is off.";
      setMic(ctx, on).then(() => { if (!gone) draw(); });
      draw();
    });
    box.appendChild(h("label", { class: "lpg-switch", for: "lpgMic" }, sw, h("span", { text: MIC_LABEL })));
    box.appendChild(h("p", { id: "lpgMicText", text: MIC_TEXT }));
    box.append(modeLine, why, ask);
    box.appendChild(h("p", { class: "lpg-small", text: "With the microphone off, your child still listens and says the words out loud. Nothing is recorded." }));
    draw();
    // The app's older speaking switch (the first Language Animals screen) counts as well: show it as on if it is.
    import("../speak.js").then((m) => {
      if (gone || !m || typeof m.speakingOn !== "function" || !m.speakingOn() || sw.checked) return;
      sw.checked = true; draw();
    }).catch(() => {});
    return box;
  }

  // ---- section 3: options ----
  function radios(name, legend, choices, current, onPick) {
    return h("fieldset", { "data-lpg-option": name }, h("legend", { text: legend }), choices.map(([value, label]) => {
      const id = `lpg-${name}-${value}`;
      const input = h("input", { type: "radio", name: "lpg-" + name, id, value: String(value) });
      input.checked = value === current;
      input.addEventListener("change", () => { if (input.checked) { onPick(value); live.textContent = `${legend}: ${label}.`; } });
      return h("label", { class: "lpg-opt", for: id }, input, h("span", { text: label }));
    }));
  }
  function optionsSection() {
    const s = settingsOf(ctx), set = (name, value) => { try { ctx.store.setSetting(name, value); } catch (e) { /* the choice holds until the page is left */ } };
    const box = h("section", { class: "lpg-sec", "data-lpg-section": "options", "aria-labelledby": "lpgOptTitle" }, h("h3", { id: "lpgOptTitle", text: "Options" }));
    const perDay = NEW_PER_DAY.includes(s.newPerDay) ? s.newPerDay : 6;
    box.appendChild(radios("newPerDay", "New words a day", NEW_PER_DAY.map((n) => [n, String(n)]), perDay, (v) => set("newPerDay", v)));
    box.appendChild(radios("peek", "Show the English", [["tap", "Only when the peek button is tapped"], ["always", "Always"]], s.peek === "always" ? "always" : "tap", (v) => set("peek", v)));
    box.appendChild(radios(GUIDE_SETTING, "Show the sound guide", [["always", "Always"], ["tap", "Only when it is tapped (for children who read the words)"]], s[GUIDE_SETTING] === "tap" ? "tap" : "always", (v) => set(GUIDE_SETTING, v)));
    const tricky = h("input", { type: "checkbox", role: "switch", id: "lpgTricky" });
    tricky.checked = s[TRICKY_SETTING] === true;
    tricky.addEventListener("change", () => { set(TRICKY_SETTING, tricky.checked === true); live.textContent = tricky.checked ? "Tricky mode is on." : "Tricky mode is off."; });
    box.appendChild(h("label", { class: "lpg-switch", for: "lpgTricky" }, tricky, h("span", { text: "Tricky mode in Frog Says" })));
    box.appendChild(h("p", { class: "lpg-small", text: "Adds “Only when the frog says please” rounds for words your child knows very well. Leave it off for younger children." }));

    box.appendChild(h("h4", { text: "Start again" }));
    box.appendChild(h("button", { type: "button", class: "lpg-btn", id: "lpgPeekAgain", onclick: () => {
      try { forgetPlacement(ctx); live.textContent = "Quick peek is back on the Language Animals screen."; } catch (e) { /* the question is simply not asked again */ }
    } }, "Play Quick peek again (“Do you know some words already?”)"));
    box.appendChild(h("p", { class: "lpg-small", text: "Its tile comes back on the Language Animals screen. Nothing your child has learnt is lost. Words they already know skip ahead." }));

    // Reset: two questions, the second one naming the language.
    const zone = h("div", { id: "lpgResetZone" });
    const start = h("button", { type: "button", class: "lpg-btn", id: "lpgReset" }, `Reset ${lang}`);
    const back = (say) => { zone.textContent = ""; zone.appendChild(start); if (say) live.textContent = say; try { start.focus(); } catch (e) { /* ignore */ } };
    const panel = (step, text, yesLabel, onYes) => {
      const keep = h("button", { type: "button", class: "lpg-btn lpg-strong", id: "lpgResetKeep", onclick: () => back("Nothing was changed.") }, "Keep everything");
      zone.textContent = "";
      zone.appendChild(h("div", { class: "lpg-confirm", role: "group", "aria-label": "Reset", "data-lpg-reset-step": step }, h("p", { text }), keep,
        h("button", { type: "button", class: "lpg-btn", id: "lpgResetYes" + step, onclick: onYes }, yesLabel)));
      try { keep.focus(); } catch (e) { /* ignore */ }
    };
    start.addEventListener("click", () => panel(1, "Start this language again from the beginning, on this device?", "Yes, go on", () =>
      panel(2, `This forgets every word and plant in ${lang}. Other languages stay as they are. It cannot be undone.`, `Forget everything in ${lang}`, () => {
        try { ctx.store.reset(code); } catch (e) { /* nothing to forget */ }
        back(`${lang} has been reset.`);
        if (drawProgress) drawProgress();
      })));
    zone.appendChild(start);
    box.appendChild(zone);
    return box;
  }

  // ---- sections 4 and 5: words only ----
  const bullets = (lines) => h("ul", { class: "lpg-list lpg-bullets" }, lines.map((t) => h("li", { text: t })));
  function tipsSection() {
    return h("section", { class: "lpg-sec", "data-lpg-section": "tips", "aria-labelledby": "lpgTipsTitle" }, h("h3", { id: "lpgTipsTitle", text: "Tips for playing together" }), bullets(TIPS));
  }
  function limitsSection() {
    return h("section", { class: "lpg-sec", "data-lpg-section": "limits", "aria-labelledby": "lpgLimitsTitle" },
      h("h3", { id: "lpgLimitsTitle", text: "What this app can and cannot tell you" }),
      h("h4", { text: "What it can do" }), bullets(LIMITS.can),
      h("h4", { text: "What it cannot do" }), bullets(LIMITS.cannot),
      h("p", { text: LIMITS.note }));
  }

  // Older learners (docs/language-advanced-spec.md 2): the band for this device and the "I am 11 or older" line.
  // Filled from adv/older.js when it loads; if it cannot load, the place stays empty.
  function olderSection() {
    const slot = h("div", { "data-lpg-slot": "older" });
    import("./adv/older.js").then((m) => { if (!gone && m && typeof m.learnerSection === "function") slot.appendChild(m.learnerSection(ctx)); }).catch(() => {});
    return slot;
  }
  function showArea() {
    if (gone || open) return;
    open = true;
    root.setAttribute("data-lpg-open", "1");
    const title = h("h2", { class: "lp-title", id: "lpgTitle", tabindex: "-1", text: "For grown-ups" });
    root.append(
      h("div", { class: "lp-top" }, h("button", { type: "button", class: "lp-close", id: "lpgClose", "aria-label": "Close the grown-up area", onclick: leave }, "✕"), title),
      live, progressSection(), micSection(), optionsSection(), olderSection(), tipsSection(), limitsSection(),
      h("button", { type: "button", class: "lp-next", id: "lpgDone", onclick: leave }, "Done"));
    // Anything saved while this is open (another tab of this page cannot do it, but a reset here can) shows at once.
    try { if (typeof ctx.store.onChange === "function") offStore = ctx.store.onChange((c) => { if (!gone && c === code && drawProgress) drawProgress(); }); } catch (e) { offStore = null; }
    try { title.focus(); } catch (e) { /* ignore */ }
  }

  showGate();
  return () => {
    if (gone) return;
    gone = true;
    closeGate();
    if (typeof offStore === "function") { try { offStore(); } catch (e) { /* ignore */ } }
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "grownup",
  title: "For grown-ups",
  icon: "wx:moon",
  order: 15,
  available: () => true,
  mount,
};
