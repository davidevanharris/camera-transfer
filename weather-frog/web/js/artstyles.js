// Art styles for the landscape scene. Every style draws the same animals and the same picture; what changes is how
// they are finished (paper, pigment, light) and how the movement is timed. Hand-made media are shot a pose at a time,
// so those styles hold each pose for a twelfth or an eighth of a second, and their surfaces "boil" a little between poses.
//
// fps: poses a second.  pic / canvas: CSS filters for the landscape picture and the animals.
// boil: how many seeds the moving surface cycles through (0 = none).  paper: how strongly the paper grain shows.
export const ART_STYLES = [
  { id: "storybook", name: "Storybook", about: "Soft, smooth picture-book shapes.", fps: 33, pic: "", canvas: "", boil: 0, paper: 0 },
  { id: "watercolor", name: "Watercolor", about: "Washes of paint on rough paper.", fps: 12, pic: "url(#wf-wash) saturate(.86) brightness(1.07) contrast(.94)",
    canvas: (n) => `url(#wf-wet${n}) saturate(.88) brightness(1.04)`, boil: 3, boilEvery: 5, paper: 0.55 },
  { id: "paper", name: "Paper cut-outs", about: "Cut paper shapes, moved by hand.", fps: 12, pic: "url(#wf-flat) contrast(1.04)",
    canvas: () => "drop-shadow(1.5px 3px 1.2px rgba(30,20,10,.42))", boil: 0, paper: 0.7 },
  { id: "clay", name: "Claymation", about: "Soft clay models, one pose at a time.", fps: 12, pic: "saturate(1.16) contrast(1.03) blur(.5px)",
    canvas: (n) => `url(#wf-clay${n}) saturate(1.12) drop-shadow(0 3px 2.5px rgba(20,12,6,.38))`, boil: 3, boilEvery: 1, paper: 0 },
  { id: "crayon", name: "Crayon", about: "Drawn with wax crayons.", fps: 8, pic: "url(#wf-wax) saturate(1.08)",
    canvas: (n) => `url(#wf-crayon${n}) saturate(1.08)`, boil: 3, boilEvery: 1, paper: 0.6 },
  { id: "photo", name: "Lifelike", about: "Lifelike pictures of each animal and its home, made for this app.", fps: 60, pic: "",
    canvas: () => "drop-shadow(0 1px 1.5px rgba(0,0,0,.2))", boil: 0, paper: 0, set: "photo" },
  { id: "ink", name: "Ink wash", about: "Brush and ink on paper.", fps: 12, pic: "url(#wf-wash) grayscale(1) sepia(.22) contrast(1.18) brightness(1.1)",
    canvas: (n) => `url(#wf-wet${n}) grayscale(1) sepia(.18) contrast(1.2)`, boil: 3, boilEvery: 6, paper: 0.6 },
  { id: "shadow", name: "Shadow puppets", about: "Dark shapes against a glowing screen.", fps: 12, pic: "sepia(.85) saturate(1.7) brightness(1.18) contrast(.9) blur(1.4px)",
    canvas: () => "brightness(0) opacity(.9) blur(.3px)", boil: 0, paper: 0.35 },
];
// "nature" was an earlier style; anyone who had picked it now gets the lifelike pictures.
export const artStyle = (id) => ART_STYLES.find((s) => s.id === (id === "nature" ? "photo" : id)) || ART_STYLES[0];

const SVG = `<svg id="wfArtDefs" width="0" height="0" style="position:absolute" aria-hidden="true" focusable="false"><defs>
<filter id="wf-wash" x="-4%" y="-4%" width="108%" height="108%" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency=".012" numOctaves="3" seed="4" result="n"/>
  <feDisplacementMap in="SourceGraphic" in2="n" scale="15" xChannelSelector="R" yChannelSelector="G" result="d"/>
  <feGaussianBlur in="d" stdDeviation=".7"/></filter>
<filter id="wf-flat" color-interpolation-filters="sRGB"><feComponentTransfer>
  <feFuncR type="discrete" tableValues=".05 .22 .4 .58 .76 .94"/><feFuncG type="discrete" tableValues=".05 .22 .4 .58 .76 .94"/><feFuncB type="discrete" tableValues=".05 .22 .4 .58 .76 .94"/></feComponentTransfer></filter>
<filter id="wf-wax" x="-3%" y="-3%" width="106%" height="106%" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency=".035" numOctaves="2" seed="7" result="n"/>
  <feDisplacementMap in="SourceGraphic" in2="n" scale="6" xChannelSelector="R" yChannelSelector="G" result="d"/>
  <feTurbulence type="fractalNoise" baseFrequency=".75" numOctaves="1" seed="9" result="t"/>
  <feColorMatrix in="t" type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 0 -1.5 .98" result="m"/>
  <feComposite in="m" in2="d" operator="in" result="specks"/>
  <feMerge><feMergeNode in="d"/><feMergeNode in="specks"/></feMerge></filter>
${[0, 1, 2].map((i) => `
<filter id="wf-wet${i}" x="-6%" y="-6%" width="112%" height="112%" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency=".028" numOctaves="2" seed="${11 + i * 7}" result="n"/>
  <feDisplacementMap in="SourceGraphic" in2="n" scale="6.5" xChannelSelector="R" yChannelSelector="G" result="d"/>
  <feGaussianBlur in="d" stdDeviation="2.2" result="soft"/>
  <feComponentTransfer in="soft" result="bleed"><feFuncA type="linear" slope=".55"/></feComponentTransfer>
  <feMerge><feMergeNode in="bleed"/><feMergeNode in="d"/></feMerge></filter>
<filter id="wf-clay${i}" x="-6%" y="-6%" width="112%" height="112%" color-interpolation-filters="sRGB">
  <feGaussianBlur in="SourceAlpha" stdDeviation="2.4" result="b"/>
  <feSpecularLighting in="b" surfaceScale="9" specularConstant=".42" specularExponent="46" lighting-color="#fff6ea" result="s"><feDistantLight azimuth="225" elevation="52"/></feSpecularLighting>
  <feComposite in="s" in2="SourceAlpha" operator="in" result="shine"/>
  <feTurbulence type="fractalNoise" baseFrequency=".11" numOctaves="2" seed="${3 + i * 5}" result="n"/>
  <feDisplacementMap in="SourceGraphic" in2="n" scale="1.7" xChannelSelector="R" yChannelSelector="G" result="g"/>
  <feComposite in="g" in2="shine" operator="arithmetic" k1="0" k2="1" k3=".8" k4="0"/></filter>
<filter id="wf-crayon${i}" x="-6%" y="-6%" width="112%" height="112%" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency=".045" numOctaves="2" seed="${5 + i * 9}" result="n"/>
  <feDisplacementMap in="SourceGraphic" in2="n" scale="3.6" xChannelSelector="R" yChannelSelector="G" result="d"/>
  <feTurbulence type="fractalNoise" baseFrequency=".8" numOctaves="1" seed="${2 + i * 3}" result="t"/>
  <feColorMatrix in="t" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 -2.4 1.75" result="m"/>
  <feComposite in="d" in2="m" operator="in" result="tooth"/>
  <feComponentTransfer in="d" result="under"><feFuncA type="linear" slope=".6"/></feComponentTransfer>
  <feMerge><feMergeNode in="under"/><feMergeNode in="tooth"/></feMerge></filter>`).join("")}
</defs></svg>`;
const GRAIN = "url(\"data:image/svg+xml;utf8," + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="220" height="220"><filter id="g"><feTurbulence type="fractalNoise" baseFrequency=".9" numOctaves="2" seed="8"/><feColorMatrix type="matrix" values="0 0 0 0 .5  0 0 0 0 .44  0 0 0 0 .36  0 0 0 .55 0"/></filter><rect width="220" height="220" fill="#fbf6ea"/><rect width="220" height="220" filter="url(#g)"/></svg>`) + "\")";

let boilAt = 0, boilN = 0;
// Puts a style on the scene: filters on the picture and the animals, and a sheet of paper grain over both.
export function applyArtStyle(id, { night = false } = {}) {
  const st = artStyle(id), land = document.getElementById("land"), pic = document.getElementById("landPic"), canvas = document.getElementById("critterCanvas");
  if (!land) return st;
  if (st.id !== "storybook" && !document.getElementById("wfArtDefs")) document.body.insertAdjacentHTML("beforeend", SVG);
  land.dataset.art = st.id;
  if (pic) pic.style.filter = [st.pic, night ? "brightness(.62) saturate(.8) hue-rotate(-8deg)" : ""].filter(Boolean).join(" ");
  if (canvas) canvas.style.filter = [typeof st.canvas === "function" ? st.canvas(boilN % 3) : st.canvas, night ? "brightness(.82) saturate(.9)" : ""].filter(Boolean).join(" ");
  // The paper lies over the picture only: above it the app shows its own sky.
  let sheet = document.getElementById("wfPaper");
  if (!sheet && st.paper) {
    sheet = document.createElement("div"); sheet.id = "wfPaper"; sheet.setAttribute("aria-hidden", "true");
    land.appendChild(sheet);
  }
  if (sheet) {
    sheet.style.cssText = `position:absolute;left:0;width:100%;top:${pic ? pic.style.top || "0px" : "0px"};height:${pic ? pic.style.height || "100%" : "100%"};pointer-events:none;z-index:5;` +
      `background:${GRAIN};mix-blend-mode:multiply;opacity:${night ? st.paper * 0.45 : st.paper};display:${st.paper ? "block" : "none"}`;
    // The picture's sky is see-through (the app's own sky shows there), so the paper is cut to the picture's shape.
    cutPaper(sheet, pic);
    // The picture can change after this (a second try, or the drawn landscape in place of a lifelike one that failed):
    // the paper is cut again to whatever picture did load, so it is never left masked by one that did not.
    if (pic && !pic.dataset.wfPaperWired) { pic.dataset.wfPaperWired = "1"; pic.addEventListener("load", () => { const sh = document.getElementById("wfPaper"); if (sh) cutPaper(sh, pic); }); }
  }
  return st;
}
function cutPaper(sheet, pic) {
  const src = pic && pic.getAttribute("src");
  if (!src) return;
  const m = `url("${src}")`;
  if (sheet.style.maskImage === m || sheet.style.webkitMaskImage === m) return;
  sheet.style.webkitMaskImage = m; sheet.style.maskImage = m; sheet.style.webkitMaskSize = "100% 100%"; sheet.style.maskSize = "100% 100%";
}
// Called for every pose that is drawn: moves the surface on to its next seed when the style's surface boils.
export function boilArtStyle(id, night) {
  const st = artStyle(id); if (!st.boil || typeof st.canvas !== "function") return;
  if (++boilAt < (st.boilEvery || 1)) return;
  boilAt = 0; boilN = (boilN + 1) % st.boil;
  const canvas = document.getElementById("critterCanvas");
  if (canvas) canvas.style.filter = [st.canvas(boilN), night ? "brightness(.82) saturate(.9)" : ""].filter(Boolean).join(" ");
}
