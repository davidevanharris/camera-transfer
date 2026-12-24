// "Privacy and your child": a plain page of text, opened from Settings (the button #openPrivacy, in the Privacy group).
// The words themselves are in index.html (<dialog id="privacyPage">), like the other fixed text in Settings, so they
// can be read and checked in one place. This file only opens and closes the page. It stores nothing and asks the
// network for nothing, and the page has no links.
function wire() {
  const open = document.getElementById("openPrivacy"), page = document.getElementById("privacyPage");
  if (!open || !page || open.dataset.wired) return;
  open.dataset.wired = "1";
  const close = () => {
    if (typeof page.close === "function") { if (page.open) page.close(); } else { page.removeAttribute("open"); open.focus(); }
  };
  // However the page is closed (the button, the Escape key, a tap outside), the keyboard goes back to where it was.
  page.addEventListener("close", () => open.focus());
  open.addEventListener("click", () => {
    if (typeof page.showModal === "function") { if (!page.open) page.showModal(); } else page.setAttribute("open", "");
    page.scrollTop = 0;
    const title = document.getElementById("privacyTitle");
    if (title) title.focus();
  });
  const x = document.getElementById("privacyClose");
  if (x) x.addEventListener("click", close);
  // A tap on the dimmed area around the page closes it too.
  page.addEventListener("click", (e) => { if (e.target === page) close(); });
}
if (typeof document !== "undefined") {
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", wire); else wire();
}
