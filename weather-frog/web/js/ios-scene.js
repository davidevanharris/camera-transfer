// The landscape scene on its own, for the iPhone and iPad app. The app shows this page in a see-through web view
// over its own sky, so the same animation engine runs on every device.
//   The app calls:   WFScene.set({ day, mood, night, speed, calm, style })
//   The picture sits at the top of the view; the app leaves about 56 points under it for the name tags, of which the
//   bottom 28 are covered by the forecast sheet.
//   The page tells the app (window.webkit.messageHandlers.wf):
//     { type: "ready" }                          the page has loaded
//     { type: "shown" }                          the day's landscape picture is on screen (or could not be loaded)
//     { type: "animal", id }                     an animal was tapped: show its "Learn more" card
//     { type: "spots", found: [0..3], name }     a hidden spot was tapped; found lists the spots found today
import { S } from "./state.js";
import { dayPlan } from "./animals.js";
import { setScene, startScene, sendTo, sceneNow } from "./scene.js";

const post = (m) => { try { window.webkit.messageHandlers.wf.postMessage(m); } catch (e) { (window.__wfPosted = window.__wfPosted || []).push(m); } };
let last = null;
function show() {
  if (!last) return;
  const { landscape, animals } = dayPlan(last.day);
  setScene({ day: last.day, land: landscape, list: animals, mood: last.mood, night: !!last.night, W: window.innerWidth, H: window.innerHeight, wide: true, fromTop: true, bottomPad: last.bottomPad, tagsAbove: true });
}
window.WFScene = {
  set(o) {
    S.tab = "forecast"; S.calm = !!o.calm; S.speed = typeof o.speed === "number" && o.speed > 0 ? o.speed : 1;
    S.embedded = true;
    S.art = typeof o.style === "string" ? o.style : "storybook";
    last = { day: o.day, mood: o.mood || "sunny", night: o.night, bottomPad: typeof o.bottomPad === "number" ? o.bottomPad : 28 };
    show(); startScene();
    const pic = document.getElementById("landPic"), told = () => post({ type: "shown" });
    if (!pic || (pic.complete && pic.naturalWidth)) told();
    else { pic.addEventListener("load", told, { once: true }); pic.addEventListener("error", told, { once: true }); }
    const sc = sceneNow(); if (sc) post({ type: "spots", found: [...sc.found].sort(), name: "" });
  },
};
// Turning the device sends a run of resize events: build the scene once when they stop. (A plain timer, since some
// web views stop giving animation frames.)
let resizeTimer = 0;
window.addEventListener("resize", () => { clearTimeout(resizeTimer); resizeTimer = setTimeout(show, 60); });
document.addEventListener("click", (e) => {
  const spot = e.target.closest(".spot"), animal = e.target.closest(".critter, .tag");
  if (spot) { sendTo(+spot.dataset.spot, e.detail > 0 ? e.clientX : null); const sc = sceneNow(); post({ type: "spots", found: [...sc.found].sort(), name: sc.land.spots[+spot.dataset.spot].name }); }
  // A tap on an animal makes it react (scene.js pokes it); its name tag opens "Learn more". When the scene is kept
  // still the animal cannot react, so the tap opens "Learn more" instead of doing nothing.
  else if (animal && (animal.classList.contains("tag") || S.calm || S.speed <= 0)) post({ type: "animal", id: animal.dataset.id || animal.dataset.card });
});
post({ type: "ready" });
