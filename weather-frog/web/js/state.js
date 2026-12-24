// Shared app state. Screens read it; app.js owns the changes and fills in `actions`.
import { store } from "./util.js";

const params = new URLSearchParams(location.search);
const guessUnits = () => (/^en-(US|LR|MM)$/i.test(navigator.language || "") ? "imperial" : "metric");

export const S = {
  demo: params.get("demo") === "1",
  places: store.get("wf-places", []),
  sel: store.get("wf-sel", 0),
  units: store.get("wf-units", null) || guessUnits(),
  favs: store.get("wf-favs", []),
  calm: store.get("wf-calm", false) === true,
  sounds: store.get("wf-animal-sounds", true) !== false, // Settings, "Animal sounds": the animals' recorded calls (js/voice.js). On unless switched off.
  speaking: store.get("wf-speaking", false) === true, // Language Animals: a grown-up has turned on speaking practice (the microphone). Off until then.
  art: store.get("wf-art", "storybook"), // the scene's art style (see artstyles.js)
  speed: store.get("wf-speed", 1), // how fast the animals move: 1 is the gentle default
  custom: store.get("wf-custom", []),
  order: store.get("wf-order", null),
  weather: new Map(), // place id -> normalised weather
  loading: new Set(),
  preview: null, // index into the hourly strip being previewed, or null for "now"
  tab: "forecast",
  demoMood: "sunny",
  demoOffset: 0,
  actions: {},
};
if (!(typeof S.speed === "number" && S.speed >= 0.25 && S.speed <= 3)) S.speed = 1;
if (!Array.isArray(S.places)) S.places = [];
if (!(S.sel >= 0 && S.sel < S.places.length)) S.sel = 0;
if (!Array.isArray(S.favs)) S.favs = [];
if (!Array.isArray(S.custom)) S.custom = [];
S.custom = S.custom.filter((c) => c && typeof c.id === "string" && typeof c.name === "string" && isFinite(c.lo) && isFinite(c.hi));
// Forecast card order: every known card exactly once, unknown names dropped, missing ones added at the end.
export const CARD_KEYS = ["animals", "favs", "wear", "next2", "hourly", "days", "details"];
S.order = (Array.isArray(S.order) ? S.order.filter((k, i, a) => CARD_KEYS.includes(k) && a.indexOf(k) === i) : []);
// "Meet today's animals" is new: saved orders from before it existed get it at the top, where it belongs by default.
if (S.order.length && !S.order.includes("animals")) S.order.unshift("animals");
CARD_KEYS.forEach((k) => { if (!S.order.includes(k)) S.order.push(k); });

export function persist() {
  store.set("wf-places", S.places);
  store.set("wf-sel", S.sel);
  store.set("wf-units", S.units);
  store.set("wf-favs", S.favs);
  store.set("wf-calm", S.calm);
  store.set("wf-animal-sounds", S.sounds !== false);
  store.set("wf-speaking", S.speaking === true);
  store.set("wf-speed", S.speed);
  store.set("wf-art", S.art);
  store.set("wf-custom", S.custom);
  store.set("wf-order", S.order);
}
export const currentPlace = () => (S.demo ? { id: "sample", name: "Sample place", region: "Sample data", lat: 10.3, lon: -84.8 } : S.places[S.sel] || null);
export const currentWeather = () => { const p = currentPlace(); return p ? S.weather.get(p.id) || null : null; };
