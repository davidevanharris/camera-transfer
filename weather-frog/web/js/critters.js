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
  eyesShut() { return this.ch.asleep > 0.5 || this.blink > 0; }
  headAnchor() { return { x: 0, y: -this.top, rot: 0 }; }
  update() {} draw() {}
}

// ---- four legs
class QuadBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P, sloth = ch.rig.style === "sloth";
    this.bw = P.body[2]; this.bh = P.body[3];
    this.L = Math.min(P.front[3], P.back[3]) * 0.8;
    this.span = this.bw * 0.5;
    this.splay = sloth ? 34 * RAD : 0;
    this.A = (ch.move === "run" ? 32 : ch.move === "climb" ? 28 : 27) * RAD;
    this.duty = ch.move === "run" ? 0.42 : ch.move === "climb" ? 0.74 : 0.64;
    // Footfall order: a walk goes back-left, front-left, back-right, front-right; a run bounds with the pairs together.
    this.offsets = ch.move === "run" ? { bn: 0, bf: 0.08, fn: 0.45, ff: 0.53 } : { bn: 0, fn: 0.25, bf: 0.5, ff: 0.75 };
    this.stride = 2 * this.L * Math.sin(this.A) / this.duty;
    this.phase = ch.rand(); this.gait = 0;
    this.hb = this.L; this.hf = this.L;
    this.head = { x: 0, v: 0 }; this.tail = { x: 0, v: 0 }; this.wag = 0;
    this.natural = this.L * Math.cos(this.splay) + this.bh * 0.62 + P.head[3] * 0.55; this.fit = sloth ? 0.66 : 0.8;
    this.legs = {};
  }
  leg(p) {
    p = ((p % 1) + 1) % 1;
    if (p < this.duty) return { a: this.A * (1 - 2 * p / this.duty), lift: 0, stance: true };
    const u = (p - this.duty) / (1 - this.duty);
    return { a: -this.A + 2 * this.A * smooth(u), lift: Math.sin(Math.PI * u), stance: false };
  }
  update(dt) {
    const ch = this.ch, k = ch.k;
    const moving = clamp(Math.abs(ch.vx) / (ch.pace * 0.5 + 1e-6), 0, 1);
    this.gait = approach(this.gait, ch.airborne ? 0.4 : moving, 10, dt);
    this.phase += Math.abs(ch.vx) * dt / (this.stride * k);
    const lie = ch.asleep, g = this.gait;
    let hb = 0, hf = 0, nb = 0, nf = 0;
    for (const key of ["bn", "bf", "fn", "ff"]) {
      const l = this.leg(this.phase + this.offsets[key]), front = key[0] === "f";
      const base = front ? this.splay : -this.splay;
      let a = base + l.a * g;
      if (!front) a = lerp(a, 62 * RAD, smooth(Math.min(1, ch.sit * 2)) * (1 - g));          // sitting: back legs fold under
      if (key === "bn" && ch.scratch > 0) a += (0.9 + 0.35 * Math.sin(ch.t * 26)) * smooth(Math.min(1, ch.scratch * 3)) * (1 - g); // scratching
      a = lerp(a, (front ? 80 : 68) * RAD, lie);
      const lift = l.lift * g * (1 - lie);
      this.legs[key] = { a, lift };
      if (l.stance || g < 0.5) { const h = this.L * Math.cos(a); if (front) { hf += h; nf++; } else { hb += h; nb++; } }
    }
    const floor = this.bh * 0.3;
    this.hb = nb ? Math.max(floor, hb / nb) : approach(this.hb, this.L * 0.92, 12, dt);
    this.hf = nf ? Math.max(floor, hf / nf) : approach(this.hf, this.L * 0.92, 12, dt);
    // The head lags behind the body's bobbing; the tail swings, wags and blows in the wind.
    const bob = Math.sin(this.phase * TAU * 2) * 0.05 * g;
    const sniffing = ch.sniff > 0 ? 0.55 + 0.12 * Math.sin(ch.t * 16) : 0;
    spring(this.head, bob + ch.look * 0.3 + lie * 0.42 + ch.nod + sniffing + Math.sin(ch.t * 0.8 + ch.seedPhase) * 0.05, 90, 12, dt);
    this.wag = Math.max(0, this.wag - dt);
    spring(this.tail, -0.25 * g + ch.wind * 0.3 + (this.wag > 0 ? Math.sin(ch.t * 14) * 0.35 : Math.sin(ch.t * 1.3 + ch.seedPhase) * 0.06) + lie * 0.35, 60, 9, dt);
    const P = this.P;
    this.top = (this.hb + this.hf) / 2 + this.bh * 0.62 + P.head[3] * 0.5 * (1 - lie * 0.6);
  }
  frame() {
    const breathe = 1 + Math.sin(this.ch.t * this.ch.breathRate + this.ch.seedPhase) * 0.032 * (1 + this.ch.pant);
    const rot = -Math.atan2(this.hf - this.hb, this.span) * 0.9;
    const cy = -((this.hb + this.hf) / 2 + this.bh * 0.14);
    return { rot, cy, breathe };
  }
  at(f, lx, ly) { const c = Math.cos(f.rot), s = Math.sin(f.rot); return { x: lx * c - ly * s, y: f.cy + lx * s + ly * c }; }
  headAnchor() { const f = this.frame(), n = this.at(f, this.bw * 0.4, -this.bh * 0.24); return { x: n.x + this.P.head[2] * 0.12, y: n.y - this.P.head[3] * 0.62, rot: f.rot + this.head.x }; }
  draw(ctx) {
    const P = this.P, f = this.frame(), L = this.L;
    const drawLeg = (key, name, dx) => {
      const front = key[0] === "f", l = this.legs[key]; if (!l) return;
      const hip = this.at(f, (front ? 1 : -1) * this.span / 2 + dx, this.bh * 0.14), r = P[name]; if (!r) return;
      this.put(ctx, name, hip.x, hip.y - l.lift * L * 0.07, -l.a, r[2] / 2, r[3] - L, 1, 1 - 0.2 * l.lift);
    };
    drawLeg("bf", P.backFar ? "backFar" : "back", this.bw * 0.07);
    drawLeg("ff", P.frontFar ? "frontFar" : "front", this.bw * 0.07);
    if (this.ch.rig.tail && P.extra) { const t = this.at(f, -this.bw * 0.43, -this.bh * 0.1); this.put(ctx, "extra", t.x, t.y, f.rot + this.tail.x, P.extra[2] * 0.94, P.extra[3] * 0.5); }
    ctx.save(); ctx.translate(0, f.cy); ctx.rotate(f.rot); ctx.scale(1, f.breathe); this.part(ctx, "body", this.bw / 2, this.bh / 2); ctx.restore();
    drawLeg("bn", "back", 0); drawLeg("fn", "front", 0);
    const n = this.at(f, this.bw * 0.4, -this.bh * 0.24), hd = this.eyesShut() && P.headShut ? "headShut" : "head";
    this.put(ctx, hd, n.x, n.y + this.ch.asleep * this.bh * 0.16, f.rot + this.head.x, P.head[2] * 0.34, P.head[3] * 0.7);
  }
}

// ---- frogs: a three-part back leg that folds into a Z and unfolds to launch
class FrogBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P;
    this.bw = P.body[2]; this.bh = P.body[3];
    // The part sheets draw arms and legs much too big for the body, so they are drawn smaller (limb scale).
    const m = this.m = ch.rig.limb != null ? ch.rig.limb : 0.55;
    this.lt = P.thigh[3] * 0.78 * m; this.ls = P.shin[3] * 0.8 * m; this.lf = P.foot[2] * 0.86 * m; this.la = P.arm[3] * 0.84 * m; this.footH = P.foot[3] * m;
    this.e = 0; this.eFar = 0; this.trail = 0; this.arm = 0.2; this.phase = ch.rand(); this.crawl = 0;
    this.sit = ch.rig.sit != null ? ch.rig.sit : 0; this.pitch = { x: this.sit, v: 0 }; this.shift = 0;
    this.natural = this.bh * 0.95 + this.lt * Math.cos(72 * RAD) + this.ls * Math.cos(66 * RAD) + this.footH * 0.8; this.fit = 0.66;
    this.hip = 0;
  }
  // Leg angles, from straight down, positive toward the front: folded (e = 0) to stretched out behind (e = 1).
  // Stretched means two things: pushing off the ground (legs point down and back, lifting the body) and
  // trailing behind in the air. `this.trail` blends between them.
  angles(e) { const tr = this.trail; return { t: lerp(72, lerp(-36, -64, tr), e) * RAD, s: lerp(-66, lerp(-44, -84, tr), e) * RAD, f: lerp(90, lerp(-52, -106, tr), e) * RAD }; }
  hipHeight(e) { const a = this.angles(e); return Math.max(this.footH * 0.5, this.lt * Math.cos(a.t) + this.ls * Math.cos(a.s) + Math.max(this.footH * 0.8, this.lf * Math.cos(a.f))); }
  // How far the ankle sits in front of the hip. The foot stays where it is, so the body moves by the difference.
  reach(e) { const a = this.angles(e); return this.lt * Math.sin(a.t) + this.ls * Math.sin(a.s); }
  update(dt) {
    const ch = this.ch, k = ch.k;
    let e = 0, eFar = 0, arm = 0.2, pitch = this.sit + ch.asleep * 0.12;
    if (ch.airborne) {
      const rising = ch.vy > 0;
      e = rising ? 1 : lerp(1, 0.3, clamp(-ch.vy / (ch.g * 0.22), 0, 1)); eFar = e;
      arm = rising ? -0.5 : 1.0;
      pitch = this.sit - Math.atan2(ch.vy, Math.abs(ch.vx) + 1) * 0.7 + 0.25;
    } else if (ch.launch > 0) { e = eFar = ch.launch; arm = -0.2; pitch = this.sit - 0.2; }
    else if (ch.move !== "hop" && Math.abs(ch.vx) > 1) {
      // Walking frogs and toads crawl: each back leg pushes in turn, the arms swing.
      this.phase += Math.abs(ch.vx) * dt / (this.lt * 1.3 * k);
      const push = (p) => { p = ((p % 1) + 1) % 1; return p < 0.6 ? 0.5 * (p / 0.6) : 0.5 * (1 - (p - 0.6) / 0.4); };
      e = push(this.phase); eFar = push(this.phase + 0.5); arm = 0.2 + 0.75 * Math.sin(this.phase * TAU); pitch = this.sit + 0.09 * Math.sin(this.phase * TAU * 2);
    }
    if (ch.stretch > 0 && !ch.airborne) eFar = Math.max(eFar, 0.28 * Math.sin(Math.PI * Math.min(1, ch.stretch / 0.9)));
    if (ch.reachT > 0 && !ch.airborne) arm = 0.2 + 0.9 * Math.sin(Math.PI * Math.min(1, ch.reachT / 0.8));
    if (ch.crouch > 0) pitch += 0.12 * ch.crouch;
    this.trail = approach(this.trail, ch.airborne ? 1 : 0, ch.airborne ? 9 : 30, dt);
    this.e = approach(this.e, e, 34, dt); this.eFar = approach(this.eFar, eFar, 34, dt); this.arm = approach(this.arm, arm, 16, dt);
    spring(this.pitch, pitch + ch.nod * 0.5, 120, 14, dt);
    const big = ch.stretch > 0 && !ch.airborne && ch.launch <= 0 ? this.e : Math.max(this.e, this.eFar);
    const hipNow = this.hipHeight(big) * (1 - 0.25 * ch.crouch) * (1 - 0.3 * ch.asleep);
    this.hip = ch.airborne ? approach(this.hip, this.hipHeight(0.25), 5, dt) : approach(this.hip, hipNow, 40, dt);
    this.shift = this.reach(0) - this.reach(big);
    this.top = this.hip + this.bh * 1.0;
  }
  frame() {
    const rot = this.pitch.x, hipL = { x: -this.bw * 0.3, y: this.bh * 0.3 };
    // The body hangs from the hip: put the hip at its height, then find the body centre.
    const c = Math.cos(rot), s = Math.sin(rot);
    const cx = -(hipL.x * c - hipL.y * s) - this.bw * 0.18 + this.shift, cy = -this.hip - (hipL.x * s + hipL.y * c);
    return { rot, cx, cy };
  }
  at(f, lx, ly) { const c = Math.cos(f.rot), s = Math.sin(f.rot); return { x: f.cx + lx * c - ly * s, y: f.cy + lx * s + ly * c }; }
  headAnchor() { const f = this.frame(), p = this.at(f, this.bw * 0.3, -this.bh * 0.5); return { x: p.x, y: p.y, rot: f.rot * 0.6 }; }
  draw(ctx) {
    const P = this.P, f = this.frame(), ch = this.ch;
    const leg = (e, far) => {
      const a = this.angles(e), sfx = far ? "Far" : "", dx = far ? this.bw * 0.06 : 0, dy = far ? -this.bh * 0.03 : 0;
      const hip = this.at(f, -this.bw * 0.3, this.bh * 0.3); hip.x += dx; hip.y += dy;
      const knee = { x: hip.x + this.lt * Math.sin(a.t), y: hip.y + this.lt * Math.cos(a.t) };
      const ankle = { x: knee.x + this.ls * Math.sin(a.s), y: knee.y + this.ls * Math.cos(a.s) };
      const name = (n) => (P[n + sfx] ? n + sfx : n);
      const m = this.m;
      this.put(ctx, name("foot"), ankle.x, ankle.y, -(a.f - Math.PI / 2), P.foot[2] * 0.07, P.foot[3] * 0.5, m, m);
      this.put(ctx, name("shin"), knee.x, knee.y, -a.s, P.shin[2] / 2, P.shin[3] * 0.1, m, m);
      this.put(ctx, name("thigh"), hip.x, hip.y, -a.t, P.thigh[2] / 2, P.thigh[3] * 0.11, m, m);
    };
    const arm = (far) => {
      const sh = this.at(f, this.bw * 0.2, this.bh * 0.22), n = far && P.armFar ? "armFar" : "arm";
      this.put(ctx, n, sh.x + (far ? this.bw * 0.07 : 0), sh.y, -(this.arm + (far ? 0.25 : 0)), P.arm[2] / 2, P.arm[3] * 0.08, this.m, this.m);
    };
    leg(this.eFar, true); arm(true);
    // A frog's throat never stops: a quick shallow pulse, deeper when it gulps.
    const breathe = 1 + Math.sin(ch.t * 9 + ch.seedPhase) * (0.022 + 0.035 * Math.min(1, ch.gulp)) * (ch.airborne ? 0 : 1);
    ctx.save(); ctx.translate(f.cx, f.cy); ctx.rotate(f.rot); ctx.scale(1, breathe * (1 - 0.08 * ch.asleep));
    this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2); ctx.restore();
    arm(false); leg(this.e, false);
  }
}

// ---- bats and birds: flapping wings, real flight
class FlyerBody extends Body {
  constructor(ch) {
    super(ch);
    const P = this.P;
    this.bat = ch.rig.plan === "bat";
    this.bw = P.body[2]; this.bh = P.body[3]; this.ws = P.wing[3]; this.wingScale = ch.rig.wingScale || Math.min(ch.rig.plan === "bat" ? 1.5 : 1.15, (1.25 * this.bw) / this.ws);
    this.flap = ch.rand() * TAU; this.open = 0; this.pitch = { x: 0, v: 0 }; this.tail = { x: 0, v: 0 }; this.sway = { x: 0, v: 0 };
    this.legL = P.leg ? P.leg[3] * 0.85 : this.bh * 0.5;
    this.natural = this.bat ? this.bw * 1.05 + this.legL * 0.6 : this.bh + this.legL; this.fit = this.bat ? 0.78 : 0.62;
    this.perch = this.bat ? 1 : 0;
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
    spring(this.tail, flying ? -this.pitch.x * 0.6 : Math.sin(ch.t * 2.1 + ch.seedPhase) * 0.08 + ch.wind * 0.2, 60, 9, dt);
    spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
    const hang = this.bat ? 1 - this.open : 0;
    this.hang = hang;
    this.top = this.bat ? this.bh : this.legL * (1 - this.open) * (1 - 0.3 * ch.asleep) + this.bh;
  }
  headAnchor() { return this.bat ? null : { x: this.bw * 0.28, y: -(this.legL * (1 - this.open) + this.bh * 0.95), rot: this.pitch.x }; }
  draw(ctx) {
    const P = this.P, ch = this.ch, o = this.open, bat = this.bat;
    const wing = (far) => {
      const name = far && P.wingFar ? "wingFar" : "wing", ph = this.flap + (far ? 0.5 : 0);
      // The wing picture points up from the shoulder. Squashing it through zero swings it down: one flap.
      const beat = Math.sin(ph), sy = lerp(0.2, 1, (beat + 1) / 2) * (beat > -0.2 ? 1 : 1) * (beat < -0.55 ? -1 : 1);
      const down = beat < -0.55 ? lerp(0.35, 0.8, (-beat - 0.55) / 0.45) : null;
      ctx.save(); ctx.translate(far ? this.bw * 0.1 : 0, far ? -this.bh * 0.04 : 0); ctx.rotate(-0.25 + 0.2 * Math.cos(ph));
      const ws = this.wingScale; ctx.scale((far ? 0.92 : 1) * ws, (down != null ? -down : sy) * ws); this.part(ctx, name, P.wing[2] * 0.85, P.wing[3] * 0.95, o); ctx.restore();
    };
    if (bat) {
      // At rest a bat hangs head down from its twig and sways. In flight the body levels out.
      const twigY = -ch.hangHeight / ch.k, hang = this.hang, rot = lerp(this.pitch.x, Math.PI / 2 + this.sway.x, hang);
      const cy = lerp(-ch.y / ch.k, twigY + this.legL * 0.7 + this.bw * 0.5, hang);
      if (hang > 0.02 && P.extra) { ctx.save(); ctx.globalAlpha *= clamp(hang * 1.5, 0, 1); this.part(ctx, "extra", -(-P.extra[2] / 2), -(twigY - P.extra[3] * 0.5)); ctx.restore(); }
      if (hang > 0.5 && P.leg) this.put(ctx, "leg", this.sway.x * this.legL * 0.3, twigY + P.extra[3] * 0.1, this.sway.x, P.leg[2] / 2, P.leg[3] * 0.1);
      ctx.save(); ctx.translate(Math.sin(this.sway.x) * this.bw * 0.4 * hang, cy); ctx.rotate(rot);
      if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.08, -this.bh * 0.12); wing(true); ctx.restore(); }
      this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
      if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.08, -this.bh * 0.12); wing(false); ctx.restore(); }
      if (o < 0.95 && P.wingFold) { ctx.save(); ctx.translate(this.bw * 0.06, 0); ctx.rotate(-Math.PI / 2 - 0.05); ctx.scale(0.9 + 0.1 * ch.asleep, 0.9); this.part(ctx, "wingFold", P.wingFold[2] / 2, P.wingFold[3] * 0.1, 1 - o); ctx.restore(); }
      ctx.restore();
      return;
    }
    const stand = this.legL * (1 - o) * (1 - 0.3 * ch.asleep), cy = -(stand + this.bh * 0.5);
    if (P.leg && o < 0.9) for (const dx of [0.06, -0.04]) this.put(ctx, dx > 0 && P.legFar ? "legFar" : "leg", this.bw * dx, cy + this.bh * 0.3, 0, P.leg[2] / 2, P.leg[3] - this.legL - this.bh * 0.2, 1, 1 - o);
    ctx.save(); ctx.translate(0, cy); ctx.rotate(this.pitch.x);
    const fluff = 1 + 0.05 * ch.asleep + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.015;
    if (P.tail) this.put(ctx, "tail", -this.bw * 0.4, this.bh * 0.02, this.tail.x - 0.1, P.tail[2] * 0.95, P.tail[3] * 0.5);
    if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.04, -this.bh * 0.1); wing(true); ctx.restore(); }
    ctx.save(); ctx.scale(fluff, fluff); this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2); ctx.restore();
    if (o > 0.05) { ctx.save(); ctx.translate(this.bw * 0.04, -this.bh * 0.1); wing(false); ctx.restore(); }
    if (o < 0.95 && P.wingFold) { ctx.save(); ctx.translate(this.bw * 0.05, -this.bh * 0.08); ctx.rotate(0.35); ctx.scale(0.8, 0.8); this.part(ctx, "wingFold", P.wingFold[2] * 0.78, P.wingFold[3] * 0.1, 1 - o); ctx.restore(); }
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
    for (let i = 0; i <= this.n; i++) {
      const env = Math.min(1, 0.25 + i / 7) * (1 - 0.35 * Math.pow(i / this.n, 2));
      this.pts[i].x = -i * this.seg * 0.92;
      const amp = this.th * 1.7 * env * this.swing;
      // Seen from the side the sideways bends show as low arches: keep every bend on or above the ground.
      this.pts[i].y = (Math.sin(this.wave - (i * this.seg * TAU) / this.lambda) - 1) * amp;
    }
    spring(this.lift, (speed < 1 ? 0.45 : 0.04) * (1 - ch.asleep) + ch.nod, 40, 9, dt);
    this.tongue -= dt; if (this.tongue < -2.5 - ch.rand() * 3 && !ch.asleep) this.tongue = 0.35;
  }
  // The top of the head, as it was last drawn (so a hat sits on the head wherever the head is).
  headAnchor() { return this.hat || { x: this.th, y: -this.th * 1.3, rot: 0 }; }
  draw(ctx) {
    const P = this.P, pts = this.pts, n = this.n, th = this.th, strip = P.strip, pic = this.ch.partsPic;
    if (!pic.ok) return;
    const ground = -th * 0.5, sw = strip[2], slice = Math.min(sw * 0.2, this.seg * 1.2), usable = Math.max(1, sw - slice - 2);
    const lifted = (i) => this.lift.x * th * 1.6 * Math.pow(Math.max(0, 1 - i / 6), 2);
    const P2 = (i) => ({ x: pts[i].x, y: ground + pts[i].y * 0.42 - lifted(i) });
    // Tail first, head last, so the nearer coils overlap properly.
    const tip = P2(n), prev = P2(n - 1), ta = Math.atan2(prev.y - tip.y, prev.x - tip.x);
    if (P.tailTip) { ctx.save(); ctx.translate(prev.x, prev.y); ctx.rotate(ta); const s = (th * 0.52) / P.tailTip[3]; ctx.scale(s, s); this.part(ctx, "tailTip", P.tailTip[2] * 0.98, P.tailTip[3] / 2); ctx.restore(); }
    for (let i = n - 1; i >= 1; i--) {
      const a = P2(i), b = P2(i - 1), ang = Math.atan2(b.y - a.y, b.x - a.x), d = Math.hypot(b.x - a.x, b.y - a.y);
      const t = i / n, w = th * (1 - 0.5 * t * t);
      const sx = strip[0] + 1 + ((i * slice * 0.8) % usable);
      ctx.save(); ctx.translate(a.x, a.y); ctx.rotate(ang);
      ctx.drawImage(pic.img, sx, strip[1], slice, strip[3], -1, -w / 2, d + 2, w); ctx.restore();
    }
    const h = P2(0), nx = P2(1), ha = Math.atan2(h.y - nx.y, h.x - nx.x), flip = Math.cos(ha) < 0;
    const name = this.eyesShut() && P.headShut ? "headShut" : this.tongue > 0 && P.headTongue ? "headTongue" : "head";
    if (this.hood) { const s = (th * 2.9) / P.head[3]; this.hat = { x: h.x, y: h.y + th * 0.4 - P.head[3] * s * 0.9, rot: 0 }; ctx.save(); ctx.translate(h.x, h.y + th * 0.4); ctx.scale(s, s); this.part(ctx, name, P[name][2] * 0.5, P[name][3] * 0.92); ctx.restore(); return; }
    ctx.save(); ctx.translate(nx.x, nx.y); ctx.rotate(ha); if (flip) ctx.scale(1, -1);
    const hs = (th * 1.25) / Math.min(P.head[3], th * 2.2) * (P.head[3] > th * 2.2 ? th * 2.2 / P.head[3] : 1) || 1;
    this.hat = { x: nx.x + Math.cos(ha) * P.head[2] * hs * 0.6, y: nx.y + Math.sin(ha) * P.head[2] * hs * 0.6 - P.head[3] * hs * 0.42, rot: flip ? 0 : ha };
    ctx.scale(hs, hs); this.part(ctx, name, P[name][2] * 0.08, P[name][3] * 0.5); ctx.restore();
  }
}

// ---- no rig yet: the old drawings, moved with the same physics (squash, stretch, hops, flaps)
class SpriteBody extends Body {
  constructor(ch) { super(ch); this.P = {}; this.natural = 256; this.fit = 1; this.top = 230; this.step = 0; this.sprite = true; }
  update(dt) { this.step += Math.abs(this.ch.vx) * dt / (this.ch.size * 0.3) + (this.ch.airborne && this.ch.move === "fly" ? dt * 4 : 0); this.top = 230; }
  draw(ctx) {
    const ch = this.ch, moving = Math.abs(ch.vx) > 2 || ch.airborne;
    const cell = ch.asleep > 0.5 ? 5 : moving ? (Math.floor(this.step) % 2 ? 2 : 1) : ch.accessoryOn ? ch.restCell : 0;
    ch.drawCell(ctx, cell, 1);
  }
}
const BODIES = { quad: QuadBody, frog: FrogBody, bat: FlyerBody, bird: FlyerBody, snake: SnakeBody };

// ---------------------------------------------------------------- one animal
class Character {
  constructor(world, spec) {
    Object.assign(this, { world, id: spec.id, kind: spec.kind, move: spec.move || "walk", size: spec.size, d: spec.d,
      low: spec.low, high: spec.high, leader: null, slot: spec.slot || 0, spacing: spec.spacing || 0 });
    this.rand = makeRng(fnv(spec.id) ^ Math.imul(world.seed + 1, 2654435761));
    this.seedPhase = this.rand() * TAU;
    this.sheet = picture(world.base + spec.id + ".webp");
    const rig = world.rigs && world.rigs[spec.id];
    this.rig = rig || { plan: "sprite", parts: {} };
    this.partsPic = rig ? picture(world.base + spec.id + "-parts.webp") : { ok: false };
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
    this.hangHeight = size * 1.05;
    if (this.hung) { this.perchY = this.hangHeight - (this.body.legL * 0.7 + this.body.bw * 0.5) * this.k; if (!this.airborne) this.y = this.perchY; }
  }
  get restCell() { return REST_CELL[this.world.mood] || 0; }
  get hung() { return this.rig.plan === "bat"; }
  // ---- what to do next
  setState(s) { if (this.state !== s) { this.state = s; this.stateT = 0; } }
  // Each animal keeps to its own stretch of ground: the group's range, shifted along by its place in the group.
  goTo(x, then, delay = 0) { const off = this.spacing * this.slot; this.plan = { x: clamp(x, this.low + off, this.high + off), then: then || "rest", delay, started: false }; this.pose = null; }
  think(dt) {
    const w = this.world, fx = WEATHER[w.mood] || {};
    if (this.plan) {
      const p = this.plan;
      if (p.delay > 0) { p.delay -= dt; return; }
      if (!p.started) {
        // Already there: do the thing without setting off (and without losing the hat).
        if (Math.abs(p.x - this.x) < Math.max(2, this.size * 0.03) && !this.airborne) { this.plan = null; if (p.then !== "rest") this.act(p.then); return; }
        p.started = true; this.dropAccessory(); this.setState("move"); this.asleep = 0;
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
    if (what !== "sleep") this.dropAccessory(); // a nightcap (or hat) stays on for a nap
    if (what === "sleep") { this.setState("sleep"); this.hold = 9 + this.rand() * 3; }
    else if (what === "hop") { this.setState("hop"); this.hold = 0.9; this.jump(0.55); }
    else if (what === "eat" || what === "special") { this.setState(what); this.hold = 4; this.pose = this.body.sprite ? { cell: what === "eat" ? 3 : 4 } : null; }
    else { this.setState("rest"); }
  }
  jump(power) { if (!this.airborne && !this.flyer) { this.vy = this.g * 0.33 * power; this.airborne = true; this.squash.v = 3; } }
  poke() { if (this.state === "sleep") { this.setState("rest"); this.pose = null; } this.jump(0.7); if (this.body.wag != null) this.body.wag = 1.5; this.nod = -0.3; }
  dropAccessory() {
    if (!this.accessoryOn) return;
    this.accessoryOn = false;
    const a = this.accessoryPoint();
    this.world.props.push({ kind: ACCESSORY[this.restCell], x: a.x, y: a.y, vx: -this.facing * this.size * 0.5 + this.wind * this.size, vy: -this.size * 1.6, rot: 0, vr: (this.rand() - 0.5) * 10, s: this.size * 0.34, t: 0, ground: this.world.ground(this.d) });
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
      else {
        if (dir !== this.facing && Math.abs(dist) > this.size * 0.05) { this.facing = dir; this.turn = 0.2; }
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
    const perchY = this.hung ? this.perchY : 0, cruise = this.size * 1.05;
    if (p && !arrived) {
      if (!this.airborne) { this.airborne = true; this.vy = this.hung ? -this.size * 0.6 : this.size * 1.6; this.trip = Math.max(Math.abs(p.x - this.x), 1); }
      const dist = Math.abs(p.x - this.x), near = clamp(dist / (this.size * 1.4), 0, 1);
      // Birds climb to a cruising height and come down to land; bats let go, swoop low and swing back up to the twig.
      const done = 1 - clamp(dist / this.trip, 0, 1);
      const targetY = this.hung ? perchY - this.size * 0.28 * Math.sin(Math.PI * done) : lerp(perchY, cruise, smooth(near * 1.3));
      const before = this.vx;
      this.vx = approach(this.vx, want, 3.2, dt); this.ax = (this.vx - before) / (dt * (this.pace + 1e-6));
      this.vy = approach(this.vy, (targetY - this.y) * 3.2, 5, dt);
      this.x += this.vx * dt; this.y += this.vy * dt;
      if (this.y < this.size * 0.3 && this.hung) this.y = this.size * 0.3;
      if (!this.hung && this.y < 0) { this.y = 0; }
    } else if (this.airborne) {
      // Arrived (or nowhere to go): settle onto the perch.
      this.vx = approach(this.vx, 0, 6, dt); this.x += this.vx * dt;
      this.vy = approach(this.vy, (perchY - this.y) * 5, 8, dt); this.y += this.vy * dt;
      if (Math.abs(this.y - perchY) < this.size * 0.03 && Math.abs(this.vx) < this.pace * 0.1) {
        this.y = perchY; this.vy = 0; this.vx = 0; this.airborne = false; this.squash.v -= 2;
        if (this.body.sway) this.body.sway.v += this.facing * 2.5;
        if (arrived) this.arrive();
      }
    }
  }
  arrive() { const p = this.plan; this.plan = null; this.vx = 0; if (p) this.act(p.then); this.wait = Math.max(this.wait, 2 + this.rand() * 3); }
  // ---- one step of the simulation
  update(dt) {
    const w = this.world, fx = WEATHER[w.mood] || {};
    this.t += dt; this.stateT += dt;
    this.think(dt);
    this.steer(dt);
    const resting = this.state === "rest" && !this.plan && !this.airborne;
    if (resting) this.fidget(dt);
    const acting = !this.body.sprite && (this.state === "eat" || this.state === "special") && !this.airborne;
    if (acting) this.perform();
    for (const key of ["sniff", "sit", "scratch", "gulp", "stretch", "reachT", "peck", "wingStretch", "ripple", "lookHold"]) this[key] = resting || acting ? Math.max(0, this[key] - dt) : 0;
    if (this.lookHold <= 0) this.lookBias = 0;
    // Accessories go back on after a quiet moment; they come off (and fall) when the animal sets off.
    this.restT = resting ? this.restT + dt : 0;
    if (resting && this.restT > 1.2 && this.restCell && !this.accessoryOn && !this.hung) this.accessoryOn = true;
    this.asleep = approach(this.asleep, this.state === "sleep" ? 1 : 0, 3, dt);
    this.poseMix = approach(this.poseMix, this.pose ? 1 : 0, 9, dt);
    if (this.pose) this.lastPose = this.pose;
    spring(this.squash, 1, 160, 13, dt); this.squash.x = clamp(this.squash.x, 0.7, 1.3);
    this.turn = approach(this.turn, 1, 12, dt);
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
    if (resting && target != null && Math.sign(target - this.x) !== this.facing && Math.abs(target - this.x) > this.size * 0.6 && this.restT > 0.8) { this.facing = -this.facing; this.turn = 0.15; }
    this.body.update(dt);
  }
  box() {
    const gy = this.world.ground(this.d), h = Math.max(this.size * 0.5, this.body.top * this.k);
    if (this.hung) { const mid = gy - lerp(this.y, this.perchY, this.body.hang || 0); return { x: this.x, top: mid - this.size * 0.5, bottom: mid + this.size * 0.5, w: this.size }; }
    const bottom = gy - this.y, top = bottom - h;
    return { x: this.x, top, bottom, w: this.size };
  }
  drawCell(ctx, cell, alpha) {
    // One cell of the 5 x 2 drawing sheet, standing on the origin, 256 units tall.
    if (!this.sheet.ok) return;
    const im = this.sheet.img, cw = im.naturalWidth / 5, chh = im.naturalHeight / 2;
    ctx.save(); ctx.globalAlpha *= alpha; ctx.drawImage(im, (cell % 5) * cw, Math.floor(cell / 5) * chh, cw, chh, -128, -256, 256, 256); ctx.restore();
  }
  draw(ctx) {
    const w = this.world, gy = w.ground(this.d), sq = this.squash.x;
    const lean = this.wind * 0.07 + (this.shakeT > 0 ? Math.sin(this.t * 55) * 0.09 * this.shakeT : 0);
    const jitter = this.shiver ? Math.sin(this.t * 70) * this.size * 0.006 : 0;
    // Shadow on the ground: smaller and fainter the higher the animal is.
    const air = clamp(Math.abs(this.y) / (this.size * 1.2), 0, 1);
    ctx.save(); ctx.globalAlpha *= 0.2 * (1 - 0.6 * air); ctx.fillStyle = "#000"; ctx.beginPath();
    ctx.ellipse(this.x, gy + this.size * 0.01, this.size * (this.rig.plan === "snake" ? 0.5 : 0.32) * (1 - 0.4 * air), this.size * 0.045 * (1 - 0.4 * air), 0, 0, TAU); ctx.fill(); ctx.restore();
    ctx.save();
    ctx.translate(this.x + jitter, gy - (this.hung ? 0 : this.y));
    ctx.rotate(lean);
    ctx.scale(this.facing * this.turn * (2 - sq), sq);
    const mix = this.poseMix;
    if (mix < 0.98 && !(this.body.sprite && mix > 0.5)) {
      ctx.save(); ctx.globalAlpha *= 1 - mix; ctx.scale(this.k, this.k); this.body.draw(ctx); ctx.restore();
    }
    if (mix > 0.02 && this.lastPose) {
      const s = (this.size / 256) * (0.9 + 0.1 * mix), breathe = 1 + Math.sin(this.t * 2.4 + this.seedPhase) * 0.015;
      ctx.save(); ctx.scale(s, s * breathe); this.drawCell(ctx, this.lastPose.cell, this.body.sprite ? 1 : mix); ctx.restore();
    }
    ctx.restore();
    if (this.accessoryOn && mix < 0.5) { const a = this.accessoryPoint(); if (!a.none) drawProp(ctx, ACCESSORY[this.restCell], a.x, a.y, a.rot + lean, this.size * 0.34, 1); }
    if (this.asleep > 0.6) { // sleepy Zs
      const z = (this.t * 0.5) % 1, b = this.box();
      ctx.save(); ctx.globalAlpha *= Math.sin(Math.PI * z) * 0.9; ctx.fillStyle = "#fff"; ctx.font = `bold ${Math.round(this.size * (0.13 + 0.08 * z))}px system-ui, sans-serif`;
      ctx.fillText("z", this.x + this.facing * this.size * (0.2 + 0.12 * z), b.top + this.size * (0.15 - 0.25 * z)); ctx.restore();
    }
  }
}

// The four small accessories, drawn by the engine so they can sit on a moving head and fall off with physics.
function drawProp(ctx, kind, x, y, rot, s, alpha) {
  ctx.save(); ctx.translate(x, y); ctx.rotate(rot); ctx.scale(s / 40, s / 40); ctx.globalAlpha *= alpha; ctx.lineWidth = 1.5; ctx.lineJoin = "round";
  const shape = (fill, stroke, make) => { ctx.beginPath(); make(); ctx.fillStyle = fill; ctx.fill(); ctx.strokeStyle = stroke; ctx.stroke(); };
  if (kind === "hat") {
    shape("#f2c94c", "#6b4e00", () => ctx.ellipse(0, 0, 19, 4.5, 0, 0, TAU));
    shape("#f7d76b", "#6b4e00", () => { ctx.moveTo(-10, 0); ctx.quadraticCurveTo(-9, -15, 0, -15); ctx.quadraticCurveTo(9, -15, 10, 0); ctx.closePath(); });
  } else if (kind === "leaf") {
    ctx.strokeStyle = "#1e4d25"; ctx.beginPath(); ctx.moveTo(-6, 6); ctx.lineTo(-2, -8); ctx.stroke();
    shape("#3f9a4b", "#1e4d25", () => { ctx.moveTo(-22, -8); ctx.quadraticCurveTo(-4, -30, 22, -12); ctx.quadraticCurveTo(2, -4, -22, -8); });
  } else if (kind === "scarf") {
    shape("#d64545", "#6b1414", () => { ctx.moveTo(-11, 0); ctx.quadraticCurveTo(-10, -16, 0, -16); ctx.quadraticCurveTo(10, -16, 11, 0); ctx.closePath(); });
    shape("#fff", "#6b1414", () => ctx.rect(-12, -3, 24, 5));
    shape("#fff", "#6b1414", () => ctx.arc(0, -18, 4, 0, TAU));
  } else if (kind === "nightcap") {
    shape("#5a63c8", "#232a6b", () => { ctx.moveTo(-11, 0); ctx.quadraticCurveTo(-6, -20, 14, -14); ctx.quadraticCurveTo(6, -8, 11, 0); ctx.closePath(); });
    shape("#fff", "#232a6b", () => ctx.arc(15, -14, 3.6, 0, TAU));
    shape("#fff", "#232a6b", () => ctx.rect(-12, -3, 24, 5));
  }
  ctx.restore();
}

// ---------------------------------------------------------------- the world
export class World {
  constructor({ seed = 1, base = "sprites/", rigs = null } = {}) {
    this.seed = seed; this.base = base; this.rigs = rigs; this.chars = []; this.props = []; this.drops = [];
    this.W = 400; this.ground = () => 300; this.mood = "sunny"; this.time = 0; this.acc = 0; this.poi = null; this.rand = makeRng(seed ^ 0x9e3779b9);
  }
  // members: [{ id, kind, move, size, d, home (0..1), low, high (0..1), leaderId, index, spacing (0..1) }]
  setCast(members, { W, ground, sizeOf }) {
    const old = new Map(this.chars.map((c) => [c.id, c]));
    const oldW = this.W; this.W = W; this.ground = ground;
    this.chars = members.map((m) => {
      const size = sizeOf(m), spec = { id: m.id, kind: m.kind, move: m.leaderMove || m.move, size, d: m.d, low: m.low * W, high: m.high * W, slot: m.index, spacing: m.spacing * W,
        x: clamp((m.home + m.spacing * m.index) * W, 0, W), facing: m.index % 2 ? -1 : 1 };
      const c = old.get(m.id);
      if (c && c.rig === ((this.rigs && this.rigs[m.id]) || c.rig)) { const rel = c.x / (oldW || W); Object.assign(c, { d: m.d, low: spec.low, high: spec.high, spacing: spec.spacing }); c.x = rel * W; if (c.plan) c.plan.x = (c.plan.x / (oldW || W)) * W; c.resize(size); return c; }
      return new Character(this, spec);
    });
    for (const [i, m] of members.entries()) this.chars[i].leader = m.index ? this.chars.find((c) => c.id === m.leaderId) || null : null;
  }
  setMood(mood) { if (mood !== this.mood) { this.mood = mood; this.props = []; for (const c of this.chars) if (c.accessoryOn) c.accessoryOn = false; } }
  // A leader decides; its followers do the same a moment later, beside it.
  direct(leader, what, x) {
    const group = this.chars.filter((c) => c === leader || c.leader === leader);
    for (const c of group) {
      const delay = c === leader ? 0 : 0.35 * c.slot + c.rand() * 0.3;
      if (what === "go") c.goTo(x + c.spacing * c.slot, "rest", delay);
      else if (c === leader) c.act(what);
      else if (c.state === "sleep" && what !== "sleep") continue; // let a sleeping friend sleep
      else { c.plan = null; c.act(what === "special" && c.rand() < 0.5 ? "eat" : what); if (what === "sleep") c.hold = leader.hold - 0.3 * c.slot; } // a group naps and wakes together
    }
  }
  // Everyone goes to a place, then does something there. Used by the hidden spots and by taps on the ground.
  sendAll(x, then, instant) {
    this.poi = { x, t: this.time };
    for (const c of this.chars) {
      const tx = clamp(x, c.low, c.high) + c.spacing * c.slot;
      if (instant) { c.x = tx; c.plan = null; c.vx = 0; c.setState("rest"); }
      else { if (c.state === "sleep") c.setState("rest"); c.pose = null; c.goTo(tx, then, c.leader ? 0.3 * c.slot + c.rand() * 0.25 : c.rand() * 0.15); }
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
    for (const d of this.drops) { d.t += dt; d.vy += 1400 * dt; d.x += d.vx * dt; d.y += d.vy * dt; }
    this.drops = this.drops.filter((d) => d.t < 0.6);
  }
  draw(ctx) {
    for (const c of [...this.chars].sort((a, b) => a.d - b.d)) c.draw(ctx);
    for (const p of this.props) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, clamp(1.6 - p.t, 0, 1));
    if (this.drops.length) { ctx.save(); ctx.fillStyle = "#cfe9ff"; for (const d of this.drops) { ctx.globalAlpha = 1 - d.t / 0.6; ctx.beginPath(); ctx.arc(d.x, d.y, 2, 0, TAU); ctx.fill(); } ctx.restore(); }
  }
  // What the page needs to place buttons and name tags, and what tests read.
  info() {
    return this.chars.map((c) => { const b = c.box(); return { id: c.id, x: c.x, top: b.top, bottom: b.bottom, size: c.size, d: c.d, state: c.plan && c.plan.started ? "move" : c.state, facing: c.facing, y: c.y,
      airborne: c.airborne, vx: c.vx, rig: c.rig.plan, accessory: c.accessoryOn, leader: c.leader ? c.leader.id : null, asleep: c.asleep }; });
  }
}
export function whenPicturesChange(fn) { onPicture = fn; }
