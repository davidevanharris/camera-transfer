// The landscape scene: the day's picture, its animals and their natural behaviour loop, and the four hidden spots.
// Rules follow SPEC.md ("How they look", "What they do", "Four hidden spots") as refined with the iPhone app
// (WeatherFrog/Core/AnimalChoreography.swift): the behaviour loop is a pure function of scene time, no timers.
// Every time here is in scene seconds: the scene clock runs at the "Animal movement speed" setting, so all times are
// multiplied by 1/speed. "Keep the scene still" and Reduce Motion freeze everything on the resting drawing.
// Tests drive time with window.__wfClock: set __wfClock.auto = false (or start with window.__wfManualClock), then step(seconds).
import { S } from "./state.js";
import { pose } from "./motion.js";
import { restCell, cellPos, ACCESSORY, RESTING_WORDS, landImage, todayNumber } from "./animals.js";
import { esc, store } from "./util.js";

export const TIMES = { episode: 18, restMin: 3, restMax: 8, eat: 4, special: 4, sleep: 10, hop: 0.6, followDelay: 0.5, dropFade: 1, frameRate: 3 };
// Seconds a natural move takes, by travel style (runners quickest, climbers slowest).
export const MOVE_TIME = { hop: 3.5, walk: 4.5, run: 2.5, climb: 7, fly: 3.5, slither: 5 };
// Scene widths per second when sent to a spot (a trip takes 1.2 to 7 seconds).
export const TRAVEL = { hop: 0.12, walk: 0.10, run: 0.22, climb: 0.06, fly: 0.18, slither: 0.09 };
// What the animals do when they reach each hidden spot (index 0 to 3).
export const SPOT_ACTIONS = ["special", "eat", "hopspecial", "rest"];

const still = () => S.calm || S.speed <= 0 || (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

let sc = null; // the scene now showing
const clock = { auto: !(typeof window !== "undefined" && window.__wfManualClock), t: 0 }; // tests can start with the clock stopped

// ---------------- Steady random numbers (same arithmetic as the iPhone) ----------------
function genFirst(state) {
  const a = (state + 0x6D2B79F5) >>> 0;
  let t = Math.imul(a ^ (a >>> 15), a | 1);
  t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}
function fnv(id) { let h = 2166136261; for (const ch of String(id)) h = Math.imul(h ^ ch.codePointAt(0), 16777619) >>> 0; return h; }
export const unit = (id, salt) => genFirst((fnv(id) ^ Math.imul(salt, 7919)) >>> 0);
const shift = (id) => unit(id, -1) * TIMES.episode;

// ---------------- Who is where ----------------
// Same kind moves together, except "Wildcard" (each is a different species and moves alone).
const groupKey = (s) => (s.kind === "Wildcard" || !s.kind ? "id:" + s.id : "kind:" + s.kind);
export function makeMembers(list) {
  const groups = [];
  for (const s of list) { const g = groups.find((x) => groupKey(x[0]) === groupKey(s)); if (g) g.push(s); else groups.push([s]); }
  const depths = groups.length <= 1 ? [1] : groups.length === 2 ? [1, 0.5] : [1, 0.62, 0.3];
  const out = [];
  groups.forEach((group, g) => {
    const d = depths[Math.min(g, depths.length - 1)], shrink = group.length === 1 ? 1 : group.length === 2 ? 0.85 : 0.75;
    const size = (70 + 80 * d) * shrink, share = size / 430, spacing = share * 0.85, m = share * 0.5 + 0.02;
    const low = m, high = Math.max(low, 1 - m - spacing * (group.length - 1)), home = low + (high - low) * (g + 0.5) / groups.length;
    const leader = group[0];
    group.forEach((s, i) => out.push({ s, id: s.id, kind: s.kind, move: s.move, leaderId: leader.id, leaderMove: leader.move, index: i, groupSize: group.length,
      home, low, high, spacing, d, size }));
  });
  return out;
}

// ---------------- The behaviour loop ----------------
// Episode k of an animal: a rest of 3 to 8 s, then one activity (50% move, 25% eat, 25% special; at night every third is sleep).
function episode(k, id, move, mood, low, high) {
  if (k < 0) return null;
  const rest = TIMES.restMin + (TIMES.restMax - TIMES.restMin) * unit(id, k * 4), start = shift(id) + k * TIMES.episode + rest;
  if (mood === "clearNight" && k % 3 === 2) return { start, act: "sleep", dur: TIMES.sleep };
  const pick = unit(id, k * 4 + 1);
  if (pick < 0.5) return { start, act: "move", to: low + (high - low) * unit(id, k * 4 + 2), dur: MOVE_TIME[move] || 4.5 };
  if (pick < 0.75) return { start, act: "eat", dur: TIMES.eat };
  return { start, act: "special", dur: TIMES.special };
}
const travelTime = (a, b, move) => clamp(Math.abs(b - a) / (TRAVEL[move] || 0.1), 1.2, 7);
const spotTime = (n, mood) => [TIMES.special, TIMES.eat, TIMES.hop + TIMES.special][n] ?? (mood === "clearNight" ? TIMES.sleep : 0);
const ST = (x, lift, cell, mirror, drop, state) => ({ x, lift, cell, mirror, drop, state, resting: state === "rest" });

function travelling(from, to, move, progress, local, dur, drop) {
  const p = clamp(progress, 0, 1), e = p * p * (3 - 2 * p);
  let x = from + (to - from) * e, lift = 0;
  if (move === "hop") lift = 0.10 * Math.abs(Math.sin(Math.PI * Math.max(1, Math.round(dur * 1.5)) * p));
  else if (move === "climb") lift = 0.03 * (0.5 + 0.5 * Math.sin(2 * Math.PI * 1.2 * local));
  else if (move === "slither") x += 0.006 * Math.sin(2 * Math.PI * 1.5 * local);
  else if (move === "fly") lift = 0.9 * Math.sin(Math.PI * p);
  return ST(clamp(x, 0, 1), Math.max(lift, 0), Math.floor(local * TIMES.frameRate) % 2 === 0 ? 1 : 2, to < from, drop, "move");
}
function restingPlace(id, move, mood, time, before, low, high, after, place) {
  for (let k = before - 1, stop = Math.max(0, before - 40); k >= stop; k--) {
    const e = episode(k, id, move, mood, low, high);
    if (!e) continue;
    if (after != null && e.start < after) return place;
    if (e.act === "move" && e.start + e.dur <= time) return e.to;
  }
  return place;
}
function natural(id, move, mood, t, low, high, after, place) {
  const k = Math.floor((t - shift(id)) / TIMES.episode), acc = restCell(mood) !== 0;
  const cur = episode(k, id, move, mood, low, high);
  if (cur && t >= cur.start && t < cur.start + cur.dur && (after == null || cur.start >= after)) {
    const local = t - cur.start, drop = acc && local < TIMES.dropFade ? local / TIMES.dropFade : null;
    if (cur.act === "move") return travelling(restingPlace(id, move, mood, cur.start, k, low, high, after, place), cur.to, move, local / cur.dur, local, cur.dur, drop);
    return ST(restingPlace(id, move, mood, t, k, low, high, after, place), 0, { eat: 3, special: 4, sleep: 5 }[cur.act], false, drop, cur.act);
  }
  return ST(restingPlace(id, move, mood, t, k + 1, low, high, after, place), 0, restCell(mood), false, null, "rest");
}
// One animal's loop, with the latest "go to a spot" command.
function leaderState(id, move, mood, time, cmd, home, low, high) {
  const t = Math.max(time, 0), acc = restCell(mood) !== 0;
  if (cmd && t >= cmd.at) {
    const st = cmd.at, from = leaderState(id, move, mood, st, null, home, low, high).x, tg = clamp(cmd.x, low, high);
    const tr = cmd.instant ? 0 : travelTime(from, tg, move), arr = st + tr, fin = arr + (cmd.instant ? 0 : spotTime(cmd.spot, mood));
    const drop = acc && t - st < TIMES.dropFade ? (t - st) / TIMES.dropFade : null;
    if (t < arr) return travelling(from, tg, move, (t - st) / tr, t - st, tr, drop);
    if (t < fin) {
      const since = t - arr, n = cmd.spot;
      if (n === 0) return ST(tg, 0, 4, false, drop, "special");
      if (n === 1) return ST(tg, 0, 3, false, drop, "eat");
      if (n === 2) return since < TIMES.hop ? ST(tg, 0.18 * Math.sin(Math.PI * since / TIMES.hop), 2, false, drop, "hop") : ST(tg, 0, 4, false, drop, "special");
      return ST(tg, 0, 5, false, drop, "sleep");
    }
    return natural(id, move, mood, t, low, high, fin, tg);
  }
  return natural(id, move, mood, t, low, high, null, home);
}
// A member of the scene: leaders run their own loop; followers trail the leader by 0.5 s per place and stop to its right.
export function memberState(m, mood, time, cmd) {
  if (still()) {
    const x = cmd ? clamp(cmd.x, m.low, m.high) : m.home;
    return ST(clamp(x + m.spacing * m.index, 0, 1), 0, restCell(mood), false, null, "rest");
  }
  const s = leaderState(m.leaderId, m.leaderMove, mood, Math.max(time - TIMES.followDelay * m.index, 0), cmd, m.home, m.low, m.high);
  s.x = clamp(s.x + m.spacing * m.index, 0, 1);
  return s;
}
export function advance(dt) { if (sc && dt > 0) sc.t += dt; }

// ---------------- Hidden spots ----------------
const SPOT_KEY = "wf-spots";
function loadFound(key) { const v = store.get(SPOT_KEY, null); return new Set(v && v.key === key && Array.isArray(v.found) ? v.found.filter((n) => n >= 0 && n < 4) : []); }
export function sendTo(n) {
  if (!sc || !sc.land.spots[n]) return;
  const spot = sc.land.spots[n], firstTime = !sc.found.has(n);
  if (firstTime) { sc.found.add(n); store.set(SPOT_KEY, { key: sc.key, found: [...sc.found] }); sparkle(n); }
  // Every group goes to the spot (each leader keeps its group inside the scene); followers trail and stop to its right.
  // With the scene still, they are simply there at once and the spot still counts.
  sc.cmd = { spot: n, x: spot.x, at: sc.t, instant: still() };
  renderSpotsLine(firstTime ? spot.name : null);
  draw(true);
}
function renderSpotsLine(found) {
  const el = document.getElementById("spotsLine");
  if (!el || !sc) return;
  el.textContent = `Secret spots found: ${sc.found.size} of 4`;
  const live = document.getElementById("spotsLive");
  if (live && found) { live.textContent = ""; setTimeout(() => { live.textContent = `You found a secret spot: ${found}. Secret spots found: ${sc.found.size} of 4.`; }, 30); }
}
function sparkle(n) {
  const box = document.getElementById("spots"), b = box && box.querySelector(`[data-spot="${n}"]`);
  if (!b) return;
  const sp = document.createElement("span");
  sp.className = "sparkle"; sp.setAttribute("aria-hidden", "true");
  sp.innerHTML = '<svg viewBox="0 0 40 40"><path d="M20 2 L24 16 L38 20 L24 24 L20 38 L16 24 L2 20 L16 16Z" fill="#fff6b0" stroke="#7a5a00" stroke-width="1.5"/><circle cx="33" cy="8" r="3" fill="#fff6b0"/><circle cx="7" cy="31" r="2.4" fill="#fff6b0"/></svg>';
  b.appendChild(sp);
  setTimeout(() => sp.remove(), 1800);
}
const spotLabel = (name) => "Send the animals to " + String(name).replace(/^(a|an) /i, "the ");

// ---------------- Layout and drawing ----------------
// The picture is as wide as the scene and sits on its bottom. Animals stand on its ground, nearer ones lower and bigger.
// Drawing size: the member's size (as on a 430-wide scene) scaled to this scene's width, a little bigger on wide screens.
const sizeOf = (m) => (m.size * sc.layout.W) / 430;
function groundAt(d) { const L = sc.layout; return L.yFar + (L.yNear - L.yFar) * Math.pow(d, 1.2); }
export function layoutFor(W, H, wide) {
  const scale = clamp(W / 430, 0.68, 1.5), picH = W / 1.5, picTop = H - picH;
  const yFar = picTop + picH * 0.5, yNear = Math.max(yFar + 30, Math.min(picTop + picH * 0.9, H - (wide ? 40 : 74)));
  return { W, H, scale, picH, picTop, yFar, yNear, wide };
}

// Builds the scene for a day. Keeps the animals where they are when only the weather, size or hour changes.
export function setScene({ day, land, list, mood, night: isNight, W, H, wide }) {
  const key = `${day}:${land.id}`;
  if (!sc || sc.key !== key || sc.list.map((x) => x.id).join() !== list.map((x) => x.id).join()) {
    // Scene time starts at 0 for each day's scene; the loop is a function of that time.
    sc = { key, day, land, list, members: makeMembers(list), start: clock.t, t: 0, cmd: null, mood, found: loadFound(key), layout: null, els: [] };
  }
  sc.mood = mood; sc.night = !!isNight;
  sc.layout = layoutFor(W, H, wide);
  build();
  draw(true);
  return sc;
}

function build() {
  const L = sc.layout, land = sc.land;
  const pic = document.getElementById("landPic");
  if (pic) {
    const src = landImage(land);
    if (!pic.dataset.wired) {
      pic.dataset.wired = "1";
      pic.addEventListener("load", () => { pic.hidden = false; document.getElementById("land").classList.add("haspic"); });
      pic.addEventListener("error", () => { pic.hidden = true; document.getElementById("land").classList.remove("haspic"); });
    }
    if (pic.getAttribute("src") !== src) { document.getElementById("land").classList.remove("haspic"); pic.hidden = false; pic.setAttribute("src", src); }
    pic.style.cssText = `top:${L.picTop.toFixed(1)}px;height:${L.picH.toFixed(1)}px`;
    pic.classList.toggle("night", sc.night);
  }
  document.getElementById("landTitle").textContent = `Today: ${land.title}`;
  // Hidden spots: real buttons a quarter of the scene wide, from the top of the plants to the ground.
  const top = L.picTop + L.picH * 0.3, bottom = Math.min(L.H - (L.wide ? 0 : 24), L.picTop + L.picH);
  document.getElementById("spots").innerHTML = land.spots.map((s, n) => {
    const w = L.W / 4, left = clamp(s.x * L.W - w / 2, 0, L.W - w);
    return `<button type="button" class="spot" data-spot="${n}" style="left:${left.toFixed(1)}px;top:${top.toFixed(1)}px;width:${w.toFixed(1)}px;height:${Math.max(44, bottom - top).toFixed(1)}px"><span class="spotname">${esc(spotLabel(s.name))}</span></button>`;
  }).join("");
  const rest = restCell(sc.mood), words = RESTING_WORDS[rest];
  document.getElementById("animals").innerHTML = sc.members.map((a) =>
    `<button type="button" class="critter" data-id="${a.id}" data-kind="${esc(a.kind)}" data-wx="${sc.mood}" aria-haspopup="dialog" aria-label="${esc(a.s.common)}, ${esc(words)}. Learn more">` +
    `<span class="shadow"></span><div class="sprite" style="background-image:url(sprites/${a.id}.webp)"></div>` +
    (sc.mood === "foggy" ? `<div class="haze" style="-webkit-mask-image:url(sprites/${a.id}.webp);mask-image:url(sprites/${a.id}.webp)"></div>` : "") + `</button>` +
    `<span class="drop" data-drop="${a.id}" aria-hidden="true" hidden></span>`).join("");
  document.getElementById("tags").innerHTML = sc.members.map((a) =>
    `<div class="tag" data-card="${a.id}"><b>${esc(a.s.common)}</b><i>${esc(a.s.latin)}</i></div>`).join("");
  sc.els = sc.members.map((a) => {
    const el = document.querySelector(`#animals .critter[data-id="${a.id}"]`);
    return { el, sprite: el.querySelector(".sprite"), haze: el.querySelector(".haze"), drop: document.querySelector(`#animals [data-drop="${a.id}"]`),
      tag: document.querySelector(`#tags .tag[data-card="${a.id}"]`), last: {} };
  });
  const narrow = L.W < 300;
  document.getElementById("tags").classList.toggle("off", narrow);
  sc.tagSizes = narrow ? null : sc.els.map((e) => [e.tag.offsetWidth, e.tag.offsetHeight]);
  renderSpotsLine(null);
}

const DROP_SVG = {
  hat: '<svg viewBox="0 0 40 24"><ellipse cx="20" cy="19" rx="18" ry="4" fill="#f2c94c" stroke="#6b4e00" stroke-width="1.5"/><path d="M10 19 Q11 5 20 5 Q29 5 30 19Z" fill="#f7d76b" stroke="#6b4e00" stroke-width="1.5"/></svg>',
  leaf: '<svg viewBox="0 0 40 24"><path d="M3 20 Q8 2 36 4 Q32 22 3 20Z" fill="#3f9a4b" stroke="#1e4d25" stroke-width="1.5"/><path d="M5 19 Q18 12 34 5" stroke="#1e4d25" stroke-width="1.2" fill="none"/></svg>',
  scarf: '<svg viewBox="0 0 40 24"><path d="M3 6 Q20 12 37 6 L37 12 Q20 18 3 12Z" fill="#d64545" stroke="#6b1414" stroke-width="1.5"/><path d="M28 12 L31 22 L36 21 L33 11Z" fill="#d64545" stroke="#6b1414" stroke-width="1.5"/></svg>',
  nightcap: '<svg viewBox="0 0 40 24"><path d="M6 20 Q14 2 32 6 Q24 10 26 20Z" fill="#5a63c8" stroke="#232a6b" stroke-width="1.5"/><circle cx="33" cy="6" r="4" fill="#fff" stroke="#232a6b" stroke-width="1.2"/><rect x="4" y="18" width="24" height="5" rx="2.5" fill="#fff" stroke="#232a6b" stroke-width="1.2"/></svg>',
};

// What each animal looks like at scene time t: its drawing (cell), where it stands and how it moves.
export function frameOf(m, t) {
  const f = memberState(m, sc.mood, t, sc.cmd), size = sizeOf(m);
  let dx = 0, rot = 0;
  if (f.state === "move" && m.leaderMove === "slither") rot = 2.5 * Math.sin(2 * Math.PI * 1.5 * t + 1);
  return { ...f, d: m.d, dy: -f.lift * size, dx, rot };
}

export function draw(force) {
  if (!sc || !sc.layout || !sc.els.length) return;
  const L = sc.layout, t = sc.t, frozen = still(), mood = sc.mood;
  let moved = force;
  sc.members.forEach((a, i) => {
    const e = sc.els[i]; if (!e || !e.el.isConnected) return;
    const f = frameOf(a, t), size = sizeOf(a), base = groundAt(f.d), left = f.x * L.W - size / 2, top = base - size;
    const last = e.last;
    const box = `${left.toFixed(1)}|${top.toFixed(1)}|${size.toFixed(1)}`;
    if (last.box !== box) { e.el.style.left = left.toFixed(1) + "px"; e.el.style.top = top.toFixed(1) + "px"; e.el.style.width = size.toFixed(1) + "px"; e.el.style.zIndex = String(2 + Math.round(f.d * 2)); last.box = box; moved = true; }
    if (last.cell !== f.cell) {
      const pos = cellPos(f.cell);
      e.sprite.style.backgroundPosition = pos;
      if (e.haze) { e.haze.style.webkitMaskPosition = pos; e.haze.style.maskPosition = pos; }
      e.el.dataset.cell = String(f.cell); last.cell = f.cell;
    }
    e.el.dataset.state = f.state;
    if (e.haze) e.haze.style.opacity = (0.6 * (1 - f.d)).toFixed(2);
    let tr = "";
    if (f.resting && !frozen) {
      const unit = size / 150, p = pose(a.kind, a.id, mood, sc.start + t + i * 0.7);
      tr = `translate(${(p.dx * unit).toFixed(2)}px,${(p.dy * unit).toFixed(2)}px) rotate(${p.rotation.toFixed(2)}deg) scale(${p.scaleX.toFixed(4)},${p.scaleY.toFixed(4)})`;
    } else if (!frozen && (f.dy || f.dx || f.rot || f.mirror)) {
      tr = `translate(${f.dx.toFixed(2)}px,${f.dy.toFixed(2)}px)${f.rot ? ` rotate(${f.rot.toFixed(2)}deg)` : ""}${f.mirror ? " scaleX(-1)" : ""}`;
    }
    if (last.tr !== tr) { e.sprite.style.transform = tr; if (e.haze) e.haze.style.transform = tr; last.tr = tr; }
    e.el.classList.toggle("mirrored", f.mirror);
    // The accessory that came off: it drops to the ground beside the animal and fades out over about a second.
    if (f.drop != null && !frozen) {
      const acc = ACCESSORY[restCell(mood)], dw = size * 0.32, fall = Math.min(1, f.drop / 0.6), bx = f.x * L.W + size * 0.3, by0 = base - size * 0.85, by1 = base - dw * 0.5;
      if (e.drop.dataset.acc !== acc) { e.drop.innerHTML = DROP_SVG[acc] || ""; e.drop.dataset.acc = acc; }
      e.drop.hidden = false;
      e.drop.style.cssText = `left:${(bx - dw / 2).toFixed(1)}px;top:${(by0 + (by1 - by0) * fall * fall).toFixed(1)}px;width:${dw.toFixed(1)}px;opacity:${(1 - f.drop).toFixed(2)};transform:rotate(${(fall * 50).toFixed(0)}deg)`;
    } else if (!e.drop.hidden) e.drop.hidden = true;
  });
  if (moved && sc.tagSizes) placeTags();
}

// Name tags follow their animals and stay inside the scene and apart. Nearest animals are placed first; each tag
// tries under its animal, above its head, then beside it, and takes the spot with the least overlap.
function placeTags() {
  const L = sc.layout, floor = L.H - (L.wide ? 6 : 30), ceil = 2;
  const items = sc.members.map((a, i) => {
    const f = memberState(a, sc.mood, sc.t, sc.cmd), size = sizeOf(a), base = groundAt(a.d);
    return { e: sc.els[i], x: f.x * L.W, top: base + 4, head: base - size, w: sc.tagSizes[i][0], h: sc.tagSizes[i][1] };
  }).sort((p, q) => q.top - p.top);
  const placed = [];
  const clampX = (l, w) => Math.max(6, Math.min(L.W - 6 - w, l));
  const overlap = (g) => placed.reduce((sum, p) => sum + Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top)), 0);
  for (const g of items) {
    const size = g.top - 4 - g.head, mid = g.head + size / 2 - g.h / 2;
    const cands = [[g.x - g.w / 2, Math.min(g.top, floor - g.h)], [g.x - g.w / 2, g.head - g.h - 4], [g.x + size / 2 + 4, mid], [g.x - size / 2 - 4 - g.w, mid],
      [g.x - g.w / 2, Math.min(g.top, floor - g.h) - g.h - 6]].map(([l, t]) => ({ left: clampX(l, g.w), top: Math.max(ceil, Math.min(floor - g.h, t)) }));
    let best = null, bestScore = Infinity;
    for (const c of cands) { const s = overlap({ ...g, ...c }); if (s < bestScore) { best = c; bestScore = s; } if (s === 0) break; }
    Object.assign(g, best);
    const st = g.e.tag.style, l = g.left.toFixed(1) + "px", tp = g.top.toFixed(1) + "px";
    if (st.left !== l) st.left = l;
    if (st.top !== tp) st.top = tp;
    placed.push(g);
  }
}

// ---------------- The clock ----------------
let last = 0, lastDraw = 0, running = false;
function frame(now) {
  requestAnimationFrame(frame);
  const dt = Math.min(0.1, Math.max(0, (now - last) / 1000)); last = now;
  if (!clock.auto || document.hidden || S.tab !== "forecast" || still()) { lastDraw = now; return; }
  clock.t += dt * S.speed;
  if (sc) sc.t = clock.t - sc.start;
  if (now - lastDraw < 30) return; // about 30 pictures a second is plenty
  lastDraw = now;
  draw(false);
}
export function startScene() {
  if (running) return;
  running = true; last = performance.now();
  requestAnimationFrame(frame);
}
// Test hook: a clock tests can stop and step. step(s) moves the scene on by s seconds at the current speed.
window.__wfClock = {
  get auto() { return clock.auto; }, set auto(v) { clock.auto = !!v; },
  get t() { return clock.t; },
  step(seconds) { if (!still()) { clock.t += seconds * S.speed; if (sc) sc.t = clock.t - sc.start; } draw(true); },
};
// Test hook: what each animal is doing now.
window.__wfScene = () => sc && {
  key: sc.key, land: sc.land.id, mood: sc.mood, t: sc.t, found: [...sc.found].sort(), cmd: sc.cmd,
  animals: sc.members.map((m, i) => { const f = frameOf(m, sc.t);
    return { id: m.id, kind: m.kind, move: m.move, leader: m.index ? m.leaderId : null, index: m.index, size: sizeOf(m), W: sc.layout.W, home: m.home, low: m.low, high: m.high, spacing: m.spacing,
      state: f.state, cell: f.cell, x: f.x, d: m.d, dy: f.dy, lift: f.lift, mirror: f.mirror, drop: !sc.els[i].drop.hidden }; }),
};
export const sceneNow = () => sc;
export { todayNumber };
