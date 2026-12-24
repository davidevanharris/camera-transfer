// Packs every 3D animal model in web/models3d for the iPhone and iPad app.
// The app shows the scene from a file on the device, where a page may not fetch other files, so each model
// (<id>.w3d.json + <id>.w3d.bin, plus the skin picture the json names, if any) becomes one small script, WeatherFrog/Animals/<id>.w3d.js, that the scene loads
// with a script tag (see loadPacked in js/scene3d.js). Packed files whose model is gone are removed.
// Run by tools/build_ios_scene.sh; on its own:  node tools/pack_models3d.mjs   (from weather-frog/web)
import { readdirSync, readFileSync, writeFileSync, unlinkSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const from = join(web, "models3d"), to = join(web, "..", "WeatherFrog", "Animals");
const ids = readdirSync(from).filter((f) => f.endsWith(".w3d.json")).map((f) => f.slice(0, -".w3d.json".length)).sort();
for (const id of ids) {
  const meta = JSON.parse(readFileSync(join(from, id + ".w3d.json"), "utf8")), bin = readFileSync(join(from, id + ".w3d.bin"));
  if (meta.id !== id) throw new Error(`${id}.w3d.json says it is "${meta.id}"`);
  if (meta.binBytes !== bin.length) throw new Error(`${id}.w3d.bin has ${bin.length} bytes, its json expects ${meta.binBytes}`);
  delete meta.diagnostics;   // notes from the model builder: the app has no use for them
  // The skin picture travels inside the script as a "data:" address (third value); a model without one has two values.
  let picture = "";
  if (meta.texture) {
    const file = String(meta.texture.file || ""), kind = file.endsWith(".webp") ? "image/webp" : file.endsWith(".jpg") ? "image/jpeg" : file.endsWith(".png") ? "image/png" : "";
    if (!/^[A-Za-z0-9.-]+$/.test(file) || !kind) throw new Error(`${id}.w3d.json names a skin picture this packer does not know: "${file}"`);
    if (!existsSync(join(from, file))) throw new Error(`${id}.w3d.json names the skin picture ${file}, which is not in ${from}`);
    const bytes = readFileSync(join(from, file));
    if (meta.texture.bytes != null && meta.texture.bytes !== bytes.length) throw new Error(`${file} has ${bytes.length} bytes, ${id}.w3d.json expects ${meta.texture.bytes}`);
    picture = `,"data:${kind};base64,${bytes.toString("base64")}"`;
  }
  writeFileSync(join(to, id + ".w3d.js"), `window.__wfModel3D&&window.__wfModel3D(${JSON.stringify(meta)},"${bin.toString("base64")}"${picture});\n`);
}
for (const f of readdirSync(to)) if (f.endsWith(".w3d.js") && !ids.includes(f.slice(0, -".w3d.js".length))) unlinkSync(join(to, f));
console.log(`packed ${ids.length} 3D model${ids.length === 1 ? "" : "s"} into ${to}: ${ids.join(", ") || "none"}`);
