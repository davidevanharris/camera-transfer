// scene3d: puts the true 3D animal models (mesh3d.js) into the landscape scene. Only the "Lifelike" art style uses
// it, and only for the animals listed in data/models3d.js. The animation engine (critters.js) still decides
// everything an animal does; this file only turns the engine's state into a 3D pose and a camera angle, draws the
// model on one hidden WebGL canvas that all animals share, and copies that picture into the scene where the flat
// puppet would have gone.
//
// Whenever anything is missing or goes wrong (no WebGL, the graphics context is lost, a model that has not arrived
// yet or cannot be read) draw() answers false and the engine draws the flat Lifelike puppet as before. Nothing is
// ever shown to the child about it.
//
// Nothing here reads a clock or rolls dice: the pose is worked out from the engine's state alone (solidPose), so
// the same engine state always gives the same picture. Model files arrive in the background; that only changes
// which of the two drawings is used, never what the animals do.
import { loadW3D, loadPicture, parseW3D, Mesh3D, quadWalkPose, frogHopPose, batFlapPose, batHangPose, boneMatrices, GAITS, FROG,
  m4rigid, m4rigidInverse, m4point, quatMul, quatX, quatY, quatZ, quatSlerp } from "./mesh3d.js";
import { MODELS3D } from "./data/models3d.js";

const TAU = Math.PI * 2;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = (t) => { t = clamp(t, 0, 1); return t * t * (3 - 2 * t); };
const frac = (v) => v - Math.floor(v);
const wrap = (a) => { a = (a + Math.PI) % TAU; if (a < 0) a += TAU; return a - Math.PI; };
const num = (v, otherwise) => (typeof v === "number" && isFinite(v) ? v : otherwise);

// The camera: it looks a little down on the animal, and a resting animal is turned slightly toward the viewer.
export const TILT = 0.14;        // radians the camera looks down
export const QUARTER = 0.16;     // radians a resting animal is turned toward the viewer (0 = exactly side on)
const FOLD = 0.34;               // how far a leg may fold when the animal sits or lies down (share of its standing reach)

// ---------------------------------------------------------------- the engine's state, as the 3D pose needs it
// Reads one animal (a Character of critters.js) into plain numbers. unit = scene pixels per model unit (one body length).
export function engineState(ch, unit) {
  const b = ch.body || {}, vabs = Math.abs(num(ch.vx, 0));
  const st = {
    side: ch.facing === -1 ? -1 : 1,                                   // which way it faces: 1 right, -1 left
    speed: vabs / Math.max(1e-6, unit),                                // body lengths a second
    go: clamp(vabs / (num(ch.pace, 1) * 0.3 + 1e-6), 0, 1),            // 0 standing .. 1 properly on the move
    phase: num(b.ph, 0),                                               // the engine's own step cycle (four legs)
    hind: 1, front: 1, pitch: 0, up: clamp(num(b.up, 0), 0, 1),        // how high each end is carried (1 = standing), body tilt, sitting up to eat
    head: num(ch.nod, 0), look: num(ch.look, 0),                       // head lowered (radians) and looking round
    launch: clamp(num(ch.launch, 0), 0, 1), pause: Math.max(0, num(ch.hopPause, 0)),      // a frog's hop: pushing off, and just landed
    air: ch.airborne ? 1 : 0, rise: num(ch.vy, 0) / (num(ch.g, 1) * 0.22 + 1e-6),         // off the ground; going up (+) or coming down (-)
    flap: typeof b.flap === "number" ? frac(b.flap / TAU) : 0, hang: clamp(num(b.hang, 0), 0, 1),   // a bat's wing beat, and hanging at its roost
  };
  if (b.H > 0 && b.span > 0 && typeof b.hb === "number" && typeof b.hf === "number") {     // four legs: the engine's hips and shoulders
    st.hind = b.hb / b.H; st.front = b.hf / b.H;
    st.pitch = Math.asin(clamp((b.hf - b.hb) / b.span, -0.92, 0.92));
    st.head = lerp(num(b.head && b.head.x, 0), num(ch.nod, 0), st.go);  // (while walking the 3D walk nods the head itself)
  }
  return st;
}

// Which way the camera sees the animal (radians: 0 = facing right, a quarter turn = face on, a half turn = facing left).
// The engine turns an animal round by narrowing it to nothing and widening it again; the same number here swings
// the model through a three-quarter view, face on, and out the other side, so it really turns.
export function yawOf(ch, plan) {
  const t = clamp((num(ch.turn, 1) - 0.16) / 0.84, 0, 1), a = lerp(Math.PI / 2, QUARTER, t), right = ch.facing !== -1;
  let yaw = right ? a : Math.PI - a;
  if (plan === "bat") {                                               // hanging at its roost a bat shows its front
    const hang = smooth(num(ch.body && ch.body.hang, 0)) * (ch.airborne ? 0 : 1);
    yaw = lerp(yaw, right ? -Math.PI / 2 : Math.PI * 1.5, hang);
  }
  return yaw;
}

// ---------------------------------------------------------------- poses
const rootOf = (model) => Math.max(0, model.bones.findIndex((b) => b.parent < 0));
function mixPose(a, b, w) {
  if (w <= 0.001) return a;
  if (w >= 0.999) return b;
  return a.map((p, i) => ({ q: quatSlerp(p.q, b[i].q, w), t: [lerp(p.t[0], b[i].t[0], w), lerp(p.t[1], b[i].t[1], w), lerp(p.t[2], b[i].t[2], w)] }));
}

// A four-legged animal standing with its body lowered and tipped: sitting on its haunches, lying down to sleep,
// bowing to graze, or sitting up to eat. The feet stay where they stand and the legs fold to fit, by the same
// arithmetic as the walk in mesh3d.js (quadWalkPose) with every foot planted.
//   lower: how far the hips sink (model units); pitch: body tilt, front up (radians);
//   up: 0..1, sitting up to eat: the front of the body may then leave the ground.
// Answers the pose; pose.pitch is the tilt that was really used.
function crouchPose(model, lower, pitch, up) {
  const base = quadWalkPose(model, 0, 0, { phase: 0 }), rig = model.rig;     // standing square (this also measures the legs: model.rig)
  base.pitch = 0;
  if (!rig || !Array.isArray(rig.legs) || rig.legs.length !== 4 || rig.pelvis == null) return base;
  const K = GAITS[model.meta.plan] || GAITS.walker, pel = base[rig.pelvis], span = rig.span || 0.4;
  const stand = 2 * Math.atan2(pel.q[2], pel.q[3]);                           // the tilt of the standing body
  const nearOf = (l) => Math.max(Math.abs(l.a1 - l.a2) * 1.001 + 1e-6, FOLD * l.reach0);
  // A leg the model builder found only the paw of (the rest is part of the body's shape) is a stub: far shorter than
  // its partner. It cannot fold, so it must not decide how far its end of the body sinks; the body itself does
  // that when it touches the ground (see the loop below).
  const stub = (l) => rig.legs.some((o) => o !== l && o.front === l.front && l.reach0 < 0.5 * o.reach0);
  // how far each end can sink before its legs are folded as far as they go
  const room = (front) => { let r = Infinity; for (const l of rig.legs) if (l.front === front && !stub(l)) r = Math.min(r, Math.max(0, l.drop + pel.t[1] - nearOf(l))); return isFinite(r) ? r : 0; };
  const roomFront = room(true), most = (s) => Math.asin(clamp(s / span, -0.9, 0.9));
  // The pose with the hips sunk by `sink` and the body tipped by `tilt` (front up), every foot kept on the ground.
  const solve = (sink, tilt) => {
    const pose = base.map((p) => ({ q: p.q.slice(), t: p.t.slice() })), P = stand + tilt;
    pose[rig.pelvis].t = [pel.t[0], pel.t[1] - sink, pel.t[2]];
    pose[rig.pelvis].q = quatZ(P);
    const mats = boneMatrices(model, pose);
    for (const leg of rig.legs) {
      const o = leg.parent * 16, inv = m4rigidInverse(mats, o);              // to see the foot's place as the leg's parent bone sees it
      let homeX = leg.hip[0] + leg.offX, ex, ey, footTurn;
      if (leg.z) {                                                            // a Z leg stands on its toes; thigh and shin reach the hock
        const phi = leg.aim3 - P, t = m4point(inv, [homeX, leg.endY, leg.endZ]);
        ex = t[0] - leg.footLen * Math.cos(phi) - leg.hip[0]; ey = t[1] - leg.footLen * Math.sin(phi) - leg.hip[1];
        footTurn = phi - leg.rest3;
      } else {
        // A hip that has come down nearer its foot than the leg can fold: the foot slides forward along the ground
        // (the leg is tucked forward, as a lying animal's is) and is not pushed down into the ground.
        const hip = m4point(mats.subarray(o, o + 16), leg.hip), h = hip[1] - leg.endY, near = nearOf(leg);
        if (Math.abs(h) < near && Math.hypot(homeX - hip[0], h) < near) homeX = hip[0] + Math.sqrt(near * near - h * h);
        const t = m4point(inv, [homeX, leg.endY, leg.endZ]);
        ex = t[0] - leg.hip[0]; ey = t[1] - leg.hip[1];
        footTurn = leg.aim3 - leg.rest3 - P;                                  // the foot stays flat on the ground
      }
      const a1 = leg.a1, a2 = leg.a2;
      let d = Math.hypot(ex, ey) || 1e-6;
      const far = (a1 + a2) * 0.999, near = nearOf(leg), len = clamp(d, Math.min(near, far), far);
      ex *= len / d; ey *= len / d; d = len;
      const along = (a1 * a1 - a2 * a2 + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a1 * a1 - along * along));
      const ux = ex / d, uy = ey / d, bend = leg.front ? K.bendFront : K.bendHind;
      const jx = ux * along - uy * off * bend, jy = uy * along + ux * off * bend;         // the middle joint, measured from the hip
      const turn1 = wrap(Math.atan2(jy, jx) - leg.rest1), turn2 = wrap(Math.atan2(ey - jy, ex - jx) - leg.rest2);
      pose[leg.upper].q = quatZ(turn1);
      pose[leg.lower].q = quatZ(wrap(turn2 - turn1));
      pose[leg.foot].q = quatZ(wrap(footTurn - turn2));
    }
    return pose;
  };
  let sink = clamp(lower, 0, room(false));
  // The front sinks by `sink` less what the tilt lifts it. It may not sink further than its legs fold, and it only
  // leaves the ground when the animal sits up to eat.
  const least = Math.asin(clamp((sink - roomFront) / span, -0.9, 0.9));
  let tilt = lerp(clamp(pitch, least, Math.max(least, most(sink))), Math.max(pitch, least), clamp(up, 0, 1));
  let pose = solve(sink, tilt);
  // A stub at the front (see above) is really a limb that is part of the body's shape and already reaches the
  // ground, so the front of such an animal cannot sink far: where it touches, the front is held up and the hips
  // still sink all the way, so the animal lies down behind with its hind legs folded. The feet stay planted.
  const GROUND = -0.03, pivot = model.bones[rig.pelvis].head[0], free = up > 0.001;
  if (rig.legs.some((l) => l.front && stub(l))) {
    for (let n = 0; n < 5; n++) {
      const low = posedBounds(model, pose).low, lever = low[0] - pivot;
      if (!(low[1] < GROUND) || lever < 0.35 * span || (!free && tilt > most(sink) - 1e-4)) break;
      tilt = Math.min(free ? Infinity : most(sink), tilt + Math.asin(clamp((GROUND - low[1] + 0.002) / lever, 0, 0.9)));
      pose = solve(sink, tilt);
    }
  }
  // A tipped body can push a round rump or belly through the ground (a koala sitting back): the whole animal is
  // lifted to rest on it.
  const lowest = posedBounds(model, pose).min[1], root = pose[rig.pelvis];
  if (lowest < GROUND) root.t = [root.t[0], root.t[1] - lowest + GROUND, root.t[2]];
  pose.pitch = tilt;
  return pose;
}

// The 3D pose for an engine state (see engineState). The same state always gives the same pose.
//   walker, hopper: the walk runs on the engine's own step cycle and speed; standing still it stands; sitting,
//                   sleeping, grazing and sitting up to eat lower and tip the body as the engine does.
//   frog:           sits; pushing off, in the air and landing it goes through its hop (the engine lifts it).
//   bat:            beats its wings on the engine's wing beat; at its roost it hangs wrapped in its wings.
export function solidPose(model, st) {
  const plan = model.meta.plan;
  if (plan === "frog") {
    const F = FROG;
    const phase = st.air ? lerp(F.takeOff, F.landing, clamp(0.5 - 0.5 * num(st.rise, 0), 0, 1))
      : st.launch > 0 ? lerp(F.pushStart, F.takeOff, st.launch)
      : st.pause > 0 ? lerp(F.settled, F.landing, clamp(st.pause / 0.5, 0, 1))
      : 0.7;
    const pose = frogHopPose(model, 0, { phase }), root = pose[rootOf(model)];
    root.t = [root.t[0], Math.min(0, root.t[1]), root.t[2]];                  // the engine carries the frog through the air
    return pose;
  }
  if (plan === "bat") {
    const fly = batFlapPose(model, 0, { phase: num(st.flap, 0) }), hang = st.air ? 0 : smooth(num(st.hang, 0));
    return hang > 0.001 ? mixPose(fly, batHangPose(model), hang) : fly;
  }
  let pose = quadWalkPose(model, 0, num(st.speed, 0), { phase: num(st.phase, 0) });
  const rig = model.rig, go = clamp(num(st.go, 0), 0, 1);
  // How far from plain standing the engine holds the body, and only when it is not walking (a walk has its own rise and fall).
  const low = Math.max(1 - num(st.hind, 1), 1 - num(st.front, 1), num(st.up, 0)), w = smooth((low - 0.03) / 0.1) * (1 - go);
  let tilt = 0;
  if (w > 0.001 && rig && rig.legs) {
    const hip = rig.legs.reduce((s, l) => s + (l.front ? 0 : l.drop / 2), 0);             // standing hip height above the ankles
    const down = crouchPose(model, (1 - num(st.hind, 1)) * hip, num(st.pitch, 0), num(st.up, 0));
    tilt = down.pitch * w;
    pose = mixPose(pose, down, w);
  }
  // The head: lowered to sniff, graze, nod or sleep (it stays nearly level when the body tips up), and turned
  // toward the viewer when the animal looks round.
  if (rig && rig.neck != null && rig.head != null) {
    const down = clamp(num(st.head, 0), -0.7, 1.2) + 0.7 * tilt, turn = clamp(Math.abs(num(st.look, 0)), 0, 1) * 0.6 * (st.side === -1 ? -1 : 1);
    for (const [i, share] of [[rig.neck, 0.45], [rig.head, 0.55]]) pose[i].q = quatMul(quatMul(quatY(-turn * share), quatZ(-down * share)), pose[i].q);
  }
  return pose;
}

// The box that holds every corner of the posed model: { min: [x, y, z], max: [x, y, z], low: the lowest corner }.
// It shows where a pose touches the ground. (The same sums as the vertex shader in mesh3d.js.)
export function posedBounds(model, pose) {
  const m = boneMatrices(model, pose), P = model.positions, J = model.joints, W = model.weights, n = P.length / 3;
  const min = [Infinity, Infinity, Infinity], max = [-Infinity, -Infinity, -Infinity];
  let low = [0, Infinity, 0];
  for (let i = 0; i < n; i++) {
    const x = P[i * 3], y = P[i * 3 + 1], z = P[i * 3 + 2], out = [0, 0, 0];
    for (let k = 0; k < 4; k++) {
      const w = W[i * 4 + k] / 255; if (!w) continue;
      const o = J[i * 4 + k] * 16;
      out[0] += w * (m[o] * x + m[o + 4] * y + m[o + 8] * z + m[o + 12]);
      out[1] += w * (m[o + 1] * x + m[o + 5] * y + m[o + 9] * z + m[o + 13]);
      out[2] += w * (m[o + 2] * x + m[o + 6] * y + m[o + 10] * z + m[o + 14]);
    }
    for (let a = 0; a < 3; a++) { if (out[a] < min[a]) min[a] = out[a]; if (out[a] > max[a]) max[a] = out[a]; }
    if (out[1] < low[1]) low = out;
  }
  return { min, max, low };
}

// ---------------------------------------------------------------- measuring a model, once
// anchor: the model point that goes on the animal's place in the scene (on the ground under the middle of the
//         body; a bat: the middle of its body). halfW, up, down: the room (model units) kept round the anchor so
//         no pose or camera angle is cut off. crown: the top of the skull, for hats, name tags and sleepy Zs.
export function measure(model) {
  const B = model.bones, plan = model.meta.plan, P = model.positions, n = P.length / 3;
  let bb = model.meta.bbox;
  if (!bb || !Array.isArray(bb.min) || !Array.isArray(bb.max)) {
    bb = { min: [Infinity, Infinity, Infinity], max: [-Infinity, -Infinity, -Infinity] };
    for (let i = 0; i < n; i++) for (let a = 0; a < 3; a++) { const v = P[i * 3 + a]; if (v < bb.min[a]) bb.min[a] = v; if (v > bb.max[a]) bb.max[a] = v; }
  }
  let anchor = [(bb.min[0] + bb.max[0]) / 2, 0, 0];
  if (Array.isArray(model.legs) && model.legs.length === 4) {                 // four legs: midway between shoulders and hips, like the flat puppet
    const hipX = (front) => { let s = 0, c = 0; for (const l of model.legs) if (!!l.front === front && B[l.upper]) { s += B[l.upper].head[0]; c++; } return c ? s / c : anchor[0]; };
    anchor = [(hipX(true) + hipX(false)) / 2, 0, 0];
  }
  if (plan === "bat") anchor = B[rootOf(model)].head.slice();
  let halfW = 0;
  for (const x of [bb.min[0], bb.max[0]]) for (const z of [bb.min[2], bb.max[2]]) halfW = Math.max(halfW, Math.hypot(x - anchor[0], z - anchor[2]));
  halfW += plan === "frog" ? 0.85 : 0.25;                                     // a frog's hind legs stretch out far behind it
  let up = bb.max[1] - anchor[1] + 0.4, down = anchor[1] - bb.min[1] + 0.25;
  if (plan === "bat") up = down = halfW = Math.max(up, down, halfW);          // a bat hangs head down and beats its wings: room all round
  const head = B.findIndex((b) => b.name === "head");
  let crown = head >= 0 ? B[head].tail.slice() : [anchor[0], bb.max[1], anchor[2]];
  if (head >= 0) {
    let best = -Infinity;
    for (let i = 0; i < n; i++) {
      let k = 0; for (let j = 1; j < 4; j++) if (model.weights[i * 4 + j] > model.weights[i * 4 + k]) k = j;
      if (model.joints[i * 4 + k] === head && P[i * 3 + 1] > best) { best = P[i * 3 + 1]; crown = [P[i * 3], P[i * 3 + 1], P[i * 3 + 2]]; }
    }
  }
  return { anchor, halfW, up, down, span: Math.max(2 * halfW, up + down), head, crown };
}

// How long the flat Lifelike puppet's body is on screen (scene pixels): one model unit is drawn this long.
function lengthOf(ch, spec) {
  const b = ch.body || {}, P = b.P || {}, k = num(ch.k, 1);
  let len = num(ch.size, 100) * 0.8;
  if (b.bw > 0 && P.head && typeof b.nx === "number") len = (b.bw * (0.5 + b.nx) + P.head[2] * 0.66 * num(b.hs, 1)) * k;   // rump to nose
  else if (b.bw > 0) len = b.bw * k;
  return len * num(spec && spec.scale, 1);
}
// The camera's turn as a matrix, and a model direction as the camera sees it (x to the right, y up).
const turnOf = (yaw) => m4rigid(quatMul(quatX(TILT), quatY(-yaw)), [0, 0, 0], null);
const seen = (R, p, a) => [R[0] * (p[0] - a[0]) + R[4] * (p[1] - a[1]) + R[8] * (p[2] - a[2]), R[1] * (p[0] - a[0]) + R[5] * (p[1] - a[1]) + R[9] * (p[2] - a[2])];

// ---------------------------------------------------------------- loading
// On the web a model is two files fetched from models3d/. The iPhone app shows the scene from a file on the
// device, where pages may not fetch files; there each model is one small script beside the page
// (<id>.w3d.js, packed by tools/pack_models3d.mjs) that hands its contents to __wfModel3D: the description, the
// mesh as text, and the skin picture (if the model has one) as a "data:" address.
const waiting = new Map();
function loadPacked(url, id) {
  return new Promise((resolve, reject) => {
    if (!window.__wfModel3D) {
      window.__wfModel3D = (meta, text, picture) => {
        const w = meta && waiting.get(meta.id); if (!w) return;
        waiting.delete(meta.id);
        try {
          const raw = atob(text), bytes = new Uint8Array(raw.length);
          for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
          const finish = (pic) => { try { w.resolve(parseW3D(meta, bytes.buffer, pic)); } catch (e) { w.reject(e); } };
          if (meta.texture && typeof picture === "string" && picture.startsWith("data:image/")) loadPicture(picture).then(finish, () => finish(null));
          else finish(null);
        } catch (e) { w.reject(e); }
      };
    }
    waiting.set(id, { resolve, reject });
    const s = document.createElement("script");
    s.async = true;
    s.onerror = () => { waiting.delete(id); s.remove(); reject(new Error("no packed model for " + id)); };
    s.onload = () => { s.remove(); if (waiting.has(id)) { waiting.delete(id); reject(new Error("the packed model for " + id + " held nothing")); } };
    s.src = url;
    document.head.appendChild(s);
  });
}

// The same settings mesh3d.js asks for, so both get the one context of the shared canvas.
const GL_OPTIONS = { alpha: true, premultipliedAlpha: true, antialias: true, depth: true, preserveDrawingBuffer: true };
const SIZES = [256, 384, 512, 768, 1024];   // the shared canvas only ever grows, in these steps

class Solid3D {
  constructor() { this.models = new Map(); this.canvas = null; this.gl = null; this.dead = false; this.lost = false; this.onChange = null; this.base = null; }
  // Is there a graphics context to draw models with? Asked once; "no" is final (the scene then stays flat).
  usable() {
    if (this.dead) return false;
    if (this.gl) return !this.lost;
    try {
      if (typeof document === "undefined") throw new Error("no page");
      const c = document.createElement("canvas"); c.width = c.height = SIZES[0];
      const gl = c.getContext("webgl", GL_OPTIONS) || c.getContext("experimental-webgl", GL_OPTIONS);
      if (!gl || (gl.isContextLost && gl.isContextLost())) throw new Error("no WebGL");
      // A lost context (the device took the graphics memory back): flat puppets at once. If it comes back, the
      // models are set up again the next time they are drawn.
      c.addEventListener("webglcontextlost", (e) => { e.preventDefault(); this.lost = true; this.forget(); this.changed(); });
      c.addEventListener("webglcontextrestored", () => { this.lost = false; this.forget(); this.changed(); });
      this.canvas = c; this.gl = gl;
    } catch (e) { this.dead = true; return false; }
    return true;
  }
  forget() { for (const e of this.models.values()) e.mesh = null; }
  changed() { if (this.onChange) { try { this.onChange(); } catch (e) { /* the page's own business */ } } }
  // Starts fetching an animal's model in the background, if it has one. Until it is ready the flat puppet is drawn.
  want(id) {
    const spec = Object.prototype.hasOwnProperty.call(MODELS3D, id) ? MODELS3D[id] : null;
    if (!spec || this.models.has(id) || !this.usable()) return;
    const e = { id, spec, state: "loading", model: null, geo: null, mesh: null };
    this.models.set(id, e);
    const fail = () => { e.state = "failed"; e.model = null; e.mesh = null; this.changed(); };
    try {
      if (this.base == null) this.base = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "models3d/";
      const packed = typeof location !== "undefined" && location.protocol === "file:";
      (packed ? loadPacked(this.base + id + ".w3d.js", id) : loadW3D(this.base || ".", id)).then((model) => {
        if (model.meta.plan !== spec.plan) throw new Error("the model's plan is not the listed one");
        solidPose(model, engineState({}, 1));                                 // a pose can be made (the skeleton fits the plan), or it throws here
        e.geo = measure(model); e.model = model; e.state = "ready";
        this.changed();
      }).catch(fail);
    } catch (err) { fail(); }
  }
  entry(ch) { const e = ch && this.models.get(ch.id); return e && e.state === "ready" && this.usable() ? e : null; }
  // Can this animal be drawn from its model right now?
  ready(ch) { return !!this.entry(ch); }
  // Draws the animal from its model into the scene. at: { x, y, lean, sx, sy } is the animal's place (the ground
  // point under it, in scene pixels) with the engine's lean and squash. Answers false, having drawn nothing, when
  // the model cannot be drawn: the caller then draws the flat puppet in the same frame.
  draw(ctx, ch, at) {
    const e = this.entry(ch); if (!e) return false;
    const g = e.geo, unit = lengthOf(ch, e.spec);
    let size;
    try {
      if (!(unit > 0) || this.gl.isContextLost()) return false;
      const mesh = e.mesh || (e.mesh = new Mesh3D(this.canvas, e.model));
      const yaw = yawOf(ch, e.model.meta.plan), R = turnOf(yaw), mid = (g.up - g.down) / 2;
      const zoom = ctx.getTransform ? Math.abs(ctx.getTransform().a) || 1 : 1;                    // device pixels for each scene pixel
      const need = g.span * unit * zoom * Math.max(Math.abs(at.sx), Math.abs(at.sy), 1);
      size = Math.max(this.canvas.width, SIZES.find((s) => s >= need) || SIZES[SIZES.length - 1]);
      if (this.canvas.width !== size || this.canvas.height !== size) { this.canvas.width = size; this.canvas.height = size; }
      // The middle of the picture shows the middle of the model's room; the anchor is `mid` below it.
      const center = [g.anchor[0] + R[1] * mid, g.anchor[1] + R[5] * mid, g.anchor[2] + R[9] * mid];
      mesh.draw(solidPose(e.model, engineState(ch, unit)), { yaw, pitch: TILT, scale: 1 / g.span, center });
      if (this.gl.isContextLost()) return false;
    } catch (err) {
      // Not this model's fault if the context has just gone; otherwise this model stays flat from now on.
      if (!(this.gl && this.gl.isContextLost && this.gl.isContextLost())) { e.state = "failed"; e.mesh = null; }
      return false;
    }
    const s = size / g.span, h = g.up + g.down;
    ctx.save();
    try {
      ctx.translate(at.x, at.y);
      if (at.lean) ctx.rotate(at.lean);
      ctx.scale(at.sx, at.sy);
      ctx.drawImage(this.canvas, size / 2 - g.halfW * s, size / 2 - (h / 2) * s, 2 * g.halfW * s, h * s, -g.halfW * unit, -g.up * unit, 2 * g.halfW * unit, h * unit);
    } catch (err) { e.state = "failed"; e.mesh = null; ctx.restore(); return false; }
    ctx.restore();
    return true;
  }
  // Where the top of the model's skull is in the scene (pixels), following the pose and the camera: the place a
  // hat sits, and the top of the animal for name tags, taps and sleepy Zs. Null when the model is not in use.
  crown(ch, at) {
    const e = this.entry(ch); if (!e) return null;
    try {
      const g = e.geo, unit = lengthOf(ch, e.spec), pose = solidPose(e.model, engineState(ch, unit));
      let p = g.crown;
      if (g.head >= 0) { const m = boneMatrices(e.model, pose); p = m4point(m.subarray(g.head * 16, g.head * 16 + 16), g.crown); }
      const v = seen(turnOf(yawOf(ch, e.model.meta.plan)), p, g.anchor);
      const x = at.x + v[0] * unit * at.sx, y = at.y - v[1] * unit * at.sy;
      return isFinite(x) && isFinite(y) ? { x, y } : null;
    } catch (err) { return null; }
  }
  // For tests and for looking into a problem: is there WebGL, and how far each model has got.
  status() {
    const models = {}; for (const [id, e] of this.models) models[id] = e.state;
    return { webgl: !this.dead && !!this.gl && !this.lost, models };
  }
}

// One for the whole page: every scene's animals share its canvas and its models.
export const solid3d = new Solid3D();
// Calls fn whenever a model arrives or fails, or the graphics context goes or comes back: time to draw again.
export function whenModelsChange(fn) { solid3d.onChange = fn; }
if (typeof window !== "undefined") window.__wf3d = () => solid3d.status();
