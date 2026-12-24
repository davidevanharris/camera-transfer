// Geography Animals: the Map part = the map explorer (W2, docs/geography-animals-spec.md 3.1).
// The country map, a card under it for whatever was tapped, and the same things as a list (a map is never the only
// way to reach something). Every name and line comes from the country file; band rules from 1.4.
import { createMap, compassRose, gmEl, kindWord, fmtLonLat, layersForBand } from "../map.js";
import { readButton } from "../ui.js";

const arr = (v) => (Array.isArray(v) ? v : []);

// The switches b4 sees, in this order.
const SWITCHES = [
  ["regions", "Regions"], ["places", "Places"], ["lines", "Rivers and mountains"], ["areas", "Lakes and parks"],
  ["seas", "Seas"], ["neighbours", "Neighbours"], ["grid", "Lines of latitude and longitude"], ["habitats", "Habitats"],
];

export function explorerAvailable(ctx) {
  const m = ctx && ctx.country && ctx.country.map;
  return !!(m && arr(m.outline).some((r) => arr(r).length >= 3));
}

// What a card shows for one tapped thing: { title, kind, lines: [string], read: string }.
export function cardFor(ctx, hit) {
  if (!hit) return null;
  const t = (x) => (ctx && typeof ctx.t === "function" ? ctx.t(x) : (typeof x === "string" ? x : (x && x.b1) || "")) || "";
  const pick = hit.place ? ["place", hit.place] : hit.line ? ["line", hit.line] : hit.region ? ["region", hit.region]
    : hit.habitat ? ["habitat", hit.habitat] : hit.sea ? ["sea", hit.sea] : hit.neighbour ? ["neighbour", hit.neighbour] : null;
  if (!pick) return null;
  const [k, item] = pick;
  const kindText = k === "sea" ? kindWord("sea") : k === "neighbour" ? kindWord("neighbour") : k === "habitat" ? kindWord("habitat") : kindWord(item.kind);
  const lines = [];
  if (k === "region" && item.capital) lines.push(`Capital: ${item.capital}`);
  const body = t(item.text);
  if (body) lines.push(body);
  return { what: k, id: item.id || item.a2 || "", title: item.name || "", kind: kindText, lines, read: [item.name, kindText, ...lines].filter(Boolean).join(". ") };
}

export default {
  id: "map",
  kind: "part",
  title: "Map",
  icon: "emoji:🗺️",
  minBand: 1,
  available: explorerAvailable,
  mount(el, ctx) {
    const country = ctx.country;
    const band = Number(ctx.band) || 1;
    const shows = (it) => (typeof ctx.shows === "function" ? ctx.shows(it) : (it.minBand || 1) <= band && band <= (it.maxBand || 4));
    const cmap = (country && country.map) || {};
    const root = gmEl("div", { class: `gm-explorer gm-b${band}` });
    el.appendChild(root);

    const layers = layersForBand("country", band);
    const holder = gmEl("div", { class: "gm-holder" });
    root.appendChild(holder);
    const map = createMap(holder, { kind: "country", ctx, country, layers, interactive: true, label: `Map of ${country.name || "the country"}. Tap a place, a region or a river.` });

    // b3 and up: an 8-point compass rose and a scale bar over the map.
    const extras = gmEl("div", { class: "gm-extras" });
    let scaleEl = null;
    if (band >= 3) {
      extras.appendChild(compassRose(56, 8));
      scaleEl = gmEl("div", { class: "gm-scale", "aria-hidden": "true" }, gmEl("span", { class: "gm-scale-bar" }), gmEl("span", { class: "gm-scale-text" }));
      extras.appendChild(scaleEl);
      map.el.appendChild(extras);
    }
    const imperial = ctx.units === "imperial";
    function updateScale() {
      if (!scaleEl) return;
      const kmpp = map.kmPerPx();
      if (!(kmpp > 0) || !isFinite(kmpp)) return;
      const unitKm = imperial ? 1.609344 : 1;
      const target = 90 * kmpp / unitKm;          // value of 90 px in the child's unit
      const p = Math.pow(10, Math.floor(Math.log10(target)));
      const nice = [5, 2, 1].map((m) => m * p).find((v) => v <= target) || p;
      const px = nice * unitKm / kmpp;
      scaleEl.querySelector(".gm-scale-bar").style.width = `${Math.round(px)}px`;
      const main = `${nice.toLocaleString("en")} ${imperial ? "miles" : "km"}`;
      const other = band >= 4 ? ` (${Math.round(imperial ? nice * 1.609344 : nice / 1.609344).toLocaleString("en")} ${imperial ? "km" : "miles"})` : "";
      scaleEl.querySelector(".gm-scale-text").textContent = main + other;
    }
    const offView = map.onView(updateScale);
    updateScale();

    // The card for whatever was tapped.
    const card = gmEl("div", { class: "gm-card", "aria-live": "polite", hidden: true });
    root.appendChild(card);
    const hint = gmEl("p", { class: "gm-hint" }, band <= 2 ? "Tap the map to find out about a place." : "Tap the map, or choose from the list below.");
    root.appendChild(hint);

    let taps = 0, seenSent = false;
    const markSeen = () => { if (!seenSent) { seenSent = true; try { ctx.seen && ctx.seen("map"); } catch { /* the hub's job */ } } };

    function showCard(hit) {
      const c = cardFor(ctx, filterHit(hit));
      card.textContent = "";
      const coords = band >= 4 && hit && hit.lonlat ? fmtLonLat(hit.lonlat) : "";
      if (!c && !coords) { card.hidden = true; map.highlight("region", null); map.highlight("place", null); map.highlight("line", null); return; }
      card.hidden = false;
      if (c) {
        for (const k of ["region", "place", "line", "habitat"]) map.highlight(k, k === c.what ? c.id : null);
        card.appendChild(gmEl("h3", { class: "gm-card-title" }, c.title));
        if (c.kind) card.appendChild(gmEl("p", { class: "gm-card-kind" }, c.kind));
        for (const line of c.lines) card.appendChild(gmEl("p", { class: "gm-card-text" }, line));
        if (band <= 2) { let rb = null; try { rb = readButton(c.read); } catch { rb = null; } if (rb) card.appendChild(rb); }
        try { ctx.announce && ctx.announce(c.title + (c.kind ? ", " + c.kind : "")); } catch { /* optional */ }
      } else {
        for (const k of ["region", "place", "line", "habitat"]) map.highlight(k, null);
      }
      if (coords) card.appendChild(gmEl("p", { class: "gm-card-coords" }, coords));
      taps += 1;
      if (taps >= 3) markSeen();
    }
    // Only what is drawn can be reported.
    function filterHit(hit) {
      if (!hit) return hit;
      const L = map.layers;
      return { ...hit, region: L.regions ? hit.region : null, place: L.places ? hit.place : null, line: L.lines ? hit.line : null, habitat: L.habitats ? hit.habitat : null, sea: L.seas ? hit.sea : null, neighbour: L.neighbours ? hit.neighbour : null };
    }
    const offTap = map.onTap(showCard);

    // b4: layer switches.
    if (band >= 4) {
      const sw = gmEl("fieldset", { class: "gm-switches" }, gmEl("legend", {}, "Show on the map"));
      for (const [key, name] of SWITCHES) {
        const id = `gm-sw-${key}-${Math.random().toString(36).slice(2, 7)}`;
        const box = gmEl("input", { type: "checkbox", id, checked: map.layers[key] ? true : null });
        box.addEventListener("change", () => { map.setLayers({ [key]: box.checked }); drawList(); });
        sw.appendChild(gmEl("label", { class: "gm-switch", for: id }, box, " ", name));
      }
      root.appendChild(sw);
    }

    // The same things as a list.
    const list = gmEl("div", { class: "gm-list" });
    root.appendChild(list);
    function row(label, sub, fire) {
      return gmEl("li", {}, gmEl("button", { type: "button", class: "gm-row", onclick: fire }, gmEl("span", { class: "gm-row-name" }, label), sub ? gmEl("span", { class: "gm-row-kind" }, sub) : null));
    }
    function drawList() {
      list.textContent = "";
      const L = map.layers;
      const groups = [];
      if (L.regions) {
        const rs = arr(cmap.regions).filter((r) => r && shows(r));
        if (rs.length) groups.push(["Regions", rs.map((r) => row(r.name, kindWord(r.kind).split(":")[0], () => showCard({ lonlat: r.labelAt, region: r })))]);
      }
      if (L.places) {
        const ps = arr(cmap.places).filter((p) => p && shows(p) && isFinite(p.lon) && isFinite(p.lat));
        if (ps.length) groups.push(["Places", ps.map((p) => row(p.name, kindWord(p.kind), () => showCard({ lonlat: [p.lon, p.lat], place: p })))]);
      }
      if (L.lines) {
        const ls = arr(cmap.lines).filter((l) => l && shows(l));
        if (ls.length) groups.push(["Rivers and mountains", ls.map((l) => row(l.name, kindWord(l.kind), () => showCard({ lonlat: null, line: l })))]);
      }
      for (const [title, rows] of groups) {
        list.appendChild(gmEl("h3", { class: "gm-list-title" }, title));
        list.appendChild(gmEl("ul", { class: "gm-rows" }, rows));
      }
      if (!groups.length) list.appendChild(gmEl("p", { class: "gm-hint" }, "There is nothing more to list on this map yet."));
    }
    drawList();

    // Explored when the end of the list has been reached (or after a few taps, above).
    const end = gmEl("div", { class: "gm-end", "aria-hidden": "true" });
    root.appendChild(end);
    let io = null;
    if (typeof IntersectionObserver === "function") {
      io = new IntersectionObserver((es) => { if (es.some((e) => e.isIntersecting)) { markSeen(); io.disconnect(); } });
      io.observe(end);
    }

    return () => {
      offTap(); offView();
      if (io) io.disconnect();
      map.destroy();
      root.remove();
    };
  },
};
