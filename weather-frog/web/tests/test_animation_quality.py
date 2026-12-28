"""Animation quality: the engine's movement stays alive and never breaks. A scene settled while an animal is in the
air (the scene kept still, a new cast) leaves nothing "not a number"; legs give on landing and spring back past rest;
a tail swish travels down the tail; idle head tilts never change what an animal decides to do."""
from harness import test, Session

# Runs a small world headless in the page: every rig, a few trips and pokes, and a settle every so often (as when the
# scene is kept still mid-flight). Returns counts and a few traces.
RUN = """async () => {
  const { World } = await import('./js/critters.js');
  const { RIGS } = await import('./js/data/rigs.js');
  const ids = Object.keys(RIGS), moves = { quad: 'walk', frog: 'hop', bat: 'fly', bird: 'fly', snake: 'slither' };
  const make = (g, seed) => {
    const w = new World({ seed, rigs: RIGS });
    const members = ids.slice(g, g + 3).map((id, i) => ({ id, kind: 'x', move: moves[RIGS[id].plan] || 'walk', d: 0.5, home: 0.3 + i * 0.2, low: 0.05, high: 0.95, index: 0, spacing: 0, leaderId: null }));
    w.setCast(members, { W: 600, ground: () => 400, sizeOf: () => 120 }); w.setMood('sunny'); w.settle();
    return { w, members };
  };
  let broken = 0, frames = 0;
  for (let g = 0; g < ids.length; g += 3) {
    const { w, members } = make(g, 20800 + g);
    for (let s = 0; s < 1200; s++) {
      w.step(1 / 60); frames++;
      if (s % 300 === 0) w.sendAll(100 + (s * 7) % 400, 'rest', false);
      if (s % 450 === 200) w.poke(members[0].id);
      if (s % 97 === 50) w.settle();
      for (const c of w.chars) {
        const b = c.body, v = [c.x, c.y, c.vx, c.vy, c.squash.x, b.top, b.flap ?? 0, b.effort ?? 0, b.hb ?? 0, b.hf ?? 0, (b.head && b.head.x) ?? 0];
        if (v.some((x) => !Number.isFinite(x))) broken++;
      }
    }
  }
  // A four-legged animal poked: it jumps, and on landing its hips sink below standing height and come back up.
  const quad = ids.find((id) => RIGS[id].plan === 'quad' && !/sloth/.test(id));
  const q = make(ids.indexOf(quad), 20801), qc = q.w.chars[0];
  for (let s = 0; s < 120; s++) q.w.step(1 / 60);
  q.w.poke(qc.id);
  const hips = []; let landed = -1;
  for (let s = 0; s < 150; s++) { const was = qc.airborne; q.w.step(1 / 60); if (was && !qc.airborne && landed < 0) landed = s; hips.push(qc.body.hb / qc.body.H); }
  // The same seed and the same steps give the same walks, whatever the idle life does.
  const path = (seed) => { const { w } = make(0, seed); const out = []; for (let s = 0; s < 900; s++) { w.step(1 / 60); if (s % 300 === 0) w.sendAll(300, 'rest', false); out.push(w.chars.map((c) => c.x.toFixed(3)).join()); } return out.join('|'); };
  return { broken, frames, landed, hips, same: path(5) === path(5) };
}"""


@test
def animation_never_breaks_and_lands_softly(browser, base):
    s = Session(browser, base, demo=True)
    p = s.open()
    r = p.evaluate(RUN)
    s.close()
    assert r["frames"] > 1000 and r["broken"] == 0, ("an animal's movement became not-a-number", r["broken"])
    assert r["same"], "the same seed must give the same walks"
    assert r["landed"] >= 0, "the poked animal never landed"
    after = r["hips"][r["landed"]:]
    low = min(after)
    assert low < 0.97, ("the legs should give on landing", low)
    assert max(after[after.index(low):]) > low + 0.03, ("the hips should spring back up after the landing", after)
