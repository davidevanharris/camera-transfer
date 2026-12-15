// Radar screen: Leaflet (loaded on first use) with OpenStreetMap tiles and RainViewer's past-two-hours radar.
import { $, fmtTime } from "./util.js";
import { radarFrames } from "./data.js";

const LEAFLET = {
  css: ["https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css", "sha256-p4NxAoJBhIIN+hmNHrzRCf9tD/miZyoHS5obTRR9BMY="],
  js: ["https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js", "sha256-20nQCchB9co0qIjJZRGuk2/Z9VM+kNiyxNV1lvTlZBo="],
};
let leafletPromise = null, map = null, marker = null, layers = [], frames = [], idx = 0, timer = 0, host = "", offset = 0;

function loadLeaflet() {
  if (window.L) return Promise.resolve(window.L);
  if (leafletPromise) return leafletPromise;
  leafletPromise = new Promise((resolve, reject) => {
    const link = document.createElement("link");
    link.rel = "stylesheet"; link.href = LEAFLET.css[0]; link.integrity = LEAFLET.css[1]; link.crossOrigin = "anonymous";
    document.head.appendChild(link);
    const s = document.createElement("script");
    s.src = LEAFLET.js[0]; s.integrity = LEAFLET.js[1]; s.crossOrigin = "anonymous";
    s.onload = () => (window.L ? resolve(window.L) : reject(new Error("no Leaflet")));
    s.onerror = () => { leafletPromise = null; s.remove(); reject(new Error("Leaflet failed")); };
    document.head.appendChild(s);
  });
  return leafletPromise;
}

const msg = (html) => { $("radarMsg").innerHTML = html; };
const reduced = () => window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

export async function showRadar(place, utcOffset) {
  offset = utcOffset || 0;
  if (!place) { msg("Add a place to see the radar around it."); return; }
  try {
    const L = await loadLeaflet();
    if (!map) {
      map = L.map("map", { zoomControl: true, attributionControl: true, maxZoom: 10, minZoom: 3, fadeAnimation: false });
      L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", { maxZoom: 10, attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors' }).addTo(map);
      map.attributionControl.setPrefix('<a href="https://leafletjs.com/">Leaflet</a>');
    }
    map.setView([place.lat, place.lon], 6);
    if (marker) marker.remove();
    marker = L.circleMarker([place.lat, place.lon], { radius: 8, color: "#fff", weight: 3, fillColor: "#1c7ff0", fillOpacity: 1 }).addTo(map).bindTooltip(place.name);
    setTimeout(() => map.invalidateSize(), 50);
  } catch (e) {
    msg('Couldn\'t load the radar map. Check your internet connection, then try again. <button type="button" class="back" data-retry="radar">Try again</button>');
    return;
  }
  await loadFrames();
}

async function loadFrames() {
  const L = window.L;
  try {
    const r = await radarFrames();
    host = r.host; frames = r.frames;
  } catch (e) {
    frames = [];
  }
  layers.forEach((l) => l.remove()); layers = [];
  if (!frames.length) {
    msg('Couldn\'t load radar. The map still works. <button type="button" class="back" data-retry="radar">Try again</button>');
    $("radarPlay").disabled = true; $("radarSlider").disabled = true; $("radarTime").textContent = "–";
    return;
  }
  layers = frames.map((f) => L.tileLayer(`${host}${f.path}/256/{z}/{x}/{y}/2/1_1.png`, { opacity: 0, maxNativeZoom: 7, maxZoom: 10, attribution: 'Radar © <a href="https://www.rainviewer.com/">RainViewer</a>' }).addTo(map));
  idx = frames.length - 1;
  const sl = $("radarSlider");
  sl.max = String(frames.length - 1); sl.value = String(idx); sl.disabled = false; $("radarPlay").disabled = false;
  show(idx);
  msg("Radar: RainViewer, past 2 hours. Times are the place's local time.");
}

function show(i) {
  idx = i;
  layers.forEach((l, j) => l.setOpacity(j === i ? 0.7 : 0));
  const f = frames[i];
  $("radarSlider").value = String(i);
  const label = (i === frames.length - 1 ? "Latest, " : "") + fmtTime(f.time, offset);
  $("radarTime").textContent = fmtTime(f.time, offset);
  $("radarSlider").setAttribute("aria-valuetext", label);
}

export function stopRadar() {
  if (timer) { clearInterval(timer); timer = 0; }
  const b = $("radarPlay"); b.textContent = "▶︎"; b.setAttribute("aria-label", "Play radar loop");
}
function play() {
  if (!frames.length) return;
  const b = $("radarPlay"); b.textContent = "❚❚"; b.setAttribute("aria-label", "Pause radar loop");
  timer = setInterval(() => show((idx + 1) % frames.length), reduced() ? 1500 : 600);
}

export function initRadar() {
  $("radarPlay").addEventListener("click", () => (timer ? stopRadar() : play()));
  $("radarSlider").addEventListener("input", (e) => { stopRadar(); show(+e.target.value); });
}
export const radarReady = () => !!map;
