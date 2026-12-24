// The four-spot celebration: when the fourth secret spot is found for the first time that day, every animal
// jumps in turn with a shower of stars and petals, and the caption says all four were found.
// With the scene kept still, or on a device set to reduce motion, there are only the words.
// Nothing here looks at the clock or draws: scene.js chooses the words, critters.js runs the jumps (fixed step).

export const PARTY = "party";
export const ALL_FOUND_LINE = "You found all four secret spots!";
export const PARTY_LINE = `${ALL_FOUND_LINE} The animals jump for joy.`;
export const PARTY_GAP = 0.6;      // seconds between one animal's first jump and the next animal's
export const PARTY_BEATS = [0.05, 0.8];   // each animal jumps twice
const PARTY_WAIT = 40;             // the slowest climbers get this long to arrive before the party starts anyway

// Is this tap the one that finds the last of the four spots? (found already holds the spot that was just tapped.)
export const isLastSpot = (firstTime, found) => !!firstTime && found.size === 4;

// The show for this tap. The party takes the place of the spot's own show, except when the animals are about to
// nap (the last spot at night) or the scene is quiet (still or gentle): then nothing new moves.
export function celebrationTrick(all, quiet, then, trick) { return all && !quiet && then !== "sleep" ? PARTY : trick; }

// The caption for this tap. line is what would be said on any other visit to the spot.
export function celebrationLine(all, trick, line) { return !all ? line : trick === PARTY ? PARTY_LINE : `${ALL_FOUND_LINE} ${line}`; }

// World.sendAll calls this with the trick it was given. A party is run by the world (so the animals take turns),
// not by each animal as it arrives: the answer is the trick the animals should carry on their trip.
export function planParty(world, instant, trick) {
  world.party = trick === PARTY && !instant ? { t: 0, i: 0, go: false, here: new Set() } : null;
  return trick === PARTY ? null : trick;
}

// One fixed step of the party. First everyone gathers at the spot (an animal that has arrived waits there for
// its friends); then, one after another in the order they stand in the list, each animal does the party trick.
export function stepParty(world, dt) {
  const p = world.party; if (!p) return;
  p.t += dt;
  if (!p.go) {
    for (const c of world.chars) if (!c.plan || p.here.has(c)) { p.here.add(c); c.wait = Math.max(c.wait || 0, 1.5); }
    if (p.here.size < world.chars.length && p.t < PARTY_WAIT) return;
    p.go = true; p.t = 0;
    // Nobody wanders off before the last friend has had its turn.
    for (const c of world.chars) c.wait = Math.max(c.wait || 0, world.chars.length * PARTY_GAP + 3);
  }
  while (p.i < world.chars.length && p.t >= p.i * PARTY_GAP) {
    const c = world.chars[p.i++];
    if (c.state === "sleep") continue;            // let a sleeping friend sleep
    c.plan = null; c.wait = Math.max(c.wait || 0, 3); c.startTrick(PARTY);
  }
  if (p.i >= world.chars.length) world.party = null;
}

// The party trick itself, called from Character.runTrick: two happy jumps, stars and petals flying each time.
// Birds, bats and snakes do not jump: they bob, with the same shower. beat is runTrick's own beat counter.
export function partyBeat(c, beat, jumps) {
  if (!beat(PARTY_BEATS)) return;
  c.squash.v = 4; if (jumps) c.jump(0.8); else c.nod = -0.6;
  c.world.burst(c, "star", 7); c.world.burst(c, "petal", 7);
}
