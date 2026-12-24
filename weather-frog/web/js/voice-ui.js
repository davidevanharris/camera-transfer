// Animal sounds in Settings: the "Animal sounds" switch (on by default, kept as "wf-animal-sounds") and the list of
// who recorded each call. The voices themselves are in voice.js; the scene reads S.sounds each time a call starts.
// Draws itself into <div id="voiceSetting"> and <div id="voiceCredits"> when this file loads (as speak.js does).
import { S, persist } from "./state.js";
import { esc } from "./util.js";
import { animalById } from "./animals.js";
import { loadVoiceIndex, voiceCreditLines, voiceStop } from "./voice.js";

const nameOf = (id) => { const a = animalById(id); return a ? a.common : id; };

export function mountVoiceSetting(box) {
  if (!box || box.dataset.voiceMounted) return;
  box.dataset.voiceMounted = "1";
  box.innerHTML =
    `<div class="grouphead" id="gh-sounds">Sounds</div>` +
    `<div class="group" role="group" aria-labelledby="gh-sounds"><label class="row"><span class="grow">Animal sounds<small>Real recordings of the animals. Tap an animal to hear it call.</small></span>` +
    `<input type="checkbox" id="animalSounds" class="switch" role="switch"></label></div>` +
    `<p class="groupfoot">Some animals have no recording yet. They open their mouths and make no sound.</p>`;
  const sw = box.querySelector("#animalSounds");
  sw.checked = S.sounds !== false;
  sw.addEventListener("change", () => {
    S.sounds = sw.checked; persist();
    if (!S.sounds) voiceStop();   // switched off in the middle of a call: quiet at once
  });
}

// The credits: one plain line per recording, no links. Empty (and out of the way) when there are no recordings.
export function renderVoiceCredits(box, index) {
  if (!box) return;
  const lines = voiceCreditLines(index, nameOf);
  if (!lines.length) { box.innerHTML = ""; return; }
  const none = index && Array.isArray(index.none) ? index.none.map(nameOf).filter(Boolean) : [];
  box.innerHTML =
    `<div class="grouphead" id="gh-soundcredits">Animal sounds</div>` +
    `<div class="group" role="group" aria-labelledby="gh-soundcredits"><div class="row col prose" id="voiceCreditList">${lines.map((l) => `<p data-sound="${esc(l.id)}">${esc(l.text)}</p>`).join("")}</div></div>` +
    `<p class="groupfoot">These are real recordings, shared by the people named. "A close relative" means a recording of a similar animal, because none was found of this one.` +
    `${none.length ? ` No recording yet: ${esc(none.join(", "))}.` : ""}</p>`;
}

export function mountVoiceCredits(box) {
  if (!box || box.dataset.voiceMounted) return;
  box.dataset.voiceMounted = "1";
  // The list is fetched the first time Settings is looked at, not when the app starts.
  let asked = false;
  const fill = () => { if (asked) return; asked = true; loadVoiceIndex().then((index) => renderVoiceCredits(box, index)); };
  if (typeof IntersectionObserver === "function") {
    const io = new IntersectionObserver((seen) => { if (seen.some((s) => s.isIntersecting)) { io.disconnect(); fill(); } });
    io.observe(box);
  }
  document.addEventListener("click", (e) => { if (e.target && e.target.closest && e.target.closest("#openSettings")) fill(); });
}

if (typeof document !== "undefined") {
  const place = () => { mountVoiceSetting(document.getElementById("voiceSetting")); mountVoiceCredits(document.getElementById("voiceCredits")); };
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", place); else place();
}
