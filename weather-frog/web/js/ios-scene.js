// The landscape scene on its own, for the iPhone and iPad app. The app shows this page in a see-through web view
// over its own sky, so the same animation engine runs on every device.
//   The app calls:   WFScene.set({ day, mood, night, speed, calm, style })
//                    WFScene.away(true/false)   the view has left the screen (another tab, a pushed screen) or is back
//   The picture sits at the top of the view; the app leaves about 56 points under it for the name tags, of which the
//   bottom 28 are covered by the forecast sheet.
//   The page tells the app (window.webkit.messageHandlers.wf):
//     { type: "ready" }                          the page has loaded
//     { type: "shown" }                          the day's landscape picture is on screen (or could not be loaded)
//     { type: "animal", id }                     an animal was tapped: show its "Learn more" card
//     { type: "spots", found: [0..3], name }     a hidden spot was tapped; found lists the spots found today
//     { type: "voice", id, file, seconds }       an animal starts to call: the app plays its recording (this page plays no sound itself)
//     { type: "voiceStop" }                      the call was cut short (the scene was calmed or hidden, or sounds were switched off)
//     { type: "error", message, fatal }          a script error (ios-scene.html); fatal: no scene could be shown at all
import { S } from "./state.js";
import { dayPlan } from "./animals.js";
import { setScene, startScene, sendTo, sceneNow, callOut } from "./scene.js";
import { voiceConfig, setVoiceIndex, voiceStop } from "./voice.js";
import { pageStage, stageSetup } from "./stage-page.js";   // quiz rewards: WFScene.stage(...) below
// Animal voices: in the app each recording lies beside this page as snd-<animal id>.m4a, and the app hands over the
// list of recordings (sounds-index.json) with WFScene.sounds(...), because a page opened from a file cannot fetch one.
// The page itself plays nothing: a sound from a web view ignores the silent switch and interrupts music. It tells the
// app which animal is calling, and the app plays the recording (AnimalSoundPlayer in WeatherFrog/Core/AnimalSounds.swift).
// The app goes by the animal's id alone; file and seconds are only there to be read.
voiceConfig({
  url: (id) => "snd-" + String(id).replace(/[^A-Za-z0-9._-]/g, "") + ".m4a", index: null,
  play: (ev) => { post({ type: "voice", id: String(ev.id), file: String(ev.file), seconds: +ev.seconds || 0 }); return true; },
  stop: () => post({ type: "voiceStop" }),
});

const post = (m) => { try { window.webkit.messageHandlers.wf.postMessage(m); } catch (e) { (window.__wfPosted = window.__wfPosted || []).push(m); } };
// Errors go to the app through the reporter in ios-scene.html (rate-limited there); never throws.
const report = (where, err, fatal) => {
  const text = where + ": " + (err && err.message ? err.message : String(err));
  try { if (typeof window.WF_REPORT === "function") window.WF_REPORT(text, !!fatal); } catch (e) { /* nothing more to do */ }
  try { console.error("[scene] " + text); } catch (e) { /* no console */ }
};
let last = null;
let builtW = 0, builtH = 0;   // the view's size when the scene was last built
function show() {
  if (!last) return;
  const { landscape, animals } = dayPlan(last.day);
  setScene({ day: last.day, land: landscape, list: animals, mood: last.mood, night: !!last.night, W: window.innerWidth, H: window.innerHeight, wide: true, fromTop: !last.stage, bottomPad: last.bottomPad, topPad: last.topPad, tagsAbove: !last.stage });   // a quiz strip (stage) shows the ground: the picture sits on the bottom
  builtW = window.innerWidth; builtH = window.innerHeight;   // only once the scene has been built without an error
}
// Builds the scene, and never lets an error escape: a scene that cannot be built keeps the last good one (scene.js).
// Answers false when it failed.
function showSafely(where) {
  try { show(); return true; } catch (err) {
    // Nothing on screen at all, and nothing to fall back on: the app shows its own scene instead.
    report(where, err, !sceneNow());
    return false;
  }
}
// The app's last values, exactly as sent: the same values again do not build the scene again. (The quiz strip sends
// them again with every right or wrong answer, together with WFScene.stage(...).)
let lastKey = null;
// "shown" once the day's picture is on screen; one waiting listener at most, however often the app sends new values.
let waitingShown = false;
function tellShown() {
  const pic = document.getElementById("landPic");
  // Loaded, or already given up on (a picture with an address that is complete but has no size could not be loaded).
  if (!pic || (pic.complete && (pic.naturalWidth || pic.getAttribute("src")))) { post({ type: "shown" }); return; }
  if (waitingShown) return;
  waitingShown = true;
  const done = () => {
    pic.removeEventListener("load", done); pic.removeEventListener("error", done);
    if (!waitingShown) return;
    waitingShown = false; post({ type: "shown" });
  };
  pic.addEventListener("load", done); pic.addEventListener("error", done);
}
window.WFScene = {
  set(o) {
    if (!o || typeof o !== "object") return;
    S.tab = "forecast"; S.calm = !!o.calm; S.speed = typeof o.speed === "number" && o.speed > 0 ? o.speed : 1;
    S.embedded = true;
    S.sounds = o.sounds !== false;   // the app's "Animal sounds" switch; on unless the app says off
    if (!S.sounds) voiceStop();      // switched off in the middle of a call: quiet at once
    S.art = typeof o.style === "string" ? o.style : "storybook";
    last = { day: o.day, mood: o.mood || "sunny", night: o.night, bottomPad: typeof o.bottomPad === "number" ? o.bottomPad : 28, stage: !!o.stage, topPad: typeof o.topPad === "number" && o.topPad > 0 ? o.topPad : 0 };
    let key = null;
    try { key = JSON.stringify(o); } catch (e) { key = null; }
    const same = key != null && key === lastKey && !!sceneNow();
    let ok = true;
    if (!same) {
      try { if (last.stage) stageSetup(); } catch (err) { report("stage", err); }   // the short strip above a language quiz: no secret spots (stage-page.js)
      ok = showSafely("set");
      lastKey = ok ? key : null;
    }
    try { startScene(); } catch (err) { report("start", err); }
    if (!ok && !sceneNow()) return;   // nothing to show: the app has been told (fatal) and shows its own scene
    tellShown();
    const sc = sceneNow(); if (sc && !same) post({ type: "spots", found: [...sc.found].sort(), name: "" });
  },
  // Animal voices (voice.js). The app calls WFScene.sounds(index) once with the contents of sounds-index.json, and
  // WFScene.set({ ..., sounds: false }) when "Animal sounds" is switched off. WFScene.callOut(id or place in the cast)
  // makes one of today's animals call (for the language quizzes); it answers false when that animal cannot just now.
  sounds(index) { try { setVoiceIndex(index); } catch (err) { report("sounds", err); } },
  callOut(who) { try { return callOut(who); } catch (err) { report("callOut", err); return false; } },
  // The app's view has left the screen (or come back). Off screen the scene's clock stops (scene.js), so nothing
  // is worked out or drawn for nobody, and a call that was going on stops.
  away(on) {
    window.WF_AWAY = !!on;
    if (on) { try { voiceStop(); } catch (err) { report("away", err); } }
  },
};
// Turning the device sends a run of resize events: build the scene once when they stop. (A plain timer, since some
// web views stop giving animation frames.)
let resizeTimer = 0;
window.addEventListener("resize", () => { clearTimeout(resizeTimer); resizeTimer = setTimeout(() => {
  if (sceneNow() && window.innerWidth === builtW && window.innerHeight === builtH) return;   // the same size again: nothing to build
  if (showSafely("resize")) tellShown();
}, 60); });
document.addEventListener("click", (e) => {
  const target = e.target && e.target.closest ? e.target : null;
  if (!target) return;
  const spot = target.closest(".spot"), animal = target.closest(".critter, .tag");
  if (spot) {
    const n = +spot.dataset.spot;
    try { sendTo(n, e.detail > 0 ? e.clientX : null); } catch (err) { report("spot", err); }
    const sc = sceneNow();
    if (sc) post({ type: "spots", found: [...sc.found].sort(), name: (sc.land.spots[n] && sc.land.spots[n].name) || "" });
  }
  // A tap on an animal makes it react (scene.js pokes it); its name tag opens "Learn more". When the scene is kept
  // still the animal cannot react, so the tap opens "Learn more" instead of doing nothing.
  else if (animal && (animal.classList.contains("tag") || S.calm || S.speed <= 0)) {
    const id = animal.dataset.id || animal.dataset.card;
    if (id) post({ type: "animal", id });
  }
});
// Language quizzes: the app tells the strip what happened (a right answer, a wrong one, the end of a set); see stage-page.js.
window.WFScene.stage = (o) => {
  try { return pageStage(o, sceneNow(), { still: S.calm || S.speed <= 0, reduced: !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) }); }
  catch (err) { report("stage", err); return null; }
};
post({ type: "ready" });
