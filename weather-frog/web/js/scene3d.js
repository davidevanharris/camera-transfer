// scene3d: puts the true 3D animal models (mesh3d.js) into the landscape scene. Only the "Lifelike" art style uses
// it, and only for the animals listed in data/models3d.js. The animation engine (critters.js) still decides
// everything an animal does; this file only turns the engine's state into a 3D pose and a camera angle, draws the
// model on one hidden WebGL canvas that all animals share, and copies that picture into the scene where the flat
// puppet would have gone.
//
// Whenever anything is missing or goes wrong (no WebGL, the graphics context is lost, a model that has not arrived
// yet, cannot be read or draws nothing, a drawing that throws) draw() answers false and the engine draws the flat
// Lifelike puppet as before, in the same frame. Nothing is ever shown to the child about it. A context the device
// takes away is waited for and the models are set up again when it returns; models of animals no longer shown give
// their graphics memory back.
//
// Nothing here reads the wall clock or rolls dice: the pose for one engine state is worked out from that state alone
// (solidPose), and the smoothing between frames (class Motion) runs on the engine's own clock, so the same run of
// engine states always gives the same pictures, and a scene held still stays still. Model files arrive in the
// background; that only changes which of the two drawings is used, never what the animals do.
import { loadW3D, loadPicture, parseW3D, Mesh3D, quadWalkPose, frogHopPose, batFlapPose, batHangPose, boneMatrices, GAITS, FROG,
  m4rigid, m4rigidInverse, m4point, quatMul, quatX, quatY, quatZ, quatSlerp, quatConj, gaitFor, strideAt, reachLeg } from "./mesh3d.js";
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
const clonePose = (pose) => pose.map((p) => ({ q: p.q.slice(), t: p.t.slice() }));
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
// The same inputs always give the same answer, and an animal sitting still asks for the same crouch frame after
// frame, so the last few answers of each model are kept (the inputs are rounded first, so a kept answer is exactly
// what working it out again would give).
function crouchPose(model, lower, pitch, up) {
  const r4 = (v) => Math.round(v * 1e4) / 1e4;
  lower = r4(lower); pitch = r4(pitch); up = r4(up);
  const memo = model.crouchMemo || (model.crouchMemo = new Map()), key = lower + "|" + pitch + "|" + up;
  let pose = memo.get(key);
  if (!pose) {
    pose = crouchSolve(model, lower, pitch, up);
    if (memo.size >= 12) memo.delete(memo.keys().next().value);
    memo.set(key, pose);
  }
  const copy = clonePose(pose); copy.pitch = pose.pitch;
  return copy;
}
function crouchSolve(model, lower, pitch, up) {
  const gait = gaitFor(model), base = quadWalkPose(model, 0, 0, { phase: 0, gait }), rig = model.rig;     // standing square (this also measures the legs: model.rig)
  base.pitch = 0;
  if (!rig || !Array.isArray(rig.legs) || rig.legs.length !== 4 || rig.pelvis == null) return base;
  const K = GAITS[gait] || GAITS.walker, pel = base[rig.pelvis], span = rig.span || 0.4;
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
      const low = quickBounds(model, pose).low, lever = low[0] - pivot;
      if (!(low[1] < GROUND) || lever < 0.35 * span || (!free && tilt > most(sink) - 1e-4)) break;
      tilt = Math.min(free ? Infinity : most(sink), tilt + Math.asin(clamp((GROUND - low[1] + 0.002) / lever, 0, 0.9)));
      pose = solve(sink, tilt);
    }
  }
  // A tipped body can push a round rump or belly through the ground (a koala sitting back): the whole animal is
  // lifted to rest on it.
  const lowest = quickBounds(model, pose).min[1], root = pose[rig.pelvis];
  if (lowest < GROUND) root.t = [root.t[0], root.t[1] - lowest + GROUND, root.t[2]];
  pose.pitch = tilt;
  return pose;
}

// The 3D pose for an engine state (see engineState). The same state always gives the same pose.
//   walker, hopper: the walk runs on the step cycle st.phase at speed st.speed, in the animal's own way of walking
//                   (GAITS, gaitFor in mesh3d.js); standing still it stands; sitting, sleeping, grazing and sitting
//                   up to eat lower and tip the body as the engine does, and sitting up the front paws come to the
//                   mouth; off the ground the legs reach and trail. st.lean / st.dip / st.roll (optional): extra body
//                   tilt, lowering and roll, from the smoothing in Motion.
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
  const gait = gaitFor(model);
  let pose = quadWalkPose(model, 0, num(st.speed, 0), { phase: num(st.phase, 0), gait, lean: num(st.lean, 0), dip: num(st.dip, 0), roll: num(st.roll, 0) });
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
  if (!rig || !Array.isArray(rig.legs) || rig.legs.length !== 4) return pose;
  // Off the ground (a jump, a hop over a puddle): going up, the front legs reach forward and the hind legs trail
  // behind; coming down, all four reach down for the landing.
  const air = smooth(clamp(num(st.air, 0), 0, 1));
  if (air > 0.001) {
    const tuck = clonePose(pose), mats = boneMatrices(model, tuck), rise = (clamp(num(st.rise, 0), -1, 1) + 1) / 2;
    const hips = rig.legs.map((leg) => m4point(mats.subarray(leg.parent * 16, leg.parent * 16 + 16), leg.hip));
    rig.legs.forEach((leg, i) => {
      const r = leg.a1 + leg.a2, fwd = leg.front ? lerp(0.2, 0.5, rise) : lerp(-0.05, -0.5, rise), dn = lerp(0.92, 0.66, rise);
      reachLeg(model, tuck, i, [hips[i][0] + fwd * r, hips[i][1] - dn * r], leg.aim3 - (leg.front ? 0.5 : 0.9) * rise, gait);
    });
    pose = mixPose(pose, tuck, air);
  }
  // Sitting up to eat: the front paws come up to the mouth (and the hind feet stay planted, as crouchPose put them).
  const paws = smooth(clamp(num(st.up, 0), 0, 1)) * (1 - go) * (1 - air);
  if (paws > 0.001 && rig.head != null) {
    const hold = clonePose(pose), mats = boneMatrices(model, hold), hb = model.bones[rig.head], o = rig.head * 16, m = mats.subarray(o, o + 16);
    const a = m4point(m, hb.head), b = m4point(m, hb.tail), mouth = [lerp(a[0], b[0], 0.7), lerp(a[1], b[1], 0.7) - 0.06];
    rig.legs.forEach((leg, i) => { if (leg.front) reachLeg(model, hold, i, [mouth[0] - 0.03 * (i % 2), mouth[1] - 0.025 * (i % 2)], leg.aim3 + 1.1, gait); });
    pose = mixPose(pose, hold, paws);
  }
  return air > 0.5 ? pose : restOnGround(model, clearGround(model, pose, rig), rig);
}
// The last word on the ground: whatever is still below it after everything above (a long claw swinging through, a
// paw of a folded leg, a lowered head) lifts the whole animal by that much, so nothing is ever drawn through the
// ground. A rump or belly an animal lies on may sink in a little further (as crouchSolve leaves it). At most 0.08.
function restOnGround(model, pose, rig) {
  const b = quickBounds(model, pose);
  if (!(b.min[1] < GROUND_IN) || b.lowIndex < 0 || rig.pelvis == null) return pose;
  const W = model.weights, J = model.joints, i = b.lowIndex;
  let k = 0; for (let j = 1; j < 4; j++) if (W[i * 4 + j] > W[i * 4 + k]) k = j;
  const bone = J[i * 4 + k], limit = bone === rig.pelvis || bone === rig.spine || bone === rig.chest ? -0.03 : GROUND_IN;
  if (!(b.min[1] < limit - 0.001)) return pose;
  const root = pose[rig.pelvis], lift = Math.min(0.08, limit - b.min[1]);
  root.t = [root.t[0], root.t[1] + lift, root.t[2]];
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
// The same box, near enough (within about a hundredth of a body length), from a few hundred corners instead of all of
// them: for each bone, the corners that stick out furthest in each of 48 directions (a bone only turns and moves, so
// what sticks out of the posed model is nearly always one of those). Many times quicker; used where a pose is worked
// out again and again (sitting down), never for what the tests measure.
function quickBounds(model, pose) {
  let pick = model.boundCorners;
  if (!pick) {
    const P = model.positions, J = model.joints, W = model.weights, n = P.length / 3, nb = model.bones.length, D = 48, dirs = [];
    for (let k = 0; k < D; k++) {                                              // directions spread evenly over a sphere
      const y = 1 - (2 * (k + 0.5)) / D, r = Math.sqrt(1 - y * y), a = k * 2.399963;
      dirs.push([Math.cos(a) * r, y, Math.sin(a) * r]);
    }
    const best = new Float64Array(nb * D).fill(-Infinity), who = new Int32Array(nb * D).fill(-1);
    for (let i = 0; i < n; i++) {
      let k = 0; for (let j = 1; j < 4; j++) if (W[i * 4 + j] > W[i * 4 + k]) k = j;
      const b = J[i * 4 + k], x = P[i * 3], y = P[i * 3 + 1], z = P[i * 3 + 2];
      if (b >= nb) continue;
      for (let d = 0; d < D; d++) {
        const v = dirs[d][0] * x + dirs[d][1] * y + dirs[d][2] * z, s = b * D + d;
        if (v > best[s]) { best[s] = v; who[s] = i; }
      }
    }
    pick = model.boundCorners = Int32Array.from(new Set(Array.from(who).filter((i) => i >= 0)));
  }
  const m = boneMatrices(model, pose), P = model.positions, J = model.joints, W = model.weights;
  // (plain numbers all the way: this runs for every animal in every frame, so nothing is made per corner)
  let x0 = Infinity, y0 = Infinity, z0 = Infinity, x1 = -Infinity, y1 = -Infinity, z1 = -Infinity, lx = 0, ly = Infinity, lz = 0, lowIndex = -1;
  for (let c = 0; c < pick.length; c++) {
    const i = pick[c], x = P[i * 3], y = P[i * 3 + 1], z = P[i * 3 + 2];
    let ox = 0, oy = 0, oz = 0;
    for (let k = 0; k < 4; k++) {
      const w = W[i * 4 + k] / 255; if (!w) continue;
      const o = J[i * 4 + k] * 16;
      ox += w * (m[o] * x + m[o + 4] * y + m[o + 8] * z + m[o + 12]);
      oy += w * (m[o + 1] * x + m[o + 5] * y + m[o + 9] * z + m[o + 13]);
      oz += w * (m[o + 2] * x + m[o + 6] * y + m[o + 10] * z + m[o + 14]);
    }
    if (ox < x0) x0 = ox; if (ox > x1) x1 = ox;
    if (oy < y0) y0 = oy; if (oy > y1) y1 = oy;
    if (oz < z0) z0 = oz; if (oz > z1) z1 = oz;
    if (oy < ly) { lx = ox; ly = oy; lz = oz; lowIndex = i; }
  }
  return { min: [x0, y0, z0], max: [x1, y1, z1], low: [lx, ly, lz], lowIndex };
}
// A paw, a claw or a lowered head that the pose has pushed into the ground is turned up out of it, about its own
// joint (a foot about the ankle, the head about the base of the neck). Feet that stand on the ground stay where they
// are. Only small corrections: a pose that is far wrong is left as it is.
const GROUND_IN = -0.012;
function clearGround(model, pose, rig) {
  for (let n = 0; n < 3; n++) {
    const b = quickBounds(model, pose);
    if (!(b.min[1] < GROUND_IN) || b.lowIndex < 0) return pose;
    const W = model.weights, J = model.joints, i = b.lowIndex;
    let k = 0; for (let j = 1; j < 4; j++) if (W[i * 4 + j] > W[i * 4 + k]) k = j;
    const bone = J[i * 4 + k], leg = rig.legs.find((l) => l.foot === bone || l.lower === bone);
    const turn = leg ? leg.foot : bone === rig.head || bone === rig.neck ? rig.neck : -1;
    if (turn < 0) return pose;
    const mats = boneMatrices(model, pose), o = turn * 16, joint = m4point(mats.subarray(o, o + 16), model.bones[turn].head);
    const lever = b.low[0] - joint[0], depth = GROUND_IN * 0.5 - b.low[1];
    if (Math.abs(lever) < 0.02) return pose;
    const a = clamp(Math.asin(clamp(depth / Math.abs(lever), 0, 0.9)) * Math.sign(lever), -0.5, 0.5);
    pose[turn].q = quatMul(quatZ(a), pose[turn].q);
  }
  return pose;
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
const GROW = 1.4;   // true 3D animals are drawn this much bigger than the flat puppet they replace
function lengthOf(ch, spec) {
  const b = ch.body || {}, P = b.P || {}, k = num(ch.k, 1);
  let len = num(ch.size, 100) * 0.8;
  if (b.bw > 0 && P.head && typeof b.nx === "number") len = (b.bw * (0.5 + b.nx) + P.head[2] * 0.66 * num(b.hs, 1)) * k;   // rump to nose
  else if (b.bw > 0) len = b.bw * k;
  return len * num(spec && spec.scale, 1) * GROW;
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
          // (the browser's own reader where it has one: many times quicker than going letter by letter)
          let bytes = null;
          if (typeof Uint8Array.fromBase64 === "function") { try { bytes = Uint8Array.fromBase64(text); } catch (e) { bytes = null; } }
          if (!bytes) {
            const raw = atob(text); bytes = new Uint8Array(raw.length);
            for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
          }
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

// ---------------------------------------------------------------- moving smoothly from frame to frame
// solidPose gives the pose for one engine state. What happens between states is worked out here, for each animal
// on its own, from the engine's own clock (the animal's age, ch.t), never from the wall clock, so a scene that is
// held still stays still and the same run of engine states always gives the same pictures:
//   - the step cycle runs at the pace the model's own legs need for the ground the animal really covers, so planted
//     feet stay put (the engine's step cycle is made for the flat puppet's longer legs, and on the model the feet
//     would slide and the legs barely move);
//   - starting off, the body squats a little and leans back into the push; stopping, it pitches forward and settles
//     back with a small overshoot; landing from a jump it gives and comes up again;
//   - the head turns and nods with a little ease and follow-through instead of snapping;
//   - the chest rises and falls with the animal's breathing (slower asleep, quick when panting);
//   - when the pose jumps (a sudden turn of the head, a sleeping animal poked awake, a new action) the model carries
//     on from what was on screen and blends into the new pose over a fraction of a second.
// With reduced motion (world.quiet) the leaning and giving are halved.
function spring(s, target, omega, zeta, dt) {
  if (dt > 0) {
    const n = Math.min(12, Math.ceil(dt * 120)), h = dt / n;
    for (let i = 0; i < n; i++) { const a = omega * omega * (target - s.x) - 2 * zeta * omega * s.v; s.v += a * h; s.x += s.v * h; }
  }
  if (!isFinite(s.x) || !isFinite(s.v)) { s.x = target; s.v = 0; }
  return s.x;
}
const quatAngle = (a, b) => 2 * Math.acos(Math.min(1, Math.abs(a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3])));
const STILL = [0, 0, 0, 1];
const BLEND = 0.14;              // seconds: how quickly a jump in the pose is blended away (about three times this to finish)

class Motion {
  constructor(e) { this.e = e; this.t = null; this.epoch = -1; this.reset({}); }
  reset(st) {
    this.phase = frac(num(st.phase, 0)); this.speed = num(st.speed, 0); this.air = num(st.air, 0);
    this.lean = { x: 0, v: 0 }; this.dip = { x: 0, v: 0 }; this.look = { x: num(st.look, 0), v: 0 }; this.head = { x: num(st.head, 0), v: 0 };
    this.body = {}; for (const k of ["hind", "front", "pitch", "up"]) this.body[k] = { x: num(st[k], k === "hind" || k === "front" ? 1 : 0), v: 0 };
    this.off = null; this.last = null; this.pose = null;
  }
  // The pose to show for this engine state, and how far the chest is puffed out by breathing.
  step(ch, st, epoch) {
    const model = this.e.model, plan = model.meta.plan, now = num(ch.t, null);
    let dt = 0, fresh = this.t == null || now == null || this.epoch !== epoch;
    if (!fresh) { dt = now - this.t; if (dt < 0 || dt > 0.5) fresh = true; }
    if (fresh) { dt = 0; this.reset(st); }
    this.t = now; this.epoch = epoch;
    const calm = ch.world && ch.world.quiet ? 0.5 : 1, s = Object.assign({}, st);
    if (plan === "walker" || plan === "hopper") {
      const speed = Math.max(0, num(st.speed, 0));
      if (dt > 0) { const S = strideAt(model, speed, gaitFor(model)); if (S > 1e-4) this.phase = frac(this.phase + (speed * dt) / S); }
      s.phase = this.phase;
      const acc = dt > 0 ? clamp((speed - this.speed) / dt, -3, 3) : 0;
      this.speed = speed;
      if (dt > 0 && this.air > 0.5 && !(num(st.air, 0) > 0.5)) this.dip.v += 0.3 * calm;           // landing: the legs give
      // standing about, the weight drifts slowly from side to side and front to back over the planted feet
      const t = num(ch.t, 0), seed = num(ch.seedPhase, 0), idle = (1 - clamp(num(st.go, 0), 0, 1)) * calm;
      s.roll = idle * 0.03 * Math.sin(t * 0.45 + seed) * Math.sin(t * 0.17 + seed * 2.3);
      s.lean = spring(this.lean, clamp(acc * 0.05, -0.1, 0.1) * calm, 9, 0.4, dt) + idle * 0.012 * Math.sin(t * 0.31 + seed * 1.7);
      s.dip = spring(this.dip, clamp(acc * 0.004, 0, 0.012) * calm, 12, 0.45, dt);
      s.look = spring(this.look, num(st.look, 0), 9, 0.8, dt);
      s.head = spring(this.head, num(st.head, 0), 13, 0.55, dt);
      // sitting down, lying down and getting up again take a moment (the engine's own easing is made for the flat
      // puppet, and quick enough to make the model's legs jump)
      for (const k of ["hind", "front", "pitch", "up"]) s[k] = spring(this.body[k], num(st[k], k === "hind" || k === "front" ? 1 : 0), 6, 1, dt);
    }
    this.air = num(st.air, 0);
    const target = solidPose(model, s);
    let shown = target;
    if (plan !== "bat" && this.last && this.pose && this.last.length === target.length) {   // (a wing beat is far too quick to blend)
      if (dt > 0) {
        // a jump: much more turn (or movement) in one frame than any walk or gesture makes
        // (a quick walk turns its paws faster the more steps it takes a second: that is no jump, and blending it
        // would hold the legs back and slide the planted feet)
        const pace = (plan === "walker" || plan === "hopper") && this.speed > 0 ? this.speed / Math.max(1e-4, strideAt(model, this.speed, gaitFor(model))) : 0;
        const turnMax = 0.3 + (8 + 10 * Math.min(3, pace)) * dt, moveMax = 0.03 + 0.6 * dt;
        let jump = false;
        for (let i = 0; i < target.length && !jump; i++) {
          const a = this.last[i], b = target[i];
          jump = quatAngle(a.q, b.q) > turnMax || Math.hypot(a.t[0] - b.t[0], a.t[1] - b.t[1], a.t[2] - b.t[2]) > moveMax;
        }
        if (jump) this.off = target.map((p, i) => ({ q: quatMul(this.pose[i].q, quatConj(p.q)), t: [0, 1, 2].map((k) => this.pose[i].t[k] - p.t[k]) }));
        if (this.off) {
          const f = Math.exp(-dt / BLEND);
          let left = 0;
          for (const o of this.off) { o.q = quatSlerp(STILL, o.q, f); o.t = o.t.map((v) => v * f); left = Math.max(left, quatAngle(o.q, STILL), 10 * Math.hypot(o.t[0], o.t[1], o.t[2])); }
          if (left < 2e-3) this.off = null;
        }
      }
      if (this.off) {
        shown = target.map((p, i) => ({ q: quatMul(this.off[i].q, p.q), t: [p.t[0] + this.off[i].t[0], p.t[1] + this.off[i].t[1], p.t[2] + this.off[i].t[2]] }));
        // (a pose half way between two others can dip a paw into the ground: it is lifted clear, like any other)
        if ((plan === "walker" || plan === "hopper") && model.rig && !(num(st.air, 0) > 0.5)) restOnGround(model, shown, model.rig);
      }
    }
    this.last = target; this.pose = shown;
    // breathing: about half a percent of a body length at the ribs; slower and deeper asleep, quick when panting
    const sleep = clamp(num(ch.asleep, 0), 0, 1), pant = clamp(num(ch.pant, 0), 0, 1);
    const amp = (0.0045 + 0.002 * sleep + 0.0015 * pant) * (1 - 0.5 * clamp(num(st.go, 0), 0, 1)) * (st.air ? 0.5 : 1);
    const breathe = amp * (0.5 + 0.5 * Math.sin(num(ch.t, 0) * num(ch.breathRate, 2.2) + num(ch.seedPhase, 0)));
    return { pose: shown, breathe };
  }
}

// The same settings mesh3d.js asks for, so both get the one context of the shared canvas.
const GL_OPTIONS = { alpha: true, premultipliedAlpha: true, antialias: true, depth: true, preserveDrawingBuffer: true };
const SIZES = [256, 384, 512, 768, 1024];   // the shared canvas only ever grows, in these steps (1024 at most: 4 MB of picture)
const LIVE = 6;                             // at most this many models kept ready on the graphics chip at once
const IDLE = 1800;                          // a model not drawn for this many drawings gives its graphics memory back
const ON_SHOW = 60;                         // a model drawn within this many drawings is on screen now, and keeps its graphics memory whatever LIVE says
const LOST_WAIT = 3000;                     // a lost context not given back after this many tries is replaced by a new one
const LOAD_WAIT = 45000;                    // milliseconds a model may take to arrive before the puppet is kept for good

class Solid3D {
  constructor() {
    this.models = new Map(); this.canvas = null; this.gl = null; this.dead = false; this.lost = false; this.onChange = null; this.base = null;
    this.tick = 0; this.epoch = 0; this.lostTicks = 0; this.restarts = 0; this.top = 0; this.pending = new Set(); this.motions = new WeakMap();
    // Back from another app or tab: every animal starts its smoothing afresh (no blending across the gap).
    if (typeof document !== "undefined" && document.addEventListener) {
      try { document.addEventListener("visibilitychange", () => { if (!document.hidden) this.epoch++; }); } catch (e) { /* no page events: nothing to do */ }
    }
  }
  // Is there a graphics context to draw models with? Asked once; "no" is final (the scene then stays flat). A context
  // the device took away is waited for; if it never comes back, a fresh canvas is tried (twice at most).
  usable() {
    if (this.dead) return false;
    if (this.gl) {
      if (!this.lost) return true;
      // back without saying so (some browsers give the context back without the event)
      if (this.gl.isContextLost && !this.gl.isContextLost()) { this.lost = false; this.forget(); this.epoch++; this.resume(); return true; }
      if (++this.lostTicks < LOST_WAIT || this.restarts >= 2) return false;
      this.restarts++; this.dropCanvas();
    }
    try {
      if (typeof document === "undefined") throw new Error("no page");
      const c = document.createElement("canvas"); c.width = c.height = SIZES[0];
      const gl = c.getContext("webgl", GL_OPTIONS) || c.getContext("experimental-webgl", GL_OPTIONS);
      if (!gl) throw new Error("no WebGL");
      // A lost context (the device took the graphics memory back): flat puppets at once. If it comes back, the
      // models are set up again the next time they are drawn.
      c.addEventListener("webglcontextlost", (e) => { e.preventDefault(); if (c !== this.canvas) return; this.lost = true; this.lostTicks = 0; this.forget(); this.changed(); });
      c.addEventListener("webglcontextrestored", () => { if (c !== this.canvas) return; this.lost = false; this.forget(); this.epoch++; this.resume(); this.changed(); });
      this.canvas = c; this.gl = gl; this.lostTicks = 0; this.top = 0;
      // (a fresh context that is already lost: the graphics chip is still busy elsewhere; wait for it as above)
      this.lost = !!(gl.isContextLost && gl.isContextLost());
      if (this.lost) return false;
    } catch (e) { if (this.restarts === 0) this.dead = true; return false; }
    this.resume();
    return true;
  }
  // Lets go of the canvas whose context was lost (its graphics memory is already gone).
  dropCanvas() { this.forget(); this.canvas = null; this.gl = null; this.lost = false; this.lostTicks = 0; }
  // Models asked for while there was no context are fetched now.
  resume() { const ids = [...this.pending]; this.pending.clear(); for (const id of ids) this.want(id); }
  forget() { for (const e of this.models.values()) { e.mesh = null; e.checked = false; } }
  changed() { if (this.onChange) { try { this.onChange(); } catch (e) { /* the page's own business */ } } }
  // The biggest the shared canvas may be on this device.
  maxSize() {
    if (!this.top) {
      let top = SIZES[SIZES.length - 1];
      try {
        const gl = this.gl, dims = gl.getParameter(gl.MAX_VIEWPORT_DIMS), rb = gl.getParameter(gl.MAX_RENDERBUFFER_SIZE);
        if (dims && dims[0] > 0) top = Math.min(top, dims[0], dims[1]);
        if (rb > 0) top = Math.min(top, rb);
      } catch (e) { /* keep the usual limit */ }
      if (typeof navigator !== "undefined" && navigator.deviceMemory > 0 && navigator.deviceMemory <= 2) top = Math.min(top, 768);   // a phone short of memory
      this.top = SIZES.filter((s) => s <= top).pop() || SIZES[0];
    }
    return this.top;
  }
  // Starts fetching an animal's model in the background, if it has one. Until it is ready the flat puppet is drawn.
  // A model whose files could not be fetched is tried once more the next time it is asked for (a new day, a new cast).
  want(id) {
    const spec = Object.prototype.hasOwnProperty.call(MODELS3D, id) ? MODELS3D[id] : null;
    if (!spec) return;
    const had = this.models.get(id);
    if (had && !(had.state === "failed" && had.fetchFailed && had.tries < 2)) return;
    if (!this.usable()) { if (!this.dead) this.pending.add(id); return; }
    const e = { id, spec, state: "loading", model: null, geo: null, mesh: null, checked: false, errors: 0, lastUse: 0, tries: (had ? had.tries : 0) + 1, fetchFailed: false };
    this.models.set(id, e);
    let timer = null;
    const fail = (fetching) => {
      if (timer) { clearTimeout(timer); timer = null; }
      if (e.state !== "loading" || this.models.get(id) !== e) return;
      e.state = "failed"; e.model = null; e.mesh = null; e.fetchFailed = !!fetching; this.changed();
    };
    try {
      if (this.base == null) this.base = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "models3d/";
      const packed = typeof location !== "undefined" && location.protocol === "file:";
      if (typeof setTimeout === "function") timer = setTimeout(() => fail(true), LOAD_WAIT);
      (packed ? loadPacked(this.base + id + ".w3d.js", id) : loadW3D(this.base || ".", id)).then((model) => {
        if (e.state !== "loading" || this.models.get(id) !== e) return;
        try {
          if (model.meta.plan !== spec.plan) throw new Error("the model's plan is not the listed one");
          solidPose(model, engineState({}, 1));                                 // a pose can be made (the skeleton fits the plan), or it throws here
          e.geo = measure(model); e.model = model; e.state = "ready";
        } catch (err) { fail(false); return; }
        if (timer) { clearTimeout(timer); timer = null; }
        this.changed();
      }, () => fail(true));
    } catch (err) { fail(false); }
  }
  entry(ch) { const e = ch && this.models.get(ch.id); return e && e.state === "ready" && this.usable() ? e : null; }
  // Can this animal be drawn from its model right now?
  ready(ch) { return !!this.entry(ch); }
  // A model that keeps going wrong is drawn flat from now on, and its graphics memory is given back.
  retire(e) { e.state = "failed"; if (e.mesh) e.mesh.dispose(); e.mesh = null; }
  // Gives back the graphics memory of models not drawn for a while (the animals of another day), and of the least
  // recently drawn ones when too many are kept, so moving from day to day never piles up memory.
  sweep(keep) {
    const live = [...this.models.values()].filter((e) => e.mesh && e !== keep);
    for (const e of live) if (this.tick - e.lastUse > IDLE) { e.mesh.dispose(); e.mesh = null; }
    // (never one that is on screen: with more than LIVE animals in one scene they would otherwise take each other's
    // memory away and be set up again in every single frame)
    const still = live.filter((e) => e.mesh && this.tick - e.lastUse > ON_SHOW).sort((a, b) => a.lastUse - b.lastUse);
    while (still.length >= LIVE) { const e = still.shift(); e.mesh.dispose(); e.mesh = null; }
  }
  motionOf(ch, e) {
    let m = this.motions.get(ch);
    if (!m || m.e !== e) { m = new Motion(e); this.motions.set(ch, m); }
    return m;
  }
  // Draws the animal from its model into the scene. at: { x, y, lean, sx, sy } is the animal's place (the ground
  // point under it, in scene pixels) with the engine's lean and squash. Answers false, having drawn nothing, when
  // the model cannot be drawn: the caller then draws the flat puppet in the same frame.
  draw(ctx, ch, at) {
    const e = this.entry(ch); if (!e) return false;
    if (!ctx || !at || ![at.x, at.y, at.sx, at.sy].every((v) => typeof v === "number" && isFinite(v))) return false;
    if (ctx.canvas && !(ctx.canvas.width > 0 && ctx.canvas.height > 0)) return false;      // nothing to draw into just now
    const g = e.geo, unit = lengthOf(ch, e.spec);
    let size;
    this.tick++;
    try {
      if (!(unit > 0) || !isFinite(unit) || this.gl.isContextLost()) return false;
      // (e.checked is not asked again for a model set up anew: what it found holds for this graphics context; forget() clears it)
      if (!e.mesh || e.mesh.disposed) { this.sweep(e); e.mesh = new Mesh3D(this.canvas, e.model); }
      else if (this.tick % 240 === 0) this.sweep(e);
      const mesh = e.mesh;
      e.lastUse = this.tick;
      const yaw = yawOf(ch, e.model.meta.plan), R = turnOf(yaw), mid = (g.up - g.down) / 2;
      const zoom = ctx.getTransform ? Math.abs(ctx.getTransform().a) || 1 : 1;                    // device pixels for each scene pixel
      const need = g.span * unit * zoom * Math.max(Math.abs(at.sx), Math.abs(at.sy), 1), top = this.maxSize();
      size = Math.min(top, Math.max(this.canvas.width, SIZES.find((s) => s >= need) || top));
      if (this.canvas.width !== size || this.canvas.height !== size) { this.canvas.width = size; this.canvas.height = size; }
      // The middle of the picture shows the middle of the model's room; the anchor is `mid` below it.
      const center = [g.anchor[0] + R[1] * mid, g.anchor[1] + R[5] * mid, g.anchor[2] + R[9] * mid];
      const st = engineState(ch, unit), moved = this.motionOf(ch, e).step(ch, st, this.epoch);
      mesh.draw(moved.pose, { yaw, pitch: TILT, scale: 1 / g.span, center, breathe: moved.breathe, occlusion: st.air ? 0 : undefined });
      if (this.gl.isContextLost()) return false;
      // Once for each model: it really shows (some devices draw nothing at all without saying why). If not, the
      // puppet is drawn instead from now on, never an empty space.
      if (!e.checked) { e.checked = true; if (!(mesh.coverage(4) > 0)) { this.retire(e); return false; } }
      e.errors = 0;
    } catch (err) {
      // Not this model's fault if the context has just gone; otherwise it is tried again a couple of times (a
      // passing hiccup), then stays flat from now on.
      if (!(this.gl && this.gl.isContextLost && this.gl.isContextLost())) {
        if (++e.errors >= 3) this.retire(e);
        else if (e.mesh) { e.mesh.dispose(); e.mesh = null; }
      }
      return false;
    }
    const s = size / g.span, h = g.up + g.down;
    ctx.save();
    try {
      ctx.translate(at.x, at.y);
      if (at.lean) ctx.rotate(at.lean);
      ctx.scale(at.sx, at.sy);
      ctx.drawImage(this.canvas, size / 2 - g.halfW * s, size / 2 - (h / 2) * s, 2 * g.halfW * s, h * s, -g.halfW * unit, -g.up * unit, 2 * g.halfW * unit, h * unit);
    } catch (err) { this.retire(e); ctx.restore(); return false; }
    ctx.restore();
    return true;
  }
  // Where the top of the model's skull is in the scene (pixels), following the pose and the camera: the place a
  // hat sits, and the top of the animal for name tags, taps and sleepy Zs. Null when the model is not in use.
  crown(ch, at) {
    const e = this.entry(ch); if (!e || !at) return null;
    try {
      const g = e.geo, unit = lengthOf(ch, e.spec), m = this.motions.get(ch);
      // the pose last drawn (so the hat moves with what is on screen); before the first drawing, the engine's pose
      const pose = m && m.e === e && m.pose ? m.pose : solidPose(e.model, engineState(ch, unit));
      let p = g.crown;
      if (g.head >= 0) { const mm = boneMatrices(e.model, pose); p = m4point(mm.subarray(g.head * 16, g.head * 16 + 16), g.crown); }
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
