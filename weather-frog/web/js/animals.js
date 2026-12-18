// The animals, the landscapes and who appears on each day. The rules match the iPhone app (see SPEC.md "Who appears"):
// one landscape a day for everyone, then 1 to 3 of the animals that really live there.
// All animal words come from js/data/*.js, which tools/build_data.py makes from data/*.json. Nothing is written here.
import { ANIMALS } from "./data/animals.js";
import { LANDSCAPES } from "./data/landscapes.js";

export { ANIMALS, LANDSCAPES };
export const SPECIES = ANIMALS; // older name, still used by screens and tests
export const MOOD_ORDER = ["sunny", "clearNight", "cloudy", "foggy", "rainy", "stormy", "snowy", "windy", "hot", "cold"];

// The order landscapes take turns in: indexes into LANDSCAPES. Same list on the iPhone.
export const PERM = [0, 7, 13, 3, 16, 10, 5, 18, 1, 12, 8, 15, 2, 19, 6, 11, 4, 17, 9, 14];

// mulberry32: a small seeded random number generator (the same one the iPhone app uses).
export function rng(seed) {
  let a = seed >>> 0;
  return function () {
    a = (a + 0x6D2B79F5) >>> 0; let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// Days since 1 January 1970 in the device's local time.
export function dayNumber(d) { return Math.floor((d.getTime() - d.getTimezoneOffset() * 6e4) / 864e5); }
// Tests may pin the day with window.__wfDay (a day number). The app never sets it.
export function todayNumber(d = new Date()) {
  const o = typeof window !== "undefined" ? window.__wfDay : undefined;
  return Number.isInteger(o) ? o : dayNumber(d);
}

export const animalById = (id) => ANIMALS.find((a) => a.id === id) || null;
export const landscapeById = (id) => LANDSCAPES.find((l) => l.id === id) || null;

// The landscape for a day number.
export function landscapeForDay(day) {
  const n = LANDSCAPES.length, i = PERM[((day % PERM.length) + PERM.length) % PERM.length];
  return LANDSCAPES[i % n];
}
// The animals for a day number: 1 to 3 members of that day's landscape, in order, wrapping round.
export function animalsForDay(day) {
  const land = landscapeForDay(day), members = land.animals.map(animalById).filter(Boolean), m = members.length;
  if (!m) return [];
  const count = Math.min(m, 1 + Math.floor(rng(day + 4242)() * 3));
  const start = Math.floor(day / 20) % m;
  const out = [];
  for (let i = 0; i < count; i++) out.push(members[(start + i) % m]);
  return out;
}
export function dayPlan(day) { return { day, landscape: landscapeForDay(day), animals: animalsForDay(day) }; }

// ---------------- Sprite atlas (5 columns x 2 rows) ----------------
// 0 rest · 1 move A · 2 move B · 3 eat · 4 special · 5 asleep · 6 sun hat · 7 leaf umbrella · 8 scarf and bobble hat · 9 nightcap
export const CELL = { rest: 0, moveA: 1, moveB: 2, eat: 3, special: 4, sleep: 5, sunHat: 6, leaf: 7, scarf: 8, nightcap: 9 };
// Which cell an animal rests in for each kind of weather (its small accessory).
export function restCell(mood) {
  if (mood === "sunny" || mood === "hot") return 6;
  if (mood === "rainy" || mood === "stormy") return 7;
  if (mood === "snowy" || mood === "cold") return 8;
  if (mood === "clearNight") return 9;
  return 0; // cloudy, foggy, windy
}
// What the accessory is, for words and for the little shape that drops when an animal starts to move.
export const ACCESSORY = { 6: "hat", 7: "leaf", 8: "scarf", 9: "nightcap" };
export const RESTING_WORDS = { 0: "resting", 6: "resting in a tiny sun hat", 7: "resting under a leaf umbrella", 8: "resting in a small scarf and bobble hat", 9: "resting in a nightcap" };

export const cellPos = (cell) => `${(cell % 5) * 25}% ${cell < 5 ? 0 : 100}%`;
export function spriteStyle(s, cellOrMood) {
  const cell = typeof cellOrMood === "number" ? cellOrMood : restCell(cellOrMood);
  return `background-image:url(sprites/${s.id}.webp);background-position:${cellPos(cell)}`;
}
export const landImage = (land) => `${typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/"}land-${land.id}.webp`;
