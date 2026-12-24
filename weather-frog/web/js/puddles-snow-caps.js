// Puddles and snow caps: two small weather touches on the ground of the scene (used by the World in critters.js).
//   Rain or storm: a few faint puddles lie where the animals walk. An animal that lands a hop in one makes the
//     same little "water" burst the stream spots make.
//   Snow: a small white cap slowly builds on the head of an animal that is resting, and flies off when it jumps.
// Everything here is fixed-step and seeded: random numbers come only from world.rand, time only from the tick.
// When world.quiet is set (the device asks for reduced motion) nothing new moves: no splash, and a cap that is
// shaken off simply melts away. With the scene kept still no time passes, so puddles lie still and no cap builds.
// The puddles are not drawn in the Lifelike style (world.photos): its landscapes are photographs.
const TAU = Math.PI * 2;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

export const WET = { rainy: 1, stormy: 1 };       // the weathers that leave puddles
export const CAP_SECONDS = 8;                     // how long a resting animal takes to grow a full snow cap
export const CAP_SHOWS = 0.08;                    // a cap smaller than this is not drawn, and does not fly off
const PUDDLE_HALF = 0.3;                          // half a puddle's width, as a share of its animal's size
const BIT_LIFE = 0.8;

// Reduced motion, read live when the page gives the world its hush() (scene.js), so a change of the setting is seen at once.
const quietNow = (world) => !!world.quiet || !!(world.hush && world.hush());
const hops = (c) => !c.flyer && c.shape !== "snake";   // the animals that jump (birds, bats and snakes do not)

// ---- puddles
// Laid once for each wet spell and cast: three or four, each inside the walking range of one of the animals and at
// that animal's depth, so they lie where feet land. f is the place along that range (0 to 1), k its own width.
export function layPuddles(world) {
  const wet = !!WET[world.mood], key = wet ? world.chars.map((c) => c.id).join() : "";
  if (world.puddleKey === key && world.puddles) return world.puddles;
  world.puddleKey = key; world.puddles = [];
  if (!wet || !world.chars.length) return world.puddles;
  const walkers = world.chars.filter(hops), owners = walkers.length ? walkers : world.chars;
  const n = 3 + Math.floor(world.rand() * 2);
  for (let i = 0; i < n; i++) {
    const c = owners[Math.floor(world.rand() * owners.length) % owners.length];
    world.puddles.push({ id: c.id, f: 0.08 + world.rand() * 0.84, k: 0.8 + world.rand() * 0.5 });
  }
  return world.puddles;
}
// Where a puddle is just now, in scene pixels (null if its animal has left the scene).
export function puddlePlace(world, p) {
  const c = world.chars.find((k) => k.id === p.id);
  if (!c) return null;
  const lo = Math.min(c.low, c.high), hi = Math.max(c.low, c.high);
  return { x: lo + (hi - lo) * p.f, y: world.ground(c.d), rx: c.size * PUDDLE_HALF * p.k, ry: c.size * 0.036 * p.k, size: c.size };
}
// Is a foot at x, on ground at height gy, in this puddle? (Pure: used by the engine and by the tests.)
export function inPuddle(place, x, gy, size) {
  return !!place && Math.abs(x - place.x) <= place.rx && Math.abs(gy - place.y) <= size * 0.15;
}

// ---- one step of time (called from World.tick, after the animals have moved)
export function groundTick(world, dt) {
  const puddles = layPuddles(world), snowing = world.mood === "snowy", quiet = quietNow(world);
  if (!world.snowBits) world.snowBits = [];
  for (const c of world.chars) {
    const air = !!c.airborne, was = !!c.psAir; c.psAir = air;
    // A hop that ends in a puddle splashes.
    if (was && !air && hops(c) && !quiet && !c.hidden && puddles.length) {
      const gy = world.ground(c.d);
      if (puddles.some((p) => inPuddle(puddlePlace(world, p), c.x, gy, c.size))) { world.burst(c, "water", 8); world.puddleSplashes = (world.puddleSplashes || 0) + 1; }
    }
    // The snow cap.
    let cap = c.cap || 0;
    const resting = (c.state === "rest" || c.state === "sleep") && !air && !c.hung && !(c.plan && c.plan.started) && Math.abs(c.vx) < c.pace * 0.06;
    if (!snowing || c.hung) cap = Math.max(0, cap - dt / 1.5);                    // it melts when the snow stops
    else if (air) {
      if (cap >= CAP_SHOWS && !quiet) { throwCap(world, c, cap); cap = 0; }   // a jump sends it flying
      else cap = Math.max(0, cap - dt / 0.6);
    }
    else if (resting) cap = Math.min(1, cap + dt / CAP_SECONDS);
    c.cap = cap;
  }
  for (const b of world.snowBits) { b.t += dt; b.vy += b.g * dt; b.x += b.vx * dt; b.y += b.vy * dt; }
  if (world.snowBits.length) world.snowBits = world.snowBits.filter((b) => b.t < BIT_LIFE);
}
function throwCap(world, c, cap) {
  const a = c.accessoryPoint(), s = c.size, n = 4 + Math.round(cap * 3);
  if (a.none || c.hidden) return;   // no head to carry a cap, or out of sight (hide and seek): nothing was showing, so nothing flies
  for (let i = 0; i < n; i++) {
    const r = world.rand(), r2 = world.rand();
    world.snowBits.push({ x: a.x + (r - 0.5) * s * 0.14, y: a.y - capLift(c), vx: (r - 0.5) * s * 1.6 - c.facing * s * 0.3, vy: -(0.5 + r2 * 0.9) * s, g: s * 5, r: s * (0.018 + 0.02 * r2) * (0.6 + 0.4 * cap), t: 0 });
  }
  world.capsThrown = (world.capsThrown || 0) + 1;
}
// A woolly hat is already on the head in snow: the snow settles on top of its bobble.
const capLift = (c) => (c.accessoryOn ? c.size * 0.34 * (22 / 40) : 0);

// ---- drawing
// Under the animals: the puddles, kept faint so they never pull the eye from the animals.
export function drawPuddles(ctx, world) {
  const puddles = layPuddles(world);
  if (!puddles.length || world.photos) return;
  ctx.save();
  for (const p of puddles) {
    const q = puddlePlace(world, p); if (!q) continue;
    const y = q.y + q.size * 0.012;
    ctx.globalAlpha = 0.26; ctx.fillStyle = "#bfe0f2";
    ctx.beginPath(); ctx.ellipse(q.x, y, q.rx, q.ry, 0, 0, TAU); ctx.fill();
    ctx.globalAlpha = 0.3; ctx.fillStyle = "#ffffff";                              // a sliver of sky on the far edge
    ctx.beginPath(); ctx.ellipse(q.x - q.rx * 0.2, y - q.ry * 0.3, q.rx * 0.45, q.ry * 0.28, 0, 0, TAU); ctx.fill();
  }
  ctx.restore();
}
// Over the animals: each snow cap on its head, and the lumps of a cap that has been shaken off.
export function drawCaps(ctx, world) {
  for (const c of world.chars) {
    const cap = c.cap || 0;
    const gone = c.gone || 0;         // hide and seek: the cap fades away with the animal that ducks out of sight
    if (cap < CAP_SHOWS || c.hung || gone > 0.97) continue;
    const a = c.accessoryPoint(); if (a.none) continue;
    const s = c.size, w = s * (0.07 + 0.07 * cap), h = s * (0.02 + 0.055 * cap);
    ctx.save(); ctx.translate(a.x, a.y); ctx.rotate(a.rot || 0); ctx.translate(0, -capLift(c) + s * 0.012);
    ctx.globalAlpha *= clamp((cap - CAP_SHOWS) / 0.1 + 0.35, 0, 1) * clamp((1 - gone) / 0.6, 0, 1);
    ctx.beginPath(); ctx.moveTo(-w, 0); ctx.bezierCurveTo(-w, -h * 1.25, w, -h * 1.25, w, 0); ctx.bezierCurveTo(w * 0.5, h * 0.3, -w * 0.5, h * 0.3, -w, 0); ctx.closePath();
    ctx.fillStyle = "#ffffff"; ctx.fill();
    ctx.globalAlpha *= 0.4; ctx.lineWidth = Math.max(0.6, s * 0.006); ctx.strokeStyle = "#b9cbe0"; ctx.stroke();
    ctx.restore();
  }
  if (world.snowBits && world.snowBits.length) {
    ctx.save(); ctx.fillStyle = "#ffffff";
    for (const b of world.snowBits) { ctx.globalAlpha = clamp((BIT_LIFE - b.t) / (BIT_LIFE * 0.5), 0, 1); ctx.beginPath(); ctx.arc(b.x, b.y, b.r, 0, TAU); ctx.fill(); }
    ctx.restore();
  }
}

// ---- what tests read (window.__wfScene().ground)
export function groundInfo(world) {
  const puddles = layPuddles(world);
  return { puddles: puddles.length, drawn: puddles.length > 0 && !world.photos, quiet: quietNow(world),
    places: puddles.map((p) => { const q = puddlePlace(world, p); return q ? { id: p.id, x: q.x / (world.W || 1), half: q.rx / (world.W || 1) } : null; }),
    splashes: world.puddleSplashes || 0, capsThrown: world.capsThrown || 0, snowBits: world.snowBits ? world.snowBits.length : 0,
    caps: world.chars.map((c) => c.cap || 0) };
}
