// "Ask a grown-up": every way out of the app first asks for the answer to a small multiplication, written in words
// ("What is twenty-three times seven?"): a two-digit number times a one-digit number, quick for a grown-up and not
// something a young child does by accident or knows from a times table. Same rules as the iPhone app (UI/GrownUpGate.swift).
const $ = (id) => document.getElementById(id);
let url = "", back = null, a = 23, b = 7;

// After this many wrong answers in a row the check rests for a while.
export const TRIES_BEFORE_REST = 3;
export const REST_SECONDS = 30;
export const RESTING = "Too many tries. Wait a little, then ask a grown-up.";
export const WRONG = "Not quite. Ask a grown-up to help.";
// Kept for the whole visit, so closing and opening the check again does not skip the rest.
let misses = 0, restingUntil = 0, restTimer = 0;

const ONES = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
  "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"];
const TENS = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];
// 0 to 99 in words, as US English writes them: "twenty-three".
export function words(n) {
  if (n < 20) return ONES[n];
  return TENS[Math.floor(n / 10)] + (n % 10 ? "-" + ONES[n % 10] : "");
}
export const question = (x, y) => `What is ${words(x)} times ${words(y)}?`;
// 12 to 29 (never a round ten) times 3 to 9.
export function randomProblem() {
  let x = 12 + Math.floor(Math.random() * 18);
  if (x % 10 === 0) x += 3;
  return [x, 3 + Math.floor(Math.random() * 7)];
}

export const isExternal = (href) => {
  try { const u = new URL(href, location.href); return /^(https?|mailto|tel|sms):$/.test(u.protocol) && u.origin !== location.origin; } catch (e) { return false; }
};
function newQuestion() {
  [a, b] = randomProblem();
  $("gateQ").textContent = `${words(a)} times ${words(b)}`;
}
const resting = () => restingUntil > Date.now();
function showRest() {
  const on = resting();
  $("gateGo").disabled = on;
  if (on) { $("gateMsg").textContent = RESTING; $("gateAnswer").setAttribute("aria-invalid", "true"); }
}
export function openGate(href, from = null) {
  url = href; back = from;
  newQuestion();
  $("gateAnswer").value = ""; $("gateAnswer").removeAttribute("aria-invalid"); $("gateMsg").textContent = "";
  showRest();
  const d = $("gate");
  if (typeof d.showModal === "function") d.showModal(); else d.setAttribute("open", "");
  $("gateAnswer").focus();
}
function closeGate() { const d = $("gate"); if (d.open) d.close(); }

// The way out a link would take, or null when it stays in the app.
const exitLink = (e) => {
  const link = e.target.closest && e.target.closest("a[href]");
  return link && isExternal(link.href) && !link.closest("#gate") ? link : null;
};

export function initGate() {
  // Catch every link that leaves the app, wherever it is (cards, sheets, credits, the map's attribution):
  // a click, a middle click, the right-click menu ("Open in new tab") and dragging it to the tab bar.
  document.addEventListener("click", (e) => {
    const link = exitLink(e);
    if (!link) return;
    e.preventDefault(); e.stopPropagation();
    openGate(link.href, link);
  }, true);
  document.addEventListener("auxclick", (e) => {
    const link = exitLink(e);
    if (!link) return;
    e.preventDefault(); e.stopPropagation();
    if (e.button === 1) openGate(link.href, link);
  }, true);
  for (const type of ["contextmenu", "dragstart"]) {
    document.addEventListener(type, (e) => { if (exitLink(e)) e.preventDefault(); }, true);
  }
  $("gateForm").addEventListener("submit", (e) => {
    e.preventDefault();
    if (resting()) { $("gateAnswer").value = ""; showRest(); return; }
    const v = $("gateAnswer").value.trim();
    if (/^\d+$/.test(v) && Number(v) === a * b) {
      misses = 0;
      const go = url; closeGate();
      window.open(go, "_blank", "noopener");
      return;
    }
    misses += 1;
    $("gateMsg").textContent = WRONG;
    $("gateAnswer").setAttribute("aria-invalid", "true");
    newQuestion();
    $("gateAnswer").value = "";
    if (misses >= TRIES_BEFORE_REST) {
      misses = 0;
      restingUntil = Date.now() + REST_SECONDS * 1000;
      showRest();
      clearTimeout(restTimer);
      restTimer = setTimeout(() => {
        restingUntil = 0; $("gateGo").disabled = false;
        if ($("gateMsg").textContent === RESTING) { $("gateMsg").textContent = ""; $("gateAnswer").removeAttribute("aria-invalid"); }
      }, REST_SECONDS * 1000);
    }
    $("gateAnswer").focus();
  });
  $("gateCancel").addEventListener("click", closeGate);
  $("gate").addEventListener("click", (e) => { if (e.target === $("gate")) closeGate(); });
  $("gate").addEventListener("close", () => { const el = back; back = null; url = ""; if (el && el.isConnected) el.focus(); });
}
