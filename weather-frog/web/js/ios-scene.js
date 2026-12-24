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
//     { type: "voice", id, file, seconds }       an animal starts to call: the app plays its recording (this page plays no sound itself)
//     { type: "voiceStop" }                      the call was cut short (the scene was calmed or hidden, or sounds were switched off)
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
let last = null;
function show() {
  if (!last) return;
  const { landscape, animals } = dayPlan(last.day);
  setScene({ day: last.day, land: landscape, list: animals, mood: last.mood, night: !!last.night, W: window.innerWidth, H: window.innerHeight, wide: true, fromTop: !last.stage, bottomPad: last.bottomPad, topPad: last.topPad, tagsAbove: !last.stage });   // a quiz strip (stage) shows the ground: the picture sits on the bottom
}
window.WFScene = {
  set(o) {
    S.tab = "forecast"; S.calm = !!o.calm; S.speed = typeof o.speed === "number" && o.speed > 0 ? o.speed : 1;
    S.embedded = true;
    S.sounds = o.sounds !== false;   // the app's "Animal sounds" switch; on unless the app says off
    if (!S.sounds) voiceStop();      // switched off in the middle of a call: quiet at once
    S.art = typeof o.style === "string" ? o.style : "storybook";
    last = { day: o.day, mood: o.mood || "sunny", night: o.night, bottomPad: typeof o.bottomPad === "number" ? o.bottomPad : 28, stage: !!o.stage, topPad: typeof o.topPad === "number" && o.topPad > 0 ? o.topPad : 0 };
    if (last.stage) stageSetup();   // the short strip above a language quiz: no secret spots (stage-page.js)
    show(); startScene();
    const pic = document.getElementById("landPic"), told = () => post({ type: "shown" });
    if (!pic || (pic.complete && pic.naturalWidth)) told();
    else { pic.addEventListener("load", told, { once: true }); pic.addEventListener("error", told, { once: true }); }
    const sc = sceneNow(); if (sc) post({ type: "spots", found: [...sc.found].sort(), name: "" });
  },
  // Animal voices (voice.js). The app calls WFScene.sounds(index) once with the contents of sounds-index.json, and
  // WFScene.set({ ..., sounds: false }) when "Animal sounds" is switched off. WFScene.callOut(id or place in the cast)
  // makes one of today's animals call (for the language quizzes); it answers false when that animal cannot just now.
  sounds(index) { setVoiceIndex(index); },
  callOut(who) { return callOut(who); },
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
// Language quizzes: the app tells the strip what happened (a right answer, a wrong one, the end of a set); see stage-page.js.
window.WFScene.stage = (o) => pageStage(o, sceneNow(), { still: S.calm || S.speed <= 0, reduced: !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) });
post({ type: "ready" });
