// Hide and seek. Once all four secret spots have been found, tapping the spot the animals are standing by one more
// time starts the game: each group runs to a secret spot inside its own stretch of ground and ducks out of sight.
// Tapping that spot makes them pop up in a puff of petals (the engine's "peek" show). Bats at a roost stay on
// their branch and do not play. Nobody loses: animals that are not found pop up by themselves after a while.
// With the scene kept still, or on a device set to reduce motion, there is no game: the spot works as it always does.
//
// The engine part (seekStart, seekFind, seekUpdate, seekDraw, seekState, seekEnd) has no clock and no chance of its
// own: it runs on the world's fixed steps and takes its one choice from world.rand, so the same taps give the same game.
// The page part (seekTap, seekVeil) chooses the words and hides the buttons and name tags of animals that are out of sight.

export const SEEK_LINES = {
  start: "Hide and seek! The animals run and hide. Tap the secret spots to find them.",
  found: "Peekaboo! Here they are. Someone is still hiding.",
  all: "Peekaboo! You found everyone. Tap this spot again to play once more.",
  empty: "Nobody is hiding here. Try another spot.",
};
export const SEEK_MAX = 45;        // seconds out of sight before an animal pops up by itself
const DOWN = 0.45, UP = 0.15;      // seconds to duck out of sight, and to show again
const POP_AT = 0.72;               // where the "peek" show is joined: the animal is down already, so it pops up 0.18 s later
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

// Who is playing: every animal except a bat that sleeps at a roost.
const plays = (c) => !c.roost;

// Starts a game. spots: the x of each secret spot in scene pixels. avoid: the spot the animals are at now (they
// hide somewhere else when their stretch of ground has another spot). Returns { animal id: spot } (empty: no game).
export function seekStart(world, spots, avoid = -1) {
  const where = {};
  for (const lead of world.chars) {
    if (lead.leader) continue;
    const group = world.chars.filter((c) => (c === lead || c.leader === lead) && plays(c));
    if (!group.length) continue;
    // The spots inside this group's own stretch (low..high); if there is none, the nearest one.
    let inside = spots.map((x, n) => n).filter((n) => spots[n] >= lead.low && spots[n] <= lead.high);
    if (!inside.length) { let best = 0; spots.forEach((x, n) => { if (Math.abs(clamp(x, lead.low, lead.high) - x) < Math.abs(clamp(spots[best], lead.low, lead.high) - spots[best])) best = n; }); inside = [best]; }
    const other = inside.filter((n) => n !== avoid), from = other.length ? other : inside;
    const n = from[Math.min(from.length - 1, Math.floor(world.rand() * from.length))];
    // They set off the way they do for any spot (see World.sendAll): going right, the far end of the group first.
    const last = Math.max(...group.map((c) => c.slot)), right = clamp(spots[n], lead.low, lead.high) > lead.x;
    for (const c of group) {
      const order = right ? last - c.slot : c.slot;
      if (c.state === "sleep") c.setState("rest");
      c.pose = null; c.hideAt = n; c.hideT = 0; c.seekPop = 0; c.gone = c.gone || 0;
      c.goTo(clamp(spots[n], c.low, c.high) + c.spacing * c.slot, "rest", order ? 0.3 * order + c.rand() * 0.25 : c.rand() * 0.15);
      if (c.plan) c.plan.seek = true;
      where[c.id] = n;
    }
  }
  return where;
}

// The child tapped spot n. Everyone hiding there (or still running there) is found. Returns how many were found.
export function seekFind(world, n) {
  let got = 0;
  for (const c of world.chars) {
    if (c.hideAt !== n) continue;
    c.hideAt = null; got++;
    if (c.plan && c.plan.seek) c.plan.trick = "peek";          // caught on the way: it still does its peekaboo when it gets there
    else c.seekPop = 0.02 + 0.15 * (c.slot || 0);              // friends pop up one after another
  }
  return got;
}

// What tests and the page read: null when nobody is hiding, or { hiding: { id: spot }, left: how many }.
export function seekState(world) {
  const hiding = {}; let left = 0;
  for (const c of world.chars) if (c.hideAt != null) { hiding[c.id] = c.hideAt; left++; }
  return left ? { hiding, left } : null;
}

// Stops the game at once and shows everyone (used when the scene is made still or gentle in the middle of a game).
export function seekEnd(world) {
  for (const c of world.chars) if (c.hideAt != null || c.gone || c.seekPop) { c.hideAt = null; c.gone = 0; c.seekPop = 0; c.hidden = false; c.hideT = 0; if (!c.trick) c.duck = 0; }
}

// One fixed step for one animal, called at the start of Character.update.
export function seekUpdate(c, dt) {
  if (c.hideAt == null && !c.gone && !(c.seekPop > 0)) return;
  if (c.hideAt != null) {
    if (c.plan && !c.plan.seek) c.hideAt = null;               // sent somewhere else (another tap): it comes out and goes
    else if (!c.plan && !c.airborne) {
      // At the hiding place: duck right down and stay there, with no wandering off and no shaking dry.
      if (!c.gone && dt > 0) c.world.burst(c, "leaf", 4);       // a little rustle as it goes
      c.gone = Math.min(1, c.gone + dt / DOWN);
      c.duck = Math.min(1, c.gone * 1.6);
      c.wait = Math.max(c.wait || 0, 1); if (c.shakeT < 0) c.shakeT = 0;
      c.restT = 0;                                              // not a quiet moment: it does not walk off for a fallen hat (fetch-the-hat.js)
      if (c.cap && c.gone > 0.5) c.cap = 0;                     // no snow cap floating over an animal that cannot be seen (puddles-snow-caps.js)
      c.hideT = (c.hideT || 0) + dt;
      // Nobody came: peekaboo anyway, the whole group together (so the first one out does not lead the others away unseen).
      if (c.hideT > SEEK_MAX) { const n = c.hideAt, lead = c.leader || c; for (const k of c.world.chars) if ((k.leader || k) === lead && k.hideAt === n && !k.plan) { k.hideAt = null; k.seekPop = 0.02 + 0.15 * (k.slot || 0); } }
    }
    else if (c.plan && c.gone) { c.gone = Math.max(0, c.gone - dt / UP); if (!c.trick) c.duck = c.gone; }   // a new game began before it had stood up: it shows itself as it runs
  }
  if (c.hideAt == null) {
    if (c.seekPop > 0) {
      c.seekPop -= dt;
      if (c.seekPop > 0) { c.wait = Math.max(c.wait || 0, 1); c.hidden = c.gone > 0.97; return; }
      c.seekPop = 0;
      if (!c.plan && c.state !== "sleep") { c.startTrick("peek"); c.trick.t = POP_AT; c.duck = 1; c.wait = Math.max(c.wait || 0, 2.5); }   // it stays for its whole peekaboo
    }
    c.gone = Math.max(0, c.gone - dt / UP);
    if (!c.trick) c.duck = c.gone;                              // no show (it was sent away): it simply stands up
    if (!c.gone) c.hideT = 0;
  }
  c.hidden = c.gone > 0.97;
}

// Draws one animal: fading away as it ducks down, and not at all once it is out of sight.
export function seekDraw(ctx, c) {
  const g = c.gone || 0;
  if (g <= 0) { c.draw(ctx); return; }
  if (g > 0.97) return;
  ctx.save(); ctx.globalAlpha *= clamp((1 - g) / 0.6, 0, 1); c.draw(ctx); ctx.restore();
}

// ---------------------------------------------------------------- the page

// A tap on spot n, asked before the spot does its usual thing. True: hide and seek has dealt with the tap.
// sc: the scene (world, found, cmd, land, layout, t). quiet: the scene is still or gentle. say(line) shows the words.
export function seekTap(sc, n, firstTime, quiet, say) {
  const w = sc.world, on = seekState(w);
  if (quiet) { if (on || w.chars.some((c) => c.gone)) seekEnd(w); return false; }
  if (on) {
    const got = seekFind(w, n), left = seekState(w);
    if (got && !left) sc.cmd = { spot: n, x: sc.land.spots[n].x, at: sc.t, instant: false, seek: "found" };
    say(!got ? SEEK_LINES.empty : left ? SEEK_LINES.found : SEEK_LINES.all);
    return true;
  }
  // The game starts with one more tap on the spot the animals were last sent to, once all four have been found.
  // (Not while a party for the fourth spot is gathering, and not at the night-time nap spot: sleeping friends sleep on.)
  if (firstTime || sc.found.size !== 4 || !sc.cmd || sc.cmd.spot !== n || w.party || (n === 3 && sc.mood === "clearNight")) return false;
  const W = sc.layout.W, where = seekStart(w, sc.land.spots.map((s) => s.x * W), n);
  if (!Object.keys(where).length) return false;
  sc.cmd = { spot: n, x: sc.cmd.x, at: sc.t, instant: false, seek: "start" };
  say(SEEK_LINES.start);
  return true;
}

// An animal that is out of sight has no button to tap and no name tag to give it away.
export function seekVeil(el, tag, hidden) {
  if (typeof document !== "undefined" && !document.getElementById("seekVeil")) {
    const st = document.createElement("style"); st.id = "seekVeil"; st.textContent = "[data-hid]{visibility:hidden!important}";
    document.head.appendChild(st);
  }
  for (const e of [el, tag]) if (e) { if (hidden) e.dataset.hid = "1"; else delete e.dataset.hid; }
}
