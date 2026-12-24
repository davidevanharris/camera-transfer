// "What is it doing?" captions. When an animal starts to eat, sleep or do its special move, its name tag gains a
// short third line that says what it is doing ("sitting up to munch bamboo"), and screen readers hear it from a
// polite live line. The engine says which of the three it is (info().doing); the words are in data/doing.js.
// Words only: nothing here moves or flashes, so it is the same with Reduce Motion and with the scene kept still.
import { DOING } from "./data/doing.js";

export const DOING_STATES = ["eat", "special", "sleep"];
// How long (scene seconds) the live line waits between two captions, and after a secret spot has spoken.
export const DOING_GAP = 6, DOING_AFTER_SPOT = 4;

// The caption for an animal in a state, or "" when there is nothing to say.
export function doingCaption(id, state) {
  const d = state && DOING[id];
  return (d && DOING_STATES.includes(state) && d[state]) || "";
}
// The sentence a screen reader hears: "Giant panda: sitting up to munch bamboo."
export function doingLine(name, caption) {
  if (!caption) return "";
  return `${name}: ${caption}${/[.!?]$/.test(caption) ? "" : "."}`;
}

// The third line of a name tag. Empty and hidden until its animal does something worth a caption.
const LINE_STYLE = "display:none;font-style:normal;font-size:.625rem;font-weight:500;max-width:9.5rem;margin:1px auto 0;white-space:normal";
export const doingTagHtml = () => `<em class="doing" style="${LINE_STYLE}"></em>`;

function liveLine() {
  let el = document.getElementById("doingLive");
  if (el) return el;
  const by = document.getElementById("spotsLive");
  if (!by || !by.parentNode) return null;
  el = document.createElement("p"); el.id = "doingLive"; el.className = by.className; el.setAttribute("aria-live", "polite");
  // (Hidden from sight the same way on every page, whatever its style sheet says.)
  el.style.cssText = "position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap";
  by.parentNode.insertBefore(el, by.nextSibling);
  return el;
}

// Called by the scene when animal number i has started or stopped one of the three things. Puts the words on its
// name tag, measures the tag again (it has grown or shrunk a line) and, now and then, says the words aloud.
// Returns true when the tag changed, so the scene places the tags again.
export function noteDoing(sc, i, state, name) {
  const e = sc.els[i], m = sc.members[i];
  if (!e || !m) return false;
  const text = doingCaption(m.id, state);
  const line = e.tag && e.tag.querySelector(".doing");
  let changed = false;
  if (line && line.textContent !== text) {
    line.textContent = text; line.style.display = text ? "block" : "none"; changed = true;
    if (sc.tagSizes && sc.tagSizes[i]) sc.tagSizes[i] = [e.tag.offsetWidth, e.tag.offsetHeight];
  }
  // Screen readers: each new thing is said once (a scene that is built again says nothing twice), only for the
  // first animal of a group (its friends copy it), never over a secret spot's own words, and not too often.
  const said = sc.doingSaid || (sc.doingSaid = {});
  if (said[m.id] !== (state || null)) {
    said[m.id] = state || null;
    const t = sc.t || 0, quietSpot = sc.cmd && t - sc.cmd.at < DOING_AFTER_SPOT, tooSoon = sc.doingSaidAt != null && t - sc.doingSaidAt < DOING_GAP && t >= sc.doingSaidAt;
    if (text && m.index === 0 && !quietSpot && !tooSoon) {
      const live = liveLine();
      if (live) { live.textContent = doingLine(name || m.s.common, text); sc.doingSaidAt = t; sc.doingSaidFor = m.id; }
    }
    // When it stops, the line is emptied (nothing is read out), so the same words can be said afresh next time.
    else if (!text && sc.doingSaidFor === m.id) { const live = liveLine(); if (live) live.textContent = ""; sc.doingSaidFor = null; }
  }
  return changed;
}
