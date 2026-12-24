// Language Animals "plus": the list of games and the tiles for them on the Language Animals screen.
//
// Each game is one file in this folder that default-exports
//   { id, title, icon, order, available(ctx) -> boolean, mount(el, ctx) -> unmount function, makeRound?(ctx, key) -> round | null }
// Every file is loaded on its own, the first time the Language Animals screen is opened. A file that is missing,
// broken or the wrong shape is simply not shown; the others still work, and so does the rest of the app (this
// file is its own <script type="module"> in index.html, so nothing here can stop the forecast).
import * as store from "./store.js";
import { buildContext } from "./context.js";

// The game files that are REALLY in this folder, and nothing else: every name here is asked for, and asking for a
// file that is not there puts a "404" error in the browser console. When you add a game file, add its name here;
// tests/test_langplus_store.py (langplus_lists_name_only_files_on_disk) compares this list with the folder.
// Still to come, in the order of the work orders: ears, reporter, chat, sounds, chant, placement, grownup.
// The tiles are sorted by each game's own `order`, so the order of this list does not matter.
export const FEATURE_FILES = ["hop", "listentap", "garden", "sayit", "build", "story", "frogsays", "gap", "ears", "reporter", "chat", "sounds", "chant", "placement", "grownup", "spell", "units"];

const loaded = []; // { file, feature }
let loading = null;

function usable(f) {
  return !!f && typeof f === "object" && typeof f.id === "string" && f.id && typeof f.mount === "function";
}
/** loadFeatures() -> Promise<feature[]>: every game file that loads and has the right shape, sorted by `order`. Asked once. */
export function loadFeatures() {
  if (!loading) {
    // Tests may name the only files to try (window.__wfLangPlusOnly = ["hop"]), so a file that is not written yet is not asked for.
    const only = typeof window !== "undefined" && Array.isArray(window.__wfLangPlusOnly) ? window.__wfLangPlusOnly : null;
    loading = Promise.all(FEATURE_FILES.filter((f) => !only || only.includes(f)).map((file) => import(`./${file}.js`).then((m) => (usable(m && m.default) ? { file, feature: m.default } : null)).catch(() => null)))
      .then((list) => {
        for (const x of list) if (x && !loaded.some((y) => y.feature.id === x.feature.id)) loaded.push(x);
        loaded.sort((a, b) => (Number(a.feature.order) || 99) - (Number(b.feature.order) || 99));
        return features();
      });
  }
  return loading;
}
/** For tests and for games made elsewhere: add a game by hand. Returns a function that takes it out again. */
export function register(feature, file = null) {
  if (!usable(feature)) return () => {};
  const entry = { file: file || feature.id, feature };
  const old = loaded.findIndex((x) => x.feature.id === feature.id);
  if (old >= 0) loaded.splice(old, 1, entry); else loaded.push(entry);
  loaded.sort((a, b) => (Number(a.feature.order) || 99) - (Number(b.feature.order) || 99));
  return () => { const i = loaded.indexOf(entry); if (i >= 0) loaded.splice(i, 1); };
}
/** The games loaded so far, in order. */
export const features = () => loaded.map((x) => x.feature);
/** One game by its id or its file name ("gap"), or null. */
export function feature(idOrFile) {
  const hit = loaded.find((x) => x.feature.id === idOrFile) || loaded.find((x) => x.file === idOrFile);
  return hit ? hit.feature : null;
}
/** The games that can be played with this context (a game that throws counts as not available). */
export function available(ctx) {
  return features().filter((f) => { try { return typeof f.available !== "function" || f.available(ctx) === true; } catch (e) { return false; } });
}
/**
 * makeRound(idOrFile, ctx, key) -> round or null. How one game borrows a round from another (Today's Hop asks
 * "gap", "build" and "sayit"). Null when that game is not loaded, not available, has no makeRound, or throws.
 */
export function makeRound(idOrFile, ctx, key) {
  const f = feature(idOrFile);
  if (!f || typeof f.makeRound !== "function") return null;
  try {
    if (typeof f.available === "function" && f.available(ctx) !== true) return null;
    const r = f.makeRound(ctx, key);
    return r && typeof r.mount === "function" ? r : null;
  } catch (e) { return null; }
}

// ---------------- the tiles ----------------
function el(tag, attrs, ...children) {
  const node = document.createElement(tag);
  for (const k of Object.keys(attrs || {})) { const v = attrs[k]; if (v == null || v === false) continue; if (k === "class") node.className = v; else if (k === "text") node.textContent = v; else node.setAttribute(k, v === true ? "" : String(v)); }
  for (const c of children) if (c != null && c !== false) node.appendChild(typeof c === "object" ? c : document.createTextNode(String(c)));
  return node;
}

/**
 * mountPlusHub(host, code, { hide }) -> Promise<unmount function>
 * Draws the tiles for the games that can be played in this language into host. Tapping one hides the tiles (and
 * the elements in `hide`, the first-version screen) and gives the game the whole place; ctx.close() brings the
 * tiles back. With no game to show, host stays empty.
 */
export async function mountPlusHub(host, code, { hide = [] } = {}) {
  let gone = false, unmountGame = null, openId = null;
  const wrap = el("div", { class: "lp-hubwrap", "data-lp-code": code });
  const stage = el("div", { class: "lp-game", hidden: true });
  host.textContent = "";
  host.append(wrap, stage);

  const closeGame = () => {
    const was = openId;
    if (typeof unmountGame === "function") { try { unmountGame(); } catch (e) { /* a game must not block leaving */ } }
    unmountGame = null; openId = null;
    try { ctx && ctx.stopSaying(); } catch (e) { /* no speech */ }
    try { if (ctx && ctx.speech) { ctx.speech.stop(); ctx.speech.drop(); } } catch (e) { /* ignore */ }
    stage.textContent = ""; stage.hidden = true; wrap.hidden = false;
    for (const x of hide) if (x) x.hidden = false;
    host.removeAttribute("data-lp-open");
    if (was && !gone) { draw(); const b = wrap.querySelector(`[data-lp-feature="${was}"]`); if (b) b.focus(); }
  };
  // Level 2 (level2.js) is merged in when the language has it; if that file cannot load, level 1 alone is used.
  const [ctx] = await Promise.all([import("./level2.js").then((m) => m.buildLevel2Context(code, { close: closeGame })).catch(() => buildContext(code, { close: closeGame })), loadFeatures()]);
  if (gone || !ctx) return () => { gone = true; };

  function open(f) {
    if (openId) closeGame();
    wrap.hidden = true; stage.hidden = false; stage.textContent = "";
    for (const x of hide) if (x) x.hidden = true;
    host.setAttribute("data-lp-open", f.id);
    openId = f.id;
    try {
      const u = f.mount(stage, ctx);
      unmountGame = typeof u === "function" ? u : null;
    } catch (e) { closeGame(); return; }
    const focus = stage.querySelector("h2, h3, button");
    if (focus) { if (!focus.hasAttribute("tabindex") && !/^BUTTON$/.test(focus.tagName)) focus.setAttribute("tabindex", "-1"); try { focus.focus(); } catch (e) { /* ignore */ } }
  }
  function draw() {
    wrap.textContent = "";
    const list = available(ctx);
    if (!list.length) return;
    const lang = (ctx.content.language && ctx.content.language.en) || "";
    const box = el("section", { class: "lp-hub", "aria-labelledby": "lpHubTitle" }, el("h2", { id: "lpHubTitle", text: "Play and learn" + (lang ? " in " + lang : "") }));
    if (!ctx.hasVoice) {
      box.appendChild(el("p", { class: "la-note lp-novoice", id: "lpNoVoice",
        text: code === "bzj" ? "Kriol has no computer voice yet. A grown-up can read the sound guide aloud." : `This device has no ${lang || "matching"} voice. A grown-up can read the sound guide aloud.` }));
    }
    const ul = el("ul", { class: "lp-tiles" });
    for (const f of list) {
      const b = el("button", { type: "button", class: "lp-tile", "data-lp-feature": f.id });
      let pic = null;
      try { pic = ctx.picture(f.icon || null, 64); } catch (e) { pic = null; }
      if (pic) b.appendChild(pic);
      b.appendChild(el("span", { class: "lp-tiletitle", text: String(f.title || f.id) }));
      b.addEventListener("click", () => open(f));
      ul.appendChild(el("li", null, b));
    }
    box.appendChild(ul);
    wrap.appendChild(box);
  }
  draw();
  // Voices arrive a moment after the page, and a grown-up may change a setting: draw the tiles again when idle.
  const redraw = () => { if (!gone && !openId) draw(); };
  const offStore = store.onChange((c, key) => { if (c == null && key && String(key).startsWith("setting:")) redraw(); });
  try { if (window.speechSynthesis && window.speechSynthesis.addEventListener) window.speechSynthesis.addEventListener("voiceschanged", redraw); } catch (e) { /* no speech */ }

  const unmount = () => {
    if (gone) return;
    closeGame(); gone = true;
    offStore();
    try { if (window.speechSynthesis && window.speechSynthesis.removeEventListener) window.speechSynthesis.removeEventListener("voiceschanged", redraw); } catch (e) { /* no speech */ }
    host.textContent = "";
  };
  unmount.ctx = ctx; unmount.open = (id) => { const f = feature(id); if (f) open(f); }; unmount.close = closeGame;
  return unmount;
}

/**
 * initPlusHub(): keeps the tiles under the first-version screen in step with it. language.js marks #laRoot with
 * data-ready="1" and data-lang="<code>" once its words are on screen; nothing is loaded before that.
 * Leaving the Language Animals screen closes any open game (everything is already saved).
 */
export function initPlusHub() {
  const root = document.getElementById("laRoot"), host = document.getElementById("laPlusRoot"), screen = document.getElementById("tab-language");
  if (!root || !host || host.dataset.lpInit === "1" || typeof MutationObserver === "undefined") return;
  host.dataset.lpInit = "1";
  let code = null, unmount = null, turn = 0;
  const sync = () => {
    const want = root.dataset.ready === "1" && root.dataset.lang ? root.dataset.lang : null;
    if (want === code) return;
    code = want;
    const mine = ++turn;
    if (unmount) { unmount(); unmount = null; }
    if (!code) { host.textContent = ""; return; }
    mountPlusHub(host, code, { hide: [root] }).then((u) => { if (mine === turn) unmount = u; else u(); }).catch(() => {});
  };
  new MutationObserver(sync).observe(root, { attributes: true, attributeFilter: ["data-ready", "data-lang"] });
  if (screen) new MutationObserver(() => { if (screen.hidden && unmount && unmount.close) unmount.close(); }).observe(screen, { attributes: true, attributeFilter: ["hidden"] });
  sync();
  // For tests: what is loaded and which game is open.
  window.__wfLangPlus = () => ({ code, features: features().map((f) => f.id), open: host.getAttribute("data-lp-open") || null, ready: !!unmount });
}

if (typeof document !== "undefined") {
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", initPlusHub, { once: true }); else initPlusHub();
}
