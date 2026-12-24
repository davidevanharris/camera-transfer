// Thunder flinch: in stormy weather the sky gives one soft brightening now and then, and every animal ducks,
// then peeks back up. Part of the scene engine, so it is fixed-step and steady: the same day always rumbles at
// the same moments. It has its own little stream of random numbers (seeded from the world's seed), so adding it
// did not change what the animals do with theirs.
//   Rules kept here:
//   - never more often than once every GAP seconds, and each brightening is one slow swell (no strobing);
//   - with the scene kept still, or on a device set to reduce motion (world.hush() is true), there is no
//     brightening and no ducking at all: the page only says a few words, once.
//   - the animals stay where they are: a flinch never walks, jumps or wakes anybody.
// critters.js calls thunderTick (each step), thunderCalm (settle) and reads startled(); scene.js calls thunderShow.

export const GAP = 8;            // seconds: the shortest time between two rumbles
const SPREAD = 7;                // each wait is GAP + 1 + up to SPREAD more seconds, so 9 to 16
const FIRST = [3, 6];            // the first rumble of a storm comes after 3 to 6 seconds
const RISE = 0.35, FALL = 1.15;  // the brightening swells for RISE seconds, then fades for FALL seconds
export const GLOW_PEAK = 0.16;   // the brightest it gets (share of white laid over the top of the picture)
const DOWN = 0.55, FLINCH = 1.7; // an animal stays ducked for DOWN seconds; the whole flinch lasts FLINCH seconds
export const WORDS = "Rumble! The animals duck, then peek back up.";
export const QUIET_WORDS = "Rumble! The animals hear the thunder.";

function rng(seed) {
  let a = seed >>> 0;
  return () => { a = (a + 0x6D2B79F5) >>> 0; let t = Math.imul(a ^ (a >>> 15), a | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const ease = (x) => x * x * (3 - 2 * x);
const clamp01 = (x) => Math.max(0, Math.min(1, x));

// How bright the sky is `age` seconds after a rumble: 0 to 1 and back to 0, one smooth swell.
export function glowAt(age) {
  if (!(age >= 0) || age >= RISE + FALL) return 0;
  return age < RISE ? ease(age / RISE) : 1 - ease((age - RISE) / FALL);
}

function state(world) {
  if (!world.thunder) world.thunder = { rand: rng(((world.seed | 0) ^ 0x7f4a7c15) >>> 0), next: null, last: null, at: null, count: 0, quiet: 0, on: false };
  return world.thunder;
}
function clear(world) { for (const c of world.chars) if (c.startle) { c.startle = null; if (!c.trick) c.duck = 0; } }

// One step of the engine. `jumpy` is the weather's own flag (storms only).
export function thunderTick(world, dt, jumpy) {
  const th = state(world), hush = !!(world.hush && world.hush());
  if (!jumpy) { if (th.on) { th.on = false; th.next = null; th.last = null; clear(world); } return; }
  // (`at` is when the last rumble was, and is kept when the storm stops: a storm that comes straight back still waits its GAP.)
  if (!th.on) { th.on = true; th.next = world.time + FIRST[0] + th.rand() * (FIRST[1] - FIRST[0]); if (th.at != null) th.next = Math.max(th.next, th.at + GAP + 1); }
  if (hush) { if (th.last != null) th.last = null; clear(world); }
  if (world.time >= th.next) {
    th.next = world.time + GAP + 1 + th.rand() * SPREAD;
    th.count++; th.at = world.time;
    if (hush) th.quiet++;
    else {
      th.last = world.time;
      // Each animal flinches a moment after the light, not all on the same beat. One in the air or in the middle
      // of a trick carries on with what it is doing. A bat hanging at its roost only gives a little shudder.
      for (const c of world.chars) { const wait = 0.06 + th.rand() * 0.3; if (!c.airborne && !c.trick) c.startle = { t: -wait, up: false, bare: !!c.hung }; }
    }
  }
  if (hush) return;
  for (const c of world.chars) {
    const s = c.startle; if (!s) continue;
    if (c.trick || c.airborne) { c.startle = null; continue; }   // a trick or a jump has its own ducking and stretching
    s.t += dt;
    if (s.t < 0) continue;
    const deep = c.state === "sleep" ? 0.25 : 0.6, down = s.t < DOWN;   // a sleeper only twitches, and sleeps on
    if (!s.bare) c.duck = (c.duck || 0) + ((down ? deep : 0) - (c.duck || 0)) * (1 - Math.exp(-(down ? 14 : 7) * dt));
    if (!down && !s.up) { s.up = true; if (s.bare) c.squash.v += 1.4; else if (c.state !== "sleep") { c.squash.v += 2.2; c.nod = -0.35; } }   // peek back up, nose to the sky
    if (s.t >= FLINCH) { c.startle = null; if (!s.bare) c.duck = 0; }
  }
}
// The scene is being put straight into its finished pose (it is kept still, or has just appeared): nobody is left half ducked.
export function thunderCalm(world) { if (world.thunder) world.thunder.last = null; clear(world); }
export const startled = (c) => !!(c.startle && c.startle.t >= 0);

// What tests (and the page) can read: how many rumbles so far, how many of them were words only, how bright the
// sky is now (0 to 1), when the last and the next one are, on the engine's clock.
export function thunderInfo(world) {
  const th = world.thunder;
  if (!th) return { on: false, count: 0, quiet: 0, glow: 0, last: null, next: null, gap: GAP };
  return { on: th.on, count: th.count, quiet: th.quiet, glow: th.last == null ? 0 : glowAt(world.time - th.last), last: th.last, next: th.next, gap: GAP };
}

// Called by the page each time it draws: lays the soft brightening over the picture (strongest in the sky, fading
// towards the ground), and says what happened in words the first time in each scene. `hush` is true when the scene
// is kept still or the device asks for less motion: then nothing is drawn, whatever the engine holds.
export function thunderShow(ctx, sc, L, hush, say) {
  const world = sc.world, th = world.thunder; if (!th) return 0;
  // (Not on top of the words a secret spot has just shown.)
  if (th.count > 0 && sc.thunderSaid !== sc.key && !(sc.cmd && sc.t - sc.cmd.at < 3.5)) { sc.thunderSaid = sc.key; if (say) say(th.quiet ? QUIET_WORDS : WORDS); }
  const g = hush ? 0 : thunderInfo(world).glow;
  if (g <= 0.001) return 0;
  const grad = ctx.createLinearGradient(0, 0, 0, L.H), a = GLOW_PEAK * clamp01(g);
  grad.addColorStop(0, `rgba(255,253,240,${a.toFixed(4)})`);
  grad.addColorStop(0.55, `rgba(255,253,240,${(a * 0.6).toFixed(4)})`);
  grad.addColorStop(1, `rgba(255,253,240,${(a * 0.25).toFixed(4)})`);
  ctx.save(); ctx.globalAlpha = 1; ctx.fillStyle = grad; ctx.fillRect(0, 0, L.W, L.H); ctx.restore();
  return a;
}
