// Forecast screen: verdict-first header, the landscape with the hour's animals, and the detail cards.
import { S, currentPlace } from "./state.js";
import { $, esc, num, deg, fmtHour, fmtTime, fmtDay, fmtDate, localDay, localHour, U, precipText, snowText, compassWord, pressureText, visText, toF } from "./util.js";
import { rosterAt, isFlipped, spriteStyle, MOOD_ORDER } from "./animals.js";
import { condKind, condTitle, condIcon, moodFor, MOOD_COLORS, POSES, upcoming, nowOf, todayIndex, verdict, rainSentence, vsYesterday, aqiCategory, pollenLevel, uvWord, moonPhase, moonName, moonLit, lightTimes, spanText } from "./brain.js";
import { act, allActs, plan, rating, winText, outfit, scores, windows } from "./planner.js";
import { markMet } from "./animalcard.js";
import { CARD_KEYS } from "./state.js";

let mood = "sunny";
let stripHours = [];
let showAllDays = false;
export const still = () => S.calm || (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
function rnd(i, s) { const v = Math.sin(i * 12.9898 + s * 78.233) * 43758.5453; return v - Math.floor(v); }

// ---------------- Sky and ground ----------------
export function renderSky(m) {
  mood = m;
  const c = MOOD_COLORS[m] || MOOD_COLORS.sunny, root = document.documentElement.style;
  ["--sky-top", "--sky-mid", "--horizon", "--g-far", "--g-mid", "--g-near", "--sheet", "--card", "--secondary"].forEach((k, i) => root.setProperty(k, c[i]));
  root.setProperty("--scrim", String(c[9]));
  let o = "";
  if (m === "sunny" || m === "hot") o += '<div class="sun"></div>';
  if (m === "clearNight") {
    for (let i = 0; i < 28; i++) o += `<div class="star" style="left:${rnd(i, 1.7) * 100}%;top:${rnd(i, 9.2) * 60}%;opacity:${0.45 + rnd(i, 3) * 0.55}"></div>`;
    o += '<div class="moon"></div>';
  }
  const cc = { stormy: "#3A3C52", rainy: "#8E9CB0", clearNight: "#565C74" }[m] || "rgba(255,255,255,.92)";
  if (["cloudy", "rainy", "stormy", "snowy", "windy", "cold"].includes(m)) o += `<div class="cloud" style="left:4%;top:22px;width:88px;height:36px;background:${cc}"></div><div class="cloud" style="right:6%;top:40px;width:104px;height:40px;background:${cc};opacity:.9"></div>`;
  if (m === "sunny") o += '<div class="cloud" style="left:6%;top:30px;width:76px;height:28px;background:rgba(255,255,255,.85)"></div>';
  $("skyObjects").innerHTML = o;
  $("hillFar").setAttribute("fill", c[3]); $("hillMid").setAttribute("fill", c[4]); $("hillNear").setAttribute("fill", c[5]);
  const fog = m === "foggy" ? [0.05, 0.2, 0.38].map((t) => `<div class="fog" style="top:${t * 100}%"></div>`).join("") : "";
  document.querySelectorAll("#land > .fog").forEach((e) => e.remove());
  if (fog) $("land").insertAdjacentHTML("afterbegin", fog);
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute("content", c[0]);
}

// Where each animal stands: [x 0-1 across, depth 0 = horizon to 1 = right in front].
const SLOTS = { 2: [[0.30, 1], [0.72, 0.42]], 3: [[0.26, 1], [0.74, 0.62], [0.46, 0.18]], 4: [[0.24, 1], [0.77, 0.70], [0.38, 0.34], [0.70, 0.10]] };
const lerp = (a, b, t) => a + (b - a) * t;

function landSize() {
  const land = $("land"), W = land.clientWidth || 390;
  const scale = Math.max(0.68, Math.min(1.5, W / 430));
  // Keep the verdict and the top of the cards on the first screen of short phones.
  let H = Math.round(Math.min(400 * scale, Math.max(250, window.innerHeight * (window.innerHeight < 700 ? 0.42 : 0.5))));
  // First run and "no place yet": a shorter scene so the welcome and its buttons fit on the first screen.
  if (!S.demo && !currentPlace() && window.innerWidth < 900) H = Math.round(Math.max(220, Math.min(H, window.innerHeight * 0.36)));
  land.style.height = H + "px";
  return { W, H, scale, horizon: H * 0.1 };
}

export function renderAnimals(date, m) {
  const list = rosterAt(date), { W, H, scale, horizon } = landSize(), flip = isFlipped(date);
  const slots = SLOTS[list.length] || SLOTS[2], idx = Math.max(0, MOOD_ORDER.indexOf(m));
  const maskPos = `${(idx % 5) * 25}% ${idx < 5 ? 0 : 100}%`;
  const ground = (d) => horizon + 22 * scale + Math.pow(d, 1.4) * (H - horizon - 22 * scale - 78);
  const items = list.map((s, i) => {
    const [x0, d] = slots[i], x = (flip ? 1 - x0 : x0) * W;
    return { s, x, d, size: lerp(58, 160, Math.pow(d, 1.25)) * scale, base: ground(d), near: d > 0.5 };
  });
  let o = "";
  items.slice().sort((a, b) => a.d - b.d).forEach((it, k) => {
    const { s, x, d, size, base, near } = it, guest = s.kind === "Wildcard";
    const haze = (m === "foggy" ? 0.6 : 0.35) * (1 - d);
    const bob = (2.8 + rnd(k, 4)) * (near ? 1 : 1.2), amp = near ? -2 - rnd(k, 5) * 2 : -1.5;
    o += `<button type="button" class="critter ${near ? "near" : "far"}" data-id="${s.id}" style="left:${(x - size / 2).toFixed(1)}px;top:${(base - size).toFixed(1)}px;width:${size.toFixed(1)}px;--bob:${bob.toFixed(2)}s;--amp:${amp.toFixed(1)}px" aria-haspopup="dialog" aria-label="${esc(s.common)}, ${POSES[m]}${guest ? ", today's guest" : ""}. Show its card">` +
      `<span class="shadow"></span><div class="sprite" style="${spriteStyle(s, m)}"></div>` +
      (haze > 0.02 ? `<div class="haze" style="-webkit-mask-image:url(sprites/${s.id}.webp);mask-image:url(sprites/${s.id}.webp);-webkit-mask-position:${maskPos};mask-position:${maskPos};opacity:${haze.toFixed(2)}"></div>` : "") + "</button>";
  });
  // A bush and a rock fill the empty foreground when only two animals are out.
  if (list.length === 2) {
    const px = (flip ? 0.2 : 0.8) * W, ps = 70 * scale, pb = ground(0.85);
    o += `<svg class="prop" viewBox="0 0 100 60" style="left:${px - ps / 2}px;top:${pb - ps * 0.6}px;width:${ps}px" aria-hidden="true"><ellipse cx="50" cy="57" rx="40" ry="4" fill="rgba(0,0,0,.18)" stroke="none"/><path d="M14 56 Q16 34 34 30 Q42 14 58 22 Q76 18 80 36 Q92 42 88 56Z" fill="${m === "snowy" ? "#E3EBF3" : m === "hot" ? "#8E8A3E" : m === "clearNight" || m === "stormy" ? "#1F4A3A" : "#3F8447"}" stroke="rgba(0,0,0,.18)" stroke-width="2"/><path d="M60 57 Q62 44 74 44 Q86 44 88 57Z" fill="#9aa3a8" stroke="rgba(0,0,0,.2)" stroke-width="2"/></svg>`;
  }
  $("animals").innerHTML = o;
  // Name tags: common name and Latin name on every tag (owner's request).
  $("tags").innerHTML = items.map((it) => {
    const s = it.s, maxW = Math.min(Math.max(it.size + 24, 156), W * 0.46);
    return `<div class="tag ${it.near ? "near" : "far"}" data-card="${s.id}" data-x="${it.x}" data-top="${it.base + 4}" data-head="${it.base - it.size}" style="max-width:${maxW.toFixed(0)}px;left:0;top:${(it.base + 4).toFixed(1)}px"><b>${s.kind === "Wildcard" ? '<span class="gst">★ </span>' : ""}${esc(s.common)}</b><i>${esc(s.latin)}</i></div>`;
  }).join("");
  // Very narrow screens (or 200% zoom on a phone) have no room for tags in the scene: list the animals in the sheet instead.
  const narrow = W < 300;
  $("tags").classList.toggle("off", narrow);
  $("animalList").hidden = !narrow;
  if (narrow) $("animalList").querySelector("ul").innerHTML = list.map((s) => `<li><button type="button" class="alrow" data-card="${s.id}" aria-haspopup="dialog">${s.kind === "Wildcard" ? '<span aria-hidden="true">★ </span>' : ""}${esc(s.common)}${s.kind === "Wildcard" ? '<span class="sr">, today\'s guest</span>' : ""}<i>${esc(s.latin)}</i></button></li>`).join("");
  else fixTags(W);
  const names = list.map((s) => s.common);
  const joined = names.length > 1 ? names.slice(0, -1).join(", ") + " and " + names[names.length - 1] : names[0] || "";
  $("sceneSummary").textContent = `${list.length} animals: ${joined}, ${POSES[m]}.`;
  if (!S.demo) markMet(list.map((s) => s.id));
  return list;
}

// Keep name tags inside the landscape and apart. Nearest animals are placed first; each tag tries, in order:
// under its animal, above its head, then beside it. If nothing fits, it takes the spot with the least overlap.
export function fixTags(W = $("land").clientWidth) {
  const H = $("land").clientHeight, floor = H - (window.innerWidth >= 900 ? 6 : 30), ceil = 2;
  const tags = [...$("tags").querySelectorAll(".tag")].map((t) => ({ t, x: parseFloat(t.dataset.x), top: parseFloat(t.dataset.top), head: parseFloat(t.dataset.head), w: t.offsetWidth, h: t.offsetHeight }));
  tags.sort((a, b) => b.top - a.top);
  const placed = [];
  const clampX = (l, w) => Math.max(6, Math.min(W - 6 - w, l));
  const overlap = (g) => placed.reduce((sum, p) => sum + Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top)), 0);
  for (const g of tags) {
    const size = g.top - 4 - g.head, mid = g.head + size / 2 - g.h / 2;
    const cands = [
      [g.x - g.w / 2, Math.min(g.top, floor - g.h)],
      [g.x - g.w / 2, g.head - g.h - 4],
      [g.x + size / 2 + 4, mid],
      [g.x - size / 2 - 4 - g.w, mid],
      [g.x - g.w / 2, Math.min(g.top, floor - g.h) - g.h - 6],
    ].map(([l, t]) => ({ left: clampX(l, g.w), top: Math.max(ceil, Math.min(floor - g.h, t)) }));
    let best = null, bestScore = Infinity;
    for (const c of cands) {
      const score = overlap({ ...g, ...c });
      if (score < bestScore) { best = c; bestScore = score; }
      if (score === 0) break;
    }
    Object.assign(g, best);
    g.t.style.left = g.left + "px"; g.t.style.top = g.top + "px";
    placed.push(g);
  }
}

// ---------------- Particles: a back layer behind the near animals and a front layer in front of them ----------------
let raf = 0;
function drawLayer(cv, n, alpha, sz, t, m) {
  const r = cv.getBoundingClientRect(), d = window.devicePixelRatio || 1, cx = cv.getContext("2d");
  if (!cx || !r.width) return;
  if (cv.width !== Math.round(r.width * d) || cv.height !== Math.round(r.height * d)) { cv.width = Math.round(r.width * d); cv.height = Math.round(r.height * d); }
  cx.setTransform(d, 0, 0, d, 0, 0); cx.clearRect(0, 0, r.width, r.height);
  const seed = sz < 1 ? 11 : 23;
  for (let i = 0; i < n; i++) {
    const sx = rnd(i, seed), sy = rnd(i, seed + 1), sp = (0.6 + rnd(i, seed + 2) * 0.6) * (sz < 1 ? 0.8 : 1.1);
    let x, y, f;
    if (m === "rainy" || m === "stormy") {
      f = (sy + t * sp * 1.1) % 1; x = sx * (r.width + 40) - f * 30; y = f * (r.height + 30) - 15;
      cx.strokeStyle = `rgba(255,255,255,${alpha})`; cx.lineWidth = 1.4 * sz; cx.beginPath(); cx.moveTo(x, y); cx.lineTo(x - 3 * sz, y + 14 * sz); cx.stroke();
    } else if (m === "snowy") {
      f = (sy + t * sp * 0.12) % 1; x = sx * r.width + Math.sin(t * sp + i) * 10; y = f * (r.height + 20) - 10;
      cx.fillStyle = `rgba(255,255,255,${Math.min(1, alpha + 0.3)})`; cx.beginPath(); cx.arc(x, y, (1.2 + rnd(i, 5) * 2.2) * sz, 0, 6.283); cx.fill();
    } else {
      f = (sx + t * sp * 0.25) % 1; x = f * (r.width + 40) - 20; y = sy * r.height * 0.8 + Math.sin(t * 2 + i) * 12;
      cx.save(); cx.translate(x, y); cx.rotate(t * sp * 2 + i);
      cx.fillStyle = "rgba(204,143,51,.9)"; cx.beginPath(); cx.ellipse(0, 0, 6 * sz, 3 * sz, 0, 0, 6.283); cx.fill(); cx.restore();
    }
  }
}
function drawParticles(msT) {
  raf = 0;
  const m = mood, t = still() ? 0 : msT / 1000;
  const total = m === "rainy" ? 70 : m === "stormy" ? 110 : m === "snowy" ? 80 : m === "windy" ? 14 : 0;
  drawLayer($("pBack"), Math.round(total * 0.6), 0.35, 0.75, t, m);
  drawLayer($("pFront"), Math.round(total * 0.4), 0.6, 1.15, t, m);
  if (total && !still() && S.tab === "forecast" && !document.hidden) raf = requestAnimationFrame(drawParticles);
}
export function startParticles() { if (!raf) raf = requestAnimationFrame(drawParticles); }

// ---------------- The header and scene for "now" or a previewed hour ----------------
export function renderScene(w) {
  const place = currentPlace();
  const name = place ? place.name + (w && w.source === "sample" && !S.demo ? " (sample)" : "") : "Weather Frog";
  $("placeName").textContent = name;
  $("placeBtn").setAttribute("aria-label", place ? `${name}. Show places` : "Show places");
  const n = S.places.length, showNav = !S.demo && n > 1;
  $("prevPlace").hidden = !showNav; $("nextPlace").hidden = !showNav;
  $("dots").innerHTML = showNav ? S.places.map((_, i) => `<i class="${i === S.sel ? "on" : ""}"></i>`).join("") : "";
  const hdr = $("hdr");
  hdr.classList.toggle("skeleton", !w && !!place);
  if (!w) {
    renderSky("sunny");
    renderAnimals(new Date(), "sunny");
    $("temp").innerHTML = "&nbsp;"; $("meta").innerHTML = "&nbsp;";
    // With no place there is nothing to show in these two lines (an empty pill looked like a stray dot).
    $("temp").hidden = !place; $("meta").hidden = !place;
    if (!place) { const sun = $("skyObjects").querySelector(".sun"); if (sun) sun.remove(); } // keeps the sun from sitting behind the text
    $("verdict").textContent = place ? "Loading forecast…" : "See the weather where you are";
    $("hdrSummary").textContent = place ? `${place.name}: loading forecast` : "Weather Frog";
    $("preview").hidden = true; $("alerts").innerHTML = "";
    startParticles();
    return;
  }
  $("temp").hidden = false; $("meta").hidden = false;
  const h = S.preview != null ? stripHours[S.preview] : null;
  const now = nowOf(w), ti = todayIndex(w, now), today = w.daily[ti] || {};
  let m, date;
  if (h) { m = moodFor(h, w.units); date = new Date(h.time); }
  else { m = S.demo ? S.demoMood : moodFor(w.current, w.units); date = new Date((S.demo ? Date.now() : now) + S.demoOffset * 3600e3); }
  renderSky(m);
  renderAnimals(date, m);
  const src = h || w.current, cond = condTitle(src.code, src.isDay), pname = currentPlace().name;
  $("temp").textContent = deg(src.temp);
  $("verdict").textContent = verdict(w, now);
  if (h) {
    const pop = num(h.pop) || 0, when = `${fmtDay(h.time, w.offset, now, true)} ${fmtHour(h.time, w.offset)}`;
    $("meta").textContent = `${cond} · Feels ${deg(h.feels)}${pop >= 10 ? ` · Chance of rain ${pop}%` : ""}`;
    $("previewText").textContent = `Showing ${when}`;
    $("preview").hidden = false;
    $("hdrSummary").textContent = `${pname}, ${when}: ${deg(h.temp).replace("°", " degrees")}, ${cond}.`;
  } else {
    $("meta").textContent = `${cond} · H ${deg(today.hi)} L ${deg(today.lo)} · Feels ${deg(w.current.feels)}`;
    $("preview").hidden = true;
    $("hdrSummary").textContent = `${pname}: ${deg(w.current.temp).replace("°", " degrees")}, ${cond}. High ${deg(today.hi)}, low ${deg(today.lo)}. Feels like ${deg(w.current.feels)}.`;
  }
  renderAlerts(w, now);
  startParticles();
}

function renderAlerts(w, now) {
  const off = w.offset;
  $("alerts").innerHTML = (w.alerts || []).map((a, i) => {
    const day = a.expires ? fmtDay(a.expires, off, now) : "";
    const until = a.expires ? `Until ${day === "Today" ? "" : day + " "}${fmtTime(a.expires, off)}` : "";
    return `<button type="button" class="alertcard" data-alert="${i}"><span aria-hidden="true">⚠︎ </span>${esc(a.event)}<small>${esc([until, a.sender].filter(Boolean).join(" · "))}<span class="sr">. Show the full alert</span></small></button>`;
  }).join("");
}

// ---------------- Sheet ----------------
export function renderBody(w) {
  const now = nowOf(w), off = w.offset;
  const vy = vsYesterday(w, now);
  $("compareLine").hidden = !vy; $("compareLine").textContent = vy || "";
  renderFavs(w, now);
  renderNext2(w);
  applyOrder();
  renderStrip(w, now);
  renderWear(w);
  renderSnow(w, now);
  renderDays(w, now);
  renderUV(w, now);
  renderTiles(w, now);
  const us = w.place.cc === "US" || (w.alerts && w.alerts.length);
  $("credit").innerHTML = w.source === "sample" ? "Sample data, not a real forecast." :
    `Updated ${esc(fmtTime(w.fetchedAt, off))}. Data: <a href="https://open-meteo.com/" target="_blank" rel="noopener">Open-Meteo</a> (CC BY 4.0), <a href="https://www.weather.gov/" target="_blank" rel="noopener">US National Weather Service</a>, <a href="https://www.rainviewer.com/" target="_blank" rel="noopener">RainViewer</a>.${us ? "" : " Official alerts are shown for US locations only."}`;
}

export function renderSkeleton() {
  $("favs").innerHTML = ""; $("snowCard").hidden = true; $("next2Card").hidden = false; $("compareLine").hidden = true;
  $("next2").innerHTML = '<div class="skel" style="height:60px;margin:0"></div>';
  $("strip").innerHTML = '<div class="skel" style="height:150px;margin:0"></div>';
  $("days").innerHTML = '<div class="skel" style="height:300px;margin:0"></div>';
  $("moreDays").hidden = true;
  $("uv").innerHTML = '<div class="skel" style="height:70px;margin:0"></div>';
  $("tiles").innerHTML = ""; $("credit").textContent = "";
}

function renderFavs(w, now) {
  if (!S.favs.length) { $("favs").innerHTML = ""; return; }
  const hours = upcoming(w, 48, now);
  const rows = S.favs.map(act).filter(Boolean).map((a) => {
    const p = plan(a, hours, w.units, w.offset), rt = rating(p.best);
    const sub = p.top ? winText(p.top, w.offset, now) : "No good time in the next 2 days";
    return `<button type="button" class="favrow" data-act="${a[0]}"><span aria-hidden="true" style="font-size:1.375rem">${a[2]}</span><span class="grow">${esc(a[1])}<small>${esc(sub)}</small></span><span class="badge ${rt[1]}"><span class="dots3" aria-hidden="true">${rt[2]}</span>${rt[0]}</span></button>`;
  });
  $("favs").innerHTML = `<section class="card" aria-labelledby="h-favs"><h2 id="h-favs">Your activities</h2>${rows.join("")}</section>`;
}

function renderNext2(w) {
  const pts = w.minutely || [], card = $("next2Card");
  // If the 15-minute feed is missing, say nothing rather than "no rain".
  if (!pts.length) { card.hidden = true; return; }
  card.hidden = false;
  const max = Math.max(0, ...pts.map((p) => num(p.precip) || 0));
  const cold = toF(num(w.current.temp) ?? 50, w.units) <= 36;
  if (max <= 0.0005) { $("next2").innerHTML = `<p>No rain${cold ? " or snow" : ""} expected in the next 2 hours.</p>`; return; }
  const top = Math.max(max, U(w.units).metric ? 2 : 0.08);
  const total = pts.reduce((s, p) => s + (num(p.precip) || 0), 0), heavy = pts.find((p) => (num(p.precip) || 0) === max);
  const label = `Rain in the next 2 hours: ${precipText(total, w.units)} in total, heaviest around ${fmtTime(heavy.time, w.offset)}.`;
  $("next2").innerHTML = `<p>${esc(rainSentence(w) || "")}</p><div class="bars" role="img" aria-label="${esc(label)}">${pts.map((p) => `<span style="height:${Math.max(2, ((num(p.precip) || 0) / top) * 100)}%"></span>`).join("")}</div><div class="axis" aria-hidden="true"><span>Now</span><span>30 min</span><span>1 hr</span><span>1 hr 30</span><span>2 hr</span></div>`;
}

function renderStrip(w, now) {
  stripHours = upcoming(w, 24, now);
  if (S.preview != null && S.preview >= stripHours.length) S.preview = null;
  const n = stripHours.length, cw = 58, H = 92, temps = stripHours.map((h) => num(h.temp)).filter((v) => v != null);
  if (!n || !temps.length) { $("strip").textContent = "The hourly forecast isn't available."; return; }
  const tmin = Math.min(...temps), tmax = Math.max(...temps), span = Math.max(1, tmax - tmin);
  const y = (t) => 8 + (1 - (t - tmin) / span) * 40;
  const pts = stripHours.map((h, i) => (num(h.temp) == null ? null : [i * cw + cw / 2, y(h.temp)]));
  let path = "", started = false;
  for (const p of pts) { if (!p) { started = false; continue; } path += (started ? "L" : "M") + p[0].toFixed(1) + " " + p[1].toFixed(1); started = true; }
  const sel = S.preview != null ? `<rect class="sel" x="${S.preview * cw + 2}" y="0" width="${cw - 4}" height="${H}" rx="8"/>` : "";
  const bars = stripHours.map((h, i) => { const p = num(h.pop) || 0; return `<rect class="pb" x="${i * cw + 14}" y="${H - 4 - (p / 100) * 32}" width="${cw - 28}" height="${(p / 100) * 32}" rx="2"/>`; }).join("");
  const dots = pts.map((p) => (p ? `<circle class="td" cx="${p[0]}" cy="${p[1]}" r="3"/>` : "")).join("");
  const hiI = stripHours.findIndex((h) => h.temp === tmax), loI = stripHours.findIndex((h) => h.temp === tmin);
  const maxPop = Math.max(0, ...stripHours.map((h) => num(h.pop) || 0)), maxPopI = stripHours.findIndex((h) => (num(h.pop) || 0) === maxPop);
  const aria = `Temperature from ${deg(tmin)} around ${fmtHour(stripHours[loI].time, w.offset)} to ${deg(tmax)} around ${fmtHour(stripHours[hiI].time, w.offset)}. ` +
    (maxPop >= 10 ? `Highest chance of rain ${maxPop} percent around ${fmtHour(stripHours[maxPopI].time, w.offset)}.` : "No rain expected.");
  const btns = stripHours.map((h, i) => {
    const label = i === 0 ? "Now" : fmtHour(h.time, w.offset), pop = num(h.pop) || 0;
    const sr = `${i === 0 ? "Now" : fmtDay(h.time, w.offset, now, true) + " " + fmtHour(h.time, w.offset)}. ${condTitle(h.code, h.isDay)}, ${deg(h.temp)}.${pop >= 10 ? ` Chance of rain ${pop} percent.` : ""}`;
    const pressed = S.preview === i || (S.preview == null && i === 0);
    return `<button type="button" class="hour" data-i="${i}" aria-pressed="${pressed}" tabindex="${pressed ? 0 : -1}" aria-label="${esc(sr)}"><span class="lab" aria-hidden="true">${label}</span><span class="ic" aria-hidden="true">${condIcon(h.code, h.isDay)}</span><span class="pop" aria-hidden="true">${pop >= 20 ? pop + "%" : ""}</span><span class="t" aria-hidden="true">${deg(h.temp)}</span></button>`;
  }).join("");
  $("strip").innerHTML = `<div class="strip-inner" style="width:${n * cw}px"><div class="hours" role="group" aria-label="Next 24 hours">${btns}</div>` +
    `<svg class="chart" id="chart" width="${n * cw}" height="${H}" viewBox="0 0 ${n * cw} ${H}" role="img" aria-label="${esc(aria)}">${sel}${bars}<path class="tl" d="${path}"/>${dots}</svg></div>` +
    `<p class="chartlabel">Line: temperature. Bars: chance of rain. Drag across the chart to preview an hour.</p>`;
}
export const stripLength = () => stripHours.length;
export const sceneMood = () => mood;

// ---------------- What to wear for a walk, now or at the previewed hour ----------------
export function renderWear(w) {
  const card = $("wearCard");
  if (!w) { card.hidden = true; return; }
  const now = nowOf(w), prev = S.preview != null ? stripHours[S.preview] : null;
  const h = prev || upcoming(w, 1, now)[0];
  if (!h) { card.hidden = true; return; }
  card.hidden = false;
  const tomorrow = prev && localDay(h.time, w.offset) !== localDay(now, w.offset) ? "tomorrow " : "";
  $("h-wear").textContent = prev ? `What to wear ${tomorrow}at ${fmtHour(h.time, w.offset)}` : "What to wear now";
  $("wear").innerHTML = outfit(act("walk"), h, w.units).map((x) => `<li><span aria-hidden="true">✓</span>${esc(x)}</li>`).join("");
}

// ---------------- Card order (Settings > Forecast order) ----------------
export const CARD_NAMES = { favs: "Your activities", wear: "What to wear", next2: "Next 2 hours", hourly: "Hourly", days: "14 days", details: "Details" };
const CARD_ELS = { favs: ["favs"], wear: ["wearCard"], next2: ["next2Card"], hourly: ["hourlyCard"], days: ["snowCard", "daysCard"], details: ["uvCard", "tiles"] };
export function applyOrder() {
  const body = $("forecastBody"), end = $("credit");
  for (const k of S.order) if (CARD_KEYS.includes(k)) for (const id of CARD_ELS[k]) { const el = $(id); if (el) body.insertBefore(el, end); }
}

function renderSnow(w, now) {
  const ti = todayIndex(w, now), days = w.daily.slice(ti, ti + 3), card = $("snowCard");
  if (!days.some((d) => (num(d.snowSum) || 0) > 0) && condKind(w.current.code) !== "snow") { card.hidden = true; return; }
  card.hidden = false;
  const total = days.reduce((s, d) => s + (num(d.snowSum) || 0), 0);
  const ups = upcoming(w, 72, now), first = ups.find((h) => (num(h.snow) || 0) > 0);
  const nowSnow = condKind(w.current.code) === "snow" || (ups[0] && (num(ups[0].snow) || 0) > 0);
  const lead = nowSnow ? "Snowing now. " : first ? `Snow from about ${fmtDay(first.time, w.offset, now, true).replace(/^T/, "t")} ${fmtHour(first.time, w.offset)}. ` : "";
  $("snow").innerHTML = `<p class="uvtext" style="margin-top:0">${esc(lead)}About ${esc(snowText(total, w.units))} over the next 3 days.</p>` +
    `<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(64px,1fr));gap:8px;margin-top:10px">${days.map((d) => `<div><b style="display:block;font:600 1.25rem/1.2 var(--round)">${esc(snowText(num(d.snowSum) || 0, w.units))}</b><small style="color:var(--secondary)">${esc(fmtDay(d.date + 43200e3, w.offset, now, true))}</small></div>`).join("")}</div>`;
}

// Range bar colours on an absolute scale (°F), so a mild day looks mild whatever the rest of the fortnight does.
const SCALE = [[32, "#7FB8FF"], [50, "#8FD3C8"], [65, "#F2D46B"], [80, "#F7A64A"], [95, "#E8604C"]];
const tempColor = (f) => (SCALE.find((s) => f <= s[0]) || SCALE[SCALE.length - 1])[1];
export function toggleDays() { showAllDays = !showAllDays; }
function renderDays(w, now) {
  const ti = todayIndex(w, now), all = w.daily.slice(ti, ti + 14), days = showAllDays ? all : all.slice(0, 10);
  const los = all.map((d) => num(d.lo)).filter((v) => v != null), his = all.map((d) => num(d.hi)).filter((v) => v != null);
  const mn = Math.min(...los), mx = Math.max(...his), span = Math.max(1, mx - mn);
  $("days").innerHTML = days.map((d, i) => {
    const mid = d.date + 43200e3, name = fmtDay(mid, w.offset, now), pop = num(d.pop) || 0, snow = num(d.snowSum) || 0;
    const extra = snow > 0 ? snowText(snow, w.units) : pop >= 20 ? pop + "%" : "";
    const left = num(d.lo) == null ? 0 : ((d.lo - mn) / span) * 100, right = num(d.hi) == null ? 0 : ((mx - d.hi) / span) * 100;
    const grad = num(d.lo) != null && num(d.hi) != null ? `linear-gradient(90deg,${tempColor(toF(d.lo, w.units))},${tempColor(toF(d.hi, w.units))})` : "rgba(255,255,255,.5)";
    const dot = i === 0 && num(w.current.temp) != null && num(d.lo) != null ? `<i style="left:${Math.max(0, Math.min(100, ((w.current.temp - mn) / span) * 100))}%"></i>` : "";
    const full = name === "Today" ? "Today" : fmtDate(mid, w.offset).split(",")[0];
    const sr = `${full}. ${condTitle(d.code, true)}. High ${deg(d.hi)}, low ${deg(d.lo)}.${pop >= 10 ? ` Chance of rain ${pop} percent.` : ""}${snow > 0 ? ` Snow ${snowText(snow, w.units)}.` : ""} Show hour by hour.`;
    return `<button type="button" class="day" role="listitem" data-day="${ti + i}" aria-label="${esc(sr)}"><span aria-hidden="true">${esc(name)}</span><span class="ic" aria-hidden="true">${condIcon(d.code, true)}${extra ? `<small>${esc(extra)}</small>` : ""}</span><span class="lo" aria-hidden="true">${deg(d.lo)}</span><span class="range" aria-hidden="true"><span style="left:${left}%;right:${right}%;background:${grad}"></span>${dot}</span><span class="hi" aria-hidden="true">${deg(d.hi)}</span></button>`;
  }).join("");
  const more = $("moreDays");
  more.hidden = all.length <= 10;
  more.textContent = showAllDays ? "Show fewer" : `Show ${all.length} days`;
  more.setAttribute("aria-expanded", String(showAllDays));
}

const uvClass = (v) => (v < 3 ? "uv-low" : v < 6 ? "uv-mod" : v < 8 ? "uv-high" : v < 11 ? "uv-vhigh" : "uv-ext");
function uvToday(w, now) {
  const day = localDay(now, w.offset);
  return w.hourly.filter((h) => localDay(h.time, w.offset) === day && num(h.uv) != null).filter((h) => { const hr = localHour(h.time, w.offset); return hr >= 6 && hr <= 20; });
}
function renderUV(w, now) {
  const hs = uvToday(w, now);
  if (!hs.length) { $("uv").textContent = "The UV forecast isn't available."; return; }
  const max = Math.max(...hs.map((h) => h.uv)), top = Math.max(11, max);
  const high = hs.filter((h) => Math.round(h.uv) >= 3);
  const text = high.length ? `UV 3 or more from ${fmtHour(high[0].time, w.offset)} to ${fmtHour(high[high.length - 1].time + 3600e3, w.offset)}. Peak ${Math.round(max)}, ${uvWord(max).toLowerCase()}.` : `UV stays low today. Peak ${Math.round(max)}.`;
  $("uv").innerHTML = `<div class="uvbars" role="img" aria-label="${esc(text)}">${hs.map((h) => `<span class="${uvClass(h.uv)}" style="height:${Math.max(3, (h.uv / top) * 100)}%"></span>`).join("")}</div>` +
    `<div class="axis" aria-hidden="true"><span>${fmtHour(hs[0].time, w.offset)}</span><span>${fmtHour(hs[Math.floor(hs.length / 2)].time, w.offset)}</span><span>${fmtHour(hs[hs.length - 1].time, w.offset)}</span></div><p class="uvtext">${esc(text)}</p>`;
}

function renderTiles(w, now) {
  const u = U(w.units), c = w.current, off = w.offset, ti = todayIndex(w, now), today = w.daily[ti] || {}, tomorrow = w.daily[ti + 1] || {};
  const hourNow = upcoming(w, 1, now)[0] || {};
  const tiles = []; // [title, value, note, valueIsWord]
  const uvNow = num(hourNow.uv);
  let uvNote = num(today.uvMax) != null ? `Peaks at ${Math.round(today.uvMax)} today` : "";
  if (uvNow != null && uvNow >= 6) {
    const lvl = uvNow >= 8 ? 8 : 6, end = uvToday(w, now).filter((h) => h.time >= now - 3600e3 && h.uv < lvl)[0];
    if (end) uvNote = `${uvWord(uvNow)} until ${fmtHour(end.time, off)}`;
  }
  tiles.push(["UV index", uvNow == null ? "–" : String(Math.round(uvNow)), (uvNow != null && uvNow < 6 ? uvWord(uvNow) + ". " : "") + uvNote]);
  const a = w.air;
  if (a && num(a.aqi) != null) tiles.push(["Air quality", `${Math.round(a.aqi)}`, `${aqiCategory(a.aqi)}. US AQI`]);
  else tiles.push(["Air quality", "–", w.errors.air ? "Couldn't load air quality." : "Not available here."]);
  const gust = num(c.gusts) != null ? `Gusts ${Math.round(c.gusts)} ${u.wind}.` : "";
  tiles.push(["Wind", num(c.wind) == null ? "–" : `${Math.round(c.wind)} ${u.wind}`, `${num(c.windDir) != null ? `From the ${compassWord(c.windDir)}. ` : ""}${gust}`]);
  const dewF = num(hourNow.dew) == null ? null : toF(hourNow.dew, w.units);
  tiles.push(["Humidity", num(c.humidity) == null ? "–" : Math.round(c.humidity) + "%", dewF == null ? "" : `Dew point ${deg(hourNow.dew)}, ${dewF >= 65 ? "muggy" : dewF >= 50 ? "comfortable" : "dry"}`]);
  // Sunrise or sunset, whichever is next.
  if (today.sunrise && now < today.sunrise) tiles.push(["Sunrise", fmtTime(today.sunrise, off), today.sunset ? `Sunset ${fmtTime(today.sunset, off)}` : ""]);
  else if (today.sunset && now < today.sunset) {
    const sky = skyAt(w, today.sunset);
    tiles.push(["Sunset", fmtTime(today.sunset, off), [sky ? sky + " at sunset." : "", today.sunrise ? `Sunrise was ${fmtTime(today.sunrise, off)}.` : ""].filter(Boolean).join(" ")]);
  }
  else tiles.push(["Sunrise", tomorrow.sunrise ? fmtTime(tomorrow.sunrise, off) : "–", "Tomorrow"]);
  tiles.push(["Rain today", precipText(today.precipSum, w.units), `Expected today.${num(today.pop) != null ? ` Chance ${Math.round(today.pop)}%.` : ""}`]);
  const visM = num(hourNow.vis);
  tiles.push(["Visibility", visText(visM, w.units), visM == null ? "" : visM >= 10000 ? "Clear" : visM >= 2000 ? "Hazy" : "Fog"]);
  const dayStart = localDay(now, off) * 864e5 - off * 1000, lt = lightTimes(dayStart, w.place.lat, w.place.lon);
  tiles.push(["Golden hour", lt.eveningGolden ? fmtTime(lt.eveningGolden[0], off) : "–", lt.eveningGolden ? `Evening, until ${fmtTime(lt.eveningGolden[1], off)}.${lt.morningGolden ? " Morning " + spanText(lt.morningGolden, off) + "." : ""}` : "No golden hour today."]);
  tiles.push(["Blue hour", lt.eveningBlue ? fmtTime(lt.eveningBlue[0], off) : "–", lt.eveningBlue ? `Evening, until ${fmtTime(lt.eveningBlue[1], off)}.${lt.morningBlue ? " Morning " + spanText(lt.morningBlue, off) + "." : ""}` : "No blue hour today."]);
  const ph = moonPhase(now);
  tiles.push(["Moon", moonName(ph), `${Math.round(moonLit(ph) * 100)}% lit`, true]);
  const sg = stargazing(w, now);
  if (sg) tiles.push(["Stargazing tonight", sg.rating, sg.reason, true]);
  if (a && [a.grass, a.birch, a.ragweed].some((v) => num(v) != null)) {
    const parts = [["Grass", a.grass], ["Birch", a.birch], ["Ragweed", a.ragweed]].filter((p) => num(p[1]) != null);
    const worst = parts.reduce((x, y) => (y[1] > x[1] ? y : x));
    tiles.push(["Pollen", pollenLevel(worst[1]), parts.map((p) => `${p[0]} ${pollenLevel(p[1]).toLowerCase()}`).join(", "), true]);
  } else tiles.push(["Pollen", "–", w.errors.air ? "Couldn't load pollen." : "Pollen forecasts cover Europe only."]);
  tiles.push(["Pressure", pressureText(c.pressure, w.units), ""]);
  $("tiles").innerHTML = tiles.map((t) => `<section class="tile"><h2>${esc(t[0])}</h2><b${t[3] ? ' class="word"' : ""}>${esc(t[1])}</b>${t[2] ? `<small>${esc(t[2])}</small>` : ""}</section>`).join("");
}

// Cloud cover in words for the hour that contains `ms` (null when the feed has no cloud cover).
function skyAt(w, ms) {
  const h = w.hourly.find((x) => x.time <= ms && x.time + 3600e3 > ms);
  const c = h ? num(h.cloud) : null;
  return c == null ? null : c <= 25 ? "Clear" : c <= 70 ? "Some cloud" : "Cloudy";
}

// Stargazing tonight: Good, Fair or Poor from cloud cover in the dark hours (an hour after sunset to 3 AM)
// and how much of the moon is lit. Shown only when the feed has cloud cover for those hours.
export function stargazing(w, now) {
  const off = w.offset, ti = todayIndex(w, now);
  let night = null;
  for (const d of [w.daily[ti - 1], w.daily[ti], w.daily[ti + 1]]) {
    if (!d || !d.sunset) continue;
    const start = d.sunset + 3600e3, end = (localDay(d.sunset, off) + 1) * 864e5 - off * 1000 + 3 * 3600e3;
    if (end > now) { night = [Math.max(start, now - 3600e3), end]; break; }
  }
  if (!night) return null;
  const hs = w.hourly.filter((h) => h.time + 1800e3 > night[0] && h.time < night[1] && num(h.cloud) != null);
  if (hs.length < 2) return null;
  const clear = hs.filter((h) => h.cloud <= 30 && condKind(h.code) !== "storm"), some = hs.filter((h) => h.cloud <= 60);
  const lit = moonLit(moonPhase(night[0] + 3 * 3600e3)), bright = lit >= 0.6;
  const from = clear.length ? fmtHour(clear[0].time, off) : null, allClear = clear.length === hs.length;
  if (clear.length >= 2) {
    if (bright) return { rating: "Fair", reason: `${allClear ? "Clear skies" : "Clear from " + from}, but a bright moon hides faint stars.` };
    return { rating: "Good", reason: `${allClear ? "Clear skies" : "Clear from " + from} and little moonlight.` };
  }
  if (some.length >= 2) return { rating: "Fair", reason: "Some cloud through the night." };
  return { rating: "Poor", reason: "Too cloudy tonight." };
}

// The three activities with the best rated window on one day (only hours still to come, for today).
export function bestForDay(w, hs, now) {
  const ahead = hs.filter((h) => h.time > now - 3600e3);
  if (!ahead.length) return [];
  return allActs().map((a) => {
    const sc = scores(a, ahead, w.units);
    const wn = windows(sc, 65, 1, w.offset)[0] || windows(sc, 45, 1, w.offset)[0];
    return wn ? { a, wn } : null;
  }).filter(Boolean).sort((x, y) => y.wn.s - x.wn.s || x.wn.start - y.wn.start).slice(0, 3);
}

// ---------------- Dialogs ----------------
export function daySheet(w, i) {
  const d = w.daily[i], now = nowOf(w), mid = d.date + 43200e3, day = localDay(mid, w.offset), u = U(w.units);
  const hs = w.hourly.filter((h) => localDay(h.time, w.offset) === day);
  const snowCol = hs.some((h) => (num(h.snow) || 0) > 0);
  const rows = hs.map((h) => `<tr><th scope="row">${esc(fmtHour(h.time, w.offset))}</th><td><span aria-hidden="true">${condIcon(h.code, h.isDay)} </span>${esc(condTitle(h.code, h.isDay))}</td><td>${deg(h.temp)}<br><small>feels ${deg(h.feels)}</small></td><td>${num(h.pop) ?? "–"}%${snowCol ? `<br><small>${esc(snowText(num(h.snow) || 0, w.units))}</small>` : ""}</td><td>${num(h.wind) == null ? "–" : Math.round(h.wind)}<br><small>${u.wind}</small></td></tr>`).join("");
  const title = `${fmtDay(mid, w.offset, now, true)}, ${fmtDate(mid, w.offset).replace(/^\w+, /, "")}`;
  const best = bestForDay(w, hs, now);
  const bestPart = hs.length ? `<h3 id="h-daybest">Best activities</h3>` + (best.length ? `<ul class="daybest" aria-labelledby="h-daybest">${best.map(({ a, wn }) => { const rt = rating(wn.s); return `<li><button type="button" class="dayact" data-plan-act="${esc(a[0])}"><span class="em" aria-hidden="true">${a[2]}</span><span class="grow">${esc(a[1])}<small>${esc(fmtHour(wn.start, w.offset))} to ${esc(fmtHour(wn.end, w.offset))}</small></span><span class="badge ${rt[1]}"><span class="dots3" aria-hidden="true">${rt[2]}</span>${rt[0]}</span><span class="chev" aria-hidden="true">›</span></button></li>`; }).join("")}</ul>` : `<p>No good times for outdoor activities${localDay(now, w.offset) === day ? " for the rest of the day" : " this day"}.</p>`) : "";
  const body = `<p>${esc(condTitle(d.code, true))}. High ${deg(d.hi)}, low ${deg(d.lo)}.${num(d.pop) != null ? ` Chance of rain ${Math.round(d.pop)}%.` : ""}${(num(d.snowSum) || 0) > 0 ? ` About ${esc(snowText(d.snowSum, w.units))} of snow.` : ""}</p>` + bestPart +
    (hs.length ? `<h3 id="h-dayhours">Hour by hour</h3><table class="hrs" aria-labelledby="h-dayhours"><thead><tr><th scope="col">Time</th><th scope="col">Weather</th><th scope="col">Temp</th><th scope="col">${snowCol ? "Rain, snow" : "Rain"}</th><th scope="col">Wind</th></tr></thead><tbody>${rows}</tbody></table>` : "<p>No hourly forecast for this day.</p>");
  return { title, body };
}
export function alertSheet(w, i) {
  const a = w.alerts[i], now = nowOf(w), sender = a.sender || "US National Weather Service";
  return { title: a.event, body: `${a.headline ? `<p><b>${esc(a.headline)}</b></p>` : ""}${a.description ? `<h3>Details</h3><p>${esc(a.description)}</p>` : ""}${a.instruction ? `<h3>What to do (from ${esc(sender)})</h3><p>${esc(a.instruction)}</p>` : ""}<p><small>Issued by ${esc(sender)}.${a.expires ? ` Until ${esc(fmtDay(a.expires, w.offset, now, true))} ${esc(fmtTime(a.expires, w.offset))}.` : ""}</small></p>` };
}
