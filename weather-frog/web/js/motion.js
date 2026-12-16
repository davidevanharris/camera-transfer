// How the animals move. Each kind has its own manner, each kind of weather changes it, and every
// individual differs a little in timing, size of movement and direction. Small and slow on purpose.
// The numbers match the iPhone app (Core/AnimalMotion.swift). Distances are for a 150px animal.
import { S } from "./state.js";

//        bob  sway breathe drift period hopEvery hopHeight
export const MANNER = {
  "Glass frog": [3.0, 1.02, 0.033, 0.0, 2.8, 4, 9.8],
  "Sloth": [2.0, 3.06, 0.018, 0.9, 7.5, 0, 0.0],
  "Koala": [2.4, 2.38, 0.024, 0.0, 5.2, 0, 0.0],
  "Panda": [2.0, 4.08, 0.027, 1.44, 4.6, 0, 0.0],
  "Capybara": [1.2, 0.68, 0.039, 0.0, 5.6, 0, 0.0],
  "Bat": [6.4, 2.04, 0.015, 4.32, 3.4, 0, 0.0],
  "Snake": [1.6, 3.4, 0.012, 3.6, 4.2, 0, 0.0],
  "Wildcard": [3.6, 1.7, 0.03, 1.08, 3.2, 5, 8.4],
};
const PLAIN = { bob: 1, sway: 1, breathe: 1, drift: 1, period: 1, hop: 1, lean: 0, shiver: 0, gust: 0, crouch: 0 };
export const WEATHER = {
  sunny: { bob: 0.8, sway: 0.9, period: 1.2 },
  clearNight: { bob: 0.5, sway: 0.6, breathe: 1.5, period: 1.6, hop: 0 },
  cloudy: { bob: 0.7, sway: 0.7, period: 1.1, hop: 0.5 },
  foggy: { bob: 0.6, sway: 0.5, drift: 1.6, period: 1.5, hop: 0, lean: 2 },
  rainy: { bob: 1.5, sway: 1.1, period: 0.85, hop: 1.4 },
  stormy: { bob: 0.4, sway: 0.4, breathe: 1.3, period: 0.9, hop: 0, shiver: 0.5, crouch: 0.03 },
  snowy: { bob: 1.2, sway: 1.3, period: 1.0, hop: 0.8 },
  windy: { bob: 0.8, sway: 1.5, drift: 1.4, period: 0.9, hop: 0.4, lean: 3, gust: 0.55 },
  hot: { bob: 0.3, sway: 0.5, breathe: 1.9, period: 1.7, hop: 0 },
  cold: { bob: 0.6, sway: 0.5, breathe: 1.1, period: 1.0, hop: 0.3, shiver: 0.9, crouch: 0.015 },
};

// Three steady numbers per animal (0 up to 1), so every individual differs and always the same way.
export function traits(id) {
  let h = 2166136261;
  for (const ch of String(id)) h = Math.imul(h ^ ch.codePointAt(0), 16777619) >>> 0;
  return [(h & 255) / 256, ((h >>> 8) & 255) / 256, ((h >>> 16) & 255) / 256];
}

// The pose at `time` seconds (the speed setting is already counted in).
export function pose(kind, id, mood, time) {
  const [bob, sway, breathe, drift, per, hopEvery, hopHeight] = MANNER[kind] || MANNER.Wildcard;
  const w = { ...PLAIN, ...(WEATHER[mood] || {}) }, [a, b, c] = traits(id);
  const phase = a * 2 * Math.PI, rate = 0.88 + 0.24 * b, size = 0.88 + 0.24 * c, dir = a < 0.5 ? 1 : -1;
  const period = per * w.period / rate, angle = 2 * Math.PI * time / period + phase;
  let dy = -bob * w.bob * size * (0.5 - 0.5 * Math.cos(angle));
  const rotation = dir * sway * w.sway * size * Math.sin(angle) + w.lean + w.gust * sway * Math.sin(angle * 2.7 + 1);
  const swell = breathe * w.breathe * size * Math.sin(angle + Math.PI / 3);
  const dx = drift * w.drift * size * Math.sin(angle * 0.5 + phase) + w.shiver * Math.sin(2 * Math.PI * time * 7 + phase);
  if (hopEvery > 0 && w.hop > 0) {
    const cycle = (time / (period * hopEvery) + a) % 1;
    if (cycle < 0.12) dy -= hopHeight * w.hop * size * Math.sin(Math.PI * cycle / 0.12);
  }
  return { dx, dy, rotation, scaleX: 1 - swell * 0.5 + w.crouch * 0.5, scaleY: 1 + swell - w.crouch };
}

export const SPEED_MIN = 0.25, SPEED_MAX = 3;
export function speedName(v) {
  if (v < 0.75) return "Very slow";
  if (v < 1.25) return v === 1 ? "Gentle (the usual speed)" : "Slow";
  if (v < 2) return "Moderate";
  if (v < 2.75) return "Lively";
  return "Fast";
}

const stillNow = () => S.calm || (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
let clock = 0, last = 0, lastDraw = 0, running = false;

function frame(now) {
  requestAnimationFrame(frame);
  const dt = Math.min(0.1, (now - last) / 1000); last = now;
  if (now - lastDraw < 30) { clock += dt * S.speed; return; }   // about 30 pictures a second is plenty
  lastDraw = now; clock += dt * S.speed;
  const list = document.querySelectorAll("#animals .critter");
  const still = stillNow() || document.hidden;
  list.forEach((el, i) => {
    const parts = el.querySelectorAll(".sprite, .haze");
    if (still) { parts.forEach((p) => { if (p.style.transform) p.style.transform = ""; }); return; }
    const unit = (parseFloat(el.style.width) || 150) / 150;
    const p = pose(el.dataset.kind, el.dataset.id, el.dataset.wx, clock + i * 0.7);
    const t = `translate(${(p.dx * unit).toFixed(2)}px,${(p.dy * unit).toFixed(2)}px) rotate(${p.rotation.toFixed(2)}deg) scale(${p.scaleX.toFixed(4)},${p.scaleY.toFixed(4)})`;
    parts.forEach((part) => { part.style.transform = t; });
  });
}
export function startMotion() {
  if (running) return;
  running = true; last = performance.now();
  requestAnimationFrame(frame);
}
