// Wind you can see: the Wind tile says what to look for outside (the Beaufort scale, in our own words) and
// which way the wind is blowing, with an arrow. The same words as the iPhone app (Core/WindLook.swift).
// At high speeds the words say only what is seen. They never tell anyone what to do.
import { num, compassWord } from "./util.js";

// The lowest whole speed of Beaufort levels 1 to 11, as the number the tile shows (rounded), in each unit system.
// Level 0 is anything below the first number.
const STARTS = { mph: [1, 4, 8, 13, 19, 25, 32, 39, 47, 55, 64], kmh: [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103] };

// What to look for at each level, 0 (calm) to 11 (the strongest winds).
export const WIND_LOOKS = [
  "Smoke goes straight up and leaves stay still",
  "Smoke drifts sideways and leaves stay still",
  "Leaves rustle and you feel it on your face",
  "Leaves and small twigs keep moving and a light flag flies out",
  "Small branches move and loose paper lifts off the ground",
  "Small trees sway and little waves form on ponds",
  "Big branches move and wires overhead whistle",
  "Whole trees sway back and forth",
  "Twigs snap off trees",
  "Branches break off trees",
  "Some trees are blown over",
  "Many trees are blown over",
];

// The Beaufort level (0 to 11) for a wind speed in the app's units: mph for imperial, km/h for metric.
// It uses the rounded number, so the words always match the number on the tile. Null when there is no speed.
export function windLevel(speed, units) {
  const v = num(speed);
  if (v == null) return null;
  const shown = Math.round(Math.max(0, v)), starts = units === "metric" ? STARTS.kmh : STARTS.mph;
  let level = 0;
  while (level < starts.length && shown >= starts[level]) level++;
  return level;
}

// "Small trees sway and little waves form on ponds" ("" when there is no speed).
export function windLook(speed, units) {
  const level = windLevel(speed, units);
  return level == null ? "" : WIND_LOOKS[level];
}

// An arrow that points the way the wind is going: wind from the west blows toward the east, so it points right.
const ARROWS = { north: "↓", northeast: "↙", east: "←", southeast: "↖", south: "↑", southwest: "↗", west: "→", northwest: "↘" };
export const WIND_ARROWS = Object.values(ARROWS);
export const windArrow = (dir) => ARROWS[compassWord(dir)] || "";

// "→ Blowing from the west" ("" when there is no direction).
export function windFrom(dir) {
  const word = compassWord(dir);
  return word ? `${ARROWS[word]} Blowing from the ${word}` : "";
}

// The whole note under the number on the Wind tile:
// "Leaves rustle and you feel it on your face. → Blowing from the west. Gusts 14 mph."
// Still air (level 0) is not blowing from anywhere, so the direction is left out then.
export function windNote(speed, dir, gusts, units) {
  const level = windLevel(speed, units), parts = [];
  if (level != null) parts.push(WIND_LOOKS[level] + ".");
  const from = level === 0 ? "" : windFrom(dir);
  if (from) parts.push(from + ".");
  if (num(gusts) != null) parts.push(`Gusts ${Math.round(gusts)} ${units === "metric" ? "km/h" : "mph"}.`);
  return parts.join(" ");
}

// The arrow is a picture, not a word: hide it from screen readers, which read the direction word next to it.
export function dressWindTile(root) {
  if (!root) return;
  for (const small of root.querySelectorAll(".tile small")) {
    const text = small.textContent, arrow = WIND_ARROWS.find((a) => text.includes(a + " Blowing from the "));
    if (!arrow) continue;
    const at = text.indexOf(arrow), mark = document.createElement("span");
    mark.className = "windarrow"; mark.setAttribute("aria-hidden", "true"); mark.textContent = arrow;
    small.textContent = "";
    small.append(text.slice(0, at), mark, text.slice(at + arrow.length));
  }
}

// The credit Open-Meteo asks for with its air quality numbers, in the same words everywhere the app lists its data.
export const CAMS_CREDIT = "Air quality: CAMS (Copernicus Atmosphere Monitoring Service).";
