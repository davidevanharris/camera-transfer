#!/usr/bin/env python3
"""Accuracy sanity check for the offline species identifier (CI only; nothing is committed or uploaded).

Fetches 30-40 test photos at run time (iNaturalist's public API, research-grade observations with CC licences, first; Wikimedia Commons as a fallback and for the hard cases; only
CC0 / public domain / CC BY / CC BY-SA photos are accepted; title, licence, author and source page are printed
for attribution; the files live in a temp folder that is deleted at the end), embeds them with BioCLIP 2
(fp32 and simulated 8 / 6 / 4-bit weights) and scores them against the combined label list:
  (a) vertebrates = birds + mammals + reptiles + amphibians, species level
  (b) butterflies_dragonflies_strict = Odonata + butterfly families only
  (c) plants_genus_centroids (one row per vascular-plant genus: the normalised mean of its species rows)
  (d) a + b + c
The answer the app would show is produced by a Python copy of SpeciesClassifier.predict / SpeciesWording.text
(thresholds mirrored from SpeciesScoring.swift: keep them in step by hand).
A 30-odd photo set is a sanity check, not a benchmark.

Usage: python accuracy.py [--work DIR] [--limit N]
"""
import argparse
import copy
import html
import json
import os
import random
import re
import shutil
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

REPO = "imageomics/TreeOfLife-200M"
EMB = "embeddings/txt_emb_bioclip-2.npy"
NAMES = "embeddings/txt_emb_bioclip-2.json"
MODEL = "hf-hub:imageomics/bioclip-2"
UA = {"User-Agent": "species-id-feasibility/0.1 (CI accuracy sanity check)"}

# ---- mirror of SpeciesConfig / SpeciesClassifier (SpeciesScoring.swift) --------------------------------------
RANKS = ["kingdom", "phylum", "class", "order", "family", "genus", "species"]
MINIMUM = [("species", 0.60), ("genus", 0.60), ("family", 0.55), ("order", 0.50), ("class", 0.50)]
PROBABLY_AT = 0.80
MINIMUM_SIMILARITY = 0.0  # off in the app

BUTTERFLY_FAMILIES = {"Papilionidae", "Pieridae", "Nymphalidae", "Lycaenidae", "Riodinidae", "Hesperiidae", "Hedylidae"}


def article(word):
    return "an" if word[:1].lower() in "aeiou" and word else "a"


def kind_noun(kingdom, tax_class):
    m = {"Aves": "bird", "Mammalia": "mammal", "Reptilia": "reptile", "Amphibia": "amphibian", "Insecta": "insect"}
    if tax_class in m:
        return m[tax_class]
    return {"Plantae": "plant", "Animalia": "animal"}.get(kingdom, "organism")


# ---- test set ------------------------------------------------------------------------------------------------
def T(group, binomial, family, genus=None, species=(), families=(), genera=(), search=None, note=""):
    genus = genus or binomial.split()[0]
    return dict(group=group, name=binomial, cat=binomial, search=search or binomial,
                species={binomial, *species}, genera={genus, *genera}, families={family, *families}, note=note)


TESTS = [
    # birds (Neotropical, then temperate)
    T("bird", "Ramphastos sulfuratus", "Ramphastidae"),
    T("bird", "Ara macao", "Psittacidae"),
    T("bird", "Pharomachrus mocinno", "Trogonidae"),
    T("bird", "Amazilia tzacatl", "Trochilidae"),
    T("bird", "Haliaeetus leucocephalus", "Accipitridae"),
    T("bird", "Anas platyrhynchos", "Anatidae"),
    T("bird", "Cyanocitta cristata", "Corvidae"),
    T("bird", "Turdus migratorius", "Turdidae"),
    # mammals
    T("mammal", "Bradypus variegatus", "Bradypodidae"),
    T("mammal", "Cebus imitator", "Cebidae", species=("Cebus capucinus",), families=("Cebidae",)),
    T("mammal", "Vulpes vulpes", "Canidae"),
    T("mammal", "Procyon lotor", "Procyonidae"),
    T("mammal", "Odocoileus virginianus", "Cervidae"),
    # reptiles
    T("reptile", "Iguana iguana", "Iguanidae"),
    T("reptile", "Basiliscus plumifrons", "Corytophanidae"),
    T("reptile", "Chelonia mydas", "Cheloniidae"),
    T("reptile", "Thamnophis sirtalis", "Colubridae", families=("Natricidae",)),
    # amphibians
    T("amphibian", "Agalychnis callidryas", "Phyllomedusidae", families=("Hylidae",)),
    T("amphibian", "Dendrobates auratus", "Dendrobatidae"),
    T("amphibian", "Lithobates catesbeianus", "Ranidae", species=("Aquarana catesbeiana", "Rana catesbeiana"),
      genera=("Rana", "Aquarana")),
    # butterflies / dragonflies
    T("butterfly", "Morpho peleides", "Nymphalidae"),
    T("butterfly", "Danaus plexippus", "Nymphalidae"),
    T("butterfly", "Heliconius erato", "Nymphalidae"),
    T("butterfly", "Papilio machaon", "Papilionidae"),
    T("dragonfly", "Anax junius", "Aeshnidae"),
    T("dragonfly", "Libellula pulchella", "Libellulidae"),
    # plants (genus is the target: the plant list is genus centroids)
    T("plant", "Heliconia rostrata", "Heliconiaceae"),
    T("plant", "Guzmania lingulata", "Bromeliaceae", note="bromeliad"),
    T("plant", "Cattleya skinneri", "Orchidaceae"),
    T("plant", "Monstera deliciosa", "Araceae"),
    T("plant", "Rosa canina", "Rosaceae"),
    T("plant", "Taraxacum officinale", "Asteraceae"),
    T("plant", "Helianthus annuus", "Asteraceae"),
    T("plant", "Quercus robur", "Fagaceae"),
    # hard cases
    dict(group="hard", name="juvenile bald eagle", cat=None, search="juvenile bald eagle Haliaeetus leucocephalus",
         species={"Haliaeetus leucocephalus"}, genera={"Haliaeetus"}, families={"Accipitridae"}, note="juvenile bird"),
    dict(group="hard", name="juvenile herring gull", cat=None, search="Larus argentatus juvenile",
         species={"Larus argentatus"}, genera={"Larus"}, families={"Laridae"}, note="juvenile bird"),
    dict(group="hard", name="scarlet macaw, small in frame", cat=None, search=None, synth="small:Ara macao",
         species={"Ara macao"}, genera={"Ara"}, families={"Psittacidae"}, note="synthetic: 30% of frame, blurred surround"),
    dict(group="hard", name="toucan + macaw in one frame", cat=None, search=None, synth="pair:Ramphastos sulfuratus|Ara macao",
         species={"Ramphastos sulfuratus", "Ara macao"}, genera={"Ramphastos", "Ara"},
         families={"Ramphastidae", "Psittacidae"}, note="synthetic: two photos side by side"),
    dict(group="nonwild", name="Eiffel Tower", cat=None, search="Eiffel Tower Paris", species=set(), genera=set(), families=set(),
         note="building"),
    dict(group="nonwild", name="Golden Gate Bridge", cat=None, search="Golden Gate Bridge San Francisco", species=set(),
         genera=set(), families=set(), note="building"),
]

BAD_TITLE = re.compile(r"map|distribution|range|skull|skeleton|egg|drawing|illustration|plate|stamp|painting|specimen|"
                       r"museum|track|nest|tadpole|larva|caterpillar|pupa|chrysalis|cocktail|dish|food|logo|diagram|"
                       r"curtis|botanical magazine|lithograph|pl\. \d|herbarium|taxidermy|fossil|coin|\.svg|\.png|\.gif|\.tif|\.pdf|\.webp|\.ogv|\.webm", re.I)


def free_licence(short):
    s = (short or "").lower().replace("_", " ")
    if "nc" in s.split() or "-nc" in s or " nc" in s or "-nd" in s or " nd" in s:
        return False
    return s.startswith(("cc0", "public domain", "pd", "cc by", "cc-by"))


def strip_tags(s):
    return html.unescape(re.sub(r"<[^>]+>", "", s or "")).strip()[:70]


def http_get(url, params=None, tries=5, stream=False):
    import requests
    last = None
    for k in range(tries):
        try:
            r = requests.get(url, params=params, headers=UA, timeout=60)
            if r.status_code == 429 or r.status_code >= 500:
                time.sleep(3 + 6 * k)
                last = f"HTTP {r.status_code}"
                continue
            return r
        except Exception as exc:
            last = str(exc)[:100]
            time.sleep(1 + k)
    print(f"    [net] {url[:60]}: {last}")
    return None


def commons_candidates(spec, rng):
    """Candidate (thumb_url, title, licence, author, page) tuples for a test spec, best guess first."""
    out = []
    tries = []
    if spec.get("cat"):
        tries.append(dict(generator="categorymembers", gcmtitle=f"Category:{spec['cat']}", gcmtype="file", gcmlimit=60))
    if spec.get("search"):
        tries.append(dict(generator="search", gsrnamespace=6, gsrsearch=f"{spec['search']} filetype:bitmap", gsrlimit=30))
    for gen in tries:
        r = http_get("https://commons.wikimedia.org/w/api.php", params=dict(
            action="query", format="json", prop="imageinfo", iiprop="url|extmetadata|size|mime", iiurlwidth=640, **gen))
        if r is None or r.status_code != 200:
            print(f"    [commons] HTTP {None if r is None else r.status_code} for {spec['name']}")
            if r is not None and r.status_code == 403:
                print("    [commons] BLOCKED (403)")
            continue
        try:
            pages = list(r.json().get("query", {}).get("pages", {}).values())
        except Exception:
            continue
        good = []
        for page in sorted(pages, key=lambda p: p.get("index", 0)):
            info = (page.get("imageinfo") or [{}])[0]
            meta = info.get("extmetadata", {})
            lic = (meta.get("LicenseShortName", {}) or {}).get("value", "")
            title = page.get("title", "")
            if not free_licence(lic) or BAD_TITLE.search(title) or info.get("mime") != "image/jpeg":
                continue
            if min(info.get("width", 0), info.get("height", 0)) < 500 or not info.get("thumburl"):
                continue
            good.append((info["thumburl"], title, lic, strip_tags((meta.get("Artist", {}) or {}).get("value", "")),
                         info.get("descriptionurl", "")))
        if spec.get("cat"):
            rng.shuffle(good)
        out.extend(good[:6])
        if out:
            break
    return out


def inat_candidates(spec, rng):
    name = spec["name"]
    if spec["group"] in ("hard", "nonwild"):
        return []
    r = http_get("https://api.inaturalist.org/v1/observations", params=dict(
        taxon_name=name, photo_license="cc0,cc-by,cc-by-sa", quality_grade="research", photos="true", per_page=8,
        order_by="votes", rank="species"))
    if r is None or r.status_code != 200:
        return []
    out = []
    try:
        for o in r.json().get("results", []):
            for ph in o.get("photos", [])[:1]:
                lic = (ph.get("license_code") or "").lower()
                if lic not in ("cc0", "cc-by", "cc-by-sa"):
                    continue
                url = (ph.get("url") or "").replace("square", "medium")
                out.append((url, f"iNaturalist observation {o.get('id')}", lic, strip_tags(ph.get("attribution", "")),
                            f"https://www.inaturalist.org/observations/{o.get('id')}"))
    except Exception:
        pass
    rng.shuffle(out)
    return out[:6]


def load_image(url, path):
    from PIL import Image
    r = http_get(url)
    if r is None or r.status_code != 200 or len(r.content) < 5000:
        return False
    open(path, "wb").write(r.content)
    try:
        im = Image.open(path)
        im.verify()
        Image.open(path).convert("RGB")
        return True
    except Exception:
        return False


def synth_image(kind, folder, fetched):
    """Builds a synthetic hard case from already-fetched photos (kept only in the temp folder)."""
    from PIL import Image, ImageFilter
    op, arg = kind.split(":", 1)
    names = arg.split("|")
    paths = []
    for n in names:
        p = fetched.get(n)
        if not p:
            return None
        paths.append(p)
    path = os.path.join(folder, f"synth_{abs(hash(kind)) % 10**6}.jpg")
    if op == "small":
        im = Image.open(paths[0]).convert("RGB")
        side = 640
        bg = im.resize((side, side)).filter(ImageFilter.GaussianBlur(25))
        small = im.resize((int(side * 0.30), int(im.height * side * 0.30 / im.width)))
        bg.paste(small, ((side - small.width) // 2, (side - small.height) // 2))
        bg.save(path, quality=92)
    else:  # pair: two centre strips side by side, square canvas
        side = 640
        canvas = Image.new("RGB", (side, side))
        for k, p in enumerate(paths):
            im = Image.open(p).convert("RGB")
            s = side / im.height
            im = im.resize((max(side // 2, round(im.width * s)), side))
            left = (im.width - side // 2) // 2
            canvas.paste(im.crop((left, 0, left + side // 2, side)), (k * side // 2, 0))
        canvas.save(path, quality=92)
    return path


def fetch_tests(folder, limit):
    os.makedirs(folder, exist_ok=True)
    rng = random.Random(7)
    tests, fetched = [], {}
    blocked = False
    print("== test photos (attribution; fetched at run time, never committed or stored) ==")
    order = [t for t in TESTS if not t.get("synth")] + [t for t in TESTS if t.get("synth")]
    for spec in order:
        if limit and len(tests) >= limit:
            break
        path = os.path.join(folder, f"t{len(tests)}.jpg")
        if spec.get("synth"):
            p = synth_image(spec["synth"], folder, fetched)
            if p:
                print(f"  [synthetic] {spec['name']} ({spec['note']}) built from photos listed above")
                tests.append(dict(spec, path=p))
            else:
                print(f"  [skip] {spec['name']}: source photos missing")
            continue
        ok = False
        for source, getter in (("inaturalist", lambda: inat_candidates(spec, rng)),
                               ("commons", lambda: commons_candidates(spec, rng))):
            for url, title, lic, author, page in getter():
                if load_image(url, path):
                    print(f"  [{source}] {spec['name']} | {title} | licence {lic} | author {author} | {page}")
                    tests.append(dict(spec, path=path))
                    fetched[spec["name"]] = path
                    ok = True
                    break
            if ok:
                break
        if not ok:
            print(f"  [skip] {spec['name']}: no free-licence photo could be fetched")
        time.sleep(1.5)
    print(f"fetched {len(tests)} of {len(order)} planned photos")
    return tests


# ---- label lists ---------------------------------------------------------------------------------------------
def build_lists(names, emb):
    """Returns (matrix float32 N x D unit rows, ranks list of 7-tuples, common list, source tag list)."""
    from build_labels import clean_common, is_vertebrate, binomial
    ranks = [tuple(n[0]) for n in names]
    cls = {}
    for r in ranks:
        if len(r) == 7 and r[1] == "Chordata":
            cls[r[2]] = cls.get(r[2], 0) + 1
    print("Chordata classes in the source (rows):", sorted(cls.items(), key=lambda kv: -kv[1])[:14])
    ranks = [r[:6] + (binomial(r),) if len(r) == 7 else r for r in ranks]
    ok = [i for i, r in enumerate(ranks) if len(r) == 7]
    vert = [i for i in ok if is_vertebrate(ranks[i]) and ranks[i][5] and ranks[i][6]]
    strict = [i for i in ok if ranks[i][5] and ranks[i][6] and ranks[i][2] == "Insecta"
              and (ranks[i][3] == "Odonata" or (ranks[i][3] == "Lepidoptera" and ranks[i][4] in BUTTERFLY_FAMILIES))]
    plant_rows = [i for i in ok if ranks[i][0] == "Plantae" and ranks[i][1] == "Tracheophyta" and ranks[i][5] and ranks[i][6]]
    groups = {}
    for i in plant_rows:
        groups.setdefault(ranks[i][:6], []).append(i)
    dim = emb.shape[1]
    sizes = {}
    mats, rk, com, tag = [], [], [], []
    for name, idx in (("vertebrates", sorted(vert)), ("butterflies_dragonflies_strict", sorted(strict))):
        m = np.asarray(emb[idx], dtype=np.float32)
        m /= np.linalg.norm(m, axis=1, keepdims=True) + 1e-12
        mats.append(m)
        rk += [ranks[i] for i in idx]
        com += [clean_common(names[i][1] if len(names[i]) > 1 else "") for i in idx]
        tag += [name] * len(idx)
        sizes[name] = len(idx)
    cents = []
    keys = sorted(groups)
    for key in keys:
        sub = np.asarray(emb[sorted(groups[key])], dtype=np.float32)
        sub /= np.linalg.norm(sub, axis=1, keepdims=True) + 1e-12
        c = sub.mean(axis=0)
        cents.append(c / (np.linalg.norm(c) + 1e-12))
    mats.append(np.stack(cents).astype(np.float32))
    rk += [k + ("",) for k in keys]
    com += [""] * len(keys)
    tag += ["plants_genus_centroids"] * len(keys)
    sizes["plants_genus_centroids"] = len(keys)
    odo = sum(1 for i in strict if ranks[i][3] == "Odonata")
    print("\n== label lists ==")
    for name, n in sizes.items():
        print(f"  {name:34s} rows={n:7d}  fp16={n * dim * 2 / 1e6:6.1f} MB  int8={n * (dim + 2) / 1e6:6.1f} MB")
    print(f"  (strict list: {odo} Odonata + {sizes['butterflies_dragonflies_strict'] - odo} butterfly-family rows)")
    total = sum(sizes.values())
    print(f"  {'combined (a+b+c)':34s} rows={total:7d}  fp16={total * dim * 2 / 1e6:6.1f} MB  int8={total * (dim + 2) / 1e6:6.1f} MB")
    return np.concatenate(mats), rk, com, np.array(tag)


def int8_rows(m):
    """Per-row symmetric int8 with a float16 scale, dequantised (what the app would compute with)."""
    scale = (np.abs(m).max(axis=1) / 127.0).astype(np.float16).astype(np.float32)
    scale = np.maximum(scale, 1e-8)
    q = np.clip(np.round(m / scale[:, None]), -127, 127)
    return (q * scale[:, None]).astype(np.float32)


# ---- scoring (mirror of the Swift rule) ----------------------------------------------------------------------
class Index:
    def __init__(self, matrix, ranks, common, logit_scale):
        self.m, self.ranks, self.common, self.scale = matrix, ranks, common, logit_scale
        self.gid = {}
        for r, rank in enumerate(RANKS):
            keys, ids = {}, np.empty(len(ranks), dtype=np.int64)
            for i, rr in enumerate(ranks):
                ids[i] = keys.setdefault(rr[:r + 1], len(keys))
            self.gid[rank] = (ids, len(keys))

    def probs(self, e):
        lg = self.scale * (self.m @ e)
        lg -= lg.max()
        p = np.exp(lg)
        return p / p.sum()

    def name(self, row, rank):
        n = self.ranks[row][RANKS.index(rank)]
        return n

    def ranked(self, p, rank, k=5):
        if rank == "species":
            order = np.argsort(-p, kind="stable")[:k]
            return [(i, float(p[i]), self.name(i, "species") or self.name(i, "genus"), self.common[i]) for i in order]
        ids, n = self.gid[rank]
        sums = np.bincount(ids, weights=p, minlength=n)
        first = np.full(n, -1, dtype=np.int64)
        # best row of each group (for its name)
        order_rows = np.argsort(-p, kind="stable")
        seen = set()
        for i in order_rows[:2000]:
            g = ids[i]
            if g not in seen:
                seen.add(g)
                first[g] = i
        top = np.argsort(-sums, kind="stable")[:k]
        out = []
        for g in top:
            row = first[g] if first[g] >= 0 else int(np.nonzero(ids == g)[0][0])
            out.append((int(row), float(sums[g]), self.name(int(row), rank), ""))
        return out

    def predict(self, e):
        p = self.probs(e)
        best = int(np.argmax(p))
        sim = float(self.m[best] @ e)
        r = self.ranks[best]
        res = dict(rank=None, top=[], kingdom=r[0], tax_class=r[2], species_p=float(p[best]), sim=sim, p=p)
        if MINIMUM_SIMILARITY > 0 and sim < MINIMUM_SIMILARITY:
            return res
        for rank, floor in MINIMUM:
            cands = self.ranked(p, rank)
            if cands and cands[0][1] >= floor and cands[0][2]:  # an empty rank name (reptile orders) is skipped, as in Swift
                res["rank"], res["top"] = rank, cands
                break
        return res

    def sentence(self, res):
        if not res["rank"] or not res["top"]:
            return "Species unclear"
        row, prob, name, common = res["top"][0]
        lead = "Probably" if prob >= PROBABLY_AT else "Possibly"
        rank = res["rank"]
        if rank == "species":
            return f"{lead} {name}" if not common else f"{lead} {article(common)} {common} ({name})"
        if rank == "genus":
            noun = kind_noun(res["kingdom"], res["tax_class"])
            return f"{lead} {article(noun)} {noun} of the genus {name}"
        return f"{lead} a member of the {rank} {name}"


def expected_keys(index, spec):
    """Names at each rank of the rows that match the expected taxon (by species, else genus, else family)."""
    for field, rank in (("species", "species"), ("genera", "genus"), ("families", "family")):
        want = spec[field]
        if not want:
            continue
        rows = [i for i, r in enumerate(index.ranks) if r[RANKS.index(rank)] in want]
        if rows:
            return {rk: {index.ranks[i][RANKS.index(rk)] for i in rows} for rk in RANKS}
    return {rk: set() for rk in RANKS}


_KEYS = {}


def analyse(index, embs, tests):
    """Per-image records for one (model variant, label format)."""
    out = []
    keys_cache = _KEYS
    for t, e in zip(tests, embs):
        res = index.predict(e)
        p = res["p"]
        rec = dict(test=t, res=res, sentence=index.sentence(res))
        rec["top5"] = index.ranked(p, "species", 5)
        rec["genus5"] = index.ranked(p, "genus", 5)
        rec["family5"] = index.ranked(p, "family", 5)
        wild = t["group"] not in ("nonwild",)
        if wild:
            ek = keys_cache.setdefault(t["name"], expected_keys(index, t))
            sp, ge, fa = t["species"], t["genera"], t["families"]
            rec["sp1"] = rec["top5"][0][2] in sp or rec["top5"][0][2] in ek["species"] and t["group"] != "plant"
            rec["sp5"] = any(x[2] in sp for x in rec["top5"])
            rec["ge1"] = rec["genus5"][0][2] in ge
            rec["ge5"] = any(x[2] in ge for x in rec["genus5"])
            rec["fa1"] = rec["family5"][0][2] in fa
            if res["rank"]:
                nm = res["top"][0][2]
                if res["rank"] == "species" and t["group"] == "plant":
                    rec["ans_ok"] = nm in ge  # plant rows are genera
                elif res["rank"] == "species":
                    rec["ans_ok"] = nm in sp or nm in ek["species"]
                else:
                    rec["ans_ok"] = nm in ek[res["rank"]] or (res["rank"] == "genus" and nm in ge) \
                        or (res["rank"] == "family" and nm in fa)
            else:
                rec["ans_ok"] = None
        else:
            rec["ans_ok"] = False if res["rank"] else None
        out.append(rec)
    return out


def pct(k, n):
    return f"{k}/{n}"


def summarise(recs):
    animals = [r for r in recs if r["test"]["group"] not in ("plant", "hard", "nonwild")]
    plants = [r for r in recs if r["test"]["group"] == "plant"]
    hard = [r for r in recs if r["test"]["group"] == "hard"]
    nonw = [r for r in recs if r["test"]["group"] == "nonwild"]
    s = dict(
        a_n=len(animals), a_sp1=sum(r["sp1"] for r in animals), a_sp5=sum(r["sp5"] for r in animals),
        a_ge1=sum(r["ge1"] for r in animals), a_fa1=sum(r["fa1"] for r in animals),
        p_n=len(plants), p_ge1=sum(r["ge1"] for r in plants), p_ge5=sum(r["ge5"] for r in plants),
        p_fa1=sum(r["fa1"] for r in plants),
        h_n=len(hard), h_sp1=sum(r["sp1"] for r in hard), h_ge1=sum(r["ge1"] for r in hard),
        nw_n=len(nonw), nw_answered=sum(1 for r in nonw if r["res"]["rank"]),
    )
    wild = animals + plants + hard
    s["w_n"] = len(wild)
    s["w_correct"] = sum(1 for r in wild if r["ans_ok"] is True)
    s["w_none"] = sum(1 for r in wild if r["ans_ok"] is None)
    s["w_wrong_conf"] = sum(1 for r in wild if r["ans_ok"] is False and r["res"]["top"] and r["res"]["top"][0][1] >= PROBABLY_AT)
    s["w_wrong_hedge"] = sum(1 for r in wild if r["ans_ok"] is False) - s["w_wrong_conf"]
    s["nw_conf"] = sum(1 for r in nonw if r["res"]["rank"] and r["res"]["top"][0][1] >= PROBABLY_AT)
    return s


def table_row(label, s):
    return (f"  {label:26s} | {pct(s['a_sp1'], s['a_n']):>6s} {pct(s['a_sp5'], s['a_n']):>6s} {pct(s['a_ge1'], s['a_n']):>6s} "
            f"{pct(s['a_fa1'], s['a_n']):>6s} | {pct(s['p_ge1'], s['p_n']):>5s} {pct(s['p_ge5'], s['p_n']):>5s} "
            f"{pct(s['p_fa1'], s['p_n']):>5s} | {s['w_correct']:>3d} {s['w_wrong_conf']:>3d} {s['w_wrong_hedge']:>3d} "
            f"{s['w_none']:>3d} | {s['nw_answered']}/{s['nw_n']} ({s['nw_conf']} sure)")


TABLE_HEAD = ("  model + labels             | animals: sp1  sp5   gen1  fam1 | plants: gen1 gen5 fam1 | answers: ok sure-wrong "
              "hedged-wrong none | non-wildlife answered")


def group_breakdown(recs):
    print("  group      n  sp1  sp5  gen1 fam1 answer-ok sure-wrong")
    for g in ("bird", "mammal", "reptile", "amphibian", "butterfly", "dragonfly", "plant", "hard"):
        rs = [r for r in recs if r["test"]["group"] == g]
        if not rs:
            continue
        ok = sum(1 for r in rs if r["ans_ok"] is True)
        sw = sum(1 for r in rs if r["ans_ok"] is False and r["res"]["top"][0][1] >= PROBABLY_AT)
        print(f"  {g:10s} {len(rs):2d} {sum(r['sp1'] for r in rs):4d} {sum(r['sp5'] for r in rs):4d} "
              f"{sum(r['ge1'] for r in rs):5d} {sum(r['fa1'] for r in rs):4d} {ok:9d} {sw:10d}")


# ---- embeddings ----------------------------------------------------------------------------------------------
def embed_variants(tests, bits_list):
    import torch
    import open_clip
    from convert import Encoder, preprocess, fake_quant_
    torch.set_num_threads(os.cpu_count() or 2)
    model, _, _ = open_clip.create_model_and_transforms(MODEL)
    model.eval()
    mean = list(getattr(model.visual, "image_mean", None) or open_clip.OPENAI_DATASET_MEAN)
    std = list(getattr(model.visual, "image_std", None) or open_clip.OPENAI_DATASET_STD)
    logit_scale = float(model.logit_scale.exp())
    enc = Encoder(model, mean, std).eval()
    tensors = [preprocess(t["path"], mean, std) for t in tests]
    out = {}
    for bits in [None] + list(bits_list):
        m = enc if bits is None else copy.deepcopy(enc)
        if bits is not None:
            fake_quant_(m.model.visual, bits)
        t0 = time.time()
        with torch.no_grad():
            out["fp32" if bits is None else f"{bits}bit"] = [m(x).flatten().numpy().astype(np.float32) for x in tensors]
        print(f"  embedded {len(tensors)} photos with {'fp32' if bits is None else str(bits) + '-bit simulated'} weights "
              f"in {time.time() - t0:.0f} s")
        if bits is not None:
            del m
    return out, logit_scale


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default="work/accuracy")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--cache", default=os.path.expanduser("~/.cache/species-id"))
    args = ap.parse_args()
    t_start = time.time()
    folder = os.path.join(args.work, "_photos")
    tests = fetch_tests(folder, args.limit)
    if len(tests) < 10:
        print("TOO FEW PHOTOS FETCHED: the accuracy check cannot mean anything; stopping.")
        sys.exit(1)

    from huggingface_hub import hf_hub_download
    names = json.load(open(hf_hub_download(REPO, NAMES, repo_type="dataset", local_dir=args.cache)))
    emb = np.load(hf_hub_download(REPO, EMB, repo_type="dataset", local_dir=args.cache), mmap_mode="r")
    if emb.shape[0] != len(names) and emb.shape[1] == len(names):
        emb = np.ascontiguousarray(emb.T)
    emb = np.asarray(emb)
    matrix, ranks, common, tags = build_lists(names, emb)
    del emb

    print("\n== embedding the photos ==")
    embs, logit_scale = embed_variants(tests, (8, 6, 4))
    print(f"logit scale {logit_scale:.2f}; elapsed so far {time.time() - t_start:.0f} s")

    m16 = matrix.astype(np.float16).astype(np.float32)
    m8 = int8_rows(matrix)
    idx = {"fp16": Index(m16, ranks, common, logit_scale), "int8": Index(m8, ranks, common, logit_scale)}
    idx["fp32"] = Index(matrix, ranks, common, logit_scale)

    base = analyse(idx["fp16"], embs["fp32"], tests)

    print("\n== per image: fp32 weights, fp16 labels, combined list ==")
    for r in base:
        t, res = r["test"], r["res"]
        exp = "/".join(sorted(t["species"])) or "(not wildlife)"
        print(f"- {t['name']} [{t['group']}] expected {exp}; family {'/'.join(sorted(t['families'])) or '-'}")
        print("    top5 species: " + "; ".join(f"{n}{' (' + c + ')' if c else ''} {p:.2f}" for _, p, n, c in r["top5"]))
        print("    top3 genus: " + "; ".join(f"{n} {p:.2f}" for _, p, n, _c in r["genus5"][:3])
              + " | top3 family: " + "; ".join(f"{n} {p:.2f}" for _, p, n, _c in r["family5"][:3]))
        verdict = {True: "correct", False: "WRONG", None: "no answer"}[r["ans_ok"]]
        sure = res["top"] and res["top"][0][1] >= PROBABLY_AT
        print(f"    app answer: \"{r['sentence']}\" [{res['rank']}, {verdict}{', CONFIDENT' if sure and r['ans_ok'] is False else ''}]"
              f"  best cosine {res['sim']:.3f}")

    print("\n== per group (fp32 weights, fp16 labels) ==")
    group_breakdown(base)

    print("\n== summary table (counts; sp1/sp5 = species top-1/top-5, gen1 / fam1 = top-1 at that rank; "
          "plants are genus rows) ==")
    print(TABLE_HEAD)
    print(table_row("fp32 + fp32 labels", summarise(analyse(idx["fp32"], embs["fp32"], tests))))
    for mv in ("fp32", "8bit", "6bit", "4bit"):
        for lf in ("fp16", "int8"):
            print(table_row(f"{mv} + {lf} labels", summarise(analyse(idx[lf], embs[mv], tests))))
    print("  (answers: ok = app sentence correct at its own rank; sure-wrong = wrong and said 'Probably'; hedged-wrong = wrong, said"
          " 'Possibly'; none = 'Species unclear'. Hard cases are included in the answers columns.)")

    print("\n== embedding damage vs fp32 (cosine of the image embedding) ==")
    for mv in ("8bit", "6bit", "4bit"):
        c = [float(a @ b) for a, b in zip(embs[mv], embs["fp32"])]
        changed = sum(1 for a, b in zip(analyse(idx["fp16"], embs[mv], tests), base)
                      if a["top5"][0][2] != b["top5"][0][2])
        print(f"  {mv}: min {min(c):.5f} mean {np.mean(c):.5f}; top-1 species changed on {changed}/{len(tests)} photos")

    print("\n== minimumSimilarity guard: best cosine similarity of each photo to any row (fp32, fp16 labels) ==")
    wild = sorted(r["res"]["sim"] for r in base if r["test"]["group"] != "nonwild")
    nonw = [(r["test"]["name"], r["res"]["sim"]) for r in base if r["test"]["group"] == "nonwild"]
    print(f"  wildlife photos: min {wild[0]:.3f} p10 {wild[len(wild) // 10]:.3f} median {wild[len(wild) // 2]:.3f} max {wild[-1]:.3f}")
    for n, s in nonw:
        print(f"  non-wildlife '{n}': {s:.3f}")
    print("  lowest five wildlife: " + "; ".join(f"{r['test']['name']} {r['res']['sim']:.3f}"
                                                for r in sorted((r for r in base if r["test"]["group"] != "nonwild"),
                                                                key=lambda r: r["res"]["sim"])[:5]))
    if nonw:
        sep = max(s for _, s in nonw) < wild[0]
        print(f"  a single threshold separates ALL non-wildlife photos from ALL wildlife photos: {sep}")

    # the animals-only list, to show what the plant rows cost
    animal_rows = np.array([t != "plants_genus_centroids" for t in tags])
    a_idx = Index(m16[animal_rows], [r for r, k in zip(ranks, animal_rows) if k],
                  [c for c, k in zip(common, animal_rows) if k], logit_scale)
    print("\n== same photos against a+b only (no plant rows): animals + hard summary, for the cost of the plant rows ==")
    print(TABLE_HEAD)
    print(table_row("fp32 + fp16, a+b only", summarise(analyse(a_idx, embs["fp32"], tests))))

    shutil.rmtree(folder, ignore_errors=True)
    print(f"\ntotal time {time.time() - t_start:.0f} s; photos deleted")


if __name__ == "__main__":
    main()
