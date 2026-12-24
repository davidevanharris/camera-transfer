// "Meet today's animals" (Forecast) and the "Learn more" screen for one animal.
// Every fact comes from the animal's record (js/data/animals.js). External links open only after the grown-up gate (js/gate.js).
import { spriteStyle, restCell, RESTING_WORDS } from "./animals.js";
import { esc } from "./util.js";
import { recordFor, STATUS, CLIMATE_LINES, statusWords } from "./conservation.js";
import { homeName, speciesById } from "./animalcard.js";
import { readAnimalButton } from "./read-it-to-me.js";   // "Read it to me" on Learn more: the common name and the home sentence
import { glossWord } from "./glossary.js";   // tap-a-word glossary: "Endangered" and "Climate" are dotted words

const safeUrl = (u) => (/^https?:\/\//i.test(String(u || "")) ? String(u) : "");
const link = (url, text) => { const u = safeUrl(url); return u ? `<a href="${esc(u)}" target="_blank" rel="noopener">${esc(text)}<span class="sr"> (opens in a new tab after a grown-up check)</span></a>` : esc(text); };

// Status badge: words, plus a row of dots (1 to 5) so colour is never the only signal.
// statusLabel (when the record has one) replaces the usual status name.
export function statusBadge(r) {
  const st = r && STATUS[r.status];
  if (!st) return "";
  const dots = "●".repeat(st.dots) + "○".repeat(5 - st.dots);
  return `<span class="status st-${r.status}${r.statusLabel ? " long" : ""}"><span class="sdots" aria-hidden="true">${dots}</span>${!r.statusLabel && /Endangered/.test(st.name) ? glossWord(st.name, "endangered") : esc(statusWords(r))}</span>`;
}

// ---------------- Forecast: Meet today's animals ----------------
let lastKey = "";
export function renderMeet(list, mood) {
  const box = document.getElementById("meetList");
  if (!box) return;
  const key = list.map((s) => s.id).join() + "|" + mood;
  if (key === lastKey) return;
  lastKey = key;
  box.innerHTML = list.map((s) => {
    const r = recordFor(s.id);
    return `<li class="meetrow"><span class="mthumb" aria-hidden="true" style="${spriteStyle(s, mood)}"></span><div class="mbody">` +
      `<h3 class="mname">${esc(s.common)}<i lang="la">${esc(s.latin)}</i></h3>${statusBadge(r)}` +
      (r.kidSentence ? `<p class="mkid">${esc(r.kidSentence)}</p>` : "") +
      `<p class="mq">${esc(r.homeSentence)}</p>` +
      `<p class="msrc">Source: ${link(r.quoteUrl, r.quoteSource)}</p>` +
      `<button type="button" class="learnbtn" data-learn="${esc(s.id)}" aria-haspopup="dialog" aria-label="Learn more about the ${esc(s.common)}">Learn more</button></div></li>`;
  }).join("");
}
export function resetMeet() { lastKey = ""; }

// ---------------- Learn more ----------------
const ACTIONS = [
  ["🗣️", "Learn this animal's name and tell someone about it."],
  ["💡", "Save energy at home with a grown-up, like turning off lights you aren't using."],
  ["🌳", "Visit a park or nature place near you, and help take care of it."],
];
// Short labels for the six natural drawings (cells 0 to 5). The words under each come from the animal's record.
export const BEHAVIOUR_LABELS = ["Resting", "Moving", "Moving", "Eating", "Its special thing", "Sleeping"];
// The record's behaviour words, without the artist's notes in brackets, with a capital letter.
export function behaviourText(b) {
  const t = String(b || "").replace(/\s*\((?:movement )?frame \d\)/gi, "").trim();
  return t ? t[0].toUpperCase() + t.slice(1) : "";
}

export function learnHTML(s, mood) {
  const r = recordFor(s.id), st = r && STATUS[r.status], cell = restCell(mood);
  const parts = [];
  parts.push(`<div class="ahero"><div class="asprite" role="img" aria-label="Cartoon of ${/^[aeiouʻ]/i.test(s.common) ? "an" : "a"} ${esc(s.common)}, ${esc(RESTING_WORDS[cell])}" style="${spriteStyle(s, cell)}"></div></div>`);
  parts.push(`<p class="aname"><span class="sr">${esc(s.common)}, </span><i lang="la">${esc(s.latin)}</i></p>`);
  parts.push(`<p class="agroup">${esc(homeName(s))}</p>`);
  parts.push(readAnimalButton(s.common, r && r.homeSentence));
  parts.push(`<div class="lstatus">${statusBadge(r)}<p>${esc(st ? st.line : "")}</p>` +
    (safeUrl(r.statusUrl) ? `<p class="small">Status from ${link(r.statusUrl, r.statusAuthority || "the source")}</p>` : "") + `</div>`);
  parts.push(`<section class="lsec" aria-labelledby="h-lmore"><h3 id="h-lmore">About this animal</h3><p>${esc(r.learnMore)}</p>` +
    `<p class="climate"><span aria-hidden="true">🌍 </span><b>${glossWord("Climate", "climate")} change: </b>${esc(CLIMATE_LINES[r.climate] || CLIMATE_LINES.unclear)}</p></section>`);
  if (r.indigenous) parts.push(`<section class="lsec" aria-labelledby="h-people"><h3 id="h-people">People and this animal</h3><p>${esc(r.indigenous)}</p>` +
    (safeUrl(r.indigenousUrl) ? `<p class="small">From ${link(r.indigenousUrl, hostOf(r.indigenousUrl))}</p>` : "") + `</section>`);
  const photos = (r.photos || []).slice(0, 3);
  if (photos.length) parts.push(`<section class="lsec" aria-labelledby="h-photos"><h3 id="h-photos">Real photos</h3><ul class="photos">${photos.map(photoHTML).join("")}</ul></section>`);
  const src = r.sources || [];
  if (src.length) parts.push(`<section class="lsec" aria-labelledby="h-where"><h3 id="h-where">Where this comes from</h3><ul class="srclist">${src.map((x) => `<li>${link(x.url, x.title)}${x.organisation ? `, ${esc(x.organisation)}` : ""}</li>`).join("")}</ul></section>`);
  parts.push(`<section class="todo" aria-labelledby="h-todo"><h3 id="h-todo">What can I do?</h3><ul>${ACTIONS.map(([i, t]) => `<li><span aria-hidden="true">${i}</span>${esc(t)}</li>`).join("")}</ul></section>`);
  const strip = (r.behaviours || []).slice(0, 6).map((b, i) => `<li><span class="bthumb" aria-hidden="true" style="${spriteStyle(s, i)}"></span><span class="blab"><b>${BEHAVIOUR_LABELS[i]}</b>${esc(behaviourText(b))}</span></li>`).join("");
  parts.push(`<section class="lsec" aria-labelledby="h-behave"><h3 id="h-behave">What it does in the wild</h3><ul class="behaviours">${strip}</ul></section>`);
  return `<div class="acard learn">${parts.join("")}</div>`;
}

function hostOf(u) { try { return new URL(u).hostname.replace(/^www\./, ""); } catch (e) { return "the source"; } }

function photoHTML(p) {
  const title = String(p.title || "Photo");
  const credit = `Photo: ${esc(p.author || "unknown")}, ${link(p.licenseUrl, p.license || "license")}`;
  return `<li><figure><div class="pbox"><img src="${esc(p.src)}" alt="${esc(title)}" loading="lazy" decoding="async" width="800" height="600">` +
    `<p class="pfail" hidden>Photo couldn't load</p></div><figcaption>${link(p.page, title)}<br>${credit}</figcaption></figure></li>`;
}

// Call after the screen is in the page: a photo that fails shows a calm message in its box instead.
export function wirePhotos(root) {
  root.querySelectorAll(".pbox img").forEach((img) => {
    const fail = () => { img.hidden = true; const m = img.parentElement.querySelector(".pfail"); if (m) m.hidden = false; img.parentElement.classList.add("failed"); };
    if (img.complete && img.naturalWidth === 0 && img.currentSrc) fail();
    else img.addEventListener("error", fail, { once: true });
  });
}

export function learnSheet(id, mood) {
  const s = speciesById(id);
  if (!s) return null;
  return { title: s.common, body: learnHTML(s, mood), kind: "learn" };
}
