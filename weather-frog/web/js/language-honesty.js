// Language Animals, said honestly.
// A language file (data/lang/<code>.json) may carry a top-level "reviewed": true once speakers of the language have
// read its words; absent or anything else means not yet. Until then the screen says so in one calm line under the
// language chooser. An entry the translators were not sure of ("sure": false, used in the Belize Kriol file) carries
// a small dotted mark that a screen reader reads as "still being checked".
// Pure functions that return HTML text: no page, no storage, no requests.
import { esc } from "./util.js";

export const STILL_BEING_CHECKED = "still being checked";

export const isReviewed = (doc) => !!doc && doc.reviewed === true;

export function notCheckedText(doc) {
  const name = (doc && doc.language && doc.language.en) || "this language";
  return `These words have not yet been checked by speakers of ${name}. Tell a grown-up if something looks wrong.`;
}

// The line under the chooser, or nothing once the language has been read by its speakers.
export function notCheckedHTML(doc) {
  if (!doc || isReviewed(doc)) return "";
  return `<p class="la-note la-notchecked" id="laNotChecked">${esc(notCheckedText(doc))}</p>`;
}

export const isUnsure = (item) => !!item && item.sure === false;

// The dotted mark for one word, name or sentence; nothing unless the file says "sure": false.
export function unsureMark(item) {
  return isUnsure(item) ? `<span class="la-unsure" role="img" aria-label="${STILL_BEING_CHECKED}" title="${STILL_BEING_CHECKED}"></span>` : "";
}
