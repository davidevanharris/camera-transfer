// Look Outside diary: "Look out of the window. What do you see?" Five big picture buttons, one answer a day.
// The answer stays on this device (localStorage "wf-diary") next to what the forecast said at that moment, and the
// last 7 days show in a small strip. When the two differ the card says "Forecasts are careful guesses", never "wrong".
// No typing anywhere. A grown-up can clear the diary in Settings. Same rules and words as the iPhone app
// (Core/LookOutsideDiary.swift, UI/LookOutsideCard.swift).
import { currentWeather } from "./state.js";
import { $, esc, store, num, toMph } from "./util.js";
import { condKind } from "./brain.js";

export const DIARY_KEY = "wf-diary";
export const DIARY_DAYS = 7;
// The five pictures, in the order of the buttons. `word` is how the kind reads inside a sentence.
export const KINDS = [
  { id: "sunny", label: "Sunny", word: "sun", icon: "☀️" },
  { id: "cloudy", label: "Cloudy", word: "clouds", icon: "☁️" },
  { id: "rainy", label: "Rainy", word: "rain", icon: "🌧️" },
  { id: "snowy", label: "Snowy", word: "snow", icon: "❄️" },
  { id: "windy", label: "Windy", word: "wind", icon: "💨" },
];
const kindOf = (id) => KINDS.find((k) => k.id === id) || null;
export const GUESS = "Forecasts are careful guesses.";
// Wind you can see in the trees (a breeze) and wind that is the main thing about the weather, in miles per hour.
export const BREEZY_MPH = 12, WINDY_MPH = 20;

// What the forecast says right now, in the same five pictures: `said` is the main one (null when the five pictures
// cannot show it: a clear, calm night), `ok` is every picture that agrees with it. A partly cloudy sky agrees with
// both "sunny" and "cloudy", and a breeze agrees with "windy".
export function forecastSaid(code, isDay, windMph) {
  const kind = condKind(code), wind = num(windMph) || 0;
  const breezy = wind >= BREEZY_MPH, windy = wind >= WINDY_MPH;
  const wet = kind === "snow" ? "snowy" : (kind === "rain" || kind === "drizzle" || kind === "storm") ? "rainy" : null;
  if (wet) return { said: wet, ok: breezy ? [wet, "windy"] : [wet] };
  const sky = kind === "clear" ? ["sunny"] : kind === "partlyCloudy" ? ["sunny", "cloudy"] : ["cloudy"];
  if (windy) return { said: "windy", ok: ["windy", ...sky] };
  if (isDay === false && (kind === "clear" || kind === "partlyCloudy")) return { said: null, ok: [] };
  return { said: sky[0], ok: breezy ? [...sky, "windy"] : sky };
}
// The forecast for the place on screen, or nothing while there is no forecast yet.
export function saidFor(w) {
  if (!w || !w.current || w.current.code == null) return { said: null, ok: [] };
  const c = w.current;
  return forecastSaid(c.code, c.isDay, num(c.wind) == null ? 0 : toMph(c.wind, w.units));
}
// One diary line: what the child saw, and the forecast's picture next to it. When the forecast agrees, its picture
// is the child's own; when it does not, it is the forecast's main picture; null when there was no forecast to compare.
export function makeEntry(saw, f) {
  if (!kindOf(saw)) return null;
  const said = f && f.said ? (f.ok.includes(saw) ? saw : f.said) : null;
  return { saw, said };
}
export function sentence(e) {
  if (!e || !kindOf(e.saw)) return "";
  const saw = `You saw ${kindOf(e.saw).word}.`;
  if (!kindOf(e.said)) return saw;
  if (e.said === e.saw) return `${saw} The forecast said ${kindOf(e.said).word} too.`;
  return `${saw} The forecast said ${kindOf(e.said).word}. ${GUESS}`;
}

// Days are the device's own calendar days: the window is where the child is. "2026-12-16".
const two = (n) => String(n).padStart(2, "0");
export function dayKey(ms) { const d = new Date(ms); return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`; }
// The last seven days, oldest first, ending today. Noon is used so a clock change never skips or repeats a day.
export function lastDays(ms, n = DIARY_DAYS) {
  const d = new Date(ms); d.setHours(12, 0, 0, 0);
  const out = [];
  for (let i = n - 1; i >= 0; i--) { const x = new Date(d); x.setDate(d.getDate() - i); out.push(x.getTime()); }
  return out;
}
// Only well-formed entries from the last seven days are kept; anything else in storage is dropped.
export function clean(raw, ms) {
  const keep = new Set(lastDays(ms).map(dayKey)), out = {};
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return out;
  for (const k of Object.keys(raw)) {
    const e = raw[k];
    if (keep.has(k) && e && kindOf(e.saw)) out[k] = { saw: e.saw, said: kindOf(e.said) ? e.said : null };
  }
  return out;
}
export const loadDiary = (ms = Date.now()) => clean(store.get(DIARY_KEY, {}), ms);
export function record(saw, w, ms = Date.now()) {
  const e = makeEntry(saw, saidFor(w));
  if (!e) return null;
  const d = loadDiary(ms); d[dayKey(ms)] = e;
  store.set(DIARY_KEY, d);
  return e;
}
export function clearDiary() { store.del(DIARY_KEY); }

// ---------------- The card on Forecast ----------------
const WD = new Intl.DateTimeFormat("en-US", { weekday: "short" }), WDL = new Intl.DateTimeFormat("en-US", { weekday: "long" });
const pic = (id) => (kindOf(id) ? `<span class="dpic" aria-hidden="true">${kindOf(id).icon}</span><span class="sr">${kindOf(id).label}</span>` : `<span aria-hidden="true">–</span><span class="sr">Nothing yet</span>`);
function stripHtml(d, ms) {
  const days = lastDays(ms), today = dayKey(ms);
  const head = days.map((t) => { const k = dayKey(t); return `<th scope="col"${k === today ? ' class="today"' : ""}><span aria-hidden="true">${k === today ? "Today" : esc(WD.format(t))}</span><span class="sr">${k === today ? "Today" : esc(WDL.format(t))}</span></th>`; }).join("");
  const row = (name, key) => `<tr><th scope="row">${name}</th>${days.map((t) => { const e = d[dayKey(t)]; return `<td data-day="${dayKey(t)}" data-kind="${e && e[key] ? e[key] : ""}">${pic(e && e[key])}</td>`; }).join("")}</tr>`;
  return `<table class="diarystrip"><caption>Your last 7 days</caption><thead><tr><td></td>${head}</tr></thead><tbody>${row("You saw", "saw")}${row("Forecast said", "said")}</tbody></table>`;
}
// The diary sits right under "Meet today's animals", wherever Settings > Forecast order puts that card. Other cards
// may sit between the two; only when the diary is somewhere else is it moved.
const CORE = ["favs", "wearCard", "next2Card", "hourlyCard", "snowCard", "daysCard", "uvCard", "tiles", "credit"];
function place() {
  const card = $("diaryCard"), meet = $("meetCard");
  if (!card || !meet || meet.parentElement !== card.parentElement) return;
  for (let el = meet.nextElementSibling; el && !CORE.includes(el.id); el = el.nextElementSibling) if (el === card) return;
  meet.after(card);
}
export function renderDiary(say) {
  const card = $("diaryCard");
  if (!card) return;
  place();
  const now = Date.now(), d = loadDiary(now), today = d[dayKey(now)] || null;
  const box = $("diaryBtns");
  if (!box.children.length) box.innerHTML = KINDS.map((k) => `<button type="button" class="diarybtn" data-saw="${k.id}" aria-pressed="false"><span class="dbig" aria-hidden="true">${k.icon}</span><span>${k.label}</span></button>`).join("");
  box.querySelectorAll("[data-saw]").forEach((b) => b.setAttribute("aria-pressed", String(!!today && today.saw === b.dataset.saw)));
  const text = sentence(today);
  // The words are only announced after a tap; on an ordinary redraw they are put in place quietly.
  if (say || $("diaryMsg").textContent !== text) $("diaryMsg").textContent = text;
  $("diaryMsg").hidden = !text;
  $("diaryStrip").innerHTML = stripHtml(d, now);
  renderDiarySettings();
}

// ---------------- Settings > Look Outside diary ----------------
let asking = false, cleared = false;
export function renderDiarySettings() {
  const box = $("diarySettings");
  if (!box) return;
  const n = Object.keys(loadDiary()).length;
  if (n) cleared = false;
  if (!n) asking = false;
  const note = cleared ? "The diary is empty now." : n ? `The diary has ${n === 1 ? "1 day" : n + " days"} in it.` : "The diary is empty.";
  const html = `<div class="row col"><p class="note" id="diaryNote">${note}</p>` + (asking
    ? `<p class="note" id="diaryAsk">Clear the diary?</p><div class="diaryask"><button type="button" class="btn" id="diaryClearYes">Clear it</button><button type="button" class="btn alt" id="diaryClearNo">Keep it</button></div>`
    : `<button type="button" class="btn" id="diaryClear"${n ? "" : " disabled"}>Clear the diary</button>`) + `</div>`;
  // An ordinary redraw with nothing new leaves the buttons alone, so the keyboard focus is not lost.
  if (box.dataset.html !== html) { box.dataset.html = html; box.innerHTML = html; }
}

export function initDiary() {
  const card = $("diaryCard");
  if (!card) return;
  card.addEventListener("click", (e) => {
    const b = e.target.closest("[data-saw]");
    if (!b) return;
    record(b.dataset.saw, currentWeather());
    renderDiary(true);
  });
  const box = $("diarySettings");
  if (box) box.addEventListener("click", (e) => {
    const id = e.target.closest("button") && e.target.closest("button").id;
    if (id === "diaryClear") { asking = true; renderDiarySettings(); $("diaryClearNo").focus(); }
    else if (id === "diaryClearNo") { asking = false; renderDiarySettings(); $("diaryClear").focus(); }
    else if (id === "diaryClearYes") { clearDiary(); asking = false; cleared = true; renderDiary(); const n = $("diaryNote"); n.tabIndex = -1; n.focus(); }
  });
  // Settings > Forecast order moves the cards without redrawing them: follow "Meet today's animals" then too.
  const body = card.parentElement;
  if (body && window.MutationObserver) new MutationObserver(place).observe(body, { childList: true });
  renderDiary();
}
