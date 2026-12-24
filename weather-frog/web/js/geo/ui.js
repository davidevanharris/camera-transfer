// Geography Animals: small shared pieces for every screen (docs/geography-animals-spec.md 5.2 ui.js).
// h() builds elements the same way as js/langplus/runner.js h(); geo keeps its own copy so it never depends on the
// language section. Pictures are only the app's own animal sprites and landscapes, or an emoji.
import { animalById, landscapeById, spriteStyle, landImage } from "../animals.js";
import { canSpeak, stopReading } from "../read-it-to-me.js";
import { bandText, shows } from "./store.js";

const SVG_NS = "http://www.w3.org/2000/svg";

function fill(el, attrs, children, isSvg) {
  for (const k of Object.keys(attrs || {})) {
    const v = attrs[k];
    if (v == null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else if (k === "class") { if (isSvg) el.setAttribute("class", v); else el.className = v; }
    else if (k === "text") el.textContent = v;
    else if (k === "hidden") el.hidden = !!v;
    else el.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of children.flat(Infinity)) { if (c == null || c === false) continue; el.appendChild(typeof c === "object" ? c : document.createTextNode(String(c))); }
  return el;
}

export function h(tag, attrs, ...children) { return fill(document.createElement(tag), attrs, children, false); }
export function svg(tag, attrs, ...children) { return fill(document.createElementNS(SVG_NS, tag), attrs, children, true); }

// "animal:<id>:<cell 0-9>" | "land:<landscape id>" | "emoji:<one emoji>" -> a picture (aria-hidden). Unknown: empty span.
export function pic(spec, size = 64) {
  const px = Math.max(8, +size || 64);
  const empty = () => h("span", { class: "geo-pic geo-pic-none", "aria-hidden": "true" });
  if (typeof spec !== "string") return empty();
  const [kind, ...rest] = spec.split(":");
  if (kind === "animal") {
    const a = animalById(rest[0]);
    const cell = Math.max(0, Math.min(9, parseInt(rest[1], 10) || 0));
    if (!a) return empty();
    return h("span", { class: "geo-pic geo-sprite", "aria-hidden": "true",
      style: `${spriteStyle(a, cell)};width:${px}px;height:${px}px;background-size:500% 200%` });
  }
  if (kind === "land") {
    const l = landscapeById(rest.join(":"));
    if (!l) return empty();
    return h("img", { class: "geo-pic geo-land", src: landImage(l), alt: "", "aria-hidden": "true", loading: "lazy", decoding: "async",
      style: `width:${Math.round(px * 1.5)}px;height:${px}px` });
  }
  if (kind === "emoji") {
    const e = rest.join(":");
    if (!e) return empty();
    return h("span", { class: "geo-pic geo-emoji", "aria-hidden": "true", style: `font-size:${Math.round(px * 0.7)}px;width:${px}px;height:${px}px` }, e);
  }
  return empty();
}

// The animal's sprite and name. app.js already opens the animal's card for any button with data-learn.
// null when the id is not one of the app's animals.
export function animalButton(animalId) {
  const a = animalById(animalId);
  if (!a) return null;
  return h("button", { type: "button", class: "geo-animal", "data-learn": a.id, "aria-haspopup": "dialog", "aria-label": `${a.common}: open its card` },
    pic(`animal:${a.id}:0`, 56), h("span", { class: "geo-animal-name" }, a.common));
}

// ---------------- Reading aloud (on the device only, in English) ----------------
let reading = null;   // { btn, run }
let runNo = 0;
function synth() { try { return typeof window !== "undefined" && window.speechSynthesis && window.SpeechSynthesisUtterance ? window.speechSynthesis : null; } catch (e) { return null; } }
function voice() {
  const s = synth(); let all = [];
  try { all = (s && s.getVoices()) || []; } catch (e) { all = []; }
  const local = all.filter((v) => v && v.localService !== false && /^en([-_]|$)/i.test(v.lang || ""));
  const mine = String((typeof navigator !== "undefined" && navigator.language) || "en-US").toLowerCase();
  return local.find((v) => String(v.lang).replace("_", "-").toLowerCase() === mine) || local.find((v) => v.default) || local[0] || null;
}
function setLabel(btn, on) {
  if (!btn) return;
  const t = btn.querySelector(".geo-readlabel");
  if (t) t.textContent = on ? "Stop reading" : "Read it to me";
  btn.setAttribute("aria-pressed", String(on));
}
export function stopGeoReading() {
  runNo++;
  const was = reading; reading = null;
  if (was) setLabel(was.btn, false);
  const s = synth();
  if (was && s) { try { s.cancel(); } catch (e) { /* no voice */ } }
}
function speak(btn, text) {
  const s = synth();
  if (!s || !text) return;
  try { stopReading(); } catch (e) { /* the forecast's own reader */ }
  stopGeoReading();
  const mine = ++runNo, v = voice();
  reading = { btn, run: mine };
  setLabel(btn, true);
  const done = () => { if (mine !== runNo) return; reading = null; setLabel(btn, false); };
  try {
    s.cancel();
    const parts = String(text).split(/(?<=[.!?])\s+/).filter(Boolean);
    parts.forEach((p, i) => {
      const u = new window.SpeechSynthesisUtterance(p);
      if (v) { u.voice = v; u.lang = v.lang; } else u.lang = "en-US";
      u.rate = 0.9;
      if (i === parts.length - 1) u.onend = done;
      u.onerror = done;
      s.speak(u);
    });
  } catch (e) { done(); }
}

// A "Read it to me" button for this text; null when the device cannot read aloud by itself.
// text may be a function, read at the moment of the tap.
export function readButton(text) {
  if (!canSpeak() || !text) return null;
  const btn = h("button", { type: "button", class: "geo-read", "aria-pressed": "false" },
    h("span", { class: "geo-readicon", "aria-hidden": "true" }, "🔊"), h("span", { class: "geo-readlabel" }, "Read it to me"));
  btn.addEventListener("click", () => {
    if (reading && reading.btn === btn) { stopGeoReading(); return; }
    speak(btn, typeof text === "function" ? text() : text);
  });
  return btn;
}

// One fact, as the band should see it; null when the band does not show it or it has no words for this band.
// The source stays in data-src (not shown).
export function factCard(ctx, fact) {
  if (!fact || typeof fact !== "object") return null;
  const band = (ctx && ctx.band) || 1;
  if (!(ctx && typeof ctx.shows === "function" ? ctx.shows(fact) : shows(fact, band))) return null;
  const text = ctx && typeof ctx.t === "function" ? ctx.t(fact.text) : bandText(fact.text, band);
  if (!text) return null;
  return h("div", { class: "geo-fact", "data-id": fact.id || null, "data-src": fact.src || null },
    fact.pic ? pic(fact.pic, band <= 1 ? 88 : 56) : null,
    h("div", { class: "geo-fact-body" }, h("p", { class: "geo-fact-text" }, text), band <= 2 ? readButton(text) : null));
}

export function sectionTitle(text, level = 2) {
  const n = Math.max(1, Math.min(6, Math.round(+level) || 2));
  return h("h" + n, { class: "geo-title", tabindex: "-1" }, text);
}

// A row of toggle buttons. items: strings or { id, label }. pressed: an id or a list of ids.
export function chips(items, { pressed, onPick, label } = {}) {
  const on = new Set(Array.isArray(pressed) ? pressed : pressed == null ? [] : [pressed]);
  const row = h("div", { class: "geo-chips", role: "group", "aria-label": label || null });
  for (const it of Array.isArray(items) ? items : []) {
    const id = typeof it === "object" && it ? it.id : it, text = typeof it === "object" && it ? (it.label ?? it.id) : it;
    const b = h("button", { type: "button", class: "geo-chip", "aria-pressed": String(on.has(id)), "data-chip": String(id) }, String(text));
    b.addEventListener("click", () => {
      row.querySelectorAll(".geo-chip").forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
      if (typeof onPick === "function") onPick(id);
    });
    row.appendChild(b);
  }
  return row;
}

// A polite live region inside #geoRoot.
export function announce(text) {
  if (typeof document === "undefined") return;
  let live = document.getElementById("geoLive");
  if (!live) {
    live = h("div", { id: "geoLive", class: "sr", "aria-live": "polite", role: "status" });
    (document.getElementById("geoRoot") || document.body).appendChild(live);
  }
  live.textContent = "";
  setTimeout(() => { live.textContent = String(text || ""); }, 30);
}

// The device asks for less motion, or the app's movement choice is "Still" (app.js puts class "calm" on <html>).
export function reducedMotion() {
  try {
    if (document.documentElement.classList.contains("calm")) return true;
    return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
  } catch (e) { return false; }
}
