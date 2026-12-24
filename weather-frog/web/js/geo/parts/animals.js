// Part "Animals": each of the app's animals that lives in this country, with its sprite (a button that opens the
// animal's existing card), its habitat (with the app's landscape picture), and one line for the band.
import { animalById } from "../../animals.js";
import { animalButton, pic } from "../ui.js";
import { el, partData, endMark, list, tx, showsFor, COMING, soft } from "../gc-kit.js";

export default {
  id: "animals", kind: "part", title: "Animals", icon: "emoji:🐸", minBand: 1,
  available(ctx) { const p = partData(ctx, "animals"); return !!p && list(p.list).some((a) => a && animalById(a.animal)); },
  mount(host, ctx) {
    const p = partData(ctx, "animals") || {};
    const map = (ctx.country && ctx.country.map) || {};
    const box = el("div", { class: "gc-animals" });
    if (p.intro) box.appendChild(el("p", { class: "gc-intro" }, tx(ctx, p.intro)));
    const ul = el("ul", { class: "gc-animal-list" });
    for (const a of list(p.list)) {
      if (!a || !animalById(a.animal) || !showsFor(ctx, a)) continue;
      const hab = list(map.habitats).find((h) => h && h.id === a.habitat) || null;
      const place = list(map.places).find((x) => x && x.id === a.place) || null;
      const btn = animalButton(a.animal);
      const li = el("li", { class: "gc-animal", "data-geo-animal": a.animal, "data-src": a.src || "" },
        btn,
        el("div", { class: "gc-animal-body" },
          a.text ? el("p", {}, tx(ctx, a.text)) : null,
          hab ? el("p", { class: "gc-habitat", "data-src": hab.src || "" },
            hab.landscape ? pic(`land:${hab.landscape}`, 40) : null,
            el("span", {}, el("b", {}, hab.name), hab.text ? ": " + tx(ctx, hab.text) : "")) : null,
          place ? el("p", { class: "gc-soft" }, `Near ${place.name}`) : null));
      ul.appendChild(li);
    }
    box.appendChild(ul.children.length ? ul : soft(COMING));
    box.appendChild(endMark());
    host.appendChild(box);
    return () => box.remove();
  },
};
