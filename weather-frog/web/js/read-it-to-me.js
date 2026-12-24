// "Read it to me": a speaker button by the one-sentence forecast, and one on an animal's "Learn more" screen.
// Forecast: the place, the temperature, the frog's sentence, what to wear and the alert sentence (when there is one).
// Learn more: the animal's common name and its home sentence. The Latin name stays on the screen and is not spoken.
// A second tap stops it. It also stops when the tab or the sheet changes, when the place changes, and when the page is put away.
// The voice is the device's own (speechSynthesis with a voice that works on the device). Nothing is sent anywhere.
// Where there is no such voice the buttons stay away. The same words as the iPhone app (Core/Briefing.swift, spoken...).
import { currentPlace } from "./state.js";
import { KID_ALERT_LINE } from "./brain.js";

export const READ_LABEL = "Read it to me";
export const STOP_LABEL = "Stop reading";

// ---------------- The words (pure) ----------------
// "minus 3 degrees", "1 degree", "54 degrees". Null when there is no number.
export function spokenTemp(v) {
  const n = typeof v === "number" ? v : parseFloat(String(v == null ? "" : v).replace(/[−–]/g, "-"));
  if (!isFinite(n)) return null;
  const r = Math.round(n), a = Math.abs(r);   // -0.4 is read as "0 degrees"
  return `${r < 0 ? "minus " : ""}${a} ${a === 1 ? "degree" : "degrees"}`;
}

// Signs a voice may trip over, as words: "61°" is "61 degrees", "-3°" is "minus 3 degrees", "70%" is "70 percent".
export function speakable(text) {
  return String(text == null ? "" : text)
    .replace(/([-−–])?(\d+(?:\.\d+)?)\s?°[FC]?/g, (m, sign, n, at, all) =>
      sign && /\d/.test(all[at - 1] || "") ? ` to ${spokenTemp(n)}` : spokenTemp((sign ? "-" : "") + n))   // "5-7°" is a range, not a minus
    .replace(/(\d)\s?%/g, "$1 percent")
    .replace(/[⚠︎✓]/g, "")
    .replace(/\s+/g, " ").trim();
}

// One part as a sentence: speakable words that end with a full stop.
function sentence(text) {
  const t = speakable(text);
  return !t ? "" : /[.!?…]$/.test(t) ? t : t + ".";
}

// The forecast, one sentence per part, in this order: place, (the hour shown), temperature, the frog's sentence,
// what to wear, the alert sentence. Parts that are missing are left out.
export function spokenForecast({ place, showing, temp, verdict, wearTitle, wear, alert } = {}) {
  const out = [];
  if (place) out.push(sentence(place));
  if (showing) out.push(sentence(showing));
  const t = spokenTemp(temp);
  if (t) out.push(sentence(`It is ${t}`));
  if (verdict) out.push(sentence(verdict));
  const items = (wear || []).map(sentence).filter(Boolean);
  if (items.length) out.push(sentence(wearTitle || "What to wear now"), ...items);
  if (alert) out.push(sentence(alert === true ? KID_ALERT_LINE : alert));
  return out.filter(Boolean);
}

// An animal: its common name, then its home sentence. Never the Latin name.
export function spokenAnimal(common, homeSentence) {
  return [sentence(common), sentence(homeSentence)].filter(Boolean);
}

// ---------------- The voice ----------------
function synth() {
  try {
    if (typeof window === "undefined" || !window.speechSynthesis || typeof window.SpeechSynthesisUtterance === "undefined") return null;
    return window.speechSynthesis;
  } catch (e) { return null; }
}
function voices() { const s = synth(); try { return (s && s.getVoices()) || []; } catch (e) { return []; } }
// A voice that works on the device, in English. Voices that send the words to a server are never used.
function pickVoice() {
  const local = voices().filter((v) => v && v.localService !== false && /^en([-_]|$)/i.test(v.lang || ""));
  const mine = String((typeof navigator !== "undefined" && navigator.language) || "en-US").toLowerCase();
  return local.find((v) => String(v.lang).replace("_", "-").toLowerCase() === mine) || local.find((v) => v.default) || local[0] || null;
}
// True when the device can read aloud by itself. (An empty list means "not loaded yet"; the device's own voice is then used.)
export function canSpeak() {
  if (!synth()) return false;
  const all = voices();
  return !all.length || !!pickVoice();
}

// ---------------- Reading and stopping ----------------
let run = 0;            // goes up with every start and stop, so an old voice's "finished" is ignored
let now = null;         // { which: "forecast" | "learn", btn, parts, placeId, key }
let lastText = "";

function label(btn, speaking) {
  if (!btn) return;
  const t = btn.querySelector(".readlabel");
  if (t) t.textContent = speaking ? STOP_LABEL : READ_LABEL;
  if (speaking) btn.dataset.speaking = "true"; else delete btn.dataset.speaking;
}

export function stopReading() {
  run++;
  const was = now; now = null;
  if (was) label(was.btn, false);
  const s = synth();
  if (was && s) { try { s.cancel(); } catch (e) { /* no voice */ } }
}

// What is on screen: which screen, whether the sheet is open, and what it shows.
function screenKey() {
  const on = [...document.querySelectorAll(".screen")].find((x) => !x.hidden), sh = document.getElementById("sheet"), title = document.getElementById("sheetTitle");
  return `${on ? on.id : ""}|${sh && sh.open ? "open:" + (title ? title.textContent : "") : "closed"}`;
}

function start(which, btn, parts) {
  stopReading();
  const s = synth();
  if (!s || !parts.length || !canSpeak()) return;
  const mine = ++run, voice = pickVoice();
  const place = currentPlace();
  now = { which, btn, parts, placeId: place ? place.id : null, key: screenKey() };
  lastText = parts.join(" ");
  label(btn, true);
  const done = () => { if (mine !== run) return; now = null; run++; label(btn, false); };
  try {
    s.cancel();   // anything another screen was saying
    // One sentence at a time: short pieces keep long readings from being cut off, and give a small pause between them.
    parts.forEach((text, i) => {
      const u = new window.SpeechSynthesisUtterance(text);
      if (voice) { u.voice = voice; u.lang = voice.lang; } else u.lang = "en-US";
      u.rate = 0.9;
      if (i === parts.length - 1) u.onend = done;
      u.onerror = done;
      s.speak(u);
    });
  } catch (e) { done(); }
}

// The forecast's parts, read from the forecast on screen right now (so the voice says what the screen says).
export function forecastParts() {
  const el = (id) => document.getElementById(id), text = (id) => { const x = el(id); return x ? x.textContent.trim() : ""; };
  const place = currentPlace(), wearCard = el("wearCard"), preview = el("preview");
  const wear = wearCard && !wearCard.hidden && getComputedStyle(wearCard).display !== "none"
    ? [...document.querySelectorAll("#wear li")].map((li) => (li.lastChild ? li.lastChild.textContent : "").trim()).filter(Boolean) : [];
  return spokenForecast({
    place: place ? place.name : "",
    showing: preview && !preview.hidden ? text("previewText") : "",
    temp: text("temp"), verdict: text("verdict"),
    wearTitle: text("h-wear"), wear,
    alert: !!document.querySelector("#alerts .alertcard"),
  });
}

function toggle(btn) {
  if (now && now.btn === btn) return stopReading();
  if (btn.dataset.readit === "forecast") start("forecast", btn, forecastParts());
  else start("learn", btn, spokenAnimal(btn.dataset.sayName, btn.dataset.sayHome));
}

// ---------------- The buttons ----------------
const ICON = '<svg class="readicon" viewBox="0 0 24 24" aria-hidden="true"><path class="fill" d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="M15 9.2a4 4 0 0 1 0 5.6M17.6 6.6a7.6 7.6 0 0 1 0 10.8"/></svg>';
const attr = (s) => String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

// The button for an animal's "Learn more" screen ("" where the device cannot read aloud).
export function readAnimalButton(common, homeSentence) {
  if (!canSpeak() || !common) return "";
  return `<p class="readrow"><button type="button" class="readbtn plainread" data-readit="learn" data-say-name="${attr(common)}" data-say-home="${attr(homeSentence)}">` +
    `<span>${ICON}<span class="readlabel">${READ_LABEL}</span></span></button></p>`;
}

// The button by the one-sentence forecast: there when there is a forecast and a voice. Called every time the header is drawn.
export function renderReadIt(w) {
  wire();
  const btn = document.getElementById("readBtn");
  if (!btn) return;
  if (!btn.firstChild) btn.innerHTML = `<span>${ICON}<span class="readlabel">${READ_LABEL}</span></span>`;
  const place = currentPlace();
  if (now && now.which === "forecast" && (!w || !place || place.id !== now.placeId)) stopReading();   // another place: the old words no longer fit
  btn.dataset.ready = String(!!(w && place));
  btn.hidden = !(w && place && canSpeak());
}

let wired = false;
function wire() {
  if (wired || typeof document === "undefined") return;
  wired = true;
  document.addEventListener("click", (e) => {
    const btn = e.target && e.target.closest ? e.target.closest("[data-readit]") : null;
    if (btn) toggle(btn);
  });
  // The tab or the sheet changed: stop. (The screens and the sheet are watched, so every way of changing them counts.)
  const check = () => { if (now && (screenKey() !== now.key || (now.btn && !now.btn.isConnected))) stopReading(); };
  if (typeof MutationObserver !== "undefined") {
    const mo = new MutationObserver(check);
    document.querySelectorAll(".screen").forEach((x) => mo.observe(x, { attributes: true, attributeFilter: ["hidden"] }));
    const sh = document.getElementById("sheet"), body = document.getElementById("sheetBody");
    if (sh) { mo.observe(sh, { attributes: true, attributeFilter: ["open"] }); sh.addEventListener("close", check); }
    if (body) mo.observe(body, { childList: true });
  }
  document.addEventListener("visibilitychange", () => { if (document.hidden) stopReading(); });
  window.addEventListener("pagehide", stopReading);
  // Voices can arrive a moment after the page: show or hide the buttons once they are known.
  const s = synth();
  try {
    if (s && s.addEventListener) s.addEventListener("voiceschanged", () => {
      const ok = canSpeak(), place = currentPlace(), fb = document.getElementById("readBtn");
      if (!ok) stopReading();
      document.querySelectorAll('[data-readit="learn"]').forEach((b) => { b.hidden = !ok; });
      if (fb) fb.hidden = !(ok && place && fb.dataset.ready === "true");
    });
  } catch (e) { /* no voice list */ }
}

// For tests: what is being read right now.
if (typeof window !== "undefined") {
  window.__wfReadIt = () => ({ available: canSpeak(), speaking: !!now, which: now ? now.which : null, text: now ? now.parts.join(" ") : "", parts: now ? now.parts.slice() : [], last: lastText });
}
