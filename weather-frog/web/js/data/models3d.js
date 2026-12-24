// The animals that have a true 3D model, used by the "Lifelike" art style where the device can draw one
// (see ../scene3d.js). The model files are web/models3d/<id>.w3d.json and <id>.w3d.bin, made by tools/build3d.py.
// To add an animal: put its two files in web/models3d, add a line here, then run tools/build_ios_scene.sh
// (it packs every model for the iPhone app and builds the app's copy of the scene).
//   plan: how it moves: "walker", "hopper", "frog" or "bat". It must be the same as "plan" inside the model file.
//   scale (optional): drawn this much bigger (above 1) or smaller than the flat Lifelike puppet's body length.
export const MODELS3D = {
  "capy-mara": { plan: "hopper" },
  "panda-giant": { plan: "walker" },
  "panda-qinling": { plan: "walker" },
  "capy-guineapig": { plan: "walker" },
  "panda-red": { plan: "walker" },
  "panda-chinese-red": { plan: "walker" },
  "koala-joey": { plan: "walker" },
  "koala-nsw": { plan: "walker" },
  "koala-qld": { plan: "walker" },
  "sloth-maned": { plan: "walker" },
  "sloth-pygmy": { plan: "walker" },
  "sloth-southern-maned": { plan: "walker" },
};
