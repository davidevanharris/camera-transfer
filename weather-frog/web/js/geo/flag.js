// Geography Animals: flags drawn in code from a country file's parts.flag (no picture files).
// Units are flag units: ratio[0] wide, ratio[1] tall, x to the right, y down, shapes drawn in list order.
//   rect {x,y,w,h} · star {cx,cy,r,points} (one point straight up; inner radius 0.382 r for five points)
//   circle {cx,cy,r} · poly {pts:[[x,y],...]}
// flagSVG(flag, { width, paint, outlineOnly, marks, label }) -> <svg>. Every shape carries data-shape="<id>".
//   paint: { shapeId: colourName | null } fills the paint:true shapes with the child's colours (empty = white,
//   dashed edge); marks: true lays each colour's pattern over painted shapes so colour is not the only signal.
const NS = "http://www.w3.org/2000/svg";
let uid = 0;

const num = (v, d = 0) => (typeof v === "number" && isFinite(v) ? v : d);

// The corners of a star: 2 x points corners, the first straight up from the centre.
export function starPoints(cx, cy, r, points) {
  const n = Math.max(3, Math.round(num(points, 5)));
  const inner = n === 5 ? 0.382 * r : 0.5 * r;
  const out = [];
  for (let i = 0; i < n * 2; i++) {
    const a = -Math.PI / 2 + (i * Math.PI) / n, rr = i % 2 === 0 ? r : inner;
    out.push([+(cx + rr * Math.cos(a)).toFixed(4), +(cy + rr * Math.sin(a)).toFixed(4)]);
  }
  return out;
}

// The pattern that goes with the i-th colour of a flag (pots and painted shapes share it).
export const PATTERNS = ["dots", "stripes", "checks", "waves", "rings", "cross"];
export function patternFor(flag, colourName) {
  const names = Object.keys((flag && flag.colors) || {});
  const i = names.indexOf(colourName);
  return i < 0 ? null : PATTERNS[i % PATTERNS.length];
}
// Black or white marks, whichever shows better on this colour.
export function inkOn(hex) {
  const m = /^#?([0-9a-f]{6})$/i.exec(String(hex || ""));
  if (!m) return "#000";
  const v = parseInt(m[1], 16), r = (v >> 16) & 255, g = (v >> 8) & 255, b = v & 255;
  return 0.299 * r + 0.587 * g + 0.114 * b > 150 ? "#000" : "#fff";
}

function node(tag, attrs) {
  const e = document.createElementNS(NS, tag);
  for (const k of Object.keys(attrs)) if (attrs[k] != null) e.setAttribute(k, String(attrs[k]));
  return e;
}

// One pattern tile (units: user space of a pattern 0.2 wide), in `ink`.
export function patternNode(id, kind, ink, size = 0.2) {
  const p = node("pattern", { id, patternUnits: "userSpaceOnUse", width: size, height: size });
  const s = size, o = { stroke: ink, "stroke-width": s * 0.12, fill: "none", opacity: 0.55 };
  const add = (tag, a) => p.appendChild(node(tag, a));
  switch (kind) {
    case "dots": add("circle", { cx: s / 2, cy: s / 2, r: s * 0.16, fill: ink, opacity: 0.55 }); break;
    case "stripes": add("path", { d: `M0,${s} L${s},0`, ...o }); break;
    case "checks": add("rect", { x: 0, y: 0, width: s / 2, height: s / 2, fill: ink, opacity: 0.35 }); add("rect", { x: s / 2, y: s / 2, width: s / 2, height: s / 2, fill: ink, opacity: 0.35 }); break;
    case "waves": add("path", { d: `M0,${s / 2} Q${s / 4},${s * 0.2} ${s / 2},${s / 2} T${s},${s / 2}`, ...o }); break;
    case "rings": add("circle", { cx: s / 2, cy: s / 2, r: s * 0.28, ...o }); break;
    default: add("path", { d: `M${s / 2},0 V${s} M0,${s / 2} H${s}`, ...o });
  }
  return p;
}

function shapeNode(sh, fill) {
  const t = sh && sh.t;
  if (t === "rect") return node("rect", { x: num(sh.x), y: num(sh.y), width: num(sh.w), height: num(sh.h), fill });
  if (t === "circle") return node("circle", { cx: num(sh.cx), cy: num(sh.cy), r: num(sh.r), fill });
  if (t === "star") return node("polygon", { points: starPoints(num(sh.cx), num(sh.cy), num(sh.r), sh.points).map((p) => p.join(",")).join(" "), fill });
  if (t === "poly" && Array.isArray(sh.pts) && sh.pts.length >= 3) {
    return node("polygon", { points: sh.pts.filter((p) => Array.isArray(p) && p.length >= 2).map((p) => `${num(p[0])},${num(p[1])}`).join(" "), fill });
  }
  return null;
}

export function flagSVG(flag, { width = 120, paint = null, outlineOnly = false, marks = false, label = "" } = {}) {
  const f = flag || {};
  const ratio = Array.isArray(f.ratio) && f.ratio.length >= 2 && num(f.ratio[0]) > 0 && num(f.ratio[1]) > 0 ? f.ratio : [3, 2];
  const [rw, rh] = ratio, colors = f.colors || {};
  const s = node("svg", { viewBox: `0 0 ${rw} ${rh}`, width, height: Math.round((width * rh) / rw), class: "gc-flag", role: "img",
    "aria-label": label || (f.title ? String(f.title) : "Flag"), preserveAspectRatio: "xMidYMid meet" });
  const id = `gcf${++uid}`;
  const defs = node("defs", {});
  s.appendChild(defs);
  const clip = node("clipPath", { id: `${id}c` });
  clip.appendChild(node("rect", { x: 0, y: 0, width: rw, height: rh }));
  defs.appendChild(clip);
  const g = node("g", { "clip-path": `url(#${id}c)` });
  s.appendChild(g);
  g.appendChild(node("rect", { x: 0, y: 0, width: rw, height: rh, fill: "#fff", class: "gc-flag-bg" }));
  const pats = new Map();
  const patUrl = (name) => {
    const kind = patternFor(f, name);
    if (!kind) return null;
    if (!pats.has(name)) { const pid = `${id}p${pats.size}`; defs.appendChild(patternNode(pid, kind, inkOn(colors[name]), Math.max(rw, rh) / 14)); pats.set(name, pid); }
    return `url(#${pats.get(name)})`;
  };
  const thin = Math.max(rw, rh) / 120;
  for (const sh of Array.isArray(f.shapes) ? f.shapes : []) {
    if (!sh) continue;
    const painting = paint && sh.paint === true;
    const name = painting ? paint[sh.id] || null : sh.fill;
    const empty = outlineOnly || (painting && !name);
    const hex = colors[name] || (/^#[0-9a-f]{3,8}$/i.test(String(name || "")) ? name : "#ccc");
    const e = shapeNode(sh, empty ? "#fff" : hex);
    if (!e) continue;
    e.setAttribute("data-shape", sh.id || "");
    e.setAttribute("data-fill", empty ? "" : name || "");
    e.setAttribute("class", `gc-flag-shape${empty ? " gc-flag-empty" : ""}`);
    if (empty) { e.setAttribute("stroke", "#5a5a5a"); e.setAttribute("stroke-width", thin); e.setAttribute("stroke-dasharray", `${thin * 3} ${thin * 2}`); }
    g.appendChild(e);
    if (marks && painting && name) {
      const url = patUrl(name);
      if (url) { const m = e.cloneNode(false); m.setAttribute("fill", url); m.removeAttribute("data-shape"); m.setAttribute("class", "gc-flag-mark"); m.setAttribute("pointer-events", "none"); g.appendChild(m); }
    }
  }
  s.appendChild(node("rect", { x: thin / 2, y: thin / 2, width: rw - thin, height: rh - thin, fill: "none", stroke: "rgba(0,0,0,.25)", "stroke-width": thin, class: "gc-flag-edge" }));
  return s;
}
