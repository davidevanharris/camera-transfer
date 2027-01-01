// Critters: the animal animation engine. It works like a small video game:
//   - every animal is a puppet built from separate parts (body, head, legs, tail, wings) on a skeleton,
//   - a fixed-step simulation moves it with speeds, gravity and springs (nothing is a pre-made clip),
//   - a small "brain" per animal decides what to do next and reacts to taps, weather and the other animals.
// Body plans: quad (pandas, koalas, sloths, mara, guinea pig), frog, bat, bird, snake.
// An animal without a rig falls back to its old drawings, moved by the same brain and physics.
// Eating and each animal's special behaviour use the illustrated pose from its drawing sheet (cells 3 and 4).
// The engine has no timers of its own: call step(seconds) and draw(ctx). Same seed + same steps = same result.

import { seekUpdate, seekDraw } from "./hideseek.js";   // hide and seek: animals duck out of sight at a secret spot until it is tapped
import { voiceTick, voiceCall, voiceCalm, voiceInfo, voiceOf, quadMouth, frogSac, flyerMouth } from "./voice.js";   // animal voices: who calls when, and the mouth, throat and beak that move with the call
import { planParty, stepParty, partyBeat } from "./four-spot-celebration.js";   // all four secret spots found: everyone jumps in turn
import { thunderTick, thunderCalm, startled } from "./thunder-flinch.js";   // storms: one soft brightening, and everyone ducks, then peeks
import { keepHat, fetchStep, hatsStep, hatStays, hatAlpha } from "./fetch-the-hat.js";   // a knocked-off hat stays on the ground until its animal walks over and puts it back on
import { groundTick, drawPuddles, drawCaps } from "./puddles-snow-caps.js";   // rain puddles on the ground, snow caps on resting heads
import { stageTrick, stageStep, stageArm } from "./stage-tricks.js";   // quiz rewards in Language Animals: flip, duet, conga, bow
export const STEP = 1 / 60;
const TAU = Math.PI * 2, RAD = Math.PI / 180;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = (t) => { t = clamp(t, 0, 1); return t * t * (3 - 2 * t); };
// Eases v toward target. While a scene is being settled (see World.settle) it jumps straight there.
let SNAP = false;
const approach = (v, target, rate, dt) => (SNAP ? target : v + (target - v) * (1 - Math.exp(-rate * dt)));

function fnv(s) { let h = 2166136261; for (const ch of String(s)) h = Math.imul(h ^ ch.codePointAt(0), 16777619) >>> 0; return h; }
function makeRng(seed) {
  let s = seed >>> 0;
  return () => { s = (s + 0x6D2B79F5) >>> 0; let t = Math.imul(s ^ (s >>> 15), s | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
// A damped spring: o = { x, v }.
function spring(o, target, stiff, damp, dt) { o.v += ((target - o.x) * stiff - o.v * damp) * dt; o.x += o.v * dt; return o.x; }
// The same spring, but while a scene is being settled it jumps straight to rest (so nothing is left mid-wobble).
// A spring that has been knocked into nonsense (not a number) comes back to rest instead of staying broken.
function spring2(o, target, stiff, damp, dt) {
  if (SNAP || !Number.isFinite(o.x) || !Number.isFinite(o.v)) { o.x = target; o.v = 0; return target; }
  return spring(o, target, stiff, damp, dt);
}
// Damping for a spring of this stiffness that overshoots a little and settles (ratio 1 would not overshoot at all).
const dampFor = (stiff, ratio) => 2 * Math.sqrt(stiff) * ratio;

// ---------------------------------------------------------------- pictures
const pictures = new Map();
let onPicture = null;
function picture(src) {
  let p = pictures.get(src);
  if (!p) {
    p = { img: null, ok: false, failed: false };
    if (typeof Image !== "undefined") {
      const im = new Image();
      // The picture is unpacked off the main thread before it is first drawn, so the first frame that shows it
      // does not stall. However the unpacking ends (done, refused, or no answer in half a second) the picture is used.
      im.onload = () => {
        let told = false;
        const done = () => { if (told) return; told = true; p.ok = true; if (onPicture) onPicture(); };
        try {
          if (typeof im.decode === "function" && typeof setTimeout === "function") { im.decode().then(done, done); setTimeout(done, 500); }
          else done();
        } catch (e) { done(); }
      };
      // A picture that does not arrive is asked for again (after half a second, then 1.5 s, then 4 s) before it is
      // given up on: one dropped read must not leave an animal missing for the whole day.
      let tries = 0;
      im.onerror = () => {
        if (tries < 3 && typeof setTimeout === "function") { const wait = [500, 1500, 4000][tries++]; setTimeout(() => { try { im.src = src; } catch (e) { p.failed = true; if (onPicture) onPicture(); } }, wait); return; }
        p.failed = true; if (onPicture) onPicture();
      };
      im.src = src; p.img = im;
    }
    pictures.set(src, p);
  }
  return p;
}

// What each kind of weather does to the animals.
const WEATHER = {
  sunny: {}, cloudy: {}, foggy: { slow: 0.85 }, hot: { slow: 0.7, pant: 1 },
  rainy: { shake: 1 }, stormy: { shake: 1, wind: 0.7, jumpy: 1 }, windy: { wind: 1 },
  snowy: { shiver: 1, slow: 0.9 }, cold: { shiver: 1 }, clearNight: { sleepy: 1 },
};
const REST_CELL = { sunny: 6, hot: 6, rainy: 7, stormy: 7, snowy: 8, cold: 8, clearNight: 9 };
const ACCESSORY = { 6: "hat", 7: "leaf", 8: "scarf", 9: "nightcap" };
// How fast each travel style goes, in body sizes per second.
const SNAKE_PACE = { "snake-sfgarter": 1.6, "snake-kingcobra": 1.1, "snake-racer": 0.9, "snake-roundisland": 0.7 };
const PACE = { hop: 1.0, walk: 0.42, run: 1.25, climb: 0.2, fly: 1.5, slither: 0.5 };

// ---------------------------------------------------------------- the puppet bodies
// Every body draws in its own space: origin on the ground under the animal, x forward (the animal faces +x),
// y down, one unit = one pixel of its parts picture. The character scales and mirrors that space.
class Body {
  constructor(ch) { this.ch = ch; this.P = ch.rig.parts; this.blink = 0; this.top = 100; this.natural = 100; this.fit = 0.8; }
  part(ctx, name, px, py, alpha) {
    const r = this.P[name]; if (!r || !this.ch.partsPic.ok) return;
    if (alpha != null) ctx.globalAlpha *= alpha;
    ctx.drawImage(this.ch.partsPic.img, r[0], r[1], r[2], r[3], -px, -py, r[2], r[3]);
  }
  // Draws a part with its pivot (px, py, in part pixels) at (x, y), turned by rot radians, optionally stretched.
  put(ctx, name, x, y, rot, px, py, sx = 1, sy = 1) {
    const r = this.P[name]; if (!r) return;
    ctx.save(); ctx.translate(x, y); if (rot) ctx.rotate(rot); if (sx !== 1 || sy !== 1) ctx.scale(sx, sy); this.part(ctx, name, px, py); ctx.restore();
  }
  // Draws a long part (a leg, an arm, a tail, a wing) bent smoothly through a chain of points, by cutting it into
  // thin slices and laying each along the chain. The picture's joint end goes at the first point.
  //   cap: share of the picture that lies behind the first joint (the rounded top hidden under the body)
  //   up: the picture's joint end is at its bottom (wings); across: the picture lies sideways, joint end at its right (tails)
  //   wide: width scale; px: where across the picture's width the joint sits (0..1)
  bent(ctx, name, pts, { cap = 0, up = false, across = false, wide = 1, px = 0.5, alpha = null, far = false } = {}) {
    const r = this.P[name]; if (!r || !this.ch.partsPic.ok) return;
    const img = (far && this.farPicture()) || this.ch.partsPic.img, seg = []; let T = 0;
    for (let i = 1; i < pts.length; i++) { const d = Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]); seg.push(d); T += d; }
    if (T < 1e-3) return;
    const at = (s) => { let d = clamp(s, 0, 1) * T; for (let i = 0; i < seg.length; i++) { if (d <= seg[i] || i === seg.length - 1) { const u = seg[i] ? Math.min(1, d / seg[i]) : 0; return [lerp(pts[i][0], pts[i + 1][0], u), lerp(pts[i][1], pts[i + 1][1], u)]; } d -= seg[i]; } return pts[pts.length - 1]; };
    const ang = (s) => { const a = at(s - 0.16), b = at(s + 0.16); return Math.atan2(b[1] - a[1], b[0] - a[0]); };
    const long = across ? r[2] : r[3], thick = (across ? r[3] : r[2]) * wide, capPx = long * cap, bodyPx = long - capPx, n = 12, step = T / n, sl = bodyPx / n;
    if (alpha != null) { ctx.save(); ctx.globalAlpha *= alpha; }
    for (let i = -1; i < n; i++) {
      if (i < 0 && capPx < 0.5) continue;
      const p = at(Math.max(0, i / n)), a = ang(Math.max(0.1, (i + 0.5) / n));
      const over = i < 0 || i === n - 1 ? 1 : 1.7;   // slices overlap the next one, so no gaps open on the outside of a bend
      const d0 = i < 0 ? -capPx * (T / bodyPx) : 0, len = (i < 0 ? capPx * (T / bodyPx) : step) * over, s0 = i < 0 ? 0 : capPx + sl * i, sLen = (i < 0 ? capPx : sl) * over;
      ctx.save(); ctx.translate(p[0], p[1]);
      if (across) { ctx.rotate(a - Math.PI); ctx.drawImage(img, r[0] + r[2] - s0 - sLen, r[1], sLen, r[3], -d0 - len - 0.5, -thick * px, len + 1, thick); }
      else if (up) { ctx.rotate(a + Math.PI / 2); ctx.drawImage(img, r[0], r[1] + r[3] - s0 - sLen, r[2], sLen, -thick * px, -d0 - len - 0.5, thick, len + 1); }
      else { ctx.rotate(a - Math.PI / 2); ctx.drawImage(img, r[0], r[1] + s0, r[2], sLen, -thick * px, d0 - 0.5, thick, len + 1); }
      ctx.restore();
    }
    if (alpha != null) ctx.restore();
  }
  // The parts picture washed a little paler, for the legs on the far side of the body: with both pairs the same
  // dark colour (pandas, koalas) the steps could not be told apart.
  farPicture() {
    const pic = this.ch.partsPic;
    if (pic.far === undefined) {
      pic.far = null;
      try {
        const c = document.createElement("canvas"); c.width = pic.img.naturalWidth; c.height = pic.img.naturalHeight;
        const g = c.getContext("2d"); g.drawImage(pic.img, 0, 0); g.globalCompositeOperation = "source-atop"; g.fillStyle = "rgba(205,215,225,0.3)"; g.fillRect(0, 0, c.width, c.height);
        pic.far = c;
      } catch (e) { pic.far = null; }
    }
    return pic.far;
  }
  eyesShut() { return this.ch.asleep > 0.5 || this.blink > 0; }
  headAnchor() { return { x: 0, y: -this.top, rot: 0 }; }
  update() {} draw() {}
}

// ---- reaching and stepping: what makes legs look alive
// Two-bone reach: where the middle joint goes so a limb with bones a and b reaches from (ax, ay) to (bx, by).
// `side` picks which way the joint sticks out; pass 0 to take the higher, more forward of the two.
function reach(ax, ay, bx, by, a, b, side) {
  let dx = bx - ax, dy = by - ay, d = Math.hypot(dx, dy) || 1e-6; const max = (a + b) * 0.998;
  if (d > max) { bx = ax + (dx / d) * max; by = ay + (dy / d) * max; dx = bx - ax; dy = by - ay; d = max; }
  // Two bones of unequal length cannot fold onto a target nearer than their difference: without this the middle
  // joint is thrown far away from the limb (a leg flying off the body when a foot passes right by its hip).
  const min = Math.abs(a - b) * 1.02 + 1e-3;
  if (d < min) { if (d < 1e-4) { dx = 0; dy = 1; d = 1; } bx = ax + (dx / d) * min; by = ay + (dy / d) * min; dx = bx - ax; dy = by - ay; d = min; }
  const along = (a * a - b * b + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a * a - along * along));
  const px = ax + (dx / d) * along, py = ay + (dy / d) * along, ox = (-dy / d) * off, oy = (dx / d) * off;
  if (!side) side = px + ox - 0.6 * (py + oy) > px - ox - 0.6 * (py - oy) ? 1 : -1;
  return { jx: px + ox * side, jy: py + oy * side, ex: bx, ey: by };
}
// Feet that stay planted on the ground while the body moves over them, and step forward when left too far behind.
// rest: where each foot likes to be, measured forward from the body (body units). Feet 0/1 and 2/3 are pairs.
class Stepper {
  constructor(rest, stride, stepTime, liftHeight) { Object.assign(this, { rest, stride, stepTime, liftHeight }); this.feet = null; }
  home(ch, i) { return ch.x + ch.facing * this.rest[i] * ch.k; }
  plant(ch) { this.feet = this.rest.map((_, i) => ({ x: this.home(ch, i), lift: 0, u: 1, from: 0, to: 0 })); }
  update(ch, dt, free) {
    if (!this.feet || SNAP) this.plant(ch);
    const k = ch.k, moving = Math.abs(ch.vx) > ch.pace * 0.06, dir = Math.sign(ch.vx) || ch.facing, stride = this.stride * k, all = this.feet.every((o) => o.u >= 1);
    this.feet.forEach((ft, i) => {
      const home = this.home(ch, i), partner = this.feet[i ^ 1], diag = this.feet[this.feet.length - 1 - i];
      if (free) { ft.x = home; ft.lift = 0; ft.u = 1; return; }                    // off the ground: the feet go with the body
      if (ft.u < 1) { ft.u = Math.min(1, ft.u + dt / this.stepTime); ft.x = lerp(ft.from, ft.to, smooth(ft.u)); ft.lift = Math.sin(Math.PI * ft.u) * this.liftHeight; return; }
      ft.lift = 0;
      const behind = (home - ft.x) * dir, far = Math.abs(home - ft.x);
      if ((moving && behind > stride * 0.5 && partner.u >= 1 && (diag.u >= 1 || diag.u > 0.45)) || (!moving && far > stride * 0.16 && all) || far > stride * 1.4) {
        ft.from = ft.x; ft.to = home + (moving ? dir * stride * 0.5 + ch.vx * this.stepTime * 0.6 : 0); ft.u = 0;
      }
    });
  }
  // Where foot i is, in body units forward of the body.
  local(ch, i) { return ((this.feet[i].x - ch.x) * ch.facing) / ch.k; }
  get lift() { return this.feet ? this.feet.reduce((a, f) => a + f.lift, 0) / this.feet.length : 0; }
}

// ---- four legs: feet plant and step, legs bend at the knee, the tail trails behind
// Where the top of the skull is in each head picture (share of its width and height): between the ears, not on them.
const QUAD_CROWN = {
  "capy-guineapig": [0.42, 0.14], "capy-mara": [0.45, 0.33], "koala-joey": [0.5, 0.12], "koala-nsw": [0.55, 0.14],
  "koala-qld": [0.52, 0.12], "koala-vic": [0.5, 0.14], "panda-chinese-red": [0.5, 0.18], "panda-giant": [0.47, 0.14],
  "panda-qinling": [0.48, 0.13], "panda-red": [0.5, 0.2], "sloth-maned": [0.62, 0.12], "sloth-pygmy": [0.52, 0.1],
  "sloth-southern-maned": [0.5, 0.1],
};
// How each kind of four-legged animal really moves. Lengths are shares of the leg (hip to ground), angles in radians.
//   ride: hip height standing; hip: how far below the middle of the body the legs join it
//   stride: ground covered in one full cycle of the four feet; duty: share of the cycle a foot is on the ground
//   lag: how long after a back foot the front foot on the same side lands (0.25 = even four-beat walk, 0.5 = trot)
//   lift: how high a swinging foot is carried; vault: how much the body rises over a planted leg and sinks between
//   heel, toe: how far the foot rolls (heel lifting as it pushes off, toes up as it reaches); elbow, knee: which way they bend
//   fast: the gait it changes to above `from` leg lengths a second (off: when each foot lands; air: how high it flies)
const QUAD_KINDS = {
  // Giant pandas: a slow, rolling, flat-footed four-beat walk, head carried low and swinging.
  //   (headK: how stiff the neck is, so how quickly the head turns; liftF: front feet carried higher than back ones)
  bear: { ride: 0.975, hip: 0.3, leg: 0.95, span: 0.56, stride: 1.3, duty: 0.68, lag: 0.22, lift: 0.14, liftF: 1.15, vault: 1, heel: 0.4, toe: 0.25, elbow: 1, knee: -1, headLow: 0.12, nod: 0.06, settle: 0.36, up: 1.0, ease: 14, headK: 70,
    fast: { from: 2.3, off: [0.52, 0.66, 0, 0.12], duty: 0.42, stride: 2.4, lift: 0.3, air: 0.1 } },
  // Red pandas: lighter and quicker on their feet, nearer a trot, the long tail held out behind.
  red: { ride: 0.96, hip: 0.25, leg: 0.92, droop: 0.2, stride: 1.35, duty: 0.62, lag: 0.32, lift: 0.16, liftF: 1.1, vault: 0.8, heel: 0.42, toe: 0.3, elbow: 1, knee: -1, headLow: 0.04, nod: 0.05, settle: 0.24, up: 0.95, ease: 18, headK: 110,
    fast: { from: 2.1, off: [0.5, 0.6, 0, 0.08], duty: 0.4, stride: 2.4, lift: 0.32, air: 0.14 } },
  // Koalas: an awkward waddling walk on the ground; in a hurry, a bounding gallop with the back feet landing together.
  koala: { ride: 0.93, hip: 0.22, leg: 0.88, stride: 1.1, duty: 0.66, lag: 0.27, lift: 0.17, liftF: 1.1, vault: 1, heel: 0.32, toe: 0.3, elbow: 1, knee: -1, headLow: 0.02, nod: 0.07, settle: 0.34, up: 1.05, sleepUp: 0.55, ease: 14, headK: 55,
    fast: { from: 1.5, off: [0.5, 0.58, 0, 0.06], duty: 0.42, stride: 2.0, lift: 0.3, air: 0.12 } },
  // Sloths on the ground: belly almost dragging, one long hooked arm at a time reaching far ahead, then hauling.
  sloth: { ride: 0.48, hip: 0.2, stride: 1.35, duty: 0.82, lag: 0.25, lift: 0.3, liftF: 1.5, vault: 0.25, heel: 0.3, toe: 0.7, elbow: 1, knee: -1, headLow: -0.1, nod: 0.03, settle: 1.2, up: 0.9, ease: 5, headK: 14, turn: 0.4,
    reachF: 0.5, reachB: 0.3, surge: 0.07 },
  // Patagonian maras: long straight legs, a neat walk; at speed a bounding gallop, and now and then a stiff-legged stot.
  mara: { ride: 0.96, hip: 0.14, grazeRot: 0.75, grazeLow: 0.8, stride: 1.25, duty: 0.62, lag: 0.25, lift: 0.22, vault: 0.75, heel: 0.7, toe: 0.2, elbow: -1, knee: 1, headLow: 0, nod: 0.04, settle: 0.2, up: 0, ease: 18, headK: 130,
    fast: { from: 2.2, off: [0.5, 0.6, 0, 0.1], duty: 0.36, stride: 3.0, lift: 0.34, air: 0.16 },
    stot: { off: [0.03, 0.07, 0, 0.04], duty: 0.34, stride: 2.4, lift: 0.36, air: 0.4 } },
  // Guinea pigs: tiny legs under a low body, a level-backed scurrying trot.
  cavy: { ride: 0.86, hip: 0.3, legScale: 0.6, grazeRot: 0.2, stride: 1.5, duty: 0.6, lag: 0.5, lift: 0.16, vault: 0.3, heel: 0.5, toe: 0.2, elbow: 1, knee: -1, headLow: 0.03, nod: 0.02, settle: 0.14, up: 0, ease: 24, headK: 170,
    fast: { from: 2.2, off: [0.5, 0, 0, 0.5], duty: 0.5, stride: 1.9, lift: 0.2, air: 0 } },
};
// Measures a leg picture once (per picture and part): where its column, knee, ankle and toes are, so the leg can be
// cut into a thigh, a shank and a foot that turn on real joints. Where the picture cannot be read, it uses sensible shares.
function quadLegShape(pic, r, hipShare) {
  const key = r[0] + ":" + r[1]; pic.quadGeo = pic.quadGeo || {};
  if (pic.quadGeo[key]) return pic.quadGeo[key];
  const w = r[2], h = r[3], hipY = h * hipShare;
  let colW = w * 0.5, kx = w * 0.42, ax = w * 0.42, hx = w * 0.42, ankY = h * 0.86, kneeY = hipY + (h * 0.86 - hipY) * 0.5, toe = w * 0.45, kr = w * 0.27, ar = w * 0.25, lum = 128;
  try {
    const c = document.createElement("canvas"); c.width = w; c.height = h;
    const x = c.getContext("2d"); x.drawImage(pic.img, r[0], r[1], w, h, 0, 0, w, h);
    const d = x.getImageData(0, 0, w, h).data, lo = new Int16Array(h), hi = new Int16Array(h);
    for (let y = 0; y < h; y++) { let l = -1, e = -1; for (let i = 0; i < w; i++) if (d[(y * w + i) * 4 + 3] > 90) { if (l < 0) l = i; e = i; } lo[y] = l; hi[y] = e; }
    const wid = (y) => (hi[y] < 0 ? 0 : hi[y] - lo[y] + 1), mid = (y) => (lo[y] + hi[y]) / 2;
    let colY = Math.round(h * 0.6); colW = w;
    for (let y = Math.round(h * 0.45); y < h * 0.8; y++) if (wid(y) > 0 && wid(y) < colW) { colW = wid(y); colY = y; }
    let footTop = Math.round(h * 0.88);
    for (let y = colY; y < h - 2; y++) if (hi[y] > hi[colY] + colW * 0.2) { footTop = y; break; }
    ankY = Math.round(clamp(footTop - colW * 0.04, h * 0.66, h * 0.93));
    ax = lo[ankY] + Math.min(wid(ankY), colW * 1.15) / 2;
    for (let y = footTop; y < h; y++) if (hi[y] - ax > toe || y === footTop) toe = hi[y] - ax;
    const len = ankY - hipY, yH = Math.round(hipY);
    kneeY = hipY + len * 0.5;
    if (wid(yH) > colW * 1.3) { let y = Math.round(hipY + len * 0.3); while (y < ankY && wid(y) > colW * 1.3) y++; kneeY = clamp(y, hipY + len * 0.42, hipY + len * 0.6); }
    kneeY = Math.round(kneeY); kx = lo[kneeY] + Math.min(wid(kneeY), colW * 1.3) / 2; hx = lerp(kx, mid(yH), 0.3);
    kr = Math.min(wid(kneeY), colW * 1.5) / 2; ar = Math.min(wid(ankY), colW * 1.15) / 2;
    let sum = 0, cnt = 0; for (let i = 0; i < d.length; i += 28) if (d[i + 3] > 200) { sum += d[i] * 0.3 + d[i + 1] * 0.6 + d[i + 2] * 0.1; cnt++; }
    if (cnt) lum = sum / cnt;
  } catch (e) { /* unreadable picture: the shares above stand */ }
  const g = { hipY, kneeY, ankY, hx, kx, ax, colW, kr, ar, lum, toe: Math.max(toe, colW * 0.3) * 0.55,
    t: Math.hypot(kx - hx, kneeY - hipY), s: Math.hypot(ax - kx, ankY - kneeY), aT: Math.atan2(kneeY - hipY, kx - hx), aS: Math.atan2(ankY - kneeY, ax - kx) };
  pic.quadGeo[key] = g; return g;
}
// Draws rows y0..y1 (and columns x0..x1) of a part, scaled, with the picture point (px, py) at (x, y), turned by rot.
function quadPiece(ctx, img, r, x0, x1, y0, y1, px, py, x, y, rot, sc) {
  ctx.save(); ctx.translate(x, y); ctx.rotate(rot); if (sc !== 1) ctx.scale(sc, sc);
  ctx.drawImage(img, r[0] + x0, r[1] + y0, x1 - x0, y1 - y0, x0 - px, y0 - py, x1 - x0, y1 - y0); ctx.restore();
}
// Draws the round of a part's picture about (cx, cy), radius rad, at (x, y), turned by rot: the cap over a joint.
function quadJoint(ctx, img, r, cx, cy, rad, x, y, rot, sc) {
  const x0 = Math.max(0, cx - rad), y0 = Math.max(0, cy - rad), x1 = Math.min(r[2], cx + rad), y1 = Math.min(r[3], cy + rad);
  ctx.save(); ctx.translate(x, y); ctx.rotate(rot); if (sc !== 1) ctx.scale(sc, sc);
  ctx.beginPath(); ctx.arc(0, 0, rad, 0, TAU); ctx.clip();
  ctx.drawImage(img, r[0] + x0, r[1] + y0, x1 - x0, y1 - y0, x0 - cx, y0 - cy, x1 - x0, y1 - y0); ctx.restore();
}
// A lifelike parts picture toned for the legs on the far side, made once: real fur falls into shade there, so a
// light or mid-toned leg is darkened; a black leg (pandas) cannot get darker, so it is lifted a little into haze instead.
function quadFar(pic, shade) {
  const key = shade ? "quadFarShade" : "quadFarHaze";
  if (pic[key] === undefined) {
    pic[key] = null;
    try {
      const c = document.createElement("canvas"); c.width = pic.img.naturalWidth; c.height = pic.img.naturalHeight;
      const x = c.getContext("2d"); x.drawImage(pic.img, 0, 0); x.globalCompositeOperation = "source-atop";
      x.fillStyle = shade ? "rgba(40,36,36,0.22)" : "rgba(150,160,172,0.24)"; x.fillRect(0, 0, c.width, c.height);
      pic[key] = c;
    } catch (e) { pic[key] = null; }
  }
  return pic[key];
}
const quadFrac = (v) => v - Math.floor(v);
class QuadBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P, id = String(ch.id || ""), sloth = ch.rig.style === "sloth";
    const K = this.K = QUAD_KINDS[sloth ? "sloth" : id.startsWith("koala") ? "koala" : id === "capy-mara" ? "mara" : id.startsWith("capy") ? "cavy"
      : id.includes("red") ? "red" : id.startsWith("panda") ? "bear" : ch.move === "run" ? "mara" : "bear"];
    this.bw = P.body[2]; this.bh = P.body[3];
    const raw = Math.min(P.front[3], P.back[3]) * 0.8;        // hip to ground with a straight leg, as the pictures are drawn
    this.ls = K.legScale || 1; this.L = (raw / 0.8) * (K.leg || 0.8) * this.ls;   // leg: how much of the leg picture hangs below the hip
    this.span = this.bw * (K.span || 0.5);                     // shoulder to hip
    this.H = this.L * K.ride;                                  // how high the hips ride
    this.seat = this.bh * (0.5 - K.hip) * 0.96;                // hip height with the rump on the ground
    this.joey = ch.rig.style === "joey";
    // Where the head joins the body (shares of the body picture) and how big it is drawn. A lifelike head has no neck
    // of its own, so a long-necked animal's sits higher on the shoulders, a little smaller, and bows less to graze.
    const neckless = ch.life && K === QUAD_KINDS.mara;
    this.nx = neckless ? 0.43 : 0.4; this.ny = neckless ? 0.42 : 0.24; this.hs = neckless ? 0.86 : 1;
    this.grazeRot = (K.grazeRot || 0) * (neckless ? 0.6 : 1); this.grazeDrop = neckless ? 0.3 : 0;
    const far = this.bw * 0.07, rf = (K.reachF || 0) * this.L, rb = (K.reachB || 0) * this.L, L = this.L;
    this.hipX = [this.span / 2, this.span / 2 + far, -this.span / 2, -this.span / 2 + far];
    // Where each foot likes to stand, forward of the body: 0 near front, 1 far front, 2 near back, 3 far back.
    this.rest = [this.span / 2 + rf + L * 0.03, this.span / 2 + rf + far - L * 0.05, -this.span / 2 - rb - L * 0.03, -this.span / 2 - rb + far + L * 0.05];
    this.off = [1 - K.lag, quadFrac(1.5 - K.lag), 0, 0.5];     // lateral sequence: back foot, then the front foot on that side
    this.feet = [0, 1, 2, 3].map(() => ({ x: 0, from: 0, u: 1, sw: false, lift: 0, pitch: 0, set: false }));
    this.ph = ch.rand(); this.fast = 0; this.stot = 0; this.still = 1; this.air = 0; this.up = 0; this.graze = 0; this.surge = 0; this.lastFacing = ch.facing;
    this.hb = this.H; this.hf = this.H; this.bob = 0; this.lie = ch.asleep;   // lie: how far it is lying down, eased, so a tap that wakes it does not snap the legs and head up in one frame
    this.head = { x: 0, v: 0 }; this.tail = { x: 0, v: 0 }; this.wag = 0; this.ta = [0, 0, 0, 0, 0];
    // Follow-through: each tail joint swings on its own spring, so a swish travels down the tail and overshoots;
    // the legs give on landing and spring back (give); in the air the legs tuck going up and reach down coming down (fall).
    this.tv = [0, 0, 0, 0, 0]; this.give = { x: 0, v: 0 }; this.fallV = 0; this.fall = 0; this.wasGround = true;
    this.hk = K.headK || 90; this.hd = dampFor(this.hk, 0.62);
    this.natural = raw * (sloth ? 0.6 : 0.9) + this.bh * 0.62 + P.head[3] * 0.55; this.fit = sloth ? 0.66 : 0.8;
  }
  update(dt) {
    const ch = this.ch, K = this.K, k = ch.k, L = this.L, lie = this.lie = approach(this.lie, ch.asleep, 14, dt), feet = this.feet;
    const ground = !ch.airborne, vabs = Math.abs(ch.vx), moving = ground && vabs > ch.pace * 0.05, sp = clamp(vabs / (ch.pace + 1e-6), 0, 1);
    // ---- which gait: a walk, or above a certain speed for its leg length the kind's fast gait (bound, gallop, scurry)
    const F = K.fast, T = K.stot, lps = vabs / (k * L + 1e-6), quick = !!F && moving && lps > F.from;
    this.fast = approach(this.fast, quick ? 1 : 0, 5, dt);
    this.stot = approach(this.stot, T && quick && Math.sin(ch.t * 0.9 + ch.seedPhase) > 0.5 ? 1 : 0, 5, dt);
    const g = this.fast, st = this.stot;
    let duty = K.duty, S = K.stride, lift = K.lift, air = 0;
    if (g > 0.001) { duty = lerp(duty, F.duty, g); S = lerp(S, F.stride, g); lift = lerp(lift, F.lift, g); air = F.air * g; }
    if (st > 0.001) { duty = lerp(duty, T.duty, st); S = lerp(S, T.stride, st); lift = lerp(lift, T.lift, st); air = lerp(air, T.air, st); }
    S *= L * (0.62 + 0.38 * sp); lift *= L;
    // ---- the feet: the gait clock runs on distance covered, so a planted foot stays exactly where it was put down
    if (SNAP || !feet[0].set) for (let i = 0; i < 4; i++) { const ft = feet[i]; ft.x = ch.x + ch.facing * this.rest[i] * k; ft.sw = false; ft.u = 1; ft.lift = 0; ft.pitch = 0; ft.set = true; }
    if (ch.facing !== this.lastFacing) { for (let i = 0; i < 4; i++) { const ft = feet[i]; ft.x = 2 * ch.x - ft.x; ft.from = 2 * ch.x - ft.from; } this.lastFacing = ch.facing; }
    const dl = (Math.sign(ch.vx) || ch.facing) * ch.facing, dph = moving ? (vabs * dt) / (S * k) : 0;
    this.ph = quadFrac(this.ph + dph); this.still = moving ? 0 : this.still + dt;
    let swinging = 0, worst = -1, worstD = L * 0.16;
    for (let i = 0; i < 4; i++) if (feet[i].sw) swinging++;
    for (let i = 0; i < 4; i++) {
      const ft = feet[i]; let o = this.off[i]; if (g > 0.001) o = lerp(o, F.off[i], g); if (st > 0.001) o = lerp(o, T.off[i], st);
      const p = quadFrac(this.ph + o), home = this.rest[i];
      if (!ground) { ft.x = ch.x + ch.facing * home * k; ft.sw = false; ft.u = 1; ft.lift = 0; ft.pitch = approach(ft.pitch, 0, 20, dt); continue; }
      let want = 0;
      if (ft.sw) {
        const to = ch.x + ch.facing * (home + (moving ? dl * duty * S * 0.5 : 0)) * k;
        if (moving) { const up = p >= duty ? (p - duty) / (1 - duty) : p < duty * 0.5 ? 1 : 0; ft.u += dph / (1 - duty) + Math.max(0, up - ft.u) * Math.min(1, dt * 9); }   // a foot that left late hurries; one that left early does not
        else ft.u += dt / K.settle;
        if (ft.u >= 1) { ft.u = 1; ft.sw = false; ft.x = to; ft.lift = 0; }
        // (The foot snaps up early in the swing and is set down gently: the highest point comes before half way.)
        else { ft.x = lerp(ft.from, to, smooth(ft.u)); ft.lift = lift * (i < 2 ? K.liftF || 1 : 1) * (moving ? 1 : 0.55) * Math.pow(Math.sin(Math.PI * Math.pow(ft.u, 0.8)), 0.8); }
        want = lerp(K.heel, -K.toe, smooth(ft.u * 1.2));        // the foot hangs toes down as it leaves, toes up as it reaches
      } else {
        const local = ((ft.x - ch.x) * ch.facing) / k, behind = (home - local) * dl;
        if (moving) {
          if ((p >= duty && behind > S * 0.1) || behind > S * (duty * 0.5 + 0.2)) { ft.sw = true; ft.u = 0; ft.from = ft.x; }
          else { const ts = p / duty; want = p < duty ? (ts > 0.7 && behind > 0 ? K.heel * smooth((ts - 0.7) / 0.3) : ts < 0.1 ? -K.toe * (1 - ts / 0.1) : 0) : 0; }
        } else if (Math.abs(home - local) > worstD) { worst = i; worstD = Math.abs(home - local); }
      }
      ft.pitch = approach(ft.pitch, want, 26, dt);
    }
    // Standing still, feet left out of place step home one at a time, so the animal squares itself up.
    if (!moving && ground && swinging === 0 && worst >= 0 && this.still > K.settle * 0.4) { const ft = feet[worst]; ft.sw = true; ft.u = 0; ft.from = ft.x; }
    // ---- the body: each end vaults over its planted legs (highest over a foot, lowest as the feet change), or flies
    const hipH = (a, b) => {
      let n = 0, h = 0;
      for (let i = a; i <= b; i++) { const ft = feet[i]; if (!ft.sw) { const d = ((ft.x - ch.x) * ch.facing) / k - this.rest[i]; h +=Math.sqrt(Math.max(this.H * this.H * 0.25, this.H * this.H - d * d * K.vault)); n++; } }
      return n ? h / n : this.H + air * L * Math.sin(Math.PI * clamp((feet[a].u + feet[b].u) / 2, 0, 1));
    };
    const still = moving ? 0 : 1, sit = smooth(Math.min(1, ch.sit * 2)) * still, eating = ch.state === "eat" && still && ground;
    this.up = approach(this.up, eating && K.up && !lie ? 1 : 0, 4, dt);
    this.graze = approach(this.graze, eating && !K.up ? 1 : 0, 4, dt);
    this.air = approach(this.air, ground ? 0 : 1, 14, dt);
    this.fall = approach(this.fall, ground ? 0 : clamp(-ch.vy / (ch.g * 0.12 + 1e-6), 0, 1), 10, dt);   // coming down: the legs reach for the ground
    const up = this.up, low = Math.max(sit, up), seat = this.seat, napUp = K.sleepUp || 0;
    let hb = ground ? hipH(2, 3) : this.H, hf = ground ? hipH(0, 1) : this.H;
    if (g > 0.001) { const mid = (hb + hf) / 2, d = clamp(hf - hb, -this.span * 0.3, this.span * 0.3); hb = mid - d / 2; hf = mid + d / 2; }   // a galloper rocks; it does not rear
    hf = lerp(hf, Math.max(seat, hf * (K.grazeLow || 0.9)), this.graze);                                       // a grazer dips its shoulders to the grass
    hb = lerp(hb, seat, low); hf = lerp(hf, hf * 0.88, sit * (1 - up)); hf = lerp(hf, seat + this.span * Math.sin(K.up || 0), up);
    hb = lerp(hb, seat, lie); hf = lerp(hf, seat + this.span * Math.sin(napUp), lie);
    // Landing: the legs give under the weight and spring back, a little past level, then settle (follow-through).
    if (!ground) this.fallV = ch.vy;
    else if (!this.wasGround && !SNAP) this.give.v += clamp(-this.fallV / (ch.g * 0.3 + 1e-6), 0, 1.4) * 5;
    this.wasGround = ground;
    spring2(this.give, 0, 150, dampFor(150, 0.42), dt);
    const give = clamp(this.give.x, -0.25, 0.6) * L;
    // Breathing lifts the shoulders a little with each breath (deeper when panting), so the chest is seen to move.
    const breath = ground ? Math.sin(ch.t * ch.breathRate + ch.seedPhase) * L * 0.012 * (1 + ch.pant) * (1 - g) : 0;
    this.hb = approach(this.hb, hb - give * 0.8, K.ease, dt); this.hf = approach(this.hf, hf - give + breath, K.ease, dt);
    // A hauling animal (the sloth) slides forward in pulses: it hangs back as an arm reaches, then drags up to it.
    // Standing a while, any animal shifts its weight slowly forward and back over its planted feet.
    const idle = !moving && ground && lie < 0.5 ? smooth(clamp((this.still - 1) / 2.5, 0, 1)) : 0;
    this.surge = approach(this.surge, (moving && K.surge ? Math.sin(this.ph * TAU * 2 + 1.2) * K.surge * L : 0) + idle * Math.sin(ch.t * 0.42 + ch.seedPhase * 3) * 0.035 * L * (1 - up), 8, dt);
    // ---- head, tail
    const chew = up * (0.22 + 0.05 * Math.sin(ch.t * 13) + 0.2 * Math.max(0, Math.sin(ch.t * 1.7 + ch.seedPhase)));
    const sniffing = (ch.sniff > 0 ? (0.55 + 0.12 * Math.sin(ch.t * 16)) * (1 - up) : 0) + this.graze * this.grazeRot;
    const stride = moving ? Math.sin((this.ph - K.lag) * TAU * 2 + 0.5) * K.nod * (1 - g) + K.headLow * sp + air * 0.5 * Math.sin(this.ph * TAU + 1) : 0;
    // (Each kind has its own neck: a sloth's head turns slowly and drifts, a guinea pig's darts. A head tilt or a
    // quick twitch now and then, and the head dips a little as the legs give on landing.)
    if (ch.flick) this.head.v += ch.flick * 2.4 * Math.sqrt(this.hk / 90);
    spring2(this.head, stride + ch.look * 0.3 + lie * (0.42 + napUp * 0.6) + ch.nod + sniffing + chew + Math.sin(ch.t * 0.8 + ch.seedPhase) * 0.05 + ch.tilt + this.give.x * 0.12, this.hk, this.hd, dt);
    this.wag = Math.max(0, this.wag - dt);
    // A swish eases out as it ends, rather than stopping dead.
    spring(this.tail, 0.12 - 0.3 * sp + (moving ? Math.sin(this.ph * TAU + 0.8) * 0.09 : 0) + ch.wind * 0.3 + (this.wag > 0 ? Math.sin(ch.t * 14) * 0.4 * Math.min(1, this.wag * 2.5) : Math.sin(ch.t * 1.3 + ch.seedPhase) * 0.07) - lie * 0.3 + up * 0.5 - this.give.x * 0.4, 60, 9, dt);
    this.ta[0] = this.tail.x - (K.droop || 0.5);
    // Each part of the tail follows the one before on a spring of its own, looser toward the tip: a swish rolls
    // down the tail as a wave and the tip overshoots and swings back (overlapping action).
    const ta = this.ta, tv = this.tv;
    for (let i = 1; i < ta.length; i++) {
      const to = ta[i - 1] + 0.14;
      if (SNAP || !Number.isFinite(ta[i] + tv[i])) { ta[i] = to; tv[i] = 0; continue; }
      const kk = 170 - i * 28; tv[i] += ((to - ta[i]) * kk - tv[i] * dampFor(kk, 0.5)) * dt; ta[i] = clamp(ta[i] + tv[i] * dt, to - 1.2, to + 1.2);
    }
    this.top = (this.hb + this.hf) / 2 + this.bh * 0.62 + this.P.head[3] * 0.5 * (1 - lie * 0.6) + up * this.span * 0.25;
  }
  frame() {
    const breathe = 1 + Math.sin(this.ch.t * this.ch.breathRate + this.ch.seedPhase) * 0.032 * (1 + this.ch.pant) + voiceOf(this.ch).sac * 0.07;   // (a bellow heaves the chest: voice.js)
    const rot = -Math.asin(clamp((this.hf - this.hb) / this.span, -0.92, 0.92));
    // The hips stay over their place on the ground however far the body tips up.
    return { rot, cx: -(this.span / 2) * (1 - Math.cos(rot)) + this.surge, cy: -((this.hb + this.hf) / 2 + this.bh * this.K.hip) - this.bob, breathe };
  }
  at(f, lx, ly) { const c = Math.cos(f.rot), s = Math.sin(f.rot); return { x: f.cx + lx * c - ly * s, y: f.cy + lx * s + ly * c }; }
  // Where the neck joins the head and how the head is turned: the head stays nearly level as the body pitches.
  headPose(f) {
    const lie = this.lie, n = this.at(f, this.bw * this.nx, -this.bh * lerp(this.ny, 0.24, lie));
    n.y += lie * this.bh * 0.16 + this.graze * this.grazeDrop * this.bh; n.rot = f.rot * 0.3 + this.head.x; return n;
  }
  // The top of the skull, turned and lowered exactly as the head picture is drawn, so a hat stays on while the
  // animal eats, sits, looks round or sleeps.
  headAnchor() {
    const n = this.headPose(this.frame()), a = n.rot, hw = this.P.head[2] * this.hs, hh = this.P.head[3] * this.hs;
    const crown = this.ch.rig.crown || QUAD_CROWN[this.ch.id] || [0.48, 0.12];
    const ox = (crown[0] - 0.34) * hw, oy = (crown[1] - 0.7) * hh, c = Math.cos(a), s = Math.sin(a);
    return { x: n.x + ox * c - oy * s, y: n.y + ox * s + oy * c, rot: a };
  }
  // Where a paw goes when the animal sits up to eat: the near one holds the food at the mouth, the far one steadies it.
  paw(hp, farS) {
    const hw = this.P.head[2], hh = this.P.head[3], c = Math.cos(hp.rot), s = Math.sin(hp.rot);
    const lx = hw * (farS ? 0.58 : 0.52), ly = hh * (farS ? 0.44 : 0.3) + hh * 0.05 * Math.sin(this.ch.t * 1.7 + this.ch.seedPhase);
    return { x: hp.x + lx * c - ly * s, y: hp.y + lx * s + ly * c };
  }
  // One leg: a thigh, a shank and a foot cut from the leg picture, turning at the hip, the knee and the ankle.
  leg(ctx, f, hp, i) {
    const P = this.P, K = this.K, ch = this.ch, front = i < 2, farS = i & 1;
    const name = front ? (farS && P.frontFar ? "frontFar" : "front") : farS && P.backFar ? "backFar" : "back", r = P[name];
    if (!r || !ch.partsPic.ok) return;
    const ls = this.ls, L = this.L, g = quadLegShape(ch.partsPic, r, 1 - (L / ls) / r[3]), ft = this.feet[i];
    const a = (r[3] - g.ankY) * ls, tl = g.toe * ls, len = (g.t + g.s) * ls, depth = farS ? -L * 0.04 : 0;   // the far feet stand a little higher up the picture
    const hip = this.at(f, this.hipX[i], this.bh * K.hip); hip.y += depth;
    // On the ground the foot rolls: flat, then up on its toes to push off; toes up to reach, landing on the heel.
    let th = ft.pitch, c = Math.cos(th), s = Math.sin(th);
    const fx = ((ft.x - ch.x) * ch.facing) / ch.k, gy = depth - ft.lift;
    let ax = th > 0 ? fx + tl - tl * c + a * s : fx + a * s, ay = th > 0 ? gy - tl * s - a * c : gy - a * c;
    const mix = (w, x, y, t2) => { ax = lerp(ax, x, w); ay = lerp(ay, y, w); th = lerp(th, t2, w); };
    const lie = this.lie, up = this.up, sit = smooth(Math.min(1, ch.sit * 2)) * (Math.abs(ch.vx) > ch.pace * 0.05 ? 0 : 1);
    if (!front && sit > 0.01) mix(sit * (1 - up), hip.x + L * 0.34, depth - a, 0);                                  // sitting on its haunches
    if (up > 0.01) {
      if (front) { const p = this.paw(hp, farS); mix(up, p.x, p.y, 0.9); }                                           // paws up to the mouth
      else mix(up, hip.x + len * 0.8, depth - a * 0.8, -1.15);                                                      // back legs stuck out in front, soles showing
    }
    if (lie > 0.01) mix(lie, hip.x + L * (front ? 0.85 : 0.62), depth - a, 0);                                       // tucked forward to sleep
    // In the air: going up, the front legs tuck and the back legs trail from the push; coming down, all four reach
    // down and forward for the ground, so it lands on straight legs and they give (see update).
    if (this.air > 0.01) { const fl = this.fall; mix(this.air, hip.x + L * (front ? lerp(0.36, 0.3, fl) : lerp(-0.4, -0.12, fl)), hip.y + len * (front ? lerp(0.58, 0.95, fl) : lerp(0.72, 0.95, fl)), front ? lerp(-0.45, -0.15, fl) : lerp(0.9, 0.2, fl)); }
    if (i === 2 && ch.scratch > 0 && !ch.airborne) { const w = smooth(Math.min(1, ch.scratch * 3)); mix(w, hip.x + L * 0.55, hip.y + L * (0.2 + 0.06 * Math.sin(ch.t * 26)), 0.4); }
    if (i === 0 && ch.armWave && !ch.airborne) { const aw = stageArm(ch); if (aw) mix(aw.w, hip.x + L * aw.x, hip.y - L * aw.y, -0.6); }   // a slow happy wave of the near arm (stage-tricks.js)
    // A foot nearer its hip than the two bones can fold (a low-slung sloth's foot passes right by its hip) would
    // throw the knee far out of the body: the foot is held just far enough away for the leg to fold.
    { const lo = Math.abs(g.t - g.s) * ls * 1.05 + 1, qx = ax - hip.x, qy = ay - hip.y, qd = Math.hypot(qx, qy); if (qd < lo) { if (qd < 1e-3) ay = hip.y + lo; else { ax = hip.x + (qx / qd) * lo; ay = hip.y + (qy / qd) * lo; } } }
    let kn = reach(hip.x, hip.y, ax, ay, g.t * ls, g.s * ls, front ? K.elbow : K.knee);
    if (kn.jy > depth - g.kr * ls * 0.5) kn = reach(hip.x, hip.y, ax, ay, g.t * ls, g.s * ls, front ? -K.elbow : -K.knee);   // a joint never sinks into the ground: it folds the other way (a mara sitting)
    const img = (farS && (ch.life ? quadFar(ch.partsPic, g.lum > 75) : this.farPicture())) || ch.partsPic.img, w = r[2];
    const aS = Math.atan2(kn.ey - kn.jy, kn.ex - kn.jx) - g.aS, aT = Math.atan2(kn.jy - hip.y, kn.jx - hip.x) - g.aT;
    // A round of the leg's own fur at the knee and at the ankle fills the outside of each bend, so no gap or corner shows.
    quadJoint(ctx, img, r, g.kx, g.kneeY, g.kr, kn.jx, kn.jy, (aS + aT) / 2, ls);
    quadJoint(ctx, img, r, g.ax, g.ankY, g.ar, kn.ex, kn.ey, aS, ls);
    quadPiece(ctx, img, r, 0, w, g.ankY - 1, r[3], g.ax, g.ankY, kn.ex, kn.ey, th, ls);
    quadPiece(ctx, img, r, 0, w, g.kneeY - 1, g.ankY + 1, g.kx, g.kneeY, kn.jx, kn.jy, aS, ls);
    quadPiece(ctx, img, r, 0, w, 0, g.kneeY + 1, g.hx, g.hipY, hip.x, hip.y, aT, ls);
    if (this.dbg) { ctx.fillStyle = farS ? "#0ff" : "#ff0"; for (const q of [[hip.x, hip.y], [kn.jx, kn.jy], [kn.ex, kn.ey], [fx, gy]]) ctx.fillRect(q[0] - 4, q[1] - 4, 8, 8); }
  }
  draw(ctx) {
    const P = this.P, f = this.frame(), ch = this.ch, hp = this.headPose(f), up = this.up;
    if (!this.feet[0].set) return;
    this.leg(ctx, f, hp, 3); this.leg(ctx, f, hp, 1);
    if (ch.rig.tail && P.extra) {
      const t0 = this.at(f, -this.bw * 0.4, this.bh * 0.1),   // the tail grows from the rump, low at the back, and hangs before it lifts
       seg = (P.extra[2] * 0.94) / this.ta.length, pts = [[t0.x, t0.y]];
      for (const a of this.ta) { const p = pts[pts.length - 1]; pts.push([p[0] - Math.cos(a + f.rot) * seg, Math.min(-P.extra[3] * 0.3, p[1] - Math.sin(a + f.rot) * seg)]); }
      this.bent(ctx, "extra", pts, { cap: 0.06, across: true });
    }
    ctx.save(); ctx.translate(f.cx, f.cy); ctx.rotate(f.rot); ctx.scale(1, f.breathe); this.part(ctx, "body", this.bw / 2, this.bh / 2); ctx.restore();
    this.leg(ctx, f, hp, 2);
    const food = !ch.rig.tail && P.extra, held = up > 0.5;
    if (!held) this.leg(ctx, f, hp, 0);
    // A grazer's food lies on the ground under its nose.
    if (food && this.graze > 0.02) { ctx.save(); ctx.globalAlpha *= clamp(this.graze * 1.5, 0, 1); this.put(ctx, "extra", hp.x + (Math.cos(hp.rot) * 0.6 + Math.sin(hp.rot) * 0.1) * P.head[2], 0, 0, P.extra[2] / 2, P.extra[3], 0.6, 0.6); ctx.restore(); }
    this.put(ctx, this.eyesShut() && P.headShut ? "headShut" : "head", hp.x, hp.y, hp.rot, P.head[2] * 0.34, P.head[3] * 0.7, this.hs, this.hs);
    quadMouth(ctx, this, hp);   // calling: the mouth opens with the sound (voice.js)
    // Sitting up to eat: the food is held to the mouth, the near paw in front of it.
    if (held) {
      if (food) { const p = this.paw(hp, 0); ctx.save(); ctx.globalAlpha *= clamp(up * 2 - 1, 0, 1); this.put(ctx, "extra", p.x, p.y, hp.rot - 0.55, P.extra[2] * 0.5, P.extra[3] * 0.72, 0.62, 0.62); ctx.restore(); }
      this.leg(ctx, f, hp, 0);
    }
  }
}

// ---- frogs: a real hop (crouch, the legs unfold hip, knee, ankle; the hands land first; the legs fold back under),
// a slow diagonal walk for the stream toads, hand-over-hand creeping for the leaf frogs, and a throat that never stops.
// How each kind of frog moves on the ground. Lengths are shares of the body picture's width (stride), the thigh
// (rise: how high the body is carried when walking) or the arm (hand: how high a stepping hand lifts).
//   off: when in the walk cycle each limb lifts: near hand, far hand, near foot, far foot. duty: share of the cycle a foot is down.
const FROG_HOP = { duty: 0.7, off: [0.42, 0.92, 0, 0.5], stride: 0.5, rise: 0.2, hand: 0.14, sway: 0, wave: 0, pump: 2.4 };
const FROG_TOAD = { duty: 0.68, off: [0.42, 0.92, 0, 0.5], stride: 0.85, rise: 0.7, hand: 0.22, sway: 0.3, wave: 0, pump: 2.9 };   // diagonal pairs nearly together
const FROG_WAVER = Object.assign({}, FROG_TOAD, { wave: 1 });                                                                      // the golden frog signals with a hand
const FROG_CREEP = { duty: 0.8, off: [0.3, 0.8, 0, 0.5], stride: 0.8, rise: 0.62, hand: 0.42, sway: 1, wave: 0, pump: 1.7 };       // one limb at a time, reaching far
function frogStyle(ch) {
  if (ch.move === "hop") return FROG_HOP;
  if (ch.id === "golden") return FROG_WAVER;
  if (/leaf|bluesided/.test(ch.id)) return FROG_CREEP;
  return FROG_TOAD;
}
class FrogBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P, m = this.m = ch.rig.limb != null ? ch.rig.limb : ch.move === "hop" ? 0.55 : 0.64;   // the part sheets draw the limbs much too big for the body
    this.bw = P.body[2]; this.bh = P.body[3];
    this.lt = P.thigh[3] * 0.8 * m; this.ls = P.shin[3] * 0.8 * m; this.la = P.arm[3] * 0.84 * m;
    const fm = this.fm = ch.move === "hop" ? m : m * 0.78;             // a walker's feet are smaller than a leaper's
    this.lf = P.foot[2] * 0.86 * fm; this.footH = P.foot[3] * fm;
    this.kneeR = P.thigh[2] * m * 0.36; this.reachL = this.lt + this.ls;                                    // hip to ankle with a straight leg
    this.sitH = this.lt * 0.3 + this.footH * 0.7;                       // hip height when sitting folded
    this.st = frogStyle(ch); this.hopper = ch.move === "hop";
    this.rest = [this.bw * 0.34, this.bw * 0.43, -this.bw * 0.24, -this.bw * 0.18];   // hands, then ankles, forward of the body
    this.ft = null; this.ph = ch.rand(); this.walk = 0; this.faced = ch.facing;
    this.sit = ch.rig.sit != null ? ch.rig.sit : 0; this.pitch = { x: this.sit, v: 0 };
    this.hip = this.sitH; this.fwd = 0; this.wasAir = false; this.airT = 0; this.land = 0; this.power = 1; this.fp = 0;
    this.legs = [0, 1].map(() => ({ held: false, fly: 0, ox: 0, oy: 0, fa: 0, hx: 0, hy: 0, kx: 0, ky: 0, ax: 0, ay: 0, rot: 0, flip: 1 }));
    this.arms = [0, 1].map(() => ({ off: false, fly: 0, ox: 0, oy: 0, sx: 0, sy: 0, ex: 0, ey: 0, hx: 0, hy: 0 }));
    this.waveA = 0; this.swallow = 0; this.nod0 = 0; this.ready = false;
    this.strA = 0; this.hand = { x: 0, y: 0 };   // eased: a leg stretch or a lifted hand that is cut short (setting off, a new act) is drawn back in, not snapped
    this.settle = { x: 0, v: 0 };   // landing: the body sinks onto its folded legs, rises a little past rest and settles
    this.natural = this.bh * 0.95 + this.sitH; this.fit = 0.66;
  }
  eyesShut() { return super.eyesShut() || (this.swallow > 0 && this.swallow < 0.3); }   // a frog shuts its eyes to swallow: they sink in and push the food down
  plant() {
    const ch = this.ch; if (!this.ft) this.ft = this.rest.map(() => ({ x: 0, lift: 0, u: 1, from: 0, walk: false }));
    for (let i = 0; i < 4; i++) { const o = this.ft[i]; o.x = ch.x + ch.facing * this.rest[i] * ch.k; o.lift = 0; o.u = 1; }
  }
  // Walking: each hand and foot stays where it was put while the body travels over it, then lifts and swings
  // forward when its turn in the cycle comes. Standing still, a limb left out of place steps back under the body.
  gait(dt, moving) {
    const ch = this.ch, st = this.st, k = ch.k, S = st.stride * this.bw * k, dir = Math.sign(ch.vx) || ch.facing;
    const d = moving ? (Math.abs(ch.vx) * dt) / S : 0, ph0 = this.ph; this.ph += d;
    let busy = 0; for (let i = 0; i < 4; i++) if (this.ft[i].u < 1) busy++;
    for (let i = 0; i < 4; i++) {
      const o = this.ft[i], home = ch.x + ch.facing * this.rest[i] * k, high = i < 2 ? st.hand * this.la : this.lt * 0.3;
      if (o.u < 1) {
        o.u = Math.min(1, o.u + Math.max(o.walk ? d / (1 - st.duty) : 0, dt / (o.walk && moving ? 2 : 0.24)));
        o.x = lerp(o.from, home + (moving ? dir * S * st.duty * 0.5 : 0), smooth(o.u));
        o.lift = o.u >= 1 ? 0 : Math.sin(Math.PI * o.u) * high * (o.walk ? 1 : 0.5);
      } else {
        const behind = (home - o.x) * dir;
        if (moving && (Math.floor(this.ph - st.off[i]) > Math.floor(ph0 - st.off[i]) || behind > S * (st.duty * 0.5 + 0.14))) { o.from = o.x; o.u = 0; o.walk = true; }
        else if (!moving && Math.abs(home - o.x) > S * 0.1 && busy === 0) { o.from = o.x; o.u = 0; o.walk = false; busy = 1; }
      }
    }
  }
  update(dt) {
    const ch = this.ch, st = this.st, k = ch.k, air = ch.airborne, L = this.reachL, la = this.la, bw = this.bw, bh = this.bh, gy = ch.y / k;
    if (!this.ft || SNAP || ch.facing !== this.faced) { this.plant(); this.faced = ch.facing; }
    if (air && !this.wasAir) { this.airT = 0; this.legs[0].held = this.legs[1].held = true; this.power = clamp(Math.hypot(ch.vx, ch.vy) / (ch.size * 2.6), 0.25, 1); }
    if (!air && this.wasAir) { this.plant(); this.land = 1; this.legs[0].held = this.legs[1].held = false; if (!SNAP) this.settle.v += 5 + 4 * this.power; }
    spring2(this.settle, 0, 170, dampFor(170, 0.4), dt);
    this.wasAir = air; this.land = Math.max(0, this.land - dt * 3.2);
    if (air) this.airT += dt;
    const moving = !air && Math.abs(ch.vx) > ch.pace * 0.06;
    if (!air) this.gait(dt, moving);
    this.walk = approach(this.walk, moving ? 1 : 0, 6, dt);
    if (!this.hopper) { this.rest[2] = -bw * (0.27 - 0.03 * this.walk); this.rest[3] = this.rest[2] + bw * 0.06; }   // a walker's feet step out behind it; it draws them in to sit
    const w = this.walk, push = air ? 0 : ch.launch, eating = ch.state === "eat" && !air, special = ch.state === "special" && !air;
    // How far through the leap it is (0 at take-off, 1 at touch-down), from the arc it is on.
    let fp = 0; if (air) { const tl = (ch.vy + Math.sqrt(ch.vy * ch.vy + 2 * ch.g * Math.max(0, ch.y))) / ch.g; fp = this.airT / (this.airT + tl + 1e-6); }
    this.fp = fp;
    // Swallowing: a moment after each lunge the eyes shut and the head dips.
    if (eating && ch.nod > 0.4 && this.nod0 <= 0.4) this.swallow = 0.62;
    this.nod0 = ch.nod; this.swallow = Math.max(0, this.swallow - dt);
    const gulpDip = this.swallow > 0 && this.swallow < 0.3 ? Math.sin(Math.PI * this.swallow / 0.3) : 0, lunge = eating ? clamp(ch.nod * 1.6, 0, 1) : 0;
    // Hips: folded low when sitting, carried high to walk, thrown up and forward over the planted feet to leap.
    const squash = Math.sin(Math.PI * Math.min(1, this.land * 1.2)), beat = Math.sin(this.ph * TAU * 2);
    const ground = this.sitH * (1 - 0.3 * ch.crouch - 0.36 * ch.asleep - 0.4 * squash - 0.3 * clamp(this.settle.x, -0.4, 0.8)) + w * this.lt * (st.rise + 0.05 * beat);
    this.hip = approach(this.hip, air ? L * 0.5 : lerp(ground, L * 0.62, push), air ? 7 : push > 0 ? 40 : this.land > 0 ? 13 : 16, dt);
    this.fwd = approach(this.fwd, air ? 0 : push * L * 0.75 + lunge * bw * 0.2 + w * st.sway * bw * 0.035 * Math.sin(this.ph * TAU * 2 + 1), air ? 5 : push > 0 ? 40 : 18, dt);
    // Pitch: nose up to leap, along the arc in the air, nose down to land on the hands; level when walking so the hands still reach.
    // (A frog turns its whole body to look: a slow tilt now and then, and the nose dips as it lands and comes up again.)
    let pitch = this.sit + ch.asleep * 0.22 + gulpDip * 0.07 + ch.tilt * 0.3 + clamp(this.settle.x, -0.4, 0.8) * 0.08;
    if (air) pitch = this.sit + clamp(-Math.atan2(ch.vy, Math.abs(ch.vx) + ch.size * 0.5) * 0.62 + 0.14, -0.24, 0.42);
    else if (push > 0) pitch = this.sit - 0.16 * push;
    else pitch += w * (clamp(Math.asin(clamp((this.hip + bh * 0.08 - la * 0.84) / (bw * 0.5), -0.2, 0.6)), 0, 0.34) + 0.025 * Math.sin(this.ph * TAU * 2 + 2.2)) - 0.1 * ch.crouch + lunge * 0.1;
    if (ch.flick) this.pitch.v += ch.flick * 0.9;
    spring(this.pitch, pitch + ch.nod * 0.5, 120, 14, dt);
    this.top = this.hip + bh;
    const f = this.frame();
    // ---- hind legs
    // (a leap on the spot has nothing to trail behind: the legs hang below and fold; they do not kick up over the back)
    const th = clamp(Math.atan2(ch.vy, Math.abs(ch.vx) + ch.size * 0.4), lerp(0.85, -0.45, clamp(Math.abs(ch.vx) / (ch.size * 1.5), 0, 1)), 1.15), ext = L * lerp(0.6, 0.985, this.power);
    const fold = air ? smooth((fp - 0.5) / 0.5) * 0.8 : 1, R = L * 0.975, toeR = this.lf * 0.9;
    for (let j = 0; j < 2; j++) {
      const lg = this.legs[j], o = this.ft[2 + j], hp = this.at(f, -bw * 0.3, bh * 0.3); if (j) { hp.x += bw * 0.06; hp.y -= bh * 0.03; }
      let ax = ((o.x - ch.x) * ch.facing) / k, ay = gy - this.footH * 0.3 - o.lift, rot = o.u < 1 ? Math.asin(Math.min(1, o.lift / (this.lf * 0.9))) * (1 - 1.5 * smooth((o.u - 0.25) / 0.6)) : 0, flip = 1, over = false;
      if (j === 1) this.strA = approach(this.strA, ch.stretch > 0 && !air && !(st.wave && special) ? Math.sin(Math.PI * Math.min(1, ch.stretch / 0.9)) : 0, air ? 60 : 24, dt);
      if (j === 1 && this.strA > 0.002) {   // stretching a leg out behind: it slides back and the foot turns over
        const a = this.strA; ax -= L * 0.8 * a; ay -= this.footH * 0.35 * a; flip = 1 - 2 * smooth(a * 1.4);
      }
      // A planted foot whose leg is at full stretch comes up onto its toes: the heel lifts and the foot turns about the toes.
      if (flip === 1 && Math.hypot(ax - hp.x, ay - hp.y) > R) {
        const tx = ax + toeR, D = Math.hypot(hp.x - tx, hp.y - ay), c = (D * D + toeR * toeR - R * R) / (2 * D * toeR);
        if (c >= 1) over = true;
        const b = Math.acos(clamp(c, -1, 1)), to = Math.atan2(hp.y - ay, hp.x - tx), a1 = to - b;   // from the toes: up and back toward the hip
        ax = tx + Math.cos(a1) * toeR; ay = ay + Math.sin(a1) * toeR; rot = a1 + Math.PI;
      }
      if (air && lg.held && (over || this.airT > 0.12)) { lg.held = false; lg.ox = ax - hp.x; lg.oy = ay - hp.y; lg.fa = rot; }   // the toes leave the ground
      if (!lg.held) {
        // In the air the legs trail straight out behind, then fold forward under the body, ready to land.
        const rate = 26 - j * 6;
        lg.ox = approach(lg.ox, lerp(-Math.cos(th) * ext, -0.1 * L, fold), rate, dt); lg.oy = approach(lg.oy, lerp(Math.sin(th) * ext, 0.4 * L, fold), rate, dt);
        lg.fa = approach(lg.fa, lerp(Math.PI - th, 0, fold), rate, dt);
      }
      lg.fly = approach(lg.fly, air && !lg.held ? 1 : 0, air ? 60 : 14, dt);
      if (lg.fly > 0.002) { ax = lerp(ax, hp.x + lg.ox, lg.fly); ay = Math.min(lerp(ay, hp.y + lg.oy, lg.fly), gy - this.footH * 0.3); rot = lerp(rot, lg.fa, lg.fly); }
      if (rot > 0 && rot < Math.PI) {   // the toes never go into the ground, however the foot is turned
        const lim = Math.asin(clamp((gy - ay) / (this.lf * 1.08), 0, 1)); rot = rot < Math.PI / 2 ? Math.min(rot, lim) : Math.max(rot, Math.PI - lim);
      }
      const kn = reach(hp.x, hp.y, ax, ay, this.lt, this.ls, -1);
      // A frog's legs splay out sideways, so seen from the side the knee does not sit where two flat bones would put it:
      // folded or walking, the thigh lies forward along the flank and swings back as the foot is left behind. Only a
      // leg near full stretch (leaping, trailing, stretching) is a plain two-bone reach.
      let kx = kn.jx, ky = kn.jy;
      const g = (1 - lg.fly) * (1 - push) * (1 - smooth((Math.hypot(kn.ex - hp.x, kn.ey - hp.y) / L - 0.72) / 0.2));
      if (g > 0.002) {
        const drop = (gy - hp.y) * (0.12 + 0.22 * w), s = clamp((hp.x + bw * 0.12 - kn.ex) / (bw * 0.6), 0, 1), run = Math.sqrt(Math.max(0, this.lt * this.lt * 0.85 - drop * drop));
        kx = lerp(kx, hp.x + lerp(1, -0.3, s) * run, g); ky = lerp(ky, hp.y + drop, g);
      }
      lg.hx = hp.x; lg.hy = hp.y; lg.kx = kx; lg.ky = Math.min(ky, gy - this.kneeR);   // a folded knee rests on the ground, not in it
      lg.ax = kn.ex; lg.ay = kn.ey; lg.rot = rot; lg.flip = flip;
    }
    // ---- arms
    const waving = st.wave && ((ch.reachT > 0 && !eating) || (special && ch.stateT > 0.25 && ch.stateT < 2.3));
    this.waveA = approach(this.waveA, waving ? 1 : 0, waving ? 9 : 7, dt);
    const reachQ = smooth((fp - 0.3) / 0.4), lifted = air || push > 0.3;
    for (let j = 0; j < 2; j++) {
      const ar = this.arms[j], o = this.ft[j], sh = this.at(f, bw * 0.2, bh * 0.22); if (j) sh.x += bw * 0.07;
      let hx = ((o.x - ch.x) * ch.facing) / k, hy = gy - la * 0.03 - o.lift; const hx0 = hx, hy0 = hy;
      if (j === 0 && !air) {
        if (this.waveA > 0.002) {            // the semaphore: the hand comes up and circles in the air
          const a = ch.t * 8.5; hx = lerp(hx, sh.x + la * (0.62 + 0.2 * Math.cos(a)), this.waveA); hy = lerp(hy, sh.y - la * (0.2 + 0.3 * Math.sin(a)), this.waveA);
        } else if (ch.reachT > 0) {
          const a = Math.sin(Math.PI * Math.min(1, ch.reachT / (eating ? 0.5 : 0.8)));
          if (eating) { const mo = this.at(f, bw * 0.45, bh * 0.02); hx = lerp(hx, mo.x, a); hy = lerp(hy, mo.y, a); }   // a hand to the mouth, pushing the food in
          else { hx += la * 0.5 * a; hy -= la * 0.7 * a; }                                                             // lifting a hand
        }
      }
      if (j === 0) { const e = this.hand; e.x = approach(e.x, hx - hx0, 30, dt); e.y = approach(e.y, hy - hy0, 30, dt); hx = hx0 + e.x; hy = hy0 + e.y; }
      // Leaping: the hands leave first and tuck back along the chest, then reach forward and down to land on.
      if (lifted && !ar.off) { ar.ox = hx - sh.x; ar.oy = hy - sh.y; }
      ar.off = lifted;
      if (lifted || ar.fly > 0.002) {
        const rate = 24 - j * 5;
        if (lifted) { ar.ox = approach(ar.ox, lerp(-0.34 * la, 0.6 * la, reachQ), rate, dt); ar.oy = approach(ar.oy, lerp(0.68 * la, 0.74 * la, reachQ), rate, dt); }
        ar.fly = approach(ar.fly, lifted ? 1 : 0, lifted ? 40 : 20, dt);
        hx = lerp(hx, sh.x + ar.ox, ar.fly); hy = Math.min(lerp(hy, sh.y + ar.oy, ar.fly), gy - la * 0.03);
      }
      const el = reach(sh.x, sh.y, hx, hy, la * 0.52, la * 0.52, 1);
      ar.sx = sh.x; ar.sy = sh.y; ar.ex = el.jx; ar.ey = el.jy; ar.hx = el.ex; ar.hy = el.ey;
    }
    this.ready = true;
  }
  frame() {
    const rot = this.pitch.x, hipL = { x: -this.bw * 0.3, y: this.bh * 0.3 }, c = Math.cos(rot), s = Math.sin(rot);
    return { rot, cx: -(hipL.x * c - hipL.y * s) - this.bw * 0.2 + this.fwd, cy: -this.hip - (hipL.x * s + hipL.y * c) };
  }
  at(f, lx, ly) { const c = Math.cos(f.rot), s = Math.sin(f.rot); return { x: f.cx + lx * c - ly * s, y: f.cy + lx * s + ly * c }; }
  headAnchor() { const f = this.frame(), p = this.at(f, this.bw * 0.3, -this.bh * 0.5); return { x: p.x, y: p.y, rot: f.rot * 0.6 }; }
  // One straight part stretched between two points (a thigh, a shin).
  bone(ctx, name, ax, ay, bx, by, base) {
    const r = this.P[name] || this.P[base], m = this.m, len = Math.hypot(bx - ax, by - ay);
    ctx.save(); ctx.translate(ax, ay); ctx.rotate(Math.atan2(by - ay, bx - ax) - Math.PI / 2); ctx.scale(m, len / (r[3] * 0.8));
    this.part(ctx, this.P[name] ? name : base, r[2] / 2, r[3] * 0.1); ctx.restore();
  }
  drawLeg(ctx, j, sfx) {
    const P = this.P, lg = this.legs[j], m = this.fm;
    this.put(ctx, P["foot" + sfx] ? "foot" + sfx : "foot", lg.ax, lg.ay, lg.rot, P.foot[2] * 0.07, P.foot[3] * 0.5, m * lg.flip, m);
    this.bone(ctx, "shin" + sfx, lg.kx, lg.ky, lg.ax, lg.ay, "shin");
    this.bone(ctx, "thigh" + sfx, lg.hx, lg.hy, lg.kx, lg.ky, "thigh");
  }
  drawArm(ctx, j, sfx) {
    const P = this.P, ar = this.arms[j];
    this.bent(ctx, P["arm" + sfx] ? "arm" + sfx : "arm", [[ar.sx, ar.sy], [ar.ex, ar.ey], [ar.hx, ar.hy]], { cap: 0.08, wide: this.m });
  }
  draw(ctx) {
    if (!this.ready) return;
    const P = this.P, f = this.frame(), ch = this.ch, air = ch.airborne, name = this.eyesShut() && P.bodyShut ? "bodyShut" : "body", r = P[name];
    this.drawLeg(ctx, 1, "Far"); this.drawArm(ctx, 1, "Far");
    // The flanks breathe slowly; the throat never stops: a quick shallow flutter, deep when it gulps or swallows.
    const flank = 1 + Math.sin(ch.t * (ch.asleep > 0.5 ? 1.6 : 3.1) + ch.seedPhase) * 0.014 * (air ? 0 : 1);
    const deep = Math.min(1, ch.gulp) + (this.swallow > 0 && this.swallow < 0.3 ? 1 : 0);
    const throat = air ? 0 : voiceOf(ch).sac * 0.45 + (0.5 + 0.5 * Math.sin(ch.t * TAU * this.st.pump * (deep > 0 ? 0.6 : 1) + ch.seedPhase)) * (0.1 + 0.16 * Math.min(1, deep)) * (1 - 0.7 * ch.asleep);
    ctx.save(); ctx.translate(f.cx, f.cy); ctx.rotate(f.rot); ctx.scale(1, flank * (1 - 0.08 * ch.asleep));
    frogSac(ctx, this, r);   // calling: the vocal sac swells out under the chin, mouth shut (voice.js)
    this.part(ctx, name, this.bw / 2, this.bh / 2);
    if (throat > 0.004 && r && ch.partsPic.ok) {   // the skin under the jaw, drawn again a little deeper, hung from the mouth line
      const x0 = 0.52, x1 = 0.92, y0 = 0.42, y1 = 0.76, sh = r[3] * (y1 - y0);
      ctx.drawImage(ch.partsPic.img, r[0] + r[2] * x0, r[1] + r[3] * y0, r[2] * (x1 - x0), sh, r[2] * (x0 - 0.5), r[3] * (y0 - 0.5), r[2] * (x1 - x0), sh * (1 + throat));
    }
    ctx.restore();
    this.drawArm(ctx, 0, ""); this.drawLeg(ctx, 0, "");
  }
}

// ---- bats and birds: flapping wings, real flight, and a bird's walk and hop on the ground
const CROWN = { sihek: [0.4, 0.07], alala: [0.66, 0.08] };
// How each kind of flyer moves, from what is known of the real animals.
//   hz: wingbeats a second at full effort (cruising is about three quarters of it)
//   up, dn: how far the wing rises above and falls below level (radians); fwd: how far forward it sweeps at the bottom
//   (the wing pictures lean back by themselves, so this is more than it looks)
//   D: share of the beat spent on the downstroke (under half: the power stroke is quick, the recovery slower);
//   glide: holds its wings out and glides on the way down, between bursts of beats; fold: how far the wrist folds on the upstroke; lag: how far the
//   outer wing trails the inner wing (share of a beat); bob, rock: how much the body lifts and pitches with each beat
//   gait: how a bird goes on the ground; perch: how upright it sits (radians, nose up is negative)
const FLYER_KIND = {
  alala: { hz: 4.6, up: 1.15, dn: 0.85, fwd: 0.7, D: 0.44, glide: 1, fold: 0.6, lag: 0.09, bob: 0.1, rock: 0.07, gait: "walk", perch: 0 },      // a crow: deep, deliberate beats; walks, hops when it hurries
  sihek: { hz: 9, up: 0.8, dn: 0.55, fwd: 0.8, D: 0.45, fold: 0.45, lag: 0.07, bob: 0.045, rock: 0.03, gait: "hop", perch: -0.2 },     // a kingfisher: fast shallow beats; sits upright, only hops
  fox: { hz: 3.6, up: 1.0, dn: 1.05, fwd: 1.35, D: 0.46, fold: 0.75, lag: 0.11, bob: 0.13, rock: 0.1 },                               // a flying fox: slow deep beats that reach far forward
  tiny: { hz: 11, up: 0.95, dn: 0.9, fwd: 1.2, D: 0.47, fold: 0.6, lag: 0.1, bob: 0.07, rock: 0.06, flutter: 1 },                    // a tiny bat: a fast flutter, never quite steady
};
// Where the wing is in its beat. u: how far through the beat (0 = top, wings up). Fills o.e (1 = fully up, -1 = fully
// down) and o.fold (0 on the downstroke, rising to 1 in the middle of the upstroke).
function flyerStroke(u, D, o) {
  u -= Math.floor(u);
  if (u < D) { o.e = Math.cos(Math.PI * u / D); o.fold = 0; }
  else { const v = (u - D) / (1 - D); o.e = -Math.cos(Math.PI * v); o.fold = Math.sin(Math.PI * v); }
  return o;
}
class FlyerBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P;
    this.bat = ch.rig.plan === "bat";
    this.K = FLYER_KIND[this.bat ? (/flyingfox|spectacled/.test(ch.id) ? "fox" : "tiny") : ch.id === "sihek" ? "sihek" : "alala"];
    this.bw = P.body[2]; this.bh = P.body[3]; this.ws = P.wing[3]; this.wingScale = ch.rig.wingScale || Math.min(ch.rig.plan === "bat" ? 1.4 : 0.98, (1.25 * this.bw) / this.ws);
    this.flap = ch.rand() * TAU; this.open = 0; this.pitch = { x: 0, v: 0 }; this.tail = { x: 0, v: 0 }; this.sway = { x: 0, v: 0 };
    this.legL = P.leg ? P.leg[3] * 0.85 : this.bh * 0.5;
    this.natural = this.bat ? this.bw * 1.05 + this.legL * 0.6 : this.bh + this.legL; this.fit = this.bat ? 0.78 : 0.62;
    this.perch = this.bat ? 1 : 0;
    // Legs: down on the ground, tucked up in flight, and let down again on the way in to land (before touching).
    this.gear = 1; this.reach = 0;
    // Where the top of the head is in the body picture (share of its width and height): the beak makes the
    // picture much wider than the head, so the middle of the picture is not the head.
    this.crown = ch.rig.crown || CROWN[ch.id] || [0.6, 0.06];
    // A bird's legs: hip height standing straight, the two bones (thigh and shank), and the two feet, each planted
    // at a place on the ground (x, in scene pixels) until it steps or hops on.
    this.hipH = this.legL + this.bh * 0.2; this.boneA = this.hipH * 0.47; this.boneB = this.hipH * 0.6;
    this.feet = this.bat ? null : [{ x: 0, u: 1, from: 0, to: 0, lift: 0, rest: -this.bw * 0.04 }, { x: 0, u: 1, from: 0, to: 0, lift: 0, rest: this.bw * 0.06 }];
    this.next = 0; this.still = 0; this.hopping = false; this.hopY = 0;
    this.hip = this.hipH * 0.93; this.sink = { x: 0, v: 0 }; this.lurch = { x: 0, v: 0 }; this.bobS = { x: 0, v: 0 };
    this.wasAir = false; this.airT = 0; this.push = 0; this.plantX = 0; this.alt = 0; this.lagY = 0; this.peckAmt = 0; this.hangS = this.bat ? 1 : 0; this.hang = this.hangS; this.fan = 0; this.effort = 0;
    this.s1 = { e: 1, fold: 0 }; this.s2 = { e: 1, fold: 0 }; this.f = { x: 0, y: 0, rot: 0 }; this.stand = this.legL;
    this.glide = 0; this.puff = { x: 0, v: 0 };   // gliding; feathers fluffed up (cold, a shake, a ruffle)
  }
  // Where foot i is, forward of the body, in body units.
  rel(i) { return ((this.feet[i].x - this.ch.x) * this.ch.facing) / this.ch.k; }
  plantFeet() { for (const ft of this.feet) { ft.x = this.ch.x + this.ch.facing * ft.rest * this.ch.k; ft.u = 1; ft.lift = 0; } this.hopping = false; }
  // Walking and hopping. A walking bird swings one foot at a time while the other stays planted where it was put
  // down; a hopping bird leaves the ground with both feet together. Either way a foot on the ground never slides.
  ground(dt) {
    const ch = this.ch, k = ch.k, feet = this.feet, H = this.hipH, sp = Math.abs(ch.vx) / k, moving = Math.abs(ch.vx) > ch.pace * 0.06, dir = (Math.sign(ch.vx) || ch.facing) * ch.facing;
    if (SNAP || Math.abs(this.rel(0)) > H * 3 || Math.abs(this.rel(1)) > H * 3) this.plantFeet();
    const hops = this.K.gait === "hop" || sp > H * 2.1;                      // a crow walks, and breaks into hops when it hurries
    const S = H * (hops ? 1.25 : 0.68);                                      // step (or hop) length
    const T = hops ? 0.24 : clamp((0.7 * S) / (sp + 1e-6), 0.13, 0.3);       // time a foot spends in the air
    let swinging = false;
    for (const ft of feet) if (ft.u < 1) {
      ft.u = Math.min(1, ft.u + dt / ft.T); ft.x = lerp(ft.from, ft.to, smooth(ft.u)); ft.lift = Math.sin(Math.PI * ft.u) * ft.h; swinging = true;
      if (ft.u >= 1) { ft.lift = 0; if (this.hopping && ft === feet[0]) { this.hopping = false; this.sink.v += 2.2; if (this.tail) this.tail.v -= 5; } }
    }
    this.hopY = this.hopping ? Math.sin(Math.PI * feet[0].u) * H * 0.3 : 0;
    this.still = moving || swinging ? 0 : this.still + dt;
    const go = (ft, toRel, T, h) => { ft.from = ft.x; ft.to = ch.x + ch.facing * toRel * k + ch.vx * T; ft.u = 0; ft.T = T; ft.h = h; };
    if (!swinging) {
      if (hops) {
        // Both feet together: crouch as the body runs on ahead of them, spring, and land ahead.
        const r0 = this.rel(0) - feet[0].rest;
        if ((moving && r0 * dir < -S * 0.22) || (!moving && this.still > 0.2 && Math.abs(r0) > S * 0.12)) {
          for (const ft of feet) go(ft, ft.rest + (moving ? dir * S * 0.3 : 0), T, H * 0.22);
          this.hopping = true; this.pitch.v -= 1.5;
        }
      } else if (moving) {
        // The foot whose turn it is lifts when the other, planted, foot has passed back under the body.
        const ft = feet[this.next], other = feet[this.next ^ 1], back = (this.rel(this.next ^ 1) - other.rest) * dir;
        if (back < -S * 0.5 + 1.25 * sp * T) { go(ft, ft.rest + dir * (S * 0.5 + 0.25 * sp * T), T, H * 0.2); this.next ^= 1; }
      } else if (this.still > 0.3) {
        // Stopped with the feet apart: bring them together, the farther one first.
        const d0 = Math.abs(this.rel(0) - feet[0].rest), d1 = Math.abs(this.rel(1) - feet[1].rest), i = d0 > d1 ? 0 : 1;
        if (Math.max(d0, d1) > S * 0.14) { go(feet[i], feet[i].rest, 0.2, H * 0.1); this.next = i ^ 1; }
      }
    }
    // The body rides highest over a single planted foot and dips when both are down; the head and body thrust
    // forward as a foot swings through and are held back while the bird stands on both.
    let rise = 0, thrust = -1;
    if (!hops) for (const ft of feet) if (ft.u < 1) { rise += ft.lift / (ft.h + 1e-6); thrust = ft.u < 0.4 ? lerp(-1, 1, smooth(ft.u / 0.4)) : lerp(1, -1, (ft.u - 0.4) / 0.6); }
    spring(this.bobS, moving || swinging ? rise * H * 0.05 - (hops && !this.hopping && moving ? clamp(-(this.rel(0) - feet[0].rest) * dir / (S * 0.22), 0, 1) * H * 0.1 : 0) : 0, 300, 26, dt);
    spring(this.lurch, moving && !hops ? thrust : 0, 220, 22, dt);
  }
  update(dt) {
    const ch = this.ch, K = this.K, flying = ch.airborne, bat = this.bat, k = ch.k;
    // Leaving the ground or the roost: the beat starts from the top, so the first thing the wings do is push down.
    if (flying && !this.wasAir) { this.flap = 0; this.airT = 0; this.push = bat ? 0 : 1; this.plantX = ch.x; }
    if (!flying && this.wasAir && !bat) { this.plantFeet(); this.sink.v += 3; }                 // touching down: the legs give
    this.wasAir = flying; this.airT = flying ? this.airT + dt : 0;
    const stretchOpen = ch.wingStretch > 0 ? (bat ? 0.28 : 0.85) * Math.sin(Math.PI * Math.min(1, ch.wingStretch / 0.9)) : 0;
    this.open = approach(this.open, flying ? 1 : stretchOpen, flying ? 14 : 9, dt);
    const effort = flying ? clamp(0.55 + ch.vy / (ch.pace * 0.8) + Math.abs(Number.isFinite(ch.ax) ? ch.ax : 0) * 0.4, 0.25, 1.3) : 0;
    this.effort = approach(Number.isFinite(this.effort) ? this.effort : 0, effort, 6, dt);
    // A big bird coming down glides: the beat slows almost to nothing with the wings held out, then picks up again.
    const gliding = !!K.glide && flying && !ch.landing && this.airT > 0.5 && ch.vy < -ch.pace * 0.15;
    this.glide = approach(this.glide, gliding ? 1 : 0, gliding ? 2.5 : 6, dt);
    this.flap += dt * TAU * K.hz * (0.45 + 0.55 * this.effort) * (1 - 0.8 * this.glide) * (ch.tempo || 1);
    if (!Number.isFinite(this.flap)) this.flap = 0;
    const u = this.flap / TAU - Math.floor(this.flap / TAU);
    // (Legs come down before touching: also on any low descent, not only once the landing is planned.)
    const down = !flying || ch.landing || (!bat && ch.vy < 0 && ch.y < ch.size * 0.3);
    this.gear = approach(this.gear, down ? 1 : 0, down ? 12 : 5, dt);
    this.reach = approach(this.reach, flying && down ? 1 : 0, 10, dt);     // feet reach forward for the ground
    // In the air the body pitches with the climb, rocks nose-up against each downstroke, and rears back to brake.
    let pitch = 0;
    if (flying) pitch = clamp(-ch.vy / (Math.abs(ch.vx) + ch.pace * 0.6), -0.6, 0.6) * 0.6 - K.rock * Math.cos(TAU * (u - K.D * 0.5)) - (bat ? 0.1 : 0.4 * this.reach);
    if (bat) {
      // Letting go and hanging up again: the body swings between level flight and head-down under the twig.
      // (It lets go and falls head first while the wings open; the first downstroke then swings it level.)
      this.hangS = flying ? Math.min(this.hangS, 1 - smooth((this.airT - 0.07) / 0.4)) : approach(this.hangS, 1, 8, dt);
      this.hang = this.hangS;
      this.fan = approach(this.fan, !flying && ch.pant > 0 && K === FLYER_KIND.fox ? 1 : 0, 3, dt);   // a flying fox fans itself in the heat
      if (ch.flick && !flying) this.sway.v += ch.flick * 0.8;   // a hanging bat shifts its grip now and then
      spring(this.pitch, pitch + ch.nod * 0.4 + (flying ? 0 : ch.tilt * 0.5), 70, 11, dt);
      spring(this.tail, 0, 60, 9, dt);
      spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
      this.stand = this.legL * this.gear * (1 - 0.3 * ch.asleep);
      this.top = this.bh;
      return;
    }
    this.hang = 0;
    // On the ground: feet, legs, the peck and the little bobs of a perched bird.
    if (!flying) this.ground(dt); else { this.hopping = false; this.hopY = 0; spring(this.bobS, 0, 300, 26, dt); spring(this.lurch, 0, 220, 22, dt); }
    const moving = !flying && Math.abs(ch.vx) > ch.pace * 0.06;
    // Eating: two quick pecks, then the head comes up to look about. Otherwise a peck is one dip and back.
    let peck = ch.peck > 0 ? Math.abs(Math.sin(ch.peck * 7)) : 0;
    if (ch.state === "eat" && ch.peck > 0) { const c = (ch.stateT % 1.7) / 1.7; peck = c < 0.6 ? Math.pow(Math.abs(Math.sin(c / 0.6 * TAU)), 0.7) : 0; }
    // A kingfisher does not peck at the ground. It beats what it has caught against its perch, three quick whacks,
    // then throws its head back and swallows. (Its idle "peck" is a look down at the ground below.)
    let whack = 0;
    if (K.gait === "hop") {
      const c = (ch.stateT % 2.6) / 2.6;
      whack = ch.state === "eat" && ch.peck > 0 ? (c < 0.55 ? 0.75 * Math.pow(Math.abs(Math.sin(c / 0.55 * Math.PI * 3)), 2) - 0.1 : c < 0.92 ? -0.45 - 0.07 * Math.sin(c * 80) : 0) : 0.3 * peck;
      peck = 0;
    }
    this.whack = approach(this.whack || 0, flying ? 0 : whack, 30, dt);
    this.peckAmt = approach(this.peckAmt, flying ? 0 : peck, 26, dt);
    // A kingfisher on its perch bobs: a quick dip of the whole body with a flick of the tail, every few seconds.
    const bc = (ch.t * 0.37 + ch.seedPhase) % 1, dip = K.gait === "hop" && !flying && !moving && ch.asleep < 0.3 && bc < 0.16 ? Math.sin(Math.PI * bc / 0.16) * Math.abs(Math.sin(TAU * bc / 0.08)) : 0;
    spring(this.sink, 0, 160, 15, dt);
    // Feathers: fluffed up in the cold, shaken out in the rain (a quick puff, then sleek again), sleeked in flight.
    if (ch.flick && !flying) { if (this.tail) this.tail.v += ch.flick * 7; }
    spring2(this.puff, flying ? -0.3 : 0.6 * (ch.shiver || 0) + (ch.shakeT > 0 ? 1.2 * Math.sin(Math.PI * clamp(1 - ch.shakeT / 0.7, 0, 1)) : 0) + ch.asleep, 40, dampFor(40, 0.5), dt);
    const upright = (K.perch || 0) * (flying || moving ? 0 : 1) * (1 - this.peckAmt) * (1 - 0.5 * ch.asleep);
    spring(this.pitch, pitch + ch.nod * 0.4 + this.peckAmt * 1.15 + upright + (flying ? 0 : ch.look * 0.12 + ch.tilt * 0.4 + this.lurch.x * 0.045 - dip * 0.16 + (this.hopping ? 0.12 * Math.cos(Math.PI * this.feet[0].u) : 0)), flying ? 70 : 110, flying ? 11 : 14, dt);
    spring(this.tail, flying ? -this.pitch.x * 0.5 - 0.22 * Math.cos(TAU * (u - K.D * 0.6)) * (0.5 + 0.5 * this.effort) - 0.5 * this.reach : Math.sin(ch.t * 2.1 + ch.seedPhase) * 0.06 + ch.wind * 0.2 + dip * 0.5 + this.peckAmt * 0.25 - this.lurch.x * 0.05 - upright * 0.6, 60, 9, dt);
    spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
    // Taking off: the feet stay on the ground while the legs straighten and throw the body up, then they let go and trail.
    // (The body is drawn a moment behind its true height, and dips first: a crouch, then the leap. Coming down, the
    // same lag lets it settle onto its legs.)
    this.alt = approach(this.alt, ch.y, 9, dt);
    // (Coming down, the lag runs out as the ground nears: the bird touches down where it is drawn, not hanging above its feet.)
    this.lagY = ((ch.y - this.alt) / k) * (ch.y < this.alt ? clamp(ch.y / (ch.size * 0.35), 0, 1) : 1) + (flying && this.push > 0 && this.airT < 0.2 ? this.hipH * 0.3 * Math.sin(Math.PI * this.airT / 0.2) : 0);
    if (flying && this.push > 0) {
      const hx = ((ch.x - this.plantX) * ch.facing) / k, hy = ch.y / k - this.lagY + this.hip;
      if (this.push >= 1 && (Math.hypot(hx, hy) > (this.boneA + this.boneB) * 0.97 || this.airT > 0.3)) this.push = 0.99;
      if (this.push < 1) this.push = Math.max(0, this.push - dt * 7);
    } else if (!flying) this.push = 0;
    // How high the hips ride: lower to sleep, to peck, to bob and to land; lifted a little by each step.
    const Hh = this.hipH * (0.93 - 0.42 * ch.asleep - 0.42 * this.peckAmt - 0.2 * dip - clamp(this.sink.x, -0.1, 0.4)) + this.bobS.x;
    this.hip = approach(this.hip, flying ? this.legL * this.gear + this.bh * 0.2 : Hh, 30, dt);
    this.stand = this.hip - this.bh * 0.2;
    this.top = this.stand + this.bh + this.hopY;
  }
  // Where the middle of the body picture is, and how it is turned, for this moment.
  frame() {
    const f = this.f, ch = this.ch, K = this.K, u = this.flap / TAU - Math.floor(this.flap / TAU);
    const beat = ch.airborne ? -Math.cos(TAU * (u - K.D - 0.1)) * this.bh * K.bob * Math.min(1, this.airT * 4) * (1 - this.glide) : 0;   // lifted by each downstroke, sinking on each upstroke
    if (this.bat) {
      const hang = this.hang, twigY = -ch.hangHeight / ch.k, fl = K.flutter && ch.airborne ? 1 - hang : 0;
      f.rot = lerp(this.pitch.x, Math.PI / 2 + this.sway.x - ch.nod * 0.5 * hang, smooth(hang));
      f.x = Math.sin(this.sway.x) * this.bw * 0.4 * hang + fl * Math.sin(ch.t * 9.1 + ch.seedPhase) * this.bw * 0.05;
      f.y = lerp(-ch.y / ch.k, twigY + this.legL * 0.7 + this.bw * 0.5, hang) + beat * (1 - hang) + fl * Math.sin(ch.t * 13.3 + ch.seedPhase * 2) * this.bh * 0.06;
      return f;
    }
    const hipY = this.bh * 0.3, rot = this.pitch.x + (this.whack || 0);
    f.rot = rot; f.x = this.lurch.x * this.bw * 0.035 + this.peckAmt * this.bw * 0.16 + hipY * Math.sin(rot);   // (both ease to nothing in the air by themselves: taking off in the middle of a peck does not jerk the body back)
    f.y = -this.hip - this.hopY - hipY * Math.cos(rot) + beat * clamp(ch.y / (ch.size * 0.35), 0, 1) + this.lagY;   // (the bob of the wingbeat dies away near the ground, so it does not stop dead at touchdown)
    return f;
  }
  // The top of the head, turned with the body, so a hat sits on the head and nods with it.
  headAnchor() {
    if (this.bat) return null;
    const f = this.frame(), lx = (this.crown[0] - 0.5) * this.bw, ly = (this.crown[1] - 0.5) * this.bh, c = Math.cos(f.rot), s = Math.sin(f.rot);
    return { x: f.x + lx * c - ly * s, y: f.y + lx * s + ly * c, rot: f.rot };
  }
  // One wing, from the shoulder (the origin) through the wrist to the tip.
  //   th1, th2: how far the inner and outer wing are raised (radians; below level is negative)
  //   a1, a2: how far each leans back (forward is negative); l1, l2: how long each is drawn; chord: how broad
  // Seen from the side a level wing points at the viewer and all but vanishes; it never swings round like a clock
  // hand. Below the body the picture is mirrored, so the front edge of the wing stays in front.
  wingAt(ctx, far, th1, th2, a1, a2, l1, l2, chord, alpha) {
    const P = this.P, name = far && P.wingFar ? "wingFar" : "wing", len = P.wing[3] * this.wingScale * (this.bat ? 1 : 1.3), side = far ? 1 : -1, cam = 0.22;
    let m1 = Math.sin(th1) + side * cam * Math.cos(th1), m2 = Math.sin(th2) + side * cam * Math.cos(th2);
    // The whole wing is drawn on one side of level at a time (the picture cannot fold back through itself): a part
    // still on the other side shows edge-on.
    const flip = m1 * 0.45 * l1 + m2 * 0.6 * l2 < 0 ? -1 : 1;
    // (A fast wing is never caught dead level: at 9 to 11 beats a second the eye sees a blur with some depth to it.)
    const least = this.K.hz > 8 ? 0.3 : 0.11;
    m1 = Math.max(least, m1 * flip); m2 = Math.max(least, m2 * flip);
    const wx = -Math.sin(a1) * m1 * len * 0.45 * l1, wy = -Math.cos(a1) * m1 * len * 0.45 * l1;
    const tx = wx - Math.sin(a2) * m2 * len * 0.6 * l2, ty = wy - Math.cos(a2) * m2 * len * 0.6 * l2;
    ctx.save(); if (flip < 0) ctx.scale(1, -1);
    this.bent(ctx, name, [[0, 0], [wx, wy], [tx, ty]], { cap: 0.04, up: true, wide: this.wingScale * (far ? 0.92 : 1) * chord, px: this.bat ? this.ch.rig.wingRoot || (/painted/.test(this.ch.id) ? 0.5 : this.ch.life ? 0.9 : 0.8) : 0.8, alpha });   // a bat's wing turns about its own root: the painted bat's is a kite, rooted at the middle of its lower edge, not at the corner
    ctx.restore();
  }
  // A wing in flight: an extended, forward-reaching downstroke; an upstroke with the wrist folded and the wing
  // drawn in; the outer wing always a moment behind the inner.
  wing(ctx, far) {
    const K = this.K, ch = this.ch, o = this.open, u = this.flap / TAU + (far ? 0.035 : 0);
    const s1 = flyerStroke(u, K.D, this.s1), s2 = flyerStroke(u - K.lag, K.D, this.s2), amp = (0.72 + 0.34 * this.effort) * (0.35 + 0.65 * o) * (1 - 0.82 * this.glide), flare = 0.3 * this.reach + 0.2 * this.glide;   // gliding: wings held out in a shallow V
    const th1 = (s1.e > 0 ? K.up : K.dn) * s1.e * amp + flare, th2 = (s2.e > 0 ? K.up : K.dn) * s2.e * amp * 1.15 + flare;
    const a1 = lerp(0.15, -K.fwd, (1 - s1.e) / 2) + 0.35 * this.reach, a2 = lerp(0.25, -K.fwd * 1.15, (1 - s2.e) / 2) + K.fold * s2.fold * 0.9 + 0.35 * this.reach;
    this.wingAt(ctx, far, th1, th2, a1, a2, (1 - 0.3 * K.fold * s1.fold) * (0.4 + 0.6 * o), (1 - 0.5 * K.fold * s2.fold) * (0.4 + 0.6 * o), 1 - 0.3 * K.fold * s2.fold, clamp(o * 3 - 0.6, 0, 1));
  }
  draw(ctx) {
    const P = this.P, ch = this.ch, o = this.open, bat = this.bat, f = this.frame(), K = this.K;
    if (bat) {
      // At rest a bat hangs head down from its twig, wrapped in its wings, and sways. In flight the body levels out.
      const twigY = -ch.hangHeight / ch.k, hang = this.hang, air = ch.airborne;
      const st = ch.wingStretch > 0 && !air ? Math.sin(Math.PI * Math.min(1, ch.wingStretch / 0.9)) : 0, fan = this.fan * (1 - ch.asleep);
      if (hang > 0.02 && P.extra && !ch.roost) { ctx.save(); ctx.globalAlpha *= clamp(hang * 1.5, 0, 1); this.part(ctx, "extra", -(-P.extra[2] / 2), -(twigY - P.extra[3] * 0.5)); ctx.restore(); }
      if (hang > 0.5 && P.leg) {
        // The feet hold the twig and the legs reach to the rump wherever the body has swung, nodded or shifted to:
        // they turn towards it and stretch a little, so a leg never comes away from the body.
        const tx = this.sway.x * this.legL * 0.3, ty = twigY + (P.extra ? P.extra[3] * 0.1 : 0), c = Math.cos(f.rot), sn = Math.sin(f.rot);
        const hx = f.x - this.bw * 0.3 * c - tx, hy = f.y - this.bw * 0.3 * sn - ty, reach = Math.hypot(hx, hy), len = P.leg[3] * 0.9;
        const ok = Number.isFinite(reach) && reach > 1e-6 && hy > 0;
        this.put(ctx, "leg", tx, ty, ok ? Math.atan2(-hx, hy) : this.sway.x, P.leg[2] / 2, P.leg[3] * 0.1, 1, ok ? clamp(reach / len, 1, 1.8) : 1);
      }
      ctx.save(); ctx.translate(f.x, f.y); ctx.rotate(f.rot);
      const flying = air || hang < 0.9;
      if (flying && P.leg && hang < 0.5) this.put(ctx, "leg", -this.bw * 0.3, this.bh * 0.16, -Math.PI / 2 + 0.25 + 0.2 * Math.sin(this.flap - 1), P.leg[2] / 2, P.leg[3] * 0.95, K.flutter && !ch.life ? 0.36 : 0.5, K.flutter && !ch.life ? 0.36 : 0.5);   // feet trail behind in flight
      if (flying && o > 0.2) { ctx.save(); ctx.translate(this.bw * 0.07, -this.bh * 0.18); this.wing(ctx, true); ctx.restore(); }
      const breathe = 1 + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.02 * (1 + ch.pant) * hang;
      ctx.save(); ctx.scale(1, breathe); this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2); ctx.restore();
      flyerMouth(ctx, this);   // calling: a bat's small mouth opens (voice.js)
      if (flying && o > 0.2) { ctx.save(); ctx.translate(this.bw * 0.01, -this.bh * 0.14); this.wing(ctx, false); ctx.restore(); }
      if (hang > 0.4 && P.wingFold) {
        // Wrapped: the folded wings cloak the body, drawn tighter in sleep and in the cold.
        const wrap = 0.9 + 0.08 * ch.asleep + 0.05 * ch.shiver - 0.12 * Math.max(st, fan);
        // (It hangs from the rump end down to the neck, so the face looks out below it.)
        ctx.save(); ctx.translate(-this.bw * 0.4, this.bh * 0.06); ctx.rotate(-Math.PI / 2 - 0.05); ctx.scale(wrap * Math.min(1, (this.bh * 0.8) / P.wingFold[2]), (this.bw * 0.72) / P.wingFold[3]); this.part(ctx, "wingFold", P.wingFold[2] / 2, P.wingFold[3] * 0.04, clamp((hang - 0.4) * 2.5, 0, 1)); ctx.restore();
      }
      if (!flying && (st > 0.02 || fan > 0.02)) {
        // One wing let out from the wrap: a long slow stretch, or (a flying fox on a hot day) a steady fanning.
        const a = Math.max(st, fan), beat = fan > st ? Math.sin(ch.t * 13 + ch.seedPhase) : 0;
        ctx.save(); ctx.translate(this.bw * 0.08, -this.bh * 0.12);
        this.wingAt(ctx, false, 0.75 + 0.3 * beat * fan, 0.9 + 0.45 * beat * fan + 0.2 * st, -0.9 + 0.5 * st, -0.5 + 0.9 * st + 0.3 * beat * fan, 0.5 + 0.4 * a, 0.3 + 0.6 * a, 0.85, Math.min(1, a * 4));
        ctx.restore();
      }
      ctx.restore();
      return;
    }
    const air = ch.airborne, c = Math.cos(f.rot), s = Math.sin(f.rot), hipY = this.bh * 0.3, g = this.gear, L = this.boneA + this.boneB;
    // Legs: two bones each, the joint pointing back like a bird's. Planted on the ground they carry the body;
    // in the air they trail tucked under the tail, and swing down and forward to land.
    const leg = (i) => {
      const dx = this.feet[i].rest, hx = f.x + dx * c - hipY * s, hy = f.y + dx * s + hipY * c;
      let fx, fy;
      if (air) {
        const tx = hx + (-0.62 * c - 0.2 * s) * L, ty = hy + (-0.62 * s + 0.2 * c) * L;              // trailing
        // let down: reaching forward while there is room, stretching for the ground as it nears and touching it first,
        // under the hips, so nothing jumps when the bird lands (d: how far the ground is below the hip)
        const d = ch.y / ch.k - hy, lx = hx + (0.1 + 0.3 * this.reach) * L * clamp((d - 0.93 * L) / (0.4 * L), 0, 1), ly = hy + Math.min(d, (0.9 + 0.09 * clamp(1 - (d - 0.99 * L) / (0.3 * L), 0, 1)) * L);
        fx = lerp(tx, lx, g); fy = lerp(ty, ly, g);
        if (this.push > 0) { const p = smooth(this.push); fx = lerp(fx, this.rel(i), p); fy = lerp(fy, ch.y / ch.k - this.feet[i].lift, p); }   // (each foot pushes off from where it was, even one caught in the middle of a step)
      } else { fx = this.rel(i); fy = -this.feet[i].lift; }
      // (The top of the thigh is hidden in the body feathers: the leg picture starts a little way down it.)
      const kn = reach(hx, hy, fx, fy, this.boneA, this.boneB, 1), skip = clamp((L - P.leg[3]) / this.boneA, 0, 0.9);
      this.bent(ctx, i && P.legFar ? "legFar" : "leg", [[lerp(hx, kn.jx, skip), lerp(hy, kn.jy, skip)], [kn.jx, kn.jy], [kn.ex, kn.ey]], { px: 0.5, far: i === 1 && !P.legFar });
    };
    if (P.leg) { leg(1); leg(0); }
    ctx.save(); ctx.translate(f.x, f.y); ctx.rotate(f.rot);
    const fluff = 1 + 0.05 * clamp(this.puff.x, -0.4, 1.5) + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.015 * (1 + ch.pant);
    if (P.tail) this.put(ctx, "tail", -this.bw * 0.4, this.bh * 0.02, this.tail.x - 0.1, P.tail[2] * 0.95, P.tail[3] * 0.5, 1, 1 + 0.3 * this.reach);   // the tail fans to brake
    if (o > 0.05 && air) { ctx.save(); ctx.translate(this.bw * 0.1, -this.bh * 0.14); this.wing(ctx, true); ctx.restore(); }
    ctx.save(); ctx.scale(fluff, fluff); this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2); ctx.restore();
    flyerMouth(ctx, this);   // calling: the lower beak swings open (voice.js)
    if (o > 0.05) {
      ctx.save(); ctx.translate(this.bw * 0.04, -this.bh * 0.1);
      if (air) this.wing(ctx, false);
      else this.wingAt(ctx, false, 1.0 * o, 1.2 * o, 0.75, 0.95 - 0.3 * o, 0.45 + 0.55 * o, 0.45 + 0.55 * o, 1, Math.min(1, o * 3));   // a stretch: the wing lifted up and back
      ctx.restore();
    }
    if (o < 0.95 && P.wingFold) { ctx.save(); ctx.translate(this.bw * 0.05, -this.bh * 0.08); ctx.rotate(K.gait === "walk" ? 0.7 : 0.4); ctx.scale(0.8, 0.8); this.part(ctx, "wingFold", P.wingFold[2] * 0.78, P.wingFold[3] * 0.1, clamp(1 - o * 2.5, 0, 1)); ctx.restore(); }
    ctx.restore();
  }
}

// ---- snakes: the body lies along the path its head took over the ground, so the bends stay put and the snake
// slides through them (lateral undulation). The ground is seen from a little above: a bend to the far side shows
// higher on the screen, one to the near side lower, and whatever lies nearer or higher is drawn over the rest.
//   lam: length of one wave on the ground; amp: how wide the bends are; slow: share of that width kept at a crawl
//   (heavy snakes creep almost straight); rect: how much belly-creep ripple shows; go / rest: how high the head is
//   carried moving / stopped; peri: how much higher it goes to look round; tongue: seconds between tongue bursts.
//   (lengths in body thicknesses)
const SNAKE_KIND = {
  "snake-kingcobra": { lam: 7.4, amp: 1.2, slow: 0.2, rect: 1, go: 0.1, rest: 0.5, peri: 0.4, tongue: 3.4 },
  "snake-racer": { lam: 5.8, amp: 1.05, slow: 0.55, rect: 0.3, go: 0.05, rest: 0.16, peri: 0.5, tongue: 2.6 },
  "snake-roundisland": { lam: 6.6, amp: 0.95, slow: 0.3, rect: 1, go: 0.12, rest: 0.3, peri: 0.6, tongue: 3 },
  "snake-sfgarter": { lam: 4.7, amp: 1.35, slow: 0.75, rect: 0, go: 0.15, rest: 0.34, peri: 0.5, tongue: 1.5 },
};
const SNAKE_CAP = 256;   // points kept of the head's path
class SnakeBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P, th = P.strip[3], n = 30, m = n * 5;
    this.K = SNAKE_KIND[ch.id] || SNAKE_KIND["snake-racer"];
    this.n = n; this.th = th; this.len = th * 12.5; this.seg = this.len / n;
    this.natural = this.len; this.fit = 1.75; this.top = th * 1.6; this.depth = 0.5;
    this.hood = P.head[3] > P.head[2];   // a head drawn upright on its own neck (the king cobra's hood)
    this.pts = []; for (let i = 0; i <= n; i++) this.pts.push({ x: -i * this.seg, z: 0, h: 0 });
    this.tu = new Float64Array(SNAKE_CAP); this.tz = new Float64Array(SNAKE_CAP); this.tc = new Float64Array(SNAKE_CAP); this.ts = new Float64Array(SNAKE_CAP);
    this.ti = -1; this.tn = 0; this.tk = 0; this.hu = 0; this.hz = 0; this.hc = 0; this.dir = 1; this.bu = 0; this.arc = Math.PI; this.arcZ = 0; this.over = 0; this.gone = 0;
    this.phase = ch.rand() * TAU; this.A = this.K.amp * th * 0.8; this.lane = 0; this.turnS = ch.rand() < 0.5 ? 1 : -1;
    this.lift = { x: 0, v: 0 }; this.coil = 0; this.still = 0; this.lazy = false; this.peri = 0; this.periOn = 0; this.perT = 1.5 + ch.rand() * 3;
    this.tongue = 0; this.flick = 0; this.tWait = 0.6 + ch.rand() * 2; this.rip = 0; this.sway = 0; this.hface = 1; this.spd = 0;
    this.hd = new Float32Array(n); this.cl = new Float32Array(n);
    this.cf = new Float32Array(n + 1); this.cx = new Float32Array(n + 1); this.cy = new Float32Array(n + 1); this.ck = new Float32Array(n + 1);
    this.qx = new Float32Array(m + 1); this.qy = new Float32Array(m + 1); this.qk = new Float32Array(m + 1); this.ql = new Float32Array(m + 1);
    this.ang = new Float32Array(m); this.key = new Float32Array(m); this.ord = new Int16Array(m); for (let j = 0; j < m; j++) this.ord[j] = m - 1 - j;
  }
  eyesShut() { return this.ch.asleep > 0.5; }   // snakes have no eyelids: they never blink
  put(u, z, c, s) { const i = this.ti = (this.ti + 1) % SNAKE_CAP; this.tu[i] = u; this.tz[i] = z; this.tc[i] = c; this.ts[i] = s; if (this.tn < SNAKE_CAP) this.tn++; }
  // Lays a first path behind the head, as if the snake had just slithered in.
  seed() {
    const ch = this.ch, U = ch.x / ch.k, dir = ch.facing, ds = this.th * 0.1, N = Math.min(SNAKE_CAP - 2, Math.ceil((this.len * 1.7) / ds)), lam = this.K.lam * this.th;
    this.tk = ch.k; this.dir = dir; this.lane = 0; this.arc = Math.PI; this.over = 0; this.tn = 0; this.ti = -1;
    let s = 0, pu = 0, pz = 0;
    for (let j = N; j >= 0; j--) {
      const u = U - dir * j * ds, z = this.A * Math.sin(this.phase - (j * ds * TAU) / lam);
      if (j < N) s += Math.hypot(u - pu, z - pz);
      pu = u; pz = z; this.put(u, z, 0, s);
    }
    this.hu = this.bu = U; this.hz = pz; this.hc = 0;
  }
  // Records where the head goes. Its side-to-side weave depends only on the ground it has covered, so a snake
  // that stops keeps its bends, and one that turns round leads a U-turn into the next lane for the body to follow.
  follow(dt) {
    const ch = this.ch, th = this.th, K = this.K, X = ch.x / ch.k, R = th * 1.5;
    if (this.tk !== ch.k || Math.abs(X - this.bu) > this.len * 0.6) this.seed();
    const dX = X - this.bu; this.bu = X;
    if (Math.abs(dX) > 1e-7 && (dX > 0 ? 1 : -1) !== this.dir) {
      // Turning round: the head swings out and round in a half circle into the next lane (it does not flip over).
      this.over -= this.dir * R * Math.sin(this.arc); this.dir = -this.dir; this.arc = 0; this.arcZ = this.lane;
      this.turnS = this.lane > th * 0.3 ? -1 : this.lane < -th * 0.3 ? 1 : -this.turnS;
    }
    let bulge = 0;
    if (this.arc < Math.PI) {
      this.arc = SNAP ? Math.PI : Math.min(Math.PI, this.arc + (dt * Math.PI) / clamp((2.4 * R * ch.k) / (ch.pace + 1e-6), 0.45, 1.2));   // a quick snake whips round, a slow one takes its time
      this.lane = this.arcZ + this.turnS * R * (1 - Math.cos(this.arc)); bulge = -this.dir * R * Math.sin(this.arc);
    }
    this.over = approach(this.over, 0, 6, dt);
    const U = X + bulge + this.over, moved = Math.abs(U - this.hu);
    if (moved > 1e-7) {
      const e = 1 - Math.exp(-moved / (th * 1.5));
      this.A += (K.amp * th * lerp(K.slow, 1, smooth(this.spd / 0.7)) - this.A) * e;
      this.phase += (moved * TAU) / (K.lam * th);
      if (this.arc >= Math.PI) this.lane *= Math.exp(-moved / (this.len * 4));   // it drifts back to its own line
      this.gone += moved;
    }
    this.hu = U; this.hc = this.lane; this.hz = this.lane + this.A * Math.sin(this.phase) * (1 - 0.85 * Math.sin(this.arc));   // (no weaving inside the turn itself)
    const i = this.ti, gap = Math.hypot(U - this.tu[i], this.hz - this.tz[i]);
    if (gap >= th * 0.1) this.put(U, this.hz, this.lane, this.ts[i] + gap);
  }
  // Puts p where the head was when it had covered `s` of its path, as a point `d` back along the body: the bends
  // are narrow just behind the head (it is held steady) and widen toward the tail.
  at(s, d, p) {
    const C = SNAKE_CAP, ts = this.ts, th = this.th; let li = this.li, age = this.age;
    while (ts[li] > s && age < this.tn - 1) { li = (li - 1 + C) % C; age++; }
    while (age > 0 && ts[(li + 1) % C] <= s) { li = (li + 1) % C; age--; }
    this.li = li; this.age = age;
    const up = (li + 1) % C, top = age === 0, us = top ? this.sH : ts[up], uu = top ? this.hu : this.tu[up], uz = top ? this.hz : this.tz[up], uc = top ? this.hc : this.tc[up];
    const ls = ts[li], w = us > ls ? clamp((s - ls) / (us - ls), 0, 1) : 1, c = lerp(this.tc[li], uc, w);
    const env = (0.22 + 0.78 * smooth(d / (th * 3.6))) * (1 + (0.3 * d) / this.len);
    p.x = lerp(this.tu[li], uu, w);
    p.z = c + (lerp(this.tz[li], uz, w) - c) * env + this.rip * th * 0.45 * Math.sin((d * TAU) / (this.K.lam * th) - this.ch.t * 5) * smooth(d / (th * 2.5));
    p.h = 0;
  }
  update(dt) {
    const ch = this.ch, th = this.th, K = this.K, n = this.n, seg = this.seg, pts = this.pts;
    const sp = this.spd = clamp(Math.abs(ch.vx) / (ch.pace + 1e-6), 0, 1);
    this.follow(dt);
    // ---- what the snake is up to
    const resting = ch.state === "rest" && !ch.plan && sp < 0.05, awake = ch.asleep < 0.1;
    if (resting && this.still === 0) this.lazy = ch.rand() < 0.45;
    this.still = resting ? this.still + dt : 0;
    // Periscoping: now and then a resting snake raises its head and neck to look about.
    if (resting && awake) { this.perT -= dt; if (this.perT <= 0) { this.periOn = this.periOn ? 0 : 1; this.perT = this.periOn ? 1.4 + ch.rand() * 1.8 : 2.2 + ch.rand() * 4; } }
    else { this.periOn = 0; if (this.perT < 0.9) this.perT = 0.9; }
    this.peri = approach(this.peri, this.periOn, 3, dt);
    // Coiling: asleep it lies in a coil with its head on top; left alone for a while it may draw itself into a loose one.
    const coilTo = ch.state === "sleep" ? 1 : resting && this.lazy && !this.hood && this.still > 2.4 ? 0.8 : 0;   // (a cobra keeps its hood up over a coil only to doze)
    this.coil = approach(this.coil, coilTo, coilTo > this.coil ? 2 : 3.2, dt);
    // The head: carried low and level on the move, a little higher when stopped; a nod up rears it, a nod down strikes.
    let want = (sp > 0.08 ? K.go : K.rest) + this.peri * K.peri;
    if (!this.hood) want = lerp(want, Math.min(want, 0.2 + 0.12 * this.peri), this.coil);   // from a coil it only lifts its head a little
    if (ch.state === "eat") want += 0.4;                    // neck drawn back in an S, ready to dart
    want = want * (1 - 0.85 * ch.asleep) + ch.nod * (ch.nod < 0 ? 1.4 : this.hood ? 0.6 : 0.8);
    spring(this.lift, want, 40, 9, dt);
    // The tongue flicks in bursts: out and in a few times, then a pause. (Character asks for one by setting `tongue`.)
    if (ch.flick && awake) this.tongue = 0.3;   // an idle moment: it tastes the air
    if (this.tongue > 0) { this.flick = Math.max(this.flick, 0.58); this.tongue = 0; }
    this.flick = Math.max(0, this.flick - dt); this.tWait -= dt * (sp > 0.08 ? 1.4 : 1);
    if (this.tWait <= 0 && awake) { this.flick = 0.58 + Math.floor(ch.rand() * 3) * 0.3; this.tWait = K.tongue * (0.5 + ch.rand()); }
    this.rip = approach(this.rip, clamp(ch.ripple, 0, 1), 5, dt);
    this.sway = approach(this.sway, ch.look * 0.8 + ch.tilt * 1.5 + this.peri * Math.sin(ch.t * 1.6 + ch.seedPhase) * 0.9 + (ch.state === "special" ? Math.sin(ch.stateT * 3) * 0.8 : 0), 5, dt);

    // ---- 1. on the ground: each point of the body sits where the head was, that far back along its path.
    const sH = this.sH = this.ts[this.ti] + Math.hypot(this.hu - this.tu[this.ti], this.hz - this.tz[this.ti]);
    // (How far back along the path each next point lies is corrected until it is one joint's length from the
    // last, so the points stay evenly spaced although the bends are narrowed or widened: the skin never stretches.)
    this.li = this.ti; this.age = 0; this.at(sH, 0, pts[0]);
    let s = sH, gain = 1;
    for (let i = 1; i <= n; i++) {
      const p = pts[i], q = pts[i - 1], d = i * seg; let step = seg * gain;
      for (let pass = 0; pass < 3; pass++) {
        this.at(s - step, d, p);
        const got = Math.hypot(p.x - q.x, p.z - q.z);
        if (got < seg * 0.05 || Math.abs(got - seg) < seg * 0.01) break;
        step *= clamp(seg / got, 0.5, 2);
      }
      gain = step / seg; s -= step;
    }
    // ---- 2. coiling: every joint bends a little more, the same way, so the body winds up behind the head
    // (tighter near the head, wider toward the tail), and the inner turns ride up on the outer ones.
    const cm = smooth(this.coil);
    if (cm > 0.002) {
      const hd = this.hd, cl = this.cl, sense = this.dir;
      for (let i = 0; i < n; i++) {
        const dx = pts[i].x - pts[i + 1].x, dz = pts[i].z - pts[i + 1].z; let a = Math.atan2(dz, dx);
        if (i > 0) { while (a - hd[i - 1] > Math.PI) a -= TAU; while (a - hd[i - 1] < -Math.PI) a += TAU; }
        hd[i] = a; cl[i] = Math.hypot(dx, dz);
      }
      let coiled = hd[0];
      for (let i = 0; i < n; i++) {
        if (i > 0) coiled -= (sense * seg) / (th * ((this.hood ? 1.25 : 0.85) + (1.15 * i) / n));
        const a = lerp(hd[i], coiled, cm), l = lerp(cl[i], seg, cm);
        pts[i + 1].x = pts[i].x - Math.cos(a) * l; pts[i + 1].z = pts[i].z - Math.sin(a) * l;
      }
      for (let i = 0; i <= n; i++) pts[i].h = cm * th * 1.05 * smooth(1 - i / (n * 0.7));
    }
    // ---- 3. raising the front: the neck pitches up from the ground and (except for the cobra, whose picture is
    // an upright hood) levels off again at the head. The raised part keeps its length, so the head draws back as it rises.
    const L = this.lift.x, Lc = clamp(L, 0, 1), Dl = th * (this.hood ? 2.2 + 1.8 * Lc : 2 + 2.1 * Lc);
    const top = this.hood ? lerp(1.5, 0.95, ch.asleep) - 0.2 * sp + 0.1 * this.sway * Lc : clamp(1.4 * L, -0.25, 1.3);
    const ib = Math.min(n - 1, Math.ceil(Dl / seg));
    // The head picture is a side view: it faces along the body, and in a turn it swings through facing us.
    this.hface = approach(this.hface, (pts[0].x - pts[2].x) * ch.facing < 0 ? -1 : 1, 14, dt);
    // A raised neck is held over the body, pointing where the head points: it does not snake along the ground's
    // bends, and in a turn it swings round as one instead of folding up.
    let aimTo = Math.atan2(pts[0].z - pts[1].z, pts[0].x - pts[1].x);
    if (this.aim === undefined || SNAP) this.aim = aimTo;
    while (aimTo - this.aim > Math.PI) aimTo -= TAU; while (aimTo - this.aim < -Math.PI) aimTo += TAU;
    this.aim = approach(this.aim, aimTo, 8, dt);
    const stiff = this.hood ? 1 : clamp(Lc * 2.5, 0, 1);
    let ox = pts[ib].x, oz = pts[ib].z, oh = pts[ib].h, bx = ox, bz = oz, bh = oh;
    for (let i = ib - 1; i >= 0; i--) {
      const p = pts[i], u = clamp(1 - (i * seg) / Dl, 0, 1);
      let lie = Math.atan2(p.z - oz, p.x - ox); while (lie - this.aim > Math.PI) lie -= TAU; while (lie - this.aim < -Math.PI) lie += TAU;
      const way = lerp(lie, this.aim, smooth(u * 1.6) * stiff), pit = this.hood ? top * smooth(u * 1.2) : top * (0.92 * Math.sin(Math.PI * u) + 0.2 * u), c = Math.cos(pit) * seg;
      bh += seg * Math.sin(pit) + (p.h - oh); bx += Math.cos(way) * c; bz += Math.sin(way) * c;
      ox = p.x; oz = p.z; oh = p.h;
      p.x = bx; p.z = bz + this.sway * th * 0.6 * u * u * Lc; p.h = Math.max(oh, bh);
    }
    for (let i = 0; i <= n; i++) pts[i].x = (pts[i].x - this.bu) * ch.facing;   // into the body's own space (x forward)
    this.top = Math.max(th * 1.6, pts[0].h + (this.hood ? th * 3.6 : th * 1.3));
  }
  // Where the tongue leaves the snout in the tongue picture (found once, by looking at the picture), so the part
  // of the tongue beyond the snout can wave up and down. Null when it cannot be told: the tongue then only flicks.
  tongueRoot() {
    if (this.troot === undefined) {
      this.troot = null;
      try {
        const r = this.P.headTongue, x = Math.min(r[2] - 3, this.P.head[2] - 1), c = document.createElement("canvas"); c.width = 1; c.height = r[3];
        const g = c.getContext("2d"); g.drawImage(this.ch.partsPic.img, r[0] + x, r[1], 1, r[3], 0, 0, 1, r[3]);
        const d = g.getImageData(0, 0, 1, r[3]).data; let sum = 0, cnt = 0;
        for (let y = 0; y < r[3]; y++) if (d[y * 4 + 3] > 90) { sum += y; cnt++; }
        if (cnt && cnt < r[3] * 0.25) this.troot = { x, y: sum / cnt };
      } catch (e) { this.troot = null; }
    }
    return this.troot;
  }
  // Where the neck is cut off in a head picture (found once per picture, by looking at it): for a side-view head
  // the top and bottom of the neck at the picture's left edge; for the upright hood the left and right of the neck
  // at its foot. The head is then scaled and placed so that neck is exactly as thick as the body it sits on.
  neckOf(name) {
    const got = this.necks || (this.necks = {}); if (got[name]) return got[name];
    const r = this.P[name], up = this.hood; let a = up ? r[2] * 0.13 : r[3] - 1 - this.P.strip[3] * 1.09, b = up ? r[2] * 0.55 : r[3] - 1;
    try {
      const w = up ? r[2] : 1, h = up ? 1 : r[3], c = document.createElement("canvas"); c.width = w; c.height = h;
      const g = c.getContext("2d"); g.drawImage(this.ch.partsPic.img, r[0] + (up ? 0 : 3), r[1] + (up ? r[3] - 5 : 0), w, h, 0, 0, w, h);
      const d = g.getImageData(0, 0, w, h).data; let lo = -1, hi = -1;
      for (let i = 0; i < w * h; i++) if (d[i * 4 + 3] > 128) { if (lo < 0) lo = i; hi = i; }
      if (hi > lo + 4) { a = lo; b = hi; }
    } catch (e) { /* no canvas to look with: the usual proportions */ }
    return (got[name] = [a, b]);
  }
  // Draws the head picture with its pivot at the origin. With the tongue out, its tip waves up and down.
  face(ctx, name, px, py) {
    const root = name === "headTongue" ? this.tongueRoot() : null;
    if (!root) { this.part(ctx, name, px, py); return; }
    const r = this.P[name], img = this.ch.partsPic.img, wave = Math.sin(((this.flick % 0.3) / 0.3) * TAU * 2) * 0.5;
    ctx.drawImage(img, r[0], r[1], root.x, r[3], -px, -py, root.x, r[3]);
    ctx.save(); ctx.translate(root.x - px, root.y - py); ctx.rotate(wave); ctx.drawImage(img, r[0] + root.x, r[1], r[2] - root.x, r[3], -0.5, -root.y, r[2] - root.x + 0.5, r[3]); ctx.restore();
  }
  // The top of the head, as it was last drawn (so a hat sits on the head wherever the head is).
  headAnchor() { return this.hat || { x: this.th, y: -this.th * 1.3, rot: 0 }; }
  draw(ctx) {
    const P = this.P, pts = this.pts, n = this.n, th = this.th, strip = P.strip, pic = this.ch.partsPic, ch = this.ch;
    if (!pic.ok) return;
    const f = this.depth, ground = -th * 0.5, SUB = 5, m = n * SUB;
    const cx = this.cx, cy = this.cy, ck = this.ck, qx = this.qx, qy = this.qy, qk = this.qk, L = this.ql, ang = this.ang, key = this.key, ord = this.ord;
    for (let i = 0; i <= n; i++) { const p = pts[i]; cx[i] = p.x; cy[i] = ground - p.z * f - p.h; ck[i] = p.h - 0.6 * p.z; }
    // The skin picture is a side view with the belly along its lower edge. A stretch that runs back the other way
    // is turned over so the belly stays underneath; where the body points toward or away from us the two views
    // are blended, so the belly edge does not jump from one side to the other at the turn of a loop.
    const cf = this.cf;
    for (let i = 0; i < n; i++) { const dx = pts[i].x - pts[i + 1].x, dz = pts[i].z - pts[i + 1].z; cf[i] = clamp((0.05 - dx / (Math.hypot(dx, dz) || 1)) / 0.1, 0, 1); }   // a short blend: a long one shows a belly on both edges
    cf[n] = cf[n - 1];
    // Its shadow lies on the ground under it, also under a raised neck.
    ctx.save(); ctx.globalAlpha *= 0.16; ctx.strokeStyle = "#000"; ctx.lineWidth = th * 0.8; ctx.lineCap = "round"; ctx.lineJoin = "round"; ctx.beginPath();
    for (let i = 0; i <= n; i += 2) { const p = pts[i], y = ground - p.z * f + th * 0.42 - Math.min(p.h, th) * 0.25; if (i) ctx.lineTo(p.x, y); else ctx.moveTo(p.x, y); }
    ctx.stroke(); ctx.restore();
    // The body is one smooth curve through the chain, drawn in thin slices of the skin picture.
    for (let i = 0; i < n; i++) {
      const a = Math.max(0, i - 1), b = i + 1, c = Math.min(n, i + 2);
      for (let k = 0; k < SUB; k++) {
        const u = k / SUB, u2 = u * u, u3 = u2 * u, j = i * SUB + k;
        qx[j] = 0.5 * (2 * cx[i] + (cx[b] - cx[a]) * u + (2 * cx[a] - 5 * cx[i] + 4 * cx[b] - cx[c]) * u2 + (3 * cx[i] - cx[a] - 3 * cx[b] + cx[c]) * u3);
        qy[j] = 0.5 * (2 * cy[i] + (cy[b] - cy[a]) * u + (2 * cy[a] - 5 * cy[i] + 4 * cy[b] - cy[c]) * u2 + (3 * cy[i] - cy[a] - 3 * cy[b] + cy[c]) * u3);
        qk[j] = lerp(ck[i], ck[b], u);
      }
    }
    qx[m] = cx[n]; qy[m] = cy[n]; qk[m] = ck[n]; L[0] = 0;
    for (let j = 0; j < m; j++) {
      const dx = qx[j] - qx[j + 1], dy = qy[j] - qy[j + 1];
      L[j + 1] = L[j] + Math.hypot(dx, dy); ang[j] = Math.atan2(dy, dx); key[j] = (qk[j] + qk[j + 1]) * 0.5;
    }
    // Far and low first, near and high last, so coils and doubled-back stretches overlap the right way.
    for (let a = 1; a < m; a++) { const v = ord[a], kv = key[v]; let b = a - 1; while (b >= 0 && key[ord[b]] > kv) { ord[b + 1] = ord[b]; b--; } ord[b + 1] = v; }
    const total = L[m] || 1, tail = P.tailTip, tailFrom = tail ? total * 0.74 : total;
    const kTex = strip[3] / th, sw = strip[2], room = Math.max(4, sw - 14), wTail = th * (1 - 0.42 * 0.74 * 0.74);
    const breath = Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.035, creep = clamp(this.spd * 8, 0, 1) * (1 - smooth(this.spd / 0.6)) * this.K.rect * 0.05, cw = th * 2.4;
    for (let o = 0; o < m; o++) {
      const j = ord[o], ax = qx[j + 1], ay = qy[j + 1], d = L[j + 1] - L[j]; if (d < 1e-3) continue;
      const a = ang[j], mid = (L[j] + L[j + 1]) * 0.5, t = mid / total, ci = (j / SUB) | 0, over = lerp(cf[ci], cf[ci + 1], j / SUB - ci);
      let sx, sy, sWid, sHt, w, mir = false;
      if (tail && mid > tailFrom) {
        // The tail picture already narrows to a point: it is laid along the last stretch of the curve.
        const span = total - tailFrom, tw = tail[2] - 4, u0 = Math.max(0, (L[j] - tailFrom) / span), u1 = Math.min(1, (L[j + 1] - tailFrom) / span);
        sx = tail[0] + 1 + (1 - u1) * tw; sy = tail[1]; sWid = Math.max(0.5, (u1 - u0) * tw); sHt = tail[3]; w = wTail;
      } else {
        // The sides swell and sink with each breath, and a slow creep shows as ripples passing down the belly.
        w = th * (1 - 0.42 * t * t) * (1 + breath * Math.sin(Math.PI * clamp(t * 2.2, 0, 1)) + creep * Math.sin(((mid - this.gone) * TAU) / cw));
        sWid = Math.min(12, Math.max(1, d * kTex)); sHt = strip[3]; sy = strip[1];
        // The skin repeats along the body, each repeat the mirror image of the last, so no seam shows where one
        // ends and the next begins (a photographed pattern never matches its own other end).
        const at = (L[j + 1] * kTex) % (2 * room); mir = at >= room;
        sx = strip[0] + 1 + (mir ? Math.max(0, at - room - sWid) : room - at);
      }
      // A tight bend is filled with a fan of thin slices, so its outside is a round elbow and not a row of corners.
      if (j < m - 1) {
        const was = ang[j + 1]; let da = a - was; while (da > Math.PI) da -= TAU; while (da < -Math.PI) da += TAU;
        const steps = Math.min(40, Math.floor(Math.abs(da) / 0.06));
        const fw = Math.min(sWid, 1.5), fsx = mir ? sx + sWid - fw : sx;
        for (let k = 1; k <= steps; k++) { ctx.save(); ctx.translate(ax, ay); ctx.rotate(was + (da * k) / (steps + 1)); if (over > 0.5) ctx.scale(1, -1); ctx.drawImage(pic.img, fsx, sy, fw, sHt, -1.25, -w / 2, 2.5, w); ctx.restore(); }
      }
      ctx.save(); ctx.translate(ax, ay); ctx.rotate(a);
      if (over < 1) { ctx.save(); if (mir) ctx.scale(-1, 1); ctx.drawImage(pic.img, sx, sy, sWid, sHt, mir ? -d - 0.75 : -0.75, -w / 2, d + 1.5, w); ctx.restore(); }
      if (over > 0) { ctx.scale(mir ? -1 : 1, -1); if (over < 1) ctx.globalAlpha *= over; ctx.drawImage(pic.img, sx, sy, sWid, sHt, mir ? -d - 0.75 : -0.75, -w / 2, d + 1.5, w); }
      ctx.restore();
    }
    const hx = qx[0], hy = qy[0], ha = Math.atan2(hy - cy[1], hx - cx[1]);
    const name = this.eyesShut() && P.headShut ? "headShut" : this.flick > 0 && this.flick % 0.3 > 0.07 && P.headTongue ? "headTongue" : "head";
    if (this.hood) {
      // The hood picture stands on its own neck (low on its left): that neck carries on from the top of the raised
      // body. The hood spreads when the cobra rears, and turns to face the way the body is heading.
      const nk = this.neckOf(name), s = th / (nk[1] - nk[0] + 1);
      const fx = (Math.abs(this.hface) < 0.3 ? (this.hface < 0 ? -0.3 : 0.3) : this.hface) * lerp(0.95, 1.06, smooth(this.lift.x)), rot = ha + Math.PI / 2;
      const px = (nk[0] + nk[1]) / 2, py = P[name][3] * 0.985, tx = P.head[2] * 0.2 * s * fx, ty = -P.head[3] * 0.93 * s, c = Math.cos(rot), sn = Math.sin(rot);
      this.hat = { x: hx + c * tx - sn * ty, y: hy + sn * tx + c * ty, rot: rot * 0.5 };
      ctx.save(); ctx.translate(hx, hy); ctx.rotate(rot); ctx.scale(s * fx, s); this.face(ctx, name, px, py); ctx.restore(); return;
    }
    // The head picture ends in a neck as thick as the body, low on its left edge: that neck sits over the end of the body.
    // (The neck is drawn a little thicker than the skin strip, so the head is scaled to make the two the same.)
    // The head stays nearly level (it never points at the sky when the body under it runs away from us).
    const sg = this.hface < 0 ? -1 : 1, wide = Math.max(0.3, Math.abs(this.hface)), hdp = P[name], nk = this.neckOf(name), hs = strip[3] / (nk[1] - nk[0] + 1), neckY = (nk[0] + nk[1]) / 2, px = strip[3] * 0.3;
    let tilt = sg < 0 ? ha - Math.PI : ha; while (tilt > Math.PI) tilt -= TAU; while (tilt < -Math.PI) tilt += TAU; tilt = clamp(tilt, -0.9, 0.9);
    const lx = (hdp[2] * 0.62 - px) * hs * sg * wide, ly = -neckY * hs, c = Math.cos(tilt), sn = Math.sin(tilt);
    this.hat = { x: hx + c * lx - sn * ly, y: hy + sn * lx + c * ly, rot: tilt * sg };
    ctx.save(); ctx.translate(hx, hy); ctx.rotate(tilt); ctx.scale(hs * sg * wide, hs);
    this.face(ctx, name, px, neckY); ctx.restore();
  }
}

// ---- no rig yet: the old drawings, moved with the same physics (squash, stretch, hops, flaps)
class SpriteBody extends Body {
  constructor(ch) { super(ch); this.P = {}; this.natural = 256; this.fit = 1; this.top = 230; this.step = 0; this.sprite = true; }
  update(dt) { this.step += Math.abs(this.ch.vx) * dt / (this.ch.size * 0.3) + (this.ch.airborne && this.ch.move === "fly" ? dt * 4 : 0);
    this.top = this.ch.photo && this.ch.sheet.ok ? this.ch.photoBox().h : 230;   // a photograph is as tall as it is drawn: taps, Zs and name tags follow that
  }
  draw(ctx) {
    const ch = this.ch, moving = Math.abs(ch.vx) > 2 || ch.airborne;
    const cell = ch.asleep > 0.5 ? 5 : moving ? (Math.floor(this.step) % 2 ? 2 : 1) : ch.accessoryOn ? ch.restCell : 0;
    if (ch.photo) {
      // A photograph cannot step, so the whole picture moves like a body: it breathes, bobs and leans as it walks,
      // pitches along a hop, dips for a nod and sinks as it falls asleep. Everything eases in and out with its speed,
      // and the origin is at the feet, so they stay planted.
      const snake = ch.shape === "snake", a = ch.asleep, ground = !ch.airborne, sp = clamp(Math.abs(ch.vx) / (ch.pace * 0.5 + 1e-6), 0, 1);
      ctx.save();
      if (ch.hover) ctx.translate(0, Math.sin(ch.t * 2.4 + ch.seedPhase) * 5);
      else if (ground && !snake) ctx.translate(0, -Math.abs(Math.sin(this.step * Math.PI)) * 5 * sp);
      let rot = ch.nod * 0.14;
      if (ground && !snake) rot += (Math.sin(this.step * Math.PI) * 0.03 + 0.03) * sp;
      if (ch.airborne && !ch.flyer) rot += clamp(-ch.vy / (ch.g * 0.35 + 1e-6), -1, 1) * 0.14;
      ctx.rotate(rot);
      const breathe = Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.012, slither = snake ? Math.sin(this.step * TAU) * 0.03 * sp : 0, flap = ch.hover ? Math.sin(ch.t * 11) * 0.035 : 0;
      ctx.scale((1 + 0.03 * a) * (1 + slither), (1 - 0.06 * a) * (1 + breathe + flap));
      ch.drawCell(ctx, 0, 1); ctx.restore(); return;
    }
    ch.drawCell(ctx, cell, 1);
  }
}
// How big a photograph is drawn, by body plan: the widest and tallest it may be, as shares of the animal's size.
// These match the puppets, so a snake is long and low and an upright koala does not tower over a panda.
const PHOTO_BOX = { any: [1, 0.72], frog: [1, 0.6], bird: [1, 0.62], bat: [1, 1], snake: [1.7, 0.72] };
const BODIES = { quad: QuadBody, frog: FrogBody, bat: FlyerBody, bird: FlyerBody, snake: SnakeBody };

// ---------------------------------------------------------------- one animal
class Character {
  constructor(world, spec) {
    Object.assign(this, { world, id: spec.id, kind: spec.kind, move: spec.move || "walk", size: spec.size, d: spec.d,
      low: spec.low, high: spec.high, leader: null, slot: spec.slot || 0, spacing: spec.spacing || 0 });
    this.rand = makeRng(fnv(spec.id) ^ Math.imul(world.seed + 1, 2654435761));
    this.seedPhase = this.rand() * TAU;
    // A photo art set shows the animal as one cut-out photograph, moved as a whole, where it has one.
    // Where it also has lifelike parts (its own head, body, legs, wings or tail on the skeleton), it is a full puppet
    // with real fur, feathers or skin: every limb moves. Only an animal without such parts is one whole photograph.
    const life = (world.lifeRigs && world.lifeRigs[spec.id]) || null;
    this.life = !!life;
    this.photo = !life && !!(world.photos && world.photos.has(spec.id));
    this.sheet = picture(world.base + (this.photo ? "photo-" : "") + spec.id + ".webp");
    const rig = life || (!this.photo && world.rigs && world.rigs[spec.id]);
    this.rig = rig || { plan: "sprite", parts: {} };
    this.partsPic = rig ? picture(world.base + (life ? "photo-" : "") + spec.id + "-parts.webp") : { ok: false };
    // A lifelike puppet that also has a true 3D model: the model is fetched in the background and, once it is
    // there, drawn in place of the flat parts (see draw). Until then, and on a device that cannot, the puppet shows.
    if (life && world.solid) world.solid.want(spec.id);
    // What kind of body the animal really has, whatever draws it: a photograph is still a snake, a bird or a bat.
    this.shape = (world.rigs && world.rigs[spec.id] && world.rigs[spec.id].plan) || this.rig.plan;
    this.hover = this.photo && this.shape === "bat";   // pictured in full flight: it hovers low; it cannot hang up or stand
    if (this.photo && this.shape === "bird") this.move = "hop";   // pictured standing with folded wings: it hops; it does not glide
    this.roost = spec.roost || null;   // where a bat sleeps: a real branch or leaf in the landscape picture
    this.x = spec.x; this.y = 0; this.vx = 0; this.vy = 0; this.ax = 0; this.facing = spec.facing || 1;
    this.t = 0; this.state = "rest"; this.stateT = 0; this.plan = null; this.wait = 0.8 + this.rand() * 2;
    this.asleep = 0; this.crouch = 0; this.launch = 0; this.airborne = false; this.nod = 0; this.look = 0; this.lookAt = null;
    this.squash = { x: 1, v: 0 }; this.turn = 1; this.pose = null; this.poseMix = 0; this.shakeT = 0; this.shiver = 0; this.pant = 0;
    this.fidT = 0.6 + this.rand() * 1.5; this.lookBias = 0; this.lookHold = 0; this.sniff = 0; this.sit = 0; this.scratch = 0; this.gulp = 0; this.stretch = 0; this.reachT = 0; this.peck = 0; this.wingStretch = 0; this.ripple = 0;
    this.wind = 0; this.tempo = 1; this.breathRate = 2.2; this.count = 0; this.hopPause = 0; this.acc = null; this.accessoryOn = false; this.restT = 0;
    // Idle life (head tilts, twitches, double blinks) draws on a stream of random numbers of its own, so adding it
    // does not change anything the animal decides to do: the same seed still gives the same walks, meals and naps.
    this.idle = makeRng(fnv(spec.id + "/idle") ^ Math.imul(world.seed + 7, 2246822519));
    this.tilt = 0; this.tiltTo = 0; this.flick = 0; this.microT = 1 + this.idle() * 2.5; this.blinkAgain = 0; this.lookWas = 0;
    this.shiverAmt = 0; this.hunch = 0; this.leanS = { x: 0, v: 0 }; this.shakePh = 0; this.err = 0;
    this.body = new (BODIES[this.rig.plan] || SpriteBody)(this);
    this.flyer = this.rig.plan === "bat" || this.rig.plan === "bird" || (this.rig.plan === "sprite" && this.move === "fly");
    this.resize(spec.size);
  }
  resize(size) {
    this.size = size; this.k = (size * this.body.fit) / this.body.natural;
    this.pace = size * (PACE[this.move] || 0.42) * (this.id === "lemurleaf" || this.id === "bluesided" ? 0.6 : this.rig.style === "sloth" ? 0.45 : SNAKE_PACE[this.id] || 1);   // leaf frogs creep; a sloth is never brisk; a garter snake is quick
    this.g = size * 9;
    this.hangHeight = this.roost ? this.roost.h : size * 1.05;
    if (this.hung) { this.perchY = this.hangHeight - (this.body.legL * 0.7 + this.body.bw * 0.5) * this.k; if (!this.airborne) this.y = this.perchY; }
    if (this.hover) { this.perchY = size * 0.4; if (!this.airborne) this.y = this.perchY; }
  }
  get restCell() { return this.photo || this.life ? 0 : REST_CELL[this.world.mood] || 0; }   // a photograph wears no drawn hat
  get hung() { return this.rig.plan === "bat"; }
  // ---- what to do next
  setState(s) { if (this.state !== s) { this.state = s; this.stateT = 0; } }
  // Each animal keeps to its own stretch of ground: the group's range, shifted along by its place in the group.
  goTo(x, then, delay = 0, trick = null) {
    // Each trip also takes the animal a little nearer or farther, so it moves through the scene and not along a line.
    if (!this.flyer && !this.roost) this.dzTo = Math.sin(x * 0.37 + this.seedPhase * 7);
    const off = this.spacing * this.slot; this.plan = { x: clamp(x, this.low + off, this.high + off), then: then || "rest", delay, started: false, trick }; this.pose = null;
  }
  think(dt) {
    const w = this.world, fx = WEATHER[w.mood] || {};
    if (this.plan) {
      const p = this.plan;
      if (p.delay > 0) { p.delay -= dt; return; }
      if (!p.started) {
        // Already there: do the thing without setting off.
        if (Math.abs(p.x - this.x) < Math.max(2, this.size * 0.03) && !this.airborne) { this.plan = null; if (p.then !== "rest") this.act(p.then); if (p.trick && p.then !== "sleep") { this.startTrick(p.trick); this.wait = Math.max(this.wait, 2.6); }   /* the spot still puts on its show (as in arrive), and the animal stays for all of it */ return; }
        p.started = true; this.setState("move"); this.asleep = 0;
      }
      return;
    }
    if (this.state === "eat" || this.state === "special" || this.state === "sleep" || this.state === "hop") {
      if (this.stateT > this.hold) { this.pose = null; this.setState("rest"); this.wait = 2 + this.rand() * 4; }
      return;
    }
    if (this.leader) return; // followers copy their leader (see World.direct)
    if (w.chars.some((c) => c.leader === this && c.plan)) return; // wait for the group to catch up before the next idea
    this.wait -= dt;
    if (this.wait > 0) return;
    const r = this.rand(), night = w.mood === "clearNight";
    this.count++;
    if (night && this.count % 3 === 0) w.direct(this, "sleep");
    else if (r < 0.55) {
      // A proper walk: somewhere at least a short way off, when there is room.
      let x = this.x;
      for (let i = 0; i < 5 && Math.abs(x - this.x) < this.size * 0.4; i++) x = this.low + (this.high - this.low) * this.rand();
      w.direct(this, "go", x);
    }
    else if (r < 0.78) w.direct(this, "eat");
    else w.direct(this, "special");
    this.wait = (2.5 + this.rand() * 4) / (fx.sleepy ? 0.8 : 1);
  }
  act(what) {
    const jumps = !this.flyer && this.shape !== "snake";   // birds, bats and snakes do not jump: they bob or rear up
    if (what === "hop" && jumps) this.dropAccessory(); // a hat stays on for walking, eating and naps; only a jump shakes it off
    if (what === "sleep") { this.setState("sleep"); this.hold = 9 + this.rand() * 3; }
    else if (what === "hop") { this.setState("hop"); this.hold = 0.9; if (jumps) this.jump(0.55); else this.nod = 0.7; }
    else if (what === "eat" || what === "special") { this.setState(what); this.hold = 4; this.pose = this.body.sprite && !this.photo ? { cell: what === "eat" ? 3 : 4 } : null; }   // a photograph has no other pose to change to
    else { this.setState("rest"); }
  }
  // A fidget's own little hop. With reduced motion (world.quiet) nobody leaves the ground by itself: it is a small stretch instead.
  bounce(power) { if (this.world.quiet) this.squash.v = 1.6; else this.jump(power); }
  jump(power) { if (!this.airborne && !this.flyer && this.shape !== "snake") { this.vy = this.g * 0.33 * power; this.airborne = true; this.squash.v = 3; } }
  poke() { if (!this.flyer && this.shape !== "snake") this.dropAccessory(); if (this.state === "sleep") { this.setState("rest"); this.pose = null; this.asleep = 0; } this.jump(0.7); if (this.body.wag != null) this.body.wag = 1.5; this.nod = -0.3; }
  dropAccessory() {
    if (!this.accessoryOn) return;
    this.accessoryOn = false;
    const a = this.accessoryPoint();
    this.world.props.push(keepHat(this, { kind: ACCESSORY[this.restCell], x: a.x, y: a.y, vx: -this.facing * this.size * 0.75 + this.wind * this.size, vy: -this.size * 0.9, rot: 0, vr: (this.rand() - 0.5) * 4, s: this.size * 0.34, t: 0, ground: this.world.ground(this.d) }));
  }
  // The drawer of this animal's 3D model, when the model is what is drawn just now; otherwise null.
  get solid() { const s = this.world.solid; return s && this.life && this.poseMix < 0.02 && s.ready(this) ? s : null; }
  // Where the 3D model stands: the point on the ground under the animal (a bat: the middle of its body), with the
  // same shiver, lean and squash as the flat puppet. The model turns by itself, so there is no mirroring here.
  solidPlace() {
    const dz = this.dz || 0, near = 1 + 0.07 * dz, sq = this.squash.x, gy = this.world.ground(this.d) + dz * this.size * 0.07;
    const hu = 0.035 * (this.hunch || 0);
    return { x: this.x + (this.shiver ? Math.sin(this.t * 70) * this.size * 0.006 * this.shiver : 0), y: gy - (this.hung ? lerp(this.y, this.perchY, this.body.hang || 0) : this.y),
      lean: this.leanNow(), sx: (2 - sq) * near * (1 + hu * 0.5), sy: sq * near * (1 - 0.55 * (this.duck || 0)) * (1 - hu) };
  }
  accessoryPoint() {
    // On a 3D model the hat sits on the model's own skull, wherever the pose and the turn have put it.
    const solid = this.solid, crown = solid && solid.crown(this, this.solidPlace());
    if (crown) return { x: crown.x, y: crown.y, rot: 0 };
    const h = this.body.headAnchor && this.body.headAnchor(); const gy = this.world.ground(this.d);
    if (!h) return { x: this.x, y: gy - this.size * 0.8, rot: 0, none: true };
    return { x: this.x + h.x * this.k * this.facing, y: gy - this.y + h.y * this.k, rot: h.rot * this.facing };
  }
  // ---- eating and the special behaviour, acted out by the puppet (called every step while they last)
  perform() {
    const plan = this.rig.plan, eat = this.state === "eat", t = this.stateT, b = this.body;
    const beat = (every) => Math.floor(t / every) !== Math.floor((t - STEP) / every);   // true once every `every` seconds
    // A photograph acts with its whole body: it dips again and again to eat, and stretches up tall for its special.
    if (this.photo) { if (eat) { if (beat(0.8)) this.nod = 0.5; } else if (beat(1.3)) { this.squash.v = 3; this.nod = -0.4; } return; }
    if (plan === "quad") {
      if (eat) this.sniff = 0.3;                                                   // head down, chewing
      else { this.sit = 0.6; if (beat(0.9)) b.wag = 0.7; this.lookBias = Math.sin(t * 2.2); this.lookHold = 0.3; if (beat(1.6)) this.nod = -0.35; }
    } else if (plan === "frog") {
      if (eat) { if (beat(1.0)) { this.nod = 0.55; this.reachT = 0.5; this.squash.v += 1.5; } this.gulp = 1; }   // lunge and swallow
      else { this.gulp = 1.6; if (beat(1.3)) this.stretch = 0.9; if (t > 2.6 && t < 2.7 && this.id !== "golden") this.jump(0.45); }   /* the golden frog keeps waving: its semaphore is the special */
    } else if (plan === "bird") {
      if (eat) this.peck = 0.6;
      else { if (beat(1.4)) this.wingStretch = 0.9; if (beat(0.7)) this.nod = -0.4; if (b.tail && beat(0.5)) b.tail.v += 6; }
    } else if (plan === "bat") {
      if (eat) { if (beat(0.45)) this.nod = 0.5; }
      else { if (beat(1.5)) this.wingStretch = 0.9; if (beat(1.5) && b.sway) b.sway.v += 2; }
    } else if (plan === "snake") {
      if (eat) { if (beat(0.5)) b.tongue = 0.3; if (beat(1.2)) this.nod = -0.5; }
      else { this.nod = 0.9 + 0.25 * Math.sin(t * 3); this.ripple = 0.3; }                // rear up and sway
    }
  }
  // ---- fidgets: the small things a resting animal does, so it is never a statue
  fidget(dt) {
    this.fidT -= dt;
    if (this.fidT > 0) return;
    const r = this.rand(), plan = this.rig.plan, b = this.body;
    this.fidT = 1.1 + this.rand() * 2.2;
    if (this.photo) {
      if (r < 0.4) this.nod = 0.35;                                                   // dip the head end
      else if (r < 0.7) this.squash.v = 1.6;                                          // a little stretch
      else if (r < 0.9) { this.lookBias = this.rand() < 0.5 ? -1 : 1; this.lookHold = 1; }   // look round
      else if (!this.flyer && this.shape !== "snake") this.bounce(0.18);              // a little bounce
      return;
    }
    if (plan === "quad") {
      if (r < 0.28) { this.lookBias = (this.rand() < 0.5 ? -1 : 1) * (0.5 + this.rand() * 0.5); this.lookHold = 1.2 + this.rand(); }  // look round
      else if (r < 0.5) { this.sniff = 1.1; }                                         // sniff the ground
      else if (r < 0.68) { b.wag = 1.4; }                                             // swish the tail
      else if (r < 0.82) { this.sit = 2.5 + this.rand() * 2.5; }                      // sit down for a bit
      else if (r < 0.92) { this.scratch = 1.2; }                                      // scratch with a back leg
      else this.bounce(0.22);                                                        // a little bounce
    } else if (plan === "frog") {
      if (r < 0.35) this.gulp = 1.6;                                                  // throat pumping
      else if (r < 0.55) { this.stretch = 0.9; }                                      // stretch a back leg
      else if (r < 0.75) { this.reachT = 0.8; }                                       // lift an arm, shuffle
      else if (r < 0.9) { this.body.blink = 0.4; this.nod = 0.25; }                   // slow blink and a bob
      else this.bounce(0.3);                                                         // hop on the spot
    } else if (plan === "bird") {
      if (r < 0.35) this.peck = 0.9;                                                  // peck at the ground
      else if (r < 0.6) { if (b.tail) b.tail.v += 9; }                                // flick the tail
      else if (r < 0.8) this.wingStretch = 0.9;                                       // stretch the wings
      else { this.lookBias = this.rand() < 0.5 ? -1 : 1; this.lookHold = 0.8; this.nod = -0.25; }
    } else if (plan === "bat") {
      if (r < 0.5) { if (b.sway) b.sway.v += (this.rand() < 0.5 ? -1 : 1) * 2.2; }    // swing on the twig
      else if (r < 0.8) this.wingStretch = 0.8;                                       // unfold a wing a little
      else this.nod = 0.5;
    } else if (plan === "snake") {
      if (r < 0.45) b.tongue = 0.4;                                                   // taste the air
      else if (r < 0.8) { this.nod = 0.6; }                                           // raise the head
      else this.ripple = 1.5;                                                         // a slow ripple down the body
    }
  }
  // ---- movement
  steer(dt) {
    const p = this.plan && this.plan.started ? this.plan : null;
    const fx = WEATHER[this.world.mood] || {}, top = this.pace * (fx.slow || 1);
    let want = 0, arrived = false;
    if (p) {
      const dist = p.x - this.x, dir = Math.sign(dist) || 1;
      if (Math.abs(dist) < Math.max(1.5, this.size * 0.02) && (!this.airborne || this.flyer)) arrived = true;
      // A walker that has just stepped past its place is there: it does not shuffle backwards to the exact spot.
      if (!this.flyer && !this.airborne && p.side && dir !== p.side && Math.abs(dist) < this.size * 0.25) arrived = true;
      p.side = dir;
      // A bat with a roost only visits: it flies out to the place, turns and comes home to hang up again.
      if (arrived && this.roost && !p.back) {
        p.back = true; p.x = this.roost.x; this.trip = Math.max(Math.abs(p.x - this.x), 1); arrived = false;
        const home = Math.sign(p.x - this.x); if (home) this.face(home);   // it turns for home at once, however near home is
      }
      else {
        if (dir !== this.facing && Math.abs(dist) > this.size * (this.airborne && this.flyer ? 0.7 : 0.05)) { /* a flyer that overshoots a little drifts back; it does not spin round */ this.face(dir); }
        want = dir * Math.min(top, Math.abs(dist) * 2.6 + top * 0.12);
      }
    }
    // A bird on the ground goes a short way on foot (a crow walks, a kingfisher hops along): it only takes off for a real trip.
    const foot = !!p && this.rig.plan === "bird" && (p.foot != null ? p.foot : (p.foot = !this.airborne && !this.hung && Math.abs(p.x - this.x) < this.size * (this.id === "sihek" ? 0.45 : 0.8)));   /* a crow walks a few steps; a kingfisher hardly ever does */
    if (foot) want = clamp(want, -this.size * 0.48, this.size * 0.48);
    if (this.flyer && !foot) this.fly(dt, p, want, arrived);
    else if (this.rig.plan === "frog" && this.move === "hop" || (this.rig.plan === "sprite" && this.move === "hop")) this.hopAlong(dt, p, arrived);
    else {
      const before = this.vx;
      this.vx = approach(this.vx, want, this.move === "run" ? 5 : 7, dt);
      this.ax = dt > 0 ? (this.vx - before) / (dt * (top + 1e-6)) : 0;   // (no time passing, as when the scene is settled: no push)
      this.x += this.vx * dt;
      if (arrived && Math.abs(this.vx) < top * 0.08) this.arrive();
    }
    // Gravity for anything that left the ground without wings.
    if (this.airborne && !this.flyer) {
      this.vy -= this.g * dt; this.y += this.vy * dt;
      if (this.y <= 0 && this.vy < 0) { this.y = 0; this.airborne = false; this.squash.v -= clamp(-this.vy / this.g, 0, 1) * 9; this.vy = 0; if (this.hopping) { this.vx = 0; this.hopping = false; this.hopPause = 0.18 + this.rand() * 0.35; } }
    }
    this.x = clamp(this.x, 0, this.world.W);
  }
  hopAlong(dt, p, arrived) {
    if (this.airborne) { this.x += this.vx * dt; return; }
    if (arrived || !p) { this.vx = 0; this.crouch = approach(this.crouch, 0, 12, dt); this.launch = 0; if (arrived) this.arrive(); return; }
    if (this.hopPause > 0) { this.hopPause -= dt; this.crouch = approach(this.crouch, this.hopPause < 0.14 ? 1 : 0, 26, dt); return; }
    // Crouch, then the legs unfold and throw the body along a real arc.
    if (this.launch < 1) { this.crouch = approach(this.crouch, 0, 30, dt); if (this.flipTo) { this.launch = 0; return; }   /* it finishes turning round before it leaps */ this.launch = Math.min(1, this.launch + dt / 0.1); return; }
    const dist = p.x - this.x, len = Math.min(Math.abs(dist), this.size * (0.75 + this.rand() * 0.5)), T = 0.34 + 0.2 * (len / (this.size * 1.25));
    this.vx = Math.sign(dist) * len / T; this.vy = this.g * T / 2; this.airborne = true; this.hopping = true; this.launch = 0; this.squash.v = 2.5;
  }
  fly(dt, p, want, arrived) {
    const perchY = this.hung || this.hover ? this.perchY : 0, cruise = this.size * 1.05;
    if (p && !arrived) {
      if (!this.airborne) { this.airborne = true; this.vy = this.hung ? -this.size * 0.6 : this.hover ? this.size * 0.4 : this.size * 1.6; this.trip = Math.max(Math.abs(p.x - this.x), 1); }
      const dist = Math.abs(p.x - this.x), near = clamp(dist / (this.size * 1.4), 0, 1);
      this.landing = !this.hung && dist < this.size * 1.1 && dist < this.trip * 0.6;
      // Birds climb to a cruising height and come down to land; bats let go, swoop low and swing back up to the twig.
      const done = 1 - clamp(dist / this.trip, 0, 1);
      const targetY = this.hung ? perchY + this.size * (this.roost ? 0.7 : -0.28) * Math.sin(Math.PI * done) : lerp(perchY, cruise, smooth(near * 1.3));
      const before = this.vx;
      this.vx = approach(this.vx, want, 3.2, dt); this.ax = dt > 0 ? (this.vx - before) / (dt * (this.pace + 1e-6)) : 0;
      this.vy = approach(this.vy, (targetY - this.y) * 3.2, 5, dt);
      this.x += this.vx * dt; this.y += this.vy * dt;
      if (this.y < this.size * 0.3 && this.hung) this.y = this.size * 0.3;
      // A bird that touches the ground on its way in has landed: it stops there, it does not skid past and drift back.
      if (!this.hung && this.y <= 0 && this.landing && this.vy <= 0) {
        this.y = 0; this.vy = 0; this.vx = 0; this.airborne = false; this.squash.v -= 2; this.arrive(); return;
      }
      if (!this.hung && this.y < 0) { this.y = 0; }
    } else if (this.airborne) {
      // Arrived (or nowhere to go): settle onto the perch.
      this.landing = true;
      this.vx = approach(this.vx, 0, 6, dt); this.x += this.vx * dt;
      this.vy = approach(this.vy, (perchY - this.y) * 5, 8, dt); this.y += this.vy * dt;
      if (Math.abs(this.y - perchY) < this.size * 0.03 && Math.abs(this.vx) < this.pace * 0.1) {
        this.y = perchY; this.vy = 0; this.vx = 0; this.airborne = false; this.squash.v -= 2;
        if (this.body.sway) this.body.sway.v += this.facing * 2.5;
        if (arrived) this.arrive();
      }
    }
  }
  // ---- what happens at a secret spot: each kind of place has its own little show
  // splash (water), shake (a tree), peek (a bush or flowers), twirl (a rock, a log, open ground)
  startTrick(kind) { this.trick = { kind, t: 0, beat: -1 }; this.hold = Math.max(this.hold || 0, 2.6); this.pose = null; }
  runTrick(dt) {
    const k = this.trick, w = this.world, jumps = !this.flyer && this.shape !== "snake";
    k.t += dt;
    const beat = (times) => { let n = -1; for (const at of times) if (k.t >= at) n++; if (n > k.beat) { k.beat = n; return true; } return false; };
    if (k.kind === "splash") {            // three bouncy stomps, water flying each time
      if (beat([0.05, 0.6, 1.15])) { this.squash.v = -4; if (jumps) this.jump(0.4); else this.nod = 0.6; w.burst(this, "water", 12); }
    } else if (k.kind === "shake") {      // stretch up tall and look into the branches; leaves come fluttering down
      if (beat([0.05, 0.7, 1.4])) { this.squash.v = 3; this.nod = -0.55; w.burst(this, "leaf", 6); }
    } else if (k.kind === "peek") {       // duck right down out of sight, then pop up in a puff of petals
      this.duck = approach(this.duck || 0, k.t < 0.9 ? 1 : 0, k.t < 0.9 ? 9 : 22, dt);
      if (beat([0.9])) { if (jumps) this.jump(0.85); else this.nod = -0.6; this.squash.v = 4; w.burst(this, "petal", 12); }
    } else if (k.kind === "twirl") {      // spin right round, twice, with a shower of stars
      if (beat([0.05, 0.5, 0.95, 1.4])) { if (this.rig.plan === "snake") this.ripple = 1.5; else this.face(-this.facing); if (k.beat % 2 === 0) w.burst(this, "star", 7); }
    } else if (k.kind === "party") partyBeat(this, beat, jumps);   // all four spots found (four-spot-celebration.js)
    stageTrick(this, k, dt);   // quiz rewards (stage-tricks.js); it leaves every other trick alone
    if (k.t > 2.2) { this.trick = null; this.duck = 0; }
  }
  // Ask to face the other way. A snake folds its body round instead, so it flips at once.
  face(dir) { if (dir === this.facing) { this.flipTo = 0; return; } if (this.rig.plan === "snake") { this.facing = dir; this.flipTo = 0; } else this.flipTo = dir; }
  arrive() { const p = this.plan; this.plan = null; this.vx = 0; if (p) { this.act(p.then); if (p.trick && p.then !== "sleep") this.startTrick(p.trick); } this.wait = Math.max(this.wait, 2 + this.rand() * 3); }
  // ---- one step of the simulation
  update(dt) {
    const w = this.world, fx = WEATHER[w.mood] || {};
    this.t += dt; this.stateT += dt;
    seekUpdate(this, dt);   // hide and seek (hideseek.js)
    this.think(dt);
    this.steer(dt);
    if (this.trick) { if (this.plan) { this.trick = null; this.duck = 0; } else this.runTrick(dt); }
    const resting = this.state === "rest" && !this.plan && !this.airborne && !this.trick;
    if (resting) this.fidget(dt);
    const acting = (!this.body.sprite || this.photo) && (this.state === "eat" || this.state === "special") && !this.airborne;
    if (acting) this.perform();
    for (const key of ["sniff", "sit", "scratch", "gulp", "stretch", "reachT", "peck", "wingStretch", "ripple", "lookHold"]) this[key] = resting || acting ? Math.max(0, this[key] - dt) : 0;
    if (this.lookHold <= 0) this.lookBias = 0;
    // Accessories go on after a quiet moment and stay on while the animal walks, eats or naps; a tap or a jump
    // shakes one off, and it comes back at the next rest.
    this.restT = resting ? this.restT + dt : 0;
    const hatDown = fetchStep(this, resting);   // its hat lies on the ground: it walks over for that one (fetch-the-hat.js)
    if (resting && this.restT > 1.2 && this.restCell && !this.accessoryOn && !this.hung && !hatDown) this.accessoryOn = true;
    if (this.accessoryOn && (this.hung || (this.airborne && this.rig.plan === "bat"))) this.dropAccessory(); // bats fly and hang bare-headed
    this.asleep = approach(this.asleep, this.state === "sleep" ? 1 : 0, 3, dt);
    this.poseMix = approach(this.poseMix, this.pose ? 1 : 0, 9, dt);
    if (this.pose) this.lastPose = this.pose;
    spring(this.squash, 1, 160, 13, dt); this.squash.x = clamp(this.squash.x, 0.7, 1.3);
    if (Math.abs(this.vx) > this.pace * 0.06 && !this.airborne) this.dz = approach(this.dz || 0, this.dzTo || 0, 1.1, dt);
    // Turning round: the body narrows, flips at its thinnest, and widens again, so it reads as a turn and not a snap.
    // (A sloth turns round slowly; everyone else briskly.)
    const tr = (this.body.K && this.body.K.turn) || 1;
    if (this.flipTo && this.flipTo !== this.facing) { this.turn = approach(this.turn, 0, 16 * tr, dt); if (this.turn < 0.16) { this.facing = this.flipTo; this.flipTo = 0; } }
    else { this.flipTo = 0; this.turn = approach(this.turn, 1, 12 * tr, dt); }
    this.nod = approach(this.nod, 0, 4, dt);
    // Weather: wind leans and gusts, rain makes them shake dry, cold makes them shiver, heat slows the breath.
    this.wind = (fx.wind || 0) * (0.55 + 0.45 * Math.sin(w.time * 0.9 + this.seedPhase) * Math.sin(w.time * 2.3));
    this.pant = fx.pant || 0; this.breathRate = fx.pant ? 5 : this.asleep > 0.5 ? 1.3 : 2.2;
    // (Shaking dry: a little dip first, then the shake builds, slows and dies away, and the body settles with a bounce.)
    const wasShaking = this.shakeT > 0;
    if (fx.shake && resting) { this.shakeT -= dt; if (this.shakeT < -6 - this.rand() * 5) { this.shakeT = 0.7; w.splash(this); this.squash.v -= 1.2; } } else if (this.shakeT > 0) this.shakeT -= dt;
    if (this.shakeT > 0) this.shakePh += dt * (62 - 24 * (1 - this.shakeT / 0.7)); else if (wasShaking) this.squash.v += 1;
    // Shivering comes and goes in spells, easing in and out; a cold animal also hunches down a little.
    const shivering = fx.shiver && resting && Math.sin(this.t * 0.7 + this.seedPhase) > 0.3 ? 1 : 0;
    this.shiverAmt = approach(this.shiverAmt, shivering, shivering ? 5 : 2.5, dt);
    this.shiver = this.shiverAmt > 0.02 ? this.shiverAmt : 0;
    this.hunch = approach(this.hunch, fx.shiver && resting ? 1 : 0, 1.2, dt);
    // Leaning into the wind on a spring: a gust pushes it over a little too far, and it rights itself.
    spring2(this.leanS, this.wind * 0.07, 30, dampFor(30, 0.45), dt);
    // Blinks, now and then a double blink, and looking at whatever is going on nearby.
    const open = this.body.blink <= 0;
    this.body.blink -= dt; if (this.body.blink < -2.2 - this.rand() * 3.5) this.body.blink = 0.13;
    if (open && this.body.blink > 0 && this.idle() < 0.22) this.blinkAgain = 0.24;
    if (this.blinkAgain > 0) { this.blinkAgain -= dt; if (this.blinkAgain <= 0 && this.body.blink <= 0) this.body.blink = 0.1; }
    const target = w.interest(this);
    const lookTo = target == null ? this.lookBias * 0.9 : clamp((target - this.x) * this.facing / (this.size * 2), -1, 1) * -0.6;
    // An animal blinks as it turns its head to something new, as people and animals really do.
    if (Math.abs(lookTo - this.lookWas) > 0.45 && this.body.blink < -0.3 && this.asleep < 0.5) this.body.blink = 0.1;
    this.lookWas = lookTo;
    this.look = approach(this.look, lookTo, 4, dt);
    this.idleLife(dt, resting);
    if (resting && target != null && Math.sign(target - this.x) !== this.facing && Math.abs(target - this.x) > this.size * 0.6 && this.restT > 0.8) { this.face(-this.facing); }
    this.body.update(dt);
    this.flick = 0;   // (a twitch is one push: each body has taken it by now)
    this.heal();
  }
  // Small things a resting animal does without deciding to: a head tilt held for a while, a quick twitch (an ear
  // flick, a shake at a fly), all on its own random numbers. Reduced motion keeps the tilts, smaller, and no twitches.
  idleLife(dt, resting) {
    const quiet = !!this.world.quiet, awake = resting && this.asleep < 0.3 && !this.startle;
    this.microT -= dt;
    if (this.microT <= 0) {
      const r = this.idle(); this.microT = 1.4 + this.idle() * 3.4;
      if (awake) {
        if (r < 0.42) this.tiltTo = (this.idle() - 0.5) * 0.26;
        else if (r < 0.62) this.tiltTo = 0;
        else if (r < 0.82 && !quiet) this.flick = this.idle() < 0.5 ? -1 : 1;
      }
    }
    if (!awake) this.tiltTo = 0;
    this.tilt = approach(this.tilt, this.tiltTo * (quiet ? 0.5 : 1), 2.6, dt);
  }
  // Nothing in an animal's movement may ever become "not a number" and stay that way (it would vanish from the
  // scene): anything broken goes back to standing quietly on the ground in its own stretch.
  heal() {
    if (Number.isFinite(this.x) && Number.isFinite(this.y) && Number.isFinite(this.vx) && Number.isFinite(this.vy) && Number.isFinite(this.squash.x) && Number.isFinite(this.squash.v)) return;
    this.x = Number.isFinite(this.x) ? this.x : clamp((this.low + this.high) / 2, 0, this.world.W); this.vx = 0; this.vy = 0; this.ax = 0;
    this.y = this.hung ? this.perchY || 0 : 0; this.airborne = false; this.squash.x = 1; this.squash.v = 0;
  }
  // How far the body leans this moment: into the wind, and to and fro while shaking itself dry.
  leanNow() {
    const shake = this.shakeT > 0 ? Math.sin(this.shakePh) * 0.1 * Math.sin(Math.PI * clamp(1 - this.shakeT / 0.7, 0, 1)) : 0;
    return (Number.isFinite(this.leanS.x) ? this.leanS.x : this.wind * 0.07) + shake;
  }
  box() {
    const dz = this.dz || 0, gy = this.world.ground(this.d) + dz * this.size * 0.07, h = Math.max(this.size * 0.5, this.body.top * this.k) * (1 + 0.07 * dz);
    if (this.hung) { const mid = gy - lerp(this.y, this.perchY, this.body.hang || 0); return { x: this.x, top: mid - this.size * 0.5, bottom: mid + this.size * 0.5, w: this.size }; }
    const bottom = gy - this.y;
    // A 3D model's top is its own head, so name tags, taps and sleepy Zs follow the model and not the hidden puppet.
    const solid = this.solid, crown = solid && solid.crown(this, this.solidPlace());
    const top = crown ? Math.min(crown.y, bottom - this.size * 0.3) : bottom - h;
    return { x: this.x, top, bottom, w: this.size };
  }
  // The drawn size of this animal's photograph in the body's 256-unit space (only once the picture has loaded).
  photoBox() {
    const im = this.sheet.img, cap = PHOTO_BOX[this.shape] || PHOTO_BOX.any, f = 256 * Math.min(cap[0] / im.naturalWidth, cap[1] / im.naturalHeight);
    return { w: im.naturalWidth * f, h: im.naturalHeight * f };
  }
  drawCell(ctx, cell, alpha) {
    // One cell of the 5 x 2 drawing sheet, standing on the origin, 256 units tall.
    if (!this.sheet.ok) {
      // A photograph that cannot be loaded must not leave an invisible animal: that one animal uses its drawing instead.
      if (this.photo && this.sheet.failed) { this.photo = false; this.sheet = picture(this.world.base + this.id + ".webp"); if (this.hover) { this.hover = false; if (!this.airborne) this.y = 0; } }
      return;
    }
    if (this.photo) {   // one photograph: every "cell" is the same picture, fitted into its body's box
      const pim = this.sheet.img, { w: pw, h: phh } = this.photoBox();
      ctx.save(); ctx.globalAlpha *= alpha; ctx.drawImage(pim, -pw / 2, -phh, pw, phh); ctx.restore(); return;
    }
    const im = this.sheet.img, cw = im.naturalWidth / 5, chh = im.naturalHeight / 2;
    ctx.save(); ctx.globalAlpha *= alpha; ctx.drawImage(im, (cell % 5) * cw, Math.floor(cell / 5) * chh, cw, chh, -128, -256, 256, 256); ctx.restore();
  }
  draw(ctx) {
    const dz = this.dz || 0, near = 1 + 0.07 * dz;   // nearer: a little lower on the ground and a little bigger
    const w = this.world, gy = w.ground(this.d) + dz * this.size * 0.07, sq = this.squash.x;
    // Looking round shows the body a little more from the front: it narrows slightly, like a three-quarter view.
    // (A photograph narrows far less: squeezing it reads as a stretched picture, not a turned head.)
    const yaw = 1 - (this.photo ? 0.05 : 0.12) * Math.min(1, Math.abs(this.look) / 0.6);
    const lean = this.leanNow();
    const jitter = this.shiver ? Math.sin(this.t * 70) * this.size * 0.006 * this.shiver : 0;
    // Hunched against the cold; and in the middle of turning round the body dips a little, its weight shifting.
    const hu = 0.035 * (this.hunch || 0), dip = 1 - 0.05 * (1 - clamp(this.turn, 0, 1)) * (this.hung ? 0 : 1);
    // Shadow on the ground: smaller and fainter the higher the animal is.
    const air = clamp(Math.abs(this.y) / (this.size * 1.2), 0, 1);
    // A photograph's shadow is as wide as its picture and a little stronger, so it sits on the ground.
    const rx = this.photo && this.sheet.ok ? (this.photoBox().w / 256) * this.size * 0.42 : this.size * (this.rig.plan === "snake" ? 0.5 : 0.32);
    ctx.save(); ctx.globalAlpha *= (this.rig.plan === "snake" ? 0 : this.photo ? 0.28 : 0.2) * (1 - 0.6 * air);   /* a snake lays its own shadow along its whole body */ ctx.fillStyle = "#000"; ctx.beginPath();
    ctx.ellipse(this.x, gy + this.size * 0.01, rx * (1 - 0.4 * air), this.size * 0.045 * (1 - 0.4 * air), 0, 0, TAU); ctx.fill(); ctx.restore();
    // Lifelike in true 3D: the model is posed from this same engine state and drawn where the puppet would stand.
    // If it cannot be drawn this frame (see scene3d.js) nothing has been drawn yet, and the puppet is drawn below.
    const solid = this.solid;
    this.solidDrawn = !!solid && solid.draw(ctx, this, this.solidPlace());
    ctx.save();
    ctx.translate(this.x + jitter, gy - (this.hung ? 0 : this.y));
    ctx.rotate(lean);
    ctx.scale(this.facing * this.turn * yaw * (2 - sq) * near * (1 + hu * 0.5), sq * near * (1 - 0.55 * (this.duck || 0)) * (1 - hu) * dip);
    const mix = this.poseMix;
    if (this.solidDrawn) {
      // (A hat on a 3D model is drawn after this, in scene space: the model's head is not in the puppet's space.)
    } else if (mix < 0.98 && !(this.body.sprite && mix > 0.5)) {
      ctx.save(); ctx.globalAlpha *= 1 - mix; ctx.scale(this.k, this.k); this.body.draw(ctx);
      // The accessory is drawn in the body's own space: it squashes, leans, shivers, turns and mirrors with the head.
      const h = this.accessoryOn && mix < 0.5 && this.partsPic.ok && this.body.headAnchor ? this.body.headAnchor() : null;
      if (h) drawProp(ctx, ACCESSORY[this.restCell], h.x, h.y, h.rot, (this.size * 0.34) / this.k, 1);
      ctx.restore();
    }
    if (mix > 0.02 && this.lastPose) {
      const s = (this.size / 256) * (0.9 + 0.1 * mix), breathe = 1 + Math.sin(this.t * 2.4 + this.seedPhase) * 0.015;
      ctx.save(); ctx.scale(s, s * breathe); this.drawCell(ctx, this.lastPose.cell, this.body.sprite ? 1 : mix); ctx.restore();
    }
    ctx.restore();
    if (this.solidDrawn && this.accessoryOn) { const a = this.accessoryPoint(); if (!a.none) drawProp(ctx, ACCESSORY[this.restCell], a.x, a.y, a.rot, this.size * 0.34, 1); }
    if (this.asleep > 0.6) { // sleepy Zs
      const z = (this.t * 0.5) % 1, b = this.box();
      ctx.save(); ctx.globalAlpha *= Math.sin(Math.PI * z) * 0.9; ctx.fillStyle = "#fff"; ctx.font = `bold ${Math.round(this.size * (0.13 + 0.08 * z))}px system-ui, sans-serif`;
      ctx.fillText("z", this.x + this.facing * this.size * (0.2 + 0.12 * z), b.top - this.size * (0.12 + 0.25 * z));   // above the nightcap, not across it
      ctx.restore();
    }
  }
}

// The little bits a secret spot throws into the air. g: gravity, up and spread: launch speed, all as shares of the animal's size.
const BITS = {
  water: { g: 6.5, up: 2.6, spread: 2.4, life: 0.9, cols: ["#d8f0ff", "#a9dcf7", "#ffffff"] },
  leaf: { g: 0.9, up: 0, spread: 0, life: 2.0, sway: 0.9, drag: 0.6, cols: ["#8fc86a", "#5fa855", "#b9dc86", "#e2b55a"] },
  petal: { g: 1.4, up: 1.9, spread: 2.2, life: 1.6, sway: 0.6, drag: 1.6, cols: ["#f7a8c0", "#ffd3de", "#f6c15c", "#ffffff"] },
  star: { g: -0.5, up: 1.5, spread: 2.0, life: 1.3, drag: 2.2, cols: ["#ffe27a", "#fff3b8", "#ffd04d"] },
};
// The four small accessories, drawn by the engine so they can sit on a moving head and fall off with physics.
// Painted like the animals: soft shapes, a light side and a shaded side, and no dark outlines.
// Their colour blends are made once for each canvas and used again (a blend belongs to the canvas that made it).
const propBlends = typeof WeakMap === "function" ? new WeakMap() : null;
function propBlend(ctx, light, deep, box) {
  let map = propBlends && propBlends.get(ctx);
  if (propBlends && !map) { map = new Map(); try { propBlends.set(ctx, map); } catch (e) { map = null; } }
  const key = map ? light + deep + box[0] + "," + box[1] + "," + box[2] + "," + box[3] : "";
  let g = map ? map.get(key) : null;
  if (!g) { g = ctx.createLinearGradient(box[0], box[1], box[2], box[3]); g.addColorStop(0, light); g.addColorStop(1, deep); if (map) map.set(key, g); }
  return g;
}
const PROP_BOX = [-20, -22, 20, 6];
function drawProp(ctx, kind, x, y, rot, s, alpha) {
  ctx.save(); ctx.translate(x, y); ctx.rotate(rot); ctx.scale(s / 40, s / 40); ctx.globalAlpha *= alpha; ctx.lineJoin = "round"; ctx.lineCap = "round";
  // A shape filled from a light colour (top left) to a deeper one (bottom right), with a soft darker edge of its own hue.
  const paint = (light, deep, make, box = PROP_BOX) => {
    const g = propBlend(ctx, light, deep, box);
    ctx.beginPath(); make(); ctx.fillStyle = g; ctx.fill();
    ctx.save(); ctx.globalAlpha *= 0.35; ctx.lineWidth = 1; ctx.strokeStyle = deep; ctx.stroke(); ctx.restore();
  };
  const shine = (cx, cy, rx, ry, a = 0.35) => { ctx.save(); ctx.globalAlpha *= a; ctx.fillStyle = "#fff"; ctx.beginPath(); ctx.ellipse(cx, cy, rx, ry, -0.4, 0, TAU); ctx.fill(); ctx.restore(); };
  const shade = (make, a = 0.16) => { ctx.save(); ctx.globalAlpha *= a; ctx.fillStyle = "#2a1c10"; ctx.beginPath(); make(); ctx.fill(); ctx.restore(); };
  if (kind === "hat") {            // a woven straw sun hat with a ribbon
    paint("#f6dc9a", "#d9a94e", () => ctx.ellipse(0, 0, 20, 5.2, 0, 0, TAU), [-20, -5, 20, 6]);
    shade(() => ctx.ellipse(0, 0.6, 11.5, 3, 0, 0, TAU));
    paint("#f8e3ad", "#dcae58", () => { ctx.moveTo(-10.5, 0); ctx.bezierCurveTo(-10.5, -9, -8, -15.5, 0, -15.5); ctx.bezierCurveTo(8, -15.5, 10.5, -9, 10.5, 0); ctx.quadraticCurveTo(0, 3, -10.5, 0); });
    paint("#e8806a", "#c65a48", () => { ctx.moveTo(-10.6, -1); ctx.quadraticCurveTo(0, 2.2, 10.6, -1); ctx.lineTo(10.4, -4.4); ctx.quadraticCurveTo(0, -1.2, -10.4, -4.4); ctx.closePath(); }, [-10, -5, 10, 2]);
    shine(-4, -10.5, 3.2, 1.8);
  } else if (kind === "leaf") {    // a big leaf held over the head as an umbrella
    ctx.save(); ctx.strokeStyle = "#5f8f4e"; ctx.lineWidth = 2.2; ctx.beginPath(); ctx.moveTo(-6, 6); ctx.quadraticCurveTo(-5, -2, -2, -9); ctx.stroke(); ctx.restore();
    paint("#a6d67c", "#4f9a55", () => { ctx.moveTo(-23, -8); ctx.bezierCurveTo(-12, -26, 8, -27, 23, -12); ctx.bezierCurveTo(8, -6, -8, -4, -23, -8); }, [-22, -28, 22, -4]);
    ctx.save(); ctx.globalAlpha *= 0.4; ctx.strokeStyle = "#e3f4c8"; ctx.lineWidth = 1.1; ctx.beginPath(); ctx.moveTo(-21, -9); ctx.quadraticCurveTo(0, -17, 21, -12.5); ctx.stroke(); ctx.restore();
    shine(-6, -18, 5, 1.8, 0.25);
  } else if (kind === "scarf") {   // a knitted winter hat with a bobble
    paint("#ef8f7c", "#c9564c", () => { ctx.moveTo(-11.5, -1); ctx.bezierCurveTo(-11.5, -10, -8, -16.5, 0, -16.5); ctx.bezierCurveTo(8, -16.5, 11.5, -10, 11.5, -1); ctx.closePath(); });
    paint("#fff8ee", "#e9d8c4", () => ctx.roundRect(-13, -4, 26, 6.4, 3.2), [-13, -4, 13, 3]);
    paint("#fffaf2", "#e6d5c0", () => ctx.arc(0, -19, 4.4, 0, TAU), [-4, -23, 4, -15]);
    shine(-4.5, -11.5, 3, 1.7, 0.3);
  } else if (kind === "nightcap") { // a soft sleeping cap that flops to one side
    paint("#a9b4ee", "#6f7bcf", () => { ctx.moveTo(-11.5, -1); ctx.bezierCurveTo(-9, -17, 2, -21, 15, -14.5); ctx.bezierCurveTo(8, -11, 10.5, -6, 11.5, -1); ctx.closePath(); });
    paint("#fffaf2", "#e3d6ec", () => ctx.arc(15.5, -14, 3.9, 0, TAU), [12, -18, 19, -10]);
    paint("#fff8ee", "#e4d9ea", () => ctx.roundRect(-13, -4, 26, 6.4, 3.2), [-13, -4, 13, 3]);
    shine(-4, -11, 3, 1.6, 0.3);
  }
  ctx.restore();
}

// An animal whose movement or drawing went wrong: it is said once (for whoever is looking at the console), the
// animal is put back on its feet, and the scene carries on.
function oops(c, e) {
  try { c.heal(); } catch (e2) { /* nothing more to be done */ }
  if (c.err++ === 0 && typeof console !== "undefined") console.warn("critters: " + c.id + ": " + (e && e.message));
}

// ---------------------------------------------------------------- the world
export class World {
  // solid: the drawer of true 3D models (scene3d.js), or null. Where it has a finished model of a lifelike animal
  // and the device can draw it, that model is drawn in place of the flat puppet. It never changes what an animal does.
  constructor({ seed = 1, base = "sprites/", rigs = null, photos = null, lifeRigs = null, solid = null } = {}) {
    this.seed = seed; this.base = base; this.rigs = rigs; this.photos = photos; this.lifeRigs = lifeRigs; this.solid = solid; this.chars = []; this.props = []; this.drops = [];
    this.W = 400; this.ground = () => 300; this.mood = "sunny"; this.time = 0; this.acc = 0; this.poi = null; this.rand = makeRng(seed ^ 0x9e3779b9);
  }
  // members: [{ id, kind, move, size, d, home (0..1), low, high (0..1), leaderId, index, spacing (0..1) }]
  // roost: { x, y } in scene pixels, the spot in the picture where bats hang (optional).
  setCast(members, { W, ground, sizeOf, roost = null }) {
    const old = new Map(this.chars.map((c) => [c.id, c]));
    const oldW = this.W; this.W = W; this.ground = ground;
    this.chars = members.map((m) => {
      const bat = this.rigs && this.rigs[m.id] && this.rigs[m.id].plan === "bat";
      const size = sizeOf(m) * (bat ? 0.62 : 1), home = bat && roost && !(this.photos && this.photos.has(m.id) && !(this.lifeRigs && this.lifeRigs[m.id])) ? { x: roost.x + m.index * size * 0.55, h: Math.max(size * 0.5, ground(m.d) - roost.y) } : null;
      const spec = { id: m.id, kind: m.kind, move: m.leaderMove || m.move, size, d: m.d, low: m.low * W, high: m.high * W, slot: m.index, spacing: m.spacing * W,
        x: home ? home.x : clamp((m.home + m.spacing * m.index) * W, 0, W), facing: m.index % 2 ? -1 : 1, roost: home };
      const c = old.get(m.id);
      // (A photograph's rig is only a stand-in, so it is known by being a photograph: kept while this world still
      // shows that animal as one. One whose picture failed is off the list, and is built again as its drawn puppet.)
      const life = (this.lifeRigs && this.lifeRigs[m.id]) || null;
      if (c && (c.photo ? !life && !!(this.photos && this.photos.has(m.id)) : c.rig === (life || (this.rigs && this.rigs[m.id]) || c.rig))) { const rel = c.x / (oldW || W); Object.assign(c, { d: m.d, low: spec.low, high: spec.high, spacing: spec.spacing, roost: home }); c.x = home && !c.airborne && !c.plan ? home.x : rel * W; if (c.plan) c.plan.x = c.plan.back && home ? home.x : (c.plan.x / (oldW || W)) * W; c.resize(size); return c; }
      return new Character(this, spec);
    });
    for (const [i, m] of members.entries()) this.chars[i].leader = m.index ? this.chars.find((c) => c.id === m.leaderId) || null : null;
  }
  setMood(mood) { if (mood !== this.mood) { this.mood = mood; this.props = []; for (const c of this.chars) if (c.accessoryOn) c.accessoryOn = false; } }
  // A leader decides; its followers do the same a moment later, beside it.
  direct(leader, what, x) {
    const group = this.chars.filter((c) => c === leader || c.leader === leader);
    for (const c of group) {
      // Followers stand to the leader's right. Going right, the one at the far end sets off first and the leader
      // last; going left, the leader first. Nobody has to walk through a friend who has not moved yet.
      const last = Math.max(...group.map((k) => k.slot)), right = what === "go" && x > leader.x;
      const delay = right ? 0.35 * (last - c.slot) + (c.slot === last ? 0 : c.rand() * 0.2) : c === leader ? 0 : 0.35 * c.slot + c.rand() * 0.3;
      if (what === "go") c.goTo(x + c.spacing * c.slot, "rest", delay);
      else if (c === leader) c.act(what);
      else if (c.state === "sleep" && what !== "sleep") continue; // let a sleeping friend sleep
      else { c.plan = null; c.act(what === "special" && c.rand() < 0.5 ? "eat" : what); if (what === "sleep") c.hold = leader.hold - 0.3 * c.slot; } // a group naps and wakes together
    }
  }
  // Everyone goes to a place, then does something there. Used by the hidden spots and by taps on the ground.
  sendAll(x, then, instant, trick = null) {
    this.poi = { x, t: this.time };
    trick = planParty(this, instant, trick);   // a party is run by the world, so the animals take turns
    for (const c of this.chars) {
      const tx = clamp(x, c.low, c.high) + c.spacing * c.slot;
      if (instant) {
        if (c.roost) { c.plan = null; continue; }   // with the scene still, a bat stays on its branch: there is nothing to hang from at the spot
        c.x = tx; c.plan = null; c.vx = 0; c.setState("rest");
      }
      else {
        if (c.state === "sleep") c.setState("rest"); c.pose = null;
        // Going right, the friend at the far end of a group leads off; going left, the leader does (see direct).
        const lead = c.leader || c, last = this.chars.reduce((n, k) => (k === lead || k.leader === lead ? Math.max(n, k.slot) : n), 0);
        const right = clamp(x, lead.low, lead.high) > lead.x, order = right ? last - c.slot : c.slot;
        c.goTo(tx, then, order ? 0.3 * order + c.rand() * 0.25 : c.rand() * 0.15, trick);
      }
    }
  }
  // Copycat wave: a tapped animal jumps, and the friends in its group jump after it one by one, nearest first, 0.3 s
  // apart (the same slot delay sendAll uses). A sleeping friend is left asleep. wave false (reduced motion) taps only the one.
  wave = [];
  poke(id, wave = true) {
    const c = this.chars.find((k) => k.id === id); if (!c) return;
    c.poke(); this.poi = { x: c.x, t: this.time };
    const lead = c.leader || c, near = (k) => Math.abs(k.slot - c.slot);
    this.wave = this.wave.filter((w) => (w.c.leader || w.c) !== lead);   // a new tap starts that group's wave again
    if (!wave) return;
    const friends = this.chars.filter((k) => k !== c && (k.leader || k) === lead && k.state !== "sleep" && !k.hidden && k.hideAt == null).sort((a, b) => near(a) - near(b) || a.slot - b.slot);
    friends.forEach((k, i) => this.wave.push({ c: k, t: 0.3 * (i + 1), from: c.id }));
  }
  copycats(dt) {
    for (const w of this.wave) { w.t -= dt; if (w.t <= 1e-6 && this.chars.includes(w.c) && w.c.state !== "sleep" && !w.c.hidden && w.c.hideAt == null) w.c.poke(); }   // a friend that is asleep or hiding (hide and seek) is left alone
    this.wave = this.wave.filter((w) => w.t > 1e-6);
  }
  // What an animal is looking at: a fresh tap, or the nearest animal that is on the move.
  interest(me) {
    if (this.poi && this.time - this.poi.t < 2.5) return this.poi.x;
    let best = null, bd = Infinity;
    for (const c of this.chars) if (c !== me && (Math.abs(c.vx) > 2 || c.airborne)) { const d = Math.abs(c.x - me.x); if (d < bd) { bd = d; best = c.x; } }
    return best;
  }
  // A puff of little painted bits around an animal: water, leaves, petals or stars (sizes are shares of the animal's size).
  burst(c, kind, n) {
    const b = BITS[kind], box = c.box(), s = c.size;
    for (let i = 0; i < n; i++) {
      const r = this.rand(), r2 = this.rand(), r3 = this.rand(), fromAbove = kind === "leaf";
      this.drops.push({ kind, s, t: 0, ph: r * 9, rot: r2 * TAU, vr: (r3 - 0.5) * (kind === "water" ? 0 : 7), col: b.cols[i % b.cols.length],
        x: c.x + (r - 0.5) * s * (fromAbove ? 1.3 : 0.6), y: fromAbove ? box.top - s * (0.5 + r2 * 0.5) : kind === "water" ? box.bottom - s * 0.05 : box.top + s * 0.25,
        vx: fromAbove ? (r3 - 0.5) * s * 0.3 : (r - 0.5) * s * b.spread, vy: fromAbove ? s * 0.2 : -(0.4 + r2 * 0.6) * s * b.up });
    }
  }
  splash(c) { const b = c.box(); for (let i = 0; i < 8; i++) this.drops.push({ x: c.x + (this.rand() - 0.5) * c.size * 0.5, y: b.top + c.size * 0.3, vx: (this.rand() - 0.5) * c.size * 3, vy: -this.rand() * c.size * 2.2, t: 0 }); }
  // Puts every animal straight into its finished pose without letting time pass. Needed when a scene first
  // appears and whenever the scene is kept still: with no time passing, nothing would ease into place.
  // Animal voices (voice.js): asks an animal to call. who: its id, or its place in the cast. False when it cannot.
  callOut(who, opts) { return voiceCall(this, who, opts); }
  settle() { thunderCalm(this); voiceCalm(this); SNAP = true; try { for (const c of this.chars) c.update(0); } finally { SNAP = false; } }
  step(seconds) {
    this.acc += seconds; let n = 0;
    while (this.acc >= STEP - 1e-9 && n < 600) { this.acc -= STEP; this.tick(STEP); n++; }
    if (n === 600) this.acc = 0;
  }
  tick(dt) {
    this.time += dt;
    thunderTick(this, dt, (WEATHER[this.mood] || {}).jumpy);
    if (this.wave.length) this.copycats(dt);
    voiceTick(this, dt);   // animal voices: who calls, and each mouth following its call (voice.js)
    for (const c of this.chars) { try { c.update(dt); } catch (e) { oops(c, e); } }   // one animal's mistake never stops the others
    groundTick(this, dt);   // puddle splashes and snow caps (puddles-snow-caps.js)
    if (this.party) stepParty(this, dt);
    if (this.stage) stageStep(this, dt);   // quiz rewards: a friend arriving, the conga's turns, the bows (stage-tricks.js)
    for (const p of this.props) { p.t += dt; p.vy += 900 * (p.s / 40) * dt; p.x += p.vx * dt; p.y += p.vy * dt; p.rot += p.vr * dt; if (p.y > p.ground - p.s * 0.2) { p.y = p.ground - p.s * 0.2; p.vy *= -0.35; p.vx *= 0.6; p.vr *= 0.5; } }
    hatsStep(this, dt); this.props = this.props.filter(hatStays);   // a hat waits on the ground for its animal; any other prop fades in 1.6 s
    for (const d of this.drops) {
      const b = BITS[d.kind];
      d.t += dt; d.vy += (b ? b.g * d.s : 1400) * dt; d.x += (d.vx + (b && b.sway ? Math.sin(d.t * 7 + d.ph) * b.sway * d.s : 0)) * dt; d.y += d.vy * dt;
      if (b) { d.rot += d.vr * dt; if (b.drag) { d.vx *= Math.exp(-b.drag * dt); d.vy *= Math.exp(-b.drag * dt); } }
    }
    this.drops = this.drops.filter((d) => d.t < (BITS[d.kind] ? BITS[d.kind].life : 0.6));
  }
  draw(ctx) {
    // A hat that has landed lies behind the animals; one still in the air flies in front.
    const lying = (p) => p.t > 0.45;
    drawPuddles(ctx, this);   // faint rain puddles, under everything else (puddles-snow-caps.js)
    for (const p of this.props) if (lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, hatAlpha(p));
    for (const c of [...this.chars].sort((a, b) => a.d + (a.dz || 0) * 0.01 - b.d - (b.dz || 0) * 0.01)) { ctx.save(); try { seekDraw(ctx, c); } catch (e) { oops(c, e); } ctx.restore(); }   /* an animal playing hide and seek fades away as it ducks down */
    drawCaps(ctx, this);      // snow caps on resting heads (puddles-snow-caps.js)
    for (const p of this.props) if (!lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, hatAlpha(p));
    if (this.drops.length) {
      ctx.save();
      for (const d of this.drops) {
        const b = BITS[d.kind];
        if (!b) { ctx.fillStyle = "#cfe9ff"; ctx.globalAlpha = 1 - d.t / 0.6; ctx.beginPath(); ctx.arc(d.x, d.y, 2, 0, TAU); ctx.fill(); continue; }
        ctx.save(); ctx.globalAlpha = clamp((b.life - d.t) / (b.life * 0.4), 0, 1); ctx.translate(d.x, d.y); ctx.rotate(d.rot); ctx.scale(d.s, d.s); ctx.fillStyle = d.col;
        ctx.beginPath();
        if (d.kind === "water") ctx.arc(0, 0, 0.035, 0, TAU);
        else if (d.kind === "leaf") ctx.ellipse(0, 0, 0.075, 0.032, 0, 0, TAU);
        else if (d.kind === "petal") ctx.ellipse(0, 0, 0.045, 0.028, 0, 0, TAU);
        else for (let i = 0; i < 8; i++) { const r = i % 2 ? 0.022 : 0.06, a = (i / 8) * TAU; ctx[i ? "lineTo" : "moveTo"](Math.cos(a) * r, Math.sin(a) * r); }
        ctx.fill(); ctx.restore();
      }
      ctx.restore();
    }
  }
  // What the page needs to place buttons and name tags, and what tests read.
  info() {
    return this.chars.map((c) => { const b = c.box(); return { id: c.id, x: c.x, top: b.top, bottom: b.bottom, size: c.size, d: c.d, state: c.plan && c.plan.started ? "move" : c.state, facing: c.facing, y: c.y,
      airborne: c.airborne, vx: c.vx, rig: c.rig.plan, accessory: c.accessoryOn, fetch: c.fetch || null, fetched: c.fetched || 0, leader: c.leader ? c.leader.id : null, asleep: c.asleep, roost: c.roost ? c.roost.x : null, gear: c.body.gear != null ? c.body.gear : null, trick: c.trick ? c.trick.kind : null, hidden: !!c.hidden, hiding: c.hideAt == null ? null : c.hideAt, /* doing: what a caption may name; never for one whole photograph, which cannot show it */ doing: c.photo || c.hidden || c.trick || c.airborne || c.hatDip || (c.plan && c.plan.started) ? null : c.state === "eat" || c.state === "special" || c.state === "sleep" ? c.state : null, cap: c.cap || 0, puddles: (this.puddles || []).length,startled: startled(c),copy: (this.wave.find((w) => w.c === c) || { t: null }).t, voice: voiceInfo(c) /* calling: { on, open, sac, level, t, kind } (voice.js) */ }; });
  }
}
export function whenPicturesChange(fn) { onPicture = fn; }
