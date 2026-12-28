// mesh3d: a small true-3D animal renderer. It loads a rigged model made by web/tools/build3d.py,
// bends it with a skeleton on the graphics chip (WebGL 1, also fine with software rendering) and
// draws it with soft lighting on a see-through background. No other libraries are used.
// Nothing here reads a clock or rolls dice: the same inputs always give the same picture.
//
// Model frame (right-handed): X = forward (toward the head), Y = up, Z = the animal's right side.
// The X extent is 1 and the lowest point rests on y = 0. With view yaw 0 the animal faces right and
// shows its right flank; raising yaw turns its head toward the viewer (90 = face on, 180 = facing left).
//
// Skeletons, by the model's plan (L = the animal's left = -Z, R = +Z):
//   walker, hopper: pelvis (root), spine, chest, neck, head, then upper / lower / foot for legs FL, FR, HL, HR.
//                   A hopper's hind leg is a Z: thigh (hip to knee), shin (knee to hock), foot (hock to toes).
//   frog:           pelvis (root), spine, head, arms AL / AR (_upper, _lower, _hand), hind legs LL / LR (_thigh, _shin, _foot).
//   bat:            body (root), head, wings WL / WR (_arm, _fore, _hand), legs LL_leg, LR_leg.
//
// ---- <id>.w3d.bin layout (little-endian; must agree with web/tools/build3d.py) ----
// Sections follow each other in this order. Each section starts on a multiple of 4 bytes
// (zero padding in between). V = corner count, T = triangle count; both are in the json,
// together with the exact byte offset of every section ("layout").
//   1. positions  float32 x 3 x V   x, y, z in the model frame
//   2. normals    int8    x 3 x V   unit normal times 127
//   3. colours    uint8   x 3 x V   red, green, blue
//   4. joints     uint8   x 4 x V   bone numbers, strongest first
//   5. weights    uint8   x 4 x V   bone weights, each row adds up to exactly 255
//   6. indices    uint16 x 3 x T    (uint32 when V > 65535; see "indexType" in the json)

const TAU = Math.PI * 2, DEG = Math.PI / 180;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = (t) => { t = clamp(t, 0, 1); return t * t * (3 - 2 * t); };
const frac = (v) => v - Math.floor(v);
const wrap = (a) => { a = (a + Math.PI) % TAU; if (a < 0) a += TAU; return a - Math.PI; };   // angle into -180..180 degrees
// A value that changes over a cycle: keys = [[place in cycle, value], ...] in rising order, eased in between.
function keyed(keys, u) {
  if (u <= keys[0][0]) return keys[0][1];
  for (let i = 1; i < keys.length; i++) {
    if (u <= keys[i][0]) { const a = keys[i - 1], b = keys[i]; return lerp(a[1], b[1], smooth((u - a[0]) / (b[0] - a[0] || 1))); }
  }
  return keys[keys.length - 1][1];
}

// ---------------------------------------------------------------- small maths helpers
// Quaternions are [x, y, z, w]. Matrices are 16 numbers, column after column (as WebGL wants them).
export function quatAxisAngle(x, y, z, angle) {
  const len = Math.hypot(x, y, z) || 1, s = Math.sin(angle / 2) / len;
  return [x * s, y * s, z * s, Math.cos(angle / 2)];
}
export const quatX = (a) => [Math.sin(a / 2), 0, 0, Math.cos(a / 2)];
export const quatY = (a) => [0, Math.sin(a / 2), 0, Math.cos(a / 2)];
export const quatZ = (a) => [0, 0, Math.sin(a / 2), Math.cos(a / 2)];
export const quatConj = (q) => [-q[0], -q[1], -q[2], q[3]];
// The turn "b first, then a".
export function quatMul(a, b) {
  return [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
  ];
}
const unit = (v) => { const l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; };
// The shortest turn that carries direction a onto direction b (both of length 1).
export function quatFromTo(a, b) {
  const d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  if (d > 0.999999) return [0, 0, 0, 1];
  if (d < -0.999999) {                                   // opposite: half a turn about any axis square to a
    const ax = Math.abs(a[2]) < 0.9 ? unit([a[1], -a[0], 0]) : unit([0, a[2], -a[1]]);
    return [ax[0], ax[1], ax[2], 0];
  }
  const q = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0], 1 + d];
  const l = Math.hypot(q[0], q[1], q[2], q[3]);
  return [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
}
// Part of the way (t = 0..1) from turn a to turn b.
export function quatSlerp(a, b, t) {
  let d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3], s = 1;
  if (d < 0) { d = -d; s = -1; }
  let ka = 1 - t, kb = t;
  if (d < 0.9995) { const th = Math.acos(d), sn = Math.sin(th); ka = Math.sin((1 - t) * th) / sn; kb = Math.sin(t * th) / sn; }
  const q = [ka * a[0] + kb * s * b[0], ka * a[1] + kb * s * b[1], ka * a[2] + kb * s * b[2], ka * a[3] + kb * s * b[3]];
  const l = Math.hypot(q[0], q[1], q[2], q[3]) || 1;
  return [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
}
// A matrix that turns by quaternion q around the point `pivot` and then moves by t.
// out (optional): 16 numbers to write the answer into, for a caller that makes many (every slot is written).
export function m4rigid(q, pivot, t, out) {
  const x = q[0], y = q[1], z = q[2], w = q[3], m = out || new Float32Array(16);
  m[3] = m[7] = m[11] = 0;
  m[0] = 1 - 2 * (y * y + z * z); m[1] = 2 * (x * y + w * z); m[2] = 2 * (x * z - w * y);
  m[4] = 2 * (x * y - w * z); m[5] = 1 - 2 * (x * x + z * z); m[6] = 2 * (y * z + w * x);
  m[8] = 2 * (x * z + w * y); m[9] = 2 * (y * z - w * x); m[10] = 1 - 2 * (x * x + y * y);
  const px = pivot[0], py = pivot[1], pz = pivot[2];
  m[12] = px + (t ? t[0] : 0) - (m[0] * px + m[4] * py + m[8] * pz);
  m[13] = py + (t ? t[1] : 0) - (m[1] * px + m[5] * py + m[9] * pz);
  m[14] = pz + (t ? t[2] : 0) - (m[2] * px + m[6] * py + m[10] * pz);
  m[15] = 1;
  return m;
}
// out[oo..] = a[ao..] times b[bo..]  (apply b first, then a). `out` must not be the same slot as a or b.
function m4mulInto(out, oo, a, ao, b, bo) {
  for (let c = 0; c < 4; c++) {
    for (let r = 0; r < 4; r++) {
      let s = 0;
      for (let k = 0; k < 4; k++) s += a[ao + k * 4 + r] * b[bo + c * 4 + k];
      out[oo + c * 4 + r] = s;
    }
  }
}
// The reverse of a matrix that only turns and moves (no scaling). `o` is where the matrix starts in m.
export function m4rigidInverse(m, o = 0) {
  const r = new Float32Array(16);
  for (let c = 0; c < 3; c++) for (let k = 0; k < 3; k++) r[c * 4 + k] = m[o + k * 4 + c];
  const tx = m[o + 12], ty = m[o + 13], tz = m[o + 14];
  r[12] = -(r[0] * tx + r[4] * ty + r[8] * tz);
  r[13] = -(r[1] * tx + r[5] * ty + r[9] * tz);
  r[14] = -(r[2] * tx + r[6] * ty + r[10] * tz);
  r[15] = 1;
  return r;
}
export function m4point(m, p) {
  return [
    m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
    m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
    m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14],
  ];
}

// ---------------------------------------------------------------- loading
const KINDS = { float32: [Float32Array, 4], int8: [Int8Array, 1], uint8: [Uint8Array, 1], uint16: [Uint16Array, 2], uint32: [Uint32Array, 4] };
const WANTED = [["positions", "float32", 3], ["normals", "int8", 3], ["colours", "uint8", 3], ["joints", "uint8", 4], ["weights", "uint8", 4], ["indices", null, 3]];

// Builds a model from the parsed json and the bytes of the .bin file. Throws a clear error if they do not fit.
// Version 2 files can carry a skin picture: `picture` is that picture, already loaded (an image element or
// anything else WebGL can read); model.uvs then says where each corner sits in it. Without a picture (or for
// a version 1 file) the model is drawn with its plain corner colours.
export function parseW3D(meta, buffer, picture) {
  if (!meta || meta.format !== "w3d" || (meta.version !== 1 && meta.version !== 2)) throw new Error("w3d: not a version 1 or 2 model description");
  const V = meta.counts.vertices, T = meta.counts.triangles, model = { meta, bones: meta.bones, legs: meta.legs || [], uvs: null, picture: null };
  if (buffer.byteLength !== meta.binBytes) throw new Error("w3d: the .bin file has " + buffer.byteLength + " bytes, the json expects " + meta.binBytes);
  for (const [name, kind, comps] of WANTED) {
    const part = meta.layout.find((s) => s.name === name);
    if (!part) throw new Error("w3d: section " + name + " is missing");
    const type = kind || meta.indexType, count = name === "indices" ? T : V, [Ctor, size] = KINDS[type] || [];
    if (!Ctor || part.type !== type || part.components !== comps || part.count !== count || part.bytes !== count * comps * size)
      throw new Error("w3d: section " + name + " does not match the agreed layout");
    if (part.offset % 4 !== 0 || part.offset + part.bytes > buffer.byteLength) throw new Error("w3d: section " + name + " is out of place");
    model[name] = new Ctor(buffer, part.offset, count * comps);
  }
  if (meta.version >= 2 && meta.texture) {
    const part = meta.layout.find((s) => s.name === "uvs");
    if (!part || part.type !== "uint16" || part.components !== 2 || part.count !== V || part.bytes !== V * 4 || part.offset % 4 !== 0 || part.offset + part.bytes > buffer.byteLength)
      throw new Error("w3d: the model names a skin picture but its section uvs is missing or does not match the agreed layout");
    model.uvs = new Uint16Array(buffer, part.offset, V * 2);
    model.picture = picture || null;
  }
  if (!Array.isArray(meta.bones) || meta.bones.length !== meta.counts.bones || !meta.bones.length) throw new Error("w3d: bad bone list");
  meta.bones.forEach((b, i) => { if (b.parent >= i) throw new Error("w3d: bone " + i + " comes before its parent"); });
  return model;
}
// Loads a picture from an address (a file beside the model, or a "data:" address). Answers null if it cannot
// be loaded: the model is then drawn with its plain corner colours.
export function loadPicture(url) {
  return new Promise((resolve) => {
    if (typeof Image === "undefined") { resolve(null); return; }
    const img = new Image();
    img.onload = () => {
      if (!(img.width > 0 && img.height > 0)) { resolve(null); return; }
      // The picture is unpacked now, in the background, so the first drawing of the animal does not have to wait
      // for it. Whatever comes of that (or if it takes too long) the picture is handed over all the same.
      let done = false;
      const finish = () => { if (!done) { done = true; resolve(img); } };
      try {
        if (typeof img.decode === "function" && typeof setTimeout === "function") { img.decode().then(finish, finish); setTimeout(finish, 1500); }
        else finish();
      } catch (e) { finish(); }
    };
    img.onerror = () => resolve(null);
    img.src = url;
  });
}
// Fetches <dir>/<id>.w3d.json and <dir>/<id>.w3d.bin, and the skin picture the json names (if any).
export async function loadW3D(dir, id) {
  const folder = String(dir).replace(/\/?$/, "/"), base = folder + id + ".w3d.";
  const get = async (url) => { const r = await fetch(url); if (!r.ok) throw new Error("w3d: could not load " + url + " (" + r.status + ")"); return r; };
  // The description and the mesh are asked for together, and the skin picture as soon as the description names it,
  // so the model arrives in the time of its slowest file and not of all three one after the other.
  const mesh = get(base + "bin").then((r) => r.arrayBuffer());
  mesh.catch(() => {});                                   // (if the description fails first, this failure is not left unheard)
  const meta = await (await get(base + "json")).json();
  const file = meta && meta.texture && typeof meta.texture.file === "string" && /^[A-Za-z0-9.-]+$/.test(meta.texture.file) ? meta.texture.file : null;
  const picture = file ? loadPicture(folder + file) : null;   // (loadPicture never fails: it answers null)
  return parseW3D(meta, await mesh, await picture);
}

// ---------------------------------------------------------------- poses
// A pose is one entry per bone: { q: [x, y, z, w], t: [x, y, z] }. q turns the bone (and everything hanging
// from it) around the bone's own joint, t then moves it. Both are measured from the model's resting shape.
export function restPose(model) {
  return model.bones.map(() => ({ q: [0, 0, 0, 1], t: [0, 0, 0] }));
}
// Works out, for every bone, the matrix that carries a corner from its resting place to its posed place.
const LOCAL = new Float32Array(16), NO_TURN = [0, 0, 0, 1];      // one bone's own matrix, used again for every bone (nothing is kept in it)
export function boneMatrices(model, pose, out) {
  const bones = model.bones, n = bones.length;
  out = out || new Float32Array(n * 16);
  for (let i = 0; i < n; i++) {
    const b = bones[i], p = pose && pose[i], local = m4rigid(p && p.q ? p.q : NO_TURN, b.head, p && p.t, LOCAL);
    if (b.parent >= 0) m4mulInto(out, i * 16, out, b.parent * 16, local, 0); else out.set(local, i * 16);
  }
  return out;
}
function boneIndex(model, name) {
  const i = model.bones.findIndex((b) => b.name === name);
  if (i < 0) throw new Error("mesh3d: bone " + name + " is missing (is this the right plan for this model?)");
  return i;
}
const boneDir = (b) => unit([b.tail[0] - b.head[0], b.tail[1] - b.head[1], b.tail[2] - b.head[2]]);

// ---------------------------------------------------------------- drawing
// SWELL (when the device has room for one more number per bone): every bone can puff its skin out a little along
// the surface, the breathing of the rib cage and belly. vY: how high the posed point is above the ground (y = 0).
const VERTEX_SHADER = `
attribute vec3 aPos;
attribute vec3 aNor;
attribute vec3 aCol;
attribute vec4 aJnt;
attribute vec4 aWgt;
attribute vec2 aUV;
uniform mat4 uBones[NB];
uniform mat4 uView;
#if SWELL
uniform float uSwell[NB];
#endif
varying vec3 vCol;
varying vec3 vNor;
varying vec2 vUV;
varying vec3 vRest;
varying float vY;
void main() {
  int j0 = int(aJnt.x + 0.5), j1 = int(aJnt.y + 0.5), j2 = int(aJnt.z + 0.5), j3 = int(aJnt.w + 0.5);
  mat4 m = aWgt.x * uBones[j0] + aWgt.y * uBones[j1] + aWgt.z * uBones[j2] + aWgt.w * uBones[j3];
  vec4 p = m * vec4(aPos, 1.0);
  vNor = (m * vec4(aNor, 0.0)).xyz;
#if SWELL
  float swell = aWgt.x * uSwell[j0] + aWgt.y * uSwell[j1] + aWgt.z * uSwell[j2] + aWgt.w * uSwell[j3];
  p.xyz += normalize(vNor + vec3(0.0, 0.0001, 0.0)) * swell;
#endif
  vCol = aCol;
  vUV = aUV;
  vRest = aPos;
  vY = p.y;
  gl_Position = uView * vec4(p.xyz, 1.0);
}`;
// The colour of a point: the skin picture (or the plain corner colour), lit softly from the sky and the ground
// with one gentle key light, a little darker underneath, a faint light edge against the background, and a
// very fine grain so fur and skin do not look like plastic. The grain is worked out from where the point sits
// on the resting animal, so it travels with the skin and never crawls or flickers.
const FRAGMENT_SHADER = `
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
varying vec3 vCol;
varying vec3 vNor;
varying vec2 vUV;
varying vec3 vRest;
varying float vY;
uniform sampler2D uTex;
uniform float uOcc;
uniform float uUseTex;
uniform float uGrain;
uniform float uUnder;
uniform vec3 uKeyDir;
uniform vec3 uKeyCol;
uniform vec3 uSky;
uniform vec3 uGround;
uniform vec3 uEye;
uniform vec3 uRim;
float hash(vec3 p) {
  p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
  p *= 17.0;
  return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float noise(vec3 p) {
  vec3 i = floor(p);
  vec3 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(hash(i), hash(i + vec3(1.0, 0.0, 0.0)), f.x), mix(hash(i + vec3(0.0, 1.0, 0.0)), hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
             mix(mix(hash(i + vec3(0.0, 0.0, 1.0)), hash(i + vec3(1.0, 0.0, 1.0)), f.x), mix(hash(i + vec3(0.0, 1.0, 1.0)), hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}
void main() {
  vec3 n = normalize(vNor);
  vec3 base = mix(vCol, texture2D(uTex, vUV).rgb, uUseTex);
  vec3 light = mix(uGround, uSky, n.y * 0.5 + 0.5) + uKeyCol * max(dot(n, uKeyDir), 0.0);
  light *= mix(uUnder, 1.0, smoothstep(-0.9, -0.1, n.y));
  // contact shade: skin close to the ground (paws, a belly lying down) gets a little less of the sky
  light *= 1.0 - uOcc * (1.0 - smoothstep(0.0, 0.09, vY)) * (1.0 - 0.4 * smoothstep(-0.6, 0.2, n.y));
  float edge = 1.0 - abs(dot(n, uEye));
  float rim = edge * edge * edge * clamp(n.y * 0.5 + 0.6, 0.0, 1.0);
  float grain = 0.0;
  if (uGrain > 0.0) grain = (noise(vRest * 140.0) - 0.5) * 0.6 + (noise(vRest * 45.0) - 0.5) * 0.4;
  gl_FragColor = vec4(base * light * (1.0 + uGrain * grain) + uRim * rim, 1.0);
}`;

// The light: soft light from the sky above, a little bounced back from the ground, plus one gentle
// key light from the upper left in front. The skin picture already carries the photo's own shading, so
// all of this is kept mild. under: how bright the underside stays (1 = no darkening). rim: the light edge
// against the background. grain: strength of the fine fur / skin grain (0 = none).
// occlusion: how much the skin right by the ground is shaded (0 = none).
export const LIGHT = { sky: [0.98, 0.98, 1.0], ground: [0.7, 0.68, 0.66], key: [0.22, 0.21, 0.18], keyFrom: [-0.45, 0.75, 0.6],
  under: 0.9, rim: [0.11, 0.105, 0.1], grain: 0.06, occlusion: 0.2 };
// How much each bone of the body takes part in a breath (view.breathe in Mesh3D.draw): the rib cage most, the belly
// and flanks less, the neck a little. Bones not named here do not breathe.
const BREATH_SHARE = { chest: 1, spine: 0.8, pelvis: 0.3, neck: 0.25, body: 1 };
const ATTRIBUTES = ["aPos", "aNor", "aCol", "aJnt", "aWgt", "aUV"];   // every model's program uses the same input slots, in this order

// The colour that stands for bone number i in the rig-check drawings: neighbouring numbers get very different
// colours (the hue steps round the colour wheel by the golden angle, and the brightness alternates).
export function boneColour(i) {
  const h = ((i * 137.508) % 360) / 60, v = i % 2 ? 235 : 170, x = v * (1 - Math.abs((h % 2) - 1)), lo = 40;
  const rgb = h < 1 ? [v, x, 0] : h < 2 ? [x, v, 0] : h < 3 ? [0, v, x] : h < 4 ? [0, x, v] : h < 5 ? [x, 0, v] : [v, 0, x];
  return rgb.map((c) => Math.round(lo + c * (255 - lo) / 255));
}

// The drawing program (the two shaders, put together) is the same for every model with the same number of bones,
// so it is made once for each graphics context and shared: only the first animal waits for the shaders to be
// built, and an animal that comes back after its graphics memory was given back does not wait again. A program
// costs next to nothing to keep, so it stays for the life of its context; a context that was lost and came back
// has forgotten it (isProgram says so) and it is made afresh.
const PROGRAMS = typeof WeakMap === "function" ? new WeakMap() : null;
function programFor(gl, nb, swell) {
  const key = nb + (swell ? "s" : "p"), share = PROGRAMS && typeof gl.isProgram === "function";
  let kept = share ? PROGRAMS.get(gl) : null;
  if (share && !kept) PROGRAMS.set(gl, kept = new Map());
  const had = kept && kept.get(key);
  if (had) { if (gl.isProgram(had.program)) return had; kept.delete(key); }
  const shaders = [];
  let prog = null;
  try {
    const shader = (type, src) => {
      const s = gl.createShader(type);
      if (!s) throw new Error("mesh3d: no shader could be made (is the graphics context lost?)");
      shaders.push(s);
      gl.shaderSource(s, src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error("mesh3d: shader did not compile: " + gl.getShaderInfoLog(s));
      return s;
    };
    prog = gl.createProgram();
    if (!prog) throw new Error("mesh3d: no program could be made (is the graphics context lost?)");
    gl.attachShader(prog, shader(gl.VERTEX_SHADER, "#define NB " + nb + "\n#define SWELL " + (swell ? 1 : 0) + "\n" + VERTEX_SHADER));
    gl.attachShader(prog, shader(gl.FRAGMENT_SHADER, FRAGMENT_SHADER));
    ATTRIBUTES.forEach((name, slot) => gl.bindAttribLocation(prog, slot, name));
    gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error("mesh3d: shaders did not link: " + gl.getProgramInfoLog(prog));
    const made = { program: prog, shaders, uniform: {}, uSwell: null, locs: {} };
    for (const name of ["uBones[0]", "uView", "uKeyDir", "uKeyCol", "uSky", "uGround", "uEye", "uRim", "uTex", "uUseTex", "uGrain", "uUnder", "uOcc"]) {
      made.uniform[name] = gl.getUniformLocation(prog, name);
      if (!made.uniform[name]) throw new Error("mesh3d: shader value " + name + " not found");
    }
    made.uSwell = swell ? gl.getUniformLocation(prog, "uSwell[0]") : null;
    for (const name of ATTRIBUTES) made.locs[name] = gl.getAttribLocation(prog, name);
    if (kept) kept.set(key, made);
    return made;
  } catch (e) {
    // anything made before the failure is given back at once
    try { if (prog) gl.deleteProgram(prog); for (const s of shaders) gl.deleteShader(s); } catch (e2) { /* a lost context has already let go of everything */ }
    throw e;
  }
}

export class Mesh3D {
  // canvas: the canvas to draw on (it gets its own WebGL context). model: from loadW3D / parseW3D.
  constructor(canvas, model) {
    this.canvas = canvas; this.model = model; this.disposed = false;
    this.attribs = []; this.boneColours = null; this.uvBuf = null; this.texture = null; this.indexBuf = null; this.program = null;
    const opts = { alpha: true, premultipliedAlpha: true, antialias: true, depth: true, preserveDrawingBuffer: true };
    const gl = this.gl = canvas.getContext("webgl", opts) || canvas.getContext("experimental-webgl", opts);
    if (!gl) throw new Error("mesh3d: this device could not start WebGL");
    if (gl.isContextLost && gl.isContextLost()) throw new Error("mesh3d: the graphics context is lost just now");
    // Anything made before a failure is given back at once, so a model that cannot be set up leaks nothing.
    try { this.setUp(gl, model); } catch (e) { this.dispose(); throw e; }
  }
  setUp(gl, model) {
    const nb = model.bones.length, room = gl.getParameter(gl.MAX_VERTEX_UNIFORM_VECTORS) || 128;
    if (nb * 4 + 8 > room) throw new Error("mesh3d: too many bones (" + nb + ") for this device");
    // Breathing needs one more number per bone; a device without the room simply draws without it.
    this.swellOK = nb * 5 + 10 <= room;
    const made = programFor(gl, nb, this.swellOK), prog = this.program = made.program;      // shared with the other models (see programFor)
    gl.useProgram(prog);
    this.uniform = made.uniform;
    this.uSwell = made.uSwell;
    if (!this.uSwell) this.swellOK = false;
    this.swell = new Float32Array(nb);
    this.breathShare = model.bones.map((b) => BREATH_SHARE[b.name] || 0);
    // one buffer per kind of corner data: [shader name, data, numbers per corner, number type, scaled to 0..1 / -1..1]
    for (const [name, data, size, type, norm] of [
      ["aPos", model.positions, 3, gl.FLOAT, false], ["aNor", model.normals, 3, gl.BYTE, true], ["aCol", model.colours, 3, gl.UNSIGNED_BYTE, true],
      ["aJnt", model.joints, 4, gl.UNSIGNED_BYTE, false], ["aWgt", model.weights, 4, gl.UNSIGNED_BYTE, true],
    ]) {
      const loc = made.locs[name];
      if (!(loc >= 0)) throw new Error("mesh3d: shader input " + name + " not found");
      const buf = gl.createBuffer();
      if (!buf) throw new Error("mesh3d: no buffer could be made (is the graphics context lost?)");
      this.attribs.push({ name, loc, buf, size, type, norm });
      gl.bindBuffer(gl.ARRAY_BUFFER, buf); gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
    }
    this.boneColours = null;             // made the first time a drawing asks for the "which bone" colours
    // The skin picture, if the model has one and it was loaded; otherwise a single white dot stands in and
    // the plain corner colours are used.
    this.uvLoc = made.locs.aUV;
    this.uvBuf = null; this.skinned = false;
    this.texture = gl.createTexture();
    gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, this.texture);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false); gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 1, 1, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255]));
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    if (model.uvs && model.picture && this.uvLoc >= 0) {
      try {
        const pic = model.picture, w = pic.width, h = pic.height, pow2 = (v) => v > 0 && (v & (v - 1)) === 0;
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, pic);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        if (pow2(w) && pow2(h)) { gl.generateMipmap(gl.TEXTURE_2D); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); }
        else gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        if (gl.getError() !== gl.NO_ERROR) throw new Error("the skin picture was refused");
        this.uvBuf = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, this.uvBuf); gl.bufferData(gl.ARRAY_BUFFER, model.uvs, gl.STATIC_DRAW);
        this.skinned = true;
      } catch (e) {
        // the picture could not be used on this device: fall back to the white dot and the corner colours
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 1, 1, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255]));
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        this.uvBuf = null; this.skinned = false;
      }
    }
    // the fine grain needs exact arithmetic in the colour program; where the device has none it is left out
    const exact = gl.getShaderPrecisionFormat ? gl.getShaderPrecisionFormat(gl.FRAGMENT_SHADER, gl.HIGH_FLOAT) : null;
    this.grainOK = !!(exact && exact.precision > 0);
    this.indexType = gl.UNSIGNED_SHORT;
    if (model.indices instanceof Uint32Array) {
      if (!gl.getExtension("OES_element_index_uint")) throw new Error("mesh3d: this device cannot draw models with more than 65535 corners");
      this.indexType = gl.UNSIGNED_INT;
    }
    this.indexBuf = gl.createBuffer(); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.indexBuf); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, model.indices, gl.STATIC_DRAW);
    this.count = model.indices.length;
    this.mats = new Float32Array(nb * 16);
    this.viewMat = new Float32Array(16);
    const err = gl.getError();
    if (err !== gl.NO_ERROR) throw new Error("mesh3d: the model could not be set up (WebGL error " + err + ")");
  }
  // Is the graphics context gone (the device took the graphics memory back)? Nothing can be drawn until it returns.
  lost() { return this.disposed || !this.gl || (this.gl.isContextLost ? this.gl.isContextLost() : false); }
  // Draws the animal. pose: see restPose (null = resting shape).
  // view: { yaw, pitch (radians), scale (share of the canvas height that one model unit covers),
  //         center: [x, y, z] (the model point shown at the middle of the canvas),
  //         bones: true to colour every corner by its strongest bone instead of its own colour (for checking a rig),
  //         breathe: how far the rib cage is puffed out just now (model units, about 0.005 at most; 0 = resting),
  //         occlusion: how much skin close to the ground is shaded (default LIGHT.occlusion; 0 when off the ground) }.
  draw(pose, view = {}) {
    if (this.disposed) throw new Error("mesh3d: this model was put away");
    const gl = this.gl, u = this.uniform;
    if (gl.isContextLost && gl.isContextLost()) throw new Error("mesh3d: the graphics context is lost");
    // The drawing buffer can be smaller than the canvas asks for (a device short of memory): draw into all of it.
    const w = gl.drawingBufferWidth || this.canvas.width, h = gl.drawingBufferHeight || this.canvas.height;
    if (!(w > 0 && h > 0)) throw new Error("mesh3d: the canvas has no size");
    const yaw = view.yaw || 0, pitch = view.pitch || 0, scale = view.scale || 0.8, c = view.center || [0, 0.4, 0];
    // turn the model (yaw around the upright axis, then pitch to look from above), about `center`
    const R = m4rigid(quatMul(quatX(pitch), quatY(-yaw)), [0, 0, 0], null);
    const sx = 2 * scale * (h / w), sy = 2 * scale, sz = -0.2, V = this.viewMat;      // nearer things get a smaller depth; room for 5 units either way
    for (let col = 0; col < 3; col++) { V[col * 4] = R[col * 4] * sx; V[col * 4 + 1] = R[col * 4 + 1] * sy; V[col * 4 + 2] = R[col * 4 + 2] * sz; V[col * 4 + 3] = 0; }
    V[12] = -(V[0] * c[0] + V[4] * c[1] + V[8] * c[2]);
    V[13] = -(V[1] * c[0] + V[5] * c[1] + V[9] * c[2]);
    V[14] = -(V[2] * c[0] + V[6] * c[1] + V[10] * c[2]);
    V[15] = 1;
    // the key light stays where it is for the viewer, so it is turned back into the model's frame
    const k = LIGHT.keyFrom, kl = Math.hypot(k[0], k[1], k[2]), key = [0, 0, 0];
    for (let i = 0; i < 3; i++) key[i] = (R[i * 4] * k[0] + R[i * 4 + 1] * k[1] + R[i * 4 + 2] * k[2]) / kl;
    boneMatrices(this.model, pose, this.mats);

    gl.viewport(0, 0, w, h);
    gl.clearColor(0, 0, 0, 0); gl.clearDepth(1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LEQUAL); gl.disable(gl.CULL_FACE); gl.disable(gl.BLEND);
    gl.useProgram(this.program);
    gl.uniformMatrix4fv(u["uBones[0]"], false, this.mats);
    gl.uniformMatrix4fv(u.uView, false, V);
    gl.uniform3fv(u.uKeyDir, key); gl.uniform3fv(u.uKeyCol, LIGHT.key); gl.uniform3fv(u.uSky, LIGHT.sky); gl.uniform3fv(u.uGround, LIGHT.ground);
    // the direction toward the viewer, turned back into the model's frame like the key light
    gl.uniform3f(u.uEye, R[2], R[6], R[10]);
    const plain = !!view.bones || !this.skinned;                        // the rig check, or no skin picture: corner colours
    gl.uniform3fv(u.uRim, view.bones ? [0, 0, 0] : LIGHT.rim);
    gl.uniform1f(u.uUnder, LIGHT.under);
    const occ = typeof view.occlusion === "number" && isFinite(view.occlusion) ? clamp(view.occlusion, 0, 0.6) : LIGHT.occlusion;
    gl.uniform1f(u.uOcc, view.bones ? 0 : occ);
    if (this.swellOK) {
      const b = typeof view.breathe === "number" && isFinite(view.breathe) && !view.bones ? clamp(view.breathe, -0.02, 0.02) : 0;
      for (let i = 0; i < this.swell.length; i++) this.swell[i] = b * this.breathShare[i];
      gl.uniform1fv(this.uSwell, this.swell);
    }
    gl.uniform1f(u.uGrain, view.bones || !this.grainOK ? 0 : LIGHT.grain);
    gl.uniform1f(u.uUseTex, plain ? 0 : 1);
    gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, this.texture); gl.uniform1i(u.uTex, 0);
    if (this.uvLoc >= 0) {
      if (this.uvBuf) { gl.bindBuffer(gl.ARRAY_BUFFER, this.uvBuf); gl.enableVertexAttribArray(this.uvLoc); gl.vertexAttribPointer(this.uvLoc, 2, gl.UNSIGNED_SHORT, true, 0, 0); }
      else { gl.disableVertexAttribArray(this.uvLoc); gl.vertexAttrib2f(this.uvLoc, 0, 0); }
    }
    for (const a of this.attribs) {
      const buf = a.name === "aCol" && view.bones ? this.boneColourBuffer() : a.buf;
      gl.bindBuffer(gl.ARRAY_BUFFER, buf); gl.enableVertexAttribArray(a.loc); gl.vertexAttribPointer(a.loc, a.size, a.type, a.norm, 0, 0);
    }
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.indexBuf);
    gl.drawElements(gl.TRIANGLES, this.count, this.indexType, 0);
    const err = gl.getError();
    if (err !== gl.NO_ERROR) throw new Error("mesh3d: drawing failed (WebGL error " + err + ")");
  }
  // For checking a rig (draw with view.bones = true): every corner gets the colour of the bone that pulls it hardest.
  boneColourBuffer() {
    if (this.boneColours) return this.boneColours;
    const gl = this.gl, m = this.model, n = m.positions.length / 3, data = new Uint8Array(n * 3);
    for (let i = 0; i < n; i++) {
      let best = 0;
      for (let k = 1; k < 4; k++) if (m.weights[i * 4 + k] > m.weights[i * 4 + best]) best = k;
      const c = boneColour(m.joints[i * 4 + best]);
      data[i * 3] = c[0]; data[i * 3 + 1] = c[1]; data[i * 3 + 2] = c[2];
    }
    this.boneColours = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, this.boneColours); gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
    return this.boneColours;
  }
  // Share of the canvas the last drawing covers (0 = nothing was drawn). For tests, and for a one-time check that
  // a new model really shows (scene3d.js). step > 1 looks at only every step-th row and column (quicker).
  coverage(step = 1) {
    const gl = this.gl, w = gl.drawingBufferWidth || this.canvas.width, h = gl.drawingBufferHeight || this.canvas.height;
    if (!(w > 0 && h > 0)) return 0;
    const px = new Uint8Array(w * h * 4), s = Math.max(1, Math.floor(step));
    gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
    let n = 0, all = 0;
    for (let y = 0; y < h; y += s) for (let x = 0; x < w; x += s) { all++; if (px[(y * w + x) * 4 + 3] > 0) n++; }
    return n / all;
  }
  // Gives the graphics memory back. Safe to call more than once, and after the context is lost.
  dispose() {
    if (this.disposed) return;
    this.disposed = true;
    const gl = this.gl;
    if (!gl) return;
    try {
      for (const a of this.attribs) if (a.buf) gl.deleteBuffer(a.buf);
      if (this.boneColours) gl.deleteBuffer(this.boneColours);
      if (this.uvBuf) gl.deleteBuffer(this.uvBuf);
      if (this.texture) gl.deleteTexture(this.texture);
      if (this.indexBuf) gl.deleteBuffer(this.indexBuf);
      // (the drawing program is shared with the other models and stays: see programFor)
    } catch (e) { /* a lost context has already let go of everything */ }
    this.attribs = []; this.boneColours = this.uvBuf = this.texture = this.indexBuf = this.program = null;
  }
}

// ---------------------------------------------------------------- walking on four legs
// How each plan moves. The numbers follow the ones the flat (2D) engine uses for the same animals, see
// QUAD_KINDS in critters.js, so both walks match. Lengths are shares of the leg, angles in radians.
//   stride: ground covered in one full cycle; duty: share of the cycle a foot is on the ground
//   off: when in the cycle each foot lands (FL, FR, HL, HR); period: seconds for one cycle at natural speed
//   lift: how high a swinging foot is carried; vault: how much the body rises over a planted leg
//   ride: how straight the legs are when standing; air: how far an end of the body rises with both feet off
//   heel: how far the heel lifts as the foot leaves; toe: how far the toes point up as it lands (0 = flat)
//   curl, curlHind: how far the front / hind paw hangs bent at the wrist / ankle while it swings forward
//   minReach: the ankle never comes nearer the hip than this share of their distance when standing (limits how far the leg folds)
//   biasFront: moves the front feet's whole reach back (-) or forward (+), as a share of half a step
//   hockFold: how far a hopper's long hind foot folds back while it swings
//   bendFront / bendHind: which way the middle joint folds (+1 forward, -1 backward)
//   headLow, nod, sway: the head carried low, nodding with the steps, and swinging from side to side
//   roll: how far the body rolls toward a swinging leg's side (radians; the hip of the swinging leg drops a little)
//   shift: how far the body moves sideways over the planted feet (share of the leg)
//   shoulder: how far the shoulder of a reaching front leg comes forward and the back flexes with it (radians)
//   surge: how far a hauling animal (a sloth) slides forward over its feet and back again, twice a cycle (share of the leg)
const walkerLag = 0.22;
const lateral = (lag) => [1 - lag, frac(1.5 - lag), 0, 0.5];      // feet landing hind, same-side fore, other hind, other fore
const WALKER = { stride: 1.3, duty: 0.7, lag: walkerLag, off: lateral(walkerLag), period: 1.0, lift: 0.13, vault: 1, ride: 0.95, air: 0,
  heel: 0.4, toe: 0.04, curl: 0.75, curlHind: 0.3, biasFront: -0.22, hockFold: 0, minReach: 0.5, bendFront: -1, bendHind: 1, headLow: 0.22, nod: 0.06, sway: 0.1,
  roll: 0.035, shift: 0.03, shoulder: 0.05 };
const kindOf = (base, change) => { const k = Object.assign({}, base, change); if (change.lag != null && !change.off) k.off = lateral(k.lag); return k; };
export const GAITS = {
  // Heavy walker (giant panda), measured from film: one stride about a second, each foot down about 70% of
  // it, feet landing hind, same-side fore, other hind, other fore; legs swinging 25-30 degrees either way,
  // back level, head low and swaying. The front paws do not march: they reach less far, swing through
  // with a bent wrist and are put down flat.
  walker: WALKER,
  // Hopper (mara): the forefeet reach out while the hind feet stay planted, then both hind feet swing
  // through together under the body. The hind leg is a Z: knee forward, hock backward.
  // The hind leg folds only a little as it swings (hockFold, minReach), so each part stays a straight, stiff piece.
  hopper: { stride: 1.25, duty: 0.6, lag: 0.5, off: [0.5, 0.56, 0, 0.05], period: 0.7, lift: 0.16, vault: 0.75, ride: 0.96, air: 0.1,
    heel: 0.35, toe: 0.15, curl: 0.3, curlHind: 0.3, biasFront: 0, hockFold: 0.35, minReach: 0.72, bendFront: 1, bendHind: 1, headLow: 0, nod: 0.04, sway: 0.02,
    roll: 0.015, shift: 0.015, shoulder: 0.04 },
  // The kinds below are walkers with their own way of moving (the flat puppet's QUAD_KINDS in critters.js, for the
  // same animals). Their legs are short next to the body, so the steps are long for the leg and the body rides up
  // and down over them; that is what makes a short-legged walk read at all.
  // Giant pandas: a slow, rolling, pigeon-toed walk; the big body rolls from side to side over the planted feet.
  bear: kindOf(WALKER, { stride: 1.5, vault: 0.7, lift: 0.15, roll: 0.07, shift: 0.05, sway: 0.12, headLow: 0.18, nod: 0.07, shoulder: 0.07 }),
  // Red pandas: lighter and quicker, nearer a trot, the head carried level.
  red: kindOf(WALKER, { stride: 1.45, duty: 0.62, lag: 0.32, period: 0.7, lift: 0.17, vault: 0.6, heel: 0.42, curl: 0.6, headLow: 0.05, nod: 0.05, sway: 0.06,
    roll: 0.03, shift: 0.025, shoulder: 0.06 }),
  // Koalas on the ground: an awkward waddle, rolling a lot, the paws lifted high and the head bobbing.
  koala: kindOf(WALKER, { stride: 1.3, duty: 0.66, lag: 0.27, period: 0.9, lift: 0.18, vault: 0.8, heel: 0.32, curl: 0.85, curlHind: 0.4, headLow: 0.02, nod: 0.08,
    sway: 0.12, roll: 0.09, shift: 0.06, shoulder: 0.08, biasFront: -0.1 }),
  // Sloths on the ground: the belly almost dragging, one long hooked arm at a time reaching far ahead and high, then
  // a slow haul; every foot stays down most of the time.
  sloth: kindOf(WALKER, { stride: 1.5, duty: 0.8, lag: 0.25, period: 2.6, lift: 0.3, vault: 0.6, ride: 0.82, heel: 0.3, toe: 0.2, curl: 1.1, curlHind: 0.5,
    biasFront: 0.15, minReach: 0.4, headLow: -0.06, nod: 0.03, sway: 0.1, roll: 0.06, shift: 0.05, shoulder: 0.12, surge: 0.07 }),
  // Guinea pigs: tiny legs under a low body, a level-backed scurrying trot (diagonal feet together).
  cavy: kindOf(WALKER, { stride: 1.6, duty: 0.6, lag: 0.5, period: 0.36, lift: 0.18, vault: 0.3, heel: 0.5, toe: 0.1, curl: 0.4, biasFront: -0.1, headLow: 0.03,
    nod: 0.02, sway: 0.03, roll: 0.02, shift: 0.02, shoulder: 0.03 }),
};
// Which way of walking a model uses: its own kind where it has one (by the model's id), else its plan.
export function gaitFor(model) {
  const plan = model && model.meta && model.meta.plan, id = String((model && model.meta && model.meta.id) || "");
  if (plan !== "walker") return GAITS[plan] ? plan : "walker";
  if (id.startsWith("sloth")) return "sloth";
  if (id.startsWith("koala")) return "koala";
  if (id === "capy-guineapig" || id.startsWith("cavy")) return "cavy";
  if (id.startsWith("panda") && id.includes("red")) return "red";
  if (id.startsWith("panda")) return "bear";
  return "walker";
}

// Measures the skeleton once: joints, bone lengths and resting angles of every leg.
function rigOf(model) {
  if (model.rig) return model.rig;
  const B = model.bones;
  if (!Array.isArray(model.legs) || model.legs.length !== 4) throw new Error("mesh3d: a walking pose needs four legs");
  const legs = model.legs.map((l) => {
    const hip = B[l.upper].head, knee = B[l.lower].head, ankle = B[l.foot].head, toe = B[l.foot].tail;
    const a1 = Math.hypot(knee[0] - hip[0], knee[1] - hip[1]), a2 = Math.hypot(ankle[0] - knee[0], ankle[1] - knee[1]);
    const z = !!l.z, bottom = l.bottom || 0, end = z ? toe : ankle;      // `end` is the point the walk puts on its ground target
    const rest3 = Math.atan2(toe[1] - ankle[1], toe[0] - ankle[0]);
    return { upper: l.upper, lower: l.lower, foot: l.foot, parent: B[l.upper].parent, front: !!l.front, z, bottom, hip, a1, a2,
      dir1: [(knee[0] - hip[0]) / (a1 || 1), (knee[1] - hip[1]) / (a1 || 1), (knee[2] - hip[2]) / (a1 || 1)],          // upper bone, per unit of side-view length
      dir2: [(ankle[0] - knee[0]) / (a2 || 1), (ankle[1] - knee[1]) / (a2 || 1), (ankle[2] - knee[2]) / (a2 || 1)],    // lower bone, the same
      reach0: Math.hypot(ankle[0] - hip[0], ankle[1] - hip[1]),      // hip to ankle (hock) in the model's own stance
      grow1: 0, grow2: 0,                // how much longer the upper / lower bone is made (only for a leg lifted in the model)
      rest1: Math.atan2(knee[1] - hip[1], knee[0] - hip[0]), rest2: Math.atan2(ankle[1] - knee[1], ankle[0] - knee[0]),
      rest3, aim3: rest3,                // the foot's angle in the model, and the angle it should have standing
      footLen: Math.hypot(toe[0] - ankle[0], toe[1] - ankle[1]),
      offX: end[0] - hip[0],             // where the foot stands, forward of the hip
      endY: end[1] - bottom,             // its height with the foot on the ground (a foot lifted in the model is put down)
      endZ: end[2],
      drop: hip[1] - (ankle[1] - bottom) };
  });
  // A foot that is lifted in the model belongs to a bent leg: measured straight up and down that leg comes out
  // too short, stands in the wrong place and has a curled foot. It borrows its partner's standing place, foot
  // angle and lengths (its two bones are slid apart a little to make up the difference), so that standing
  // still all four feet are planted.
  const borrow = (a, b) => {
    const A = legs[a], P = legs[b];
    A.offX = P.offX; A.aim3 = P.rest3; A.drop = P.drop; A.reach0 = P.reach0;
    A.grow1 = Math.max(0, P.a1 - A.a1);
    A.grow2 = Math.max(0, P.a2 - A.a2) + (A.z ? Math.max(0, P.footLen - A.footLen) : 0);
    A.a1 += A.grow1; A.a2 += A.grow2;
  };
  for (const [a, b] of [[0, 1], [2, 3]]) {
    if (legs[a].bottom - legs[b].bottom > 0.02) borrow(a, b);
    else if (legs[b].bottom - legs[a].bottom > 0.02) borrow(b, a);
  }
  const mean = (a, b, f) => (f(legs[a]) + f(legs[b])) / 2;
  const rig = { legs, pelvis: boneIndex(model, "pelvis"), spine: boneIndex(model, "spine"), chest: boneIndex(model, "chest"),
    neck: boneIndex(model, "neck"), head: boneIndex(model, "head"),
    dropFront: mean(0, 1, (l) => l.drop), dropHind: mean(2, 3, (l) => l.drop),
    reachFront: mean(0, 1, (l) => l.a1 + l.a2), reachHind: mean(2, 3, (l) => l.a1 + l.a2),
    span: Math.max(0.05, mean(0, 1, (l) => l.hip[0]) - mean(2, 3, (l) => l.hip[0])) };
  model.rig = rig; return rig;
}
// Standing hip height above the ankle for the front or hind pair: the resting height, or a little
// less than a dead-straight leg, whichever is lower (so there is always room for the joint to fold).
const standHeight = (rig, K, front) => Math.min(front ? rig.dropFront : rig.dropHind, K.ride * (front ? rig.reachFront : rig.reachHind));

// Leg length, stride length (both in body lengths) and the speed (body lengths a second) at which
// one full cycle takes the gait's natural time.
export function gaitInfo(model, gait) {
  const K = GAITS[gait || gaitFor(model)] || GAITS.walker, rig = rigOf(model);
  const leg = (standHeight(rig, K, true) + standHeight(rig, K, false)) / 2, strideLength = K.stride * leg;
  return { gait: K, legLength: leg, strideLength, period: K.period, naturalSpeed: strideLength / K.period };
}

// Stride (body lengths covered in one full step cycle) of the walk at this speed: slower animals take shorter steps.
// A caller that runs its own step cycle moves it on by speed / strideAt(...) cycles a second; then every planted foot
// stays exactly where it was put down while the body passes over it.
export function strideAt(model, speed, gait) {
  const info = gaitInfo(model, gait), sp = clamp((speed > 0 ? speed : 0) / info.naturalSpeed, 0, 1);
  return info.gait.stride * info.legLength * (0.62 + 0.38 * sp) * stepShare(speed, info.naturalSpeed);
}
// How much of its full step an animal that is only creeping along takes (0 standing .. 1 from three tenths of its
// natural speed). The walk (quadWalkPose) moves the feet by this share and strideAt answers the stride with the same
// share, so a planted foot stays put at any speed; the square root keeps the steps a second falling as it slows.
const stepShare = (speed, natural) => Math.sqrt(clamp((speed > 0 ? speed : 0) / (0.3 * natural), 0, 1));

// Folds one leg so its end (the ankle; a Z leg's hock) is at (ex, ey), measured from the hip in the frame of the
// leg's parent bone, and turns the foot by footTurn (radians, in that frame, from its resting angle). The two upper
// bones form a triangle with the line from hip to ankle; the middle joint folds the way the gait says.
function solveLeg(pose, leg, ex, ey, footTurn, K) {
  const a1 = leg.a1, a2 = leg.a2;
  let d = Math.hypot(ex, ey) || 1e-6;
  const far = (a1 + a2) * 0.999, near = Math.max(Math.abs(a1 - a2) * 1.001 + 1e-6, (K.minReach || 0) * leg.reach0), len = clamp(d, Math.min(near, far), far);
  ex *= len / d; ey *= len / d; d = len;
  const along = (a1 * a1 - a2 * a2 + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a1 * a1 - along * along));
  const ux = ex / d, uy = ey / d, bend = leg.front ? K.bendFront : K.bendHind;   // (-uy, ux) points forward for a leg hanging down
  const jx = ux * along - uy * off * bend, jy = uy * along + ux * off * bend;    // the middle joint, measured from the hip
  const turn1 = wrap(Math.atan2(jy, jx) - leg.rest1), turn2 = wrap(Math.atan2(ey - jy, ex - jx) - leg.rest2);
  pose[leg.upper].q = quatZ(turn1);
  pose[leg.lower].q = quatZ(wrap(turn2 - turn1));
  pose[leg.foot].q = quatZ(wrap(footTurn - turn2));
  pose[leg.lower].t = leg.grow1 ? [leg.dir1[0] * leg.grow1, leg.dir1[1] * leg.grow1, leg.dir1[2] * leg.grow1] : [0, 0, 0];
  pose[leg.foot].t = leg.grow2 ? [leg.dir2[0] * leg.grow2, leg.dir2[1] * leg.grow2, leg.dir2[2] * leg.grow2] : [0, 0, 0];
}
// How far a bone's frame is turned about the side-to-side axis (radians, front up), read from its matrix.
const pitchOf = (mats, i) => Math.atan2(mats[i * 16 + 1], mats[i * 16]);

// Moves one leg of a pose (in place) so that its paw goes to `target` ([x, y] in the model frame, the place for the
// ankle: a paw put down, raised to the mouth, tucked up in a jump), with the foot at `footAngle` (radians from level
// in the model frame; leave out to keep the foot as it stands). The body must already be posed. legIndex: 0..3 as
// in model.legs. Answers the pose. For the four-legged plans only.
export function reachLeg(model, pose, legIndex, target, footAngle, gait) {
  const rig = rigOf(model), leg = rig.legs[legIndex], K = GAITS[gait || gaitFor(model)] || GAITS.walker;
  if (!leg || !target) return pose;
  const mats = boneMatrices(model, pose), inv = m4rigidInverse(mats, leg.parent * 16);
  const t = m4point(inv, [target[0], target[1], leg.endZ]), body = pitchOf(mats, leg.parent);
  const ex = t[0] - leg.hip[0], ey = t[1] - leg.hip[1];
  const foot = typeof footAngle === "number" && isFinite(footAngle) ? footAngle : leg.aim3;
  solveLeg(pose, leg, ex, ey, foot - leg.rest3 - body, K);
  return pose;
}

// The pose of a four-legged animal walking (or hopping) on the spot.
//   time: seconds; speed: body lengths a second (0 = standing still)
//   opts.gait: a name in GAITS (default: the model's own kind, see gaitFor)
//   opts.phase: place in the step cycle, 0..1, instead of working it out from time and speed
//   opts.lean: extra tilt of the body, front up (radians): leaning back into a start, pitching forward on a stop
//   opts.dip: how far the body is lowered (model units): the squat before a push-off, the give on landing
//   opts.roll: extra roll of the body toward its right side (radians): a resting animal shifting its weight
// The same cycle logic as QuadBody in critters.js: every foot has its own place in the cycle, stays on the
// ground for `duty` of it while the body passes over, then swings forward; the body rides over the planted legs,
// rolls a little toward the side whose leg is in the air and shifts its weight over the planted ones.
export function quadWalkPose(model, time, speed, opts = {}) {
  const info = gaitInfo(model, opts.gait), K = info.gait, rig = rigOf(model), L = info.legLength;
  const sp = clamp(speed / info.naturalSpeed, 0, 1);
  const S = K.stride * L * (0.62 + 0.38 * sp);                                  // slower animals take shorter steps
  const ph = frac(opts.phase != null ? opts.phase : (speed > 0 ? (time * speed) / S : 0));
  const go = smooth(clamp(speed / (0.3 * info.naturalSpeed), 0, 1));            // 0 standing .. 1 properly walking
  const half = S * K.duty * 0.5, step = stepShare(speed, info.naturalSpeed);   // (see strideAt: the same share, so planted feet do not slide)
  const feet = rig.legs.map((leg, i) => {
    const p = frac(ph + K.off[i]), H = standHeight(rig, K, leg.front), reach = leg.front ? rig.reachFront : rig.reachHind;
    const low = Math.sqrt(Math.max(H * H * 0.25, H * H - half * half * K.vault));   // hip height with the foot furthest away
    let dx, lift = 0, want, h, w, arc = 0;
    if (p < K.duty) {                                                            // on the ground: the body passes over the foot
      const ts = p / K.duty;
      dx = half * (1 - 2 * ts);
      h = Math.sqrt(Math.max(H * H * 0.25, H * H - dx * dx * K.vault));
      w = 0.15 + Math.sin(Math.PI * ts);
      want = ts > 0.7 ? K.heel * smooth((ts - 0.7) / 0.3) : ts < 0.1 ? -K.toe * (1 - ts / 0.1) : 0;   // landing, flat, then heel up to leave
    } else {                                                                     // in the air: swinging forward
      const u = (p - K.duty) / (1 - K.duty);
      arc = Math.max(0, Math.sin(Math.PI * u));
      dx = lerp(-half, half, smooth(u));
      lift = K.lift * reach * Math.pow(arc, 0.8);
      h = low + K.air * reach * arc;
      w = 0.15;
      want = lerp(lerp(K.heel, leg.front ? K.curl : K.curlHind, smooth(u / 0.3)), -K.toe, smooth((u - 0.55) / 0.45));   // the paw hangs bent, then flattens to land
    }
    if (leg.front) dx += K.biasFront * half;
    return { dx: dx * step, lift: lift * go, want: want * go, arc: arc * go, ar: arc, h: lerp(H, h, go), w };
  });
  // ---- the body: each end rides at the height its legs give it (planted legs count most), and never higher than
  // its planted legs can reach down from: a foot far out in front or behind pulls its end of the body down to it
  // (so the leg reaches the ground and the foot stays planted, rather than stopping short and sliding)
  const reachDown = (i) => {                                                     // hip height at which leg i just reaches its foot
    const leg = rig.legs[i], r = (leg.a1 + leg.a2) * 0.97, dx = leg.offX + feet[i].dx;
    return Math.sqrt(Math.max(r * r * 0.3, r * r - dx * dx));
  };
  const foldUp = (i) => {                                                        // hip height below which leg i cannot fold any further
    const leg = rig.legs[i], near = Math.max(Math.abs(leg.a1 - leg.a2) * 1.001, (K.minReach || 0) * leg.reach0) * 1.03, dx = leg.offX + feet[i].dx;
    return Math.sqrt(Math.max(0, near * near - dx * dx));
  };
  const end = (a, b) => {
    const h0 = (feet[a].h * feet[a].w + feet[b].h * feet[b].w) / (feet[a].w + feet[b].w);
    let h = h0, floor = 0;
    for (const i of [a, b]) {
      if (rig.legs[i].z) continue;
      const planted = (1 - feet[i].ar) * go;                                      // (fading out as the foot lifts)
      h -= Math.max(0, h - reachDown(i)) * planted;
      floor = Math.max(floor, foldUp(i) * (1 - feet[i].ar));
    }
    return Math.max(h, Math.min(floor, h0), h0 * 0.9);      // ...but not so low that the other leg is folded flat, or the belly drags
  };
  const dF = end(0, 1) - rig.dropFront, dH = end(2, 3) - rig.dropHind, pitch = Math.atan2(dF - dH, rig.span);
  const fin = (v) => (typeof v === "number" && isFinite(v) ? v : 0);
  const lean = clamp(fin(opts.lean), -0.35, 0.35), dip = clamp(fin(opts.dip), -0.1, 0.1), extraRoll = clamp(fin(opts.roll), -0.2, 0.2);
  // ---- weight shift: legs 0, 1 are the front pair (animal's left, right), 2, 3 the hind pair. The hip of a swinging
  // leg drops a little, the body slides over the planted feet, and the shoulders and hips swing forward with their leg.
  const roll = K.roll || 0, a = feet.map((f) => f.arc);
  const rollH = roll * (a[3] - a[2]) + extraRoll, rollF = roll * (a[1] - a[0]) + extraRoll * 0.7;
  const shiftZ = (K.shift || 0) * L * ((a[0] + a[2]) - (a[1] + a[3])) * 0.5;
  const twistH = (K.shoulder || 0) * 0.6 * (a[3] - a[2]), twistF = (K.shoulder || 0) * (a[1] - a[0]);
  const surge = (K.surge || 0) * L * Math.sin(ph * TAU * 2 + 1.2) * go;         // a hauling animal slides forward in pulses
  const pose = restPose(model);
  pose[rig.pelvis].t = [surge, dH - dip, shiftZ];
  pose[rig.pelvis].q = quatMul(quatZ(pitch + lean), quatMul(quatY(twistH), quatX(rollH)));
  // ---- spine, neck and head: a small swing from side to side, the head carried low and nodding with the steps,
  // kept nearly level against the roll of the body
  const swing = Math.sin(ph * TAU) * K.sway * go;
  const down = (Math.sin((ph - K.lag) * TAU * 2 + 0.5) * K.nod + K.headLow) * go;
  pose[rig.spine].q = quatMul(quatY(swing * 0.3 - twistH * 0.6), quatX(-rollH * 0.5));
  pose[rig.chest].q = quatMul(quatY(twistF - twistH * 0.4), quatX(rollF - rollH * 0.5));
  pose[rig.neck].q = quatMul(quatMul(quatY(Math.sin(ph * TAU + 0.6) * K.sway * go - twistF * 0.5), quatZ(-down * 0.6 - lean * 0.3)), quatX(-rollF * 0.5));
  pose[rig.head].q = quatMul(quatMul(quatY(Math.sin(ph * TAU + 1.2) * K.sway * 0.5 * go - twistF * 0.3), quatZ(-down * 0.4 - lean * 0.3)), quatX(-rollF * 0.4));
  // ---- the legs: each foot is put where the cycle says, and the two upper leg bones are folded to reach it
  const mats = boneMatrices(model, pose);
  rig.legs.forEach((leg, i) => {
    const ft = feet[i], inv = m4rigidInverse(mats, leg.parent * 16), body = pitchOf(mats, leg.parent);   // to see the target as the leg's parent bone sees it
    const homeX = leg.hip[0] + leg.offX + ft.dx;
    let ex, ey, footTurn;
    if (leg.z) {
      // a Z leg stands on its toes: the long foot keeps its own angle (rolling and folding with the step),
      // the toes go on the target, and thigh and shin reach the hock
      const phi = leg.aim3 - ft.want - K.hockFold * ft.arc - body;
      const t = m4point(inv, [homeX, leg.endY + ft.lift, leg.endZ]);
      ex = t[0] - leg.footLen * Math.cos(phi) - leg.hip[0]; ey = t[1] - leg.footLen * Math.sin(phi) - leg.hip[1];
      footTurn = phi - leg.rest3;
    } else {
      const heel = Math.max(0, ft.want);                                         // a lifting heel raises the ankle
      const t = m4point(inv, [homeX, leg.endY + ft.lift + leg.footLen * Math.sin(heel) * 0.9, leg.endZ]);
      ex = t[0] - leg.hip[0]; ey = t[1] - leg.hip[1];
      footTurn = leg.aim3 - leg.rest3 - ft.want - body;                          // the foot stays flat, plus its roll
    }
    solveLeg(pose, leg, ex, ey, footTurn, K);
  });
  return pose;
}

// ---------------------------------------------------------------- frog
// A hop, timed from film of real bullfrogs. One cycle (period seconds): still crouch, a 0.15 s push that starts
// with the chest pitching up to about 40 degrees while the hind legs straighten fully, about 0.25 s in the air
// (hind legs trailing straight and folding late, arms reaching forward), landing on hands and chest first with
// the hind legs folding in about 0.06 s later, then a long rest. Places in the cycle are shares of the period.
export const FROG = {
  period: 1.4,
  pushStart: 0.10, takeOff: 0.21, landing: 0.39, settled: 0.47,
  chestUp: 40 * DEG,            // how steep the body gets during the push (from the horizontal)
  jumpHeight: 0.55,             // top of the jump, in body lengths
  open: 0.92,                   // how far the folded hind leg opens (1 = dead straight)
  hipTurn: 162 * DEG,           // the most the thigh swings back at the hip (before `open` is applied)
  legBack: [-1, -0.3, 0.1],     // where the stretched leg points, in the sitting body's own frame after levelling it (z is to the leg's own side)
  armBack: 0.6, armForward: 0.7,   // how far the arm swings back along the body / forward to land (radians, at the shoulder)
};
function frogRig(model) {
  if (model.frog) return model.frog;
  const B = model.bones, side = (tag) => (tag === "L" ? -1 : 1);
  const limb = (names) => names.map((n) => { const i = boneIndex(model, n); return { i, dir: boneDir(B[i]) }; });
  const rig = { pelvis: boneIndex(model, "pelvis"), spine: boneIndex(model, "spine"), head: boneIndex(model, "head"),
    arms: ["L", "R"].map((t) => ({ s: side(t), chain: limb(["A" + t + "_upper", "A" + t + "_lower", "A" + t + "_hand"]) })),
    legs: ["L", "R"].map((t) => ({ s: side(t), chain: limb(["L" + t + "_thigh", "L" + t + "_shin", "L" + t + "_foot"]) })) };
  const a = B[rig.pelvis].head, b = B[rig.head].head;
  rig.restPitch = Math.atan2(b[1] - a[1], b[0] - a[0]);          // how steeply the sitting frog's back slopes
  model.frog = rig; return rig;
}
// The pose of a frog in its hop cycle (on the spot: it rises and comes down, the caller moves it forward).
//   time: seconds; opts.phase: place in the cycle 0..1 instead of time. Around phase 0.7 the frog simply sits.
export function frogHopPose(model, time, opts = {}) {
  const F = FROG, rig = frogRig(model), u = frac(opts.phase != null ? opts.phase : time / F.period);
  const R = rig.restPitch, up = clamp(F.chestUp - R, 0, 25 * DEG);
  const mid = (F.takeOff + F.landing) / 2;
  const stretch = keyed([[F.pushStart, 0], [F.takeOff, 1], [F.landing - 0.06, 1], [F.landing, 0.75], [F.landing + 0.05, 0], [1, 0]], u);
  const arms = keyed([[F.pushStart, 0], [F.takeOff, -1], [mid - 0.02, -0.6], [F.landing - 0.03, 1], [F.landing + 0.02, 0.3], [F.settled, 0], [1, 0]], u);
  const tilt = keyed([[F.pushStart, 0], [F.pushStart + 0.06, up], [F.takeOff, up * 0.8], [mid, -R * 0.6], [F.landing, -R - 10 * DEG], [F.settled, 0], [1, 0]], u);
  const rise = keyed([[0, 0], [F.pushStart - 0.03, -0.02], [F.pushStart, -0.02], [F.takeOff, F.jumpHeight * 0.45], [mid, F.jumpHeight],
    [F.landing, F.jumpHeight * 0.2], [F.landing + 0.05, 0], [1, 0]], u);
  const pose = restPose(model);
  pose[rig.pelvis].t = [0, rise, 0];
  pose[rig.pelvis].q = quatZ(tilt);
  pose[rig.head].q = quatZ(-tilt * 0.25);                                        // the head stays a little more level than the body
  // Hind legs: start from the folded sitting shape and only open the joints. Each bone turns about its own
  // joint: the shin swings open toward the line of the thigh, the foot toward the line of the shin, and the
  // thigh swings back at the hip (by a limited angle) so the opened leg trails behind the body.
  const none = [0, 0, 0, 1], amount = stretch * F.open;
  const cr = Math.cos(R), sr = Math.sin(R);
  for (const leg of rig.legs) {
    const [thigh, shin, foot] = leg.chain;
    // "back along the body": FROG.legBack is given for a level body, so it is tipped up by the sitting slope
    const lb = F.legBack, back = unit([lb[0] * cr - lb[1] * sr, lb[0] * sr + lb[1] * cr, lb[2] * leg.s]);
    let hip = quatFromTo(thigh.dir, back);
    const angle = 2 * Math.acos(clamp(hip[3], -1, 1));
    if (angle > F.hipTurn) hip = quatSlerp(none, hip, F.hipTurn / angle);
    pose[thigh.i].q = quatSlerp(none, hip, amount);
    pose[shin.i].q = quatSlerp(none, quatFromTo(shin.dir, thigh.dir), amount);
    pose[foot.i].q = quatSlerp(none, quatFromTo(foot.dir, shin.dir), amount);
  }
  // Arms: only the shoulder turns, a little back along the body in the air, then forward to land on.
  const armTurn = arms < 0 ? arms * F.armBack : arms * F.armForward;
  for (const arm of rig.arms) pose[arm.chain[0].i].q = quatZ(armTurn);
  return pose;
}

// ---------------------------------------------------------------- bat
// A wing beat, timed from wind-tunnel film: about half the cycle down, half up. Going down the wing is fully
// spread and sweeps down AND forward, ending below and ahead of the head. Going up it folds at the wrist and
// fingers to about half its span, is raised folded, and spreads again at the top. The body rides about ten
// degrees head-up, rocking a little, with the legs trailing.
export const BAT = {
  period: 0.11,                 // seconds for one beat
  amp: 55 * DEG, bias: 6 * DEG, // the wing swings this far above and below level (bias: a little more below)
  sweep: 26 * DEG,              // how far forward the wing is at the bottom of the stroke
  pitch: 10 * DEG, rock: 3 * DEG, bob: 0.03,
};
function batRig(model) {
  if (model.bat) return model.bat;
  const wing = (t) => ({ s: t === "L" ? -1 : 1, arm: boneIndex(model, "W" + t + "_arm"), fore: boneIndex(model, "W" + t + "_fore"), hand: boneIndex(model, "W" + t + "_hand") });
  model.bat = { body: boneIndex(model, "body"), head: boneIndex(model, "head"), wings: [wing("L"), wing("R")], legs: [boneIndex(model, "LL_leg"), boneIndex(model, "LR_leg")] };
  return model.bat;
}
// Sets both wings: flap = angle below level (radians, negative = raised), sweep = angle forward, fold = 0 spread .. 1 folded.
function batWings(pose, rig, flap, sweep, fold) {
  for (const w of rig.wings) {
    const s = w.s;
    pose[w.arm].q = quatMul(quatX(s * flap), quatY(s * (sweep - 0.35 * fold)));      // the upper arm also swings back as the wing folds
    pose[w.fore].q = quatMul(quatX(s * flap * 0.2), quatY(s * 0.9 * fold));          // the elbow closes
    pose[w.hand].q = quatMul(quatX(s * flap * 0.25), quatY(-s * 1.9 * fold));        // wrist and fingers fold back along the forearm
  }
}
// The pose of a bat in its wing-beat cycle. time: seconds; opts.phase: place in the cycle 0..1 (0 = wings at the top).
export function batFlapPose(model, time, opts = {}) {
  const K = BAT, rig = batRig(model), u = frac(opts.phase != null ? opts.phase : time / K.period);
  const pose = restPose(model);
  const flap = -K.amp * Math.cos(TAU * u) + K.bias;                               // top at 0, bottom at 0.5
  const sweep = K.sweep * (1 - Math.cos(TAU * u)) / 2;                            // furthest forward at the bottom
  const fold = u > 0.5 ? Math.sin(Math.PI * (u - 0.5) / 0.5) : 0;                 // folded through the upstroke, spread again at the top
  pose[rig.body].q = quatZ(K.pitch + K.rock * Math.sin(TAU * u + 0.8));
  pose[rig.body].t = [0, -K.bob * Math.cos(TAU * (u - 0.05)), 0];                 // the body is lifted by the downstroke
  batWings(pose, rig, flap, sweep, fold);
  for (const leg of rig.legs) pose[leg].q = quatZ(-K.pitch * 0.5);                // the legs trail behind
  return pose;
}
// A bat hanging upside down asleep, wings wrapped around its body.
export function batHangPose(model) {
  const rig = batRig(model), pose = restPose(model);
  pose[rig.body].q = quatZ(-Math.PI / 2);                                         // head straight down
  pose[rig.head].q = quatZ(0.3);
  for (const w of rig.wings) {
    const s = w.s;
    pose[w.arm].q = quatMul(quatX(s * 1.3), quatY(-s * 0.3));                     // wings brought round in front of the belly...
    pose[w.fore].q = quatMul(quatX(s * 0.7), quatY(s * 0.8));                     // ...each part wrapping further round the body
    pose[w.hand].q = quatMul(quatX(s * 0.8), quatY(-s * 1.6));
  }
  return pose;
}

// ---------------------------------------------------------------- any plan
// The moving pose for whatever kind of animal the model is: a walk (walker), a hop (hopper, frog) or a wing beat (bat).
//   time: seconds; speed: body lengths a second for the four-legged plans (leave out for their natural speed)
//   opts.phase: place in the cycle 0..1 instead of time
export function poseFor(model, time, speed, opts = {}) {
  const plan = model.meta.plan;
  if (plan === "frog") return frogHopPose(model, time, opts);
  if (plan === "bat") return batFlapPose(model, time, opts);
  return quadWalkPose(model, time, speed != null ? speed : gaitInfo(model).naturalSpeed, opts);
}
// Seconds one cycle of poseFor takes at its natural speed.
export function cyclePeriod(model) {
  const plan = model.meta.plan;
  return plan === "frog" ? FROG.period : plan === "bat" ? BAT.period : gaitInfo(model).period;
}
