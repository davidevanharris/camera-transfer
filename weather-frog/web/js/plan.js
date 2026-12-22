// Plan screen: activities ranked by their best time in the next 2 days, with detail, best day and what to wear.
// Scoring and wording match the iPhone app (Core/ActivityPlanner.swift).
import { S, currentPlace, persist } from "./state.js";
import { $, esc, deg, num, fmtHour, fmtDay, localDay, localHour, midSentence } from "./util.js";
import { upcoming, nowOf, condTitle } from "./brain.js";
import { allActs, act, plan, rating, winText, outfit, bestDay, caveat, dayPart, RAIN_LEVELS, setCustom, isCustom } from "./planner.js";

let openId = null, showAll = false, leaving = null;
const badge = (s) => { const r = rating(s); return `<span class="badge ${r[1]}"><span class="dots3" aria-hidden="true">${r[2]}</span>${r[0]}</span>`; };

export function renderPlan(w) {
  const list = $("planList"), detail = $("planDetail");
  if (!w) {
    list.innerHTML = '<h1 class="title">Plan</h1><h2 class="grouphead">No forecast yet</h2><p class="groupfoot">Best times for each activity appear here when the forecast loads.</p>' + ownSection(S.units);
    detail.hidden = true; list.hidden = false; return;
  }
  if (openId) { renderDetail(w, openId); return; }
  const now = nowOf(w), hours = upcoming(w, 48, now), rows = allActs().map((a) => plan(a, hours, w.units, w.offset));
  const good = rows.filter((r) => r.wn.length).sort((x, y) => y.best - x.best || x.top.start - y.top.start);
  const maybe = rows.filter((r) => !r.wn.length && r.best >= 45).sort((x, y) => y.best - x.best);
  const poor = rows.filter((r) => !r.wn.length && r.best < 45);
  const row = (r) => {
    const fav = S.favs.includes(r.a[0]);
    const lim = r.sc.slice(0, 24).map((x) => x.l).filter(Boolean)[0];
    const sub = r.top ? winText(r.top, w.offset, now) : lim ? `Mostly ${lim.charAt(0).toLowerCase() + lim.slice(1)} today` : "No good time in the next 2 days";
    return `<button type="button" class="actrow" data-act="${r.a[0]}"><span class="em" aria-hidden="true">${r.a[2]}</span><span class="grow">${esc(r.a[1])}${isCustom(r.a[0]) ? '<span class="own">Your own</span>' : ""}${fav ? '<span class="sr">, pinned</span><span aria-hidden="true"> ★</span>' : ""}<small>${esc(sub)}</small></span>${badge(r.best)}<span class="chev" aria-hidden="true">›</span></button>`;
  };
  const place = currentPlace(), shown = showAll ? good : good.slice(0, 8);
  list.innerHTML = '<h1 class="title">Plan</h1>' +
    (good.length ? `<h2 class="grouphead">Good times in ${esc(place ? place.name : "this place")}</h2><div class="group">${shown.map(row).join("")}</div>` +
      (good.length > 8 ? `<button type="button" class="showall" id="showAllActs" aria-expanded="${showAll}">${showAll ? "Show fewer" : `Show all ${good.length}`}</button>` : "") +
      `<p class="groupfoot">Next 2 days, best first.${w.source === "sample" ? " Sample data." : ""}</p>` : "") +
    (maybe.length ? `<h2 class="grouphead">Possible, but not ideal</h2><div class="group">${maybe.map(row).join("")}</div>` : "") +
    (poor.length ? `<h2 class="grouphead">Not the weather for</h2><div class="group">${poor.map(row).join("")}</div>` : "") + ownSection(w.units);
  list.hidden = false; detail.hidden = true;
}

// ---------------- Your own activities ----------------
const fromF = (f, units) => (units === "metric" ? Math.round((f - 32) * 5 / 9) : Math.round(f));
const toFahr = (v, units) => (units === "metric" ? v * 9 / 5 + 32 : v);
export function customSummary(c, units) {
  return `${fromF(c.lo, units)}° to ${fromF(c.hi, units)}°, rain matters ${(RAIN_LEVELS[c.rain] || RAIN_LEVELS.some)[1].toLowerCase()}, ${c.day ? "daylight only" : "day or night"}`;
}
function ownSection(units) {
  const rows = S.custom.map((c) => `<div class="placeitem"><button type="button" class="row" data-openact="${esc(c.id)}"><span class="grow">${esc(c.name)}<small>${esc(customSummary(c, units))}</small></span></button>` +
    `<button type="button" class="iconbtn del" data-delcustom="${esc(c.id)}" aria-label="Delete ${esc(c.name)}">Delete</button></div>`).join("");
  return `<h2 class="grouphead" id="gh-own">Your own activities</h2>` +
    (rows ? `<div class="group list" role="group" aria-labelledby="gh-own">${rows}</div>` : `<p class="groupfoot">Add something you like to do outside, and Weather Frog finds good times for it.</p>`) +
    `<button type="button" class="showall" id="addCustom" aria-haspopup="dialog">Add your own activity</button>`;
}
export function customForm(units) {
  const u = units === "metric" ? "°C" : "°F", lo = units === "metric" ? 10 : 50, hi = units === "metric" ? 24 : 75;
  const radio = (name, v, label, on) => `<label class="opt"><input type="radio" name="${name}" value="${v}" ${on ? "checked" : ""}><span>${label}</span></label>`;
  return `<form id="customForm" class="cform" novalidate>
    <label for="cName">Name</label><input id="cName" name="name" maxlength="40" autocomplete="off" required placeholder="For example, Walk to the park">
    <fieldset><legend>Comfortable temperature (${u})</legend><div class="range2"><label for="cLo">From</label><input id="cLo" name="lo" type="number" inputmode="numeric" step="1" value="${lo}"><label for="cHi">to</label><input id="cHi" name="hi" type="number" inputmode="numeric" step="1" value="${hi}"><span aria-hidden="true">${u}</span></div></fieldset>
    <fieldset><legend>How much does rain matter?</legend><div class="opts">${radio("rain", "little", "A little")}${radio("rain", "some", "Somewhat", true)}${radio("rain", "lot", "A lot")}</div></fieldset>
    <fieldset><legend>Daylight only?</legend><div class="opts">${radio("day", "yes", "Yes", true)}${radio("day", "no", "No")}</div></fieldset>
    <p id="cErr" class="err" role="alert"></p>
    <button type="submit" class="btn">Save activity</button>
  </form>`;
}
// Reads the form. Returns {error} or {item}; temperatures are stored in °F whatever the units.
export function readCustomForm(form, units) {
  const name = form.name.value.trim().replace(/\s+/g, " ");
  const lo = parseFloat(form.lo.value), hi = parseFloat(form.hi.value);
  if (!name) return { error: "Give the activity a name.", field: "cName" };
  if (!isFinite(lo) || !isFinite(hi)) return { error: "Enter both temperatures as numbers.", field: isFinite(lo) ? "cHi" : "cLo" };
  if (lo >= hi) return { error: "The first temperature must be lower than the second.", field: "cHi" };
  const L = toFahr(lo, units), H = toFahr(hi, units);
  if (L < -40 || H > 120) return { error: units === "metric" ? "Use temperatures between -40° and 49°." : "Use temperatures between -40° and 120°.", field: L < -40 ? "cLo" : "cHi" };
  const rain = form.rain.value in RAIN_LEVELS ? form.rain.value : "some";
  return { item: { id: "c" + Date.now().toString(36), name, lo: Math.round(L * 10) / 10, hi: Math.round(H * 10) / 10, rain, day: form.day.value !== "no" } };
}
export function addCustom(item) { S.custom = S.custom.concat(item); setCustom(S.custom); persist(); }
export function deleteCustom(id) {
  S.custom = S.custom.filter((c) => c.id !== id); S.favs = S.favs.filter((x) => x !== id);
  if (openId === id) openId = null;
  setCustom(S.custom); persist();
}

export function openDetail(id) { openId = id; leaving = null; }
export function closeDetail() { openId = null; }
export const detailId = () => openId;
export function toggleShowAll() { showAll = !showAll; }
export function setLeaving(i) { leaving = i; }

function feelsWords(h, w) {
  const pop = num(h.pop) || 0, wind = num(h.wind) || 0, calm = w.units === "metric" ? 16 : 10;
  return `${deg(h.feels ?? h.temp)}, ${pop >= 50 ? "rain likely" : pop >= 20 ? "chance of rain" : "dry"}, ${wind < calm ? "light wind" : "windy"}`;
}

function renderDetail(w, id) {
  const a = act(id);
  if (!a) { openId = null; return renderPlan(w); }
  const now = nowOf(w), hours = upcoming(w, 48, now), r = plan(a, hours, w.units, w.offset);
  const bestI = r.top ? Math.max(0, hours.findIndex((x) => x.time === r.top.start)) : 0;
  const li = leaving != null && hours[leaving] ? leaving : bestI, h = hours[li];
  const bd = bestDay(a, w, now), fav = S.favs.includes(id), cav = caveat(id);
  // Hour chart: day separators at local midnight, a dashed line at "Good".
  const n = r.sc.length;
  const seps = r.sc.map((x, i) => (i > 0 && localHour(x.time, w.offset) === 0 ? `<span class="sep" style="left:calc(16px + (100% - 32px) * ${i / n})"></span>` : "")).join("");
  const bars = r.sc.map((x) => `<span class="${rating(x.s)[1]}" style="height:${Math.max(3, x.s)}%"></span>`).join("");
  const ticks = [0, 12, 24, 36].filter((i) => i < n).map((i) => i === 0 ? "Now" : `${dayPart(r.sc[i].time, w.offset, now)} ${fmtHour(r.sc[i].time, w.offset)}`);
  const best = r.wn.length ? r.wn.map((x) => `<div class="row"><span class="grow">${esc(winText(x, w.offset, now))}</span>${badge(x.s)}</div>`).join("")
    : `<div class="row"><span class="grow" style="color:var(--muted)">No good time in the next 2 days.${r.sc.map((x) => x.l).filter(Boolean)[0] ? ` Main reason: ${esc(r.sc.map((x) => x.l).filter(Boolean)[0].toLowerCase())}.` : ""}</span></div>`;
  const hero = r.top ? `<div class="hero"><p>Best time</p><p class="big">${esc(winText(r.top, w.offset, now))}</p><p>${badge(r.top.s)} <span>${esc(feelsWords(hours[bestI], w))}</span></p></div>`
    : `<div class="hero"><p>Best time</p><p class="big">No good time in the next 2 days</p></div>`;
  const bdText = bd ? `${dayPart(bd.start, w.offset, now)} ${fmtHour(bd.start, w.offset)} to ${fmtHour(bd.end, w.offset)}` : "No good day in the next week.";
  const opts = hours.map((x, i) => `<option value="${i}" ${i === li ? "selected" : ""}>${i === 0 ? "Now" : esc(`${dayPart(x.time, w.offset, now)} ${fmtHour(x.time, w.offset)}`)}</option>`).join("");
  $("planDetail").innerHTML = `<div class="navrow"><button type="button" class="back" id="planBack"><span aria-hidden="true">‹ </span>Plan</button><h1 tabindex="-1" id="planTitle"><span aria-hidden="true">${a[2]} </span>${esc(a[1])}</h1></div>` +
    hero +
    `<button type="button" class="pin" id="pinAct" aria-pressed="${fav}">${fav ? "★ Pinned to Forecast" : "☆ Pin to Forecast"}</button>` +
    `<h2 class="grouphead">Best times</h2><div class="group">${best}</div>` +
    `<h2 class="grouphead">Best day this week</h2><div class="group"><div class="row"><span class="grow">${esc(bdText)}</span>${bd ? badge(bd.s) : ""}</div></div>` +
    `<h2 class="grouphead">Hour by hour</h2><div class="group"><div class="pbars" role="img" aria-label="${esc(a[1])} rating for each of the next ${n} hours. ${esc(r.top ? "Best: " + winText(r.top, w.offset, now) : "No good time")}.">${bars}${seps}<span class="thr" style="bottom:calc(4px + (100% - 16px) * .65)"><b>Good</b></span></div><div class="axis" aria-hidden="true">${ticks.map((t) => `<span>${esc(t)}</span>`).join("")}</div></div>` +
    (h ? `<h2 class="grouphead" id="gh-wear">What to wear and bring</h2><div class="leaving"><label for="leavingAt">Leaving at</label><select id="leavingAt">${opts}</select></div>` +
      `<div class="group" aria-labelledby="gh-wear">${outfit(a, h, w.units).map((x) => `<div class="row"><span style="color:var(--accent)" aria-hidden="true">✓</span><span class="grow">${esc(x)}</span></div>`).join("")}</div>` +
      `<p class="groupfoot">For ${esc(li === 0 ? "now" : `${midSentence(dayPart(h.time, w.offset, now))} at ${fmtHour(h.time, w.offset)}`)}: ${esc(condTitle(h.code, h.isDay).toLowerCase())}, feels like ${deg(h.feels ?? h.temp)}. These are ideas from the forecast. Conditions where you go can differ.</p>` : "") +
    (cav ? `<p class="caveat">${esc(cav)}</p>` : "");
  $("planList").hidden = true; $("planDetail").hidden = false;
}

export function toggleFav(id) {
  S.favs = S.favs.includes(id) ? S.favs.filter((x) => x !== id) : S.favs.concat(id);
  persist();
}
