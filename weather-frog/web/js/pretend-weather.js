// Pretend Weather: a child picks sun, rain, snow, wind or a storm, by day or by night, and the picture plays along.
// Only the picture changes (its sky, its weather, and what the animals wear and do). The temperature, the words under
// it and every card keep showing the real forecast. Nothing is saved: closing or reopening the app, leaving the
// Forecast screen, changing place, or one tap on "Back to real weather" brings the real weather back.
//   forecast.js asks pretendOver(mood, lit) what the picture should show, each time it draws the scene.
//   app.js calls initPretend(redraw) once at the start.
//   Tests read window.__wfPretend(): null, or { kind, night, mood }.
import { S, currentPlace } from "./state.js";
import { $ } from "./util.js";

// [kind, name on the button, picture, the scene's mood for it]
export const PRETEND_KINDS = [
  ["sun", "Sun", "☀️", "sunny"],
  ["rain", "Rain", "🌧️", "rainy"],
  ["snow", "Snow", "🌨️", "snowy"],
  ["wind", "Wind", "💨", "windy"],
  ["storm", "Storm", "⛈️", "stormy"],
];
export const PRETEND_HELP = "Pick some pretend weather for the picture. The real forecast stays the same.";
export const PRETEND_BACK = "Back to real weather";

// The scene's mood for a pretend choice. Pretend sun at night is a clear night, with the moon and stars.
export function pretendMood(kind, night) {
  const k = PRETEND_KINDS.find((x) => x[0] === kind) || PRETEND_KINDS[0];
  return k[0] === "sun" && night ? "clearNight" : k[3];
}
// The words on the banner: "Pretend rain at night. The numbers still show the real weather."
export function pretendWords(kind, night) {
  const k = PRETEND_KINDS.find((x) => x[0] === kind) || PRETEND_KINDS[0];
  return `Pretend ${k[0]}${night ? " at night" : ""}. The numbers still show the real weather.`;
}

let on = null;      // { kind, night } while pretending, else null
let open = false;   // the picture buttons are showing
let night = false;  // where the day/night switch stands
let placeId = null; // the place the pretending started in
let redraw = () => {};
let built = false;

export const pretendNow = () => (on ? { kind: on.kind, night: on.night, mood: pretendMood(on.kind, on.night) } : null);

// What the picture should show. `mood` and `lit` are the real ones; mood is null when no forecast is on screen.
export function pretendOver(mood, lit) {
  const place = currentPlace(), here = place ? place.id : null;
  if (mood == null || here !== placeId) { on = null; if (mood == null) open = false; }
  placeId = here;
  sync(mood != null);
  return on ? { mood: pretendMood(on.kind, on.night), lit: !on.night } : { mood, lit };
}

function say(text) {
  const a = $("announce");
  if (a) { a.textContent = ""; setTimeout(() => { a.textContent = text; }, 30); }
}

function sync(hasForecast) {
  if (!built) return;
  // The button keeps its place while a forecast loads (so nothing jumps when it arrives) and waits until there is
  // a picture with weather to pretend over. With no place at all it is not shown.
  if (hasForecast !== undefined) { $("pretend").hidden = !currentPlace(); $("pretendOpen").disabled = !hasForecast; }
  const words = on ? pretendWords(on.kind, on.night) : "";
  if ($("pretendText").textContent !== words) $("pretendText").textContent = words;
  $("pretendBar").hidden = !on;
  $("pretendOpen").setAttribute("aria-expanded", String(open));
  $("pretendPanel").hidden = !open;
  document.querySelectorAll("#pretendPanel [data-pretend]").forEach((b) => b.setAttribute("aria-pressed", String(!!on && on.kind === b.dataset.pretend)));
  document.querySelectorAll("#pretendPanel [data-pretend-night]").forEach((b) => b.setAttribute("aria-pressed", String((b.dataset.pretendNight === "1") === night)));
  // A pretend night dims the sky behind rain, snow, wind or a storm (a clear night has its own dark sky).
  $("scene").classList.toggle("pretendnight", !!on && on.night && on.kind !== "sun");
}

function choose(kind, isNight) {
  night = !!isNight;
  on = { kind, night };
  const place = currentPlace();
  placeId = place ? place.id : null;
  redraw();
  sync();
  say(pretendWords(kind, night));
}

// Back to the real weather. `draw` is false when the Forecast screen is not showing (it draws itself on the way back).
function stop(draw, tell) {
  if (!on && !open) return;
  const was = !!on;
  on = null; open = false; night = false;
  if (draw && was) redraw();
  sync();
  if (tell && was) say("Back to the real weather.");
}

export function initPretend(draw) {
  redraw = typeof draw === "function" ? draw : redraw;
  if (built || !$("preview") || !$("spotsLine")) return;
  $("preview").insertAdjacentHTML("afterend",
    `<div class="pretendbar" id="pretendBar" hidden><span id="pretendText"></span> <button type="button" class="chip-dark" id="pretendBack">${PRETEND_BACK}</button></div>`);
  $("spotsLine").insertAdjacentHTML("beforebegin",
    `<div class="pretend" id="pretend"${currentPlace() ? "" : " hidden"}>` +
    `<button type="button" class="pretendbtn" id="pretendOpen" aria-expanded="false" aria-controls="pretendPanel"><span aria-hidden="true">🎭 </span>Pretend</button>` +
    `<div class="pretendpanel" id="pretendPanel" role="group" aria-labelledby="pretendHelp" hidden>` +
    `<p class="pretendhelp" id="pretendHelp">${PRETEND_HELP}</p>` +
    `<div class="pretendpics">${PRETEND_KINDS.map((k) => `<button type="button" class="pretendpic" data-pretend="${k[0]}" aria-pressed="false"><span class="pic" aria-hidden="true">${k[2]}</span>${k[1]}</button>`).join("")}</div>` +
    `<div class="pretendtime" role="group" aria-label="Day or night"><button type="button" data-pretend-night="0" aria-pressed="true"><span aria-hidden="true">☀️ </span>Day</button><button type="button" data-pretend-night="1" aria-pressed="false"><span aria-hidden="true">🌙 </span>Night</button></div>` +
    `</div></div>`);
  built = true;
  $("pretendOpen").addEventListener("click", () => { open = !open; sync(); });
  $("pretendBack").addEventListener("click", () => { stop(true, true); $("pretendOpen").focus(); });
  $("pretendPanel").addEventListener("click", (e) => {
    const pic = e.target.closest("[data-pretend]"), time = e.target.closest("[data-pretend-night]");
    if (pic) choose(pic.dataset.pretend, night);
    // The day/night switch on its own starts with pretend sun, so every tap shows something in the picture.
    else if (time) choose(on ? on.kind : "sun", time.dataset.pretendNight === "1");
  });
  // Leaving the Forecast screen, or putting the app away, ends the pretending.
  const screen = $("tab-forecast");
  if (screen && window.MutationObserver) new MutationObserver(() => { if (screen.hidden) stop(false, false); }).observe(screen, { attributes: true, attributeFilter: ["hidden"] });
  document.addEventListener("visibilitychange", () => { if (document.hidden) stop(S.tab === "forecast", false); });
  window.addEventListener("pagehide", () => stop(false, false));
  sync();
}

window.__wfPretend = pretendNow;
