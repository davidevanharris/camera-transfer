// Critters: the animal animation engine. It works like a small video game:
//   - every animal is a puppet built from separate parts (body, head, legs, tail, wings) on a skeleton,
//   - a fixed-step simulation moves it with speeds, gravity and springs (nothing is a pre-made clip),
//   - a small "brain" per animal decides what to do next and reacts to taps, weather and the other animals.
// Body plans: quad (pandas, koalas, sloths, mara, guinea pig), frog, bat, bird, snake.
// An animal without a rig falls back to its old drawings, moved by the same brain and physics.
// Eating and each animal's special behaviour use the illustrated pose from its drawing sheet (cells 3 and 4).
// The engine has no timers of its own: call step(seconds) and draw(ctx). Same seed + same steps = same result.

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

// ---------------------------------------------------------------- pictures
const pictures = new Map();
let onPicture = null;
function picture(src) {
  let p = pictures.get(src);
  if (!p) {
    p = { img: null, ok: false, failed: false };
    if (typeof Image !== "undefined") {
      const im = new Image();
      im.onload = () => { p.ok = true; if (onPicture) onPicture(); };
      im.onerror = () => { p.failed = true; if (onPicture) onPicture(); };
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
class QuadBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P, sloth = ch.rig.style === "sloth";
    this.bw = P.body[2]; this.bh = P.body[3];
    this.L = Math.min(P.front[3], P.back[3]) * 0.8;            // hip to ground with a straight leg
    this.span = this.bw * 0.5; this.bone = this.L * 0.56;
    this.ride = sloth ? 0.6 : 0.9;                             // how high the hips ride, as a share of the leg
    this.run = ch.move === "run";
    const splay = sloth ? this.L * 0.5 : 0, far = this.bw * 0.07;
    this.steps = new Stepper([this.span / 2 + splay, this.span / 2 + splay + far, -this.span / 2 - splay, -this.span / 2 - splay + far],
      this.L * (this.run ? 1.15 : ch.move === "climb" ? 0.62 : 0.8), this.run ? 0.13 : ch.move === "climb" ? 0.4 : 0.2, this.L * (this.run ? 0.3 : 0.2));
    this.hb = this.L * this.ride; this.hf = this.hb; this.dist = ch.rand(); this.bob = 0;
    this.head = { x: 0, v: 0 }; this.tail = { x: 0, v: 0 }; this.wag = 0; this.ta = [0, 0, 0, 0, 0];
    this.natural = this.L * this.ride + this.bh * 0.62 + P.head[3] * 0.55; this.fit = sloth ? 0.66 : 0.8;
  }
  update(dt) {
    const ch = this.ch, lie = ch.asleep, moving = Math.abs(ch.vx) > ch.pace * 0.06;
    this.steps.update(ch, dt, ch.airborne);
    this.dist += (Math.abs(ch.vx) * dt) / (this.steps.stride * ch.k);
    const H = this.L * this.ride * (1 - 0.6 * lie), sit = smooth(Math.min(1, ch.sit * 2)) * (moving ? 0 : 1);
    this.hb = approach(this.hb, Math.max(this.bh * 0.3, H * (1 - 0.3 * sit) - (this.sinkB || 0)), 16, dt);
    const fl = this.steps.feet, give = moving && !ch.airborne ? this.L * 0.5 : 0;
    const frontLift = (fl[0].lift + fl[1].lift) / (this.steps.liftHeight || 1), backLift = (fl[2].lift + fl[3].lift) / (this.steps.liftHeight || 1);
    this.hf = approach(this.hf, Math.max(this.bh * 0.3, H - give * 0.16 * frontLift), 16, dt);
    this.hb -= 0; this.sinkB = give * 0.16 * backLift;
    // The body rises and falls with the steps; a runner bounds.
    const stepBob = this.steps.lift * 0.4 + (moving ? Math.abs(Math.sin(this.dist * TAU)) * this.L * 0.035 : 0) + (this.run && moving ? Math.abs(Math.sin(this.dist * Math.PI)) * this.L * 0.16 : 0);
    this.bob = approach(this.bob, stepBob, 22, dt);
    const sniffing = ch.sniff > 0 ? 0.55 + 0.12 * Math.sin(ch.t * 16) : 0;
    spring(this.head, (moving ? Math.sin(this.dist * TAU * 2 + 1) * 0.05 + (this.hf - this.hb) / this.span * 0.9 : 0) + ch.look * 0.3 + lie * 0.42 + ch.nod + sniffing + Math.sin(ch.t * 0.8 + ch.seedPhase) * 0.05, 90, 12, dt);
    this.wag = Math.max(0, this.wag - dt);
    spring(this.tail, 0.12 - 0.3 * clamp(Math.abs(ch.vx) / (ch.pace + 1e-6), 0, 1) + ch.wind * 0.3 + (this.wag > 0 ? Math.sin(ch.t * 14) * 0.4 : Math.sin(ch.t * 1.3 + ch.seedPhase) * 0.07) - lie * 0.3, 60, 9, dt);
    this.ta[0] = this.tail.x - 0.5;
    for (let i = 1; i < this.ta.length; i++) this.ta[i] = approach(this.ta[i], this.ta[i - 1] + 0.14, 13 - i * 2, dt);   // each part of the tail follows the one before
    this.top = (this.hb + this.hf) / 2 + this.bh * 0.62 + this.P.head[3] * 0.5 * (1 - lie * 0.6);
  }
  frame() {
    const breathe = 1 + Math.sin(this.ch.t * this.ch.breathRate + this.ch.seedPhase) * 0.032 * (1 + this.ch.pant);
    return { rot: clamp(-Math.atan2(this.hf - this.hb, this.span) * 0.9, -0.38, 0.38), cy: -((this.hb + this.hf) / 2 + this.bh * 0.14) - this.bob, breathe };
  }
  at(f, lx, ly) { const c = Math.cos(f.rot), s = Math.sin(f.rot); return { x: lx * c - ly * s, y: f.cy + lx * s + ly * c }; }
  // The top of the skull, turned and lowered exactly as the head picture is drawn, so a hat stays on while the
  // animal eats, sits, looks round or sleeps.
  headAnchor() {
    const f = this.frame(), n = this.at(f, this.bw * 0.4, -this.bh * 0.24), a = f.rot + this.head.x, hw = this.P.head[2], hh = this.P.head[3];
    const crown = this.ch.rig.crown || QUAD_CROWN[this.ch.id] || [0.48, 0.12];
    const ox = (crown[0] - 0.34) * hw, oy = (crown[1] - 0.7) * hh, c = Math.cos(a), s = Math.sin(a);
    return { x: n.x + ox * c - oy * s, y: n.y + this.ch.asleep * this.bh * 0.16 + ox * s + oy * c, rot: a };
  }
  draw(ctx) {
    const P = this.P, f = this.frame(), L = this.L, ch = this.ch, lie = ch.asleep;
    const drawLeg = (i, name) => {
      const front = i < 2, r = P[name]; if (!r || !this.steps.feet) return;
      const hip = this.at(f, (front ? 1 : -1) * this.span / 2 + (i % 2 ? this.bw * 0.07 : 0), this.bh * 0.14);
      let fx = this.steps.local(ch, i), fy = -this.steps.feet[i].lift;
      if (ch.airborne) { fx = hip.x + (front ? 0.16 : -0.12) * L; fy = hip.y + L * 0.78; }                       // legs hang and reach in the air
      if (lie > 0.01) { fx = lerp(fx, hip.x + L * (front ? 0.85 : 0.7), lie); fy = lerp(fy, -r[2] * 0.25, lie); }   // tucked forward to sleep
      if (i === 2 && ch.scratch > 0 && !ch.airborne) { const a = smooth(Math.min(1, ch.scratch * 3)); fx = lerp(fx, hip.x + L * 0.5, a); fy = lerp(fy, hip.y + L * (0.3 + 0.07 * Math.sin(ch.t * 26)), a); }
      const k = reach(hip.x, hip.y, fx, fy, this.bone, this.bone, front ? -1 : 1);
      this.bent(ctx, name, [[hip.x, hip.y], [k.jx, k.jy], [k.ex, k.ey]], { cap: 1 - L / r[3], far: i % 2 === 1 });
    };
    drawLeg(3, P.backFar ? "backFar" : "back"); drawLeg(1, P.frontFar ? "frontFar" : "front");
    if (ch.rig.tail && P.extra) {
      const t0 = this.at(f, -this.bw * 0.4, this.bh * 0.1),   // the tail grows from the rump, low at the back, and hangs before it lifts
       seg = (P.extra[2] * 0.94) / this.ta.length, pts = [[t0.x, t0.y]];
      for (const a of this.ta) { const p = pts[pts.length - 1]; pts.push([p[0] - Math.cos(a + f.rot) * seg, Math.min(-P.extra[3] * 0.3, p[1] - Math.sin(a + f.rot) * seg)]); }
      this.bent(ctx, "extra", pts, { cap: 0.06, across: true });
    }
    ctx.save(); ctx.translate(0, f.cy); ctx.rotate(f.rot); ctx.scale(1, f.breathe); this.part(ctx, "body", this.bw / 2, this.bh / 2); ctx.restore();
    drawLeg(2, "back"); drawLeg(0, "front");
    const n = this.at(f, this.bw * 0.4, -this.bh * 0.24), hd = this.eyesShut() && P.headShut ? "headShut" : "head";
    this.put(ctx, hd, n.x, n.y + lie * this.bh * 0.16, f.rot + this.head.x, P.head[2] * 0.34, P.head[3] * 0.7);
  }
}

// ---- frogs: hands and feet planted on the ground, legs that fold, push off and trail
class FrogBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P;
    this.bw = P.body[2]; this.bh = P.body[3];
    // The part sheets draw arms and legs much too big for the body, so they are drawn smaller (limb scale).
    const m = this.m = ch.rig.limb != null ? ch.rig.limb : 0.55;
    this.lt = P.thigh[3] * 0.8 * m; this.ls = P.shin[3] * 0.8 * m; this.lf = P.foot[2] * 0.86 * m; this.la = P.arm[3] * 0.84 * m; this.footH = P.foot[3] * m;
    this.sitH = this.lt * 0.3 + this.footH * 0.7;                       // hip height when sitting folded
    this.hopper = ch.move === "hop";
    const far = this.bw * 0.06;
    this.steps = new Stepper([this.bw * 0.3, this.bw * 0.3 + far, -this.bw * 0.2, -this.bw * 0.2 + far], this.lt * 0.9, 0.17, this.footH * 0.9);
    this.sit = ch.rig.sit != null ? ch.rig.sit : 0; this.pitch = { x: this.sit, v: 0 };
    this.ext = 0; this.hip = this.sitH; this.fwd = 0; this.wasAir = false;
    this.natural = this.bh * 0.95 + this.sitH; this.fit = 0.66;
  }
  update(dt) {
    const ch = this.ch, air = ch.airborne;
    if (this.wasAir && !air && this.steps.feet) { this.steps.plant(ch); this.land = 1; }
    this.land = Math.max(0, (this.land || 0) - dt * 3.2);   // the squash on landing, easing away       // land with hands and feet under the body
    this.wasAir = air;
    this.steps.update(ch, dt, air || (this.hopper && ch.launch > 0));
    const moving = Math.abs(ch.vx) > 1 && !air;
    // Pushing off: the hips rise and travel forward over the planted feet, which is what straightens the legs.
    const push = air ? 0 : ch.launch;
    this.hip = approach(this.hip, (this.sitH * (1 - 0.3 * ch.crouch) * (1 - 0.45 * Math.sin(Math.PI * Math.min(1, this.land * 1.2))) * (1 - 0.3 * ch.asleep) + (moving ? this.lt * 0.3 + this.steps.lift * 1.2 : 0)) * (1 - push) + (this.lt + this.ls) * 0.8 * push, 40, dt);
    this.fwd = approach(this.fwd, push * (this.lt + this.ls) * 0.55, 40, dt);
    this.ext = approach(this.ext, air ? (ch.vy > 0 ? 1 : 0.45) : 0, air ? 22 : 30, dt);       // legs trail in the air, then tuck to land
    let pitch = this.sit + ch.asleep * 0.12;
    if (air) pitch = this.sit + clamp(-Math.atan2(ch.vy, Math.abs(ch.vx) + 1) * 0.55 + 0.2, -0.55, 0.45);
    else if (push > 0) pitch = this.sit - 0.25;
    else if (moving) pitch = this.sit - 0.06 + 0.09 * ((this.steps.feet[0].lift + this.steps.feet[1].lift) - (this.steps.feet[2].lift + this.steps.feet[3].lift)) / (this.footH * 0.9);
    if (ch.crouch > 0) pitch += 0.12 * ch.crouch;
    spring(this.pitch, pitch + ch.nod * 0.5, 120, 14, dt);
    this.top = this.hip + this.bh;
  }
  frame() {
    const rot = this.pitch.x, hipL = { x: -this.bw * 0.3, y: this.bh * 0.3 }, c = Math.cos(rot), s = Math.sin(rot);
    return { rot, cx: -(hipL.x * c - hipL.y * s) - this.bw * 0.2 + this.fwd, cy: -this.hip - (hipL.x * s + hipL.y * c) };
  }
  at(f, lx, ly) { const c = Math.cos(f.rot), s = Math.sin(f.rot); return { x: f.cx + lx * c - ly * s, y: f.cy + lx * s + ly * c }; }
  headAnchor() { const f = this.frame(), p = this.at(f, this.bw * 0.3, -this.bh * 0.5); return { x: p.x, y: p.y, rot: f.rot * 0.6 }; }
  // One straight part stretched between two points (a thigh, a shin).
  bone(ctx, name, a, b, base) {
    const r = this.P[name] || this.P[base], m = this.m, len = Math.hypot(b[0] - a[0], b[1] - a[1]);
    ctx.save(); ctx.translate(a[0], a[1]); ctx.rotate(Math.atan2(b[1] - a[1], b[0] - a[0]) - Math.PI / 2); ctx.scale(m, len / (r[3] * 0.8));
    this.part(ctx, this.P[name] ? name : base, r[2] / 2, r[3] * 0.1); ctx.restore();
  }
  draw(ctx) {
    const P = this.P, f = this.frame(), ch = this.ch, air = ch.airborne, m = this.m, reachLen = this.lt + this.ls;
    const leg = (i, sfx) => {
      const hip = this.at(f, -this.bw * 0.3, this.bh * 0.3); if (i === 3) { hip.x += this.bw * 0.06; hip.y -= this.bh * 0.03; }
      let ax, ay, footRot = 0;
      if (air) { ax = hip.x - reachLen * (0.25 + 0.7 * this.ext); ay = hip.y + reachLen * (0.55 - 0.3 * this.ext); footRot = lerp(0.6, 2.5, this.ext); }
      else { ax = this.steps.local(ch, i); ay = -this.footH * 0.5 - this.steps.feet[i].lift; footRot = 0.7 * this.steps.feet[i].lift / (this.footH * 0.9); }
      if (i === 3 && ch.stretch > 0 && !air) { const a = Math.sin(Math.PI * Math.min(1, ch.stretch / 0.9)); ax -= reachLen * 0.7 * a; ay = Math.min(ay, -this.footH * 0.5); }   // stretching a leg out behind
      const k = reach(hip.x, hip.y, ax, ay, this.lt, this.ls, 0);
      this.put(ctx, P["foot" + sfx] ? "foot" + sfx : "foot", k.ex, k.ey, footRot, P.foot[2] * 0.07, P.foot[3] * 0.5, m, m);
      this.bone(ctx, "shin" + sfx, [k.jx, k.jy], [k.ex, k.ey], "shin");
      this.bone(ctx, "thigh" + sfx, [hip.x, hip.y], [k.jx, k.jy], "thigh");
    };
    const arm = (i, sfx) => {
      const sh = this.at(f, this.bw * 0.2, this.bh * 0.22); if (i === 1) sh.x += this.bw * 0.07;
      let hx, hy;
      if (air) { hx = sh.x + this.la * (ch.vy > 0 ? -0.25 : 0.7); hy = sh.y + this.la * (ch.vy > 0 ? 0.8 : 0.65); }
      else { hx = this.steps.local(ch, i); hy = -this.footH * 0.25 - this.steps.feet[i].lift; }
      if (i === 0 && ch.reachT > 0 && !air) { const a = Math.sin(Math.PI * Math.min(1, ch.reachT / 0.8)); hx += this.la * 0.5 * a; hy -= this.la * 0.7 * a; }          // lifting a hand
      const k = reach(sh.x, sh.y, hx, hy, this.la * 0.52, this.la * 0.52, 1);
      this.bent(ctx, P["arm" + sfx] ? "arm" + sfx : "arm", [[sh.x, sh.y], [k.jx, k.jy], [k.ex, k.ey]], { cap: 0.08, wide: m });
    };
    if (!this.steps.feet) return;
    leg(3, "Far"); arm(1, "Far");
    // A frog's throat never stops: a quick shallow pulse, deeper when it gulps.
    const breathe = 1 + Math.sin(ch.t * 9 + ch.seedPhase) * (0.022 + 0.035 * Math.min(1, ch.gulp)) * (air ? 0 : 1);
    ctx.save(); ctx.translate(f.cx, f.cy); ctx.rotate(f.rot); ctx.scale(1, breathe * (1 - 0.08 * ch.asleep));
    this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2); ctx.restore();
    arm(0, ""); leg(2, "");
  }
}

// ---- bats and birds: flapping wings, real flight
const CROWN = { sihek: [0.4, 0.07], alala: [0.66, 0.08] };
class FlyerBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P;
    this.bat = ch.rig.plan === "bat";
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
  }
  update(dt) {
    const ch = this.ch, flying = ch.airborne;
    const stretchOpen = ch.wingStretch > 0 ? (this.bat ? 0.28 : 0.85) * Math.sin(Math.PI * Math.min(1, ch.wingStretch / 0.9)) : 0;
    this.open = approach(this.open, flying ? 1 : stretchOpen, flying ? 14 : 9, dt);
    const effort = flying ? clamp(0.55 + ch.vy / (ch.pace * 0.8) + Math.abs(ch.ax) * 0.4, 0.25, 1.3) : 0;
    this.effort = approach(this.effort || 0, effort, 6, dt);
    this.flap += dt * TAU * (this.bat ? 5.2 : 4.4) * (0.45 + 0.55 * this.effort) * ch.tempo;
    const pitch = flying ? clamp(-ch.vy / (Math.abs(ch.vx) + ch.pace * 0.6), -0.6, 0.6) * 0.6 : 0;
    const peck = ch.peck > 0 ? 0.55 * Math.abs(Math.sin(ch.peck * 7)) : 0;
    spring(this.pitch, pitch + ch.nod * 0.4 + peck + (flying ? 0 : ch.look * 0.12), 70, 11, dt);
    spring(this.tail, flying ? -this.pitch.x * 0.6 + Math.sin(this.flap - 1) * 0.16 : Math.sin(ch.t * 2.1 + ch.seedPhase) * 0.08 + ch.wind * 0.2, 60, 9, dt);
    spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
    const hang = this.bat ? 1 - this.open : 0;
    this.hang = hang;
    const down = !flying || ch.landing;
    this.gear = approach(this.gear, down ? 1 : 0, down ? 12 : 5, dt);
    this.reach = approach(this.reach, flying && down ? 1 : 0, 10, dt);     // feet reach forward for the ground
    this.stand = this.legL * this.gear * (1 - 0.3 * ch.asleep);
    this.top = this.bat ? this.bh : this.stand + this.bh;
  }
  // The top of the head, turned with the body, so a hat sits on the head and nods with it.
  headAnchor() {
    if (this.bat) return null;
    const lx = (this.crown[0] - 0.5) * this.bw, ly = (this.crown[1] - 0.5) * this.bh, c = Math.cos(this.pitch.x), s = Math.sin(this.pitch.x);
    const bob = this.ch.airborne ? Math.sin(this.flap) * this.bh * 0.07 : 0;   // the same lift on each wingbeat as the body
    return { x: lx * c - ly * s, y: -(this.stand + this.bh * 0.5) + bob + lx * s + ly * c, rot: this.pitch.x };
  }
  draw(ctx) {
    const P = this.P, ch = this.ch, o = this.open, bat = this.bat;
    const wing = (far) => {
      // Shoulder, wrist, tip. The outer wing follows the inner wing a moment later: that lag is what reads as a wingbeat.
      const name = far && P.wingFar ? "wingFar" : "wing", ph = this.flap + (far ? 0.4 : 0), len = P.wing[3] * this.wingScale * 0.94 * (ch.airborne ? 1 : 0.35 + 0.65 * o);
      const dir = (a) => [-Math.sin(a) * 0.65, -Math.cos(a)];                       // 0 is straight up, half a turn is straight down
      const air = ch.airborne, inner = air ? 0.95 + 0.8 * Math.sin(ph) : 0.75, outer = air ? 1.0 + 0.95 * Math.sin(ph - 0.75) : 1.15;
      const sx = far ? this.bw * 0.1 : 0, sy = far ? -this.bh * 0.04 : 0, d1 = dir(inner), d2 = dir(outer);
      const w = [sx + d1[0] * len * 0.45, sy + d1[1] * len * 0.45], t = [w[0] + d2[0] * len * 0.55, w[1] + d2[1] * len * 0.55];
      this.bent(ctx, name, [[sx, sy], w, t], { cap: 0.04, up: true, wide: this.wingScale * (far ? 0.92 : 1), px: 0.8, alpha: Math.min(1, o * 3) });
    };
    if (bat) {
      // At rest a bat hangs head down from its twig and sways. In flight the body levels out.
      const twigY = -ch.hangHeight / ch.k, hang = this.hang, rot = lerp(this.pitch.x, Math.PI / 2 + this.sway.x, hang);
      const cy = lerp(-ch.y / ch.k, twigY + this.legL * 0.7 + this.bw * 0.5, hang) + (ch.airborne ? Math.sin(this.flap) * this.bh * 0.08 * (1 - hang) : 0);
      if (hang > 0.02 && P.extra && !ch.roost) { ctx.save(); ctx.globalAlpha *= clamp(hang * 1.5, 0, 1); this.part(ctx, "extra", -(-P.extra[2] / 2), -(twigY - P.extra[3] * 0.5)); ctx.restore(); }
      if (hang > 0.5 && P.leg) this.put(ctx, "leg", this.sway.x * this.legL * 0.3, twigY + (P.extra ? P.extra[3] * 0.1 : 0), this.sway.x, P.leg[2] / 2, P.leg[3] * 0.1);
      ctx.save(); ctx.translate(Math.sin(this.sway.x) * this.bw * 0.4 * hang, cy); ctx.rotate(rot);
      if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.08, -this.bh * 0.12); wing(true); ctx.restore(); }
      this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
      if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.08, -this.bh * 0.12); wing(false); ctx.restore(); }
      if (o < 0.95 && P.wingFold) { ctx.save(); ctx.translate(this.bw * 0.06, 0); ctx.rotate(-Math.PI / 2 - 0.05); ctx.scale(0.9 + 0.1 * ch.asleep, 0.9); this.part(ctx, "wingFold", P.wingFold[2] / 2, P.wingFold[3] * 0.1, 1 - o); ctx.restore(); }
      ctx.restore();
      return;
    }
    const stand = this.stand, g = this.gear, cy = -(stand + this.bh * 0.5) + (ch.airborne ? Math.sin(this.flap) * this.bh * 0.07 : 0);   // the body lifts on each downstroke
    // The hips turn with the body, so the legs stay joined to it when it tips forward to land or to peck.
    const pc = Math.cos(this.pitch.x), ps = Math.sin(this.pitch.x), hipY = this.bh * 0.3;
    if (P.leg && g > 0.1) for (const dx of [0.06, -0.04]) this.put(ctx, dx > 0 && P.legFar ? "legFar" : "leg", this.bw * dx * pc - hipY * ps, cy + this.bw * dx * ps + hipY * pc, -0.3 * this.reach, P.leg[2] / 2, P.leg[3] - this.legL - this.bh * 0.2, 1, g);
    ctx.save(); ctx.translate(0, cy); ctx.rotate(this.pitch.x);
    const fluff = 1 + 0.05 * ch.asleep + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.015;
    if (P.tail) this.put(ctx, "tail", -this.bw * 0.4, this.bh * 0.02, this.tail.x - 0.1, P.tail[2] * 0.95, P.tail[3] * 0.5);
    if (o > 0.05 && ch.airborne) { ctx.save(); ctx.translate(this.bw * 0.04, -this.bh * 0.1); wing(true); ctx.restore(); }
    ctx.save(); ctx.scale(fluff, fluff); this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2); ctx.restore();
    if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.04, -this.bh * 0.1); wing(false); ctx.restore(); }
    if (o < 0.95 && P.wingFold) { ctx.save(); ctx.translate(this.bw * 0.05, -this.bh * 0.08); ctx.rotate(0.35); ctx.scale(0.8, 0.8); this.part(ctx, "wingFold", P.wingFold[2] * 0.78, P.wingFold[3] * 0.1, clamp(1 - o * 2.5, 0, 1)); ctx.restore(); }
    ctx.restore();
  }
}

// ---- snakes: a chain of points that follows the head, so the wave travels down the body
class SnakeBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P;
    this.n = 30; this.th = P.strip[3];
    this.len = this.th * 11; this.seg = this.len / this.n;
    this.pts = []; this.wave = ch.rand() * TAU; this.tongue = 0; this.lift = { x: 0, v: 0 };
    this.natural = this.len; this.fit = 1.75; this.top = this.th * 1.6; this.dir = 1; this.lambda = this.th * 5.5; this.swing = 0.45;
    this.hood = P.head[3] > P.head[2]; // a head drawn upright from the front (the king cobra's hood)
    for (let i = 0; i <= this.n; i++) this.pts.push({ x: -i * this.seg * 0.92, y: 0 });
  }
  update(dt) {
    const ch = this.ch, k = ch.k, v = ch.vx / k, speed = Math.abs(v);
    // The wave is tied to the ground the snake has covered: it travels down the body exactly as fast as the snake
    // moves forward, so each bend stays where it was made, as with a real snake. Standing still freezes it.
    this.wave += speed * dt * TAU / this.lambda + (ch.ripple > 0 ? dt * 2.2 : 0);
    this.swing = approach(this.swing, clamp(speed / (ch.pace / k * 0.4 + 1e-6), 0.45, 1), 3, dt);
    this.follow();
    for (let i = 0; i <= this.n; i++) {
      const env = Math.min(1, 0.25 + i / 7) * (1 - 0.35 * Math.pow(i / this.n, 2));
      this.pts[i].x = this.behind(i * this.seg * 0.92);
      const amp = this.th * 1.7 * env * this.swing;
      // Seen from the side the sideways bends show as low arches: keep every bend on or above the ground.
      this.pts[i].y = (Math.sin(this.wave - (i * this.seg * TAU) / this.lambda) - 1) * amp;
    }
    // Where the body has doubled back past itself (after a turn), that stretch lies a little further away, so
    // the two lanes read as a U on the ground and not as one thick ribbon.
    for (let i = 0; i <= this.n; i++) {
      let back = 0, count = 0;
      for (let j = Math.max(0, i - 3); j <= Math.min(this.n - 1, i + 3); j++) { back += this.pts[j + 1].x > this.pts[j].x + 1e-6 ? 1 : 0; count++; }
      this.pts[i].fold = approach(this.pts[i].fold || 0, count ? back / count : 0, 9, dt);
    }
    spring(this.lift, (speed < 1 ? 0.45 : 0.04) * (1 - ch.asleep) + ch.nod, 40, 9, dt);
    this.tongue -= dt; if (this.tongue < -2.5 - ch.rand() * 3 && !ch.asleep) this.tongue = 0.35;
  }
  // The body lies where the head has been: a record of the head's path along the ground, so a snake that turns
  // round doubles back past its own body instead of flipping over in one go.
  follow() {
    const ch = this.ch, x = ch.x, need = this.len * ch.k * 1.15;
    if (!this.trail || this.trailK !== ch.k || Math.abs(x - this.lastX) > ch.size * 0.6) { this.trail = [{ s: 0, x }]; this.cum = 0; this.trailK = ch.k; this.back = -ch.facing; }
    const moved = Math.abs(x - this.lastX);
    if (moved > 0.01) { this.cum += moved; this.trail.push({ s: this.cum, x }); }
    this.lastX = x;
    while (this.trail.length > 2 && this.trail[1].s < this.cum - need) this.trail.shift();
  }
  // Where the body is, `d` part-pixels back along that path, in the snake's own space (x forward).
  behind(d) {
    const ch = this.ch, T = this.trail;
    if (!T) return -d;
    const s = this.cum - d * ch.k; let wx;
    if (s <= T[0].s) wx = T[0].x + this.back * (T[0].s - s);
    else { let j = T.length - 1; while (j > 0 && T[j - 1].s > s) j--; const a = T[Math.max(0, j - 1)], b = T[j], u = b.s > a.s ? (s - a.s) / (b.s - a.s) : 1; wx = a.x + (b.x - a.x) * clamp(u, 0, 1); }
    return ((wx - ch.x) * ch.facing) / ch.k;
  }
  // The top of the head, as it was last drawn (so a hat sits on the head wherever the head is).
  headAnchor() { return this.hat || { x: this.th, y: -this.th * 1.3, rot: 0 }; }
  draw(ctx) {
    const P = this.P, pts = this.pts, n = this.n, th = this.th, strip = P.strip, pic = this.ch.partsPic;
    if (!pic.ok) return;
    const ground = -th * 0.5, sw = strip[2], slice = Math.min(sw * 0.2, this.seg * 1.2), usable = Math.max(1, sw - slice - 2);
    const lifted = (i) => this.lift.x * th * 1.6 * Math.pow(Math.max(0, 1 - i / 6), 2);
    // A cobra holds its head up: the front of the body curves smoothly from flat on the ground to upright under the hood.
    const m = 12, rise = this.hood ? th * 1.7 * (1 - 0.6 * this.ch.asleep) : 0;
    const P2 = (i) => {
      const away = (pts[i].fold || 0) * th * 1.05;
      if (!this.hood || i >= m) return { x: pts[i].x, y: ground + pts[i].y * 0.42 - lifted(i) - away };
      const u = 1 - i / m, e = u * u, base = pts[m];   // steepest at the top, where it meets the upright hood
      return { x: base.x + (pts[i].x - base.x) * (1 - 0.55 * u * u), y: ground + pts[i].y * 0.42 * (1 - e) - rise * e - away * (1 - e) };
    };
    // The body is one smooth curve through the chain, drawn in thin slices of the skin picture, so bends are round
    // and no gaps open on the outside of a bend. Tail first, head last, so the nearer coils overlap properly.
    const first = this.hood ? 4 : 0;   // the hood picture has its own neck: the body stops where that neck begins
    const ctrl = []; for (let i = first; i <= n; i++) ctrl.push(P2(i));
    const q = [], SUB = 5, cr = (a0, a1, a2, a3, u) => 0.5 * (2 * a1 + (a2 - a0) * u + (2 * a0 - 5 * a1 + 4 * a2 - a3) * u * u + (3 * a1 - a0 - 3 * a2 + a3) * u * u * u);
    for (let i = 0; i < ctrl.length - 1; i++) {
      const p0 = ctrl[Math.max(0, i - 1)], p1 = ctrl[i], p2 = ctrl[i + 1], p3 = ctrl[Math.min(ctrl.length - 1, i + 2)];
      for (let k = 0; k < SUB; k++) q.push({ x: cr(p0.x, p1.x, p2.x, p3.x, k / SUB), y: cr(p0.y, p1.y, p2.y, p3.y, k / SUB) });
    }
    q.push(ctrl[ctrl.length - 1]);
    const L = [0]; for (let j = 1; j < q.length; j++) L.push(L[j - 1] + Math.hypot(q[j].x - q[j - 1].x, q[j].y - q[j - 1].y));
    const total = L[L.length - 1] || 1, tail = P.tailTip, tailFrom = tail ? total * 0.74 : total;
    const kTex = strip[3] / th, room = Math.max(4, sw - 14), wAt = (l) => th * (1 - 0.42 * Math.pow(l / total, 2)), wTail = wAt(tailFrom);
    let was = null;
    for (let j = q.length - 2; j >= 0; j--) {
      const a = q[j + 1], b = q[j], d = L[j + 1] - L[j]; if (d < 1e-3) continue;
      const ang = Math.atan2(b.y - a.y, b.x - a.x), inTail = tail && (L[j] + L[j + 1]) / 2 > tailFrom;
      let sx, sy, sWid, sHt, w;
      if (inTail) {
        // The tail picture already narrows to a point: it is laid along the last stretch of the curve.
        const span = total - tailFrom, tw = tail[2] - 4, u0 = Math.max(0, (L[j] - tailFrom) / span), u1 = Math.min(1, (L[j + 1] - tailFrom) / span);
        sx = tail[0] + 1 + (1 - u1) * tw; sy = tail[1]; sWid = Math.max(0.5, (u1 - u0) * tw); sHt = tail[3]; w = wTail;
      } else {
        w = wAt((L[j] + L[j + 1]) / 2); sWid = Math.min(12, Math.max(1, d * kTex)); sHt = strip[3]; sy = strip[1];
        sx = strip[0] + 1 + room - ((L[j + 1] * kTex) % room);
      }
      // A tight bend is filled with a fan of thin slices, so its outside is a round elbow and not a row of corners.
      if (was != null) {
        let da = ang - was; while (da > Math.PI) da -= TAU; while (da < -Math.PI) da += TAU;
        const steps = Math.min(40, Math.floor(Math.abs(da) / 0.06));
        for (let k = 1; k <= steps; k++) { ctx.save(); ctx.translate(a.x, a.y); ctx.rotate(was + (da * k) / (steps + 1)); ctx.drawImage(pic.img, sx, sy, Math.min(sWid, 1.5), sHt, -1.25, -w / 2, 2.5, w); ctx.restore(); }
      }
      was = ang;
      ctx.save(); ctx.translate(a.x, a.y); ctx.rotate(ang); ctx.drawImage(pic.img, sx, sy, sWid, sHt, -0.75, -w / 2, d + 1.5, w); ctx.restore();
    }
    const h = q[0], nx = ctrl[1], ha = Math.atan2(h.y - nx.y, h.x - nx.x), flip = Math.cos(ha) < 0;
    const name = this.eyesShut() && P.headShut ? "headShut" : this.tongue > 0 && P.headTongue ? "headTongue" : "head";
    if (this.hood) { const s = (th * 2.9) / P.head[3]; this.hat = { x: h.x, y: h.y + th * 0.5 - P.head[3] * s * 0.9, rot: 0 }; ctx.save(); const lean = clamp((Math.atan2(h.y - nx.y, h.x - nx.x) + Math.PI / 2) * 0.35, -0.3, 0.3); ctx.translate(h.x, h.y + th * 0.5); ctx.rotate(lean); ctx.scale(s, s); this.part(ctx, name, P[name][2] * 0.5, P[name][3] * 0.92); ctx.restore(); return; }
    // The head picture ends in a neck as thick as the body, low on its left edge: that neck sits over the end of the body.
    // (The neck is drawn a little thicker than the skin strip, so the head is scaled to make the two the same.)
    const hd = P[name], neckH = strip[3] * 1.09, hs = strip[3] / neckH, neckY = hd[3] - 1 - neckH / 2, px = strip[3] * 0.3, f = flip ? -1 : 1;
    const lx = (hd[2] * 0.62 - px) * hs, ly = -neckY * hs * f, c = Math.cos(ha), sn = Math.sin(ha);
    this.hat = { x: h.x + c * lx - sn * ly, y: h.y + sn * lx + c * ly, rot: flip ? 0 : ha };
    ctx.save(); ctx.translate(h.x, h.y); ctx.rotate(ha); if (flip) ctx.scale(1, -1); ctx.scale(hs, hs);
    this.part(ctx, name, px, neckY); ctx.restore();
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
    this.photo = !!(world.photos && world.photos.has(spec.id));
    this.sheet = picture(world.base + (this.photo ? "photo-" : "") + spec.id + ".webp");
    const rig = !this.photo && world.rigs && world.rigs[spec.id];
    this.rig = rig || { plan: "sprite", parts: {} };
    this.partsPic = rig ? picture(world.base + spec.id + "-parts.webp") : { ok: false };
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
    this.body = new (BODIES[this.rig.plan] || SpriteBody)(this);
    this.flyer = this.rig.plan === "bat" || this.rig.plan === "bird" || (this.rig.plan === "sprite" && this.move === "fly");
    this.resize(spec.size);
  }
  resize(size) {
    this.size = size; this.k = (size * this.body.fit) / this.body.natural;
    this.pace = size * (PACE[this.move] || 0.42); this.g = size * 9;
    this.hangHeight = this.roost ? this.roost.h : size * 1.05;
    if (this.hung) { this.perchY = this.hangHeight - (this.body.legL * 0.7 + this.body.bw * 0.5) * this.k; if (!this.airborne) this.y = this.perchY; }
    if (this.hover) { this.perchY = size * 0.4; if (!this.airborne) this.y = this.perchY; }
  }
  get restCell() { return this.photo ? 0 : REST_CELL[this.world.mood] || 0; }   // a photograph wears no drawn hat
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
        if (Math.abs(p.x - this.x) < Math.max(2, this.size * 0.03) && !this.airborne) { this.plan = null; if (p.then !== "rest") this.act(p.then); return; }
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
  jump(power) { if (!this.airborne && !this.flyer && this.shape !== "snake") { this.vy = this.g * 0.33 * power; this.airborne = true; this.squash.v = 3; } }
  poke() { if (!this.flyer && this.shape !== "snake") this.dropAccessory(); if (this.state === "sleep") { this.setState("rest"); this.pose = null; this.asleep = 0; } this.jump(0.7); if (this.body.wag != null) this.body.wag = 1.5; this.nod = -0.3; }
  dropAccessory() {
    if (!this.accessoryOn) return;
    this.accessoryOn = false;
    const a = this.accessoryPoint();
    this.world.props.push({ kind: ACCESSORY[this.restCell], x: a.x, y: a.y, vx: -this.facing * this.size * 0.75 + this.wind * this.size, vy: -this.size * 0.9, rot: 0, vr: (this.rand() - 0.5) * 4, s: this.size * 0.34, t: 0, ground: this.world.ground(this.d) });
  }
  accessoryPoint() {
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
      else { this.gulp = 1.6; if (beat(1.3)) this.stretch = 0.9; if (t > 2.6 && t < 2.7) this.jump(0.45); }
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
      else if (!this.flyer && this.shape !== "snake") this.jump(0.18);                // a little bounce
      return;
    }
    if (plan === "quad") {
      if (r < 0.28) { this.lookBias = (this.rand() < 0.5 ? -1 : 1) * (0.5 + this.rand() * 0.5); this.lookHold = 1.2 + this.rand(); }  // look round
      else if (r < 0.5) { this.sniff = 1.1; }                                         // sniff the ground
      else if (r < 0.68) { b.wag = 1.4; }                                             // swish the tail
      else if (r < 0.82) { this.sit = 2.5 + this.rand() * 2.5; }                      // sit down for a bit
      else if (r < 0.92) { this.scratch = 1.2; }                                      // scratch with a back leg
      else this.jump(0.22);                                                          // a little bounce
    } else if (plan === "frog") {
      if (r < 0.35) this.gulp = 1.6;                                                  // throat pumping
      else if (r < 0.55) { this.stretch = 0.9; }                                      // stretch a back leg
      else if (r < 0.75) { this.reachT = 0.8; }                                       // lift an arm, shuffle
      else if (r < 0.9) { this.body.blink = 0.4; this.nod = 0.25; }                   // slow blink and a bob
      else this.jump(0.3);                                                           // hop on the spot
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
    if (this.flyer) this.fly(dt, p, want, arrived);
    else if (this.rig.plan === "frog" && this.move === "hop" || (this.rig.plan === "sprite" && this.move === "hop")) this.hopAlong(dt, p, arrived);
    else {
      const before = this.vx;
      this.vx = approach(this.vx, want, this.move === "run" ? 5 : 7, dt);
      this.ax = (this.vx - before) / (dt * (top + 1e-6));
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
    if (this.launch < 1) { this.crouch = approach(this.crouch, 0, 30, dt); this.launch = Math.min(1, this.launch + dt / 0.07); return; }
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
      this.vx = approach(this.vx, want, 3.2, dt); this.ax = (this.vx - before) / (dt * (this.pace + 1e-6));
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
    }
    if (k.t > 2.2) { this.trick = null; this.duck = 0; }
  }
  // Ask to face the other way. A snake folds its body round instead, so it flips at once.
  face(dir) { if (dir === this.facing) { this.flipTo = 0; return; } if (this.rig.plan === "snake") { this.facing = dir; this.flipTo = 0; } else this.flipTo = dir; }
  arrive() { const p = this.plan; this.plan = null; this.vx = 0; if (p) { this.act(p.then); if (p.trick && p.then !== "sleep") this.startTrick(p.trick); } this.wait = Math.max(this.wait, 2 + this.rand() * 3); }
  // ---- one step of the simulation
  update(dt) {
    const w = this.world, fx = WEATHER[w.mood] || {};
    this.t += dt; this.stateT += dt;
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
    if (resting && this.restT > 1.2 && this.restCell && !this.accessoryOn && !this.hung) this.accessoryOn = true;
    if (this.accessoryOn && (this.hung || (this.airborne && this.rig.plan === "bat"))) this.dropAccessory(); // bats fly and hang bare-headed
    this.asleep = approach(this.asleep, this.state === "sleep" ? 1 : 0, 3, dt);
    this.poseMix = approach(this.poseMix, this.pose ? 1 : 0, 9, dt);
    if (this.pose) this.lastPose = this.pose;
    spring(this.squash, 1, 160, 13, dt); this.squash.x = clamp(this.squash.x, 0.7, 1.3);
    if (Math.abs(this.vx) > this.pace * 0.06 && !this.airborne) this.dz = approach(this.dz || 0, this.dzTo || 0, 1.1, dt);
    // Turning round: the body narrows, flips at its thinnest, and widens again, so it reads as a turn and not a snap.
    if (this.flipTo && this.flipTo !== this.facing) { this.turn = approach(this.turn, 0, 16, dt); if (this.turn < 0.16) { this.facing = this.flipTo; this.flipTo = 0; } }
    else { this.flipTo = 0; this.turn = approach(this.turn, 1, 12, dt); }
    this.nod = approach(this.nod, 0, 4, dt);
    // Weather: wind leans and gusts, rain makes them shake dry, cold makes them shiver, heat slows the breath.
    this.wind = (fx.wind || 0) * (0.55 + 0.45 * Math.sin(w.time * 0.9 + this.seedPhase) * Math.sin(w.time * 2.3));
    this.pant = fx.pant || 0; this.breathRate = fx.pant ? 5 : this.asleep > 0.5 ? 1.3 : 2.2;
    if (fx.shake && resting) { this.shakeT -= dt; if (this.shakeT < -6 - this.rand() * 5) { this.shakeT = 0.7; w.splash(this); } } else if (this.shakeT > 0) this.shakeT -= dt;
    this.shiver = fx.shiver && resting && Math.sin(this.t * 0.7 + this.seedPhase) > 0.3 ? 1 : 0;
    // Blinks, and looking at whatever is going on nearby.
    this.body.blink -= dt; if (this.body.blink < -2.2 - this.rand() * 3.5) this.body.blink = 0.13;
    const target = w.interest(this);
    this.look = approach(this.look, target == null ? this.lookBias * 0.9 : clamp((target - this.x) * this.facing / (this.size * 2), -1, 1) * -0.6, 4, dt);
    if (resting && target != null && Math.sign(target - this.x) !== this.facing && Math.abs(target - this.x) > this.size * 0.6 && this.restT > 0.8) { this.face(-this.facing); }
    this.body.update(dt);
  }
  box() {
    const dz = this.dz || 0, gy = this.world.ground(this.d) + dz * this.size * 0.07, h = Math.max(this.size * 0.5, this.body.top * this.k) * (1 + 0.07 * dz);
    if (this.hung) { const mid = gy - lerp(this.y, this.perchY, this.body.hang || 0); return { x: this.x, top: mid - this.size * 0.5, bottom: mid + this.size * 0.5, w: this.size }; }
    const bottom = gy - this.y, top = bottom - h;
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
    const lean = this.wind * 0.07 + (this.shakeT > 0 ? Math.sin(this.t * 55) * 0.09 * this.shakeT : 0);
    const jitter = this.shiver ? Math.sin(this.t * 70) * this.size * 0.006 : 0;
    // Shadow on the ground: smaller and fainter the higher the animal is.
    const air = clamp(Math.abs(this.y) / (this.size * 1.2), 0, 1);
    // A photograph's shadow is as wide as its picture and a little stronger, so it sits on the ground.
    const rx = this.photo && this.sheet.ok ? (this.photoBox().w / 256) * this.size * 0.42 : this.size * (this.rig.plan === "snake" ? 0.5 : 0.32);
    ctx.save(); ctx.globalAlpha *= (this.photo ? 0.28 : 0.2) * (1 - 0.6 * air); ctx.fillStyle = "#000"; ctx.beginPath();
    ctx.ellipse(this.x, gy + this.size * 0.01, rx * (1 - 0.4 * air), this.size * 0.045 * (1 - 0.4 * air), 0, 0, TAU); ctx.fill(); ctx.restore();
    ctx.save();
    ctx.translate(this.x + jitter, gy - (this.hung ? 0 : this.y));
    ctx.rotate(lean);
    ctx.scale(this.facing * this.turn * yaw * (2 - sq) * near, sq * near * (1 - 0.55 * (this.duck || 0)));
    const mix = this.poseMix;
    if (mix < 0.98 && !(this.body.sprite && mix > 0.5)) {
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
function drawProp(ctx, kind, x, y, rot, s, alpha) {
  ctx.save(); ctx.translate(x, y); ctx.rotate(rot); ctx.scale(s / 40, s / 40); ctx.globalAlpha *= alpha; ctx.lineJoin = "round"; ctx.lineCap = "round";
  // A shape filled from a light colour (top left) to a deeper one (bottom right), with a soft darker edge of its own hue.
  const paint = (light, deep, make, box = [-20, -22, 20, 6]) => {
    const g = ctx.createLinearGradient(box[0], box[1], box[2], box[3]); g.addColorStop(0, light); g.addColorStop(1, deep);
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

// ---------------------------------------------------------------- the world
export class World {
  constructor({ seed = 1, base = "sprites/", rigs = null, photos = null } = {}) {
    this.seed = seed; this.base = base; this.rigs = rigs; this.photos = photos; this.chars = []; this.props = []; this.drops = [];
    this.W = 400; this.ground = () => 300; this.mood = "sunny"; this.time = 0; this.acc = 0; this.poi = null; this.rand = makeRng(seed ^ 0x9e3779b9);
  }
  // members: [{ id, kind, move, size, d, home (0..1), low, high (0..1), leaderId, index, spacing (0..1) }]
  // roost: { x, y } in scene pixels, the spot in the picture where bats hang (optional).
  setCast(members, { W, ground, sizeOf, roost = null }) {
    const old = new Map(this.chars.map((c) => [c.id, c]));
    const oldW = this.W; this.W = W; this.ground = ground;
    this.chars = members.map((m) => {
      const bat = this.rigs && this.rigs[m.id] && this.rigs[m.id].plan === "bat";
      const size = sizeOf(m) * (bat ? 0.62 : 1), home = bat && roost && !(this.photos && this.photos.has(m.id)) ? { x: roost.x + m.index * size * 0.55, h: Math.max(size * 0.5, ground(m.d) - roost.y) } : null;
      const spec = { id: m.id, kind: m.kind, move: m.leaderMove || m.move, size, d: m.d, low: m.low * W, high: m.high * W, slot: m.index, spacing: m.spacing * W,
        x: home ? home.x : clamp((m.home + m.spacing * m.index) * W, 0, W), facing: m.index % 2 ? -1 : 1, roost: home };
      const c = old.get(m.id);
      // (A photograph's rig is only a stand-in, so it is known by being a photograph: kept while this world still
      // shows that animal as one. One whose picture failed is off the list, and is built again as its drawn puppet.)
      if (c && (c.photo ? !!(this.photos && this.photos.has(m.id)) : c.rig === ((this.rigs && this.rigs[m.id]) || c.rig))) { const rel = c.x / (oldW || W); Object.assign(c, { d: m.d, low: spec.low, high: spec.high, spacing: spec.spacing, roost: home }); c.x = home && !c.airborne && !c.plan ? home.x : rel * W; if (c.plan) c.plan.x = c.plan.back && home ? home.x : (c.plan.x / (oldW || W)) * W; c.resize(size); return c; }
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
  poke(id) { const c = this.chars.find((k) => k.id === id); if (c) { c.poke(); this.poi = { x: c.x, t: this.time }; } }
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
  settle() { SNAP = true; try { for (const c of this.chars) c.update(0); } finally { SNAP = false; } }
  step(seconds) {
    this.acc += seconds; let n = 0;
    while (this.acc >= STEP - 1e-9 && n < 600) { this.acc -= STEP; this.tick(STEP); n++; }
    if (n === 600) this.acc = 0;
  }
  tick(dt) {
    this.time += dt;
    for (const c of this.chars) c.update(dt);
    for (const p of this.props) { p.t += dt; p.vy += 900 * (p.s / 40) * dt; p.x += p.vx * dt; p.y += p.vy * dt; p.rot += p.vr * dt; if (p.y > p.ground - p.s * 0.2) { p.y = p.ground - p.s * 0.2; p.vy *= -0.35; p.vx *= 0.6; p.vr *= 0.5; } }
    this.props = this.props.filter((p) => p.t < 1.6);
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
    for (const p of this.props) if (lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, clamp(1.6 - p.t, 0, 1));
    for (const c of [...this.chars].sort((a, b) => a.d + (a.dz || 0) * 0.01 - b.d - (b.dz || 0) * 0.01)) c.draw(ctx);
    for (const p of this.props) if (!lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, clamp(1.6 - p.t, 0, 1));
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
      airborne: c.airborne, vx: c.vx, rig: c.rig.plan, accessory: c.accessoryOn, leader: c.leader ? c.leader.id : null, asleep: c.asleep, roost: c.roost ? c.roost.x : null, gear: c.body.gear != null ? c.body.gear : null, trick: c.trick ? c.trick.kind : null }; });
  }
}
export function whenPicturesChange(fn) { onPicture = fn; }
