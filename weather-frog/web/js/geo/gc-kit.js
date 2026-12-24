// Geography Animals, country page kit (W3 only): small helpers shared by country.js, parts/*.js (not map) and
// act/flagpaint.js, compare.js, climategraph.js. Nothing here knows about any one country: every fact comes from
// the data. Nothing here sends anything anywhere.
import { bandText, shows as bandShows } from "./store.js";
import { factCard, reducedMotion as uiReduced, announce as uiAnnounce } from "./ui.js";

const SVGNS = "http://www.w3.org/2000/svg";

// The same manners as ui.js h(): attrs, "on…" listeners, class, text, hidden; children may be nested arrays.
export function el(tag, attrs, ...children) {
  const e = document.createElement(tag);
  setAttrs(e, attrs);
  add(e, children);
  return e;
}
export function svgEl(tag, attrs, ...children) {
  const e = document.createElementNS(SVGNS, tag);
  setAttrs(e, attrs, true);
  add(e, children);
  return e;
}
function setAttrs(e, attrs, isSvg) {
  for (const k of Object.keys(attrs || {})) {
    const v = attrs[k];
    if (v == null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") e.addEventListener(k.slice(2), v);
    else if (k === "class") { if (isSvg) e.setAttribute("class", v); else e.className = v; }
    else if (k === "text") e.textContent = v;
    else if (k === "hidden" && !isSvg) e.hidden = !!v;
    else e.setAttribute(k, v === true ? "" : String(v));
  }
}
function add(e, children) {
  for (const c of children.flat(Infinity)) {
    if (c == null || c === false) continue;
    e.appendChild(typeof c === "object" ? c : document.createTextNode(String(c)));
  }
}

export const isNum = (v) => typeof v === "number" && isFinite(v);
export const list = (v) => (Array.isArray(v) ? v : []);
export const partData = (ctx, id) => (ctx && ctx.country && ctx.country.parts && ctx.country.parts[id]) || null;
export const bandOf = (ctx) => (ctx && isNum(ctx.band) ? Math.min(4, Math.max(1, ctx.band)) : 1);
export const tx = (ctx, text) => (ctx && typeof ctx.t === "function" ? ctx.t(text) : bandText(text, bandOf(ctx))) || "";
export const showsFor = (ctx, item) => !!item && (ctx && typeof ctx.shows === "function" ? ctx.shows(item) : bandShows(item, bandOf(ctx)));
export const imperial = (ctx) => !!ctx && ctx.units === "imperial";

export function isStill(ctx) {
  try {
    if (ctx && typeof ctx.reducedMotion === "function") return !!ctx.reducedMotion();
    if (ctx && typeof ctx.reducedMotion === "boolean") return ctx.reducedMotion;
    return !!uiReduced();
  } catch (e) { return true; }
}
export function say(ctx, text) {
  if (!text) return;
  try { if (ctx && typeof ctx.announce === "function") ctx.announce(text); else uiAnnounce(text); } catch (e) { /* no live region */ }
}

// A list of fact cards for the band (only facts that show). With `words` (parts.land.words), from b3 the
// glossary words inside the cards are dotted and explain themselves on a tap.
export function factsBlock(ctx, facts, { words = null, empty = "" } = {}) {
  const wrap = el("div", { class: "gc-facts" });
  const shown = list(facts).filter((f) => f && f.text && showsFor(ctx, f));
  for (const f of shown) {
    let card = null;
    try { card = factCard(ctx, f); } catch (e) { card = null; }
    if (!card) { const t = tx(ctx, f.text); if (t) card = el("p", { class: "gc-fact", "data-src": f.src || "" }, t); }
    if (card) wrap.appendChild(card);
  }
  if (!shown.length && empty) wrap.appendChild(el("p", { class: "gc-soft" }, empty));
  if (words && bandOf(ctx) >= 3) glossify(ctx, wrap, words);
  return wrap;
}

// Wraps the first use of each glossary word in a dotted button; a tap shows what it means under the card.
export function glossify(ctx, root, words) {
  const ws = list(words).filter((w) => w && w.word && w.means && showsFor(ctx, w));
  if (!ws.length) return;
  const done = new Set();
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => (n.parentElement && n.parentElement.closest("button, .gc-gloss-say") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT),
  });
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  for (const node of nodes) {
    for (const w of ws) {
      if (done.has(w.word)) continue;
      const re = new RegExp(`\\b(${w.word.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")})\\b`, "i");
      const m = re.exec(node.nodeValue);
      if (!m) continue;
      done.add(w.word);
      const after = node.splitText(m.index);
      after.nodeValue = after.nodeValue.slice(m[1].length);
      const card = node.parentElement.closest(".geo-fact, .gc-fact, p, li, div") || root;
      const meaning = el("span", { class: "gc-gloss-say", hidden: true, role: "note", "data-src": w.src || "" }, `${w.word}: ${w.means}`);
      const btn = el("button", { type: "button", class: "gc-gloss", "aria-expanded": "false", title: "What does this word mean?",
        onclick: () => { const open = meaning.hidden; meaning.hidden = !open; btn.setAttribute("aria-expanded", String(open)); if (open) say(ctx, meaning.textContent); } }, m[1]);
      node.parentNode.insertBefore(btn, after);
      card.appendChild(meaning);
      break;
    }
  }
}

// The end of a part. country.js watches `.gc-end` to mark a part explored when it has been scrolled to its end.
export const endMark = () => el("div", { class: "gc-end", "aria-hidden": "true" });
// A part that is stepped through (history) says when the child has reached its last step.
export function ended(ctx, partId) {
  try {
    if (ctx && typeof ctx.reachedEnd === "function") ctx.reachedEnd(partId);
    else if (ctx && typeof ctx.seen === "function") ctx.seen(partId);
  } catch (e) { /* ignore */ }
}

export const soft = (text) => el("p", { class: "gc-soft" }, text);
export const COMING = "More about this is coming.";

// ---------------- Units and words for numbers ----------------
export const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
export const MONTH_LETTERS = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"];

export const toF = (c) => c * 9 / 5 + 32;
export function tempNum(c, ctx) { return imperial(ctx) ? toF(c) : c; }
// "27°" in the child's units; with `both`, the other in brackets: "27° C (81° F)".
export function tempText(c, ctx, both = false) {
  if (!isNum(c)) return "";
  const f = Math.round(toF(c)), m = Math.round(c);
  if (!both) return `${imperial(ctx) ? f : m}°`;
  return imperial(ctx) ? `${f}° F (${m}° C)` : `${m}° C (${f}° F)`;
}
export function tempWords(c, ctx) {
  if (!isNum(c)) return "";
  const v = Math.round(tempNum(c, ctx));
  return `${v} degrees${imperial(ctx) ? " Fahrenheit" : ""}`;
}
const inches = (mm) => Math.round(mm / 25.4 * 10) / 10;
export function rainNum(mm, ctx) { return imperial(ctx) ? inches(mm) : mm; }
export function rainText(mm, ctx, both = false) {
  if (!isNum(mm)) return "";
  const a = `${Math.round(mm)} mm`, b = `${inches(mm)} in`;
  if (!both) return imperial(ctx) ? b : a;
  return imperial(ctx) ? `${b} (${a})` : `${a} (${b})`;
}
export function rainWords(mm, ctx) {
  if (!isNum(mm)) return "";
  if (imperial(ctx)) { const v = inches(mm); return `${v} ${v === 1 ? "inch" : "inches"} of rain`; }
  return `${Math.round(mm)} millimetres of rain`;
}
export const SQMI = 0.386102;
export const fmtInt = (n) => Math.round(n).toLocaleString("en-US");

// A climate table that can be drawn: 12 temperatures and 12 rain amounts, all numbers.
export function monthsOK(m) {
  return !!m && Array.isArray(m.tempC) && Array.isArray(m.rainMm) && m.tempC.length === 12 && m.rainMm.length === 12 &&
    m.tempC.every(isNum) && m.rainMm.every(isNum);
}

// "About 120 years ago", the "long ago" style for b2. Falls back to the data's own `when`.
export function longAgo(step, nowYear = new Date().getFullYear()) {
  const y = step && isNum(step.year) ? step.year : null;
  if (y == null) return (step && step.when) || "";
  const d = nowYear - y;
  if (d < 0) return step.when || "";
  if (d < 15) return "Not long ago";
  if (d < 100) return `About ${Math.round(d / 10) * 10} years ago`;
  if (d < 1000) return `More than ${Math.floor(d / 100) * 100} years ago`;
  return `More than ${(Math.floor(d / 1000) * 1000).toLocaleString("en-US")} years ago`;
}

// The capital as { name, lon, lat }: from stats.capital, else the world entry, else the "capital" place.
export function capitalOf(country, entry) {
  const c = country && country.stats && country.stats.capital;
  if (c && isNum(c.lat) && isNum(c.lon)) return { name: c.name || "", lon: c.lon, lat: c.lat };
  if (entry && isNum(entry.lat) && isNum(entry.lon) && entry.pointIs !== "centre") return { name: entry.capital || "", lon: entry.lon, lat: entry.lat };
  const p = list(country && country.map && country.map.places).find((x) => x && x.kind === "capital" && isNum(x.lat) && isNum(x.lon));
  return p ? { name: p.name || "", lon: p.lon, lat: p.lat } : null;
}
export function entryFor(ctx, a2) {
  const w = ctx && ctx.world;
  if (!w || !a2) return null;
  const A = String(a2).toUpperCase();
  return list(w.countries).find((e) => e && String(e.a2).toUpperCase() === A) || null;
}

// A voice that speaks this language on the device itself (never one that sends words to a server).
export function voiceFor(lang) {
  try {
    if (!window.speechSynthesis || typeof window.SpeechSynthesisUtterance === "undefined") return null;
    const code = String(lang || "").toLowerCase();
    const vs = window.speechSynthesis.getVoices() || [];
    return vs.find((v) => v && v.localService !== false && String(v.lang || "").toLowerCase().replace("_", "-").split("-")[0] === code) || null;
  } catch (e) { return null; }
}
export function speakIn(lang, text) {
  const v = voiceFor(lang);
  if (!v || !text) return false;
  try {
    const s = window.speechSynthesis; s.cancel();
    const u = new window.SpeechSynthesisUtterance(text); u.voice = v; u.lang = v.lang; u.rate = 0.8;
    s.speak(u); return true;
  } catch (e) { return false; }
}
export function languageName(country, code) {
  const l = list(country && country.parts && country.parts.words && country.parts.words.languages).find((x) => x && x.code === code);
  if (l && l.name) return l.name;
  try { return new Intl.DisplayNames(["en"], { type: "language" }).of(code) || ""; } catch (e) { return ""; }
}

// ---------------- The climate picture (used by parts/climate.js and act/climategraph.js) ----------------
// Bars for rain, a line with dots for temperature, both axes labelled (when `numbers`), drawn in code.
// `here` is a temperature in °C to mark as "You, today". Returns { svg, mark(month, cls, on) } (months 1..12).
export function climateSVG(months, ctx, { width = 340, height = 210, numbers = true, interactive = false, onPick = null, here = null, label = "" } = {}) {
  const T = months.tempC, R = months.rainMm;
  const L = numbers ? 40 : 10, Rt = numbers ? 40 : 10, top = 14, bot = 24;
  const W = width - L - Rt, H = height - top - bot, slot = W / 12;
  const rainVals = R.map((v) => rainNum(v, ctx));
  const rainMax = niceUp(Math.max(1, ...rainVals));
  const temps = T.map((v) => tempNum(v, ctx)).concat(isNum(here) ? [tempNum(here, ctx)] : []);
  let tLo = Math.floor(Math.min(...temps) - 3), tHi = Math.ceil(Math.max(...temps) + 3);
  if (tHi - tLo < 10) { const mid = (tHi + tLo) / 2; tLo = Math.floor(mid - 5); tHi = Math.ceil(mid + 5); }
  const yRain = (v) => top + H - (v / rainMax) * H;
  const yTemp = (v) => top + H - ((v - tLo) / (tHi - tLo)) * H;
  const svg = svgEl("svg", { viewBox: `0 0 ${width} ${height}`, class: "gc-climate-svg", role: interactive ? "group" : "img",
    "aria-label": label || "Rain and temperature through the year" });
  svg.appendChild(svgEl("line", { x1: L, y1: top + H, x2: L + W, y2: top + H, class: "gc-axis" }));
  if (numbers) {
    const ru = imperial(ctx) ? "in" : "mm", tu = imperial(ctx) ? "°F" : "°C";
    svg.appendChild(svgEl("line", { x1: L, y1: top, x2: L, y2: top + H, class: "gc-axis" }));
    svg.appendChild(svgEl("line", { x1: L + W, y1: top, x2: L + W, y2: top + H, class: "gc-axis" }));
    for (let i = 0; i <= 2; i++) {
      const rv = rainMax * i / 2, tv = tLo + (tHi - tLo) * i / 2;
      svg.appendChild(svgEl("text", { x: L - 4, y: yRain(rv) + 4, class: "gc-tick gc-tick-rain", "text-anchor": "end" }, String(Math.round(rv * 10) / 10)));
      svg.appendChild(svgEl("text", { x: L + W + 4, y: yTemp(tv) + 4, class: "gc-tick gc-tick-temp", "text-anchor": "start" }, `${Math.round(tv)}°`));
    }
    svg.appendChild(svgEl("text", { x: 2, y: top - 3, class: "gc-unit gc-tick-rain" }, `Rain (${ru})`));
    svg.appendChild(svgEl("text", { x: width - 2, y: top - 3, class: "gc-unit gc-tick-temp", "text-anchor": "end" }, `Temp (${tu})`));
  }
  const groups = [];
  for (let i = 0; i < 12; i++) {
    const x = L + i * slot, bw = slot * 0.62, y = yRain(rainVals[i]);
    const g = svgEl("g", { class: "gc-month", "data-m": i + 1 });
    if (interactive) {
      g.setAttribute("tabindex", "0"); g.setAttribute("role", "button");
      g.setAttribute("aria-label", `${MONTHS[i]}: ${rainWords(R[i], ctx)}, ${tempWords(T[i], ctx)}`);
      const pick = () => onPick && onPick(i + 1);
      g.addEventListener("click", pick);
      g.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); pick(); } });
    }
    g.appendChild(svgEl("rect", { x: x, y: top, width: slot, height: H, class: "gc-month-hit" }));
    g.appendChild(svgEl("rect", { x: x + (slot - bw) / 2, y, width: bw, height: Math.max(0.5, top + H - y), class: "gc-bar", rx: 2 }));
    g.appendChild(svgEl("text", { x: x + slot / 2, y: top + H + 15, class: "gc-mlabel", "text-anchor": "middle" }, MONTH_LETTERS[i]));
    svg.appendChild(g); groups.push(g);
  }
  const pts = T.map((v, i) => `${(L + i * slot + slot / 2).toFixed(1)},${yTemp(tempNum(v, ctx)).toFixed(1)}`);
  svg.appendChild(svgEl("polyline", { points: pts.join(" "), class: "gc-templine" }));
  T.forEach((v, i) => svg.appendChild(svgEl("circle", { cx: L + i * slot + slot / 2, cy: yTemp(tempNum(v, ctx)), r: 3.2, class: "gc-tempdot" })));
  if (isNum(here)) {
    const y = yTemp(tempNum(here, ctx));
    svg.appendChild(svgEl("line", { x1: L, y1: y, x2: L + W, y2: y, class: "gc-here" }));
    svg.appendChild(svgEl("text", { x: L + 4, y: y - 4, class: "gc-here-label" }, `You, today: ${tempText(here, ctx)}`));
  }
  return {
    svg,
    mark(m, cls, on = true) { const g = groups[m - 1]; if (g) g.classList.toggle(cls, on); },
    clear(cls) { groups.forEach((g) => g.classList.remove(cls)); },
  };
}
function niceUp(v) {
  const p = Math.pow(10, Math.floor(Math.log10(v))), n = v / p;
  const s = n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10;
  return s * p;
}

// The 12 months as big buttons (a graph is never the only way to reach a month).
export function monthButtons(ctx, months, onPick) {
  const row = el("div", { class: "gc-monthbtns", role: "group", "aria-label": "Months" });
  const btns = MONTHS.map((name, i) => el("button", { type: "button", class: "gc-monthbtn", "data-m": i + 1,
    "aria-label": `${name}: ${rainWords(months.rainMm[i], ctx)}, ${tempWords(months.tempC[i], ctx)}`, onclick: () => onPick(i + 1) }, name.slice(0, 3)));
  btns.forEach((b) => row.appendChild(b));
  return { row, mark(m, cls, on = true) { const b = btns[m - 1]; if (b) b.classList.toggle(cls, on); }, clear(cls) { btns.forEach((b) => b.classList.remove(cls)); } };
}

// Local date "2026-12-24".
export function today(d = new Date()) {
  const p = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}
export function dayWords(day) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(day || ""));
  if (!m) return "";
  return `${+m[3]} ${MONTHS[+m[2] - 1]} ${m[1]}`;
}
