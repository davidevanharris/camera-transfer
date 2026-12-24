// Fetch the hat: a hat (or leaf, bobble hat, nightcap) that was knocked off stays on the ground where it landed.
// At its next quiet moment the animal walks over, dips its head and puts it back on.
// Part of the scene engine (see critters.js): fixed-step and deterministic, no timers and no random numbers of its own.
//
// How it fits together:
//   - Character.dropAccessory() calls keepHat(): the fallen prop is "held" for its owner and does not fade.
//   - Character.update() calls fetchStep() every step: it plans the short walk, then the dip, then puts the hat on.
//     While the hat lies on the ground it returns true, so a second hat never appears on the head.
//   - World.tick() calls hatsStep() after the props have moved: a lying hat comes to rest flat, and one that nobody
//     has picked up for a long while quietly fades after all (so nothing can stay stuck).
//   - World.draw() uses hatAlpha(); World.tick() uses hatStays().

export const FETCH = {
  landed: 1.0,   // seconds after the fall before anyone goes for the hat (it has stopped bouncing)
  wait: 0.4,     // seconds of rest before the animal sets off
  reach: 0.45,   // body sizes: nearer than this, the animal does not walk, it only turns and dips
  stand: 0.3,    // body sizes: how far short of the hat it stops, so the hat is under its head
  dip: 0.45,     // seconds into the dip when the hat goes back on
  hold: 0.9,     // seconds the dip lasts
  giveUp: 30,    // seconds a hat may lie before it fades as it used to
  fade: 1.6,     // a prop that nobody holds is gone after this long (the engine's old rule)
};

// Only animals that jump can lose a hat to a tap, and only they walk back for it (flyers and snakes never drop one that way).
const canFetch = (ch) => !ch.flyer && !ch.hung && ch.shape !== "snake";

// Called when a hat has just been knocked off: the hat is kept for its owner.
export function keepHat(ch, prop) {
  if (prop && canFetch(ch)) { prop.owner = ch; prop.held = true; prop.W = ch.world.W; }
  return prop;
}

// The hat this animal has on the ground, if any.
export function hatOf(ch) {
  for (const p of ch.world.props) if (p.held && p.owner === ch) return p;
  return null;
}

const letGo = (p) => { p.held = false; p.owner = null; p.t = Math.min(p.t, FETCH.fade - 1); };   // fades over its last second

// One step of an animal's hat fetching. `resting` is the engine's own idea of a quiet moment (no plan, on the ground, no trick).
// Returns true while this animal's hat lies on the ground.
export function fetchStep(ch, resting) {
  if (ch.hatDip && ch.state !== "eat") ch.hatDip = false;   // the dip is over (info() uses this: a dip is not a meal, so it gets no "eating" caption)
  const hat = hatOf(ch);
  if (!hat) { ch.fetch = null; return false; }
  const size = ch.size, dist = hat.x - ch.x, dir = Math.sign(dist) || ch.facing;
  if (ch.fetch === "dip") {
    // Something else came up (a friend called, a secret spot was touched): it tries again at the next quiet moment.
    if (ch.state !== "eat" || ch.plan) { ch.fetch = null; return true; }
    if (ch.stateT >= FETCH.dip && !ch.airborne) {
      ch.accessoryOn = true; ch.fetch = null; ch.fetched = (ch.fetched || 0) + 1;
      ch.world.props = ch.world.props.filter((p) => p !== hat);
      return false;
    }
    return true;
  }
  if (ch.fetch === "walk") {
    if (ch.plan && ch.plan.fetch) return true;                       // still on its way
    if (ch.plan || !resting || Math.abs(dist) > size * FETCH.reach * 1.5) { ch.fetch = null; return true; }   // sent somewhere else, or not near enough yet
    startDip(ch, dist, dir);
    return true;
  }
  if (!resting || ch.restT < FETCH.wait || hat.t < FETCH.landed) return true;
  if (Math.abs(dist) <= size * FETCH.reach) { startDip(ch, dist, dir); return true; }
  // A short walk to just this side of the hat. (Not goTo: the hat may lie a step outside the animal's usual stretch of ground.)
  ch.plan = { x: hat.x - dir * size * FETCH.stand, then: "rest", delay: 0, started: false, trick: null, fetch: true };
  ch.pose = null; ch.fetch = "walk";
  return true;
}

// The dip: the same head-down move as eating, kept short. The hat goes on halfway through (see fetchStep).
function startDip(ch, dist, dir) {
  if (Math.abs(dist) > ch.size * 0.08) ch.face(dir);
  ch.setState("eat"); ch.stateT = 0; ch.hold = FETCH.hold; ch.pose = null; ch.nod = 0.6; ch.fetch = "dip"; ch.hatDip = true;
}

// Called once a step, after the props have moved.
export function hatsStep(world, dt) {
  for (const p of world.props) {
    if (!p.held) continue;
    const o = p.owner;
    if (!o || o.world !== world || !world.chars.includes(o) || o.accessoryOn || !o.restCell || p.t > FETCH.giveUp) { letGo(p); continue; }
    if (p.t > FETCH.landed) {   // lying still and flat, exactly on the ground
      // The scene was resized or turned: the hat keeps its place in the new picture, as its animal does.
      if (world.W && p.W && p.W !== world.W) { p.x *= world.W / p.W; p.W = world.W; if (o.size) p.s = o.size * 0.34; }
      if (typeof world.ground === "function" && o.d != null) p.ground = world.ground(o.d);
      if (world.W) p.x = Math.max(p.s, Math.min(world.W - p.s, p.x));   // never off the edge, where nobody could reach it
      p.vx = 0; p.vy = 0; p.vr = 0; p.y = p.ground - p.s * 0.2;
      p.rot *= Math.exp(-4 * dt);
    }
  }
}

export const hatStays = (p) => p.held || p.t < FETCH.fade;
export const hatAlpha = (p) => (p.held ? 1 : Math.max(0, Math.min(1, FETCH.fade - p.t)));
