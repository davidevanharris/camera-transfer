// Tap-a-word glossary: weather words with a dotted underline. A tap opens the sheet with a two-sentence meaning in
// our own words, and today's number as the example.
// The same words and the same rules as the iPhone app (Core/Glossary.swift): change both together.
// A word is a real button (so it works with a keyboard and a screen reader), never a link, and it never leaves the app.
import { esc, num, deg, pressureText } from "./util.js";
import { nowOf, upcoming, todayIndex } from "./brain.js";
import { ANIMALS } from "./animals.js";

// id: [the word, sentence one, sentence two]
export const GLOSSARY = {
  humidity: ["Humidity", "Humidity is how much water is hiding in the air.", "When the number is high, the air can feel damp and sticky."],
  dew: ["Dew point", "The dew point is how cool the air has to get before the water in it turns into tiny drops.", "Those drops can become dew on the grass, or fog."],
  uv: ["UV index", "The UV index tells you how strong the sunshine is.", "A bigger number means stronger sun."],
  air: ["Air quality", "Air quality tells you how clean the air is.", "A smaller number means cleaner air."],
  pressure: ["Pressure", "Pressure is how hard the air above us presses down.", "When the number falls, clouds and rain often come along."],
  radar: ["Radar", "Radar is a tool that looks for rain and snow in the sky.", "It shows them as colored shapes on a map."],
  forecast: ["Forecast", "A forecast is a careful guess about the weather that is coming.", "People make it by measuring the air and using big computers."],
  endangered: ["Endangered", "Endangered means very few of that kind of animal are left in the wild.", "Many people are working to help them."],
  weather: ["Weather", "Weather is what the sky and the air are doing right now.", "It can change from hour to hour."],
  climate: ["Climate", "Climate is the kind of weather a place usually has over many years.", "One day is weather, and many years together are climate."],
};
export const GLOSSARY_IDS = Object.keys(GLOSSARY);
// The tile titles that are glossary words, and the four words on the "Weather words" tile.
export const TILE_TERMS = { "UV index": "uv", "Air quality": "air", "Humidity": "humidity", "Pressure": "pressure" };
export const WORDS_TILE = ["weather", "climate", "forecast", "radar"];
export const WORDS_TITLE = "Weather words";
export const WORDS_HINT = "Tap a word to see what it means.";
export const EXAMPLE_LABEL = "For example:";

// How many animals in the app are Endangered or Critically Endangered.
export const endangeredCount = (animals = ANIMALS) => animals.filter((a) => a && (a.status === "EN" || a.status === "CR")).length;

// Today's numbers, read from the forecast on screen. Anything the feed does not have is null.
export function glossFacts(w, now) {
  const out = { humidity: null, dew: null, uv: null, aqi: null, pressure: null, pop: null, hi: null, lo: null, temp: null, endangered: endangeredCount() };
  if (!w || !w.current) return out;
  if (now == null) now = nowOf(w);
  const c = w.current, hour = upcoming(w, 1, now)[0] || {}, today = (w.daily || [])[todayIndex(w, now)] || {};
  out.humidity = num(c.humidity); out.dew = num(hour.dew); out.uv = num(hour.uv);
  out.aqi = w.air ? num(w.air.aqi) : null;
  out.pressure = num(c.pressure) == null ? null : pressureText(c.pressure, w.units);
  out.pop = num(today.pop); out.hi = num(today.hi); out.lo = num(today.lo); out.temp = num(c.temp);
  return out;
}

// One sentence with today's number for a word, or null when the number is not there (then the sheet has no example).
export function glossExample(id, f) {
  f = f || {};
  const n = (v) => (num(v) == null ? null : Math.round(v));
  switch (id) {
    case "humidity": return n(f.humidity) == null ? null : `Today the humidity is ${n(f.humidity)}%.`;
    case "dew": return n(f.dew) == null ? null : `Today the dew point is ${deg(f.dew)}.`;
    case "uv": return n(f.uv) == null ? null : `Right now the UV index is ${n(f.uv)}.`;
    case "air": return n(f.aqi) == null ? null : `Today the air quality number is ${n(f.aqi)}.`;
    case "pressure": return f.pressure ? `Right now the pressure is ${f.pressure}.` : null;
    case "radar": return n(f.pop) == null ? null : `Today the chance of rain is ${n(f.pop)}%.`;
    case "forecast": return n(f.hi) == null || n(f.lo) == null ? null : `Today's forecast: a high of ${deg(f.hi)} and a low of ${deg(f.lo)}.`;
    case "weather": return n(f.temp) == null ? null : `Right now it is ${deg(f.temp)} outside.`;
    case "climate": return n(f.hi) == null ? null : `Today's high of ${deg(f.hi)} is weather. Many years of days like today make the climate.`;
    case "endangered": {
      const k = n(f.endangered);
      return !k || k < 1 ? null : k === 1 ? "1 of the animals in this app is endangered." : `${k} of the animals in this app are endangered.`;
    }
    default: return null;
  }
}

// { id, title, meaning: [two sentences], example } for a word, or null for a word the glossary does not have.
export function glossEntry(id, facts) {
  const g = GLOSSARY[id];
  return g ? { id, title: g[0], meaning: [g[1], g[2]], example: glossExample(id, facts) } : null;
}

const entryHTML = (e) => `<p class="glossmean">${esc(e.meaning.join(" "))}</p>` +
  (e.example ? `<p class="glossex"><b>${esc(EXAMPLE_LABEL)} </b>${esc(e.example)}</p>` : "");

// What the sheet shows for a word: { title, body } for the app's openSheet().
export function glossSheet(id, w, now) {
  const e = glossEntry(id, glossFacts(w, now));
  return e ? { title: e.title, body: `<div class="glossbody" data-gloss-sheet="${esc(e.id)}">${entryHTML(e)}</div>` } : null;
}

// ---------------- Markup for a word ----------------
// The word as a button with a dotted underline. `label` is the text as it is written on the screen.
export function glossWord(label, id) {
  if (!GLOSSARY[id]) return esc(label);
  return `<button type="button" class="gloss" data-gloss="${esc(id)}" aria-haspopup="dialog">${esc(label)}</button>`;
}
// A tile title: a glossary button when the title is one of the words, plain text otherwise.
export const glossTitle = (title) => (TILE_TERMS[title] ? glossWord(title, TILE_TERMS[title]) : esc(title));
// A sentence with one phrase in it turned into a glossary button (the first time the phrase appears).
export function glossIn(text, phrase, id) {
  const s = String(text ?? ""), at = s.indexOf(phrase);
  return at < 0 ? esc(s) : esc(s.slice(0, at)) + glossWord(phrase, id) + esc(s.slice(at + phrase.length));
}
// The "Weather words" tile at the end of the detail tiles.
export function wordsTile() {
  return `<section class="tile glosswords" aria-labelledby="h-glosswords"><h2 id="h-glosswords">${esc(WORDS_TITLE)}</h2>` +
    `<ul class="glosslist">${WORDS_TILE.map((id) => `<li>${glossWord(GLOSSARY[id][0], id)}</li>`).join("")}</ul><small>${esc(WORDS_HINT)}</small></section>`;
}

// ---------------- Taps ----------------
// Called from the app's one click handler with the button that was tapped. Returns true when it was a glossary word.
// On a card or tile the word opens the sheet. Inside the sheet (an animal's page) the meaning opens just under the
// word instead, so the page being read stays where it is.
export function glossClick(t, { openSheet, weather }) {
  const id = t && t.dataset && t.dataset.gloss;
  if (!id || !GLOSSARY[id]) return false;
  const w = typeof weather === "function" ? weather() : weather;
  const dialog = t.closest("dialog");
  if (dialog) {
    const next = (t.closest("p") || t.closest(".status") || t).nextElementSibling;
    if (next && next.classList.contains("glossnote") && next.dataset.glossNote === id) { next.remove(); t.setAttribute("aria-expanded", "false"); return true; }
    const e = glossEntry(id, glossFacts(w)), note = document.createElement("div");
    note.className = "glossnote"; note.dataset.glossNote = id; note.setAttribute("role", "note");
    note.innerHTML = `<p class="glossmean"><b>${esc(e.title)}. </b>${esc(e.meaning.join(" "))}</p>` + (e.example ? `<p class="glossex"><b>${esc(EXAMPLE_LABEL)} </b>${esc(e.example)}</p>` : "");
    (t.closest("p") || t.closest(".status") || t).insertAdjacentElement("afterend", note);
    t.removeAttribute("aria-haspopup"); t.setAttribute("aria-expanded", "true");
    return true;
  }
  const sheet = glossSheet(id, w);
  if (!sheet) return false;
  // Focus goes back to the word that was tapped (or, if the screen was drawn again, to the same word).
  for (const el of document.querySelectorAll("[data-gloss-last]")) el.removeAttribute("data-gloss-last");
  t.setAttribute("data-gloss-last", "");
  openSheet(sheet, ["[data-gloss-last]", `[data-gloss="${id}"]`]);
  return true;
}
