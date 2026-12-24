// Follow my finger: drag sideways along the ground and the animals trail after the finger like a parade.
// The drag has to begin on the ground (the secret-spot layer) and be clearly sideways, so sliding up or down still
// scrolls the page. It never counts a secret spot as found, and it is off while the scene is kept still.
// scene.js wires it once (see wireFollow); the iPhone app runs the same page, so it works there too.
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

export const FOLLOW_LINE = "The animals are following you.";
// How far the finger must go sideways before the parade begins, and how far up or down ends the try (pixels).
export const FOLLOW_START = 16, FOLLOW_GIVE_UP = 10;

// What tests read through window.__wfScene().follow: x is 0 to 1 across the scene.
const st = { active: false, x: null, sends: 0, drags: 0 };
export const followInfo = () => ({ ...st });

// Sideways enough to be a parade, up-and-down enough to be a scroll, or not yet clear.
export function dragKind(dx, dy) {
  const ax = Math.abs(dx), ay = Math.abs(dy);
  if (ay > FOLLOW_GIVE_UP && ay >= ax) return "scroll";
  if (ax >= FOLLOW_START && ax > ay * 2) return "follow";
  return "wait";
}

// Everyone heads for the place (pixels across the scene), each on its own stretch of ground, and rests when it gets
// there. Unlike a secret spot there is no show at the end. The nearest animal sets off first and the rest fall in
// behind, a moment apart. An animal already on its way simply changes course, so the parade keeps moving.
export function paradeTo(world, x) {
  world.poi = { x, t: world.time };   // they look where the finger is
  const order = [...world.chars].sort((a, b) => Math.abs(a.x - x) - Math.abs(b.x - x) || a.slot - b.slot);
  order.forEach((c, rank) => {
    const off = c.spacing * c.slot, tx = clamp(x, c.low, c.high) + off, p = c.plan;
    if (p && p.follow) {
      p.x = tx;
      if (p.started) { p.back = false; p.foot = null; p.side = 0; }   // a bat on its way home turns back; a bird decides again whether to walk or fly
    } else {
      if (c.state === "sleep") c.setState("rest");
      c.pose = null;
      c.goTo(tx, "rest", Math.min(0.9, 0.16 * rank));
      c.plan.follow = true;
    }
    if (c.flyer && c.airborne) c.trip = Math.max(c.trip || 1, Math.abs(tx - c.x));   // the flight path is measured over the longer trip
  });
}

// now(): the scene showing (or null). still(): true while the scene is kept still. redraw(): draw at once.
// say(text): the short caption over the picture.
export function wireFollow({ now, still, redraw, say }) {
  if (typeof window === "undefined" || typeof document === "undefined") return;
  let drag = null, swallow = false, swallowTimer = 0;
  const layer = document.getElementById("spots");
  if (layer) layer.style.touchAction = "pan-y";   // up and down stays the page's; sideways is ours

  const send = (clientX) => {
    const sc = now(); if (!sc || !sc.canvas || !sc.layout || still()) return;
    const box = sc.canvas.getBoundingClientRect(), px = clamp(clientX - box.left, 0, sc.layout.W);
    paradeTo(sc.world, px);
    st.x = px / sc.layout.W; st.sends++;
    drag.sentX = clientX;
    redraw();
  };
  const end = () => { drag = null; st.active = false; };

  document.addEventListener("pointerdown", (e) => {
    const t = e.target;
    if (!e.isPrimary || (e.pointerType === "mouse" && e.button !== 0) || !(t && t.closest && t.closest("#spots .spot"))) { end(); return; }
    drag = { id: e.pointerId, x0: e.clientX, y0: e.clientY, on: false, sentX: e.clientX };
    st.active = false;
  }, true);

  window.addEventListener("pointermove", (e) => {
    if (!drag || e.pointerId !== drag.id) return;
    if (!drag.on) {
      if (still() || !now()) { end(); return; }   // kept still: nothing new starts moving
      const kind = dragKind(e.clientX - drag.x0, e.clientY - drag.y0);
      if (kind === "scroll") { end(); return; }
      if (kind !== "follow") return;
      drag.on = true; st.active = true; st.drags++;
      say(FOLLOW_LINE);
      send(e.clientX);
      return;
    }
    if (still()) { end(); return; }
    // Not on every tiny move: only when the finger has gone a real step further along.
    const sc = now(), stepPx = Math.max(10, ((sc && sc.layout && sc.layout.W) || 400) * 0.03);
    if (Math.abs(e.clientX - drag.sentX) >= stepPx) send(e.clientX);
  }, true);

  window.addEventListener("pointerup", (e) => {
    if (!drag || e.pointerId !== drag.id) return;
    const was = drag.on;
    if (was) {
      if (!still() && e.clientX !== drag.sentX) send(e.clientX);   // they finish where the finger left the ground
      // The drag was a parade: it is not a tap on a secret spot, and not a swipe to another place.
      e.stopPropagation();
      swallow = true; clearTimeout(swallowTimer); swallowTimer = setTimeout(() => { swallow = false; }, 350);
    }
    end();
  }, true);
  window.addEventListener("pointercancel", (e) => { if (drag && e.pointerId === drag.id) end(); }, true);   // the page took the touch to scroll

  // The click that a browser makes at the end of a drag must not reach the secret spot under the finger.
  window.addEventListener("click", (e) => {
    if (!swallow) return;
    swallow = false; clearTimeout(swallowTimer);
    e.stopImmediatePropagation(); e.preventDefault();
  }, true);
}
