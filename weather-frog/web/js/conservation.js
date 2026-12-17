// Conservation facts for each animal. They come straight from js/data/animals.js (made from data/animals.json):
// status, statusLabel, statusAuthority, statusUrl, climate, quote, homeSentence, quoteSource, quoteUrl, learnMore,
// indigenous, indigenousUrl, photos, sources. Nothing about an animal is written in this file.
import { animalById } from "./animals.js";

// Kid-level meaning of each status. This explains the category, not the animal.
export const STATUS = {
  NT: { name: "Near threatened", dots: 1, line: "This animal could be in danger soon if things don't change." },
  VU: { name: "Vulnerable", dots: 2, line: "This animal has a high chance of disappearing from the wild." },
  EN: { name: "Endangered", dots: 3, line: "This animal has a very high chance of disappearing from the wild." },
  CR: { name: "Critically endangered", dots: 4, line: "This animal is in the most danger of disappearing from the wild." },
  EW: { name: "Extinct in the wild", dots: 5, line: "This animal no longer lives free in nature. It lives only in places where people care for it." },
};

export const CLIMATE_LINES = {
  main: "Climate change is one of the main dangers for this animal.",
  "one of several": "Climate change is one of several dangers for this animal.",
  "not a main threat": "Climate change is not the main danger for this animal; the bigger problems are described above.",
  unclear: "Scientists are still studying how climate change affects this animal.",
};

export const recordFor = (id) => animalById(id);
// The words on the status badge: statusLabel replaces the status name when there is one.
export const statusWords = (r) => (r && r.statusLabel ? r.statusLabel : r && STATUS[r.status] ? STATUS[r.status].name : "");
export const wordCount = (s) => String(s || "").trim().split(/\s+/).filter(Boolean).length;
