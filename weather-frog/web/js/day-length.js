// Day length and seasons: "Today has 8 hours 42 minutes of daylight. That is 1 minute more than yesterday.
// The days are getting longer." with a day and night bar and one sentence on why (the Earth is tilted).
// Uses the sunrise and sunset already in the forecast. Same words as the iPhone app (Core/DayLength.swift).
import { $, esc, num, fmtTime } from "./util.js";
import { hasSunTimes, todayIndex, nowOf } from "./brain.js";

// Closer to the equator than this (degrees), the days stay about the same all year.
export const EQUATOR_BAND = 10;
// Only this far from the equator can the sun stay up, or stay down, all day.
export const POLAR_BAND = 60;

const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const minutesOf = (d) => Math.round((d.sunset - d.sunrise) / 60000);

// "8 hours 42 minutes", "1 hour 1 minute", "12 hours", "40 minutes".
export function lengthText(minutes) {
  const m = Math.max(0, Math.round(minutes)), h = Math.floor(m / 60), r = m % 60;
  if (!h) return plural(r, "minute");
  return r ? `${plural(h, "hour")} ${plural(r, "minute")}` : plural(h, "hour");
}

// True when the sun is over the north half of the Earth on that day (late March to late September).
export function sunIsNorth(ms) {
  const d = new Date(ms), n = Math.floor((ms - Date.UTC(d.getUTCFullYear(), 0, 1)) / 864e5) + 1;
  return -Math.cos((2 * Math.PI * (n + 10)) / 365.24) > 0;
}

// The words for the card, or null when there is nothing true to say (no sun times away from the poles).
// today, yesterday, tomorrow: daily rows with sunrise and sunset in milliseconds (yesterday and tomorrow may be missing).
// kind is one of: longer, shorter, same, equator, polarDay, polarNight.
export function dayLengthStory({ today, yesterday, tomorrow, lat }) {
  const la = num(lat);
  if (!today || la == null) return null;
  const half = la >= 0 ? "north" : "south";
  if (!hasSunTimes(today)) {
    if (Math.abs(la) < POLAR_BAND) return null;
    const up = sunIsNorth(num(today.date) ?? 0) === la >= 0;
    return up
      ? { kind: "polarDay", minutes: 1440, diff: null, lines: ["The sun does not set today.", "It stays light all day and all night."],
          why: `Why? The Earth is tilted. Right now the ${half} half leans toward the sun, so the far ${half} stays in sunlight.` }
      : { kind: "polarNight", minutes: 0, diff: null, lines: ["The sun does not rise today.", "It stays dark, like one long night."],
          why: `Why? The Earth is tilted. Right now the ${half} half leans away from the sun, so the far ${half} stays in the dark.` };
  }
  const minutes = minutesOf(today);
  const diff = hasSunTimes(yesterday) ? minutes - minutesOf(yesterday) : null;
  const trend = diff ?? (hasSunTimes(tomorrow) ? minutesOf(tomorrow) - minutes : null);
  const lines = [`Today has ${lengthText(minutes)} of daylight.`];
  if (Math.abs(la) < EQUATOR_BAND) {
    if (diff != null) lines.push("That is about the same as yesterday.");
    lines.push("Near the equator, the days stay about the same all year.");
    return { kind: "equator", minutes, diff, lines, why: "Why? The Earth is tilted, but the middle of the Earth gets nearly the same sunlight all year." };
  }
  if (diff != null) lines.push(diff === 0 ? "That is about the same as yesterday." : `That is ${plural(Math.abs(diff), "minute")} ${diff > 0 ? "more" : "less"} than yesterday.`);
  if (trend == null || trend === 0) {
    if (trend === 0) lines.push("The days are about the same length right now.");
    return { kind: "same", minutes, diff, lines, why: "Why? The Earth is tilted. As it travels around the sun, the days slowly grow and shrink." };
  }
  if (trend > 0) {
    lines.push("The days are getting longer.");
    return { kind: "longer", minutes, diff, lines, why: `Why? The Earth is tilted. Each day, the ${half} half leans a little more toward the sun.` };
  }
  lines.push("The days are getting shorter.");
  return { kind: "shorter", minutes, diff, lines, why: `Why? The Earth is tilted. Each day, the ${half} half leans a little more away from the sun.` };
}

// Where the light part sits on a bar that is one whole day wide, midnight to midnight in the place's own time.
// left and width are shares from 0 to 1.
export function dayBar(today, off, kind) {
  if (kind === "polarDay") return { left: 0, width: 1 };
  if (kind === "polarNight" || !hasSunTimes(today)) return { left: 0, width: 0 };
  const day = 864e5, local = today.sunrise + (off || 0) * 1000;
  const left = (((local % day) + day) % day) / day;
  return { left, width: Math.min((today.sunset - today.sunrise) / day, 1 - left) };
}

// Fills the "Daylight today" card on the Forecast screen, or hides it when there is nothing to say.
export function renderDayLength(w, now = nowOf(w)) {
  const card = $("dayLengthCard"), box = $("dayLength");
  if (!card || !box) return;
  const ti = todayIndex(w, now), today = w.daily[ti];
  const story = dayLengthStory({ today, yesterday: w.daily[ti - 1], tomorrow: w.daily[ti + 1], lat: w.place && w.place.lat });
  card.hidden = !story;
  if (!story) { box.innerHTML = ""; delete card.dataset.kind; return; }
  card.dataset.kind = story.kind;
  const bar = dayBar(today, w.offset, story.kind), sun = hasSunTimes(today);
  const label = story.kind === "polarDay" ? "Light all day." : story.kind === "polarNight" ? "Dark all day."
    : `Light from ${fmtTime(today.sunrise, w.offset)} to ${fmtTime(today.sunset, w.offset)}. Dark the rest of the day.`;
  const pct = (v) => (v * 100).toFixed(2) + "%";
  box.innerHTML = `<p class="daylen">${esc(story.lines.join(" "))}</p>` +
    `<div class="daybar" role="img" aria-label="${esc(label)}"><span style="left:${pct(bar.left)};width:${pct(bar.width)}"></span></div>` +
    (sun ? `<div class="dayends"><span>Sunrise ${esc(fmtTime(today.sunrise, w.offset))}</span><span>Sunset ${esc(fmtTime(today.sunset, w.offset))}</span></div>` : "") +
    `<p class="foot">${esc(story.why)}</p>`;
}
