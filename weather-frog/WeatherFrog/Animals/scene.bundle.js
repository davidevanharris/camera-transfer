(() => {
  // js/util.js
  var esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  var store = {
    get(key, fallback) {
      try {
        const v = localStorage.getItem(key);
        return v == null ? fallback : JSON.parse(v);
      } catch (e) {
        return fallback;
      }
    },
    set(key, value) {
      try {
        localStorage.setItem(key, JSON.stringify(value));
        return true;
      } catch (e) {
        return false;
      }
    },
    del(key) {
      try {
        localStorage.removeItem(key);
      } catch (e) {
      }
    }
  };
  var fmt = (opts) => new Intl.DateTimeFormat("en-US", { timeZone: "UTC", ...opts });
  var F = {
    hour: fmt({ hour: "numeric" }),
    time: fmt({ hour: "numeric", minute: "2-digit" }),
    wd: fmt({ weekday: "short" }),
    wdl: fmt({ weekday: "long" }),
    date: fmt({ weekday: "long", month: "long", day: "numeric" })
  };

  // js/state.js
  var params = new URLSearchParams(location.search);
  var guessUnits = () => /^en-(US|LR|MM)$/i.test(navigator.language || "") ? "imperial" : "metric";
  var S = {
    demo: params.get("demo") === "1",
    places: store.get("wf-places", []),
    sel: store.get("wf-sel", 0),
    units: store.get("wf-units", null) || guessUnits(),
    favs: store.get("wf-favs", []),
    calm: store.get("wf-calm", false) === true,
    art: store.get("wf-art", "storybook"),
    // the scene's art style (see artstyles.js)
    speed: store.get("wf-speed", 1),
    // how fast the animals move: 1 is the gentle default
    custom: store.get("wf-custom", []),
    order: store.get("wf-order", null),
    weather: /* @__PURE__ */ new Map(),
    // place id -> normalised weather
    loading: /* @__PURE__ */ new Set(),
    preview: null,
    // index into the hourly strip being previewed, or null for "now"
    tab: "forecast",
    demoMood: "sunny",
    demoOffset: 0,
    actions: {}
  };
  if (!(typeof S.speed === "number" && S.speed >= 0.25 && S.speed <= 3)) S.speed = 1;
  if (!Array.isArray(S.places)) S.places = [];
  if (!(S.sel >= 0 && S.sel < S.places.length)) S.sel = 0;
  if (!Array.isArray(S.favs)) S.favs = [];
  if (!Array.isArray(S.custom)) S.custom = [];
  S.custom = S.custom.filter((c) => c && typeof c.id === "string" && typeof c.name === "string" && isFinite(c.lo) && isFinite(c.hi));
  var CARD_KEYS = ["animals", "favs", "wear", "next2", "hourly", "days", "details"];
  S.order = Array.isArray(S.order) ? S.order.filter((k, i, a) => CARD_KEYS.includes(k) && a.indexOf(k) === i) : [];
  if (S.order.length && !S.order.includes("animals")) S.order.unshift("animals");
  CARD_KEYS.forEach((k) => {
    if (!S.order.includes(k)) S.order.push(k);
  });

  // js/data/animals.js
  var ANIMALS = [
    {
      "id": "glass-manduriacu",
      "kind": "Glass frog",
      "common": "Manduriacu glass frog",
      "latin": "Nymphargus manduriacu",
      "landscape": "choco",
      "move": "hop",
      "behaviours": [
        "sitting on a broad green leaf",
        "hopping, mid-leap with legs stretched (movement frame 1)",
        "landing from a hop, legs tucked (movement frame 2)",
        "catching a tiny insect with its tongue",
        "calling from under a leaf with its throat pouch puffed out",
        "asleep, flattened against a leaf with eyes closed"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List (as shown on AmphibiaWeb)",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/8966",
      "climate": "unclear",
      "quote": "it is seriously endangered by mining activities",
      "homeSentence": 'Manduriacu glass frogs are Critically Endangered; scientists writing in PeerJ say "it is seriously endangered by mining activities," the biggest danger they found.',
      "kidSentence": "This tiny see-through frog lives by forest streams. Digging mines nearby is its biggest danger.",
      "quoteSource": "PeerJ (Guayasamin et al. 2019, peer-reviewed)",
      "quoteUrl": "https://pmc.ncbi.nlm.nih.gov/articles/PMC6404656",
      "learnMore": "The Manduriacu glass frog is a tiny frog with see-through skin. It lives beside streams in misty mountain forest on the Pacific side of the Andes in Ecuador, and has only been found in the R\xEDo Manduriacu Reserve. Scientists say mining for gold and copper is its biggest danger. They have not named climate change as a main threat. Good news: local landowners have protected this forest for decades, and Fundaci\xF3n EcoMinga helps manage it.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "R\xEDo Manduriacu Reserve, Imbabura Province, Ecuador (only known site)",
      "habitat": "Vegetation beside small streams in dense lower montane forest, about 1,215\u20131,242 m",
      "photos": [],
      "sources": [
        {
          "title": "Nymphargus manduriacu species account",
          "organisation": "AmphibiaWeb (UC Berkeley)",
          "url": "https://amphibiaweb.org/species/8966"
        },
        {
          "title": "A new glassfrog (Centrolenidae) from the Choc\xF3-Andean R\xEDo Manduriacu Reserve, Ecuador, endangered by mining",
          "organisation": "PeerJ (peer-reviewed), via PubMed Central",
          "url": "https://pmc.ncbi.nlm.nih.gov/articles/PMC6404656"
        },
        {
          "title": "Corruption, gold mining threaten a new see-through glass frog",
          "organisation": "National Geographic",
          "url": "https://www.nationalgeographic.com/animals/article/translucent-glass-frog-species-found-in-ecuador"
        },
        {
          "title": "Rediscovery of Nymphargus balionotus at the R\xEDo Manduriacu Reserve (mentions Rhaebo olallai)",
          "organisation": "Amphibian & Reptile Conservation (peer-reviewed)",
          "url": "https://archive.org/download/biostor-286465/biostor-286465.pdf"
        }
      ]
    },
    {
      "id": "glass-balionotus",
      "kind": "Glass frog",
      "common": "Mindo glass frog",
      "latin": "Nymphargus balionotus",
      "landscape": "choco",
      "move": "hop",
      "behaviours": [
        "sitting on a broad green leaf",
        "hopping, mid-leap with legs stretched (movement frame 1)",
        "landing from a hop, legs tucked (movement frame 2)",
        "catching a tiny insect with its tongue",
        "clinging to a wet rock beside a tiny waterfall",
        "asleep, flattened against a leaf with eyes closed"
      ],
      "status": "EN",
      "statusAuthority": "IUCN Red List (as shown on AmphibiaWeb)",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/1755",
      "climate": "unclear",
      "quote": "due to pressure from a mining company that is currently prospecting",
      "homeSentence": 'Mindo glass frogs are Endangered; Amphibian & Reptile Conservation says their last known home is at risk "due to pressure from a mining company that is currently prospecting."',
      "kidSentence": "Mindo glass frogs have one known home left. Miners are searching for metal there.",
      "quoteSource": "Amphibian & Reptile Conservation (Maynard et al., peer-reviewed)",
      "quoteUrl": "https://archive.org/download/biostor-286465/biostor-286465.pdf",
      "learnMore": "The Mindo glass frog is a small frog that climbs on plants beside streams in evergreen mountain forests on the Andes' western slopes. It was found in Ecuador and Colombia, but scientists say the R\xEDo Manduriacu Reserve in Ecuador now holds the only population they know is still alive. Mining nearby is the main worry; climate change has not been named as its main threat. Good news: it lives inside a private nature reserve.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Western slope of the Andes (Cordillera Occidental), Ecuador and Colombia; only known living population in R\xEDo Manduriacu Reserve, Imbabura, Ecuador",
      "habitat": "Vegetation along streams in evergreen montane forest with many epiphytes and a canopy under about 25 m",
      "photos": [],
      "sources": [
        {
          "title": "Nymphargus balionotus species account",
          "organisation": "AmphibiaWeb (UC Berkeley)",
          "url": "https://amphibiaweb.org/species/1755"
        },
        {
          "title": "Rediscovery of the Mindo Glassfrog, Nymphargus balionotus, at the R\xEDo Manduriacu Reserve, Ecuador",
          "organisation": "Amphibian & Reptile Conservation (peer-reviewed)",
          "url": "https://archive.org/download/biostor-286465/biostor-286465.pdf"
        },
        {
          "title": "Same article (journal PDF)",
          "organisation": "Amphibian & Reptile Conservation",
          "url": "https://www.amphibian-reptile-conservation.org/pdfs/Volume/Vol_14_no_2/ARC_14_2_%5BGeneral_Section%5D_172-184_e245.pdf"
        }
      ]
    },
    {
      "id": "glass-nouns",
      "kind": "Glass frog",
      "common": "Nouns' glass frog",
      "latin": "Hyalinobatrachium nouns",
      "landscape": "choco",
      "move": "hop",
      "behaviours": [
        "sitting on a broad green leaf",
        "hopping, mid-leap with legs stretched (movement frame 1)",
        "landing from a hop, legs tucked (movement frame 2)",
        "catching a tiny insect with its tongue",
        "guarding a clump of clear jelly eggs on the underside of a leaf",
        "asleep, flattened against a leaf with eyes closed"
      ],
      "status": "EN",
      "statusAuthority": "Recommended by the scientists who described it (PeerJ 2022, peer-reviewed); not yet an official IUCN Red List listing",
      "statusLabel": "Scientists recommend Endangered; not yet officially listed",
      "statusUrl": "https://pmc.ncbi.nlm.nih.gov/articles/PMC8935995",
      "climate": "unclear",
      "quote": "were observed in areas with active mining operations",
      "homeSentence": `Scientists say Nouns' glass frogs should count as Endangered; UC Berkeley reports they "were observed in areas with active mining operations," their biggest danger.`,
      "kidSentence": "Nouns' glass frogs live by misty mountain streams, where people dig mines and cut trees.",
      "quoteSource": "UC Berkeley Rausser College of Natural Resources (news about the PeerJ study)",
      "quoteUrl": "https://nature.berkeley.edu/node/15199",
      "learnMore": "Nouns' glass frog is a see-through green frog with yellow spots. It lives along streams in misty mountain forests of the Tois\xE1n Mountains in northern Ecuador, in the R\xEDo Manduriacu Reserve and Los Cedros Protected Forest. Mining and cutting down forest are its main dangers; scientists have not named climate change as its main threat. Good news: dads guard their eggs on leaves, and both places where it lives are protected forests.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "R\xEDo Manduriacu Reserve and Bosque Protector Los Cedros, Tois\xE1n Mountain Range, Imbabura Province, Ecuador",
      "habitat": "Streams in premontane wet forest and cloud forest, about 1,133\u20131,501 m",
      "photos": [],
      "sources": [
        {
          "title": "Two new glassfrogs (Centrolenidae: Hyalinobatrachium) from Ecuador, with comments on the endangered biodiversity of the Andes",
          "organisation": "PeerJ (peer-reviewed), via PubMed Central",
          "url": "https://pmc.ncbi.nlm.nih.gov/articles/PMC8935995"
        },
        {
          "title": "Two endangered glass frogs discovered near Andean mining sites",
          "organisation": "UC Berkeley Rausser College of Natural Resources",
          "url": "https://nature.berkeley.edu/node/15199"
        },
        {
          "title": "Hyalinobatrachium nouns (distribution)",
          "organisation": "Amphibian Species of the World (American Museum of Natural History)",
          "url": "https://amphibiansoftheworld.amnh.org/Amphibia/Anura/Centrolenidae/Hyalinobatrachinae/Hyalinobatrachium/Hyalinobatrachium-nouns"
        },
        {
          "title": "Two new glass frog species discovered in Ecuadorian Andes (color description)",
          "organisation": "Reptiles Magazine",
          "url": "https://reptilesmagazine.com/two-new-glass-frog-species-discovered-in-ecuadorian-andes/"
        }
      ]
    },
    {
      "id": "glass-mashpi",
      "kind": "Glass frog",
      "common": "Mashpi glass frog",
      "latin": "Hyalinobatrachium mashpi",
      "landscape": "choco",
      "move": "hop",
      "behaviours": [
        "sitting on a broad green leaf",
        "hopping, mid-leap with legs stretched (movement frame 1)",
        "landing from a hop, legs tucked (movement frame 2)",
        "catching a tiny insect with its tongue",
        "a father guarding a clump of clear jelly eggs on a leaf, its red heart visible through its belly",
        "asleep, flattened against a leaf with eyes closed"
      ],
      "status": "EN",
      "statusAuthority": "Recommended by the scientists who described it (PeerJ 2022, peer-reviewed); not yet an official IUCN Red List listing",
      "statusLabel": "Scientists recommend Endangered; not yet officially listed",
      "statusUrl": "https://pmc.ncbi.nlm.nih.gov/articles/PMC8935995",
      "climate": "unclear",
      "quote": "Threatened by mining and other exploitative industries",
      "homeSentence": 'Scientists say Mashpi glass frogs should count as Endangered; their PeerJ study says these frogs are "Threatened by mining and other exploitative industries."',
      "kidSentence": "Mashpi glass frogs live in cloud forests. Mines and tree cutting are their big worry.",
      "quoteSource": "PeerJ (Guayasamin, Brunner et al. 2022, peer-reviewed)",
      "quoteUrl": "https://pmc.ncbi.nlm.nih.gov/articles/PMC8935995",
      "learnMore": "The Mashpi glass frog is a tiny see-through frog from cloud forests near the Mashpi River in northwestern Ecuador. Scientists first mixed it up with the reticulated glass frog, until its special call and DNA showed it was new. Mining and forest cutting nearby are its main dangers; climate change has not been named as its main threat. Good news: it lives inside nature reserves such as the Mashpi Reserve.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Mashpi, Tayra and Amagusa reserves, Pichincha Province, Ecuador",
      "habitat": "Streams in premontane wet forest and cloud forest, about 976\u20131,137 m",
      "photos": [],
      "sources": [
        {
          "title": "Two new glassfrogs (Centrolenidae: Hyalinobatrachium) from Ecuador",
          "organisation": "PeerJ (peer-reviewed), via PubMed Central",
          "url": "https://pmc.ncbi.nlm.nih.gov/articles/PMC8935995"
        },
        {
          "title": "Two endangered glass frogs discovered near Andean mining sites (confusion with H. valerioi)",
          "organisation": "UC Berkeley Rausser College of Natural Resources",
          "url": "https://nature.berkeley.edu/node/15199"
        },
        {
          "title": "Two Endangered Glass Frogs Discovered Near Andean Mining Sites (Tayra Reserve deforestation)",
          "organisation": "UC Berkeley Office for Research",
          "url": "https://vcresearch.berkeley.edu/node/27629"
        },
        {
          "title": "Hyalinobatrachium mashpi taxonomic treatment (red heart visible, localities)",
          "organisation": "Plazi (from PeerJ 2022)",
          "url": "https://publication.plazi.org/GgServer/html/03CBA42AC948FFC4FE3BFA0A7F2CFA6C"
        },
        {
          "title": "Two new glass frog species discovered in Ecuadorian Andes (elevations, color)",
          "organisation": "Reptiles Magazine",
          "url": "https://reptilesmagazine.com/?p=114715"
        }
      ]
    },
    {
      "id": "sloth-pygmy",
      "kind": "Sloth",
      "common": "Pygmy three-toed sloth",
      "latin": "Bradypus pygmaeus",
      "landscape": "escudo",
      "move": "climb",
      "behaviours": [
        "hanging under a branch by all four limbs, face toward us",
        "climbing slowly along a branch, one arm reaching forward (movement frame 1)",
        "climbing slowly along a branch, the other arm reaching forward (movement frame 2)",
        "hanging by its back legs and eating red mangrove leaves",
        "swimming calmly with its head above the water",
        "asleep curled up in the fork of a tree"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/61925/210445926",
      "climate": "one of several",
      "quote": "The primary threats to the pygmy sloth are increased development and tourism.",
      "homeSentence": 'Pygmy sloths are Critically Endangered; the U.S. Fish and Wildlife Service says "The primary threats to the pygmy sloth are increased development and tourism."',
      "kidSentence": "Pygmy sloths live on one tiny island. Building and visitors are their biggest worry.",
      "quoteSource": "U.S. Fish and Wildlife Service",
      "quoteUrl": "https://www.fws.gov/story/2024-03/small-wonder-island-sloth-proposed-endangered-species-act-protection",
      "learnMore": "Pygmy three-toed sloths are the smallest sloths. They live only on Isla Escudo de Veraguas, a tiny island off Panama, munching mangrove leaves and resting in forest trees. Building and tourism are the biggest worries. Climate change matters too: rising seas and erosion can shrink their island home, and storms are a risk. Good news: the U.S. Fish and Wildlife Service has proposed protecting them under the Endangered Species Act.",
      "indigenous": "Isla Escudo lies within the Ng\xE4be-Bugl\xE9 Comarca, an Indigenous territory in Panama. Sloth conservation here works with the Indigenous government and local fishers, and teaches Indigenous communities and schoolchildren about the island.",
      "indigenousUrl": "https://www.si.edu/newsdesk/releases/more-endangered-pygmy-sloths-panama-previously-estimated",
      "range": "Isla Escudo de Veraguas, Bocas del Toro, Panama (only)",
      "habitat": "Red mangroves along the island's edge and dense tropical rainforest in the island's interior",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a0/Perezoso_La_Mochila.jpg/960px-Perezoso_La_Mochila.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a0/Perezoso_La_Mochila.jpg/960px-Perezoso_La_Mochila.jpg",
          "title": "Photo of a pygmy three-toed sloth",
          "author": "Lider Sucre",
          "credit": "Photo: Lider Sucre, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Perezoso_La_Mochila.jpg"
        }
      ],
      "sources": [
        {
          "title": "Bradypus pygmaeus assessment",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/61925/210445926"
        },
        {
          "title": "Bradypus pygmaeus assessment PDF (habitat: mangroves and interior forest)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/pdf/210445926"
        },
        {
          "title": "Small Wonder: Island Sloth Proposed for Endangered Species Act Protection",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://www.fws.gov/story/2024-03/small-wonder-island-sloth-proposed-endangered-species-act-protection"
        },
        {
          "title": "More Endangered Pygmy Sloths in Panama Than Previously Estimated",
          "organisation": "Smithsonian Tropical Research Institute",
          "url": "https://www.si.edu/newsdesk/releases/more-endangered-pygmy-sloths-panama-previously-estimated"
        },
        {
          "title": "Conserving the pygmy sloth: Project Summary 2017",
          "organisation": "EDGE of Existence (ZSL)",
          "url": "https://www.edgeofexistence.org/wp-content/uploads/2017/01/Conserving-the-pygmy-sloth_ProjectSummary-2017.pdf"
        },
        {
          "title": "Bradypus pygmaeus taxonomic treatment (appearance)",
          "organisation": "Plazi (Handbook of the Mammals of the World)",
          "url": "https://treatment.plazi.org/id/03c187e32b15-ffc0-6615-f835f588bd3f"
        }
      ]
    },
    {
      "id": "sloth-maned",
      "kind": "Sloth",
      "common": "Northern maned sloth",
      "latin": "Bradypus torquatus",
      "landscape": "atlantic",
      "move": "climb",
      "behaviours": [
        "hanging under a branch by all four limbs, face toward us",
        "climbing slowly along a branch, one arm reaching forward (movement frame 1)",
        "climbing slowly along a branch, the other arm reaching forward (movement frame 2)",
        "hanging by its back legs and eating young cecropia leaves",
        "swimming calmly with its head above the water",
        "asleep curled up in the fork of a tree"
      ],
      "status": "EN",
      "statusAuthority": "IUCN Red List (moved from Vulnerable to Endangered in 2025)",
      "statusLabel": null,
      "statusUrl": "https://nc.iucnredlist.org/redlist/content/attachment_files/2025-1_RL_Table_7.pdf",
      "climate": "one of several",
      "quote": "threatened by the continued loss and fragmentation of suitable habitat",
      "homeSentence": 'Northern maned sloths are Endangered; the IUCN says they are "threatened by the continued loss and fragmentation of suitable habitat," with climate change adding pressure.',
      "kidSentence": "Maned sloths need forest in one big piece. Warmer weather adds extra trouble.",
      "quoteSource": "IUCN Red List (species fact sheet)",
      "quoteUrl": "https://nc.iucnredlist.org/redlist/amazing-species/bradypus-torquatus/pdfs/original/bradypus-torquatus.pdf",
      "learnMore": "The northern maned sloth has a shaggy black mane around its neck. It lives in the Atlantic Forest of Bahia and Sergipe in Brazil, even in shady cocoa farms under native trees. Forest clearing is its biggest problem. Scientists warn climate change may make some forest less suitable, but letting forests grow back could help. Good news: it lives in protected places such as Una Biological Reserve in Bahia.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Bahia and Sergipe, northeastern Brazil",
      "habitat": "Wet evergreen Atlantic Forest, regenerating forest and cabrucas (cocoa grown under native forest shade)",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/96/Bradypus_torquatus_18774775.jpg/960px-Bradypus_torquatus_18774775.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/96/Bradypus_torquatus_18774775.jpg/960px-Bradypus_torquatus_18774775.jpg",
          "title": "Photo of a northern maned sloth",
          "author": "deboas",
          "credit": "Photo: deboas, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Bradypus_torquatus_18774775.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/b/b3/Bradypus_torquatus_18774568.jpg/960px-Bradypus_torquatus_18774568.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/b/b3/Bradypus_torquatus_18774568.jpg/960px-Bradypus_torquatus_18774568.jpg",
          "title": "Photo of a northern maned sloth",
          "author": "deboas",
          "credit": "Photo: deboas, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Bradypus_torquatus_18774568.jpg"
        }
      ],
      "sources": [
        {
          "title": "IUCN Red List version 2025-1, Table 7 (Northern Maned Sloth VU to EN)",
          "organisation": "IUCN Red List",
          "url": "https://nc.iucnredlist.org/redlist/content/attachment_files/2025-1_RL_Table_7.pdf"
        },
        {
          "title": "Maned Three-toed Sloth fact sheet",
          "organisation": "IUCN Red List",
          "url": "https://nc.iucnredlist.org/redlist/amazing-species/bradypus-torquatus/pdfs/original/bradypus-torquatus.pdf"
        },
        {
          "title": "Natural forest regeneration on anthropized landscapes could overcome climate change effects on the endangered maned sloth",
          "organisation": "Journal of Mammalogy (peer-reviewed)",
          "url": "https://bioone.org/journals/journal-of-mammalogy/volume-103/issue-6/gyac084/Natural-forest-regeneration-on-anthropized-landscapes-could-overcome-climate-change/10.1093/jmammal/gyac084.full"
        },
        {
          "title": "Taxonomic revision of maned sloths (north = Bahia and Sergipe)",
          "organisation": "Journal of Mammalogy (summary via EBSCO)",
          "url": "https://www.ebsco.com/articles/environmental-sciences/0102d634-9155-5195-92e7-f70cb787f034/taxonomic-revision-of-maned-sloths-subgenus-bradypus-scaeopus-pilosa-bradypodidae-with-revalidation-of-bradypus-crinitus-gray-1850/"
        },
        {
          "title": "Maned sloth species page (habitat, mane)",
          "organisation": "IUCN SSC Anteater, Sloth and Armadillo Specialist Group",
          "url": "https://www.xenarthrans.org/species/sloths/maned-sloth/"
        }
      ]
    },
    {
      "id": "sloth-southern-maned",
      "kind": "Sloth",
      "common": "Southern maned sloth",
      "latin": "Bradypus crinitus",
      "landscape": "atlantic",
      "move": "climb",
      "behaviours": [
        "hanging under a branch by all four limbs, face toward us",
        "climbing slowly along a branch, one arm reaching forward (movement frame 1)",
        "climbing slowly along a branch, the other arm reaching forward (movement frame 2)",
        "hanging by its back legs and eating tender forest leaves",
        "swimming calmly with its head above the water",
        "asleep curled up in the fork of a tree"
      ],
      "status": "EN",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/237133936/237141184",
      "climate": "one of several",
      "quote": "Climate change and habitat loss have been identified as the main causes",
      "homeSentence": 'Southern maned sloths are Endangered; scientists in the Journal of Mammalogy say "Climate change and habitat loss have been identified as the main causes" of extinctions.',
      "kidSentence": "Southern maned sloths need forest. Losing trees and a changing climate make life harder.",
      "quoteSource": "Journal of Mammalogy (Santos et al. 2022, peer-reviewed)",
      "quoteUrl": "https://repositorio.ufmg.br/bitstream/1843/72124/2/Natural%20forest%20regeneration.pdfA.pdf",
      "learnMore": "The southern maned sloth was only recognized as its own species in 2022. It lives in Atlantic Forest in Esp\xEDrito Santo and Rio de Janeiro, Brazil, and is often a bit grayer than its northern cousin. Losing forest is a big danger, and the IUCN also lists climate change, including droughts and shifting habitat. Good news: scientists found that letting forests grow back could help protect maned sloths.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Esp\xEDrito Santo and Rio de Janeiro, southeastern Brazil",
      "habitat": "Atlantic Forest (evergreen tropical forest)",
      "photos": [],
      "sources": [
        {
          "title": "Bradypus crinitus assessment (EN, assessed 2024, published 2025; threats include climate change & severe weather)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/237133936/237141184"
        },
        {
          "title": "Natural forest regeneration on anthropized landscapes could overcome climate change effects on the endangered maned sloth (PDF)",
          "organisation": "Journal of Mammalogy (peer-reviewed), UFMG repository",
          "url": "https://repositorio.ufmg.br/bitstream/1843/72124/2/Natural%20forest%20regeneration.pdfA.pdf"
        },
        {
          "title": "Taxonomic revision of maned sloths (south = Esp\xEDrito Santo and Rio de Janeiro)",
          "organisation": "Journal of Mammalogy (summary via EBSCO)",
          "url": "https://www.ebsco.com/articles/environmental-sciences/0102d634-9155-5195-92e7-f70cb787f034/taxonomic-revision-of-maned-sloths-subgenus-bradypus-scaeopus-pilosa-bradypodidae-with-revalidation-of-bradypus-crinitus-gray-1850/"
        },
        {
          "title": "Meet the Southern Maned Sloth (appearance: 'coconut sloths', often more gray)",
          "organisation": "The Sloth Conservation Foundation",
          "url": "https://slothconservation.org/southern-maned-sloth/"
        }
      ]
    },
    {
      "id": "koala-nsw",
      "kind": "Koala",
      "common": "New South Wales koala",
      "latin": "Phascolarctos cinereus",
      "landscape": "eucalypt",
      "move": "climb",
      "behaviours": [
        "sitting in the fork of a eucalyptus tree",
        "climbing up a tree trunk, arms reaching up (movement frame 1)",
        "climbing up a tree trunk, legs pushing (movement frame 2)",
        "eating eucalyptus leaves from a twig",
        "walking on the ground on all fours",
        "asleep hugging a branch"
      ],
      "status": "EN",
      "statusAuthority": "Australian Government threatened species list",
      "statusLabel": "Endangered in Australia (Queensland, New South Wales and the Australian Capital Territory)",
      "statusUrl": "https://www.dcceew.gov.au/environment/biodiversity/threatened/species/koalas",
      "climate": "one of several",
      "quote": "Increased frequency and intensity of drought and high temperatures",
      "homeSentence": `New South Wales koalas are Endangered; Australia's environment department lists "Increased frequency and intensity of drought and high temperatures" among threats, with land clearing and disease.`,
      "kidSentence": "In long hot, dry spells, koalas can run low on water and leaves.",
      "quoteSource": "Australian Government Department of Climate Change, Energy, the Environment and Water (DCCEEW)",
      "quoteUrl": "https://www.dcceew.gov.au/environment/biodiversity/threatened/species/koalas",
      "learnMore": "Koalas are tree-climbing marsupials that eat eucalyptus leaves. In New South Wales they live in eucalypt forests and woodlands. Climate change brings more droughts, heatwaves and bushfire weather, which can leave koalas short of water and food. Losing trees to clearing, and disease, are big problems too. Good news: the Gumbaynggirr people of the Mid North Coast are leading a plan, using cultural fire, to care for koala habitat.",
      "indigenous": "Koalas are totems for some Aboriginal clans in New South Wales, such as the Gumbaynggirr People. Their Good Koala Country Plan uses cultural burning and seasonal calendars to care for koala habitat.",
      "indigenousUrl": "https://www.environment.nsw.gov.au/news/gumbaynggirr-good-koala-country-plan",
      "range": "New South Wales, Australia",
      "habitat": "Eucalypt forests and woodlands",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "title": "Photo of a koala",
          "author": "Diliff",
          "credit": "Photo: Diliff, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_climbing_tree.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "title": "Photo of a koala",
          "author": "Till Niermann",
          "credit": "Photo: Till Niermann, Wikimedia Commons",
          "license": "CC BY 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_in_Zoo_Duisburg.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "title": "Photo of a koala",
          "author": "Sanjay ach",
          "credit": "Photo: Sanjay ach, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Sa-sleeping-koala.JPG"
        }
      ],
      "sources": [
        {
          "title": "Koalas (listing and threats)",
          "organisation": "Australian Government DCCEEW",
          "url": "https://www.dcceew.gov.au/environment/biodiversity/threatened/species/koalas"
        },
        {
          "title": "Final determination: Phascolarctos cinereus as an endangered species (fur color north vs south)",
          "organisation": "NSW Threatened Species Scientific Committee",
          "url": "https://www.environment.nsw.gov.au/sites/default/files/final-determination-phascolarctos-cinereus-endangered-species.pdf"
        },
        {
          "title": "Gumbaynggirr Good Koala Country Plan",
          "organisation": "NSW Department of Climate Change, Energy, the Environment and Water",
          "url": "https://www.environment.nsw.gov.au/news/gumbaynggirr-good-koala-country-plan"
        },
        {
          "title": "NSW Koala Strategy (koalas as totems of the Gumbaynggirr People)",
          "organisation": "NSW Government (copy hosted by Hawkesbury City Council)",
          "url": "https://www.hawkesbury.nsw.gov.au/__data/assets/pdf_file/0017/236330/20230620AT1toItem4.3.1-NSW-Koala-Strategy.pdf"
        },
        {
          "title": "Koala conservation: protecting an endangered icon (threats, water and food scarce)",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala"
        }
      ]
    },
    {
      "id": "koala-qld",
      "kind": "Koala",
      "common": "Queensland koala",
      "latin": "Phascolarctos cinereus",
      "landscape": "eucalypt",
      "move": "climb",
      "behaviours": [
        "sitting in the fork of a eucalyptus tree",
        "climbing up a tree trunk, arms reaching up (movement frame 1)",
        "climbing up a tree trunk, legs pushing (movement frame 2)",
        "eating eucalyptus leaves from a twig",
        "walking on the ground on all fours",
        "asleep hugging a branch"
      ],
      "status": "EN",
      "statusAuthority": "Australian Government threatened species list and the Queensland Government",
      "statusLabel": "Endangered in Australia (Queensland, New South Wales and the Australian Capital Territory)",
      "statusUrl": "https://www.qld.gov.au/environment/plants-animals/conservation/threatened-species/featured-projects/koalas",
      "climate": "one of several",
      "quote": "Climate change, especially hotter and drier summers",
      "homeSentence": 'Queensland koalas are Endangered; the Queensland Government lists "Climate change, especially hotter and drier summers" as one threat, alongside losing trees and disease.',
      "kidSentence": "Queensland koalas eat gum leaves. Hotter, drier summers and fewer trees make that harder.",
      "quoteSource": "Queensland Government",
      "quoteUrl": "https://www.qld.gov.au/environment/plants-animals/conservation/threatened-species/featured-projects/koalas",
      "learnMore": "Queensland koalas often have shorter, silver-gray fur than koalas further south. They live in eucalypt forests and woodlands, feeding on leaves high in gum trees. Hotter, drier summers from climate change are a threat, and so are land clearing and disease like chlamydia. Good news: in 2024, Queensland worked with First Nations people to create a First Nations Koala Action Plan.",
      "indigenous": "In 2024, Queensland's government and First Nations people developed a First Nations Koala Action Plan together.",
      "indigenousUrl": "https://www.qld.gov.au/environment/plants-animals/conservation/threatened-species/featured-projects/koalas",
      "range": "Queensland, Australia",
      "habitat": "Eucalypt forests and woodlands",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "title": "Photo of a koala",
          "author": "Diliff",
          "credit": "Photo: Diliff, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_climbing_tree.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "title": "Photo of a koala",
          "author": "Till Niermann",
          "credit": "Photo: Till Niermann, Wikimedia Commons",
          "license": "CC BY 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_in_Zoo_Duisburg.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "title": "Photo of a koala",
          "author": "Sanjay ach",
          "credit": "Photo: Sanjay ach, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Sa-sleeping-koala.JPG"
        }
      ],
      "sources": [
        {
          "title": "Koalas (featured threatened species project)",
          "organisation": "Queensland Government",
          "url": "https://www.qld.gov.au/environment/plants-animals/conservation/threatened-species/featured-projects/koalas"
        },
        {
          "title": "Learn about koalas (Indigenous names)",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala-species-lessons"
        },
        {
          "title": "Koala page (chlamydia in South East Queensland)",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala"
        },
        {
          "title": "Final determination (northern koalas have shorter, silver-gray fur)",
          "organisation": "NSW Threatened Species Scientific Committee",
          "url": "https://www.environment.nsw.gov.au/sites/default/files/final-determination-phascolarctos-cinereus-endangered-species.pdf"
        }
      ]
    },
    {
      "id": "koala-vic",
      "kind": "Koala",
      "common": "Victorian koala",
      "latin": "Phascolarctos cinereus",
      "landscape": "eucalypt",
      "move": "climb",
      "behaviours": [
        "sitting in the fork of a eucalyptus tree",
        "climbing up a tree trunk, arms reaching up (movement frame 1)",
        "climbing up a tree trunk, legs pushing (movement frame 2)",
        "eating eucalyptus leaves from a twig",
        "walking on the ground on all fours",
        "asleep hugging a branch"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List (whole species; Victoria's koalas are not on Australia's national Endangered list)",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/16892/166496779",
      "climate": "one of several",
      "quote": "climate change and extreme weather events, including bushfires and floods",
      "homeSentence": 'Koalas are Vulnerable worldwide, says the IUCN; WWF-Australia says "climate change and extreme weather events, including bushfires and floods" are among their threats.',
      "kidSentence": "Koalas live in gum tree forests. Fires, floods and a changing climate can harm them.",
      "quoteSource": "WWF-Australia",
      "quoteUrl": "https://wwf.org.au/what-we-do/species/koala-species-lessons",
      "learnMore": "Koalas in Victoria often have longer, thicker, brown-gray fur than northern koalas. They live in eucalypt forests. The IUCN lists koalas as Vulnerable worldwide, but Victoria's koalas are not on Australia's national threatened list. Extreme weather like bushfires and floods, climate change, habitat loss and disease still affect koalas. Good news: WWF-Australia aims to double koala numbers by 2050 by restoring habitat.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Victoria, Australia",
      "habitat": "Eucalypt forests and woodlands",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "title": "Photo of a koala",
          "author": "Diliff",
          "credit": "Photo: Diliff, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_climbing_tree.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "title": "Photo of a koala",
          "author": "Till Niermann",
          "credit": "Photo: Till Niermann, Wikimedia Commons",
          "license": "CC BY 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_in_Zoo_Duisburg.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "title": "Photo of a koala",
          "author": "Sanjay ach",
          "credit": "Photo: Sanjay ach, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Sa-sleeping-koala.JPG"
        }
      ],
      "sources": [
        {
          "title": "Phascolarctos cinereus assessment (VU, assessed 2014, amended 2020)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/16892/166496779"
        },
        {
          "title": "Learn about koalas (threats)",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala-species-lessons"
        },
        {
          "title": "Koala conservation (goal: double koala numbers by 2050)",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala"
        },
        {
          "title": "Koalas (national listing covers Qld, NSW and ACT)",
          "organisation": "Australian Government DCCEEW",
          "url": "https://www.dcceew.gov.au/environment/biodiversity/threatened/species/koalas"
        },
        {
          "title": "Final determination (southern koalas have longer, thicker, brown-gray fur)",
          "organisation": "NSW Threatened Species Scientific Committee",
          "url": "https://www.environment.nsw.gov.au/sites/default/files/final-determination-phascolarctos-cinereus-endangered-species.pdf"
        }
      ]
    },
    {
      "id": "koala-joey",
      "kind": "Koala",
      "common": "Koala mother with joey",
      "latin": "Phascolarctos cinereus",
      "landscape": "eucalypt",
      "move": "climb",
      "behaviours": [
        "sitting in the fork of a eucalyptus tree, with her small joey riding on her back",
        "climbing up a tree trunk, arms reaching up (movement frame 1), with her small joey riding on her back",
        "climbing up a tree trunk, legs pushing (movement frame 2), with her small joey riding on her back",
        "eating eucalyptus leaves from a twig, with her small joey riding on her back",
        "walking on the ground on all fours, with her small joey riding on her back",
        "asleep hugging a branch, with her small joey riding on her back"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List (whole species); Endangered in Queensland, New South Wales and the Australian Capital Territory on the Australian Government threatened species list",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/16892/166496779",
      "climate": "one of several",
      "quote": "face growing threats from deforestation, disease, and climate change",
      "homeSentence": 'Koalas are Vulnerable worldwide, says the IUCN; WWF-Australia says koalas "face growing threats from deforestation, disease, and climate change."',
      "kidSentence": "Koala families need healthy gum forests. Tree cutting, sickness and climate change make that harder.",
      "quoteSource": "WWF-Australia",
      "quoteUrl": "https://wwf.org.au/what-we-do/species/koala",
      "learnMore": "A koala mom carries her baby, called a joey, on her back. At about 12 months old, the joey heads off to find its own patch of forest. Koalas need healthy eucalypt forests. Climate change, cutting down forests and disease all make life harder for koala families. Good news: the Australian Government is working with First Nations people, communities and governments to help koalas recover.",
      "indigenous": "The word koala is said to come from the Dharug language of the Sydney region: 'gula' means no water, because koalas don't often drink water.",
      "indigenousUrl": "https://www.qld.gov.au/environment/plants-animals/animals/living-with/koalas/koala-information/koala-threatened-species-project",
      "range": "Eastern and southeastern Australia (Queensland, New South Wales, ACT, Victoria, South Australia)",
      "habitat": "Eucalypt forests and woodlands",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/4/49/Koala_climbing_tree.jpg/960px-Koala_climbing_tree.jpg",
          "title": "Photo of a koala",
          "author": "Diliff",
          "credit": "Photo: Diliff, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_climbing_tree.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/90/Koala_in_Zoo_Duisburg.jpg/960px-Koala_in_Zoo_Duisburg.jpg",
          "title": "Photo of a koala",
          "author": "Till Niermann",
          "credit": "Photo: Till Niermann, Wikimedia Commons",
          "license": "CC BY 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Koala_in_Zoo_Duisburg.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/34/Sa-sleeping-koala.JPG/960px-Sa-sleeping-koala.JPG",
          "title": "Photo of a koala",
          "author": "Sanjay ach",
          "credit": "Photo: Sanjay ach, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Sa-sleeping-koala.JPG"
        }
      ],
      "sources": [
        {
          "title": "Phascolarctos cinereus assessment",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/16892/166496779"
        },
        {
          "title": "Koala conservation: protecting an endangered icon",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala"
        },
        {
          "title": "Koala page (joey independence at 12 months)",
          "organisation": "WWF-Australia",
          "url": "https://wwf.org.au/what-we-do/species/koala"
        },
        {
          "title": "Koala threatened species project (Dharug word 'gula')",
          "organisation": "Queensland Government",
          "url": "https://www.qld.gov.au/environment/plants-animals/animals/living-with/koalas/koala-information/koala-threatened-species-project"
        },
        {
          "title": "Koalas (working with First Nations people)",
          "organisation": "Australian Government DCCEEW",
          "url": "https://www.dcceew.gov.au/environment/biodiversity/threatened/species/koalas"
        },
        {
          "title": "Final determination (range across Qld, NSW, ACT, Vic, SA)",
          "organisation": "NSW Threatened Species Scientific Committee",
          "url": "https://www.environment.nsw.gov.au/sites/default/files/final-determination-phascolarctos-cinereus-endangered-species.pdf"
        }
      ]
    },
    {
      "id": "panda-giant",
      "kind": "Panda",
      "common": "Giant panda",
      "latin": "Ailuropoda melanoleuca",
      "landscape": "sichuan",
      "move": "walk",
      "behaviours": [
        "sitting upright",
        "walking on all fours, front left paw forward (movement frame 1)",
        "walking on all fours, front right paw forward (movement frame 2)",
        "sitting and eating a bamboo stalk held in both paws",
        "rolling over in a playful somersault",
        "asleep on its back"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/712/121745669",
      "climate": "one of several",
      "quote": "less able to adapt to a changing climate",
      "homeSentence": 'Giant pandas are Vulnerable; WWF says traits like eating almost only bamboo make them "less able to adapt to a changing climate."',
      "kidSentence": "Giant pandas eat almost only bamboo. That makes a changing climate extra hard for them.",
      "quoteSource": "WWF",
      "quoteUrl": "https://www.worldwildlife.org/publications/giant-panda-wwf-wildlife-and-climate-change-series/",
      "learnMore": "Giant pandas are black-and-white bears that eat mostly bamboo. They live in cool, misty mountain forests in southwest China. Bamboo can die off when it flowers, and a warming climate may harm bamboo too, so pandas need connected forests to move. Farming and other land uses that break up forests are also problems. Good news: thanks to protection, panda numbers have begun to increase in parts of their range.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Mountains of southwest China (eastern edge of the Qinghai-Tibet Plateau, mainly Sichuan)",
      "habitat": "Temperate mountain forest with a bamboo understory",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0f/Grosser_Panda.JPG/960px-Grosser_Panda.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0f/Grosser_Panda.JPG/960px-Grosser_Panda.JPG",
          "title": "Photo of a giant panda",
          "author": "J. Patrick Fischer",
          "credit": "Photo: J. Patrick Fischer, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Grosser_Panda.JPG"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/8/8d/Lightmatter_panda.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/8/8d/Lightmatter_panda.jpg",
          "title": "Photo of a giant panda",
          "author": "Aaron Logan",
          "credit": "Photo: Aaron Logan, Wikimedia Commons",
          "license": "CC BY 1.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Lightmatter_panda.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/b/bd/A_Panda_eating.jpg/960px-A_Panda_eating.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/b/bd/A_Panda_eating.jpg/960px-A_Panda_eating.jpg",
          "title": "Photo of a giant panda",
          "author": "PhotoStockEditor",
          "credit": "Photo: PhotoStockEditor, Wikimedia Commons",
          "license": "Public domain",
          "licenseUrl": "https://creativecommons.org/publicdomain/mark/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:A_Panda_eating.jpg"
        }
      ],
      "sources": [
        {
          "title": "Ailuropoda melanoleuca assessment (VU, 2016; population increasing)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/712/121745669"
        },
        {
          "title": "Giant pandas and climate change",
          "organisation": "WWF",
          "url": "https://www.worldwildlife.org/our-work/wildlife/wildlife-and-climate-change/giant-pandas-and-climate-change/"
        },
        {
          "title": "Giant Panda: WWF Wildlife and Climate Change Series",
          "organisation": "WWF",
          "url": "https://www.worldwildlife.org/publications/giant-panda-wwf-wildlife-and-climate-change-series/"
        },
        {
          "title": "Species coexistence and niche interaction between sympatric giant panda and Chinese red panda",
          "organisation": "Ecology and Evolution (peer-reviewed), via PubMed Central",
          "url": "https://www.ncbi.nlm.nih.gov/pmc/articles/PMC10121233/"
        },
        {
          "title": "Community environments of giant pandas in Wolong, Tangjiahe and Heizhugou (snub-nosed monkey, red panda)",
          "organisation": "Global Ecology and Conservation (peer-reviewed), via DOAJ",
          "url": "https://doaj.org/article/a010adf7dd6e44dba7fa8053c487111e"
        }
      ]
    },
    {
      "id": "panda-qinling",
      "kind": "Panda",
      "common": "Qinling panda",
      "latin": "Ailuropoda melanoleuca qinlingensis",
      "landscape": "qinling",
      "move": "walk",
      "behaviours": [
        "sitting upright",
        "walking on all fours, front left paw forward (movement frame 1)",
        "walking on all fours, front right paw forward (movement frame 2)",
        "sitting and eating a bamboo stalk held in both paws",
        "rolling over in a playful somersault",
        "asleep on its back"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List (status of the giant panda species; the Qinling subspecies is not assessed separately)",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/712/121745669",
      "climate": "one of several",
      "quote": "Climate change might pose an additional threat to the already vulnerable giant panda",
      "homeSentence": 'Qinling pandas belong to the Vulnerable giant panda species; Qinling scientists say "Climate change might pose an additional threat to the already vulnerable giant panda."',
      "kidSentence": "Qinling pandas live in one mountain range. Warmer weather could shrink their bamboo.",
      "quoteSource": "Scientists studying pandas in the Qinling Mountains (peer-reviewed)",
      "quoteUrl": "https://pmc.ncbi.nlm.nih.gov/articles/PMC5468157",
      "learnMore": "Qinling pandas are a special group of giant pandas living only in the Qinling Mountains of Shaanxi, China. They are a bit smaller, with dark brown chest patches, and a very few are brown and white! Scientists predict climate change could shrink their bamboo habitat and push it uphill, adding to other pressures like habitat loss. Good news: nature reserves already protect about 62% of their suitable habitat.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Qinling Mountains, Shaanxi Province, China",
      "habitat": "Mountain forest with understory bamboo (e.g. Bashania fargesii)",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/8/80/Qinling_panda.jpg/960px-Qinling_panda.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/8/80/Qinling_panda.jpg/960px-Qinling_panda.jpg",
          "title": "Photo of a Qinling panda",
          "author": "AilieHM",
          "credit": "Photo: AilieHM, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Qinling_panda.jpg"
        }
      ],
      "sources": [
        {
          "title": "Vulnerability of giant panda to climate change in the Qinling Mountains",
          "organisation": "Peer-reviewed study, via PubMed Central",
          "url": "https://pmc.ncbi.nlm.nih.gov/articles/PMC5468157"
        },
        {
          "title": "A new subspecies of giant panda (Ailuropoda melanoleuca) from Shaanxi",
          "organisation": "Journal of Mammalogy (peer-reviewed)",
          "url": "https://bioone.org/journals/Journal-of-Mammalogy/volume-86/issue-2/BRB-226.1/A-NEW-SUBSPECIES-OF-GIANT-PANDA-Ailuropoda-melanoleuca-FROM-SHAANXI/10.1644/BRB-226.1.full"
        },
        {
          "title": "Rare Brown Panda Mystery Solved after 40 Years",
          "organisation": "Scientific American",
          "url": "https://www.scientificamerican.com/article/rare-brown-panda-mystery-solved-after-40-years/"
        },
        {
          "title": "Climate change and spatial overlap of giant pandas and sympatric species in the Qinling Mountains",
          "organisation": "Peer-reviewed study, via PubMed Central",
          "url": "https://pmc.ncbi.nlm.nih.gov/articles/PMC8614526"
        },
        {
          "title": "Climate-driven distribution changes for Bashania fargesii in the Qinling Mountains",
          "organisation": "Global Ecology and Conservation (peer-reviewed), via DOAJ",
          "url": "https://doaj.org/article/ae855cbf9f544be3b22fc8ecdfa02aaa"
        },
        {
          "title": "Ailuropoda melanoleuca assessment",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/712/121745669"
        }
      ]
    },
    {
      "id": "panda-red",
      "kind": "Panda",
      "common": "Himalayan red panda",
      "latin": "Ailurus fulgens",
      "landscape": "himalaya",
      "move": "walk",
      "behaviours": [
        "sitting on a branch with its tail hanging down",
        "walking along a branch, one front paw forward (movement frame 1)",
        "walking along a branch, the other front paw forward (movement frame 2)",
        "eating bamboo leaves held in one paw",
        "climbing down a tree trunk head first",
        "asleep curled on a branch with its tail over its face"
      ],
      "status": "EN",
      "statusAuthority": "IUCN Red List (assessed as one species, Ailurus fulgens, including the Chinese red panda)",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/714/110023718",
      "climate": "one of several",
      "quote": "As temperatures rise, the red panda will need to move to higher elevations",
      "homeSentence": 'Himalayan red pandas are Endangered; WWF says "As temperatures rise, the red panda will need to move to higher elevations," while forest loss remains a big threat.',
      "kidSentence": "Warmer days may push red pandas higher up mountains. Losing forest hurts too.",
      "quoteSource": "WWF",
      "quoteUrl": "https://www.worldwildlife.org/our-work/wildlife/wildlife-adaptation-innovation-fund/red-pandas-climate-change-and-the-fight-to-save-forests/",
      "learnMore": "Himalayan red pandas are cat-sized, with russet fur and a long ringed tail. They live in mountain forests with bamboo in Nepal, India, Bhutan and southern Tibet. Warming temperatures may push them higher up mountains, and losing nesting trees and bamboo, traps set for other animals and dog diseases harm them too. Good news: WWF is helping communities in Sikkim, India, protect forests with better cookstoves.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Nepal, India (incl. Sikkim), Bhutan and southern Tibet, China",
      "habitat": "Temperate mountain forest with bamboo, roughly 2,500\u20134,000 m",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/e/e6/Red_Panda_%2824986761703%29.jpg/960px-Red_Panda_%2824986761703%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/e/e6/Red_Panda_%2824986761703%29.jpg/960px-Red_Panda_%2824986761703%29.jpg",
          "title": "Photo of a Himalayan red panda",
          "author": "Mathias Appel",
          "credit": "Photo: Mathias Appel, Wikimedia Commons",
          "license": "CC0",
          "licenseUrl": "https://creativecommons.org/publicdomain/zero/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Red_Panda_%2824986761703%29.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/6/69/Kleiner_Panda_%28Zoo_K%C3%B6ln%29.jpg/960px-Kleiner_Panda_%28Zoo_K%C3%B6ln%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/6/69/Kleiner_Panda_%28Zoo_K%C3%B6ln%29.jpg/960px-Kleiner_Panda_%28Zoo_K%C3%B6ln%29.jpg",
          "title": "Photo of a Himalayan red panda",
          "author": "Fiver, der Hellseher",
          "credit": "Photo: Fiver, der Hellseher, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Kleiner_Panda_%28Zoo_K%C3%B6ln%29.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c6/Red_Panda.JPG/960px-Red_Panda.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c6/Red_Panda.JPG/960px-Red_Panda.JPG",
          "title": "Photo of a Himalayan red panda",
          "author": "Bernard Landgraf",
          "credit": "Photo: Bernard Landgraf, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Red_Panda.JPG"
        }
      ],
      "sources": [
        {
          "title": "Ailurus fulgens assessment PDF (EN 2015; climate change named among compounding threats)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/714/110023718"
        },
        {
          "title": "Red pandas, climate change, and the fight to save forests",
          "organisation": "WWF",
          "url": "https://www.worldwildlife.org/our-work/wildlife/wildlife-adaptation-innovation-fund/red-pandas-climate-change-and-the-fight-to-save-forests/"
        },
        {
          "title": "Red panda species page (nesting trees and bamboo; traps)",
          "organisation": "WWF",
          "url": "https://www.worldwildlife.org/species/red-panda/"
        },
        {
          "title": "Red panda population genomics confirms two species (ranges)",
          "organisation": "CBC News reporting Science Advances study",
          "url": "https://www.cbc.ca/news/science/red-pandas-1.5477826"
        },
        {
          "title": "Eight amazing facts about red pandas (Himalayan: smaller, lighter fur)",
          "organisation": "Smithsonian Magazine",
          "url": "https://www.smithsonianmag.com/science-nature/eight-amazing-facts-about-red-pandas-180979708/"
        },
        {
          "title": "Red pandas (elevation 2,500\u20134,000 m)",
          "organisation": "IFAW",
          "url": "https://www.ifaw.org/au/animals/red-pandas"
        }
      ]
    },
    {
      "id": "panda-chinese-red",
      "kind": "Panda",
      "common": "Chinese red panda",
      "latin": "Ailurus styani",
      "landscape": "sichuan",
      "move": "walk",
      "behaviours": [
        "sitting on a branch with its tail hanging down",
        "walking along a branch, one front paw forward (movement frame 1)",
        "walking along a branch, the other front paw forward (movement frame 2)",
        "eating bamboo leaves held in one paw",
        "climbing down a tree trunk head first",
        "asleep curled on a branch with its tail over its face"
      ],
      "status": "EN",
      "statusAuthority": "IUCN Red List (assessed together with the Himalayan red panda as one Endangered species)",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/714/110023718",
      "climate": "one of several",
      "quote": "compounded by climate change and natural disasters",
      "homeSentence": `Chinese red pandas are Endangered; Smithsonian's National Zoo says threats like forest loss are "compounded by climate change and natural disasters."`,
      "kidSentence": "For Chinese red pandas, losing forest is the big problem. Climate change makes it worse.",
      "quoteSource": "Smithsonian's National Zoo and Conservation Biology Institute",
      "quoteUrl": "https://www.nationalzoo.si.edu/animals/red-panda",
      "learnMore": "Chinese red pandas have redder faces and bolder tail rings than Himalayan red pandas. DNA studies in 2020 suggested they may be a separate species. They live in mountain forests of Sichuan and Yunnan in China, northern Myanmar and southeastern Tibet, sharing bamboo forests with giant pandas. Habitat loss, poaching and climate change all threaten them. Good news: red pandas are legally protected in every country where they live.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Sichuan and Yunnan (China), southeastern Tibet and northern Myanmar",
      "habitat": "Temperate mountain forest with bamboo",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/b/b5/Ailurus_fulgens_styani.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/b/b5/Ailurus_fulgens_styani.jpg",
          "title": "Photo of a Chinese red panda",
          "author": "Daiju Azuma",
          "credit": "Photo: Daiju Azuma, Wikimedia Commons",
          "license": "CC BY-SA 2.5",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/2.5/",
          "page": "https://commons.wikimedia.org/wiki/File:Ailurus_fulgens_styani.jpg"
        }
      ],
      "sources": [
        {
          "title": "Red panda (threats compounded by climate change; legal protection)",
          "organisation": "Smithsonian's National Zoo and Conservation Biology Institute",
          "url": "https://www.nationalzoo.si.edu/animals/red-panda"
        },
        {
          "title": "Red panda facts (legally protected in India, Bhutan, China, Nepal and Myanmar)",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/node/6807"
        },
        {
          "title": "Genomic evidence for two phylogenetic species of red panda",
          "organisation": "Science Advances (peer-reviewed), PubMed abstract",
          "url": "https://pubmed.ncbi.nlm.nih.gov/32133395/"
        },
        {
          "title": "Species coexistence of sympatric giant panda and Chinese red panda",
          "organisation": "Ecology and Evolution (peer-reviewed), via PubMed Central",
          "url": "https://www.ncbi.nlm.nih.gov/pmc/articles/PMC10121233/"
        },
        {
          "title": "Eight amazing facts about red pandas (redder face, more distinguished tail rings)",
          "organisation": "Smithsonian Magazine",
          "url": "https://www.smithsonianmag.com/science-nature/eight-amazing-facts-about-red-pandas-180979708/"
        },
        {
          "title": "Ailurus fulgens assessment PDF (A. styani listed as synonym)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/714/110023718"
        }
      ]
    },
    {
      "id": "capy-mara",
      "kind": "Capybara",
      "common": "Patagonian mara",
      "latin": "Dolichotis patagonum",
      "landscape": "patagonia",
      "move": "run",
      "behaviours": [
        "sitting on its haunches like a dog",
        "running with long legs stretched (movement frame 1)",
        "running with legs gathered under its body (movement frame 2)",
        "grazing on grass",
        "a pair of maras standing side by side (maras live in pairs)",
        "resting, lying down with legs tucked"
      ],
      "status": "NT",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/6785/22190337",
      "climate": "unclear",
      "quote": "mainly because of habitat loss, hunting, and overgrazing",
      "homeSentence": 'Patagonian maras are Near Threatened; a study in the journal Animals says their numbers are falling "mainly because of habitat loss, hunting, and overgrazing."',
      "kidSentence": "Maras run on dry grasslands. Losing land, hunting and hungry sheep mean fewer maras.",
      "quoteSource": "Animals (MDPI journal, peer-reviewed)",
      "quoteUrl": "https://www.mdpi.com/2076-2615/11/8/2278",
      "learnMore": "Maras are big cousins of capybaras and guinea pigs, with long legs and long ears, a bit like a hare. They live only in Argentina, on dry grasslands and scrub. Pairs stay together for life. Their numbers are falling because of habitat loss, hunting, and sheep and introduced European hares eating their food. Climate change isn't named as a main threat. Good news: maras live in protected areas like Ischigualasto Provincial Park.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Central and southern Argentina (only)",
      "habitat": "Arid and semi-arid grasslands and shrublands of the Monte and Patagonian steppe",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/7/78/Patagonian_Maras.jpg/960px-Patagonian_Maras.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/7/78/Patagonian_Maras.jpg/960px-Patagonian_Maras.jpg",
          "title": "Photo of a Patagonian mara",
          "author": "Jason Hollinger",
          "credit": "Photo: Jason Hollinger, Wikimedia Commons",
          "license": "CC BY-SA 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Patagonian_Maras.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Dolichotis_patagonum_99386074.jpg/960px-Dolichotis_patagonum_99386074.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Dolichotis_patagonum_99386074.jpg/960px-Dolichotis_patagonum_99386074.jpg",
          "title": "Photo of a Patagonian mara",
          "author": "Hugo Hulsberg",
          "credit": "Photo: Hugo Hulsberg, Wikimedia Commons",
          "license": "CC0",
          "licenseUrl": "https://creativecommons.org/publicdomain/zero/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Dolichotis_patagonum_99386074.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/2/20/Dolichotis_patagonum_357059670.jpg/960px-Dolichotis_patagonum_357059670.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/2/20/Dolichotis_patagonum_357059670.jpg/960px-Dolichotis_patagonum_357059670.jpg",
          "title": "Photo of a Patagonian mara",
          "author": "Jan Ebr",
          "credit": "Photo: Jan Ebr, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Dolichotis_patagonum_357059670.jpg"
        }
      ],
      "sources": [
        {
          "title": "Dolichotis patagonum assessment (NT, 2016)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/6785/22190337"
        },
        {
          "title": "Mara habitat use and tourism in Ischigualasto Provincial Park",
          "organisation": "Animals (MDPI, peer-reviewed)",
          "url": "https://www.mdpi.com/2076-2615/11/8/2278"
        },
        {
          "title": "Patagonian mara (habitat, monogamy, size)",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://www.nationalzoo.si.edu/node/9700"
        },
        {
          "title": "Patagonian Mara (competition with sheep and European hare)",
          "organisation": "World Land Trust",
          "url": "https://www.worldlandtrust.org/projects/patagonia"
        },
        {
          "title": "Puma diet in southern Patagonia (guanaco, mara, lesser rhea)",
          "organisation": "Cambridge University Press journal (peer-reviewed)",
          "url": "https://www.cambridge.org/core/product/5BD2DC7859661B66D44D71A7F0621FA4/core-reader"
        },
        {
          "title": "Dolichotis patagonum taxonomic treatment (color)",
          "organisation": "Plazi (Handbook of the Mammals of the World)",
          "url": "https://tb.plazi.org/GgServer/html/03FF87C7FFB753462041F30E555ABACE"
        }
      ]
    },
    {
      "id": "capy-guineapig",
      "kind": "Capybara",
      "common": "Santa Catarina's guinea pig",
      "latin": "Cavia intermedia",
      "landscape": "moleques",
      "move": "run",
      "behaviours": [
        "standing alert on all four feet",
        "scurrying, legs stretched (movement frame 1)",
        "scurrying, legs gathered (movement frame 2)",
        "nibbling a blade of grass",
        "standing up on its hind legs, sniffing the air",
        "resting inside a little tunnel in tall grass"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/136520/284725227",
      "climate": "not a main threat",
      "quote": "one of the rarest species on the planet",
      "homeSentence": `Santa Catarina's guinea pigs are Critically Endangered; the Journal of Mammalogy calls them "one of the rarest species on the planet," because they live on one tiny island.`,
      "kidSentence": "These wild guinea pigs live on just one tiny island. That makes them very rare.",
      "quoteSource": "Journal of Mammalogy (Salvador & Fernandez 2008, peer-reviewed)",
      "quoteUrl": "https://bioone.org/journals/Journal-of-Mammalogy/volume-89/issue-3/07-MAMM-A-0088R1.1/Population-dynamics-and-conservation-status-of-the-insular-cavy-Cavia/10.1644/07-MAMM-A-0088R1.1.full",
      "learnMore": "Santa Catarina's guinea pig is a wild cousin of pet guinea pigs and capybaras. It lives only on one small grassy island, Moleques do Sul, off southern Brazil, the smallest home of any known mammal. Only a few dozen live there. The main dangers are people hunting them or disturbing the island, not climate change. Good news: the island is inside Serra do Tabuleiro State Park, and numbers may have stayed steady for centuries.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Moleques do Sul Archipelago, Santa Catarina State, Brazil (one 10-ha island)",
      "habitat": "Grassy and shrubby patches on a small rocky island with no permanent streams",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/b/b8/Cavia_intermedia_f825.JPG",
          "url": "https://upload.wikimedia.org/wikipedia/commons/b/b8/Cavia_intermedia_f825.JPG",
          "title": "Photo of Santa Catarina's guinea pig",
          "author": "Carlos H. Salvador",
          "credit": "Photo: Carlos H. Salvador, Wikimedia Commons",
          "license": "Public domain",
          "licenseUrl": "https://creativecommons.org/publicdomain/mark/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Cavia_intermedia_f825.JPG"
        }
      ],
      "sources": [
        {
          "title": "Cavia intermedia assessment (CR; threats: hunting, human disturbance)",
          "organisation": "IUCN Red List",
          "url": "https://www.iucnredlist.org/species/136520/284725227"
        },
        {
          "title": "Population dynamics and conservation status of the insular cavy Cavia intermedia",
          "organisation": "Journal of Mammalogy (peer-reviewed)",
          "url": "https://bioone.org/journals/Journal-of-Mammalogy/volume-89/issue-3/07-MAMM-A-0088R1.1/Population-dynamics-and-conservation-status-of-the-insular-cavy-Cavia/10.1644/07-MAMM-A-0088R1.1.full"
        },
        {
          "title": "Santa Catarina's Guinea Pig: the rarest rodent in the world?",
          "organisation": "IUCN SSC Small Mammal Specialist Group",
          "url": "https://small-mammals.org/?p=6432"
        },
        {
          "title": "Santa Catarina's guinea pig profile (Serra do Tabuleiro State Park)",
          "organisation": "IUCN SSC Small Mammal Specialist Group",
          "url": "https://small-mammals.org/?p=6163"
        },
        {
          "title": "Cavia intermedia taxonomic treatment (appearance, food plants, island)",
          "organisation": "Plazi (Handbook of the Mammals of the World)",
          "url": "https://publication.plazi.org/GgServer/html/03FF87C7FFB2534225ECF58D58F2BFF1"
        }
      ]
    },
    {
      "id": "bat-white",
      "kind": "Bat",
      "common": "Honduran white bat",
      "latin": "Ectophylla alba",
      "landscape": "caribbean",
      "move": "fly",
      "behaviours": [
        "hanging upside down under a big green heliconia leaf folded like a tent",
        "flying with wings raised (movement frame 1)",
        "flying with wings lowered (movement frame 2)",
        "hanging and eating a small fig",
        "three white bats huddled together under a leaf tent",
        "asleep hanging under the leaf tent, wings folded"
      ],
      "status": "NT",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.batcon.org/bat/ectophylla-alba-2/",
      "climate": "not a main threat",
      "quote": "due to habitat conversion for urban areas",
      "homeSentence": `This Near Threatened bat's main problem is lost forest, not climate change: it is declining "due to habitat conversion for urban areas" (Handbook of the Mammals of the World).`,
      "kidSentence": "These fluffy white bats need rainforest. Towns and cities are taking its place.",
      "quoteSource": "Handbook of the Mammals of the World (via Plazi)",
      "quoteUrl": "https://publication.plazi.org/GgServer/html/03A687BCFFE4FFE41641FE1CF84EF882",
      "learnMore": "The Honduran white bat is a tiny, fluffy white bat with a bright yellow-orange nose and ears. It lives in lowland rainforests from Honduras to western Panama. It nibbles heliconia leaves so they fold into a cozy tent, and eats mostly figs. Its biggest danger is rainforest being cleared; scientists have not named climate change as a main threat. Good news: it was recently found living in Warunta, a forest that Miskitu communities protect.",
      "indigenous": "In Honduras, white bats were found in Warunta, a forest that Miskitu people have looked after for generations and asked to protect as a Miskitu Indigenous reserve.",
      "indigenousUrl": "https://honduras.wcs.org/News/ID/24654.aspx",
      "range": "Honduras, Nicaragua, Costa Rica and western Panama",
      "habitat": "Lowland rainforest understory with heliconia plants, sea level to about 700 m",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a5/Ectophylla_alba_Costa_Rica.jpg/960px-Ectophylla_alba_Costa_Rica.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a5/Ectophylla_alba_Costa_Rica.jpg/960px-Ectophylla_alba_Costa_Rica.jpg",
          "title": "Photo of a Honduran white bat",
          "author": "Leyo",
          "credit": "Photo: Leyo, Wikimedia Commons",
          "license": "CC BY-SA 2.5 ch",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/2.5/ch/",
          "page": "https://commons.wikimedia.org/wiki/File:Ectophylla_alba_Costa_Rica.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/54/Honduran_White_Bat_%2849549335098%29.jpg/960px-Honduran_White_Bat_%2849549335098%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/54/Honduran_White_Bat_%2849549335098%29.jpg/960px-Honduran_White_Bat_%2849549335098%29.jpg",
          "title": "Photo of a Honduran white bat",
          "author": "Charlie Jackson",
          "credit": "Photo: Charlie Jackson, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Honduran_White_Bat_%2849549335098%29.jpg"
        }
      ],
      "sources": [
        {
          "title": "Ectophylla alba data sheet",
          "organisation": "Bat Conservation International",
          "url": "https://www.batcon.org/bat/ectophylla-alba-2/"
        },
        {
          "title": "Ectophylla alba (HMW vol. 9 treatment)",
          "organisation": "Plazi / Handbook of the Mammals of the World",
          "url": "https://publication.plazi.org/GgServer/html/03A687BCFFE4FFE41641FE1CF84EF882"
        },
        {
          "title": "Ectophylla alba",
          "organisation": "Mammal Diversity Database",
          "url": "https://mammaldiversity.org/taxon/1005029"
        },
        {
          "title": "Honduran White Bat reappears in Warunta",
          "organisation": "Wildlife Conservation Society",
          "url": "https://programs.wcs.org/5greatforests/en-us/News/ID/24673/Honduran-White-Bat-Reappears-in-Warunta-A-symbol-of-unique-biodiversity"
        },
        {
          "title": "Warunta bird record and Miskitu reserve",
          "organisation": "Wildlife Conservation Society Honduras",
          "url": "https://honduras.wcs.org/News/ID/24654.aspx"
        },
        {
          "title": "Honduran white bat",
          "organisation": "Rainforest Alliance",
          "url": "https://www.rainforest-alliance.org/species/honduran-bat"
        },
        {
          "title": "Ectophylla alba Red List page (2015)",
          "organisation": "IUCN",
          "url": "https://www.iucnredlist.org/species/7030/22027138"
        }
      ]
    },
    {
      "id": "bat-flyingfox",
      "kind": "Bat",
      "common": "Grey-headed flying-fox",
      "latin": "Pteropus poliocephalus",
      "landscape": "eucalypt",
      "move": "fly",
      "behaviours": [
        "hanging upside down from a branch with wings wrapped around its body",
        "flying with wings raised (movement frame 1)",
        "flying with wings lowered (movement frame 2)",
        "hanging and licking nectar from fluffy eucalyptus blossom",
        "hanging upside down and fanning its wings to keep cool",
        "asleep hanging upside down, wings folded tight"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/18751/22085511",
      "climate": "one of several",
      "quote": "Extreme heat events can cause heat stress in flying-fox camps",
      "homeSentence": 'Grey-headed flying-foxes are Vulnerable; losing forests is a big problem, and climate change adds danger because "Extreme heat events can cause heat stress in flying-fox camps" (NSW Government).',
      "kidSentence": "On very hot days, flying-foxes can get too hot. Losing forests hurts them too.",
      "quoteSource": "NSW Government (Environment and Heritage)",
      "quoteUrl": "https://www.environment.nsw.gov.au/topics/animals-and-plants/native-animals/native-animal-facts/land-mammals/flying-foxes/flying-fox-research",
      "learnMore": "The grey-headed flying-fox is Australia's biggest bat, with wings over one meter wide. It lives in forests of eastern Australia, from Queensland to Victoria. At night it eats nectar and fruit, spreading pollen and seeds that help forests grow. Very hot days, which climate change makes more common, can make whole camps overheat. People clearing forests also takes away its food. Good news: scientists built a Heat Stress Forecaster to warn helpers before hot days.",
      "indigenous": "Flying-foxes are important totems for many Aboriginal people. For Darug (Dharug) people of the Sydney area, the flying-fox is 'wirambi', a totem for Boorooberongal men; another Dharug name is 'ngununy'.",
      "indigenousUrl": "https://www.nationalparks.nsw.gov.au/plants-and-animals/grey-headed-flying-fox",
      "range": "Eastern Australia, Bundaberg (Queensland) to Melbourne (Victoria), coast to western slopes of NSW",
      "habitat": "Eucalypt forests and woodlands, rainforest, mangroves, melaleuca swamps and city parks",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/6/61/P._poliocephalus.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/6/61/P._poliocephalus.jpg",
          "title": "Photo of a grey-headed flying-fox",
          "author": "Justin Welbergen",
          "credit": "Photo: Justin Welbergen, Wikimedia Commons",
          "license": "CC BY 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:P._poliocephalus.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/1/1f/Grey_headed_flying_fox_-_taking_off_-_AndrewMercer_IMG41558.jpg/960px-Grey_headed_flying_fox_-_taking_off_-_AndrewMercer_IMG41558.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/1/1f/Grey_headed_flying_fox_-_taking_off_-_AndrewMercer_IMG41558.jpg/960px-Grey_headed_flying_fox_-_taking_off_-_AndrewMercer_IMG41558.jpg",
          "title": "Photo of a grey-headed flying-fox",
          "author": "Andrew Mercer",
          "credit": "Photo: Andrew Mercer, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Grey_headed_flying_fox_-_taking_off_-_AndrewMercer_IMG41558.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/32/Pteropus_poliocephalus_DL.jpg/960px-Pteropus_poliocephalus_DL.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/3/32/Pteropus_poliocephalus_DL.jpg/960px-Pteropus_poliocephalus_DL.jpg",
          "title": "Photo of a grey-headed flying-fox",
          "author": "DmytroLeontyev",
          "credit": "Photo: DmytroLeontyev, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Pteropus_poliocephalus_DL.jpg"
        }
      ],
      "sources": [
        {
          "title": "Pteropus poliocephalus Red List assessment (2021)",
          "organisation": "IUCN",
          "url": "https://www.iucnredlist.org/species/18751/22085511"
        },
        {
          "title": "Flying-fox research",
          "organisation": "NSW Government",
          "url": "https://www.environment.nsw.gov.au/topics/animals-and-plants/native-animals/native-animal-facts/land-mammals/flying-foxes/flying-fox-research"
        },
        {
          "title": "Grey-headed flying-fox",
          "organisation": "NSW National Parks and Wildlife Service",
          "url": "https://www.nationalparks.nsw.gov.au/plants-and-animals/grey-headed-flying-fox"
        },
        {
          "title": "Grey-headed flying fox fact sheet",
          "organisation": "Field of Mars Environmental Education Centre (NSW Dept of Education)",
          "url": "https://fieldofmar-e.schools.nsw.gov.au/fact-sheets/grey-headed-flying-fox.html"
        },
        {
          "title": "Grey-headed Flying-fox",
          "organisation": "ACT Government",
          "url": "https://act.gov.au/environment/animals-and-plants/act-threatened-species/grey-headed-flying-fox-pteropus-poliocephalus"
        },
        {
          "title": "Flying-foxes and national environmental law",
          "organisation": "Australian Government DCCEEW",
          "url": "https://www.dcceew.gov.au/environment/biodiversity/threatened/species/flying-fox-law"
        },
        {
          "title": "An account of an extreme heat event at a flying-fox roost",
          "organisation": "Australian Zoologist (peer-reviewed)",
          "url": "https://connectsci.au/az/article/44/4/619/267646/An-account-of-an-extreme-heat-event-at-a-flying"
        },
        {
          "title": "Mammals in Sydney",
          "organisation": "NSW Government",
          "url": "https://environment.nsw.gov.au/about-us/get-involved/sydney-nature/wildlife/mammals-in-sydney"
        },
        {
          "title": "Grey-headed flying foxes",
          "organisation": "Fraser Coast Regional Council",
          "url": "https://www.frasercoast.qld.gov.au/downloads/file/1873/grey-headed-flying-foxes"
        }
      ]
    },
    {
      "id": "bat-painted",
      "kind": "Bat",
      "common": "Painted bat (painted woolly bat)",
      "latin": "Kerivoula picta",
      "landscape": "thai",
      "move": "fly",
      "behaviours": [
        "hanging upside down inside a curled dry banana leaf",
        "flying with wings raised (movement frame 1)",
        "flying with wings lowered (movement frame 2)",
        "flying and catching a tiny moth",
        "hanging with wings half open, showing the orange and black pattern",
        "asleep hanging inside a curled leaf"
      ],
      "status": "NT",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/10985/22022952",
      "climate": "not a main threat",
      "quote": "expected to worsen with the rise and ease of global e-commerce",
      "homeSentence": 'The painted bat is Near Threatened mostly because people catch and sell it, not because of climate change; the University of California says its status is "expected to worsen with the rise and ease of global e-commerce."',
      "kidSentence": "Painted bats are so pretty that people catch and sell them online.",
      "quoteSource": "University of California",
      "quoteUrl": "https://www.universityofcalifornia.edu/news/e-sales-wild-bat-sold-decor-threaten-species",
      "learnMore": "The painted bat is a finger-sized bat with bright orange fur and black-and-orange wings. It lives in forests and fields across South and Southeast Asia and often sleeps alone or in pairs under leaves. Climate change is not listed as a main threat. Its beauty is its problem: people catch it and sell it online as a decoration, and forests are being cut. Good news: several websites have banned selling bats.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Bangladesh, Cambodia, China, India, Indonesia, Laos, Malaysia, Myanmar, Nepal, Sri Lanka, Thailand, Vietnam",
      "habitat": "Forests and fields; roosts alone or in pairs under leaves",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/d9/Kerivoula_picta_1.jpg/960px-Kerivoula_picta_1.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/d9/Kerivoula_picta_1.jpg/960px-Kerivoula_picta_1.jpg",
          "title": "Photo of a painted bat (painted woolly bat)",
          "author": "Abu Hamas",
          "credit": "Photo: Abu Hamas, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Kerivoula_picta_1.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Kerivoula_picta_2.jpg/960px-Kerivoula_picta_2.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Kerivoula_picta_2.jpg/960px-Kerivoula_picta_2.jpg",
          "title": "Photo of a painted bat (painted woolly bat)",
          "author": "Abu Hamas",
          "credit": "Photo: Abu Hamas, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Kerivoula_picta_2.jpg"
        }
      ],
      "sources": [
        {
          "title": "Kerivoula picta Red List assessment (2020)",
          "organisation": "IUCN",
          "url": "https://www.iucnredlist.org/species/10985/22022952"
        },
        {
          "title": "E-sales of a wild bat sold as d\xE9cor threaten species",
          "organisation": "University of California",
          "url": "https://www.universityofcalifornia.edu/news/e-sales-wild-bat-sold-decor-threaten-species"
        },
        {
          "title": "Kerivoula picta",
          "organisation": "Mammal Diversity Database",
          "url": "https://www.mammaldiversity.org/taxon/1005305"
        },
        {
          "title": "New research reveals wildlife trade's threat to Vietnam's painted woolly bat",
          "organisation": "Center for Biological Diversity",
          "url": "https://www.biologicaldiversity.org/w/news/press-releases/new-research-reveals-wildlife-trades-threat-to-vietnams-painted-woolly-bat-2026-02-09/"
        },
        {
          "title": "Painted woolly bat",
          "organisation": "Thai National Parks",
          "url": "https://www.thainationalparks.com/species/kerivoula-picta"
        },
        {
          "title": "E-Sales of a Wild Bat Sold as D\xE9cor Threaten Species",
          "organisation": "UC Davis",
          "url": "https://www.ucdavis.edu/climate/news/e-sales-wild-bat-sold-decor-threaten-species"
        }
      ]
    },
    {
      "id": "bat-spectacled",
      "kind": "Bat",
      "common": "Spectacled flying-fox",
      "latin": "Pteropus conspicillatus",
      "landscape": "wettropics",
      "move": "fly",
      "behaviours": [
        "hanging upside down from a branch with wings wrapped around its body",
        "flying with wings raised (movement frame 1)",
        "flying with wings lowered (movement frame 2)",
        "hanging and eating a rainforest fruit",
        "hanging upside down and fanning its wings to keep cool",
        "asleep hanging upside down, wings folded tight"
      ],
      "status": "EN",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/18721/22080456",
      "climate": "one of several",
      "quote": "frequency and intensity have notably increased in past decades",
      "homeSentence": `Spectacled flying-foxes are Endangered by forest loss and climate-driven heatwaves; James Cook University says heatwaves' "frequency and intensity have notably increased in past decades."`,
      "kidSentence": "Heatwaves are getting stronger, and that is hard on spectacled flying-foxes. Losing forest hurts too.",
      "quoteSource": "James Cook University",
      "quoteUrl": "https://jcu.edu.au/news/releases/2024/may/plan-to-help-flying-foxes-survive-heatwaves",
      "learnMore": "The spectacled flying-fox is a big fruit bat with pale yellow rings around its eyes, like glasses. It lives in rainforests of far north Queensland, Australia, and in New Guinea. Heatwaves are getting stronger as the climate warms; in 2018 one heatwave caused about one in three of Australia's spectacled flying-foxes to die. Forest clearing hurts too. Good news: Indigenous rangers use drones to count and protect them.",
      "indigenous": "The Gimuy Walubara Yidinji People, Custodians of Wet Tropics Country, have long cared for flying-foxes under their Cultural Protocols. Today rangers from 16 Traditional Owner groups help monitor them.",
      "indigenousUrl": "https://www.edo.org.au/2021/10/12/first-nations-lore-key-to-flying-fox-recovery-in-the-wet-tropics/",
      "range": "North-eastern Queensland (Australia), Papua New Guinea and parts of Indonesia",
      "habitat": "Rainforest, eucalypt forest, mangrove and paperbark forest of the Wet Tropics",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/d/d2/Pteropus_conspicillatus_with_baby.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/d/d2/Pteropus_conspicillatus_with_baby.jpg",
          "title": "Photo of a spectacled flying-fox",
          "author": "Mnolf",
          "credit": "Photo: Mnolf, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Pteropus_conspicillatus_with_baby.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/2/20/Pteropus_conspicillatus_276113789.jpg/960px-Pteropus_conspicillatus_276113789.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/2/20/Pteropus_conspicillatus_276113789.jpg/960px-Pteropus_conspicillatus_276113789.jpg",
          "title": "Photo of a spectacled flying-fox",
          "author": "Kai Squires",
          "credit": "Photo: Kai Squires, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Pteropus_conspicillatus_276113789.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ad/Spectacled_flying_foxes_%28Pteropus_conspicillatus%29_-_male%2C_female_%26_her_young.jpg/960px-Spectacled_flying_foxes_%28Pteropus_conspicillatus%29_-_male%2C_female_%26_her_young.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ad/Spectacled_flying_foxes_%28Pteropus_conspicillatus%29_-_male%2C_female_%26_her_young.jpg/960px-Spectacled_flying_foxes_%28Pteropus_conspicillatus%29_-_male%2C_female_%26_her_young.jpg",
          "title": "Photo of a spectacled flying-fox",
          "author": "Justin Welbergen",
          "credit": "Photo: Justin Welbergen, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Spectacled_flying_foxes_%28Pteropus_conspicillatus%29_-_male%2C_female_%26_her_young.jpg"
        }
      ],
      "sources": [
        {
          "title": "Pteropus conspicillatus Red List assessment (2020)",
          "organisation": "IUCN",
          "url": "https://www.iucnredlist.org/species/18721/22080456"
        },
        {
          "title": "Plan to help flying foxes survive heatwaves",
          "organisation": "James Cook University",
          "url": "https://jcu.edu.au/news/releases/2024/may/plan-to-help-flying-foxes-survive-heatwaves"
        },
        {
          "title": "Species profile: spectacled flying-fox (EPBC Endangered)",
          "organisation": "Queensland Government",
          "url": "https://apps.des.qld.gov.au/species-search/details/?id=986"
        },
        {
          "title": "Indigenous rangers and drones monitor Spectacled Flying-fox",
          "organisation": "NESP Resilient Landscapes Hub",
          "url": "https://nesplandscapes.edu.au/?p=17845"
        },
        {
          "title": "First Nations Lore key to Flying-fox recovery in the Wet Tropics",
          "organisation": "Environmental Defenders Office",
          "url": "https://www.edo.org.au/2021/10/12/first-nations-lore-key-to-flying-fox-recovery-in-the-wet-tropics/"
        },
        {
          "title": "Spectacled flying-fox",
          "organisation": "Cosmos magazine",
          "url": "https://cosmosmagazine.com/nature/amoty/spectacled-flying-fox-wet-tropics"
        },
        {
          "title": "Grey-headed flying-fox (range note on spectacled flying-fox)",
          "organisation": "NSW National Parks",
          "url": "https://www.nationalparks.nsw.gov.au/plants-and-animals/grey-headed-flying-fox"
        }
      ]
    },
    {
      "id": "snake-kingcobra",
      "kind": "Snake",
      "common": "King cobra (Northern king cobra)",
      "latin": "Ophiophagus hannah",
      "landscape": "thai",
      "move": "slither",
      "behaviours": [
        "coiled with its head raised, looking calm and friendly",
        "slithering in an S shape, head to the right (movement frame 1)",
        "slithering in the opposite S shape, head to the right (movement frame 2)",
        "basking stretched out on a warm rock, tongue flicking",
        "raised up calmly with its hood spread, looking around",
        "asleep in a neat coil"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/177540/1491874",
      "climate": "not a main threat",
      "quote": "Mainly habitat degradation. Also threatened by human persecution and collection.",
      "homeSentence": `King cobras are Vulnerable mostly because of people, not climate change; Singapore's National Parks Board says "Mainly habitat degradation. Also threatened by human persecution and collection."`,
      "kidSentence": "King cobras are shy. Lost forests and people catching or hurting them are their troubles.",
      "quoteSource": "National Parks Board, Singapore",
      "quoteUrl": "https://nparks.gov.sg/florafaunaweb/fauna/2/4/246",
      "learnMore": "The king cobra is the world's longest venomous snake, but it is shy. It lives in forests, bamboo thickets and mangroves from India to Southeast Asia. It eats mostly other snakes, and it is the only snake that builds a nest of leaves for its eggs. Climate change is not listed as a main threat; forests being cut and people catching or harming it are. Good news: Vietnam protects the Northern king cobra by law.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Eastern Pakistan, northern and eastern India, Andaman Islands, southern China, south to central Thailand, Myanmar, Laos, Cambodia, Vietnam (O. hannah in the 2024 narrow sense)",
      "habitat": "Forests, bamboo thickets, mangrove swamps, high grasslands and rivers",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/05/Ophiophagus_hannah_381373252.jpg/960px-Ophiophagus_hannah_381373252.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/05/Ophiophagus_hannah_381373252.jpg/960px-Ophiophagus_hannah_381373252.jpg",
          "title": "Photo of a king cobra (Northern king cobra)",
          "author": "Max Tibby",
          "credit": "Photo: Max Tibby, Wikimedia Commons",
          "license": "CC0",
          "licenseUrl": "https://creativecommons.org/publicdomain/zero/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Ophiophagus_hannah_381373252.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/98/Ophiophagus-hannah-kaeng-krachan-national-park.jpg/960px-Ophiophagus-hannah-kaeng-krachan-national-park.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/98/Ophiophagus-hannah-kaeng-krachan-national-park.jpg/960px-Ophiophagus-hannah-kaeng-krachan-national-park.jpg",
          "title": "Photo of a king cobra (Northern king cobra)",
          "author": "Rushenb",
          "credit": "Photo: Rushenb, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Ophiophagus-hannah-kaeng-krachan-national-park.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/f/f4/King_Cobra_045.jpg/960px-King_Cobra_045.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/f/f4/King_Cobra_045.jpg/960px-King_Cobra_045.jpg",
          "title": "Photo of a king cobra (Northern king cobra)",
          "author": "Ltshears",
          "credit": "Photo: Ltshears, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:King_Cobra_045.jpg"
        }
      ],
      "sources": [
        {
          "title": "Ophiophagus hannah Red List assessment (2012)",
          "organisation": "IUCN",
          "url": "https://www.iucnredlist.org/species/177540/1491874"
        },
        {
          "title": "Ophiophagus hannah",
          "organisation": "National Parks Board Singapore",
          "url": "https://nparks.gov.sg/florafaunaweb/fauna/2/4/246"
        },
        {
          "title": "King cobra facts",
          "organisation": "National Geographic",
          "url": "https://www.nationalgeographic.com/animals/reptiles/facts/king-cobra"
        },
        {
          "title": "King cobra (conservation section)",
          "organisation": "National Geographic",
          "url": "https://www.nationalgeographic.com/animals/reptiles/facts/king-cobra"
        },
        {
          "title": "Northern king cobra",
          "organisation": "Thai National Parks",
          "url": "https://www.thainationalparks.com/species/ophiophagus-hannah"
        }
      ]
    },
    {
      "id": "snake-racer",
      "kind": "Snake",
      "common": "Antiguan racer",
      "latin": "Alsophis antiguae",
      "landscape": "antigua",
      "move": "slither",
      "behaviours": [
        "coiled with its head raised, looking calm and friendly",
        "slithering in an S shape, head to the right (movement frame 1)",
        "slithering in the opposite S shape, head to the right (movement frame 2)",
        "basking stretched out on a warm rock, tongue flicking",
        "peeking its head out from a pile of dry leaves",
        "asleep in a neat coil"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.cepf.net/stories/managing-threats-facing-the-antiguan-racer",
      "climate": "main",
      "quote": "the key reason for this dramatic decline is climate change",
      "homeSentence": `The Antiguan racer is Critically Endangered, and Antigua's Environmental Awareness Group believes "the key reason for this dramatic decline is climate change" (CEPF).`,
      "kidSentence": "Antiguan racers are gentle snakes. Hotter weather and less fresh water are making them fewer.",
      "quoteSource": "Critical Ecosystem Partnership Fund (reporting Antigua's Environmental Awareness Group)",
      "quoteUrl": "https://www.cepf.net/stories/managing-threats-facing-the-antiguan-racer",
      "learnMore": "The Antiguan racer is a gentle, harmless snake that eats lizards. Long ago, rats and mongooses brought by people wiped it out on the main island of Antigua, so it now lives only on a few tiny islands nearby. Lately, local conservationists say hotter weather and too little fresh water, linked to climate change, are making numbers drop. Good news: removing rats helped racers grow from about 50 to many hundreds.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Four small offshore islands of Antigua (Great Bird Island and islands where it was reintroduced)",
      "habitat": "Dry scrub and rocky ground on tiny limestone islets",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/b/b9/Alsophis_antiguae_32762698.jpg/960px-Alsophis_antiguae_32762698.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/b/b9/Alsophis_antiguae_32762698.jpg/960px-Alsophis_antiguae_32762698.jpg",
          "title": "Photo of an Antiguan racer",
          "author": "Louis Imbeau",
          "credit": "Photo: Louis Imbeau, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Alsophis_antiguae_32762698.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/8/8a/Alsophis_antiguae_32762776.jpg/960px-Alsophis_antiguae_32762776.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/8/8a/Alsophis_antiguae_32762776.jpg/960px-Alsophis_antiguae_32762776.jpg",
          "title": "Photo of an Antiguan racer",
          "author": "Louis Imbeau",
          "credit": "Photo: Louis Imbeau, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Alsophis_antiguae_32762776.jpg"
        }
      ],
      "sources": [
        {
          "title": "Managing threats facing the Antiguan racer",
          "organisation": "CEPF",
          "url": "https://www.cepf.net/stories/managing-threats-facing-the-antiguan-racer"
        },
        {
          "title": "Saving the world's rarest snake",
          "organisation": "Durrell Wildlife Conservation Trust",
          "url": "https://www.durrell.org/news/saving-the-worlds-rarest-snake/"
        },
        {
          "title": "World's rarest snake making a comeback",
          "organisation": "Mongabay",
          "url": "https://news.mongabay.com/2010/11/worlds-rarest-snake-making-a-comeback/"
        },
        {
          "title": "Antigua & Barbuda",
          "organisation": "Fauna & Flora",
          "url": "https://www.fauna-flora.org/antigua-barbuda/"
        },
        {
          "title": "Five years of conserving the world's rarest snake",
          "organisation": "Oryx (peer-reviewed)",
          "url": "https://doi.org/10.1017/S0030605300031677"
        },
        {
          "title": "Safeguard pest management plan (NEMMA KBA)",
          "organisation": "CEPF",
          "url": "https://www.cepf.net/resources/documents/safeguard-pest-management-plan-1"
        }
      ]
    },
    {
      "id": "snake-roundisland",
      "kind": "Snake",
      "common": "Round Island boa (keel-scaled boa)",
      "latin": "Casarea dussumieri",
      "landscape": "roundisland",
      "move": "slither",
      "behaviours": [
        "coiled with its head raised, looking calm and friendly",
        "slithering in an S shape, head to the right (movement frame 1)",
        "slithering in the opposite S shape, head to the right (movement frame 2)",
        "basking stretched out on a warm rock, tongue flicking",
        "climbing up the trunk of a palm tree",
        "asleep in a neat coil"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.iucnredlist.org/species/3989/152276140",
      "climate": "one of several",
      "quote": "Grazing species such as goats and rabbits degraded and destroyed boa habitat",
      "homeSentence": 'The Round Island boa is Vulnerable mostly because "Grazing species such as goats and rabbits degraded and destroyed boa habitat" (EDGE of Existence); droughts and storms add risk.',
      "kidSentence": "Long ago, goats and rabbits ate the boas' island plants. Droughts and storms add risk.",
      "quoteSource": "EDGE of Existence (Zoological Society of London)",
      "quoteUrl": "https://www.edgeofexistence.org/species/round-island-keel-scaled-boa",
      "learnMore": "The Round Island boa is a harmless snake found only on tiny islands off Mauritius. It is the last of its snake family and changes color between day and night. Long ago, goats and rabbits ate the island's plants and the boas nearly vanished. Droughts and storms are also listed threats. Good news: goats and rabbits were removed, native plants were replanted, and boas were moved to a second island.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Round Island and Gunner's Quoin, Mauritius",
      "habitat": "Palm savanna and rocky slopes of a small, uninhabited volcanic island",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/3/33/Round_Island_Boa.jpeg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/3/33/Round_Island_Boa.jpeg",
          "title": "Photo of a Round Island boa (keel-scaled boa)",
          "author": "Simon J. Tonge",
          "credit": "Photo: Simon J. Tonge, Wikimedia Commons",
          "license": "CC BY 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Round_Island_Boa.jpeg"
        }
      ],
      "sources": [
        {
          "title": "Casarea dussumieri Red List assessment (2018)",
          "organisation": "IUCN",
          "url": "https://www.iucnredlist.org/species/3989/152276140"
        },
        {
          "title": "Round Island keel-scaled boa",
          "organisation": "EDGE of Existence (ZSL)",
          "url": "https://www.edgeofexistence.org/species/round-island-keel-scaled-boa"
        },
        {
          "title": "Conserving the Round Island boa",
          "organisation": "EDGE of Existence (ZSL)",
          "url": "https://www.edgeofexistence.org/blog/conserving-the-round-island-boa"
        },
        {
          "title": "Telfair's skink",
          "organisation": "Durrell Wildlife Conservation Trust",
          "url": "https://durrell.org/conservation/species/reptiles/telfairs-skink"
        },
        {
          "title": "Round Island IBA factsheet",
          "organisation": "BirdLife International",
          "url": "https://datazone.birdlife.org/site/factsheet/round-island-iba-mauritius/text"
        }
      ]
    },
    {
      "id": "snake-sfgarter",
      "kind": "Snake",
      "common": "San Francisco garter snake",
      "latin": "Thamnophis sirtalis tetrataenia",
      "landscape": "sfpeninsula",
      "move": "slither",
      "behaviours": [
        "coiled with its head raised, looking calm and friendly",
        "slithering in an S shape, head to the right (movement frame 1)",
        "slithering in the opposite S shape, head to the right (movement frame 2)",
        "basking stretched out on a warm rock, tongue flicking",
        "swimming across a pond with its head above the water",
        "asleep in a neat coil"
      ],
      "status": "EN",
      "statusAuthority": "U.S. Fish and Wildlife Service (Endangered Species Act)",
      "statusLabel": "Endangered in the United States",
      "statusUrl": "https://fws.gov/species/san-francisco-garter-snake-thamnophis-sirtalis-tetrataenia",
      "climate": "one of several",
      "quote": "Pollution and draining of wetlands has led to a decline",
      "homeSentence": 'The San Francisco garter snake is Endangered because "Pollution and draining of wetlands has led to a decline" (National Park Service), and rising seas could add trouble.',
      "kidSentence": "These snakes need clean, fresh ponds. Drained marshes, dirty water and rising seas cause trouble.",
      "quoteSource": "National Park Service (Golden Gate National Recreation Area)",
      "quoteUrl": "https://home.nps.gov/places/000/sea-level-rise.htm",
      "learnMore": "This is often called one of North America's most beautiful snakes. It lives only near ponds and marshes south of San Francisco, California, and eats mostly frogs. Draining and polluting wetlands made it rare. The National Park Service warns that rising seas from global warming could push salty water into its freshwater ponds. Good news: the world's biggest group of these snakes is thriving on protected land near San Francisco's airport.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "San Francisco Peninsula, California: San Mateo County south to northern Santa Cruz County",
      "habitat": "Freshwater ponds, marshes and nearby grassy uplands",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/db/Thamnophis_sirtalis_tetrataenia_%282005_10_16%29_-_uitsnede.jpg/960px-Thamnophis_sirtalis_tetrataenia_%282005_10_16%29_-_uitsnede.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/db/Thamnophis_sirtalis_tetrataenia_%282005_10_16%29_-_uitsnede.jpg/960px-Thamnophis_sirtalis_tetrataenia_%282005_10_16%29_-_uitsnede.jpg",
          "title": "Photo of a San Francisco garter snake",
          "author": "Taka",
          "credit": "Photo: Taka, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Thamnophis_sirtalis_tetrataenia_%282005_10_16%29_-_uitsnede.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/2/28/Thamnophis_sirtalis_tetrataenia_070901.jpg/960px-Thamnophis_sirtalis_tetrataenia_070901.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/2/28/Thamnophis_sirtalis_tetrataenia_070901.jpg/960px-Thamnophis_sirtalis_tetrataenia_070901.jpg",
          "title": "Photo of a San Francisco garter snake",
          "author": "BS Thurner Hof",
          "credit": "Photo: BS Thurner Hof, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Thamnophis_sirtalis_tetrataenia_070901.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/b/b6/San_Francisco_Garter_Snake_%282203568275%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/b/b6/San_Francisco_Garter_Snake_%282203568275%29.jpg",
          "title": "Photo of a San Francisco garter snake",
          "author": "Jean from Shelbyville, KY",
          "credit": "Photo: Jean from Shelbyville, KY, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:San_Francisco_Garter_Snake_%282203568275%29.jpg"
        }
      ],
      "sources": [
        {
          "title": "San Francisco garter snake",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://fws.gov/species/san-francisco-garter-snake-thamnophis-sirtalis-tetrataenia"
        },
        {
          "title": "Sea Level Rise (Mori Point)",
          "organisation": "National Park Service",
          "url": "https://home.nps.gov/places/000/sea-level-rise.htm"
        },
        {
          "title": "An endangered snake thrives at San Francisco Airport",
          "organisation": "Yale Environment 360",
          "url": "https://e360.yale.edu/digest/an-endangered-snake-thrives-at-san-francisco-airport"
        },
        {
          "title": "San Francisco Garter Snake",
          "organisation": "California Department of Pesticide Regulation",
          "url": "https://cdpr.ca.gov/wp-content/uploads/2025/01/sf_garter_snake.pdf"
        }
      ]
    },
    {
      "id": "golden",
      "kind": "Wildcard",
      "common": "Panamanian golden frog",
      "latin": "Atelopus zeteki",
      "landscape": "panama",
      "move": "walk",
      "behaviours": [
        "sitting on a mossy rock beside a stream",
        "walking, front left leg forward (movement frame 1)",
        "walking, front right leg forward (movement frame 2)",
        "catching a tiny insect with its tongue",
        "waving one front foot in the air to signal to another frog (these frogs really wave)",
        "asleep on a mossy rock"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/91",
      "climate": "not a main threat",
      "quote": "chytrid fungus, which has wiped out golden frog populations",
      "homeSentence": 'The Panamanian golden frog is Critically Endangered, mostly from disease rather than climate change: a "chytrid fungus, which has wiped out golden frog populations" (San Diego Zoo).',
      "kidSentence": "A frog sickness spread through the golden frog's streams. Many now live safely in zoos.",
      "quoteSource": "San Diego Zoo Wildlife Alliance",
      "quoteUrl": "https://animals.sandiegozoo.org/node/134",
      "learnMore": "The Panamanian golden frog is a small, bright yellow toad from mountain streams in central Panama. It is Panama's national animal, celebrated every August 14. A frog disease called chytrid swept through its home, and it has not been seen in the wild since 2009. Climate change is not named as its main threat. Good news: about 2,000 golden frogs live safely in zoos, and Smithsonian scientists have started trial releases back into Panama.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "West-central Panama (El Valle de Ant\xF3n and Cerro Campana); now only in human care",
      "habitat": "Streams in mountain rainforest and cloud forest, wet and dry forest streams",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/55/Atelopus_zeteki1.jpg/960px-Atelopus_zeteki1.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/55/Atelopus_zeteki1.jpg/960px-Atelopus_zeteki1.jpg",
          "title": "Photo of a Panamanian golden frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Atelopus_zeteki1.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/1/11/Atelopus_zeteki_2_-_Buffalo_Zoo.jpg/960px-Atelopus_zeteki_2_-_Buffalo_Zoo.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/1/11/Atelopus_zeteki_2_-_Buffalo_Zoo.jpg/960px-Atelopus_zeteki_2_-_Buffalo_Zoo.jpg",
          "title": "Photo of a Panamanian golden frog",
          "author": "Dave Pape",
          "credit": "Photo: Dave Pape, Wikimedia Commons",
          "license": "Public domain",
          "licenseUrl": "https://creativecommons.org/publicdomain/mark/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Atelopus_zeteki_2_-_Buffalo_Zoo.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/7/7a/Atelopus_zeteki01b.jpg/960px-Atelopus_zeteki01b.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/7/7a/Atelopus_zeteki01b.jpg/960px-Atelopus_zeteki01b.jpg",
          "title": "Photo of a Panamanian golden frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Atelopus_zeteki01b.jpg"
        }
      ],
      "sources": [
        {
          "title": "Atelopus zeteki",
          "organisation": "AmphibiaWeb",
          "url": "https://amphibiaweb.org/species/91"
        },
        {
          "title": "Panamanian golden frog",
          "organisation": "San Diego Zoo Wildlife Alliance",
          "url": "https://animals.sandiegozoo.org/node/134"
        },
        {
          "title": "Scientists trial reintroductions of Panamanian golden frogs",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/news/scientists-trial-reintroductions-panamanian-golden-frogs"
        },
        {
          "title": "Panamanian golden frog",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/animals/panamanian-golden-frog"
        },
        {
          "title": "Panamanian Golden Frog Day",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/conservation/news/panamanian-golden-frog-day"
        },
        {
          "title": "A small band of Panamanian golden frogs is saving their species",
          "organisation": "Smithsonian magazine",
          "url": "https://www.smithsonianmag.com/arts-culture/food-history-restaurants-180977151/"
        },
        {
          "title": "Release trial of captive-bred variable harlequin frogs",
          "organisation": "Oryx via NSF PAR",
          "url": "https://par.nsf.gov/biblio/10512697"
        }
      ]
    },
    {
      "id": "harlequin",
      "kind": "Wildcard",
      "common": "Variable harlequin frog",
      "latin": "Atelopus varius",
      "landscape": "panama",
      "move": "walk",
      "behaviours": [
        "sitting on a boulder beside a stream",
        "walking, front left leg forward (movement frame 1)",
        "walking, front right leg forward (movement frame 2)",
        "catching a tiny insect with its tongue",
        "clinging to a wet rock next to splashing water",
        "asleep on a leaf above the stream"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/88",
      "climate": "one of several",
      "quote": "linked to global climate change have been the leading cause of decline",
      "homeSentence": 'Harlequin frogs are Critically Endangered; Arizona State University writes that changes in weather and the spread of a frog fungus "linked to global climate change have been the leading cause of decline," though scientists are still studying that link.',
      "kidSentence": "Harlequin frogs caught a frog sickness. Changing weather may have helped it spread.",
      "quoteSource": "Arizona State University",
      "quoteUrl": "https://ke.news.prod.rtd.asu.edu/2016/10/12/help-save-clown-frog",
      "learnMore": "The variable harlequin frog is a slow-moving little toad painted in neon green, yellow, orange or pink with black. It lives by rocky mountain streams in Costa Rica and Panama. Weather changes and a frog disease called chytrid made it vanish from most places. Scientists are still studying whether changing weather helped the disease spread. Good news: hidden groups were rediscovered in Costa Rica, and Smithsonian scientists in Panama have released frogs raised in care.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Costa Rica and Panama",
      "habitat": "Rocky streams in humid mountain and foothill forest",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/50/Atelopus_varius.jpg/960px-Atelopus_varius.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/50/Atelopus_varius.jpg/960px-Atelopus_varius.jpg",
          "title": "Photo of a variable harlequin frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Atelopus_varius.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Atelopus_varius_1.jpg/960px-Atelopus_varius_1.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Atelopus_varius_1.jpg/960px-Atelopus_varius_1.jpg",
          "title": "Photo of a variable harlequin frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY-SA 3.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Atelopus_varius_1.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/d7/Atelopus_varius_%28captive-bred_for_release%29_-_38249146744.jpg/960px-Atelopus_varius_%28captive-bred_for_release%29_-_38249146744.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/d7/Atelopus_varius_%28captive-bred_for_release%29_-_38249146744.jpg/960px-Atelopus_varius_%28captive-bred_for_release%29_-_38249146744.jpg",
          "title": "Photo of a variable harlequin frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Atelopus_varius_%28captive-bred_for_release%29_-_38249146744.jpg"
        }
      ],
      "sources": [
        {
          "title": "Atelopus varius",
          "organisation": "AmphibiaWeb",
          "url": "https://amphibiaweb.org/species/88"
        },
        {
          "title": "Help save the clown frog",
          "organisation": "Arizona State University",
          "url": "https://ke.news.prod.rtd.asu.edu/2016/10/12/help-save-clown-frog"
        },
        {
          "title": "Smithsonian releases endangered frogs in Panama",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/news/smithsonian-releases-endangered-frogs-panama"
        },
        {
          "title": "Thought-to-be-extinct Halloween frog rediscovered in Costa Rica",
          "organisation": "Mongabay",
          "url": "https://news.mongabay.com/2013/11/thought-to-be-extinct-halloween-frog-rediscovered-in-costa-rica/"
        },
        {
          "title": "Critically Endangered Variable Harlequin Toad in Costa Rica",
          "organisation": "Reptiles & Amphibians (peer-reviewed)",
          "url": "https://journals.ku.edu/reptilesandamphibians/article/download/15818/14558"
        }
      ]
    },
    {
      "id": "lemurleaf",
      "kind": "Wildcard",
      "common": "Lemur leaf frog",
      "latin": "Agalychnis lemur",
      "landscape": "caribbean",
      "move": "walk",
      "behaviours": [
        "sitting on a leaf, big silvery eyes open",
        "walking hand over hand along a thin twig (movement frame 1)",
        "walking hand over hand along a thin twig, other limbs forward (movement frame 2)",
        "catching a tiny insect with its tongue",
        "clinging to a leaf above a pond beside a clump of green jelly eggs",
        "asleep tucked flat on the underside of a leaf, limbs pulled in"
      ],
      "status": "CR",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/655",
      "climate": "one of several",
      "quote": "believed to be a result of rapid habitat loss, as well as chytridiomycosis",
      "homeSentence": `The lemur leaf frog is Critically Endangered; Smithsonian's National Zoo says its decline is "believed to be a result of rapid habitat loss, as well as chytridiomycosis," a frog disease.`,
      "kidSentence": "Lemur leaf frogs have lost forest homes, and a frog sickness has hurt them too.",
      "quoteSource": "Smithsonian's National Zoo and Conservation Biology Institute",
      "quoteUrl": "https://nationalzoo.si.edu/animals/lemur-leaf-frog",
      "learnMore": "The lemur leaf frog is a small, thin tree frog with big silver-white eyes. It lives in rainforests on mountain slopes of Costa Rica, Panama and Colombia. By day it is bright green and rests on leaves; at night it turns brown and hunts insects. Forest loss and a frog disease are its main dangers, and climate change is listed as another threat. Good news: new wild groups were recently found in Costa Rica.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Costa Rica, Panama and north-western Colombia",
      "habitat": "Humid pre-montane rainforest on mountain slopes, about 440 to 1,600 m",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/f/f9/Hylomantis_lemur_-_Lemur_leaf_frog.jpg/960px-Hylomantis_lemur_-_Lemur_leaf_frog.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/f/f9/Hylomantis_lemur_-_Lemur_leaf_frog.jpg/960px-Hylomantis_lemur_-_Lemur_leaf_frog.jpg",
          "title": "Photo of a lemur leaf frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Hylomantis_lemur_-_Lemur_leaf_frog.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c9/Hylomantis_lemur_-_Lemur_leaf_frog_%2812666880214%29.jpg/960px-Hylomantis_lemur_-_Lemur_leaf_frog_%2812666880214%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c9/Hylomantis_lemur_-_Lemur_leaf_frog_%2812666880214%29.jpg/960px-Hylomantis_lemur_-_Lemur_leaf_frog_%2812666880214%29.jpg",
          "title": "Photo of a lemur leaf frog",
          "author": "Brian Gratwicke",
          "credit": "Photo: Brian Gratwicke, Wikimedia Commons",
          "license": "CC BY 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Hylomantis_lemur_-_Lemur_leaf_frog_%2812666880214%29.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/e/ef/Agalychnis_lemur_253121538.jpg/960px-Agalychnis_lemur_253121538.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/e/ef/Agalychnis_lemur_253121538.jpg/960px-Agalychnis_lemur_253121538.jpg",
          "title": "Photo of a lemur leaf frog",
          "author": "Paul Prior",
          "credit": "Photo: Paul Prior, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Agalychnis_lemur_253121538.jpg"
        }
      ],
      "sources": [
        {
          "title": "Agalychnis lemur",
          "organisation": "AmphibiaWeb",
          "url": "https://amphibiaweb.org/species/655"
        },
        {
          "title": "Lemur leaf frog",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/animals/lemur-leaf-frog"
        },
        {
          "title": "Lemur Leaf Frog CITES fact sheet",
          "organisation": "Defenders of Wildlife",
          "url": "https://defenders.org/sites/default/files/2022-11/Lemur%20Leaf%20Frog%20ENG.pdf"
        },
        {
          "title": "Amphibian monitoring in the Central Caribbean of Costa Rica",
          "organisation": "Amphibian & Reptile Conservation (peer-reviewed)",
          "url": "https://archive.org/download/biostor-286425/biostor-286425.pdf"
        }
      ]
    },
    {
      "id": "bluesided",
      "kind": "Wildcard",
      "common": "Blue-sided leaf frog",
      "latin": "Agalychnis annae",
      "landscape": "costarica",
      "move": "walk",
      "behaviours": [
        "sitting on a leaf, orange eyes open",
        "walking along a twig, showing its blue sides (movement frame 1)",
        "walking along a twig, other limbs forward (movement frame 2)",
        "catching a tiny insect with its tongue",
        "leaping between leaves with legs stretched",
        "asleep tucked flat on a leaf, blue sides hidden"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/614",
      "climate": "unclear",
      "quote": "suffered dramatic population declines with the emergence of the amphibian chytrid fungus",
      "homeSentence": 'The blue-sided leaf frog is Vulnerable, mostly from disease: it "suffered dramatic population declines with the emergence of the amphibian chytrid fungus" (Reptiles & Amphibians journal).',
      "kidSentence": "Blue-sided leaf frogs have orange eyes. A frog sickness made their numbers drop a lot.",
      "quoteSource": "Reptiles & Amphibians journal",
      "quoteUrl": "https://journals.ku.edu/reptilesandamphibians/article/download/15604/14032/36261",
      "learnMore": "The blue-sided leaf frog is a slender tree frog with blue sides and bright orange eyes. It lives only in Costa Rica, along forest rivers, on coffee farms and even in city green spaces. A frog disease made it disappear from many wild places, and towns breaking up its forests also hurt it. Scientists have not shown that climate change is a main cause. Good news: people have been seeing it more often lately.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Costa Rica (Central Valley; Cordilleras de Talamanca, Tilar\xE1n and Central, 600 to 1,650 m); one record in Panama",
      "habitat": "Riverside forests, coffee farms and urban green spaces in mountains and valleys",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c6/Golden-eyed_tree_frog_%28Agalychnis_annae%29.jpg/960px-Golden-eyed_tree_frog_%28Agalychnis_annae%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c6/Golden-eyed_tree_frog_%28Agalychnis_annae%29.jpg/960px-Golden-eyed_tree_frog_%28Agalychnis_annae%29.jpg",
          "title": "Photo of a blue-sided leaf frog",
          "author": "Charles J. Sharp",
          "credit": "Photo: Charles J. Sharp, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Golden-eyed_tree_frog_%28Agalychnis_annae%29.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0c/Golden-eyed_tree_frog_%28Agalychnis_annae%29_1.jpg/960px-Golden-eyed_tree_frog_%28Agalychnis_annae%29_1.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0c/Golden-eyed_tree_frog_%28Agalychnis_annae%29_1.jpg/960px-Golden-eyed_tree_frog_%28Agalychnis_annae%29_1.jpg",
          "title": "Photo of a blue-sided leaf frog",
          "author": "Charles J. Sharp",
          "credit": "Photo: Charles J. Sharp, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Golden-eyed_tree_frog_%28Agalychnis_annae%29_1.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c2/Golden-eyed_tree_frog_%28Agalychnis_annae%29_2.jpg/960px-Golden-eyed_tree_frog_%28Agalychnis_annae%29_2.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c2/Golden-eyed_tree_frog_%28Agalychnis_annae%29_2.jpg/960px-Golden-eyed_tree_frog_%28Agalychnis_annae%29_2.jpg",
          "title": "Photo of a blue-sided leaf frog",
          "author": "Charles J. Sharp",
          "credit": "Photo: Charles J. Sharp, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Golden-eyed_tree_frog_%28Agalychnis_annae%29_2.jpg"
        }
      ],
      "sources": [
        {
          "title": "Agalychnis annae",
          "organisation": "AmphibiaWeb",
          "url": "https://amphibiaweb.org/species/614"
        },
        {
          "title": "New records of the Blue-sided Leaf Frog in Zona de los Santos",
          "organisation": "Reptiles & Amphibians (peer-reviewed)",
          "url": "https://journals.ku.edu/reptilesandamphibians/article/download/15604/14032/36261"
        }
      ]
    },
    {
      "id": "golfodulcean",
      "kind": "Wildcard",
      "common": "Golfodulcean poison frog",
      "latin": "Phyllobates vittatus",
      "landscape": "golfodulce",
      "move": "hop",
      "behaviours": [
        "sitting on a broad green leaf",
        "hopping, mid-leap with legs stretched (movement frame 1)",
        "landing from a hop, legs tucked (movement frame 2)",
        "catching a tiny insect with its tongue",
        "a father carrying tiny tadpoles on his back",
        "asleep, flattened against a leaf with eyes closed"
      ],
      "status": "VU",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://amphibiaweb.org/species/1708",
      "climate": "not a main threat",
      "quote": "the threats of habitat loss and illegal trade",
      "homeSentence": 'The Golfodulcean poison frog is Vulnerable mainly from people, not climate change, facing "the threats of habitat loss and illegal trade" (Amphibian Conservation Needs Assessment).',
      "kidSentence": "These tiny poison frogs need rainforest. Losing forest and being caught as pets are risks.",
      "quoteSource": "Amphibian Conservation Needs Assessment (conservationneeds.org)",
      "quoteUrl": "https://conservationneeds.org/assessment/5285",
      "learnMore": "The Golfodulcean poison frog is a tiny black frog with bright stripes and blue-green speckled legs. It lives only in rainforest near Golfo Dulce in southern Costa Rica, hopping through leaf litter by streams. Its colors warn animals not to eat it, and dads carry tadpoles to water. Forest loss and pet collecting, not climate change, are its main dangers. Good news: scientists used satellite maps and citizen science to find where it lives.",
      "indigenous": null,
      "indigenousUrl": null,
      "range": "Southern Pacific rainforest of Costa Rica (Golfo Dulce region)",
      "habitat": "Leaf litter of forested valleys with streams",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/59/Phyllobates_vittatus_206894368.jpg/960px-Phyllobates_vittatus_206894368.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/59/Phyllobates_vittatus_206894368.jpg/960px-Phyllobates_vittatus_206894368.jpg",
          "title": "Photo of a Golfodulcean poison frog",
          "author": "Luke Padon",
          "credit": "Photo: Luke Padon, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Phyllobates_vittatus_206894368.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/1/1d/Golfo_Dulce_Poison_Dart_Frog.jpg/960px-Golfo_Dulce_Poison_Dart_Frog.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/1/1d/Golfo_Dulce_Poison_Dart_Frog.jpg/960px-Golfo_Dulce_Poison_Dart_Frog.jpg",
          "title": "Photo of a Golfodulcean poison frog",
          "author": "Celloc85",
          "credit": "Photo: Celloc85, Wikimedia Commons",
          "license": "CC BY 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Golfo_Dulce_Poison_Dart_Frog.jpg"
        }
      ],
      "sources": [
        {
          "title": "Phyllobates vittatus",
          "organisation": "AmphibiaWeb",
          "url": "https://amphibiaweb.org/species/1708"
        },
        {
          "title": "Conservation needs assessment: Phyllobates vittatus",
          "organisation": "Amphibian Conservation Needs Assessment",
          "url": "https://conservationneeds.org/assessment/5285"
        },
        {
          "title": "Remote sensing and citizen science to characterize the niche of an endemic poison frog",
          "organisation": "Amphibia-Reptilia (peer-reviewed), University of Glasgow repository",
          "url": "https://eprints.gla.ac.uk/297569/1/297569.pdf"
        },
        {
          "title": "Golfodulcean poison dart frog",
          "organisation": "Henry Vilas Zoo",
          "url": "https://henryvilaszoo.gov/animal/golfodulcean-poison-dart-frog"
        }
      ]
    },
    {
      "id": "sihek",
      "kind": "Wildcard",
      "common": "Sihek (Guam kingfisher)",
      "latin": "Todiramphus cinnamominus",
      "landscape": "palmyra",
      "move": "fly",
      "behaviours": [
        "perched upright on a branch",
        "flying with wings raised (movement frame 1)",
        "flying with wings lowered (movement frame 2)",
        "perched and holding a small insect in its bill",
        "digging a nest hole in a soft old tree trunk with its bill",
        "asleep on a branch, feathers fluffed, head tucked"
      ],
      "status": "EW",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://www.nationalzoo.si.edu/node/17403",
      "climate": "not a main threat",
      "quote": "the accidental introduction of the predatory brown treesnake",
      "homeSentence": 'The sihek is Extinct in the Wild, not because of climate change but because of "the accidental introduction of the predatory brown treesnake" (U.S. Fish and Wildlife Service).',
      "kidSentence": "Snakes reached Guam by accident, so people moved sihek to a snake-free island.",
      "quoteSource": "U.S. Fish and Wildlife Service",
      "quoteUrl": "https://fws.gov/story/2023-05/species-spotlight-guam-kingfisher-sihek",
      "learnMore": "The sihek is a bright kingfisher with a cinnamon-orange head and shiny blue-green wings. It once lived only in the forests of Guam. Brown treesnakes arrived by accident and ate the birds, and the last wild sihek was seen in 1988; climate change was not the cause. Good news: in 2024, sihek were released on snake-free Palmyra Atoll, and they have laid their first wild eggs in nearly 40 years.",
      "indigenous": "Sihek is the bird's name in the CHamoru language of Guam, and the bird is culturally important to the CHamoru people; its return is linked with Guam's CHamoru cultural renaissance.",
      "indigenousUrl": "https://www.nationalzoo.si.edu/node/17403",
      "range": "Formerly only Guam; now about 25 U.S. zoos, a Guam Department of Agriculture facility, and a released group on Palmyra Atoll",
      "habitat": "Formerly Guam's forests; nests in holes dug in decaying trees",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/dd/Guam_Micronesian_Kingfisher_at_Bronx_Zoo-8-4c.jpg/960px-Guam_Micronesian_Kingfisher_at_Bronx_Zoo-8-4c.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/dd/Guam_Micronesian_Kingfisher_at_Bronx_Zoo-8-4c.jpg/960px-Guam_Micronesian_Kingfisher_at_Bronx_Zoo-8-4c.jpg",
          "title": "Photo of a sihek (Guam kingfisher)",
          "author": "Snowmanradio (derivative work)",
          "credit": "Photo: Snowmanradio (derivative work), Wikimedia Commons",
          "license": "CC BY-SA 2.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/2.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Guam_Micronesian_Kingfisher_at_Bronx_Zoo-8-4c.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/d6/Milwaukee_County_Zoo_August_2022_139_%28Guam_kingfisher%29.jpg/960px-Milwaukee_County_Zoo_August_2022_139_%28Guam_kingfisher%29.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/d/d6/Milwaukee_County_Zoo_August_2022_139_%28Guam_kingfisher%29.jpg/960px-Milwaukee_County_Zoo_August_2022_139_%28Guam_kingfisher%29.jpg",
          "title": "Photo of a sihek (Guam kingfisher)",
          "author": "Michael Barera",
          "credit": "Photo: Michael Barera, Wikimedia Commons",
          "license": "CC BY-SA 4.0",
          "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Milwaukee_County_Zoo_August_2022_139_%28Guam_kingfisher%29.jpg"
        }
      ],
      "sources": [
        {
          "title": "Species Spotlight: Guam Kingfisher (Sihek)",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://fws.gov/story/2023-05/species-spotlight-guam-kingfisher-sihek"
        },
        {
          "title": "Sihek conservation introduction to Palmyra Atoll",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://www.fws.gov/project/sihek-conservation-introduction-palmyra-atoll"
        },
        {
          "title": "Guam sihek released to the wild",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://www.nationalzoo.si.edu/node/17403"
        },
        {
          "title": "Guam kingfisher",
          "organisation": "Smithsonian's National Zoo",
          "url": "https://nationalzoo.si.edu/animals/guam-kingfisher"
        },
        {
          "title": "Guam kingfishers lay first wild eggs in nearly 40 years",
          "organisation": "Smithsonian magazine",
          "url": "https://www.smithsonianmag.com/smart-news/biologists-rejoice-as-extremely-rare-guam-kingfishers-lay-their-first-wild-eggs-in-nearly-40-years-180986481/"
        },
        {
          "title": "USFWS proposes experimental population of sihek on Palmyra",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://www.fws.gov/press-release/2022-08/us-fish-and-wildlife-service-proposes-experimental-population-sihek-palmyra"
        }
      ]
    },
    {
      "id": "alala",
      "kind": "Wildcard",
      "common": "\u02BBAlal\u0101 (Hawaiian crow)",
      "latin": "Corvus hawaiiensis",
      "landscape": "hawaii",
      "move": "fly",
      "behaviours": [
        "perched upright on a branch",
        "flying with wings raised (movement frame 1)",
        "flying with wings lowered (movement frame 2)",
        "perched and eating small berries",
        "using a twig held in its bill as a tool to poke into a log (these crows really use tools)",
        "asleep on a branch, feathers fluffed, head tucked"
      ],
      "status": "EW",
      "statusAuthority": "IUCN Red List",
      "statusLabel": null,
      "statusUrl": "https://dlnr.hawaii.gov/wildlife/?p=4431",
      "climate": "not a main threat",
      "quote": "Former \u02BBAlal\u0101 habitat has been destroyed and severely degraded by human settlement",
      "homeSentence": 'The \u02BBalal\u0101 is Extinct in the Wild mostly because of people and predators, not climate change; American Bird Conservancy says "Former \u02BBAlal\u0101 habitat has been destroyed and severely degraded by human settlement."',
      "kidSentence": "\u02BBAlal\u0101 are clever Hawaiian crows. People cleared much of their forest to build homes.",
      "quoteSource": "American Bird Conservancy",
      "quoteUrl": "https://abcbirds.org/birds/alala/",
      "learnMore": "The \u02BBalal\u0101 is a clever, noisy Hawaiian crow; its name means 'to cry out loud'. It once lived in \u02BB\u014Dhi\u02BBa and koa forests on Hawai\u02BBi Island and helped plant forests by spreading seeds. Forests were cleared, and cats, rats, mongooses and hawks preyed on it; climate change was not the main cause. The last wild \u02BBalal\u0101 disappeared in 2002. Good news: in late 2024, five young \u02BBalal\u0101 were released on Maui.",
      "indigenous": "In Hawaiian culture, \u02BBalal\u0101 are regarded as \u02BBaum\u0101kua (family guardians), their cry warned people away from certain places, and they appear in the Kumulipo, the Native Hawaiian creation chant.",
      "indigenousUrl": "https://www.fws.gov/project/alala-project",
      "range": "Formerly western and southeastern Hawai\u02BBi Island; now Keauhou and Maui Bird Conservation Centers, plus a small release on Maui",
      "habitat": "Formerly \u02BB\u014Dhi\u02BBa-koa forests; release site on Haleakal\u0101's slopes, Maui",
      "photos": [
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/9c/Corvus_hawaiiensis_FWS.jpg/960px-Corvus_hawaiiensis_FWS.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/9/9c/Corvus_hawaiiensis_FWS.jpg/960px-Corvus_hawaiiensis_FWS.jpg",
          "title": "Photo of an \u02BBalal\u0101 (Hawaiian crow)",
          "author": "U.S. Fish and Wildlife Service",
          "credit": "Photo: U.S. Fish and Wildlife Service, Wikimedia Commons",
          "license": "Public domain",
          "licenseUrl": "https://creativecommons.org/publicdomain/mark/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Corvus_hawaiiensis_FWS.jpg"
        },
        {
          "src": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/5b/Hawaiian_Crow_-_DPLA_-_f9167ae019c7b03468dd1ec4a2a62375.jpg/960px-Hawaiian_Crow_-_DPLA_-_f9167ae019c7b03468dd1ec4a2a62375.jpg",
          "url": "https://upload.wikimedia.org/wikipedia/commons/thumb/5/5b/Hawaiian_Crow_-_DPLA_-_f9167ae019c7b03468dd1ec4a2a62375.jpg/960px-Hawaiian_Crow_-_DPLA_-_f9167ae019c7b03468dd1ec4a2a62375.jpg",
          "title": "Photo of an \u02BBalal\u0101 (Hawaiian crow)",
          "author": "U.S. Fish and Wildlife Service",
          "credit": "Photo: U.S. Fish and Wildlife Service, Wikimedia Commons",
          "license": "Public domain",
          "licenseUrl": "https://creativecommons.org/publicdomain/mark/1.0/",
          "page": "https://commons.wikimedia.org/wiki/File:Hawaiian_Crow_-_DPLA_-_f9167ae019c7b03468dd1ec4a2a62375.jpg"
        }
      ],
      "sources": [
        {
          "title": "\u02BBAlal\u0101 species page",
          "organisation": "Hawai\u02BBi DLNR Division of Forestry and Wildlife",
          "url": "https://dlnr.hawaii.gov/wildlife/?p=4431"
        },
        {
          "title": "\u02BBAlal\u0101 (Hawaiian Crow)",
          "organisation": "American Bird Conservancy",
          "url": "https://abcbirds.org/birds/alala/"
        },
        {
          "title": "\u02BBAlal\u0101 at a glance",
          "organisation": "American Bird Conservancy",
          "url": "https://abcbirds.org/?p=35967"
        },
        {
          "title": "The \u02BBAlal\u0101 Project",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://www.fws.gov/project/alala-project"
        },
        {
          "title": "\u02BBAlal\u0101 species profile",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://fws.gov/species/alala-corvus-hawaiiensis"
        },
        {
          "title": "\u02BBAlal\u0101 Project (legacy page)",
          "organisation": "U.S. Fish and Wildlife Service",
          "url": "https://legacy.fws.gov/project/alala-project"
        }
      ]
    }
  ];

  // js/data/landscapes.js
  var LANDSCAPES = [
    {
      "id": "choco",
      "title": "Cloud forest, Ecuador",
      "place": "Choc\xF3-Andean cloud forest of northwestern Ecuador",
      "spots": [
        {
          "name": "a mossy tree covered in bromeliads",
          "x": 0.125
        },
        {
          "name": "a clear rocky stream with a small waterfall",
          "x": 0.375
        },
        {
          "name": "big broad leaves hanging over the water",
          "x": 0.625
        },
        {
          "name": "a fern-covered boulder",
          "x": 0.875
        }
      ],
      "detail": "soft mist between the trees",
      "animals": [
        "glass-manduriacu",
        "glass-balionotus",
        "glass-nouns",
        "glass-mashpi"
      ]
    },
    {
      "id": "escudo",
      "title": "Mangrove island, Panama",
      "place": "red mangrove forest on a small Caribbean island of Panama",
      "spots": [
        {
          "name": "a red mangrove tree standing on arching roots",
          "x": 0.125
        },
        {
          "name": "shallow turquoise lagoon water",
          "x": 0.375
        },
        {
          "name": "a sandy patch with driftwood",
          "x": 0.625
        },
        {
          "name": "a second clump of mangroves",
          "x": 0.875
        }
      ],
      "detail": "calm sea on the horizon",
      "animals": [
        "sloth-pygmy"
      ]
    },
    {
      "id": "atlantic",
      "title": "Atlantic Forest, Brazil",
      "place": "Atlantic Forest of Brazil",
      "spots": [
        {
          "name": "a tall cecropia tree with big hand-shaped leaves",
          "x": 0.125
        },
        {
          "name": "a thick branch draped with lianas",
          "x": 0.375
        },
        {
          "name": "a tree trunk covered in bromeliads",
          "x": 0.625
        },
        {
          "name": "a slender palm tree",
          "x": 0.875
        }
      ],
      "detail": "layers of green forested hills",
      "animals": [
        "sloth-maned",
        "sloth-southern-maned"
      ]
    },
    {
      "id": "eucalypt",
      "title": "Gum tree forest, Australia",
      "place": "eucalypt forest of eastern Australia",
      "spots": [
        {
          "name": "a tall flowering eucalyptus (gum) tree",
          "x": 0.125
        },
        {
          "name": "a small creek",
          "x": 0.375
        },
        {
          "name": "a banksia shrub with cone-shaped flowers",
          "x": 0.625
        },
        {
          "name": "a paperbark tree with a wide fork",
          "x": 0.875
        }
      ],
      "detail": "dry grass and pale blue-green leaves",
      "animals": [
        "koala-nsw",
        "koala-qld",
        "koala-vic",
        "koala-joey",
        "bat-flyingfox"
      ]
    },
    {
      "id": "sichuan",
      "title": "Bamboo mountains, Sichuan, China",
      "place": "mountain bamboo forest of Sichuan, China",
      "spots": [
        {
          "name": "a dense bamboo grove",
          "x": 0.125
        },
        {
          "name": "a fallen mossy log",
          "x": 0.375
        },
        {
          "name": "a tree stump with shrubs",
          "x": 0.625
        },
        {
          "name": "a tall conifer tree",
          "x": 0.875
        }
      ],
      "detail": "misty mountains behind",
      "animals": [
        "panda-giant",
        "panda-chinese-red"
      ]
    },
    {
      "id": "qinling",
      "title": "Qinling Mountains, China",
      "place": "bamboo forest of the Qinling Mountains, China",
      "spots": [
        {
          "name": "a bamboo thicket",
          "x": 0.125
        },
        {
          "name": "a mountain stream with rocks",
          "x": 0.375
        },
        {
          "name": "a rocky outcrop on a steep ridge",
          "x": 0.625
        },
        {
          "name": "a broadleaf tree with fall colors",
          "x": 0.875
        }
      ],
      "detail": "forested ridges behind",
      "animals": [
        "panda-qinling"
      ]
    },
    {
      "id": "himalaya",
      "title": "Himalayan forest",
      "place": "eastern Himalayan mountain forest",
      "spots": [
        {
          "name": "an old mossy tree with a hollow",
          "x": 0.125
        },
        {
          "name": "a rhododendron bush with red flowers",
          "x": 0.375
        },
        {
          "name": "a rock ledge",
          "x": 0.625
        },
        {
          "name": "a clump of bamboo",
          "x": 0.875
        }
      ],
      "detail": "snowy peaks far away",
      "animals": [
        "panda-red"
      ]
    },
    {
      "id": "patagonia",
      "title": "Patagonian steppe, Argentina",
      "place": "Patagonian steppe of Argentina",
      "spots": [
        {
          "name": "a thorny bush",
          "x": 0.125
        },
        {
          "name": "a burrow entrance in sandy ground",
          "x": 0.375
        },
        {
          "name": "a clump of golden grasses",
          "x": 0.625
        },
        {
          "name": "a low rocky outcrop",
          "x": 0.875
        }
      ],
      "detail": "a very wide open plain",
      "animals": [
        "capy-mara"
      ]
    },
    {
      "id": "moleques",
      "title": "Moleques do Sul island, Brazil",
      "place": "a small grassy island off southern Brazil",
      "spots": [
        {
          "name": "a rounded granite boulder",
          "x": 0.125
        },
        {
          "name": "grass tussocks with little tunnels",
          "x": 0.375
        },
        {
          "name": "a low coastal shrub",
          "x": 0.625
        },
        {
          "name": "a rocky shore",
          "x": 0.875
        }
      ],
      "detail": "the sea all around",
      "animals": [
        "capy-guineapig"
      ]
    },
    {
      "id": "caribbean",
      "title": "Rainforest foothills, Costa Rica and Panama",
      "place": "Caribbean rainforest foothills of Costa Rica and Panama",
      "spots": [
        {
          "name": "a heliconia plant with huge leaves",
          "x": 0.125
        },
        {
          "name": "a small forest stream",
          "x": 0.375
        },
        {
          "name": "a fig tree with small figs",
          "x": 0.625
        },
        {
          "name": "a rainforest tree with big buttress roots",
          "x": 0.875
        }
      ],
      "detail": "tall green canopy",
      "animals": [
        "bat-white",
        "lemurleaf"
      ]
    },
    {
      "id": "thai",
      "title": "Tropical forest, Thailand",
      "place": "tropical forest of Thailand",
      "spots": [
        {
          "name": "a bamboo thicket",
          "x": 0.125
        },
        {
          "name": "the edge of a slow river",
          "x": 0.375
        },
        {
          "name": "a banana plant with big leaves, one dry and curled",
          "x": 0.625
        },
        {
          "name": "a mound of dry leaves",
          "x": 0.875
        }
      ],
      "detail": "tall forest behind",
      "animals": [
        "bat-painted",
        "snake-kingcobra"
      ]
    },
    {
      "id": "wettropics",
      "title": "Wet Tropics rainforest, Australia",
      "place": "Wet Tropics rainforest of far north Queensland, Australia",
      "spots": [
        {
          "name": "a big rainforest fig tree",
          "x": 0.125
        },
        {
          "name": "a creek",
          "x": 0.375
        },
        {
          "name": "a fan palm",
          "x": 0.625
        },
        {
          "name": "a paperbark tree",
          "x": 0.875
        }
      ],
      "detail": "green mountains behind",
      "animals": [
        "bat-spectacled"
      ]
    },
    {
      "id": "antigua",
      "title": "Rocky islets, Antigua",
      "place": "a tiny rocky islet off Antigua in the Caribbean",
      "spots": [
        {
          "name": "a sea-grape shrub with round leaves",
          "x": 0.125
        },
        {
          "name": "a white sand beach",
          "x": 0.375
        },
        {
          "name": "pale limestone rocks",
          "x": 0.625
        },
        {
          "name": "low dry shrubs",
          "x": 0.875
        }
      ],
      "detail": "turquoise sea all around",
      "animals": [
        "snake-racer"
      ]
    },
    {
      "id": "roundisland",
      "title": "Round Island, Mauritius",
      "place": "Round Island, Mauritius",
      "spots": [
        {
          "name": "a fan-leaved palm",
          "x": 0.125
        },
        {
          "name": "a bare slab of volcanic rock",
          "x": 0.375
        },
        {
          "name": "a screw-pine tree standing on stilt roots",
          "x": 0.625
        },
        {
          "name": "tussock grass",
          "x": 0.875
        }
      ],
      "detail": "the ocean behind",
      "animals": [
        "snake-roundisland"
      ]
    },
    {
      "id": "sfpeninsula",
      "title": "Coastal ponds, San Francisco Peninsula",
      "place": "coastal ponds and marshes of the San Francisco Peninsula",
      "spots": [
        {
          "name": "tall cattail reeds",
          "x": 0.125
        },
        {
          "name": "a freshwater pond",
          "x": 0.375
        },
        {
          "name": "a grassy hill slope with shrubs",
          "x": 0.625
        },
        {
          "name": "coastal bluff rocks",
          "x": 0.875
        }
      ],
      "detail": "the ocean with a band of fog",
      "animals": [
        "snake-sfgarter"
      ]
    },
    {
      "id": "panama",
      "title": "Cloud forest stream, Panama",
      "place": "mountain stream in the cloud forest of central Panama",
      "spots": [
        {
          "name": "a mossy tree",
          "x": 0.125
        },
        {
          "name": "a fast clear stream",
          "x": 0.375
        },
        {
          "name": "mossy boulders at the water's edge",
          "x": 0.625
        },
        {
          "name": "a bank of ferns",
          "x": 0.875
        }
      ],
      "detail": "cloud forest mist",
      "animals": [
        "golden",
        "harlequin"
      ]
    },
    {
      "id": "costarica",
      "title": "Mountain valley, Costa Rica",
      "place": "a mountain valley with coffee farms in central Costa Rica",
      "spots": [
        {
          "name": "coffee bushes with red berries",
          "x": 0.125
        },
        {
          "name": "a stream with a flat rock",
          "x": 0.375
        },
        {
          "name": "a strip of riverside trees",
          "x": 0.625
        },
        {
          "name": "a leafy shrub on a ridge",
          "x": 0.875
        }
      ],
      "detail": "mountain ridges behind",
      "animals": [
        "bluesided"
      ]
    },
    {
      "id": "golfodulce",
      "title": "Golfo Dulce rainforest, Costa Rica",
      "place": "Pacific rainforest of Golfo Dulce, southern Costa Rica",
      "spots": [
        {
          "name": "a tree with buttress roots",
          "x": 0.125
        },
        {
          "name": "a leaf-covered forest floor with a tiny stream",
          "x": 0.375
        },
        {
          "name": "a palm",
          "x": 0.625
        },
        {
          "name": "a heliconia plant with red flowers",
          "x": 0.875
        }
      ],
      "detail": "a blue bay in the distance",
      "animals": [
        "golfodulcean"
      ]
    },
    {
      "id": "palmyra",
      "title": "Palmyra Atoll, Pacific Ocean",
      "place": "tropical forest on Palmyra Atoll in the Pacific, where sihek were set free in 2024",
      "spots": [
        {
          "name": "coconut palms",
          "x": 0.125
        },
        {
          "name": "a big broad-leaved forest tree",
          "x": 0.375
        },
        {
          "name": "a lagoon beach",
          "x": 0.625
        },
        {
          "name": "a bank of ferns",
          "x": 0.875
        }
      ],
      "detail": "a calm lagoon",
      "animals": [
        "sihek"
      ]
    },
    {
      "id": "hawaii",
      "title": "\u02BB\u014Chi\u02BBa and koa forest, Hawai\u02BBi",
      "place": "\u02BB\u014Dhi\u02BBa and koa forest of Hawai\u02BBi, where \u02BBalal\u0101 once lived",
      "spots": [
        {
          "name": "an \u02BB\u014Dhi\u02BBa tree with red pom-pom flowers",
          "x": 0.125
        },
        {
          "name": "a koa tree with sickle-shaped leaves",
          "x": 0.375
        },
        {
          "name": "a tree fern",
          "x": 0.625
        },
        {
          "name": "a fallen mossy log",
          "x": 0.875
        }
      ],
      "detail": "misty green slopes",
      "animals": [
        "alala"
      ]
    }
  ];

  // js/animals.js
  var PERM = [0, 7, 13, 3, 16, 10, 5, 18, 1, 12, 8, 15, 2, 19, 6, 11, 4, 17, 9, 14];
  function rng(seed) {
    let a = seed >>> 0;
    return function() {
      a = a + 1831565813 >>> 0;
      let t = a;
      t = Math.imul(t ^ t >>> 15, t | 1);
      t ^= t + Math.imul(t ^ t >>> 7, t | 61);
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  var animalById = (id) => ANIMALS.find((a) => a.id === id) || null;
  function landscapeForDay(day) {
    const n = LANDSCAPES.length, i = PERM[(day % PERM.length + PERM.length) % PERM.length];
    return LANDSCAPES[i % n];
  }
  function animalsForDay(day) {
    const land = landscapeForDay(day), members = land.animals.map(animalById).filter(Boolean), m = members.length;
    if (!m) return [];
    const count = Math.min(m, 1 + Math.floor(rng(day + 4242)() * 3));
    const start = Math.floor(day / 20) % m;
    const out = [];
    for (let i = 0; i < count; i++) out.push(members[(start + i) % m]);
    return out;
  }
  function dayPlan(day) {
    return { day, landscape: landscapeForDay(day), animals: animalsForDay(day) };
  }
  function restCell(mood) {
    if (mood === "sunny" || mood === "hot") return 6;
    if (mood === "rainy" || mood === "stormy") return 7;
    if (mood === "snowy" || mood === "cold") return 8;
    if (mood === "clearNight") return 9;
    return 0;
  }
  var RESTING_WORDS = { 0: "resting", 6: "resting in a tiny sun hat", 7: "resting under a leaf umbrella", 8: "resting in a small scarf and bobble hat", 9: "resting in a nightcap" };
  var landImage = (land) => `${typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/"}land-${land.id}.webp`;

  // js/artstyles.js
  var ART_STYLES = [
    { id: "storybook", name: "Storybook", about: "Soft, smooth picture-book shapes.", fps: 33, pic: "", canvas: "", boil: 0, paper: 0 },
    {
      id: "watercolor",
      name: "Watercolor",
      about: "Washes of paint on rough paper.",
      fps: 12,
      pic: "url(#wf-wash) saturate(.86) brightness(1.07) contrast(.94)",
      canvas: (n) => `url(#wf-wet${n}) saturate(.88) brightness(1.04)`,
      boil: 3,
      boilEvery: 5,
      paper: 0.55
    },
    {
      id: "paper",
      name: "Paper cut-outs",
      about: "Cut paper shapes, moved by hand.",
      fps: 12,
      pic: "url(#wf-flat) contrast(1.04)",
      canvas: () => "drop-shadow(1.5px 3px 1.2px rgba(30,20,10,.42))",
      boil: 0,
      paper: 0.7
    },
    {
      id: "clay",
      name: "Claymation",
      about: "Soft clay models, one pose at a time.",
      fps: 12,
      pic: "saturate(1.16) contrast(1.03) blur(.5px)",
      canvas: (n) => `url(#wf-clay${n}) saturate(1.12) drop-shadow(0 3px 2.5px rgba(20,12,6,.38))`,
      boil: 3,
      boilEvery: 1,
      paper: 0
    },
    {
      id: "crayon",
      name: "Crayon",
      about: "Drawn with wax crayons.",
      fps: 8,
      pic: "url(#wf-wax) saturate(1.08)",
      canvas: (n) => `url(#wf-crayon${n}) saturate(1.08)`,
      boil: 3,
      boilEvery: 1,
      paper: 0.6
    },
    {
      id: "photo",
      name: "Lifelike",
      about: "Lifelike pictures of each animal and its home, made for this app.",
      fps: 60,
      pic: "",
      canvas: () => "drop-shadow(0 1px 1.5px rgba(0,0,0,.2))",
      boil: 0,
      paper: 0,
      set: "photo"
    },
    {
      id: "ink",
      name: "Ink wash",
      about: "Brush and ink on paper.",
      fps: 12,
      pic: "url(#wf-wash) grayscale(1) sepia(.22) contrast(1.18) brightness(1.1)",
      canvas: (n) => `url(#wf-wet${n}) grayscale(1) sepia(.18) contrast(1.2)`,
      boil: 3,
      boilEvery: 6,
      paper: 0.6
    },
    {
      id: "shadow",
      name: "Shadow puppets",
      about: "Dark shapes against a glowing screen.",
      fps: 12,
      pic: "sepia(.85) saturate(1.7) brightness(1.18) contrast(.9) blur(1.4px)",
      canvas: () => "brightness(0) opacity(.9) blur(.3px)",
      boil: 0,
      paper: 0.35
    }
  ];
  var artStyle = (id) => ART_STYLES.find((s) => s.id === (id === "nature" ? "photo" : id)) || ART_STYLES[0];
  var SVG = `<svg id="wfArtDefs" width="0" height="0" style="position:absolute" aria-hidden="true" focusable="false"><defs>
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
  var GRAIN = 'url("data:image/svg+xml;utf8,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="220" height="220"><filter id="g"><feTurbulence type="fractalNoise" baseFrequency=".9" numOctaves="2" seed="8"/><feColorMatrix type="matrix" values="0 0 0 0 .5  0 0 0 0 .44  0 0 0 0 .36  0 0 0 .55 0"/></filter><rect width="220" height="220" fill="#fbf6ea"/><rect width="220" height="220" filter="url(#g)"/></svg>`) + '")';
  var boilAt = 0;
  var boilN = 0;
  function applyArtStyle(id, { night = false } = {}) {
    const st = artStyle(id), land = document.getElementById("land"), pic = document.getElementById("landPic"), canvas = document.getElementById("critterCanvas");
    if (!land) return st;
    if (st.id !== "storybook" && !document.getElementById("wfArtDefs")) document.body.insertAdjacentHTML("beforeend", SVG);
    land.dataset.art = st.id;
    if (pic) pic.style.filter = [st.pic, night ? "brightness(.62) saturate(.8) hue-rotate(-8deg)" : ""].filter(Boolean).join(" ");
    if (canvas) canvas.style.filter = [typeof st.canvas === "function" ? st.canvas(boilN % 3) : st.canvas, night ? "brightness(.82) saturate(.9)" : ""].filter(Boolean).join(" ");
    let sheet = document.getElementById("wfPaper");
    if (!sheet && st.paper) {
      sheet = document.createElement("div");
      sheet.id = "wfPaper";
      sheet.setAttribute("aria-hidden", "true");
      land.appendChild(sheet);
    }
    if (sheet) {
      sheet.style.cssText = `position:absolute;left:0;width:100%;top:${pic ? pic.style.top || "0px" : "0px"};height:${pic ? pic.style.height || "100%" : "100%"};pointer-events:none;z-index:6;background:${GRAIN};mix-blend-mode:multiply;opacity:${night ? st.paper * 0.45 : st.paper};display:${st.paper ? "block" : "none"}`;
      const src = pic && pic.getAttribute("src");
      if (src) {
        const m = `url("${src}")`;
        sheet.style.webkitMaskImage = m;
        sheet.style.maskImage = m;
        sheet.style.webkitMaskSize = "100% 100%";
        sheet.style.maskSize = "100% 100%";
      }
    }
    return st;
  }
  function boilArtStyle(id, night) {
    const st = artStyle(id);
    if (!st.boil || typeof st.canvas !== "function") return;
    if (++boilAt < (st.boilEvery || 1)) return;
    boilAt = 0;
    boilN = (boilN + 1) % st.boil;
    const canvas = document.getElementById("critterCanvas");
    if (canvas) canvas.style.filter = [st.canvas(boilN), night ? "brightness(.82) saturate(.9)" : ""].filter(Boolean).join(" ");
  }

  // js/critters.js
  var STEP = 1 / 60;
  var TAU = Math.PI * 2;
  var RAD = Math.PI / 180;
  var clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  var lerp = (a, b, t) => a + (b - a) * t;
  var smooth = (t) => {
    t = clamp(t, 0, 1);
    return t * t * (3 - 2 * t);
  };
  var SNAP = false;
  var approach = (v, target, rate, dt) => SNAP ? target : v + (target - v) * (1 - Math.exp(-rate * dt));
  function fnv(s) {
    let h = 2166136261;
    for (const ch of String(s)) h = Math.imul(h ^ ch.codePointAt(0), 16777619) >>> 0;
    return h;
  }
  function makeRng(seed) {
    let s = seed >>> 0;
    return () => {
      s = s + 1831565813 >>> 0;
      let t = Math.imul(s ^ s >>> 15, s | 1);
      t ^= t + Math.imul(t ^ t >>> 7, t | 61);
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  function spring(o, target, stiff, damp, dt) {
    o.v += ((target - o.x) * stiff - o.v * damp) * dt;
    o.x += o.v * dt;
    return o.x;
  }
  var pictures = /* @__PURE__ */ new Map();
  var onPicture = null;
  function picture(src) {
    let p = pictures.get(src);
    if (!p) {
      p = { img: null, ok: false, failed: false };
      if (typeof Image !== "undefined") {
        const im = new Image();
        im.onload = () => {
          p.ok = true;
          if (onPicture) onPicture();
        };
        im.onerror = () => {
          p.failed = true;
          if (onPicture) onPicture();
        };
        im.src = src;
        p.img = im;
      }
      pictures.set(src, p);
    }
    return p;
  }
  var WEATHER = {
    sunny: {},
    cloudy: {},
    foggy: { slow: 0.85 },
    hot: { slow: 0.7, pant: 1 },
    rainy: { shake: 1 },
    stormy: { shake: 1, wind: 0.7, jumpy: 1 },
    windy: { wind: 1 },
    snowy: { shiver: 1, slow: 0.9 },
    cold: { shiver: 1 },
    clearNight: { sleepy: 1 }
  };
  var REST_CELL = { sunny: 6, hot: 6, rainy: 7, stormy: 7, snowy: 8, cold: 8, clearNight: 9 };
  var ACCESSORY = { 6: "hat", 7: "leaf", 8: "scarf", 9: "nightcap" };
  var PACE = { hop: 1, walk: 0.42, run: 1.25, climb: 0.2, fly: 1.5, slither: 0.5 };
  var Body = class {
    constructor(ch) {
      this.ch = ch;
      this.P = ch.rig.parts;
      this.blink = 0;
      this.top = 100;
      this.natural = 100;
      this.fit = 0.8;
    }
    part(ctx, name, px, py, alpha) {
      const r = this.P[name];
      if (!r || !this.ch.partsPic.ok) return;
      if (alpha != null) ctx.globalAlpha *= alpha;
      ctx.drawImage(this.ch.partsPic.img, r[0], r[1], r[2], r[3], -px, -py, r[2], r[3]);
    }
    // Draws a part with its pivot (px, py, in part pixels) at (x, y), turned by rot radians, optionally stretched.
    put(ctx, name, x, y, rot, px, py, sx = 1, sy = 1) {
      const r = this.P[name];
      if (!r) return;
      ctx.save();
      ctx.translate(x, y);
      if (rot) ctx.rotate(rot);
      if (sx !== 1 || sy !== 1) ctx.scale(sx, sy);
      this.part(ctx, name, px, py);
      ctx.restore();
    }
    // Draws a long part (a leg, an arm, a tail, a wing) bent smoothly through a chain of points, by cutting it into
    // thin slices and laying each along the chain. The picture's joint end goes at the first point.
    //   cap: share of the picture that lies behind the first joint (the rounded top hidden under the body)
    //   up: the picture's joint end is at its bottom (wings); across: the picture lies sideways, joint end at its right (tails)
    //   wide: width scale; px: where across the picture's width the joint sits (0..1)
    bent(ctx, name, pts, { cap = 0, up = false, across = false, wide = 1, px = 0.5, alpha = null, far = false } = {}) {
      const r = this.P[name];
      if (!r || !this.ch.partsPic.ok) return;
      const img = far && this.farPicture() || this.ch.partsPic.img, seg = [];
      let T = 0;
      for (let i = 1; i < pts.length; i++) {
        const d = Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]);
        seg.push(d);
        T += d;
      }
      if (T < 1e-3) return;
      const at = (s) => {
        let d = clamp(s, 0, 1) * T;
        for (let i = 0; i < seg.length; i++) {
          if (d <= seg[i] || i === seg.length - 1) {
            const u = seg[i] ? Math.min(1, d / seg[i]) : 0;
            return [lerp(pts[i][0], pts[i + 1][0], u), lerp(pts[i][1], pts[i + 1][1], u)];
          }
          d -= seg[i];
        }
        return pts[pts.length - 1];
      };
      const ang = (s) => {
        const a = at(s - 0.16), b = at(s + 0.16);
        return Math.atan2(b[1] - a[1], b[0] - a[0]);
      };
      const long = across ? r[2] : r[3], thick = (across ? r[3] : r[2]) * wide, capPx = long * cap, bodyPx = long - capPx, n = 12, step = T / n, sl = bodyPx / n;
      if (alpha != null) {
        ctx.save();
        ctx.globalAlpha *= alpha;
      }
      for (let i = -1; i < n; i++) {
        if (i < 0 && capPx < 0.5) continue;
        const p = at(Math.max(0, i / n)), a = ang(Math.max(0.1, (i + 0.5) / n));
        const over = i < 0 || i === n - 1 ? 1 : 1.7;
        const d0 = i < 0 ? -capPx * (T / bodyPx) : 0, len = (i < 0 ? capPx * (T / bodyPx) : step) * over, s0 = i < 0 ? 0 : capPx + sl * i, sLen = (i < 0 ? capPx : sl) * over;
        ctx.save();
        ctx.translate(p[0], p[1]);
        if (across) {
          ctx.rotate(a - Math.PI);
          ctx.drawImage(img, r[0] + r[2] - s0 - sLen, r[1], sLen, r[3], -d0 - len - 0.5, -thick * px, len + 1, thick);
        } else if (up) {
          ctx.rotate(a + Math.PI / 2);
          ctx.drawImage(img, r[0], r[1] + r[3] - s0 - sLen, r[2], sLen, -thick * px, -d0 - len - 0.5, thick, len + 1);
        } else {
          ctx.rotate(a - Math.PI / 2);
          ctx.drawImage(img, r[0], r[1] + s0, r[2], sLen, -thick * px, d0 - 0.5, thick, len + 1);
        }
        ctx.restore();
      }
      if (alpha != null) ctx.restore();
    }
    // The parts picture washed a little paler, for the legs on the far side of the body: with both pairs the same
    // dark colour (pandas, koalas) the steps could not be told apart.
    farPicture() {
      const pic = this.ch.partsPic;
      if (pic.far === void 0) {
        pic.far = null;
        try {
          const c = document.createElement("canvas");
          c.width = pic.img.naturalWidth;
          c.height = pic.img.naturalHeight;
          const g = c.getContext("2d");
          g.drawImage(pic.img, 0, 0);
          g.globalCompositeOperation = "source-atop";
          g.fillStyle = "rgba(205,215,225,0.3)";
          g.fillRect(0, 0, c.width, c.height);
          pic.far = c;
        } catch (e) {
          pic.far = null;
        }
      }
      return pic.far;
    }
    eyesShut() {
      return this.ch.asleep > 0.5 || this.blink > 0;
    }
    headAnchor() {
      return { x: 0, y: -this.top, rot: 0 };
    }
    update() {
    }
    draw() {
    }
  };
  function reach(ax, ay, bx, by, a, b, side) {
    let dx = bx - ax, dy = by - ay, d = Math.hypot(dx, dy) || 1e-6;
    const max = (a + b) * 0.998;
    if (d > max) {
      bx = ax + dx / d * max;
      by = ay + dy / d * max;
      dx = bx - ax;
      dy = by - ay;
      d = max;
    }
    const along = (a * a - b * b + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a * a - along * along));
    const px = ax + dx / d * along, py = ay + dy / d * along, ox = -dy / d * off, oy = dx / d * off;
    if (!side) side = px + ox - 0.6 * (py + oy) > px - ox - 0.6 * (py - oy) ? 1 : -1;
    return { jx: px + ox * side, jy: py + oy * side, ex: bx, ey: by };
  }
  var Stepper = class {
    constructor(rest, stride, stepTime, liftHeight) {
      Object.assign(this, { rest, stride, stepTime, liftHeight });
      this.feet = null;
    }
    home(ch, i) {
      return ch.x + ch.facing * this.rest[i] * ch.k;
    }
    plant(ch) {
      this.feet = this.rest.map((_, i) => ({ x: this.home(ch, i), lift: 0, u: 1, from: 0, to: 0 }));
    }
    update(ch, dt, free) {
      if (!this.feet || SNAP) this.plant(ch);
      const k = ch.k, moving = Math.abs(ch.vx) > ch.pace * 0.06, dir = Math.sign(ch.vx) || ch.facing, stride = this.stride * k, all = this.feet.every((o) => o.u >= 1);
      this.feet.forEach((ft, i) => {
        const home = this.home(ch, i), partner = this.feet[i ^ 1], diag = this.feet[this.feet.length - 1 - i];
        if (free) {
          ft.x = home;
          ft.lift = 0;
          ft.u = 1;
          return;
        }
        if (ft.u < 1) {
          ft.u = Math.min(1, ft.u + dt / this.stepTime);
          ft.x = lerp(ft.from, ft.to, smooth(ft.u));
          ft.lift = Math.sin(Math.PI * ft.u) * this.liftHeight;
          return;
        }
        ft.lift = 0;
        const behind = (home - ft.x) * dir, far = Math.abs(home - ft.x);
        if (moving && behind > stride * 0.5 && partner.u >= 1 && (diag.u >= 1 || diag.u > 0.45) || !moving && far > stride * 0.16 && all || far > stride * 1.4) {
          ft.from = ft.x;
          ft.to = home + (moving ? dir * stride * 0.5 + ch.vx * this.stepTime * 0.6 : 0);
          ft.u = 0;
        }
      });
    }
    // Where foot i is, in body units forward of the body.
    local(ch, i) {
      return (this.feet[i].x - ch.x) * ch.facing / ch.k;
    }
    get lift() {
      return this.feet ? this.feet.reduce((a, f) => a + f.lift, 0) / this.feet.length : 0;
    }
  };
  var QUAD_CROWN = {
    "capy-guineapig": [0.42, 0.14],
    "capy-mara": [0.45, 0.33],
    "koala-joey": [0.5, 0.12],
    "koala-nsw": [0.55, 0.14],
    "koala-qld": [0.52, 0.12],
    "koala-vic": [0.5, 0.14],
    "panda-chinese-red": [0.5, 0.18],
    "panda-giant": [0.47, 0.14],
    "panda-qinling": [0.48, 0.13],
    "panda-red": [0.5, 0.2],
    "sloth-maned": [0.62, 0.12],
    "sloth-pygmy": [0.52, 0.1],
    "sloth-southern-maned": [0.5, 0.1]
  };
  var QuadBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P = this.P, sloth = ch.rig.style === "sloth";
      this.bw = P.body[2];
      this.bh = P.body[3];
      this.L = Math.min(P.front[3], P.back[3]) * 0.8;
      this.span = this.bw * 0.5;
      this.bone = this.L * 0.56;
      this.ride = sloth ? 0.6 : 0.9;
      this.run = ch.move === "run";
      const splay = sloth ? this.L * 0.5 : 0, far = this.bw * 0.07;
      this.steps = new Stepper(
        [this.span / 2 + splay, this.span / 2 + splay + far, -this.span / 2 - splay, -this.span / 2 - splay + far],
        this.L * (this.run ? 1.15 : ch.move === "climb" ? 0.62 : 0.8),
        this.run ? 0.13 : ch.move === "climb" ? 0.4 : 0.2,
        this.L * (this.run ? 0.3 : 0.2)
      );
      this.hb = this.L * this.ride;
      this.hf = this.hb;
      this.dist = ch.rand();
      this.bob = 0;
      this.head = { x: 0, v: 0 };
      this.tail = { x: 0, v: 0 };
      this.wag = 0;
      this.ta = [0, 0, 0, 0, 0];
      this.natural = this.L * this.ride + this.bh * 0.62 + P.head[3] * 0.55;
      this.fit = sloth ? 0.66 : 0.8;
    }
    update(dt) {
      const ch = this.ch, lie = ch.asleep, moving = Math.abs(ch.vx) > ch.pace * 0.06;
      this.steps.update(ch, dt, ch.airborne);
      this.dist += Math.abs(ch.vx) * dt / (this.steps.stride * ch.k);
      const H = this.L * this.ride * (1 - 0.6 * lie), sit = smooth(Math.min(1, ch.sit * 2)) * (moving ? 0 : 1);
      this.hb = approach(this.hb, Math.max(this.bh * 0.3, H * (1 - 0.3 * sit) - (this.sinkB || 0)), 16, dt);
      const fl = this.steps.feet, give = moving && !ch.airborne ? this.L * 0.5 : 0;
      const frontLift = (fl[0].lift + fl[1].lift) / (this.steps.liftHeight || 1), backLift = (fl[2].lift + fl[3].lift) / (this.steps.liftHeight || 1);
      this.hf = approach(this.hf, Math.max(this.bh * 0.3, H - give * 0.16 * frontLift), 16, dt);
      this.hb -= 0;
      this.sinkB = give * 0.16 * backLift;
      const stepBob = this.steps.lift * 0.4 + (moving ? Math.abs(Math.sin(this.dist * TAU)) * this.L * 0.035 : 0) + (this.run && moving ? Math.abs(Math.sin(this.dist * Math.PI)) * this.L * 0.16 : 0);
      this.bob = approach(this.bob, stepBob, 22, dt);
      const sniffing = ch.sniff > 0 ? 0.55 + 0.12 * Math.sin(ch.t * 16) : 0;
      spring(this.head, (moving ? Math.sin(this.dist * TAU * 2 + 1) * 0.05 + (this.hf - this.hb) / this.span * 0.9 : 0) + ch.look * 0.3 + lie * 0.42 + ch.nod + sniffing + Math.sin(ch.t * 0.8 + ch.seedPhase) * 0.05, 90, 12, dt);
      this.wag = Math.max(0, this.wag - dt);
      spring(this.tail, 0.12 - 0.3 * clamp(Math.abs(ch.vx) / (ch.pace + 1e-6), 0, 1) + ch.wind * 0.3 + (this.wag > 0 ? Math.sin(ch.t * 14) * 0.4 : Math.sin(ch.t * 1.3 + ch.seedPhase) * 0.07) - lie * 0.3, 60, 9, dt);
      this.ta[0] = this.tail.x - 0.5;
      for (let i = 1; i < this.ta.length; i++) this.ta[i] = approach(this.ta[i], this.ta[i - 1] + 0.14, 13 - i * 2, dt);
      this.top = (this.hb + this.hf) / 2 + this.bh * 0.62 + this.P.head[3] * 0.5 * (1 - lie * 0.6);
    }
    frame() {
      const breathe = 1 + Math.sin(this.ch.t * this.ch.breathRate + this.ch.seedPhase) * 0.032 * (1 + this.ch.pant);
      return { rot: clamp(-Math.atan2(this.hf - this.hb, this.span) * 0.9, -0.38, 0.38), cy: -((this.hb + this.hf) / 2 + this.bh * 0.14) - this.bob, breathe };
    }
    at(f, lx, ly) {
      const c = Math.cos(f.rot), s = Math.sin(f.rot);
      return { x: lx * c - ly * s, y: f.cy + lx * s + ly * c };
    }
    // The top of the skull, turned and lowered exactly as the head picture is drawn, so a hat stays on while the
    // animal eats, sits, looks round or sleeps.
    headAnchor() {
      const f = this.frame(), n = this.at(f, this.bw * 0.4, -this.bh * 0.24), a = f.rot + this.head.x, hw = this.P.head[2], hh = this.P.head[3];
      const crown = this.ch.rig.crown || QUAD_CROWN[this.ch.id] || [0.48, 0.12];
      const ox = (crown[0] - 0.34) * hw, oy = (crown[1] - 0.7) * hh, c = Math.cos(a), s = Math.sin(a);
      return { x: n.x + ox * c - oy * s, y: n.y + this.ch.asleep * this.bh * 0.16 + ox * s + oy * c, rot: a };
    }
    draw(ctx) {
      const P = this.P, f = this.frame(), L = this.L, ch = this.ch, lie = ch.asleep;
      const drawLeg = (i, name) => {
        const front = i < 2, r = P[name];
        if (!r || !this.steps.feet) return;
        const hip = this.at(f, (front ? 1 : -1) * this.span / 2 + (i % 2 ? this.bw * 0.07 : 0), this.bh * 0.14);
        let fx = this.steps.local(ch, i), fy = -this.steps.feet[i].lift;
        if (ch.airborne) {
          fx = hip.x + (front ? 0.16 : -0.12) * L;
          fy = hip.y + L * 0.78;
        }
        if (lie > 0.01) {
          fx = lerp(fx, hip.x + L * (front ? 0.85 : 0.7), lie);
          fy = lerp(fy, -r[2] * 0.25, lie);
        }
        if (i === 2 && ch.scratch > 0 && !ch.airborne) {
          const a = smooth(Math.min(1, ch.scratch * 3));
          fx = lerp(fx, hip.x + L * 0.5, a);
          fy = lerp(fy, hip.y + L * (0.3 + 0.07 * Math.sin(ch.t * 26)), a);
        }
        const k = reach(hip.x, hip.y, fx, fy, this.bone, this.bone, front ? -1 : 1);
        this.bent(ctx, name, [[hip.x, hip.y], [k.jx, k.jy], [k.ex, k.ey]], { cap: 1 - L / r[3], far: i % 2 === 1 });
      };
      drawLeg(3, P.backFar ? "backFar" : "back");
      drawLeg(1, P.frontFar ? "frontFar" : "front");
      if (ch.rig.tail && P.extra) {
        const t0 = this.at(f, -this.bw * 0.4, this.bh * 0.1), seg = P.extra[2] * 0.94 / this.ta.length, pts = [[t0.x, t0.y]];
        for (const a of this.ta) {
          const p = pts[pts.length - 1];
          pts.push([p[0] - Math.cos(a + f.rot) * seg, Math.min(-P.extra[3] * 0.3, p[1] - Math.sin(a + f.rot) * seg)]);
        }
        this.bent(ctx, "extra", pts, { cap: 0.06, across: true });
      }
      ctx.save();
      ctx.translate(0, f.cy);
      ctx.rotate(f.rot);
      ctx.scale(1, f.breathe);
      this.part(ctx, "body", this.bw / 2, this.bh / 2);
      ctx.restore();
      drawLeg(2, "back");
      drawLeg(0, "front");
      const n = this.at(f, this.bw * 0.4, -this.bh * 0.24), hd = this.eyesShut() && P.headShut ? "headShut" : "head";
      this.put(ctx, hd, n.x, n.y + lie * this.bh * 0.16, f.rot + this.head.x, P.head[2] * 0.34, P.head[3] * 0.7);
    }
  };
  var FrogBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P = this.P;
      this.bw = P.body[2];
      this.bh = P.body[3];
      const m = this.m = ch.rig.limb != null ? ch.rig.limb : 0.55;
      this.lt = P.thigh[3] * 0.8 * m;
      this.ls = P.shin[3] * 0.8 * m;
      this.lf = P.foot[2] * 0.86 * m;
      this.la = P.arm[3] * 0.84 * m;
      this.footH = P.foot[3] * m;
      this.sitH = this.lt * 0.3 + this.footH * 0.7;
      this.hopper = ch.move === "hop";
      const far = this.bw * 0.06;
      this.steps = new Stepper([this.bw * 0.3, this.bw * 0.3 + far, -this.bw * 0.2, -this.bw * 0.2 + far], this.lt * 0.9, 0.17, this.footH * 0.9);
      this.sit = ch.rig.sit != null ? ch.rig.sit : 0;
      this.pitch = { x: this.sit, v: 0 };
      this.ext = 0;
      this.hip = this.sitH;
      this.fwd = 0;
      this.wasAir = false;
      this.natural = this.bh * 0.95 + this.sitH;
      this.fit = 0.66;
    }
    update(dt) {
      const ch = this.ch, air = ch.airborne;
      if (this.wasAir && !air && this.steps.feet) {
        this.steps.plant(ch);
        this.land = 1;
      }
      this.land = Math.max(0, (this.land || 0) - dt * 3.2);
      this.wasAir = air;
      this.steps.update(ch, dt, air || this.hopper && ch.launch > 0);
      const moving = Math.abs(ch.vx) > 1 && !air;
      const push = air ? 0 : ch.launch;
      this.hip = approach(this.hip, (this.sitH * (1 - 0.3 * ch.crouch) * (1 - 0.45 * Math.sin(Math.PI * Math.min(1, this.land * 1.2))) * (1 - 0.3 * ch.asleep) + (moving ? this.lt * 0.3 + this.steps.lift * 1.2 : 0)) * (1 - push) + (this.lt + this.ls) * 0.8 * push, 40, dt);
      this.fwd = approach(this.fwd, push * (this.lt + this.ls) * 0.55, 40, dt);
      this.ext = approach(this.ext, air ? ch.vy > 0 ? 1 : 0.45 : 0, air ? 22 : 30, dt);
      let pitch = this.sit + ch.asleep * 0.12;
      if (air) pitch = this.sit + clamp(-Math.atan2(ch.vy, Math.abs(ch.vx) + 1) * 0.55 + 0.2, -0.55, 0.45);
      else if (push > 0) pitch = this.sit - 0.25;
      else if (moving) pitch = this.sit - 0.06 + 0.09 * (this.steps.feet[0].lift + this.steps.feet[1].lift - (this.steps.feet[2].lift + this.steps.feet[3].lift)) / (this.footH * 0.9);
      if (ch.crouch > 0) pitch += 0.12 * ch.crouch;
      spring(this.pitch, pitch + ch.nod * 0.5, 120, 14, dt);
      this.top = this.hip + this.bh;
    }
    frame() {
      const rot = this.pitch.x, hipL = { x: -this.bw * 0.3, y: this.bh * 0.3 }, c = Math.cos(rot), s = Math.sin(rot);
      return { rot, cx: -(hipL.x * c - hipL.y * s) - this.bw * 0.2 + this.fwd, cy: -this.hip - (hipL.x * s + hipL.y * c) };
    }
    at(f, lx, ly) {
      const c = Math.cos(f.rot), s = Math.sin(f.rot);
      return { x: f.cx + lx * c - ly * s, y: f.cy + lx * s + ly * c };
    }
    headAnchor() {
      const f = this.frame(), p = this.at(f, this.bw * 0.3, -this.bh * 0.5);
      return { x: p.x, y: p.y, rot: f.rot * 0.6 };
    }
    // One straight part stretched between two points (a thigh, a shin).
    bone(ctx, name, a, b, base) {
      const r = this.P[name] || this.P[base], m = this.m, len = Math.hypot(b[0] - a[0], b[1] - a[1]);
      ctx.save();
      ctx.translate(a[0], a[1]);
      ctx.rotate(Math.atan2(b[1] - a[1], b[0] - a[0]) - Math.PI / 2);
      ctx.scale(m, len / (r[3] * 0.8));
      this.part(ctx, this.P[name] ? name : base, r[2] / 2, r[3] * 0.1);
      ctx.restore();
    }
    draw(ctx) {
      const P = this.P, f = this.frame(), ch = this.ch, air = ch.airborne, m = this.m, reachLen = this.lt + this.ls;
      const leg = (i, sfx) => {
        const hip = this.at(f, -this.bw * 0.3, this.bh * 0.3);
        if (i === 3) {
          hip.x += this.bw * 0.06;
          hip.y -= this.bh * 0.03;
        }
        let ax, ay, footRot = 0;
        if (air) {
          ax = hip.x - reachLen * (0.25 + 0.7 * this.ext);
          ay = hip.y + reachLen * (0.55 - 0.3 * this.ext);
          footRot = lerp(0.6, 2.5, this.ext);
        } else {
          ax = this.steps.local(ch, i);
          ay = -this.footH * 0.5 - this.steps.feet[i].lift;
          footRot = 0.7 * this.steps.feet[i].lift / (this.footH * 0.9);
        }
        if (i === 3 && ch.stretch > 0 && !air) {
          const a = Math.sin(Math.PI * Math.min(1, ch.stretch / 0.9));
          ax -= reachLen * 0.7 * a;
          ay = Math.min(ay, -this.footH * 0.5);
        }
        const k = reach(hip.x, hip.y, ax, ay, this.lt, this.ls, 0);
        this.put(ctx, P["foot" + sfx] ? "foot" + sfx : "foot", k.ex, k.ey, footRot, P.foot[2] * 0.07, P.foot[3] * 0.5, m, m);
        this.bone(ctx, "shin" + sfx, [k.jx, k.jy], [k.ex, k.ey], "shin");
        this.bone(ctx, "thigh" + sfx, [hip.x, hip.y], [k.jx, k.jy], "thigh");
      };
      const arm = (i, sfx) => {
        const sh = this.at(f, this.bw * 0.2, this.bh * 0.22);
        if (i === 1) sh.x += this.bw * 0.07;
        let hx, hy;
        if (air) {
          hx = sh.x + this.la * (ch.vy > 0 ? -0.25 : 0.7);
          hy = sh.y + this.la * (ch.vy > 0 ? 0.8 : 0.65);
        } else {
          hx = this.steps.local(ch, i);
          hy = -this.footH * 0.25 - this.steps.feet[i].lift;
        }
        if (i === 0 && ch.reachT > 0 && !air) {
          const a = Math.sin(Math.PI * Math.min(1, ch.reachT / 0.8));
          hx += this.la * 0.5 * a;
          hy -= this.la * 0.7 * a;
        }
        const k = reach(sh.x, sh.y, hx, hy, this.la * 0.52, this.la * 0.52, 1);
        this.bent(ctx, P["arm" + sfx] ? "arm" + sfx : "arm", [[sh.x, sh.y], [k.jx, k.jy], [k.ex, k.ey]], { cap: 0.08, wide: m });
      };
      if (!this.steps.feet) return;
      leg(3, "Far");
      arm(1, "Far");
      const breathe = 1 + Math.sin(ch.t * 9 + ch.seedPhase) * (0.022 + 0.035 * Math.min(1, ch.gulp)) * (air ? 0 : 1);
      ctx.save();
      ctx.translate(f.cx, f.cy);
      ctx.rotate(f.rot);
      ctx.scale(1, breathe * (1 - 0.08 * ch.asleep));
      this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
      ctx.restore();
      arm(0, "");
      leg(2, "");
    }
  };
  var CROWN = { sihek: [0.4, 0.07], alala: [0.66, 0.08] };
  var FlyerBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P = this.P;
      this.bat = ch.rig.plan === "bat";
      this.bw = P.body[2];
      this.bh = P.body[3];
      this.ws = P.wing[3];
      this.wingScale = ch.rig.wingScale || Math.min(ch.rig.plan === "bat" ? 1.4 : 0.98, 1.25 * this.bw / this.ws);
      this.flap = ch.rand() * TAU;
      this.open = 0;
      this.pitch = { x: 0, v: 0 };
      this.tail = { x: 0, v: 0 };
      this.sway = { x: 0, v: 0 };
      this.legL = P.leg ? P.leg[3] * 0.85 : this.bh * 0.5;
      this.natural = this.bat ? this.bw * 1.05 + this.legL * 0.6 : this.bh + this.legL;
      this.fit = this.bat ? 0.78 : 0.62;
      this.perch = this.bat ? 1 : 0;
      this.gear = 1;
      this.reach = 0;
      this.crown = ch.rig.crown || CROWN[ch.id] || [0.6, 0.06];
    }
    update(dt) {
      const ch = this.ch, flying = ch.airborne;
      const stretchOpen = ch.wingStretch > 0 ? (this.bat ? 0.28 : 0.85) * Math.sin(Math.PI * Math.min(1, ch.wingStretch / 0.9)) : 0;
      this.open = approach(this.open, flying ? 1 : stretchOpen, flying ? 14 : 9, dt);
      const effort = flying ? clamp(0.55 + ch.vy / (ch.pace * 0.8) + Math.abs(ch.ax) * 0.4, 0.25, 1.3) : 0;
      this.effort = approach(this.effort || 0, effort, 6, dt);
      this.flap += dt * TAU * (this.bat ? 5.2 : 4.4) * (0.45 + 0.55 * this.effort) * ch.tempo;
      const pitch = flying ? clamp(-ch.vy / (Math.abs(ch.vx) + ch.pace * 0.6), -0.6, 0.6) * 0.6 : 0;
      const peck = ch.peck > 0 ? 0.55 * Math.abs(Math.sin(ch.peck * 7)) : 0;
      spring(this.pitch, pitch + ch.nod * 0.4 + peck + (flying ? 0 : ch.look * 0.12), 70, 11, dt);
      spring(this.tail, flying ? -this.pitch.x * 0.6 + Math.sin(this.flap - 1) * 0.16 : Math.sin(ch.t * 2.1 + ch.seedPhase) * 0.08 + ch.wind * 0.2, 60, 9, dt);
      spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
      const hang = this.bat ? 1 - this.open : 0;
      this.hang = hang;
      const down = !flying || ch.landing;
      this.gear = approach(this.gear, down ? 1 : 0, down ? 12 : 5, dt);
      this.reach = approach(this.reach, flying && down ? 1 : 0, 10, dt);
      this.stand = this.legL * this.gear * (1 - 0.3 * ch.asleep);
      this.top = this.bat ? this.bh : this.stand + this.bh;
    }
    // The top of the head, turned with the body, so a hat sits on the head and nods with it.
    headAnchor() {
      if (this.bat) return null;
      const lx = (this.crown[0] - 0.5) * this.bw, ly = (this.crown[1] - 0.5) * this.bh, c = Math.cos(this.pitch.x), s = Math.sin(this.pitch.x);
      const bob = this.ch.airborne ? Math.sin(this.flap) * this.bh * 0.07 : 0;
      return { x: lx * c - ly * s, y: -(this.stand + this.bh * 0.5) + bob + lx * s + ly * c, rot: this.pitch.x };
    }
    draw(ctx) {
      const P = this.P, ch = this.ch, o = this.open, bat = this.bat;
      const wing = (far) => {
        const name = far && P.wingFar ? "wingFar" : "wing", ph = this.flap + (far ? 0.4 : 0), len = P.wing[3] * this.wingScale * 0.94 * (ch.airborne ? 1 : 0.35 + 0.65 * o);
        const dir = (a) => [-Math.sin(a) * 0.65, -Math.cos(a)];
        const air = ch.airborne, inner = air ? 0.95 + 0.8 * Math.sin(ph) : 0.75, outer = air ? 1 + 0.95 * Math.sin(ph - 0.75) : 1.15;
        const sx = far ? this.bw * 0.1 : 0, sy = far ? -this.bh * 0.04 : 0, d1 = dir(inner), d2 = dir(outer);
        const w = [sx + d1[0] * len * 0.45, sy + d1[1] * len * 0.45], t = [w[0] + d2[0] * len * 0.55, w[1] + d2[1] * len * 0.55];
        this.bent(ctx, name, [[sx, sy], w, t], { cap: 0.04, up: true, wide: this.wingScale * (far ? 0.92 : 1), px: 0.8, alpha: Math.min(1, o * 3) });
      };
      if (bat) {
        const twigY = -ch.hangHeight / ch.k, hang = this.hang, rot = lerp(this.pitch.x, Math.PI / 2 + this.sway.x, hang);
        const cy2 = lerp(-ch.y / ch.k, twigY + this.legL * 0.7 + this.bw * 0.5, hang) + (ch.airborne ? Math.sin(this.flap) * this.bh * 0.08 * (1 - hang) : 0);
        if (hang > 0.02 && P.extra && !ch.roost) {
          ctx.save();
          ctx.globalAlpha *= clamp(hang * 1.5, 0, 1);
          this.part(ctx, "extra", -(-P.extra[2] / 2), -(twigY - P.extra[3] * 0.5));
          ctx.restore();
        }
        if (hang > 0.5 && P.leg) this.put(ctx, "leg", this.sway.x * this.legL * 0.3, twigY + (P.extra ? P.extra[3] * 0.1 : 0), this.sway.x, P.leg[2] / 2, P.leg[3] * 0.1);
        ctx.save();
        ctx.translate(Math.sin(this.sway.x) * this.bw * 0.4 * hang, cy2);
        ctx.rotate(rot);
        if (o > 0.05) {
          ctx.save();
          ctx.translate(this.bw * 0.08, -this.bh * 0.12);
          wing(true);
          ctx.restore();
        }
        this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
        if (o > 0.05) {
          ctx.save();
          ctx.translate(this.bw * 0.08, -this.bh * 0.12);
          wing(false);
          ctx.restore();
        }
        if (o < 0.95 && P.wingFold) {
          ctx.save();
          ctx.translate(this.bw * 0.06, 0);
          ctx.rotate(-Math.PI / 2 - 0.05);
          ctx.scale(0.9 + 0.1 * ch.asleep, 0.9);
          this.part(ctx, "wingFold", P.wingFold[2] / 2, P.wingFold[3] * 0.1, 1 - o);
          ctx.restore();
        }
        ctx.restore();
        return;
      }
      const stand = this.stand, g = this.gear, cy = -(stand + this.bh * 0.5) + (ch.airborne ? Math.sin(this.flap) * this.bh * 0.07 : 0);
      const pc = Math.cos(this.pitch.x), ps = Math.sin(this.pitch.x), hipY = this.bh * 0.3;
      if (P.leg && g > 0.1) for (const dx of [0.06, -0.04]) this.put(ctx, dx > 0 && P.legFar ? "legFar" : "leg", this.bw * dx * pc - hipY * ps, cy + this.bw * dx * ps + hipY * pc, -0.3 * this.reach, P.leg[2] / 2, P.leg[3] - this.legL - this.bh * 0.2, 1, g);
      ctx.save();
      ctx.translate(0, cy);
      ctx.rotate(this.pitch.x);
      const fluff = 1 + 0.05 * ch.asleep + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.015;
      if (P.tail) this.put(ctx, "tail", -this.bw * 0.4, this.bh * 0.02, this.tail.x - 0.1, P.tail[2] * 0.95, P.tail[3] * 0.5);
      if (o > 0.05 && ch.airborne) {
        ctx.save();
        ctx.translate(this.bw * 0.04, -this.bh * 0.1);
        wing(true);
        ctx.restore();
      }
      ctx.save();
      ctx.scale(fluff, fluff);
      this.part(ctx, this.eyesShut() && P.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
      ctx.restore();
      if (o > 0.05) {
        ctx.save();
        ctx.translate(this.bw * 0.04, -this.bh * 0.1);
        wing(false);
        ctx.restore();
      }
      if (o < 0.95 && P.wingFold) {
        ctx.save();
        ctx.translate(this.bw * 0.05, -this.bh * 0.08);
        ctx.rotate(0.35);
        ctx.scale(0.8, 0.8);
        this.part(ctx, "wingFold", P.wingFold[2] * 0.78, P.wingFold[3] * 0.1, clamp(1 - o * 2.5, 0, 1));
        ctx.restore();
      }
      ctx.restore();
    }
  };
  var SnakeBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P = this.P;
      this.n = 30;
      this.th = P.strip[3];
      this.len = this.th * 11;
      this.seg = this.len / this.n;
      this.pts = [];
      this.wave = ch.rand() * TAU;
      this.tongue = 0;
      this.lift = { x: 0, v: 0 };
      this.natural = this.len;
      this.fit = 1.75;
      this.top = this.th * 1.6;
      this.dir = 1;
      this.lambda = this.th * 5.5;
      this.swing = 0.45;
      this.hood = P.head[3] > P.head[2];
      for (let i = 0; i <= this.n; i++) this.pts.push({ x: -i * this.seg * 0.92, y: 0 });
    }
    update(dt) {
      const ch = this.ch, k = ch.k, v = ch.vx / k, speed = Math.abs(v);
      this.wave += speed * dt * TAU / this.lambda + (ch.ripple > 0 ? dt * 2.2 : 0);
      this.swing = approach(this.swing, clamp(speed / (ch.pace / k * 0.4 + 1e-6), 0.45, 1), 3, dt);
      this.follow();
      for (let i = 0; i <= this.n; i++) {
        const env = Math.min(1, 0.25 + i / 7) * (1 - 0.35 * Math.pow(i / this.n, 2));
        this.pts[i].x = this.behind(i * this.seg * 0.92);
        const amp = this.th * 1.7 * env * this.swing;
        this.pts[i].y = (Math.sin(this.wave - i * this.seg * TAU / this.lambda) - 1) * amp;
      }
      for (let i = 0; i <= this.n; i++) {
        let back = 0, count = 0;
        for (let j = Math.max(0, i - 3); j <= Math.min(this.n - 1, i + 3); j++) {
          back += this.pts[j + 1].x > this.pts[j].x + 1e-6 ? 1 : 0;
          count++;
        }
        this.pts[i].fold = approach(this.pts[i].fold || 0, count ? back / count : 0, 9, dt);
      }
      spring(this.lift, (speed < 1 ? 0.45 : 0.04) * (1 - ch.asleep) + ch.nod, 40, 9, dt);
      this.tongue -= dt;
      if (this.tongue < -2.5 - ch.rand() * 3 && !ch.asleep) this.tongue = 0.35;
    }
    // The body lies where the head has been: a record of the head's path along the ground, so a snake that turns
    // round doubles back past its own body instead of flipping over in one go.
    follow() {
      const ch = this.ch, x = ch.x, need = this.len * ch.k * 1.15;
      if (!this.trail || this.trailK !== ch.k || Math.abs(x - this.lastX) > ch.size * 0.6) {
        this.trail = [{ s: 0, x }];
        this.cum = 0;
        this.trailK = ch.k;
        this.back = -ch.facing;
      }
      const moved = Math.abs(x - this.lastX);
      if (moved > 0.01) {
        this.cum += moved;
        this.trail.push({ s: this.cum, x });
      }
      this.lastX = x;
      while (this.trail.length > 2 && this.trail[1].s < this.cum - need) this.trail.shift();
    }
    // Where the body is, `d` part-pixels back along that path, in the snake's own space (x forward).
    behind(d) {
      const ch = this.ch, T = this.trail;
      if (!T) return -d;
      const s = this.cum - d * ch.k;
      let wx;
      if (s <= T[0].s) wx = T[0].x + this.back * (T[0].s - s);
      else {
        let j = T.length - 1;
        while (j > 0 && T[j - 1].s > s) j--;
        const a = T[Math.max(0, j - 1)], b = T[j], u = b.s > a.s ? (s - a.s) / (b.s - a.s) : 1;
        wx = a.x + (b.x - a.x) * clamp(u, 0, 1);
      }
      return (wx - ch.x) * ch.facing / ch.k;
    }
    // The top of the head, as it was last drawn (so a hat sits on the head wherever the head is).
    headAnchor() {
      return this.hat || { x: this.th, y: -this.th * 1.3, rot: 0 };
    }
    draw(ctx) {
      const P = this.P, pts = this.pts, n = this.n, th = this.th, strip = P.strip, pic = this.ch.partsPic;
      if (!pic.ok) return;
      const ground = -th * 0.5, sw = strip[2], slice = Math.min(sw * 0.2, this.seg * 1.2), usable = Math.max(1, sw - slice - 2);
      const lifted = (i) => this.lift.x * th * 1.6 * Math.pow(Math.max(0, 1 - i / 6), 2);
      const m = 12, rise = this.hood ? th * 1.7 * (1 - 0.6 * this.ch.asleep) : 0;
      const P2 = (i) => {
        const away = (pts[i].fold || 0) * th * 1.05;
        if (!this.hood || i >= m) return { x: pts[i].x, y: ground + pts[i].y * 0.42 - lifted(i) - away };
        const u = 1 - i / m, e = u * u, base = pts[m];
        return { x: base.x + (pts[i].x - base.x) * (1 - 0.55 * u * u), y: ground + pts[i].y * 0.42 * (1 - e) - rise * e - away * (1 - e) };
      };
      const first = this.hood ? 4 : 0;
      const ctrl = [];
      for (let i = first; i <= n; i++) ctrl.push(P2(i));
      const q = [], SUB = 5, cr = (a0, a1, a2, a3, u) => 0.5 * (2 * a1 + (a2 - a0) * u + (2 * a0 - 5 * a1 + 4 * a2 - a3) * u * u + (3 * a1 - a0 - 3 * a2 + a3) * u * u * u);
      for (let i = 0; i < ctrl.length - 1; i++) {
        const p0 = ctrl[Math.max(0, i - 1)], p1 = ctrl[i], p2 = ctrl[i + 1], p3 = ctrl[Math.min(ctrl.length - 1, i + 2)];
        for (let k = 0; k < SUB; k++) q.push({ x: cr(p0.x, p1.x, p2.x, p3.x, k / SUB), y: cr(p0.y, p1.y, p2.y, p3.y, k / SUB) });
      }
      q.push(ctrl[ctrl.length - 1]);
      const L = [0];
      for (let j = 1; j < q.length; j++) L.push(L[j - 1] + Math.hypot(q[j].x - q[j - 1].x, q[j].y - q[j - 1].y));
      const total = L[L.length - 1] || 1, tail = P.tailTip, tailFrom = tail ? total * 0.74 : total;
      const kTex = strip[3] / th, room = Math.max(4, sw - 14), wAt = (l) => th * (1 - 0.42 * Math.pow(l / total, 2)), wTail = wAt(tailFrom);
      let was = null;
      for (let j = q.length - 2; j >= 0; j--) {
        const a = q[j + 1], b = q[j], d = L[j + 1] - L[j];
        if (d < 1e-3) continue;
        const ang = Math.atan2(b.y - a.y, b.x - a.x), inTail = tail && (L[j] + L[j + 1]) / 2 > tailFrom;
        let sx, sy, sWid, sHt, w;
        if (inTail) {
          const span = total - tailFrom, tw = tail[2] - 4, u0 = Math.max(0, (L[j] - tailFrom) / span), u1 = Math.min(1, (L[j + 1] - tailFrom) / span);
          sx = tail[0] + 1 + (1 - u1) * tw;
          sy = tail[1];
          sWid = Math.max(0.5, (u1 - u0) * tw);
          sHt = tail[3];
          w = wTail;
        } else {
          w = wAt((L[j] + L[j + 1]) / 2);
          sWid = Math.min(12, Math.max(1, d * kTex));
          sHt = strip[3];
          sy = strip[1];
          sx = strip[0] + 1 + room - L[j + 1] * kTex % room;
        }
        if (was != null) {
          let da = ang - was;
          while (da > Math.PI) da -= TAU;
          while (da < -Math.PI) da += TAU;
          const steps = Math.min(40, Math.floor(Math.abs(da) / 0.06));
          for (let k = 1; k <= steps; k++) {
            ctx.save();
            ctx.translate(a.x, a.y);
            ctx.rotate(was + da * k / (steps + 1));
            ctx.drawImage(pic.img, sx, sy, Math.min(sWid, 1.5), sHt, -1.25, -w / 2, 2.5, w);
            ctx.restore();
          }
        }
        was = ang;
        ctx.save();
        ctx.translate(a.x, a.y);
        ctx.rotate(ang);
        ctx.drawImage(pic.img, sx, sy, sWid, sHt, -0.75, -w / 2, d + 1.5, w);
        ctx.restore();
      }
      const h = q[0], nx = ctrl[1], ha = Math.atan2(h.y - nx.y, h.x - nx.x), flip = Math.cos(ha) < 0;
      const name = this.eyesShut() && P.headShut ? "headShut" : this.tongue > 0 && P.headTongue ? "headTongue" : "head";
      if (this.hood) {
        const s = th * 2.9 / P.head[3];
        this.hat = { x: h.x, y: h.y + th * 0.5 - P.head[3] * s * 0.9, rot: 0 };
        ctx.save();
        const lean = clamp((Math.atan2(h.y - nx.y, h.x - nx.x) + Math.PI / 2) * 0.35, -0.3, 0.3);
        ctx.translate(h.x, h.y + th * 0.5);
        ctx.rotate(lean);
        ctx.scale(s, s);
        this.part(ctx, name, P[name][2] * 0.5, P[name][3] * 0.92);
        ctx.restore();
        return;
      }
      const hd = P[name], neckH = strip[3] * 1.09, hs = strip[3] / neckH, neckY = hd[3] - 1 - neckH / 2, px = strip[3] * 0.3, f = flip ? -1 : 1;
      const lx = (hd[2] * 0.62 - px) * hs, ly = -neckY * hs * f, c = Math.cos(ha), sn = Math.sin(ha);
      this.hat = { x: h.x + c * lx - sn * ly, y: h.y + sn * lx + c * ly, rot: flip ? 0 : ha };
      ctx.save();
      ctx.translate(h.x, h.y);
      ctx.rotate(ha);
      if (flip) ctx.scale(1, -1);
      ctx.scale(hs, hs);
      this.part(ctx, name, px, neckY);
      ctx.restore();
    }
  };
  var SpriteBody = class extends Body {
    constructor(ch) {
      super(ch);
      this.P = {};
      this.natural = 256;
      this.fit = 1;
      this.top = 230;
      this.step = 0;
      this.sprite = true;
    }
    update(dt) {
      this.step += Math.abs(this.ch.vx) * dt / (this.ch.size * 0.3) + (this.ch.airborne && this.ch.move === "fly" ? dt * 4 : 0);
      this.top = this.ch.photo && this.ch.sheet.ok ? this.ch.photoBox().h : 230;
    }
    draw(ctx) {
      const ch = this.ch, moving = Math.abs(ch.vx) > 2 || ch.airborne;
      const cell = ch.asleep > 0.5 ? 5 : moving ? Math.floor(this.step) % 2 ? 2 : 1 : ch.accessoryOn ? ch.restCell : 0;
      if (ch.photo) {
        const snake = ch.shape === "snake", a = ch.asleep, ground = !ch.airborne, sp = clamp(Math.abs(ch.vx) / (ch.pace * 0.5 + 1e-6), 0, 1);
        ctx.save();
        if (ch.hover) ctx.translate(0, Math.sin(ch.t * 2.4 + ch.seedPhase) * 5);
        else if (ground && !snake) ctx.translate(0, -Math.abs(Math.sin(this.step * Math.PI)) * 5 * sp);
        let rot = ch.nod * 0.14;
        if (ground && !snake) rot += (Math.sin(this.step * Math.PI) * 0.03 + 0.03) * sp;
        if (ch.airborne && !ch.flyer) rot += clamp(-ch.vy / (ch.g * 0.35 + 1e-6), -1, 1) * 0.14;
        ctx.rotate(rot);
        const breathe = Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.012, slither = snake ? Math.sin(this.step * TAU) * 0.03 * sp : 0, flap = ch.hover ? Math.sin(ch.t * 11) * 0.035 : 0;
        ctx.scale((1 + 0.03 * a) * (1 + slither), (1 - 0.06 * a) * (1 + breathe + flap));
        ch.drawCell(ctx, 0, 1);
        ctx.restore();
        return;
      }
      ch.drawCell(ctx, cell, 1);
    }
  };
  var PHOTO_BOX = { any: [1, 0.72], frog: [1, 0.6], bird: [1, 0.62], bat: [1, 1], snake: [1.7, 0.72] };
  var BODIES = { quad: QuadBody, frog: FrogBody, bat: FlyerBody, bird: FlyerBody, snake: SnakeBody };
  var Character = class {
    constructor(world, spec) {
      Object.assign(this, {
        world,
        id: spec.id,
        kind: spec.kind,
        move: spec.move || "walk",
        size: spec.size,
        d: spec.d,
        low: spec.low,
        high: spec.high,
        leader: null,
        slot: spec.slot || 0,
        spacing: spec.spacing || 0
      });
      this.rand = makeRng(fnv(spec.id) ^ Math.imul(world.seed + 1, 2654435761));
      this.seedPhase = this.rand() * TAU;
      this.photo = !!(world.photos && world.photos.has(spec.id));
      this.sheet = picture(world.base + (this.photo ? "photo-" : "") + spec.id + ".webp");
      const rig = !this.photo && world.rigs && world.rigs[spec.id];
      this.rig = rig || { plan: "sprite", parts: {} };
      this.partsPic = rig ? picture(world.base + spec.id + "-parts.webp") : { ok: false };
      this.shape = world.rigs && world.rigs[spec.id] && world.rigs[spec.id].plan || this.rig.plan;
      this.hover = this.photo && this.shape === "bat";
      if (this.photo && this.shape === "bird") this.move = "hop";
      this.roost = spec.roost || null;
      this.x = spec.x;
      this.y = 0;
      this.vx = 0;
      this.vy = 0;
      this.ax = 0;
      this.facing = spec.facing || 1;
      this.t = 0;
      this.state = "rest";
      this.stateT = 0;
      this.plan = null;
      this.wait = 0.8 + this.rand() * 2;
      this.asleep = 0;
      this.crouch = 0;
      this.launch = 0;
      this.airborne = false;
      this.nod = 0;
      this.look = 0;
      this.lookAt = null;
      this.squash = { x: 1, v: 0 };
      this.turn = 1;
      this.pose = null;
      this.poseMix = 0;
      this.shakeT = 0;
      this.shiver = 0;
      this.pant = 0;
      this.fidT = 0.6 + this.rand() * 1.5;
      this.lookBias = 0;
      this.lookHold = 0;
      this.sniff = 0;
      this.sit = 0;
      this.scratch = 0;
      this.gulp = 0;
      this.stretch = 0;
      this.reachT = 0;
      this.peck = 0;
      this.wingStretch = 0;
      this.ripple = 0;
      this.wind = 0;
      this.tempo = 1;
      this.breathRate = 2.2;
      this.count = 0;
      this.hopPause = 0;
      this.acc = null;
      this.accessoryOn = false;
      this.restT = 0;
      this.body = new (BODIES[this.rig.plan] || SpriteBody)(this);
      this.flyer = this.rig.plan === "bat" || this.rig.plan === "bird" || this.rig.plan === "sprite" && this.move === "fly";
      this.resize(spec.size);
    }
    resize(size) {
      this.size = size;
      this.k = size * this.body.fit / this.body.natural;
      this.pace = size * (PACE[this.move] || 0.42);
      this.g = size * 9;
      this.hangHeight = this.roost ? this.roost.h : size * 1.05;
      if (this.hung) {
        this.perchY = this.hangHeight - (this.body.legL * 0.7 + this.body.bw * 0.5) * this.k;
        if (!this.airborne) this.y = this.perchY;
      }
      if (this.hover) {
        this.perchY = size * 0.4;
        if (!this.airborne) this.y = this.perchY;
      }
    }
    get restCell() {
      return this.photo ? 0 : REST_CELL[this.world.mood] || 0;
    }
    // a photograph wears no drawn hat
    get hung() {
      return this.rig.plan === "bat";
    }
    // ---- what to do next
    setState(s) {
      if (this.state !== s) {
        this.state = s;
        this.stateT = 0;
      }
    }
    // Each animal keeps to its own stretch of ground: the group's range, shifted along by its place in the group.
    goTo(x, then, delay = 0, trick = null) {
      if (!this.flyer && !this.roost) this.dzTo = Math.sin(x * 0.37 + this.seedPhase * 7);
      const off = this.spacing * this.slot;
      this.plan = { x: clamp(x, this.low + off, this.high + off), then: then || "rest", delay, started: false, trick };
      this.pose = null;
    }
    think(dt) {
      const w = this.world, fx = WEATHER[w.mood] || {};
      if (this.plan) {
        const p = this.plan;
        if (p.delay > 0) {
          p.delay -= dt;
          return;
        }
        if (!p.started) {
          if (Math.abs(p.x - this.x) < Math.max(2, this.size * 0.03) && !this.airborne) {
            this.plan = null;
            if (p.then !== "rest") this.act(p.then);
            return;
          }
          p.started = true;
          this.setState("move");
          this.asleep = 0;
        }
        return;
      }
      if (this.state === "eat" || this.state === "special" || this.state === "sleep" || this.state === "hop") {
        if (this.stateT > this.hold) {
          this.pose = null;
          this.setState("rest");
          this.wait = 2 + this.rand() * 4;
        }
        return;
      }
      if (this.leader) return;
      if (w.chars.some((c) => c.leader === this && c.plan)) return;
      this.wait -= dt;
      if (this.wait > 0) return;
      const r = this.rand(), night = w.mood === "clearNight";
      this.count++;
      if (night && this.count % 3 === 0) w.direct(this, "sleep");
      else if (r < 0.55) {
        let x = this.x;
        for (let i = 0; i < 5 && Math.abs(x - this.x) < this.size * 0.4; i++) x = this.low + (this.high - this.low) * this.rand();
        w.direct(this, "go", x);
      } else if (r < 0.78) w.direct(this, "eat");
      else w.direct(this, "special");
      this.wait = (2.5 + this.rand() * 4) / (fx.sleepy ? 0.8 : 1);
    }
    act(what) {
      const jumps = !this.flyer && this.shape !== "snake";
      if (what === "hop" && jumps) this.dropAccessory();
      if (what === "sleep") {
        this.setState("sleep");
        this.hold = 9 + this.rand() * 3;
      } else if (what === "hop") {
        this.setState("hop");
        this.hold = 0.9;
        if (jumps) this.jump(0.55);
        else this.nod = 0.7;
      } else if (what === "eat" || what === "special") {
        this.setState(what);
        this.hold = 4;
        this.pose = this.body.sprite && !this.photo ? { cell: what === "eat" ? 3 : 4 } : null;
      } else {
        this.setState("rest");
      }
    }
    jump(power) {
      if (!this.airborne && !this.flyer && this.shape !== "snake") {
        this.vy = this.g * 0.33 * power;
        this.airborne = true;
        this.squash.v = 3;
      }
    }
    poke() {
      if (!this.flyer && this.shape !== "snake") this.dropAccessory();
      if (this.state === "sleep") {
        this.setState("rest");
        this.pose = null;
        this.asleep = 0;
      }
      this.jump(0.7);
      if (this.body.wag != null) this.body.wag = 1.5;
      this.nod = -0.3;
    }
    dropAccessory() {
      if (!this.accessoryOn) return;
      this.accessoryOn = false;
      const a = this.accessoryPoint();
      this.world.props.push({ kind: ACCESSORY[this.restCell], x: a.x, y: a.y, vx: -this.facing * this.size * 0.75 + this.wind * this.size, vy: -this.size * 0.9, rot: 0, vr: (this.rand() - 0.5) * 4, s: this.size * 0.34, t: 0, ground: this.world.ground(this.d) });
    }
    accessoryPoint() {
      const h = this.body.headAnchor && this.body.headAnchor();
      const gy = this.world.ground(this.d);
      if (!h) return { x: this.x, y: gy - this.size * 0.8, rot: 0, none: true };
      return { x: this.x + h.x * this.k * this.facing, y: gy - this.y + h.y * this.k, rot: h.rot * this.facing };
    }
    // ---- eating and the special behaviour, acted out by the puppet (called every step while they last)
    perform() {
      const plan = this.rig.plan, eat = this.state === "eat", t = this.stateT, b = this.body;
      const beat = (every) => Math.floor(t / every) !== Math.floor((t - STEP) / every);
      if (this.photo) {
        if (eat) {
          if (beat(0.8)) this.nod = 0.5;
        } else if (beat(1.3)) {
          this.squash.v = 3;
          this.nod = -0.4;
        }
        return;
      }
      if (plan === "quad") {
        if (eat) this.sniff = 0.3;
        else {
          this.sit = 0.6;
          if (beat(0.9)) b.wag = 0.7;
          this.lookBias = Math.sin(t * 2.2);
          this.lookHold = 0.3;
          if (beat(1.6)) this.nod = -0.35;
        }
      } else if (plan === "frog") {
        if (eat) {
          if (beat(1)) {
            this.nod = 0.55;
            this.reachT = 0.5;
            this.squash.v += 1.5;
          }
          this.gulp = 1;
        } else {
          this.gulp = 1.6;
          if (beat(1.3)) this.stretch = 0.9;
          if (t > 2.6 && t < 2.7) this.jump(0.45);
        }
      } else if (plan === "bird") {
        if (eat) this.peck = 0.6;
        else {
          if (beat(1.4)) this.wingStretch = 0.9;
          if (beat(0.7)) this.nod = -0.4;
          if (b.tail && beat(0.5)) b.tail.v += 6;
        }
      } else if (plan === "bat") {
        if (eat) {
          if (beat(0.45)) this.nod = 0.5;
        } else {
          if (beat(1.5)) this.wingStretch = 0.9;
          if (beat(1.5) && b.sway) b.sway.v += 2;
        }
      } else if (plan === "snake") {
        if (eat) {
          if (beat(0.5)) b.tongue = 0.3;
          if (beat(1.2)) this.nod = -0.5;
        } else {
          this.nod = 0.9 + 0.25 * Math.sin(t * 3);
          this.ripple = 0.3;
        }
      }
    }
    // ---- fidgets: the small things a resting animal does, so it is never a statue
    fidget(dt) {
      this.fidT -= dt;
      if (this.fidT > 0) return;
      const r = this.rand(), plan = this.rig.plan, b = this.body;
      this.fidT = 1.1 + this.rand() * 2.2;
      if (this.photo) {
        if (r < 0.4) this.nod = 0.35;
        else if (r < 0.7) this.squash.v = 1.6;
        else if (r < 0.9) {
          this.lookBias = this.rand() < 0.5 ? -1 : 1;
          this.lookHold = 1;
        } else if (!this.flyer && this.shape !== "snake") this.jump(0.18);
        return;
      }
      if (plan === "quad") {
        if (r < 0.28) {
          this.lookBias = (this.rand() < 0.5 ? -1 : 1) * (0.5 + this.rand() * 0.5);
          this.lookHold = 1.2 + this.rand();
        } else if (r < 0.5) {
          this.sniff = 1.1;
        } else if (r < 0.68) {
          b.wag = 1.4;
        } else if (r < 0.82) {
          this.sit = 2.5 + this.rand() * 2.5;
        } else if (r < 0.92) {
          this.scratch = 1.2;
        } else this.jump(0.22);
      } else if (plan === "frog") {
        if (r < 0.35) this.gulp = 1.6;
        else if (r < 0.55) {
          this.stretch = 0.9;
        } else if (r < 0.75) {
          this.reachT = 0.8;
        } else if (r < 0.9) {
          this.body.blink = 0.4;
          this.nod = 0.25;
        } else this.jump(0.3);
      } else if (plan === "bird") {
        if (r < 0.35) this.peck = 0.9;
        else if (r < 0.6) {
          if (b.tail) b.tail.v += 9;
        } else if (r < 0.8) this.wingStretch = 0.9;
        else {
          this.lookBias = this.rand() < 0.5 ? -1 : 1;
          this.lookHold = 0.8;
          this.nod = -0.25;
        }
      } else if (plan === "bat") {
        if (r < 0.5) {
          if (b.sway) b.sway.v += (this.rand() < 0.5 ? -1 : 1) * 2.2;
        } else if (r < 0.8) this.wingStretch = 0.8;
        else this.nod = 0.5;
      } else if (plan === "snake") {
        if (r < 0.45) b.tongue = 0.4;
        else if (r < 0.8) {
          this.nod = 0.6;
        } else this.ripple = 1.5;
      }
    }
    // ---- movement
    steer(dt) {
      const p = this.plan && this.plan.started ? this.plan : null;
      const fx = WEATHER[this.world.mood] || {}, top = this.pace * (fx.slow || 1);
      let want = 0, arrived = false;
      if (p) {
        const dist = p.x - this.x, dir = Math.sign(dist) || 1;
        if (Math.abs(dist) < Math.max(1.5, this.size * 0.02) && (!this.airborne || this.flyer)) arrived = true;
        if (!this.flyer && !this.airborne && p.side && dir !== p.side && Math.abs(dist) < this.size * 0.25) arrived = true;
        p.side = dir;
        if (arrived && this.roost && !p.back) {
          p.back = true;
          p.x = this.roost.x;
          this.trip = Math.max(Math.abs(p.x - this.x), 1);
          arrived = false;
          const home = Math.sign(p.x - this.x);
          if (home) this.face(home);
        } else {
          if (dir !== this.facing && Math.abs(dist) > this.size * (this.airborne && this.flyer ? 0.7 : 0.05)) {
            this.face(dir);
          }
          want = dir * Math.min(top, Math.abs(dist) * 2.6 + top * 0.12);
        }
      }
      if (this.flyer) this.fly(dt, p, want, arrived);
      else if (this.rig.plan === "frog" && this.move === "hop" || this.rig.plan === "sprite" && this.move === "hop") this.hopAlong(dt, p, arrived);
      else {
        const before = this.vx;
        this.vx = approach(this.vx, want, this.move === "run" ? 5 : 7, dt);
        this.ax = (this.vx - before) / (dt * (top + 1e-6));
        this.x += this.vx * dt;
        if (arrived && Math.abs(this.vx) < top * 0.08) this.arrive();
      }
      if (this.airborne && !this.flyer) {
        this.vy -= this.g * dt;
        this.y += this.vy * dt;
        if (this.y <= 0 && this.vy < 0) {
          this.y = 0;
          this.airborne = false;
          this.squash.v -= clamp(-this.vy / this.g, 0, 1) * 9;
          this.vy = 0;
          if (this.hopping) {
            this.vx = 0;
            this.hopping = false;
            this.hopPause = 0.18 + this.rand() * 0.35;
          }
        }
      }
      this.x = clamp(this.x, 0, this.world.W);
    }
    hopAlong(dt, p, arrived) {
      if (this.airborne) {
        this.x += this.vx * dt;
        return;
      }
      if (arrived || !p) {
        this.vx = 0;
        this.crouch = approach(this.crouch, 0, 12, dt);
        this.launch = 0;
        if (arrived) this.arrive();
        return;
      }
      if (this.hopPause > 0) {
        this.hopPause -= dt;
        this.crouch = approach(this.crouch, this.hopPause < 0.14 ? 1 : 0, 26, dt);
        return;
      }
      if (this.launch < 1) {
        this.crouch = approach(this.crouch, 0, 30, dt);
        this.launch = Math.min(1, this.launch + dt / 0.07);
        return;
      }
      const dist = p.x - this.x, len = Math.min(Math.abs(dist), this.size * (0.75 + this.rand() * 0.5)), T = 0.34 + 0.2 * (len / (this.size * 1.25));
      this.vx = Math.sign(dist) * len / T;
      this.vy = this.g * T / 2;
      this.airborne = true;
      this.hopping = true;
      this.launch = 0;
      this.squash.v = 2.5;
    }
    fly(dt, p, want, arrived) {
      const perchY = this.hung || this.hover ? this.perchY : 0, cruise = this.size * 1.05;
      if (p && !arrived) {
        if (!this.airborne) {
          this.airborne = true;
          this.vy = this.hung ? -this.size * 0.6 : this.hover ? this.size * 0.4 : this.size * 1.6;
          this.trip = Math.max(Math.abs(p.x - this.x), 1);
        }
        const dist = Math.abs(p.x - this.x), near = clamp(dist / (this.size * 1.4), 0, 1);
        this.landing = !this.hung && dist < this.size * 1.1 && dist < this.trip * 0.6;
        const done = 1 - clamp(dist / this.trip, 0, 1);
        const targetY = this.hung ? perchY + this.size * (this.roost ? 0.7 : -0.28) * Math.sin(Math.PI * done) : lerp(perchY, cruise, smooth(near * 1.3));
        const before = this.vx;
        this.vx = approach(this.vx, want, 3.2, dt);
        this.ax = (this.vx - before) / (dt * (this.pace + 1e-6));
        this.vy = approach(this.vy, (targetY - this.y) * 3.2, 5, dt);
        this.x += this.vx * dt;
        this.y += this.vy * dt;
        if (this.y < this.size * 0.3 && this.hung) this.y = this.size * 0.3;
        if (!this.hung && this.y <= 0 && this.landing && this.vy <= 0) {
          this.y = 0;
          this.vy = 0;
          this.vx = 0;
          this.airborne = false;
          this.squash.v -= 2;
          this.arrive();
          return;
        }
        if (!this.hung && this.y < 0) {
          this.y = 0;
        }
      } else if (this.airborne) {
        this.landing = true;
        this.vx = approach(this.vx, 0, 6, dt);
        this.x += this.vx * dt;
        this.vy = approach(this.vy, (perchY - this.y) * 5, 8, dt);
        this.y += this.vy * dt;
        if (Math.abs(this.y - perchY) < this.size * 0.03 && Math.abs(this.vx) < this.pace * 0.1) {
          this.y = perchY;
          this.vy = 0;
          this.vx = 0;
          this.airborne = false;
          this.squash.v -= 2;
          if (this.body.sway) this.body.sway.v += this.facing * 2.5;
          if (arrived) this.arrive();
        }
      }
    }
    // ---- what happens at a secret spot: each kind of place has its own little show
    // splash (water), shake (a tree), peek (a bush or flowers), twirl (a rock, a log, open ground)
    startTrick(kind) {
      this.trick = { kind, t: 0, beat: -1 };
      this.hold = Math.max(this.hold || 0, 2.6);
      this.pose = null;
    }
    runTrick(dt) {
      const k = this.trick, w = this.world, jumps = !this.flyer && this.shape !== "snake";
      k.t += dt;
      const beat = (times) => {
        let n = -1;
        for (const at of times) if (k.t >= at) n++;
        if (n > k.beat) {
          k.beat = n;
          return true;
        }
        return false;
      };
      if (k.kind === "splash") {
        if (beat([0.05, 0.6, 1.15])) {
          this.squash.v = -4;
          if (jumps) this.jump(0.4);
          else this.nod = 0.6;
          w.burst(this, "water", 12);
        }
      } else if (k.kind === "shake") {
        if (beat([0.05, 0.7, 1.4])) {
          this.squash.v = 3;
          this.nod = -0.55;
          w.burst(this, "leaf", 6);
        }
      } else if (k.kind === "peek") {
        this.duck = approach(this.duck || 0, k.t < 0.9 ? 1 : 0, k.t < 0.9 ? 9 : 22, dt);
        if (beat([0.9])) {
          if (jumps) this.jump(0.85);
          else this.nod = -0.6;
          this.squash.v = 4;
          w.burst(this, "petal", 12);
        }
      } else if (k.kind === "twirl") {
        if (beat([0.05, 0.5, 0.95, 1.4])) {
          if (this.rig.plan === "snake") this.ripple = 1.5;
          else this.face(-this.facing);
          if (k.beat % 2 === 0) w.burst(this, "star", 7);
        }
      }
      if (k.t > 2.2) {
        this.trick = null;
        this.duck = 0;
      }
    }
    // Ask to face the other way. A snake folds its body round instead, so it flips at once.
    face(dir) {
      if (dir === this.facing) {
        this.flipTo = 0;
        return;
      }
      if (this.rig.plan === "snake") {
        this.facing = dir;
        this.flipTo = 0;
      } else this.flipTo = dir;
    }
    arrive() {
      const p = this.plan;
      this.plan = null;
      this.vx = 0;
      if (p) {
        this.act(p.then);
        if (p.trick && p.then !== "sleep") this.startTrick(p.trick);
      }
      this.wait = Math.max(this.wait, 2 + this.rand() * 3);
    }
    // ---- one step of the simulation
    update(dt) {
      const w = this.world, fx = WEATHER[w.mood] || {};
      this.t += dt;
      this.stateT += dt;
      this.think(dt);
      this.steer(dt);
      if (this.trick) {
        if (this.plan) {
          this.trick = null;
          this.duck = 0;
        } else this.runTrick(dt);
      }
      const resting = this.state === "rest" && !this.plan && !this.airborne && !this.trick;
      if (resting) this.fidget(dt);
      const acting = (!this.body.sprite || this.photo) && (this.state === "eat" || this.state === "special") && !this.airborne;
      if (acting) this.perform();
      for (const key of ["sniff", "sit", "scratch", "gulp", "stretch", "reachT", "peck", "wingStretch", "ripple", "lookHold"]) this[key] = resting || acting ? Math.max(0, this[key] - dt) : 0;
      if (this.lookHold <= 0) this.lookBias = 0;
      this.restT = resting ? this.restT + dt : 0;
      if (resting && this.restT > 1.2 && this.restCell && !this.accessoryOn && !this.hung) this.accessoryOn = true;
      if (this.accessoryOn && (this.hung || this.airborne && this.rig.plan === "bat")) this.dropAccessory();
      this.asleep = approach(this.asleep, this.state === "sleep" ? 1 : 0, 3, dt);
      this.poseMix = approach(this.poseMix, this.pose ? 1 : 0, 9, dt);
      if (this.pose) this.lastPose = this.pose;
      spring(this.squash, 1, 160, 13, dt);
      this.squash.x = clamp(this.squash.x, 0.7, 1.3);
      if (Math.abs(this.vx) > this.pace * 0.06 && !this.airborne) this.dz = approach(this.dz || 0, this.dzTo || 0, 1.1, dt);
      if (this.flipTo && this.flipTo !== this.facing) {
        this.turn = approach(this.turn, 0, 16, dt);
        if (this.turn < 0.16) {
          this.facing = this.flipTo;
          this.flipTo = 0;
        }
      } else {
        this.flipTo = 0;
        this.turn = approach(this.turn, 1, 12, dt);
      }
      this.nod = approach(this.nod, 0, 4, dt);
      this.wind = (fx.wind || 0) * (0.55 + 0.45 * Math.sin(w.time * 0.9 + this.seedPhase) * Math.sin(w.time * 2.3));
      this.pant = fx.pant || 0;
      this.breathRate = fx.pant ? 5 : this.asleep > 0.5 ? 1.3 : 2.2;
      if (fx.shake && resting) {
        this.shakeT -= dt;
        if (this.shakeT < -6 - this.rand() * 5) {
          this.shakeT = 0.7;
          w.splash(this);
        }
      } else if (this.shakeT > 0) this.shakeT -= dt;
      this.shiver = fx.shiver && resting && Math.sin(this.t * 0.7 + this.seedPhase) > 0.3 ? 1 : 0;
      this.body.blink -= dt;
      if (this.body.blink < -2.2 - this.rand() * 3.5) this.body.blink = 0.13;
      const target = w.interest(this);
      this.look = approach(this.look, target == null ? this.lookBias * 0.9 : clamp((target - this.x) * this.facing / (this.size * 2), -1, 1) * -0.6, 4, dt);
      if (resting && target != null && Math.sign(target - this.x) !== this.facing && Math.abs(target - this.x) > this.size * 0.6 && this.restT > 0.8) {
        this.face(-this.facing);
      }
      this.body.update(dt);
    }
    box() {
      const dz = this.dz || 0, gy = this.world.ground(this.d) + dz * this.size * 0.07, h = Math.max(this.size * 0.5, this.body.top * this.k) * (1 + 0.07 * dz);
      if (this.hung) {
        const mid = gy - lerp(this.y, this.perchY, this.body.hang || 0);
        return { x: this.x, top: mid - this.size * 0.5, bottom: mid + this.size * 0.5, w: this.size };
      }
      const bottom = gy - this.y, top = bottom - h;
      return { x: this.x, top, bottom, w: this.size };
    }
    // The drawn size of this animal's photograph in the body's 256-unit space (only once the picture has loaded).
    photoBox() {
      const im = this.sheet.img, cap = PHOTO_BOX[this.shape] || PHOTO_BOX.any, f = 256 * Math.min(cap[0] / im.naturalWidth, cap[1] / im.naturalHeight);
      return { w: im.naturalWidth * f, h: im.naturalHeight * f };
    }
    drawCell(ctx, cell, alpha) {
      if (!this.sheet.ok) {
        if (this.photo && this.sheet.failed) {
          this.photo = false;
          this.sheet = picture(this.world.base + this.id + ".webp");
          if (this.hover) {
            this.hover = false;
            if (!this.airborne) this.y = 0;
          }
        }
        return;
      }
      if (this.photo) {
        const pim = this.sheet.img, { w: pw, h: phh } = this.photoBox();
        ctx.save();
        ctx.globalAlpha *= alpha;
        ctx.drawImage(pim, -pw / 2, -phh, pw, phh);
        ctx.restore();
        return;
      }
      const im = this.sheet.img, cw = im.naturalWidth / 5, chh = im.naturalHeight / 2;
      ctx.save();
      ctx.globalAlpha *= alpha;
      ctx.drawImage(im, cell % 5 * cw, Math.floor(cell / 5) * chh, cw, chh, -128, -256, 256, 256);
      ctx.restore();
    }
    draw(ctx) {
      const dz = this.dz || 0, near = 1 + 0.07 * dz;
      const w = this.world, gy = w.ground(this.d) + dz * this.size * 0.07, sq = this.squash.x;
      const yaw = 1 - (this.photo ? 0.05 : 0.12) * Math.min(1, Math.abs(this.look) / 0.6);
      const lean = this.wind * 0.07 + (this.shakeT > 0 ? Math.sin(this.t * 55) * 0.09 * this.shakeT : 0);
      const jitter = this.shiver ? Math.sin(this.t * 70) * this.size * 6e-3 : 0;
      const air = clamp(Math.abs(this.y) / (this.size * 1.2), 0, 1);
      const rx = this.photo && this.sheet.ok ? this.photoBox().w / 256 * this.size * 0.42 : this.size * (this.rig.plan === "snake" ? 0.5 : 0.32);
      ctx.save();
      ctx.globalAlpha *= (this.photo ? 0.28 : 0.2) * (1 - 0.6 * air);
      ctx.fillStyle = "#000";
      ctx.beginPath();
      ctx.ellipse(this.x, gy + this.size * 0.01, rx * (1 - 0.4 * air), this.size * 0.045 * (1 - 0.4 * air), 0, 0, TAU);
      ctx.fill();
      ctx.restore();
      ctx.save();
      ctx.translate(this.x + jitter, gy - (this.hung ? 0 : this.y));
      ctx.rotate(lean);
      ctx.scale(this.facing * this.turn * yaw * (2 - sq) * near, sq * near * (1 - 0.55 * (this.duck || 0)));
      const mix = this.poseMix;
      if (mix < 0.98 && !(this.body.sprite && mix > 0.5)) {
        ctx.save();
        ctx.globalAlpha *= 1 - mix;
        ctx.scale(this.k, this.k);
        this.body.draw(ctx);
        const h = this.accessoryOn && mix < 0.5 && this.partsPic.ok && this.body.headAnchor ? this.body.headAnchor() : null;
        if (h) drawProp(ctx, ACCESSORY[this.restCell], h.x, h.y, h.rot, this.size * 0.34 / this.k, 1);
        ctx.restore();
      }
      if (mix > 0.02 && this.lastPose) {
        const s = this.size / 256 * (0.9 + 0.1 * mix), breathe = 1 + Math.sin(this.t * 2.4 + this.seedPhase) * 0.015;
        ctx.save();
        ctx.scale(s, s * breathe);
        this.drawCell(ctx, this.lastPose.cell, this.body.sprite ? 1 : mix);
        ctx.restore();
      }
      ctx.restore();
      if (this.asleep > 0.6) {
        const z = this.t * 0.5 % 1, b = this.box();
        ctx.save();
        ctx.globalAlpha *= Math.sin(Math.PI * z) * 0.9;
        ctx.fillStyle = "#fff";
        ctx.font = `bold ${Math.round(this.size * (0.13 + 0.08 * z))}px system-ui, sans-serif`;
        ctx.fillText("z", this.x + this.facing * this.size * (0.2 + 0.12 * z), b.top - this.size * (0.12 + 0.25 * z));
        ctx.restore();
      }
    }
  };
  var BITS = {
    water: { g: 6.5, up: 2.6, spread: 2.4, life: 0.9, cols: ["#d8f0ff", "#a9dcf7", "#ffffff"] },
    leaf: { g: 0.9, up: 0, spread: 0, life: 2, sway: 0.9, drag: 0.6, cols: ["#8fc86a", "#5fa855", "#b9dc86", "#e2b55a"] },
    petal: { g: 1.4, up: 1.9, spread: 2.2, life: 1.6, sway: 0.6, drag: 1.6, cols: ["#f7a8c0", "#ffd3de", "#f6c15c", "#ffffff"] },
    star: { g: -0.5, up: 1.5, spread: 2, life: 1.3, drag: 2.2, cols: ["#ffe27a", "#fff3b8", "#ffd04d"] }
  };
  function drawProp(ctx, kind, x, y, rot, s, alpha) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(rot);
    ctx.scale(s / 40, s / 40);
    ctx.globalAlpha *= alpha;
    ctx.lineJoin = "round";
    ctx.lineCap = "round";
    const paint = (light, deep, make, box = [-20, -22, 20, 6]) => {
      const g = ctx.createLinearGradient(box[0], box[1], box[2], box[3]);
      g.addColorStop(0, light);
      g.addColorStop(1, deep);
      ctx.beginPath();
      make();
      ctx.fillStyle = g;
      ctx.fill();
      ctx.save();
      ctx.globalAlpha *= 0.35;
      ctx.lineWidth = 1;
      ctx.strokeStyle = deep;
      ctx.stroke();
      ctx.restore();
    };
    const shine = (cx, cy, rx, ry, a = 0.35) => {
      ctx.save();
      ctx.globalAlpha *= a;
      ctx.fillStyle = "#fff";
      ctx.beginPath();
      ctx.ellipse(cx, cy, rx, ry, -0.4, 0, TAU);
      ctx.fill();
      ctx.restore();
    };
    const shade = (make, a = 0.16) => {
      ctx.save();
      ctx.globalAlpha *= a;
      ctx.fillStyle = "#2a1c10";
      ctx.beginPath();
      make();
      ctx.fill();
      ctx.restore();
    };
    if (kind === "hat") {
      paint("#f6dc9a", "#d9a94e", () => ctx.ellipse(0, 0, 20, 5.2, 0, 0, TAU), [-20, -5, 20, 6]);
      shade(() => ctx.ellipse(0, 0.6, 11.5, 3, 0, 0, TAU));
      paint("#f8e3ad", "#dcae58", () => {
        ctx.moveTo(-10.5, 0);
        ctx.bezierCurveTo(-10.5, -9, -8, -15.5, 0, -15.5);
        ctx.bezierCurveTo(8, -15.5, 10.5, -9, 10.5, 0);
        ctx.quadraticCurveTo(0, 3, -10.5, 0);
      });
      paint("#e8806a", "#c65a48", () => {
        ctx.moveTo(-10.6, -1);
        ctx.quadraticCurveTo(0, 2.2, 10.6, -1);
        ctx.lineTo(10.4, -4.4);
        ctx.quadraticCurveTo(0, -1.2, -10.4, -4.4);
        ctx.closePath();
      }, [-10, -5, 10, 2]);
      shine(-4, -10.5, 3.2, 1.8);
    } else if (kind === "leaf") {
      ctx.save();
      ctx.strokeStyle = "#5f8f4e";
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.moveTo(-6, 6);
      ctx.quadraticCurveTo(-5, -2, -2, -9);
      ctx.stroke();
      ctx.restore();
      paint("#a6d67c", "#4f9a55", () => {
        ctx.moveTo(-23, -8);
        ctx.bezierCurveTo(-12, -26, 8, -27, 23, -12);
        ctx.bezierCurveTo(8, -6, -8, -4, -23, -8);
      }, [-22, -28, 22, -4]);
      ctx.save();
      ctx.globalAlpha *= 0.4;
      ctx.strokeStyle = "#e3f4c8";
      ctx.lineWidth = 1.1;
      ctx.beginPath();
      ctx.moveTo(-21, -9);
      ctx.quadraticCurveTo(0, -17, 21, -12.5);
      ctx.stroke();
      ctx.restore();
      shine(-6, -18, 5, 1.8, 0.25);
    } else if (kind === "scarf") {
      paint("#ef8f7c", "#c9564c", () => {
        ctx.moveTo(-11.5, -1);
        ctx.bezierCurveTo(-11.5, -10, -8, -16.5, 0, -16.5);
        ctx.bezierCurveTo(8, -16.5, 11.5, -10, 11.5, -1);
        ctx.closePath();
      });
      paint("#fff8ee", "#e9d8c4", () => ctx.roundRect(-13, -4, 26, 6.4, 3.2), [-13, -4, 13, 3]);
      paint("#fffaf2", "#e6d5c0", () => ctx.arc(0, -19, 4.4, 0, TAU), [-4, -23, 4, -15]);
      shine(-4.5, -11.5, 3, 1.7, 0.3);
    } else if (kind === "nightcap") {
      paint("#a9b4ee", "#6f7bcf", () => {
        ctx.moveTo(-11.5, -1);
        ctx.bezierCurveTo(-9, -17, 2, -21, 15, -14.5);
        ctx.bezierCurveTo(8, -11, 10.5, -6, 11.5, -1);
        ctx.closePath();
      });
      paint("#fffaf2", "#e3d6ec", () => ctx.arc(15.5, -14, 3.9, 0, TAU), [12, -18, 19, -10]);
      paint("#fff8ee", "#e4d9ea", () => ctx.roundRect(-13, -4, 26, 6.4, 3.2), [-13, -4, 13, 3]);
      shine(-4, -11, 3, 1.6, 0.3);
    }
    ctx.restore();
  }
  var World = class {
    constructor({ seed = 1, base = "sprites/", rigs = null, photos = null } = {}) {
      this.seed = seed;
      this.base = base;
      this.rigs = rigs;
      this.photos = photos;
      this.chars = [];
      this.props = [];
      this.drops = [];
      this.W = 400;
      this.ground = () => 300;
      this.mood = "sunny";
      this.time = 0;
      this.acc = 0;
      this.poi = null;
      this.rand = makeRng(seed ^ 2654435769);
    }
    // members: [{ id, kind, move, size, d, home (0..1), low, high (0..1), leaderId, index, spacing (0..1) }]
    // roost: { x, y } in scene pixels, the spot in the picture where bats hang (optional).
    setCast(members, { W, ground, sizeOf: sizeOf2, roost = null }) {
      const old = new Map(this.chars.map((c) => [c.id, c]));
      const oldW = this.W;
      this.W = W;
      this.ground = ground;
      this.chars = members.map((m) => {
        const bat = this.rigs && this.rigs[m.id] && this.rigs[m.id].plan === "bat";
        const size = sizeOf2(m) * (bat ? 0.62 : 1), home = bat && roost && !(this.photos && this.photos.has(m.id)) ? { x: roost.x + m.index * size * 0.55, h: Math.max(size * 0.5, ground(m.d) - roost.y) } : null;
        const spec = {
          id: m.id,
          kind: m.kind,
          move: m.leaderMove || m.move,
          size,
          d: m.d,
          low: m.low * W,
          high: m.high * W,
          slot: m.index,
          spacing: m.spacing * W,
          x: home ? home.x : clamp((m.home + m.spacing * m.index) * W, 0, W),
          facing: m.index % 2 ? -1 : 1,
          roost: home
        };
        const c = old.get(m.id);
        if (c && (c.photo ? !!(this.photos && this.photos.has(m.id)) : c.rig === (this.rigs && this.rigs[m.id] || c.rig))) {
          const rel = c.x / (oldW || W);
          Object.assign(c, { d: m.d, low: spec.low, high: spec.high, spacing: spec.spacing, roost: home });
          c.x = home && !c.airborne && !c.plan ? home.x : rel * W;
          if (c.plan) c.plan.x = c.plan.back && home ? home.x : c.plan.x / (oldW || W) * W;
          c.resize(size);
          return c;
        }
        return new Character(this, spec);
      });
      for (const [i, m] of members.entries()) this.chars[i].leader = m.index ? this.chars.find((c) => c.id === m.leaderId) || null : null;
    }
    setMood(mood) {
      if (mood !== this.mood) {
        this.mood = mood;
        this.props = [];
        for (const c of this.chars) if (c.accessoryOn) c.accessoryOn = false;
      }
    }
    // A leader decides; its followers do the same a moment later, beside it.
    direct(leader, what, x) {
      const group = this.chars.filter((c) => c === leader || c.leader === leader);
      for (const c of group) {
        const last3 = Math.max(...group.map((k) => k.slot)), right = what === "go" && x > leader.x;
        const delay = right ? 0.35 * (last3 - c.slot) + (c.slot === last3 ? 0 : c.rand() * 0.2) : c === leader ? 0 : 0.35 * c.slot + c.rand() * 0.3;
        if (what === "go") c.goTo(x + c.spacing * c.slot, "rest", delay);
        else if (c === leader) c.act(what);
        else if (c.state === "sleep" && what !== "sleep") continue;
        else {
          c.plan = null;
          c.act(what === "special" && c.rand() < 0.5 ? "eat" : what);
          if (what === "sleep") c.hold = leader.hold - 0.3 * c.slot;
        }
      }
    }
    // Everyone goes to a place, then does something there. Used by the hidden spots and by taps on the ground.
    sendAll(x, then, instant, trick = null) {
      this.poi = { x, t: this.time };
      for (const c of this.chars) {
        const tx = clamp(x, c.low, c.high) + c.spacing * c.slot;
        if (instant) {
          if (c.roost) {
            c.plan = null;
            continue;
          }
          c.x = tx;
          c.plan = null;
          c.vx = 0;
          c.setState("rest");
        } else {
          if (c.state === "sleep") c.setState("rest");
          c.pose = null;
          const lead = c.leader || c, last3 = this.chars.reduce((n, k) => k === lead || k.leader === lead ? Math.max(n, k.slot) : n, 0);
          const right = clamp(x, lead.low, lead.high) > lead.x, order = right ? last3 - c.slot : c.slot;
          c.goTo(tx, then, order ? 0.3 * order + c.rand() * 0.25 : c.rand() * 0.15, trick);
        }
      }
    }
    poke(id) {
      const c = this.chars.find((k) => k.id === id);
      if (c) {
        c.poke();
        this.poi = { x: c.x, t: this.time };
      }
    }
    // What an animal is looking at: a fresh tap, or the nearest animal that is on the move.
    interest(me) {
      if (this.poi && this.time - this.poi.t < 2.5) return this.poi.x;
      let best = null, bd = Infinity;
      for (const c of this.chars) if (c !== me && (Math.abs(c.vx) > 2 || c.airborne)) {
        const d = Math.abs(c.x - me.x);
        if (d < bd) {
          bd = d;
          best = c.x;
        }
      }
      return best;
    }
    // A puff of little painted bits around an animal: water, leaves, petals or stars (sizes are shares of the animal's size).
    burst(c, kind, n) {
      const b = BITS[kind], box = c.box(), s = c.size;
      for (let i = 0; i < n; i++) {
        const r = this.rand(), r2 = this.rand(), r3 = this.rand(), fromAbove = kind === "leaf";
        this.drops.push({
          kind,
          s,
          t: 0,
          ph: r * 9,
          rot: r2 * TAU,
          vr: (r3 - 0.5) * (kind === "water" ? 0 : 7),
          col: b.cols[i % b.cols.length],
          x: c.x + (r - 0.5) * s * (fromAbove ? 1.3 : 0.6),
          y: fromAbove ? box.top - s * (0.5 + r2 * 0.5) : kind === "water" ? box.bottom - s * 0.05 : box.top + s * 0.25,
          vx: fromAbove ? (r3 - 0.5) * s * 0.3 : (r - 0.5) * s * b.spread,
          vy: fromAbove ? s * 0.2 : -(0.4 + r2 * 0.6) * s * b.up
        });
      }
    }
    splash(c) {
      const b = c.box();
      for (let i = 0; i < 8; i++) this.drops.push({ x: c.x + (this.rand() - 0.5) * c.size * 0.5, y: b.top + c.size * 0.3, vx: (this.rand() - 0.5) * c.size * 3, vy: -this.rand() * c.size * 2.2, t: 0 });
    }
    // Puts every animal straight into its finished pose without letting time pass. Needed when a scene first
    // appears and whenever the scene is kept still: with no time passing, nothing would ease into place.
    settle() {
      SNAP = true;
      try {
        for (const c of this.chars) c.update(0);
      } finally {
        SNAP = false;
      }
    }
    step(seconds) {
      this.acc += seconds;
      let n = 0;
      while (this.acc >= STEP - 1e-9 && n < 600) {
        this.acc -= STEP;
        this.tick(STEP);
        n++;
      }
      if (n === 600) this.acc = 0;
    }
    tick(dt) {
      this.time += dt;
      for (const c of this.chars) c.update(dt);
      for (const p of this.props) {
        p.t += dt;
        p.vy += 900 * (p.s / 40) * dt;
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        p.rot += p.vr * dt;
        if (p.y > p.ground - p.s * 0.2) {
          p.y = p.ground - p.s * 0.2;
          p.vy *= -0.35;
          p.vx *= 0.6;
          p.vr *= 0.5;
        }
      }
      this.props = this.props.filter((p) => p.t < 1.6);
      for (const d of this.drops) {
        const b = BITS[d.kind];
        d.t += dt;
        d.vy += (b ? b.g * d.s : 1400) * dt;
        d.x += (d.vx + (b && b.sway ? Math.sin(d.t * 7 + d.ph) * b.sway * d.s : 0)) * dt;
        d.y += d.vy * dt;
        if (b) {
          d.rot += d.vr * dt;
          if (b.drag) {
            d.vx *= Math.exp(-b.drag * dt);
            d.vy *= Math.exp(-b.drag * dt);
          }
        }
      }
      this.drops = this.drops.filter((d) => d.t < (BITS[d.kind] ? BITS[d.kind].life : 0.6));
    }
    draw(ctx) {
      const lying = (p) => p.t > 0.45;
      for (const p of this.props) if (lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, clamp(1.6 - p.t, 0, 1));
      for (const c of [...this.chars].sort((a, b) => a.d + (a.dz || 0) * 0.01 - b.d - (b.dz || 0) * 0.01)) c.draw(ctx);
      for (const p of this.props) if (!lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, clamp(1.6 - p.t, 0, 1));
      if (this.drops.length) {
        ctx.save();
        for (const d of this.drops) {
          const b = BITS[d.kind];
          if (!b) {
            ctx.fillStyle = "#cfe9ff";
            ctx.globalAlpha = 1 - d.t / 0.6;
            ctx.beginPath();
            ctx.arc(d.x, d.y, 2, 0, TAU);
            ctx.fill();
            continue;
          }
          ctx.save();
          ctx.globalAlpha = clamp((b.life - d.t) / (b.life * 0.4), 0, 1);
          ctx.translate(d.x, d.y);
          ctx.rotate(d.rot);
          ctx.scale(d.s, d.s);
          ctx.fillStyle = d.col;
          ctx.beginPath();
          if (d.kind === "water") ctx.arc(0, 0, 0.035, 0, TAU);
          else if (d.kind === "leaf") ctx.ellipse(0, 0, 0.075, 0.032, 0, 0, TAU);
          else if (d.kind === "petal") ctx.ellipse(0, 0, 0.045, 0.028, 0, 0, TAU);
          else for (let i = 0; i < 8; i++) {
            const r = i % 2 ? 0.022 : 0.06, a = i / 8 * TAU;
            ctx[i ? "lineTo" : "moveTo"](Math.cos(a) * r, Math.sin(a) * r);
          }
          ctx.fill();
          ctx.restore();
        }
        ctx.restore();
      }
    }
    // What the page needs to place buttons and name tags, and what tests read.
    info() {
      return this.chars.map((c) => {
        const b = c.box();
        return {
          id: c.id,
          x: c.x,
          top: b.top,
          bottom: b.bottom,
          size: c.size,
          d: c.d,
          state: c.plan && c.plan.started ? "move" : c.state,
          facing: c.facing,
          y: c.y,
          airborne: c.airborne,
          vx: c.vx,
          rig: c.rig.plan,
          accessory: c.accessoryOn,
          leader: c.leader ? c.leader.id : null,
          asleep: c.asleep,
          roost: c.roost ? c.roost.x : null,
          gear: c.body.gear != null ? c.body.gear : null,
          trick: c.trick ? c.trick.kind : null
        };
      });
    }
  };
  function whenPicturesChange(fn) {
    onPicture = fn;
  }

  // js/data/rigs.js
  var RIGS = { "alala": { "cells": { "0": [0.109, 0.039, 0.887, 0.961], "3": [0.059, 0.043, 0.941, 0.961], "4": [0.039, 0.18, 0.961, 0.961], "5": [0.082, 0.039, 0.914, 0.957] }, "parts": { "body": [0, 302, 285, 209], "bodyShut": [287, 302, 285, 209], "leg": [0, 513, 137, 201], "legFar": [139, 513, 137, 201], "tail": [278, 513, 202, 148], "wing": [0, 0, 202, 300], "wingFar": [204, 0, 202, 300], "wingFold": [408, 0, 169, 292] }, "plan": "bird" }, "bat-flyingfox": { "cells": { "0": [0.211, 0.039, 0.789, 0.961], "3": [0.238, 0.039, 0.758, 0.961], "4": [0.043, 0.094, 0.961, 0.961], "5": [0.219, 0.039, 0.785, 0.961] }, "parts": { "body": [0, 302, 259, 201], "bodyShut": [261, 302, 259, 201], "extra": [0, 505, 263, 123], "leg": [265, 505, 55, 118], "wing": [140, 0, 184, 210], "wingFar": [326, 0, 184, 210], "wingFold": [0, 0, 138, 300] }, "plan": "bat" }, "bat-painted": { "cells": { "0": [0.215, 0.043, 0.781, 0.961], "3": [0.039, 0.195, 0.957, 0.957], "4": [0.039, 0.32, 0.961, 0.957], "5": [0.215, 0.039, 0.785, 0.961] }, "parts": { "body": [0, 302, 239, 211], "bodyShut": [241, 302, 239, 211], "extra": [0, 515, 229, 121], "leg": [482, 302, 74, 127], "wing": [0, 0, 206, 300], "wingFar": [208, 0, 206, 300], "wingFold": [416, 0, 97, 260] }, "plan": "bat" }, "bat-spectacled": { "cells": { "0": [0.238, 0.039, 0.754, 0.961], "3": [0.246, 0.039, 0.754, 0.961], "4": [0.039, 0.199, 0.961, 0.961], "5": [0.246, 0.039, 0.75, 0.957] }, "parts": { "body": [258, 302, 254, 210], "bodyShut": [0, 302, 256, 211], "extra": [0, 515, 198, 102], "leg": [514, 302, 87, 115], "wing": [129, 0, 229, 263], "wingFar": [360, 0, 229, 263], "wingFold": [0, 0, 127, 300] }, "plan": "bat" }, "bat-white": { "cells": { "0": [0.129, 0.043, 0.863, 0.961], "3": [0.141, 0.039, 0.859, 0.961], "4": [0.039, 0.266, 0.961, 0.961], "5": [0.137, 0.043, 0.867, 0.961] }, "parts": { "body": [266, 302, 266, 237], "bodyShut": [0, 302, 264, 238], "extra": [0, 542, 286, 147], "leg": [288, 542, 92, 109], "wing": [135, 0, 200, 249], "wingFar": [337, 0, 200, 249], "wingFold": [0, 0, 133, 300] }, "plan": "bat" }, "bluesided": { "cells": { "0": [0.043, 0.113, 0.961, 0.961], "3": [0.039, 0.258, 0.957, 0.961], "4": [0.039, 0.254, 0.961, 0.961], "5": [0.039, 0.461, 0.961, 0.961] }, "parts": { "arm": [0, 0, 154, 259], "armFar": [156, 0, 154, 259], "body": [0, 261, 297, 238], "bodyShut": [299, 261, 300, 237], "foot": [70, 501, 265, 170], "footFar": [337, 501, 265, 170], "shin": [601, 261, 68, 224], "shinFar": [0, 501, 68, 224], "thigh": [312, 0, 106, 240], "thighFar": [420, 0, 106, 240] }, "plan": "frog" }, "capy-guineapig": { "cells": { "0": [0.039, 0.352, 0.926, 0.961], "3": [0.039, 0.41, 0.957, 0.961], "4": [0.113, 0.043, 0.879, 0.961], "5": [0.043, 0.312, 0.961, 0.961] }, "parts": { "back": [234, 211, 132, 183], "backFar": [368, 211, 132, 183], "body": [0, 0, 300, 209], "extra": [0, 419, 113, 130], "front": [502, 211, 89, 169], "frontFar": [593, 211, 89, 169], "head": [302, 0, 232, 206], "headShut": [0, 211, 232, 206] }, "plan": "quad" }, "capy-mara": { "cells": { "0": [0.164, 0.043, 0.836, 0.961], "3": [0.039, 0.25, 0.953, 0.961], "4": [0.043, 0.246, 0.957, 0.961], "5": [0.039, 0.152, 0.957, 0.957] }, "parts": { "back": [375, 0, 110, 243], "backFar": [487, 0, 110, 243], "body": [74, 281, 300, 180], "extra": [376, 281, 115, 73], "front": [599, 0, 72, 242], "frontFar": [0, 281, 72, 242], "head": [0, 0, 186, 279], "headShut": [188, 0, 185, 279] }, "plan": "quad" }, "glass-balionotus": { "cells": { "0": [0.039, 0.176, 0.957, 0.957], "3": [0.043, 0.34, 0.961, 0.961], "4": [0.043, 0.07, 0.957, 0.961], "5": [0.039, 0.438, 0.957, 0.961] }, "parts": { "arm": [0, 0, 105, 262], "armFar": [107, 0, 105, 262], "body": [0, 264, 298, 257], "bodyShut": [214, 0, 298, 258], "foot": [80, 523, 300, 152], "footFar": [382, 523, 300, 152], "shin": [572, 264, 78, 202], "shinFar": [0, 523, 78, 202], "thigh": [300, 264, 134, 218], "thighFar": [436, 264, 134, 218] }, "plan": "frog" }, "glass-manduriacu": { "cells": { "0": [0.039, 0.164, 0.961, 0.961], "3": [0.039, 0.328, 0.961, 0.961], "4": [0.066, 0.039, 0.934, 0.961], "5": [0.043, 0.43, 0.961, 0.961] }, "parts": { "arm": [0, 280, 127, 261], "armFar": [129, 280, 127, 261], "body": [0, 0, 300, 278], "bodyShut": [302, 0, 299, 277], "foot": [79, 543, 236, 131], "footFar": [317, 543, 236, 131], "shin": [546, 280, 77, 226], "shinFar": [0, 543, 77, 226], "thigh": [258, 280, 142, 245], "thighFar": [402, 280, 142, 245] }, "plan": "frog" }, "glass-mashpi": { "cells": { "0": [0.039, 0.215, 0.961, 0.961], "3": [0.039, 0.383, 0.961, 0.961], "4": [0.039, 0.039, 0.961, 0.961], "5": [0.039, 0.492, 0.961, 0.957] }, "parts": { "arm": [0, 268, 97, 261], "armFar": [99, 268, 97, 261], "body": [0, 0, 300, 266], "bodyShut": [302, 0, 299, 266], "foot": [0, 531, 270, 148], "footFar": [272, 531, 270, 148], "shin": [462, 268, 70, 203], "shinFar": [534, 268, 70, 203], "thigh": [198, 268, 130, 219], "thighFar": [330, 268, 130, 219] }, "plan": "frog" }, "glass-nouns": { "cells": { "0": [0.043, 0.273, 0.961, 0.961], "3": [0.039, 0.281, 0.961, 0.961], "4": [0.039, 0.129, 0.961, 0.961], "5": [0.039, 0.52, 0.961, 0.961] }, "parts": { "arm": [0, 266, 124, 254], "armFar": [126, 266, 124, 254], "body": [0, 0, 300, 264], "bodyShut": [302, 0, 300, 264], "foot": [0, 522, 272, 132], "footFar": [274, 522, 272, 132], "shin": [530, 266, 83, 207], "shinFar": [615, 266, 83, 207], "thigh": [252, 266, 137, 240], "thighFar": [391, 266, 137, 240] }, "plan": "frog" }, "golden": { "cells": { "0": [0.055, 0.043, 0.941, 0.957], "3": [0.039, 0.199, 0.961, 0.957], "4": [0.039, 0.164, 0.961, 0.957], "5": [0.039, 0.254, 0.961, 0.961] }, "parts": { "arm": [0, 0, 104, 295], "armFar": [106, 0, 104, 295], "body": [0, 297, 299, 246], "bodyShut": [301, 297, 300, 246], "foot": [85, 545, 284, 152], "footFar": [371, 545, 284, 152], "shin": [603, 297, 83, 239], "shinFar": [0, 545, 83, 239], "thigh": [212, 0, 137, 253], "thighFar": [351, 0, 137, 253] }, "plan": "frog" }, "golfodulcean": { "cells": { "0": [0.039, 0.254, 0.961, 0.961], "3": [0.039, 0.336, 0.961, 0.957], "4": [0.043, 0.273, 0.961, 0.961], "5": [0.043, 0.477, 0.961, 0.961] }, "parts": { "arm": [0, 0, 101, 244], "armFar": [103, 0, 101, 244], "body": [0, 246, 300, 195], "bodyShut": [302, 246, 300, 195], "foot": [0, 443, 237, 118], "footFar": [239, 443, 237, 118], "shin": [460, 0, 73, 206], "shinFar": [535, 0, 73, 206], "thigh": [206, 0, 125, 226], "thighFar": [333, 0, 125, 226] }, "plan": "frog" }, "harlequin": { "cells": { "0": [0.098, 0.039, 0.902, 0.961], "3": [0.043, 0.238, 0.961, 0.961], "4": [0.039, 0.07, 0.961, 0.957], "5": [0.039, 0.363, 0.961, 0.961] }, "parts": { "arm": [0, 0, 119, 292], "armFar": [121, 0, 119, 292], "body": [242, 0, 300, 279], "bodyShut": [0, 294, 299, 277], "foot": [81, 573, 262, 157], "footFar": [345, 573, 262, 157], "shin": [597, 294, 79, 236], "shinFar": [0, 573, 79, 236], "thigh": [301, 294, 146, 255], "thighFar": [449, 294, 146, 255] }, "plan": "frog" }, "koala-joey": { "cells": { "0": [0.062, 0.039, 0.938, 0.961], "3": [0.09, 0.039, 0.906, 0.961], "4": [0.043, 0.211, 0.961, 0.957], "5": [0.113, 0.039, 0.887, 0.961] }, "parts": { "back": [272, 0, 168, 267], "backFar": [442, 0, 168, 267], "body": [0, 0, 270, 282], "extra": [302, 532, 156, 147], "front": [0, 284, 111, 246], "frontFar": [113, 284, 111, 246], "head": [226, 284, 299, 235], "headShut": [0, 532, 300, 234] }, "plan": "quad", "style": "joey" }, "koala-nsw": { "cells": { "0": [0.141, 0.043, 0.859, 0.957], "3": [0.098, 0.039, 0.895, 0.957], "4": [0.043, 0.152, 0.961, 0.961], "5": [0.137, 0.039, 0.863, 0.961] }, "parts": { "back": [0, 0, 148, 239], "backFar": [150, 0, 148, 239], "body": [0, 459, 275, 180], "extra": [277, 459, 161, 135], "front": [300, 0, 126, 237], "frontFar": [428, 0, 126, 237], "head": [0, 241, 300, 216], "headShut": [302, 241, 299, 216] }, "plan": "quad" }, "koala-qld": { "cells": { "0": [0.062, 0.039, 0.934, 0.961], "3": [0.07, 0.039, 0.926, 0.957], "4": [0.039, 0.238, 0.957, 0.961], "5": [0.141, 0.043, 0.863, 0.961] }, "parts": { "back": [0, 0, 162, 267], "backFar": [164, 0, 162, 267], "body": [0, 497, 269, 186], "extra": [271, 497, 209, 186], "front": [328, 0, 110, 251], "frontFar": [440, 0, 110, 251], "head": [302, 269, 300, 225], "headShut": [0, 269, 300, 226] }, "plan": "quad" }, "koala-vic": { "cells": { "0": [0.082, 0.039, 0.918, 0.961], "3": [0.137, 0.039, 0.859, 0.961], "4": [0.039, 0.203, 0.961, 0.961], "5": [0.148, 0.039, 0.848, 0.961] }, "parts": { "back": [0, 0, 174, 264], "backFar": [176, 0, 174, 264], "body": [0, 486, 280, 196], "extra": [282, 486, 150, 176], "front": [352, 0, 135, 253], "frontFar": [489, 0, 135, 253], "head": [302, 266, 295, 216], "headShut": [0, 266, 300, 218] }, "plan": "quad" }, "lemurleaf": { "cells": { "0": [0.043, 0.18, 0.957, 0.961], "3": [0.043, 0.277, 0.961, 0.957], "4": [0.117, 0.039, 0.879, 0.957], "5": [0.043, 0.469, 0.957, 0.961] }, "parts": { "arm": [0, 0, 105, 252], "armFar": [107, 0, 105, 252], "body": [0, 254, 291, 205], "bodyShut": [293, 254, 293, 205], "foot": [0, 461, 300, 165], "footFar": [302, 461, 300, 165], "shin": [309, 0, 46, 226], "shinFar": [452, 0, 46, 226], "thigh": [214, 0, 93, 226], "thighFar": [357, 0, 93, 226] }, "plan": "frog" }, "panda-chinese-red": { "cells": { "0": [0.156, 0.039, 0.84, 0.961], "3": [0.074, 0.125, 0.918, 0.961], "4": [0.219, 0.039, 0.781, 0.961], "5": [0.039, 0.41, 0.961, 0.961] }, "parts": { "back": [460, 0, 140, 208], "backFar": [0, 221, 140, 208], "body": [396, 221, 300, 180], "extra": [0, 431, 277, 164], "front": [142, 221, 125, 189], "frontFar": [269, 221, 125, 189], "head": [0, 0, 228, 219], "headShut": [230, 0, 228, 219] }, "plan": "quad", "tail": true }, "panda-giant": { "cells": { "0": [0.137, 0.039, 0.859, 0.961], "3": [0.156, 0.043, 0.84, 0.961], "4": [0.039, 0.074, 0.961, 0.961], "5": [0.051, 0.039, 0.949, 0.961] }, "parts": { "back": [0, 0, 197, 275], "backFar": [199, 0, 197, 275], "body": [157, 531, 300, 229], "extra": [398, 0, 159, 267], "front": [494, 277, 155, 248], "frontFar": [0, 531, 155, 248], "head": [0, 277, 245, 252], "headShut": [247, 277, 245, 252] }, "plan": "quad" }, "panda-qinling": { "cells": { "0": [0.254, 0.191, 0.91, 0.961], "3": [0.113, 0.039, 0.887, 0.961], "4": [0.164, 0.316, 0.895, 0.961], "5": [0.039, 0.234, 0.961, 0.961] }, "parts": { "back": [0, 507, 151, 231], "backFar": [153, 507, 151, 231], "body": [312, 0, 300, 254], "extra": [523, 264, 142, 239], "front": [0, 0, 154, 262], "frontFar": [156, 0, 154, 262], "head": [263, 264, 258, 240], "headShut": [0, 264, 261, 241] }, "plan": "quad" }, "panda-red": { "cells": { "0": [0.199, 0.043, 0.793, 0.961], "3": [0.066, 0.043, 0.93, 0.957], "4": [0.207, 0.039, 0.789, 0.961], "5": [0.039, 0.387, 0.957, 0.961] }, "parts": { "back": [0, 0, 140, 228], "backFar": [142, 0, 140, 228], "body": [0, 436, 296, 193], "extra": [298, 436, 300, 170], "front": [284, 0, 115, 222], "frontFar": [401, 0, 115, 222], "head": [0, 230, 226, 204], "headShut": [228, 230, 226, 204] }, "plan": "quad", "tail": true }, "sihek": { "cells": { "0": [0.039, 0.059, 0.961, 0.961], "3": [0.039, 0.137, 0.957, 0.961], "4": [0.074, 0.039, 0.922, 0.957], "5": [0.074, 0.043, 0.922, 0.961] }, "parts": { "body": [0, 302, 285, 229], "bodyShut": [287, 302, 285, 229], "leg": [574, 302, 104, 125], "legFar": [0, 533, 104, 125], "tail": [106, 533, 213, 103], "wing": [0, 0, 219, 300], "wingFar": [221, 0, 219, 300], "wingFold": [442, 0, 175, 271] }, "plan": "bird" }, "sloth-maned": { "cells": { "0": [0.039, 0.238, 0.957, 0.961], "3": [0.039, 0.133, 0.961, 0.961], "4": [0.039, 0.336, 0.961, 0.961], "5": [0.043, 0.113, 0.961, 0.961] }, "parts": { "back": [260, 0, 129, 248], "backFar": [391, 0, 129, 248], "body": [0, 503, 300, 217], "extra": [302, 503, 144, 169], "front": [0, 0, 128, 281], "frontFar": [130, 0, 128, 281], "head": [0, 283, 239, 218], "headShut": [241, 283, 240, 218] }, "plan": "quad", "style": "sloth" }, "sloth-pygmy": { "cells": { "0": [0.039, 0.102, 0.961, 0.961], "3": [0.043, 0.039, 0.961, 0.957], "4": [0.039, 0.371, 0.961, 0.961], "5": [0.039, 0.105, 0.961, 0.961] }, "parts": { "back": [220, 0, 133, 225], "backFar": [355, 0, 133, 225], "body": [0, 274, 300, 193], "extra": [226, 469, 170, 173], "front": [0, 0, 108, 272], "frontFar": [110, 0, 108, 272], "head": [302, 274, 222, 187], "headShut": [0, 469, 224, 186] }, "plan": "quad", "style": "sloth" }, "sloth-southern-maned": { "cells": { "0": [0.039, 0.078, 0.961, 0.957], "3": [0.09, 0.039, 0.91, 0.957], "4": [0.043, 0.395, 0.961, 0.961], "5": [0.074, 0.039, 0.926, 0.961] }, "parts": { "back": [302, 253, 117, 199], "backFar": [421, 253, 117, 199], "body": [0, 253, 300, 209], "extra": [540, 253, 126, 133], "front": [0, 0, 102, 251], "frontFar": [104, 0, 102, 251], "head": [208, 0, 220, 219], "headShut": [430, 0, 220, 219] }, "plan": "quad", "style": "sloth" }, "snake-kingcobra": { "cells": { "0": [0.082, 0.039, 0.914, 0.957], "3": [0.039, 0.496, 0.957, 0.961], "4": [0.133, 0.039, 0.859, 0.961], "5": [0.039, 0.359, 0.957, 0.957] }, "parts": { "extra": [0, 232, 236, 88], "head": [0, 0, 164, 230], "headShut": [166, 0, 164, 230], "headTongue": [332, 0, 186, 230], "strip": [238, 232, 300, 53], "tailTip": [0, 322, 251, 53] }, "plan": "snake" }, "snake-racer": { "cells": { "0": [0.039, 0.188, 0.957, 0.961], "3": [0.039, 0.516, 0.957, 0.957], "4": [0.039, 0.492, 0.961, 0.961], "5": [0.039, 0.406, 0.957, 0.961] }, "parts": { "extra": [0, 125, 283, 96], "head": [255, 0, 214, 121], "headShut": [471, 0, 210, 120], "headTongue": [0, 0, 253, 123], "strip": [0, 223, 300, 53], "tailTip": [285, 125, 262, 54] }, "plan": "snake" }, "snake-roundisland": { "cells": { "0": [0.051, 0.043, 0.949, 0.957], "3": [0.039, 0.512, 0.957, 0.961], "4": [0.277, 0.039, 0.723, 0.957], "5": [0.039, 0.355, 0.961, 0.957] }, "parts": { "extra": [0, 105, 267, 92], "head": [0, 0, 217, 103], "headShut": [219, 0, 217, 103], "headTongue": [438, 0, 238, 103], "strip": [269, 105, 300, 55], "tailTip": [0, 199, 259, 54] }, "plan": "snake" }, "snake-sfgarter": { "cells": { "0": [0.043, 0.113, 0.961, 0.957], "3": [0.039, 0.52, 0.961, 0.957], "4": [0.039, 0.66, 0.961, 0.961], "5": [0.043, 0.309, 0.961, 0.961] }, "parts": { "extra": [290, 126, 281, 101], "head": [0, 0, 262, 124], "headShut": [264, 0, 260, 124], "headTongue": [0, 126, 288, 124], "strip": [288, 252, 300, 76], "tailTip": [0, 252, 286, 77] }, "plan": "snake" } };

  // js/data/photos.js
  var PHOTOS = { "animals": ["alala", "bat-flyingfox", "bat-painted", "bat-spectacled", "bat-white", "bluesided", "capy-guineapig", "capy-mara", "glass-balionotus", "glass-manduriacu", "glass-mashpi", "glass-nouns", "golden", "golfodulcean", "harlequin", "koala-joey", "koala-nsw", "koala-qld", "koala-vic", "lemurleaf", "panda-chinese-red", "panda-giant", "panda-qinling", "panda-red", "sihek", "sloth-maned", "sloth-pygmy", "sloth-southern-maned", "snake-kingcobra", "snake-racer", "snake-roundisland", "snake-sfgarter"], "lands": ["antigua", "atlantic", "caribbean", "choco", "costarica", "escudo", "eucalypt", "golfodulce", "hawaii", "himalaya", "moleques", "palmyra", "panama", "patagonia", "qinling", "roundisland", "sfpeninsula", "sichuan", "thai", "wettropics"] };

  // js/scene.js
  var SPOT_ACTIONS = ["special", "eat", "hop", "rest"];
  function spotTrick(name) {
    const n = String(name).toLowerCase();
    if (/stream|creek|river|lagoon|pond|water|shore|beach/.test(n)) return "splash";
    if (/tree|palm|bamboo|branch|conifer|reeds|pine|banana|trunk|coffee|cecropia/.test(n)) return "shake";
    if (/bush|shrub|fern|flower|grass|leaves|heliconia|tussock/.test(n)) return "peek";
    return "twirl";
  }
  var TRICK_LINES = {
    splash: "Splash! The animals play in the water.",
    shake: "Rustle! Leaves flutter down from above.",
    peek: "Peekaboo! The animals hide, then pop up.",
    twirl: "Ta-da! The animals spin right round."
  };
  var reduced = () => !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
  var still = () => S.calm || S.speed <= 0;
  var gentle = () => reduced();
  var clamp2 = (v, a, b) => Math.max(a, Math.min(b, v));
  var SPRITES = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/";
  var sc = null;
  var badLands = /* @__PURE__ */ new Set();
  var clock = { auto: !(typeof window !== "undefined" && window.__wfManualClock), t: 0 };
  var groupKey = (s) => s.kind === "Wildcard" || !s.kind ? "id:" + s.id : "kind:" + s.kind;
  var SPECIES_SIZE = { "panda-red": 0.72, "panda-chinese-red": 0.72 };
  var isBat = (s) => !!(RIGS[s.id] && RIGS[s.id].plan === "bat");
  function makeMembers(list, landId) {
    const groups = [];
    for (const s of list) {
      const g = groups.find((x) => groupKey(x[0]) === groupKey(s));
      if (g) g.push(s);
      else groups.push([s]);
    }
    const depths = groups.length <= 1 ? [1] : groups.length === 2 ? [1, 0.5] : [1, 0.62, 0.3];
    const walkers = groups.filter((g) => !isBat(g[0])), roost = groups.length > walkers.length ? ROOSTS[landId] : null;
    const out = [];
    groups.forEach((group, g) => {
      const d = depths[Math.min(g, depths.length - 1)], shrink = group.length === 1 ? 1 : group.length === 2 ? 0.85 : 0.75;
      const size = (70 + 80 * d) * shrink, share = size / 430, spacing = share * 1.1, m = share * 0.62 + 0.02, span = spacing * (group.length - 1);
      let low = m, high = Math.max(low, 1 - m - span), home = low + (high - low) * (g + 0.5) / groups.length;
      const w = walkers.indexOf(group);
      if (w >= 0 && (walkers.length > 1 || roost)) {
        let a = w / walkers.length, b = (w + 1) / walkers.length;
        if (roost && walkers.length === 1) {
          if (roost[0] > 0.5) b = roost[0] - 0.1;
          else a = roost[0] + 0.1;
        }
        low = Math.max(low, a + share * 0.5);
        high = Math.min(high, b - share * 0.5 - span);
        if (high < low) low = high = clamp2((low + high) / 2, m, Math.max(m, 1 - m - span));
        home = (low + high) / 2;
      }
      const leader = group[0];
      group.forEach((s, i) => out.push({
        s,
        id: s.id,
        kind: s.kind,
        move: s.move,
        leaderId: leader.id,
        leaderMove: leader.move,
        index: i,
        groupSize: group.length,
        home,
        low,
        high,
        spacing,
        d,
        size: size * (SPECIES_SIZE[s.id] || 1)
      }));
    });
    return out;
  }
  var SPOT_KEY = "wf-spots";
  function loadFound(key) {
    const v = store.get(SPOT_KEY, null);
    return new Set(v && v.key === key && Array.isArray(v.found) ? v.found.filter((n) => n >= 0 && n < 4) : []);
  }
  function sendTo(n, clientX) {
    if (!sc || !sc.land.spots[n]) return;
    const spot = sc.land.spots[n], firstTime = !sc.found.has(n);
    if (firstTime) {
      sc.found.add(n);
      store.set(SPOT_KEY, { key: sc.key, found: [...sc.found] });
      sparkle(n);
    }
    const then = n === 3 && sc.mood === "clearNight" ? "sleep" : SPOT_ACTIONS[n];
    sc.cmd = { spot: n, x: spot.x, at: sc.t, instant: still() };
    const box = clientX != null && sc.canvas ? sc.canvas.getBoundingClientRect() : null;
    const px = box ? clamp2(clientX - box.left, 0, sc.layout.W) : spot.x * sc.layout.W;
    sc.cmd.x = px / sc.layout.W;
    const quiet = still() || gentle(), trick = quiet ? null : spotTrick(spot.name);
    sc.world.sendAll(px, gentle() && then === "hop" ? "rest" : then, still(), trick);
    if (still()) sc.world.settle();
    const line = then === "sleep" ? "Shh. The animals settle down for a nap." : trick ? TRICK_LINES[trick] : `The animals are by ${String(spot.name).replace(/^(a|an) /i, "the ")}.`;
    toast(line);
    renderSpotsLine(firstTime ? spot.name : null, line);
    draw(true);
  }
  function toast(text) {
    const land = document.getElementById("land");
    if (!land) return;
    let el = document.getElementById("spotToast");
    if (!el) {
      el = document.createElement("div");
      el.id = "spotToast";
      el.setAttribute("aria-hidden", "true");
      el.style.cssText = "position:absolute;left:50%;top:10px;transform:translateX(-50%);max-width:92%;padding:6px 12px;border-radius:999px;background:rgba(10,20,14,.7);color:#fff;font:600 .8125rem/1.25 system-ui,sans-serif;text-align:center;pointer-events:none;z-index:9;transition:opacity .35s;opacity:0";
      land.appendChild(el);
    }
    el.textContent = text;
    el.style.opacity = "1";
    clearTimeout(toast.timer);
    toast.timer = setTimeout(() => {
      el.style.opacity = "0";
    }, 3e3);
  }
  function renderSpotsLine(found, show2) {
    const el = document.getElementById("spotsLine");
    if (!el || !sc) return;
    el.textContent = `Secret spots found: ${sc.found.size} of 4`;
    const live = document.getElementById("spotsLive");
    if (live && found) {
      live.textContent = "";
      setTimeout(() => {
        live.textContent = `You found a secret spot: ${found}. ${show2 || ""} Secret spots found: ${sc.found.size} of 4.`;
      }, 30);
    } else if (live && show2) {
      live.textContent = "";
      setTimeout(() => {
        live.textContent = show2;
      }, 30);
    }
  }
  function sparkle(n) {
    const box = document.getElementById("spots"), b = box && box.querySelector(`[data-spot="${n}"]`);
    if (!b) return;
    const sp = document.createElement("span");
    sp.className = "sparkle";
    sp.setAttribute("aria-hidden", "true");
    sp.innerHTML = '<svg viewBox="0 0 40 40"><path d="M20 2 L24 16 L38 20 L24 24 L20 38 L16 24 L2 20 L16 16Z" fill="#fff6b0" stroke="#7a5a00" stroke-width="1.5"/><circle cx="33" cy="8" r="3" fill="#fff6b0"/><circle cx="7" cy="31" r="2.4" fill="#fff6b0"/></svg>';
    b.appendChild(sp);
    setTimeout(() => sp.remove(), 1800);
  }
  var spotLabel = (name) => "Secret spot: " + String(name).replace(/^(a|an) /i, "the ");
  var sizeOf = (m) => m.size * Math.min(sc.layout.W, 760) / 430;
  var ROOSTS = { thai: [0.73, 0.57], eucalypt: [0.165, 0.615], caribbean: [0.125, 0.555], wettropics: [0.228, 0.6] };
  function roostNow() {
    const r = ROOSTS[sc.land.id], L = sc.layout;
    return r ? { x: r[0] * L.W, y: L.picTop + r[1] * L.picH } : null;
  }
  var shortName = (name) => String(name).replace(/\s*\([^)]*\)\s*/g, " ").trim();
  function groundAt(d) {
    const L = sc.layout;
    return L.yFar + (L.yNear - L.yFar) * Math.pow(d, 1.2);
  }
  var TAG_ROOM = 54;
  function layoutFor(W, H, wide, { fromTop = false, bottomPad = null } = {}) {
    const scale = clamp2(W / 430, 0.68, 1.5), picH = W / 1.5, picTop = fromTop ? 0 : H - picH;
    const floor = H - (bottomPad != null ? bottomPad : wide ? 6 : 30);
    const yFar = picTop + picH * 0.74;
    const yNear = Math.max(yFar + 30, Math.min(picTop + picH * 0.9, floor - TAG_ROOM));
    return { W, H, scale, picH, picTop, yFar, yNear, wide, floor };
  }
  function setScene(args) {
    const { day, land, list, mood, night: isNight, W, H, wide, fromTop, bottomPad } = args;
    if (!(W > 0) || !(H > 0)) return sc;
    const key = `${day}:${land.id}`, set = artStyle(S.art).set || "";
    let fresh = false;
    if (!sc || sc.key !== key || sc.set !== set || sc.list.map((x) => x.id).join() !== list.map((x) => x.id).join()) {
      sc = {
        key,
        day,
        land,
        list,
        members: makeMembers(list, land.id),
        start: clock.t,
        t: 0,
        cmd: null,
        mood,
        found: loadFound(key),
        layout: null,
        els: [],
        set,
        world: new World({ seed: day, base: SPRITES, rigs: RIGS, photos: set === "photo" ? new Set(PHOTOS.animals) : null })
      };
      fresh = true;
    }
    sc.args = args;
    sc.mood = mood;
    sc.night = !!isNight;
    sc.layout = layoutFor(W, H, wide, { fromTop, bottomPad });
    sc.world.setMood(mood);
    sc.world.setCast(sc.members, { W: sc.layout.W, ground: groundAt, sizeOf, roost: roostNow() });
    if (fresh || still()) sc.world.settle();
    build();
    draw(true);
    return sc;
  }
  function build() {
    const L = sc.layout, land = sc.land;
    const pic = document.getElementById("landPic");
    if (pic) {
      const src = sc.set === "photo" && PHOTOS.lands.includes(land.id) && !badLands.has(land.id) ? `${SPRITES}photo-land-${land.id}.webp` : landImage(land);
      if (!pic.dataset.wired) {
        pic.dataset.wired = "1";
        pic.addEventListener("load", () => {
          pic.hidden = false;
          document.getElementById("land").classList.add("haspic");
        });
        pic.addEventListener("error", () => {
          const src2 = pic.getAttribute("src") || "";
          if (src2 && !/[?&]again=1/.test(src2)) {
            setTimeout(() => {
              if (pic.getAttribute("src") === src2) pic.setAttribute("src", src2 + (src2.includes("?") ? "&" : "?") + "again=1");
            }, 1e3);
            return;
          }
          const m = /photo-land-([^.?]+)\.webp/.exec(src2);
          if (sc && m) {
            badLands.add(m[1]);
            if (sc.land.id === m[1]) pic.setAttribute("src", landImage(sc.land));
            return;
          }
          pic.hidden = true;
          document.getElementById("land").classList.remove("haspic");
        });
      }
      if ((pic.getAttribute("src") || "").replace(/[?&]again=1$/, "") !== src) {
        document.getElementById("land").classList.remove("haspic");
        pic.hidden = false;
        pic.setAttribute("src", src);
      }
      pic.style.cssText = `top:${L.picTop.toFixed(1)}px;height:${L.picH.toFixed(1)}px`;
      applyArtStyle(S.art, { night: sc.night });
      pic.classList.toggle("night", sc.night);
    }
    document.getElementById("landTitle").textContent = `Today's animals come from ${land.title}`;
    const top = L.picTop + L.picH * 0.3, bottom = Math.min(L.H - (L.wide ? 0 : 24), L.picTop + L.picH);
    document.getElementById("spots").innerHTML = land.spots.map((s, n) => {
      const w = L.W / 4, left = clamp2(s.x * L.W - w / 2, 0, L.W - w);
      return `<button type="button" class="spot" data-spot="${n}" style="left:${left.toFixed(1)}px;top:${top.toFixed(1)}px;width:${w.toFixed(1)}px;height:${Math.max(44, bottom - top).toFixed(1)}px"><span class="spotname">${esc(spotLabel(s.name))}</span></button>`;
    }).join("");
    const words = RESTING_WORDS[restCell(sc.mood)];
    const dpr = Math.min(3, window.devicePixelRatio || 1);
    document.getElementById("animals").innerHTML = `<canvas id="critterCanvas" aria-hidden="true" width="${Math.round(L.W * dpr)}" height="${Math.round(L.H * dpr)}" style="width:${L.W}px;height:${L.H}px"></canvas>` + sc.members.map((a) => {
      const w = sc.set === "photo" && PHOTOS.animals.includes(a.id) ? RESTING_WORDS[0] : words;
      return `<button type="button" class="critter" data-id="${a.id}" data-kind="${esc(a.kind)}" data-wx="${sc.mood}" aria-haspopup="dialog" aria-label="${esc(a.s.common)}, ${esc(w)}. Learn more"></button>`;
    }).join("");
    sc.canvas = document.getElementById("critterCanvas");
    sc.dpr = dpr;
    applyArtStyle(S.art, { night: sc.night });
    document.getElementById("tags").innerHTML = sc.members.map((a) => `<div class="tag" data-card="${a.id}"><b>${esc(shortName(a.s.common))}</b><i>${esc(a.s.latin)}</i></div>`).join("");
    sc.els = sc.members.map((a) => {
      const el = document.querySelector(`#animals .critter[data-id="${a.id}"]`);
      el.addEventListener("pointerdown", () => {
        if (!still()) sc.world.poke(a.id);
      });
      return { el, tag: document.querySelector(`#tags .tag[data-card="${a.id}"]`), last: {} };
    });
    const narrow = L.W < 300;
    document.getElementById("tags").classList.toggle("off", narrow);
    sc.tagSizes = narrow ? null : sc.els.map((e) => [e.tag.offsetWidth, e.tag.offsetHeight]);
    renderSpotsLine(null);
  }
  function draw(force) {
    if (!sc || !sc.layout || !sc.els.length || !sc.canvas) return;
    const L = sc.layout, ctx = sc.canvas.getContext("2d"), info = sc.world.info();
    ctx.setTransform(sc.dpr, 0, 0, sc.dpr, 0, 0);
    ctx.clearRect(0, 0, L.W, L.H);
    if (sc.mood === "foggy") ctx.globalAlpha = 0.86;
    sc.world.draw(ctx);
    ctx.globalAlpha = 1;
    let moved = force;
    info.forEach((f, i) => {
      const e = sc.els[i];
      if (!e || !e.el.isConnected) return;
      const h = Math.max(44, f.bottom - f.top), w = Math.max(44, f.size * 0.9), left = f.x - w / 2, top = f.bottom - h;
      const box = `${left.toFixed(0)}|${top.toFixed(0)}|${w.toFixed(0)}|${h.toFixed(0)}`;
      if (e.last.box !== box) {
        e.el.style.cssText = `left:${left.toFixed(1)}px;top:${top.toFixed(1)}px;width:${w.toFixed(1)}px;height:${h.toFixed(1)}px;z-index:${2 + Math.round(f.d * 2)}`;
        e.last.box = box;
        moved = true;
      }
      if (e.last.state !== f.state) {
        e.el.dataset.state = f.state;
        e.last.state = f.state;
      }
    });
    sc.info = info;
    if (moved && sc.tagSizes) placeTags();
  }
  whenPicturesChange(() => {
    if (sc) {
      const bad = sc.world.photos ? sc.world.chars.filter((c) => c.photo && c.sheet.failed) : [];
      if (bad.length) {
        for (const c of bad) sc.world.photos.delete(c.id);
        sc.world.setCast(sc.members, { W: sc.layout.W, ground: groundAt, sizeOf, roost: roostNow() });
        if (still()) sc.world.settle();
      }
    }
    draw(true);
  });
  function placeTags() {
    const L = sc.layout, floor = L.floor, ceil = 2;
    const items = (sc.info || sc.world.info()).map((f, i) => {
      const base = groundAt(f.d);
      return {
        e: sc.els[i],
        x: f.x,
        hung: f.roost != null && !f.airborne,
        top: base + 4,
        head: Math.min(f.top, base - f.size * 0.6),
        w: sc.tagSizes[i][0],
        h: sc.tagSizes[i][1],
        // An animal flying past is gone in a moment: tags do not dodge it.
        body: f.airborne ? { left: 0, w: 0, top: 0, h: 0 } : { left: f.x - f.size * 0.4, w: f.size * 0.8, top: f.top + (f.bottom - f.top) * 0.1, h: (f.bottom - f.top) * 0.8 }
      };
    }).sort((p, q) => q.top - p.top);
    const placed = [];
    const clampX = (l, w) => Math.max(6, Math.min(L.W - 6 - w, l));
    const hit = (g, p) => Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top));
    const bodies = (g) => items.reduce((sum, o) => sum + (o === g.self && !o.hung ? 0 : hit(g, o.body)), 0);
    const overlap = (g) => bodies(g) + 20 * placed.reduce((sum, p) => sum + Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top)), 0);
    for (const g of items) {
      const size = g.top - 4 - g.head, mid = g.head + size / 2 - g.h / 2;
      const under = Math.min(g.top, floor - g.h);
      const cands = [[g.x - g.w / 2, under], [g.x - g.w * 0.95, under], [g.x - g.w * 0.05, under], [g.x - g.w * 1.3, under], [g.x + g.w * 0.3, under], [g.x - g.w / 2, g.head - g.h - 4], [g.x - g.w / 2, g.head - g.h * 2 - 8], [g.x + size / 2 + 4, mid], [g.x - size / 2 - 4 - g.w, mid]].map(([l2, t]) => ({ left: clampX(l2, g.w), top: Math.max(ceil, Math.min(floor - g.h, t)) }));
      let best = null, bestScore = Infinity, pick = 0;
      for (const [k, c] of cands.entries()) {
        const s = overlap({ ...g, ...c, self: g }) + (sc.args.tagsAbove ? k <= 4 ? g.w * g.h * 0.6 : k > 6 ? g.w * g.h * 0.15 : 0 : k > 4 ? g.w * g.h * 0.15 : 0) - (k === g.e.cand ? g.w * g.h * 0.2 : 0);
        if (s < bestScore) {
          best = c;
          bestScore = s;
          pick = k;
        }
      }
      g.e.cand = pick;
      Object.assign(g, best);
      const st = g.e.tag.style, l = g.left.toFixed(1) + "px", tp = g.top.toFixed(1) + "px";
      if (st.left !== l) st.left = l;
      if (st.top !== tp) st.top = tp;
      placed.push(g);
    }
  }
  var hiddenPage = () => document.hidden && !window.WF_OWN_STILLNESS;
  var last = 0;
  var lastDraw = 0;
  var running = false;
  var lastTick = 0;
  function frame(now, fromTimer) {
    if (!fromTimer) requestAnimationFrame(frame);
    if (!fromTimer) lastTick = now;
    const dt = Math.min(0.1, Math.max(0, (now - last) / 1e3));
    last = now;
    if (!clock.auto || hiddenPage() || S.tab !== "forecast" || still()) {
      lastDraw = now;
      return;
    }
    clock.t += dt * S.speed;
    if (sc) {
      sc.t = clock.t - sc.start;
      sc.world.step(dt * S.speed);
    }
    if (now - lastDraw < 1e3 / artStyle(S.art).fps - 3) return;
    lastDraw = now;
    if (sc) boilArtStyle(S.art, sc.night);
    draw(false);
  }
  function startScene() {
    if (running) return;
    running = true;
    last = performance.now();
    lastTick = last;
    requestAnimationFrame(frame);
    setInterval(() => {
      const now = performance.now();
      if (clock.auto && !hiddenPage() && now - lastTick > 300) frame(now, true);
    }, 50);
  }
  window.__wfClock = {
    get auto() {
      return clock.auto;
    },
    set auto(v) {
      clock.auto = !!v;
    },
    get t() {
      return clock.t;
    },
    step(seconds) {
      if (!still()) {
        clock.t += seconds * S.speed;
        if (sc) {
          sc.t = clock.t - sc.start;
          sc.world.step(seconds * S.speed);
        }
      }
      draw(true);
    }
  };
  window.__wfScene = () => sc && {
    key: sc.key,
    set: sc.set,
    photos: sc.world.chars.filter((c) => c.photo).map((c) => c.id),
    land: sc.land.id,
    mood: sc.mood,
    t: sc.t,
    found: [...sc.found].sort(),
    cmd: sc.cmd,
    props: sc.world.props.length,
    bits: sc.world.drops.map((d) => d.kind || "drop"),
    animals: sc.world.info().map((f, i) => {
      const m = sc.members[i];
      return {
        id: m.id,
        kind: m.kind,
        move: m.move,
        leader: f.leader,
        index: m.index,
        size: f.size,
        W: sc.layout.W,
        home: m.home,
        low: m.low,
        high: m.high,
        spacing: m.spacing,
        state: f.state,
        x: f.x / sc.layout.W,
        d: m.d,
        lift: f.y / f.size,
        airborne: f.airborne,
        facing: f.facing,
        rig: f.rig,
        accessory: f.accessory,
        gear: f.gear,
        trick: f.trick,
        asleep: f.asleep,
        roost: f.roost == null ? null : f.roost / sc.layout.W,
        top: f.top,
        bottom: f.bottom,
        vx: f.vx / f.size
      };
    })
  };
  var sceneNow = () => sc;

  // js/ios-scene.js
  var post = (m) => {
    try {
      window.webkit.messageHandlers.wf.postMessage(m);
    } catch (e) {
      (window.__wfPosted = window.__wfPosted || []).push(m);
    }
  };
  var last2 = null;
  function show() {
    if (!last2) return;
    const { landscape, animals } = dayPlan(last2.day);
    setScene({ day: last2.day, land: landscape, list: animals, mood: last2.mood, night: !!last2.night, W: window.innerWidth, H: window.innerHeight, wide: true, fromTop: true, bottomPad: last2.bottomPad, tagsAbove: true });
  }
  window.WFScene = {
    set(o) {
      S.tab = "forecast";
      S.calm = !!o.calm;
      S.speed = typeof o.speed === "number" && o.speed > 0 ? o.speed : 1;
      S.embedded = true;
      S.art = typeof o.style === "string" ? o.style : "storybook";
      last2 = { day: o.day, mood: o.mood || "sunny", night: o.night, bottomPad: typeof o.bottomPad === "number" ? o.bottomPad : 28 };
      show();
      startScene();
      const pic = document.getElementById("landPic"), told = () => post({ type: "shown" });
      if (!pic || pic.complete && pic.naturalWidth) told();
      else {
        pic.addEventListener("load", told, { once: true });
        pic.addEventListener("error", told, { once: true });
      }
      const sc2 = sceneNow();
      if (sc2) post({ type: "spots", found: [...sc2.found].sort(), name: "" });
    }
  };
  var resizeTimer = 0;
  window.addEventListener("resize", () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(show, 60);
  });
  document.addEventListener("click", (e) => {
    const spot = e.target.closest(".spot"), animal = e.target.closest(".critter, .tag");
    if (spot) {
      sendTo(+spot.dataset.spot, e.detail > 0 ? e.clientX : null);
      const sc2 = sceneNow();
      post({ type: "spots", found: [...sc2.found].sort(), name: sc2.land.spots[+spot.dataset.spot].name });
    } else if (animal && (animal.classList.contains("tag") || S.calm || S.speed <= 0)) post({ type: "animal", id: animal.dataset.id || animal.dataset.card });
  });
  post({ type: "ready" });
})();
