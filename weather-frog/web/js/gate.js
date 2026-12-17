// "Ask a grown-up": every link that leaves the app first asks for the answer to a small multiplication
// (two numbers from 6 to 9). The app is for children, so a grown-up decides whether to open the page.
const $ = (id) => document.getElementById(id);
let url = "", back = null, a = 7, b = 6;

export const isExternal = (href) => {
  try { const u = new URL(href, location.href); return /^https?:$/.test(u.protocol) && u.origin !== location.origin; } catch (e) { return false; }
};
function newQuestion() {
  a = 6 + Math.floor(Math.random() * 4); b = 6 + Math.floor(Math.random() * 4);
  $("gateQ").innerHTML = `<span aria-hidden="true">${a} × ${b}</span><span class="sr">${a} times ${b}</span>`;
}
export function openGate(href, from = null) {
  url = href; back = from;
  newQuestion();
  $("gateAnswer").value = ""; $("gateAnswer").removeAttribute("aria-invalid"); $("gateMsg").textContent = "";
  const d = $("gate");
  if (typeof d.showModal === "function") d.showModal(); else d.setAttribute("open", "");
  $("gateAnswer").focus();
}
function closeGate() { const d = $("gate"); if (d.open) d.close(); }

export function initGate() {
  // Catch every link that leaves the app, wherever it is (cards, sheets, credits, the map's attribution).
  document.addEventListener("click", (e) => {
    const link = e.target.closest && e.target.closest("a[href]");
    if (!link || !isExternal(link.href) || link.closest("#gate")) return;
    e.preventDefault(); e.stopPropagation();
    openGate(link.href, link);
  }, true);
  $("gateForm").addEventListener("submit", (e) => {
    e.preventDefault();
    const v = $("gateAnswer").value.trim();
    if (v !== "" && Number(v) === a * b) {
      const go = url; closeGate();
      window.open(go, "_blank", "noopener");
      return;
    }
    $("gateMsg").textContent = "Not quite. Ask a grown-up to help.";
    $("gateAnswer").setAttribute("aria-invalid", "true");
    newQuestion();
    $("gateAnswer").value = "";
    $("gateAnswer").focus();
  });
  $("gateCancel").addEventListener("click", closeGate);
  $("gate").addEventListener("click", (e) => { if (e.target === $("gate")) closeGate(); });
  $("gate").addEventListener("close", () => { const el = back; back = null; url = ""; if (el && el.isConnected) el.focus(); });
}
