// Quiz rewards: what the animals do when a child gets an answer right in Language Animals.
// This is the engine side. It has no page, no clock and no random numbers of its own: everything runs on the
// world's fixed step (critters.js) and the world's own generator, so the same seed and the same steps give the
// same show. The page side is js/langplus/stage.js (web) and js/stage-page.js (the iPhone's scene page).
//
// The ladder (levels):  1 hop   2 flip   3 special   4 duet   5 party   6 conga (an encore after five in a row)
//   hop      the animal hops (birds, bats, snakes and sloths bob: they do not jump)
//   flip     NEW: a jump with a full turn in the air; a sloth turns slowly right round on the spot; a snake rears
//            up, sways and coils round; a bird or a bat flies a loop
//   special  the animal's own special behaviour (Character.act("special")), exactly as on the forecast scene
//   duet     NEW: a friend hurries over and the two jump together (a frog: a high jump and a splash; a sloth: a slow
//            happy wave of one arm; a snake rears up; birds and bats bob)
//   party    the four-spot party (four-spot-celebration.js): everyone jumps in turn with stars and petals
//   conga    NEW: everyone faces the same way and hops one after another, so a wave runs along the line
//   bow      NEW: after the party at the end of a set of rounds, each animal takes a bow
// Motion: "full" runs the ladder; "gentle" is hops only; "still" moves nothing (the page shows stars instead).
// A wrong answer never punishes: the animals glance toward the right answer and the first one tilts its head.
// No trick here knocks a hat off: they use Character.jump, which (unlike a tap) leaves the accessory on.
import { PARTY, PARTY_GAP, planParty } from "./four-spot-celebration.js";

const TAU = Math.PI * 2;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

export const STAGE_LEVELS = [null, "hop", "flip", "special", "duet", "party", "conga"];
export const STAGE_NEW_TRICKS = ["flip", "duet", "conga", "bow"];
export const DUET_WAIT = 2.6;      // the longest the first animal waits for its friend before they jump anyway
const CONGA_GAP = 0.28;            // seconds between one animal's first hop and the next animal's
const ENCORE = [6, 3, 4, 5];       // after five in a row the ladder goes round these

// The level for a run of right answers: 1 to 5, then round the encore. 0 for no run.
export function ladderLevel(streak) {
  const s = Math.floor(Number(streak) || 0);
  return s <= 0 ? 0 : s <= 5 ? s : ENCORE[(s - 6) % ENCORE.length];
}

// What kind of body an animal has, for choosing a move it could really do.
export function stageBody(c) {
  if (c.flyer) return c.hung || c.hover || c.shape === "bat" ? "bat" : "bird";
  if (c.shape === "snake") return "snake";
  if (c.rig && c.rig.style === "sloth") return "sloth";
  return c.shape === "frog" ? "frog" : "quad";
}
// The move each body does for each trick (words for tests and for the page; the engine does the moving).
export const STAGE_MOVES = {
  hop: { quad: "hop", frog: "hop", sloth: "bob", snake: "bob", bird: "bob", bat: "bob" },
  flip: { quad: "jump and turn", frog: "jump and turn", sloth: "slow turn", snake: "coil and sway", bird: "loop the loop", bat: "loop" },
  special: { quad: "special", frog: "special", sloth: "special", snake: "special", bird: "special", bat: "special" },
  duet: { quad: "jump together", frog: "high jump and splash", sloth: "arm wave", snake: "rear up", bird: "bob together", bat: "bob together" },
  party: { quad: "party", frog: "party", sloth: "party", snake: "party", bird: "party", bat: "party" },
  conga: { quad: "wave hop", frog: "wave hop", sloth: "arm wave", snake: "sway", bird: "bob", bat: "bob" },
  bow: { quad: "bow", frog: "bow", sloth: "bow", snake: "bow", bird: "bow", bat: "bow" },
};
export const stageMove = (kind, body) => (STAGE_MOVES[kind] && STAGE_MOVES[kind][body]) || kind;

// ---------------------------------------------------------------- the world's part
function ensure(w) {
  return w.stage || (w.stage = { t: 0, level: 0, streak: 0, last: null, move: null, hero: null, friend: null, cheers: 0, looks: 0, queue: [], duet: null });
}
const ready = (c) => !!c && c.state !== "sleep" && !c.hidden && c.hideAt == null;
const byId = (w, id) => w.chars.find((c) => c.id === id) || null;
// A friend that was hurrying goes back to its own pace.
function unhurry(c) { if (c && c.stageHurry) { c.stageHurry = false; c.resize(c.size); } }
// A new reward takes the place of whatever was still waiting to happen.
function tidy(w, s) { for (const c of w.chars) unhurry(c); s.duet = null; s.queue = []; }
function later(s, at, id, kind) { s.queue.push({ at, id, kind }); s.queue.sort((a, b) => a.at - b.at); }
function hero(w, id) {
  return (id && byId(w, id)) || w.chars.find((c) => !c.hidden && c.hideAt == null) || null;
}
function hopOnce(c) {
  const b = stageBody(c);
  c.squash.v = 3;
  if (b === "quad" || b === "frog") c.jump(0.55);
  else c.nod = b === "snake" ? 0.7 : -0.45;
}

/**
 * stageCheer(world, level, { motion, streak, hero }) -> the trick that was started ("hop", "flip", "special",
 * "duet", "party", "conga"), "stars" when nothing may move, or null when there is nothing to cheer with.
 */
export function stageCheer(w, level, { motion = "full", streak = null, hero: heroId = null } = {}) {
  const s = ensure(w), lv = clamp(Math.floor(Number(level) || 0), 0, STAGE_LEVELS.length - 1);
  if (lv < 1) return null;
  tidy(w, s);
  const h = hero(w, heroId);
  s.level = lv; s.streak = streak == null ? lv : streak; s.cheers++; s.hero = h ? h.id : null; s.friend = null;
  if (motion === "still" || !h) { s.last = "stars"; s.move = "stars"; return s.last; }
  if (h.state === "sleep") { h.setState("rest"); h.pose = null; h.asleep = 0; }   // a right answer wakes the one who is cheered
  for (const c of w.chars) c.wait = Math.max(c.wait || 0, 4);                      // nobody wanders off in the middle
  h.plan = null;
  w.poi = { x: h.x, t: w.time };                                                   // the others look at it
  const others = w.chars.filter((c) => c !== h && ready(c));
  let kind = motion === "gentle" ? "hop" : STAGE_LEVELS[lv];
  if (kind === "conga" && !others.length) kind = "flip";                           // a line needs more than one
  if (kind === "hop") hopOnce(h);
  else if (kind === "flip") h.startTrick("flip");
  else if (kind === "special") h.act("special");
  else if (kind === "duet") {
    const f = others.slice().sort((a, b) => Math.abs(a.x - h.x) - Math.abs(b.x - h.x))[0] || null;
    if (f) {
      // The friend comes as near as its own stretch of ground allows, in a hurry (a four-legged friend gallops).
      f.goTo(h.x + (Math.sign(f.x - h.x) || 1) * (h.size + f.size) * 0.45, "rest");
      if (!f.flyer) { f.stageHurry = true; f.pace *= 2.2; }
      s.friend = f.id;
    }
    s.duet = { hero: h.id, friend: f ? f.id : null, t: 0 };
  } else if (kind === "party") {
    for (const c of w.chars) c.plan = null;                                        // everyone is "here": the party starts at once
    planParty(w, false, PARTY);
  } else if (kind === "conga") {
    [h, ...others].sort((a, b) => a.x - b.x).forEach((c, i) => later(s, s.t + CONGA_GAP * i, c.id, "conga"));
  }
  s.last = kind; s.move = stageMove(kind, stageBody(h));
  return kind;
}

/** stageFinish(world, { motion }): the end of a set of rounds. The party, then everyone takes a bow. */
export function stageFinish(w, { motion = "full", hero: heroId = null } = {}) {
  const s = ensure(w), h = hero(w, heroId);
  tidy(w, s);
  s.hero = h ? h.id : null; s.friend = null; s.cheers++; s.level = 5;
  if (motion === "still" || !h) { s.last = "stars"; s.move = "stars"; return s.last; }
  if (motion === "gentle") { hopOnce(h); s.last = "hop"; s.move = stageMove("hop", stageBody(h)); return s.last; }
  for (const c of w.chars) { c.plan = null; c.wait = Math.max(c.wait || 0, 4); }
  planParty(w, false, PARTY);
  const after = w.chars.length * PARTY_GAP + 2.4;                                  // the last animal's party trick is over by then
  w.chars.forEach((c, i) => later(s, s.t + after + 0.15 * i, c.id, "bow"));
  s.last = "party"; s.move = "party";
  return s.last;
}

/**
 * stageLook(world, x, { motion }): a wrong answer. x is where the right answer is, in scene pixels (or null).
 * The animals glance that way and the first one tilts its head. Nothing else: no trick stops, nothing is said.
 */
export function stageLook(w, x, { motion = "full", hero: heroId = null } = {}) {
  const s = ensure(w), h = hero(w, heroId);
  s.level = 0; s.streak = 0; s.looks++; s.last = "look"; s.move = "look"; s.hero = h ? h.id : null;
  if (motion === "still" || !h) return s.last;
  if (x != null && isFinite(x)) w.poi = { x: clamp(x, 0, w.W), t: w.time };
  if (h.state !== "sleep") h.nod = -0.25;
  return s.last;
}

/** Called by World.tick after the animals have moved: the friend's arrival, the conga's turns and the bows. */
export function stageStep(w, dt) {
  const s = w.stage; if (!s) return;
  s.t += dt;
  const d = s.duet;
  if (d) {
    const h = byId(w, d.hero), f = d.friend ? byId(w, d.friend) : null;
    d.t += dt;
    if (!h) { unhurry(f); s.duet = null; }
    else if ((f && f.plan && d.t < DUET_WAIT)) {
      if (Math.floor(d.t / 0.5) !== Math.floor((d.t - dt) / 0.5)) h.nod = -0.3;     // "come on!"
      if (f) w.poi = { x: f.x, t: w.time };
    } else {
      unhurry(f);
      for (const c of [h, f]) {
        if (!ready(c)) continue;
        if (c.plan) { if (c.flyer) continue; c.plan = null; }                       // a walker stops where it has got to; a flyer flies on
        c.wait = Math.max(c.wait || 0, 3); c.startTrick("duet");
      }
      s.duet = null;
    }
  }
  while (s.queue.length && s.queue[0].at <= s.t + 1e-9) {
    const q = s.queue.shift(), c = byId(w, q.id);
    if (!ready(c)) continue;                                                        // let a sleeping friend sleep
    c.plan = null; c.wait = Math.max(c.wait || 0, 3); c.startTrick(q.kind);
  }
}

/** What tests and the page read. */
export function stageInfo(w) {
  const s = w && w.stage;
  if (!s) return { level: 0, streak: 0, last: null, move: null, hero: null, friend: null, cheers: 0, looks: 0, pending: 0, tricks: {} };
  const tricks = {}; for (const c of w.chars) tricks[c.id] = c.trick ? c.trick.kind : null;
  return { level: s.level, streak: s.streak, last: s.last, move: s.move, hero: s.hero, friend: s.friend, cheers: s.cheers, looks: s.looks,
    pending: s.queue.length + (s.duet ? 1 : 0) + (w.party ? 1 : 0), tricks };
}
// The world a quiz is cheering in just now (the web's stage has a world of its own), so window.__wfScene() can report it.
let watched = null;
export function stageWatch(w) { watched = w || null; }
export const stageReport = (fallback) => stageInfo(watched || fallback || null);

// ---------------------------------------------------------------- each animal's part (Character.runTrick)
// k is the animal's trick: { kind, t, beat }. These tricks keep their own clock (k.s) and say when they are done.
function beat(k, times, key = "sb") {
  let n = -1; for (const at of times) if (k.s >= at) n++;
  if (n > (k[key] == null ? -1 : k[key])) { k[key] = n; return true; }
  return false;
}
// A full turn on the spot, drawn as the body narrowing, flipping and widening twice: p runs 0 to 1.
function spin(c, k, p) {
  if (p <= 0) return;
  if (p >= 1) { if (c.facing !== k.f0) { c.flipTo = 0; c.facing = k.f0; } return; }
  const cs = Math.cos(TAU * p);
  c.flipTo = 0; c.facing = cs >= 0 ? k.f0 : -k.f0; c.turn = Math.max(0.1, Math.abs(cs));
}
// A bird or a bat flies one loop and comes back to where it was (a bat loops under its twig).
function loop(c, k) {
  const T = 1.3, t0 = 0.08, p = (k.s - t0) / T;
  if (p <= 0) return false;
  if (k.R == null) {
    k.x0 = c.x; k.y0 = c.y; k.up = c.hung ? -1 : 1;
    const room = c.hung ? (c.y - c.size * 0.3) / 2 : c.size;
    k.R = Math.max(c.size * 0.1, Math.min(c.size * 0.4, room));
    c.world.burst(c, "star", 5);
  }
  if (p >= 1) {
    if (!k.home) { k.home = true; c.x = k.x0; c.y = k.y0; c.vx = 0; c.vy = 0; c.landing = true; c.face(k.f0); c.world.burst(c, "star", 5); }
    return k.s > t0 + T + 0.3;   // (Character.fly settles it back on its perch or the ground)
  }
  const th = TAU * p, om = TAU / T;
  c.airborne = true; c.landing = p > 0.85;
  c.x = clamp(k.x0 + k.f0 * k.R * Math.sin(th), c.size * 0.3, Math.max(c.size * 0.3, c.world.W - c.size * 0.3));
  c.y = Math.max(0, k.y0 + k.up * k.R * (1 - Math.cos(th)));
  c.vx = k.f0 * k.R * Math.cos(th) * om; c.vy = k.up * k.R * Math.sin(th) * om;
  c.face(Math.cos(th) >= 0 ? k.f0 : -k.f0);
  return false;
}
const RUN = {
  flip(c, k) {
    const w = c.world, b = k.body;
    if (b === "bird" || b === "bat") return loop(c, k);
    if (b === "snake") {
      c.nod = 0.75 + 0.3 * Math.sin(k.s * 5);                                       // reared up and swaying
      if (beat(k, [0.45, 1.05])) { c.face(-c.facing); w.burst(c, "star", 5); }      // the body folds round, and back
      return k.s > 1.6;
    }
    const slow = b === "sloth", T = slow ? 1.8 : 0.5, t0 = 0.1;
    if (!slow && beat(k, [0.05])) { c.jump(0.85); c.squash.v = 3; w.burst(c, "star", 6); }
    spin(c, k, (k.s - t0) / T);
    if (k.s > t0 + T && !k.landed) { k.landed = true; w.burst(c, slow ? "petal" : "star", 6); }
    return k.s > t0 + T + (slow ? 0.15 : 0.45);
  },
  duet(c, k) {
    const w = c.world, b = k.body;
    if (b === "snake") c.nod = 0.85 + 0.2 * Math.sin(k.s * 6);
    if (beat(k, [0.05, 0.8])) {
      c.squash.v = 4;
      if (b === "frog") c.jump(1);
      else if (b === "quad") c.jump(0.8);
      else if (b === "sloth") c.armWave = { from: k.sb ? c.armWave.from : c.t, to: c.t + 1.1, rate: 2.6 };
      else if (b !== "snake") c.nod = -0.6;
      w.burst(c, "star", 6); if (k.sb === 1) w.burst(c, "petal", 6);
    }
    if (b === "frog" && beat(k, [0.72, 1.47], "wb")) w.burst(c, "water", 10);        // it lands with a splash
    return k.s > 1.9;
  },
  conga(c, k) {
    const b = k.body;
    if (k.sb == null) c.face(1);                                                    // everyone faces the same way
    if (beat(k, [0.05, 0.65, 1.25])) {
      c.squash.v = 2.5;
      if (b === "quad" || b === "frog") c.jump(0.45);
      else if (b === "sloth") c.armWave = { from: k.sb ? c.armWave.from : c.t, to: c.t + 0.9, rate: 2.6 };
      else c.nod = b === "snake" ? 0.8 : -0.5;
      if (k.sb === 2) c.world.burst(c, "petal", 5);
    }
    return k.s > 1.8;
  },
  bow(c, k, dt) {
    const down = k.s < 0.75;
    if (down) c.nod = k.body === "snake" ? 0.9 : 0.8;                               // head right down (a snake rises tall, then sinks)
    c.duck = down ? Math.min(0.3, (c.duck || 0) + dt * 1.2) : Math.max(0, (c.duck || 0) - dt * 2);
    if (beat(k, [0.8])) { c.squash.v = 2.5; c.world.burst(c, "petal", 8); }
    return k.s > 1.3;
  },
};
/** Called from Character.runTrick for every trick: runs the ones above and leaves the others alone. */
export function stageTrick(c, k, dt) {
  const run = RUN[k.kind]; if (!run) return;
  if (k.s == null) { k.s = 0; k.body = stageBody(c); k.f0 = c.facing; }
  k.s += dt;
  if (run(c, k, dt)) k.t = 99;   // done: runTrick ends it (and clears any duck) on this same step
}

// A slow happy wave of the near arm (a sloth's reward): where the paw goes, in leg lengths forward of and above the
// shoulder, and how far the arm has left its usual place (0 to 1). Null when the animal is not waving.
export function stageArm(c) {
  const a = c.armWave;
  if (!a || !(c.t >= a.from && c.t < a.to)) return null;
  const e = clamp(Math.min((c.t - a.from) * 4, (a.to - c.t) * 4), 0, 1), ph = (c.t - a.from) * a.rate;
  return { w: e * e * (3 - 2 * e), x: 0.5 + 0.22 * Math.sin(ph), y: 0.7 + 0.2 * Math.cos(ph * 2) };
}
