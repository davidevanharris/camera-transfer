// Quiz rewards, the page's small part: a sparkle on a name tag, a row of stars for when nothing may move, and the
// calls the iPhone app makes to its scene page (WFScene.stage in ios-scene.js). The moving is done by the engine
// (stage-tricks.js). Styles are written here in full, so they work in the app's scene page, which has no style sheet.
import { stageCheer, stageLook, stageFinish, stageInfo, stageWatch } from "./stage-tricks.js";

const STAR = "M20 3l5.2 10.6 11.7 1.7-8.5 8.2 2 11.6L20 29.6 9.6 35.1l2-11.6-8.5-8.2 11.7-1.7z";

/** A row of n stars (1 to 5), drawn here, that does not move. */
export function starsEl(n) {
  const count = Math.max(1, Math.min(5, Math.floor(Number(n) || 1)));
  const el = document.createElement("div");
  el.className = "wf-stage-stars"; el.dataset.stars = String(count);
  el.setAttribute("role", "img"); el.setAttribute("aria-label", count === 1 ? "1 star" : `${count} stars`);
  el.style.cssText = "position:absolute;left:0;right:0;top:8px;display:flex;justify-content:center;gap:6px;pointer-events:none;z-index:8";
  el.innerHTML = Array.from({ length: count }, () =>
    `<svg viewBox="0 0 40 40" width="34" height="34" aria-hidden="true"><path d="${STAR}" fill="#ffd84d" stroke="#7a5a00" stroke-width="2" stroke-linejoin="round"/></svg>`).join("");
  return el;
}
/** Shows the row of stars in host (replacing an older row), or takes it away when n is 0. */
export function showStars(host, n) {
  if (!host) return 0;
  const old = host.querySelector(":scope > .wf-stage-stars"); if (old) old.remove();
  if (!(n > 0)) return 0;
  const el = starsEl(n); host.appendChild(el);
  return Number(el.dataset.stars);
}
/** A sparkle over a name tag for a moment (not shown when nothing may move). */
export function sparkleOn(tag) {
  if (!tag || !tag.isConnected) return false;
  const sp = document.createElement("span");
  sp.className = "wf-stage-sparkle"; sp.setAttribute("aria-hidden", "true");
  sp.style.cssText = "position:absolute;left:50%;top:-20px;width:30px;height:30px;margin-left:-15px;pointer-events:none;z-index:9";
  sp.innerHTML = '<svg viewBox="0 0 40 40" width="30" height="30"><path d="M20 2 L24 16 L38 20 L24 24 L20 38 L16 24 L2 20 L16 16Z" fill="#fff6b0" stroke="#7a5a00" stroke-width="1.5"/><circle cx="33" cy="8" r="3" fill="#fff6b0"/><circle cx="7" cy="31" r="2.4" fill="#fff6b0"/></svg>';
  tag.appendChild(sp);
  try { sp.animate([{ transform: "scale(.2) rotate(0deg)", opacity: 0 }, { transform: "scale(1.15) rotate(25deg)", opacity: 1, offset: 0.3 }, { transform: "scale(.9) rotate(60deg)", opacity: 0 }], { duration: 1200, easing: "ease-out" }); } catch (e) { /* no animation here: it just shows */ }
  setTimeout(() => sp.remove(), 1200);
  return true;
}
/** Asks the cheered animal to call (animal voices, voice.js), when this world can. Never throws. */
export function stageCall(world, id, gentle) {
  try { return typeof world.callOut === "function" ? !!world.callOut(id, { why: "ask", amount: gentle ? 0.3 : 1 }) : false; } catch (e) { return false; }
}

// ---------------- the iPhone app's scene page ----------------
// The app shows the scene page a second time, as a short strip above a quiz, and tells it what happened:
//   WFScene.stage({ seq, act: "cheer", level, streak, motion })   a right answer (motion: "full" | "gentle" | "still")
//   WFScene.stage({ seq, act: "look", x })                        a wrong answer; x is 0..1 across the strip, or null
//   WFScene.stage({ seq, act: "finish", motion })                 the end of a set of rounds
//   WFScene.stage({ seq, act: "reset" })                          a new game: the stars go
// seq counts up; a call with a seq already seen does nothing, so the app may send the same line again.
let lastSeq = -1, page = { stars: 0, sparkles: 0, calls: 0, motion: "full" };
/** Called once when the page is told it is a quiz strip: the secret spots are not part of a quiz. */
export function stageSetup() {
  const spots = document.getElementById("spots"); if (spots) spots.hidden = true;
}
export function pageStage(o, sc, { still = false, reduced = false } = {}) {
  if (!sc || !sc.world) return null;
  const w = sc.world, seq = Number(o && o.seq);
  stageWatch(w);
  const report = () => ({ ...stageInfo(w), ...page, seq: lastSeq });
  if (!o || !(seq > lastSeq)) return report();
  lastSeq = seq;
  const motion = still || reduced || o.motion === "still" ? "still" : o.motion === "gentle" ? "gentle" : "full";
  const land = document.getElementById("land");
  page.motion = motion;
  if (o.act === "cheer" || o.act === "finish") {
    const kind = o.act === "finish" ? stageFinish(w, { motion }) : stageCheer(w, o.level, { motion, streak: o.streak });
    const info = stageInfo(w);
    page.stars = showStars(land, kind === "stars" ? Math.min(5, info.level || 1) : 0);
    if (kind === "hop" && info.hero && sparkleOn(document.querySelector(`#tags .tag[data-card="${info.hero}"]`))) page.sparkles++;
    if (kind && kind !== "stars" && info.level >= 3 && info.hero && stageCall(w, info.hero, motion === "gentle")) page.calls++;
  } else if (o.act === "look") {
    stageLook(w, typeof o.x === "number" && isFinite(o.x) ? o.x * sc.layout.W : null, { motion });
    page.stars = showStars(land, 0);
  } else if (o.act === "reset") {
    page.stars = showStars(land, 0);
  }
  return report();
}
