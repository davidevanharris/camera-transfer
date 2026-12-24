// Part "Where is it?": the two-step locator (map.js locator, when the map engine is there), the facts, and from b2
// how far and which way the capital is from the child's own saved place (arithmetic on the device only).
import { haversineKm, bearingDeg, compass4, compass8, COMPASS_WORDS, roundKm } from "../geomath.js";
import { el, partData, factsBlock, bandOf, capitalOf, entryFor, imperial, endMark, soft, COMING } from "../gc-kit.js";

// "Panama City is about 5,000 km south-east of you." (b2: four compass points; b3 and up: eight.)
export function fromHome(ctx) {
  const c = ctx && ctx.country, home = ctx && ctx.home;
  if (!c || !home || typeof home.lat !== "number" || typeof home.lon !== "number") return "";
  const cap = capitalOf(c, entryFor(ctx, c.iso2));
  if (!cap) return "";
  const a = [home.lon, home.lat], b = [cap.lon, cap.lat], km = haversineKm(a, b);
  const who = cap.name || c.name;
  if (km < 30) return `You are very close to ${who}.`;
  const deg = bearingDeg(a, b), dir = COMPASS_WORDS[bandOf(ctx) >= 3 ? compass8(deg) : compass4(deg)];
  return `${who} is ${roundKm(km, imperial(ctx)).text} ${dir} of you.`;
}

export default {
  id: "where", kind: "part", title: "Where is it?", icon: "emoji:🧭", minBand: 1,
  available(ctx) { return !!(ctx && ctx.country); },
  mount(host, ctx) {
    const p = partData(ctx, "where") || {};
    const box = el("div", { class: "gc-where" });
    const pic = el("div", { class: "gc-locator" });
    box.appendChild(pic);
    let stop = null, alive = true;
    const loc = p.locator;
    if (loc && typeof ctx.use === "function") {
      ctx.use("map").then((m) => {
        if (!alive || !m || typeof m.locator !== "function") return;
        try { stop = m.locator(pic, ctx, { lon: loc.lon, lat: loc.lat, zoom: loc.zoom }); } catch (e) { stop = null; }
      });
    }
    box.appendChild(factsBlock(ctx, p.facts, { empty: COMING }));
    if (bandOf(ctx) >= 2) {
      const line = fromHome(ctx);
      if (line) box.appendChild(el("p", { class: "gc-fromhome" }, line));
      else if (!ctx.home) box.appendChild(soft(`Add your place on the Forecast screen to see how far ${ctx.country.name} is from you.`));
    }
    box.appendChild(endMark());
    host.appendChild(box);
    return () => { alive = false; if (typeof stop === "function") try { stop(); } catch (e) { /* ignore */ } box.remove(); };
  },
};
