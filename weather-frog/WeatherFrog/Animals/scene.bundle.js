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
    sounds: store.get("wf-animal-sounds", true) !== false,
    // Settings, "Animal sounds": the animals' recorded calls (js/voice.js). On unless switched off.
    speaking: store.get("wf-speaking", false) === true,
    // Language Animals: a grown-up has turned on speaking practice (the microphone). Off until then.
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
      "lat": 0.2,
      "lon": -78.9,
      "near": "in Ecuador",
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
      "lat": 9.1,
      "lon": -81.6,
      "near": "on an island in Panama",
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
      "lat": -19.9,
      "lon": -40.6,
      "near": "in Brazil",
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
      "lat": -31.4,
      "lon": 152.9,
      "near": "in eastern Australia",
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
      "lat": 31,
      "lon": 103.2,
      "near": "in Sichuan, China",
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
      "lat": 33.6,
      "lon": 107.8,
      "near": "in the Qinling Mountains",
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
      "lat": 27.1,
      "lon": 88.1,
      "near": "in the Himalaya",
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
      "lat": -42.5,
      "lon": -64,
      "near": "in Patagonia",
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
      "lat": -27.8,
      "lon": -48.4,
      "near": "on an island in Brazil",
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
      "lat": 10.4,
      "lon": -84,
      "near": "in Costa Rica",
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
      "lat": 14.4,
      "lon": 101.4,
      "near": "in Thailand",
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
      "lat": -16.2,
      "lon": 145.4,
      "near": "in north Queensland, Australia",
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
      "lat": 17.1,
      "lon": -61.7,
      "near": "on an islet near Antigua",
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
      "lat": -19.9,
      "lon": 57.8,
      "near": "on Round Island",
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
      "lat": 37.3,
      "lon": -122.4,
      "near": "in California",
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
      "lat": 8.6,
      "lon": -80.1,
      "near": "in Panama",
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
      "lat": 10,
      "lon": -84.1,
      "near": "in Costa Rica",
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
      "lat": 8.7,
      "lon": -83.2,
      "near": "in southern Costa Rica",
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
      "lat": 5.9,
      "lon": -162.1,
      "near": "on Palmyra Atoll",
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
      "lat": 19.6,
      "lon": -155.2,
      "near": "in Hawai\u02BBi",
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
  var cellPos = (cell) => `${cell % 5 * 25}% ${cell < 5 ? 0 : 100}%`;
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
    const st2 = artStyle(id), land = document.getElementById("land"), pic = document.getElementById("landPic"), canvas = document.getElementById("critterCanvas");
    if (!land) return st2;
    if (st2.id !== "storybook" && !document.getElementById("wfArtDefs")) document.body.insertAdjacentHTML("beforeend", SVG);
    land.dataset.art = st2.id;
    if (pic) pic.style.filter = [st2.pic, night ? "brightness(.62) saturate(.8) hue-rotate(-8deg)" : ""].filter(Boolean).join(" ");
    if (canvas) canvas.style.filter = [typeof st2.canvas === "function" ? st2.canvas(boilN % 3) : st2.canvas, night ? "brightness(.82) saturate(.9)" : ""].filter(Boolean).join(" ");
    let sheet = document.getElementById("wfPaper");
    if (!sheet && st2.paper) {
      sheet = document.createElement("div");
      sheet.id = "wfPaper";
      sheet.setAttribute("aria-hidden", "true");
      land.appendChild(sheet);
    }
    if (sheet) {
      sheet.style.cssText = `position:absolute;left:0;width:100%;top:${pic ? pic.style.top || "0px" : "0px"};height:${pic ? pic.style.height || "100%" : "100%"};pointer-events:none;z-index:5;background:${GRAIN};mix-blend-mode:multiply;opacity:${night ? st2.paper * 0.45 : st2.paper};display:${st2.paper ? "block" : "none"}`;
      cutPaper(sheet, pic);
      if (pic && !pic.dataset.wfPaperWired) {
        pic.dataset.wfPaperWired = "1";
        pic.addEventListener("load", () => {
          const sh = document.getElementById("wfPaper");
          if (sh) cutPaper(sh, pic);
        });
      }
    }
    return st2;
  }
  function cutPaper(sheet, pic) {
    const src = pic && pic.getAttribute("src");
    if (!src) return;
    const m = `url("${src}")`;
    if (sheet.style.maskImage === m || sheet.style.webkitMaskImage === m) return;
    sheet.style.webkitMaskImage = m;
    sheet.style.maskImage = m;
    sheet.style.webkitMaskSize = "100% 100%";
    sheet.style.maskSize = "100% 100%";
  }
  function boilArtStyle(id, night) {
    const st2 = artStyle(id);
    if (!st2.boil || typeof st2.canvas !== "function") return;
    if (++boilAt < (st2.boilEvery || 1)) return;
    boilAt = 0;
    boilN = (boilN + 1) % st2.boil;
    const canvas = document.getElementById("critterCanvas");
    if (canvas) canvas.style.filter = [st2.canvas(boilN), night ? "brightness(.82) saturate(.9)" : ""].filter(Boolean).join(" ");
  }

  // js/hideseek.js
  var SEEK_LINES = {
    start: "Hide and seek! The animals run and hide. Tap the secret spots to find them.",
    found: "Peekaboo! Here they are. Someone is still hiding.",
    all: "Peekaboo! You found everyone. Tap this spot again to play once more.",
    empty: "Nobody is hiding here. Try another spot."
  };
  var SEEK_MAX = 45;
  var DOWN = 0.45;
  var UP = 0.15;
  var POP_AT = 0.72;
  var clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  var plays = (c) => !c.roost;
  function seekStart(world, spots2, avoid = -1) {
    const where = {};
    for (const lead of world.chars) {
      if (lead.leader) continue;
      const group = world.chars.filter((c) => (c === lead || c.leader === lead) && plays(c));
      if (!group.length) continue;
      let inside = spots2.map((x, n2) => n2).filter((n2) => spots2[n2] >= lead.low && spots2[n2] <= lead.high);
      if (!inside.length) {
        let best = 0;
        spots2.forEach((x, n2) => {
          if (Math.abs(clamp(x, lead.low, lead.high) - x) < Math.abs(clamp(spots2[best], lead.low, lead.high) - spots2[best])) best = n2;
        });
        inside = [best];
      }
      const other = inside.filter((n2) => n2 !== avoid), from = other.length ? other : inside;
      const n = from[Math.min(from.length - 1, Math.floor(world.rand() * from.length))];
      const last3 = Math.max(...group.map((c) => c.slot)), right = clamp(spots2[n], lead.low, lead.high) > lead.x;
      for (const c of group) {
        const order = right ? last3 - c.slot : c.slot;
        if (c.state === "sleep") c.setState("rest");
        c.pose = null;
        c.hideAt = n;
        c.hideT = 0;
        c.seekPop = 0;
        c.gone = c.gone || 0;
        c.goTo(clamp(spots2[n], c.low, c.high) + c.spacing * c.slot, "rest", order ? 0.3 * order + c.rand() * 0.25 : c.rand() * 0.15);
        if (c.plan) c.plan.seek = true;
        where[c.id] = n;
      }
    }
    return where;
  }
  function seekFind(world, n) {
    let got = 0;
    for (const c of world.chars) {
      if (c.hideAt !== n) continue;
      c.hideAt = null;
      got++;
      if (c.plan && c.plan.seek) c.plan.trick = "peek";
      else c.seekPop = 0.02 + 0.15 * (c.slot || 0);
    }
    return got;
  }
  function seekState(world) {
    const hiding = {};
    let left = 0;
    for (const c of world.chars) if (c.hideAt != null) {
      hiding[c.id] = c.hideAt;
      left++;
    }
    return left ? { hiding, left } : null;
  }
  function seekEnd(world) {
    for (const c of world.chars) if (c.hideAt != null || c.gone || c.seekPop) {
      c.hideAt = null;
      c.gone = 0;
      c.seekPop = 0;
      c.hidden = false;
      c.hideT = 0;
      if (!c.trick) c.duck = 0;
    }
  }
  function seekUpdate(c, dt) {
    if (c.hideAt == null && !c.gone && !(c.seekPop > 0)) return;
    if (c.hideAt != null) {
      if (c.plan && !c.plan.seek) c.hideAt = null;
      else if (!c.plan && !c.airborne) {
        if (!c.gone && dt > 0) c.world.burst(c, "leaf", 4);
        c.gone = Math.min(1, c.gone + dt / DOWN);
        c.duck = Math.min(1, c.gone * 1.6);
        c.wait = Math.max(c.wait || 0, 1);
        if (c.shakeT < 0) c.shakeT = 0;
        c.restT = 0;
        if (c.cap && c.gone > 0.5) c.cap = 0;
        c.hideT = (c.hideT || 0) + dt;
        if (c.hideT > SEEK_MAX) {
          const n = c.hideAt, lead = c.leader || c;
          for (const k of c.world.chars) if ((k.leader || k) === lead && k.hideAt === n && !k.plan) {
            k.hideAt = null;
            k.seekPop = 0.02 + 0.15 * (k.slot || 0);
          }
        }
      } else if (c.plan && c.gone) {
        c.gone = Math.max(0, c.gone - dt / UP);
        if (!c.trick) c.duck = c.gone;
      }
    }
    if (c.hideAt == null) {
      if (c.seekPop > 0) {
        c.seekPop -= dt;
        if (c.seekPop > 0) {
          c.wait = Math.max(c.wait || 0, 1);
          c.hidden = c.gone > 0.97;
          return;
        }
        c.seekPop = 0;
        if (!c.plan && c.state !== "sleep") {
          c.startTrick("peek");
          c.trick.t = POP_AT;
          c.duck = 1;
          c.wait = Math.max(c.wait || 0, 2.5);
        }
      }
      c.gone = Math.max(0, c.gone - dt / UP);
      if (!c.trick) c.duck = c.gone;
      if (!c.gone) c.hideT = 0;
    }
    c.hidden = c.gone > 0.97;
  }
  function seekDraw(ctx, c) {
    const g = c.gone || 0;
    if (g <= 0) {
      c.draw(ctx);
      return;
    }
    if (g > 0.97) return;
    ctx.save();
    ctx.globalAlpha *= clamp((1 - g) / 0.6, 0, 1);
    c.draw(ctx);
    ctx.restore();
  }
  function seekTap(sc2, n, firstTime, quiet, say) {
    const w = sc2.world, on = seekState(w);
    if (quiet) {
      if (on || w.chars.some((c) => c.gone)) seekEnd(w);
      return false;
    }
    if (on) {
      const got = seekFind(w, n), left = seekState(w);
      if (got && !left) sc2.cmd = { spot: n, x: sc2.land.spots[n].x, at: sc2.t, instant: false, seek: "found" };
      say(!got ? SEEK_LINES.empty : left ? SEEK_LINES.found : SEEK_LINES.all);
      return true;
    }
    if (firstTime || sc2.found.size !== 4 || !sc2.cmd || sc2.cmd.spot !== n || w.party || n === 3 && sc2.mood === "clearNight") return false;
    const W = sc2.layout.W, where = seekStart(w, sc2.land.spots.map((s) => s.x * W), n);
    if (!Object.keys(where).length) return false;
    sc2.cmd = { spot: n, x: sc2.cmd.x, at: sc2.t, instant: false, seek: "start" };
    say(SEEK_LINES.start);
    return true;
  }
  function seekVeil(el, tag, hidden) {
    if (typeof document !== "undefined" && !document.getElementById("seekVeil")) {
      const st2 = document.createElement("style");
      st2.id = "seekVeil";
      st2.textContent = "[data-hid]{visibility:hidden!important}";
      document.head.appendChild(st2);
    }
    for (const e of [el, tag]) if (e) {
      if (hidden) e.dataset.hid = "1";
      else delete e.dataset.hid;
    }
  }

  // js/data/sounds.js
  var SOUND_INDEX = "sounds/index.json";

  // js/voice.js
  var clamp2 = (v, a, b) => Math.max(a, Math.min(b, v));
  var lerp = (a, b, t) => a + (b - a) * t;
  var TAU = Math.PI * 2;
  var ENV_STEP = 0.02;
  var MAX_CALL = 6;
  var AUTO_GAP = 12;
  var TAP_DELAY = 0.5;
  var GENTLE_AMOUNT = 0.3;
  function rngFrom(seed) {
    let s = seed >>> 0;
    return () => {
      s = s + 1831565813 >>> 0;
      let t = Math.imul(s ^ s >>> 15, s | 1);
      t ^= t + Math.imul(t ^ t >>> 7, t | 61);
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  var INDEX = null;
  var SOUNDS = {};
  var PEAKS = /* @__PURE__ */ new WeakMap();
  function setVoiceIndex(index) {
    INDEX = index && typeof index === "object" && index.sounds && typeof index.sounds === "object" ? index : null;
    SOUNDS = INDEX ? INDEX.sounds : {};
  }
  var entryOf = (id) => Object.prototype.hasOwnProperty.call(SOUNDS, id) ? SOUNDS[id] : null;
  var usable = (e) => !!e && e.off !== true && Array.isArray(e.env) && e.env.length >= 2;
  var hasVoice = (id) => usable(entryOf(id));
  function peakOf(env) {
    let p = PEAKS.get(env);
    if (p == null) {
      p = 0;
      for (const x of env) if (x > p) p = x;
      if (!(p > 0.02)) p = 1;
      PEAKS.set(env, p);
    }
    return p;
  }
  function voiceKind(c) {
    const id = String(c.id || ""), plan = c.shape || c.rig && c.rig.plan || "";
    if (plan === "frog") return "frog";
    if (plan === "bird") return id === "sihek" ? "kingfisher" : "crow";
    if (plan === "bat") return "bat";
    if (plan === "snake") return "snake";
    if (c.rig && c.rig.style === "sloth" || id.startsWith("sloth")) return "sloth";
    if (id.startsWith("koala")) return "koala";
    if (id.startsWith("panda")) return id.includes("red") ? "redpanda" : "panda";
    if (id === "capy-mara") return "mara";
    if (id.startsWith("capy")) return "cavy";
    return plan === "quad" ? "panda" : "other";
  }
  var KIND = {
    frog: { open: 0, sac: 1, nod: 0, att: 34, rel: 10 },
    kingfisher: { open: 1, sac: 0, nod: 0.5, tail: 5, att: 50, rel: 20 },
    crow: { open: 1, sac: 0, nod: 0.55, tail: 6, att: 30, rel: 12 },
    koala: { open: 0.9, sac: 1, nod: -0.5, pump: 1, att: 14, rel: 6 },
    panda: { open: 0.5, sac: 0.3, nod: -0.2, att: 22, rel: 10 },
    redpanda: { open: 0.45, sac: 0, nod: -0.18, att: 32, rel: 14 },
    bat: { open: 0.75, sac: 0, nod: 0.2, quiver: 0.5, att: 60, rel: 26 },
    snake: { open: 0, sac: 0, nod: 0.3, tongue: 1, tense: 1, att: 10, rel: 5 },
    sloth: { open: 0.4, sac: 0, nod: -0.12, att: 5, rel: 3 },
    mara: { open: 0.4, sac: 0, nod: -0.06, twitch: 0.05, att: 50, rel: 22 },
    cavy: { open: 0.4, sac: 0, nod: -0.06, twitch: 0.05, att: 50, rel: 22 },
    other: { open: 0, sac: 0, nod: -0.15, att: 20, rel: 10 }
  };
  var BUILT_IN = {
    frog: [1.5, [0.05, 0.3, 1, 22], [0.5, 0.3, 0.95, 22], [0.95, 0.4, 1, 22]],
    // three pulsing croaks
    kingfisher: [0.95, [0.05, 0.1, 0.9], [0.21, 0.1, 1], [0.37, 0.1, 1], [0.53, 0.1, 0.95], [0.69, 0.12, 0.85]],
    // a rattle of short notes
    crow: [1.15, [0.05, 0.38, 1], [0.6, 0.42, 0.9]],
    // two caws
    koala: [2.1, [0.05, 0.35, 0.5, 30], [0.45, 0.5, 1, 18], [1.05, 0.35, 0.5, 30], [1.45, 0.55, 1, 18]],
    // a bellow: snoring breath in, belch out, twice
    panda: [0.7, [0.05, 0.55, 0.9, 9]],
    // one bleat
    redpanda: [0.7, [0.05, 0.12, 0.8], [0.25, 0.12, 0.9], [0.45, 0.14, 0.8]],
    // a short twitter
    bat: [0.5, [0.04, 0.07, 1], [0.2, 0.07, 0.9], [0.36, 0.07, 1]],
    // three clicks
    snake: [1.15, [0.05, 1, 0.8]],
    // one long hiss
    sloth: [1.5, [0.1, 1.3, 0.8]],
    // one slow call
    mara: [0.8, [0.05, 0.16, 0.8], [0.28, 0.18, 0.9], [0.52, 0.2, 1]],
    // three quick squeaks
    cavy: [0.8, [0.05, 0.16, 0.8], [0.28, 0.18, 0.9], [0.52, 0.2, 1]],
    other: [0.5, [0.05, 0.4, 0.6]]
  };
  var builtCache = {};
  function builtInEnvelope(kind) {
    if (builtCache[kind]) return builtCache[kind];
    const [total, ...parts] = BUILT_IN[kind] || BUILT_IN.other, n = Math.round(total / ENV_STEP), out = new Array(n).fill(0);
    for (const [at, len, peak, hz] of parts) for (let i = 0; i < n; i++) {
      const u = (i * ENV_STEP - at) / len;
      if (u < 0 || u > 1) continue;
      const v = peak * Math.pow(Math.sin(Math.PI * u), 0.6) * (hz ? 0.75 + 0.25 * Math.sin(u * len * hz * TAU) : 1);
      out[i] = Math.max(out[i], Math.round(v * 1e3) / 1e3);
    }
    return builtCache[kind] = out;
  }
  function levelAt(call, t) {
    const env = call.env, x = t / ENV_STEP, i = Math.floor(x);
    if (!(x >= 0) || i >= env.length - 1) return 0;
    const a = +env[i] || 0, b = +env[i + 1] || 0;
    return Math.pow(clamp2(lerp(a, b, x - i) / call.peak, 0, 1), 0.7);
  }
  function stateOf(world) {
    if (!world.voice) {
      const rand = rngFrom(((world.seed | 0) ^ 1374496523) >>> 0);
      world.voice = { now: null, next: null, clock: 0, wait: 5 + rand() * 8, quietUntil: 6, rand, log: [], count: 0 };
    }
    return world.voice;
  }
  var isOff = (world) => typeof world.voiceOff === "function" ? !!world.voiceOff() : !!world.voiceOff;
  var findChar = (world, who) => (typeof who === "number" ? world.chars[who] : world.chars.find((c) => c.id === who)) || null;
  function voiceCall(world, who, { why = "ask", delay = 0, amount = 1 } = {}) {
    const v = stateOf(world), c = findChar(world, who);
    if (!c || c.hidden || v.now || v.next) return false;
    if (why === "auto" && !hasVoice(c.id)) return false;
    v.next = { id: c.id, delay: Math.max(0, +delay || 0), amount: clamp2(+amount || 0, 0, 1), why: String(why) };
    return v.next.delay > 0 ? true : begin(world, v);
  }
  function begin(world, v) {
    const q = v.next;
    v.next = null;
    const c = world.chars.find((k) => k.id === q.id);
    if (!c || c.hidden) return false;
    const e = entryOf(q.id), rec = usable(e), kind = voiceKind(c), env = rec ? e.env : builtInEnvelope(kind);
    const dur = Math.min(MAX_CALL, env.length * ENV_STEP, rec && e.seconds > 0 ? +e.seconds : Infinity);
    const sound = rec && !isOff(world);
    v.now = { id: q.id, t: 0, dur, env, peak: peakOf(env), kind, amount: q.amount, why: q.why, prev: 0, beats: 0 };
    const ev = {
      type: "voice",
      id: q.id,
      at: Math.round(world.time * 1e4) / 1e4,
      why: q.why,
      sound,
      file: sound ? soundUrl(q.id, e) : null,
      seconds: Math.round(dur * 1e3) / 1e3,
      kind,
      recorded: rec,
      standin: !!(rec && e.standin)
    };
    v.count++;
    v.log.push(ev);
    if (v.log.length > 40) v.log.shift();
    if (typeof world.onVoice === "function") {
      try {
        world.onVoice(ev);
      } catch (err) {
      }
    }
    return true;
  }
  function finish(v) {
    v.now = null;
    v.quietUntil = v.clock + AUTO_GAP;
  }
  function voiceCalm(world) {
    const v = world.voice;
    if (!v) return;
    const was = v.now;
    v.now = null;
    v.next = null;
    if (was && typeof world.onVoice === "function") {
      try {
        world.onVoice({ type: "voiceStop", id: was.id });
      } catch (err) {
      }
    }
    for (const c of world.chars) if (c.voice) {
      c.voice.on = false;
      c.voice.level = c.voice.open = c.voice.sac = 0;
      c.voice.t = 0;
    }
  }
  var restingNow = (c) => c.state === "rest" && !c.plan && !c.airborne && !c.trick && !c.hidden && c.hideAt == null && !(c.asleep > 0.3);
  function autoStep(world, v, ds) {
    if (world.voiceAuto === false || isOff(world) || typeof world.hush === "function" && world.hush()) return;
    v.wait -= ds;
    if (v.wait > 0) return;
    v.wait = 4 + v.rand() * 10;
    if (v.clock < v.quietUntil) return;
    const able = world.chars.filter((c2) => restingNow(c2) && hasVoice(c2.id));
    if (!able.length) return;
    const c = able[Math.floor(v.rand() * able.length) % able.length];
    if (v.rand() < 0.4) voiceCall(world, c.id, { why: "auto" });
  }
  function voiceTick(world, dt) {
    const v = stateOf(world), ds = dt / (world.voiceRate > 0 ? world.voiceRate : 1);
    v.clock += ds;
    if (v.next) {
      v.next.delay -= ds;
      if (v.next.delay <= 1e-9) begin(world, v);
    } else if (v.now) {
      v.now.t += ds;
      if (v.now.t >= v.now.dur || !world.chars.some((c) => c.id === v.now.id)) finish(v);
    } else autoStep(world, v, ds);
    const now = v.now;
    for (const c of world.chars) {
      const s = c.voice || (c.voice = { on: false, open: 0, sac: 0, t: 0, level: 0, kind: voiceKind(c) });
      const mine = !!now && now.id === c.id;
      if (!mine && s.level < 2e-3) {
        if (s.on || s.level) {
          s.on = false;
          s.level = s.open = s.sac = 0;
          s.t = 0;
        }
        continue;
      }
      if (mine) s.kind = now.kind;
      const K = KIND[s.kind] || KIND.other, loud = mine ? levelAt(now, now.t) : 0, want = mine ? loud * now.amount : 0;
      s.level += (want - s.level) * (1 - Math.exp(-(want > s.level ? K.att : K.rel) * ds));
      s.on = mine;
      s.t = mine ? now.t : 0;
      s.open = s.level * K.open;
      s.sac = s.level * K.sac;
      if (mine) move(c, K, s, now, loud, dt);
    }
  }
  function move(c, K, s, now, loud, dt) {
    const b = c.body || {};
    if (K.nod) c.nod += (K.nod * s.level + (K.twitch ? K.twitch * Math.sin(now.t * 40) * s.level : 0) - c.nod) * (1 - Math.exp(-18 * dt));
    const beat2 = loud >= 0.33 && now.prev < 0.33;
    now.prev = loud;
    if (!beat2) return;
    now.beats++;
    const a = now.amount;
    if (K.tail && b.tail && !b.bat) b.tail.v -= K.tail * a;
    if (K.pump && c.squash) c.squash.v += K.pump * a;
    if (K.quiver && b.sway) b.sway.v += (now.beats % 2 ? 1 : -1) * K.quiver * a;
    if (K.tongue && a > 0.5 && typeof b.tongue === "number") b.tongue = 0.3;
    if (K.tense) c.ripple = Math.max(c.ripple || 0, 0.4 * a);
  }
  var r3 = (x) => Math.round(x * 1e3) / 1e3;
  function voiceInfo(c) {
    const s = c.voice;
    return s ? { on: s.on, open: r3(s.open), sac: r3(s.sac), level: r3(s.level), t: r3(s.t), kind: s.kind } : { on: false, open: 0, sac: 0, level: 0, t: 0, kind: voiceKind(c) };
  }
  function voiceState(world) {
    const v = world && world.voice;
    if (!v) return { calling: null, waiting: null, t: 0, count: 0, log: [] };
    return {
      calling: v.now ? v.now.id : null,
      waiting: v.next ? v.next.id : null,
      t: v.now ? r3(v.now.t) : 0,
      seconds: v.now ? r3(v.now.dur) : 0,
      count: v.count,
      log: v.log.map((e) => ({ id: e.id, at: e.at, why: e.why, sound: e.sound, file: e.file, seconds: e.seconds, kind: e.kind, recorded: e.recorded }))
    };
  }
  var ZERO = { on: false, open: 0, sac: 0, t: 0, level: 0 };
  var voiceOf = (c) => c.voice || ZERO;
  var MOUTH = {
    "koala-nsw": [0.8, 0.79, 0.045],
    "koala-qld": [0.71, 0.67, 0.04],
    "koala-vic": [0.77, 0.7, 0.04],
    "koala-joey": [0.69, 0.73, 0.045],
    "panda-giant": [0.76, 0.63, 0.045],
    "panda-qinling": [0.73, 0.66, 0.045],
    "panda-red": [0.75, 0.73, 0.045],
    "panda-chinese-red": [0.78, 0.68, 0.04],
    "sloth-maned": [0.81, 0.43, 0.035],
    "sloth-pygmy": [0.73, 0.61, 0.035],
    "sloth-southern-maned": [0.65, 0.52, 0.035],
    "capy-mara": [0.87, 0.59, 0.03],
    "capy-guineapig": [0.73, 0.61, 0.035],
    "bat-flyingfox": [0.93, 0.45, 0.02],
    "bat-spectacled": [0.83, 0.47, 0.022],
    "bat-painted": [0.89, 0.56, 0.028],
    "bat-white": [0.83, 0.56, 0.025]
  };
  var BEAK = {
    alala: { a: [0.785, 0.32], b: [0.795, 0.385], c: [0.985, 0.345], swing: 0.42, tint: "#2a2a30" },
    sihek: { a: [0.63, 0.37], b: [0.64, 0.415], c: [0.99, 0.335], swing: 0.3, tint: "#1d1d21" }
  };
  function mouthShape(ctx, x, y, w, open) {
    const rx = w * (0.6 + 0.4 * open), ry = w * (0.22 + 1 * open);
    ctx.save();
    ctx.globalAlpha *= clamp2(open * 8, 0, 1);
    ctx.fillStyle = "#4a1820";
    ctx.beginPath();
    ctx.ellipse(x, y + ry * 0.6, rx, ry, 0, 0, TAU);
    ctx.fill();
    if (open > 0.3) {
      ctx.fillStyle = "#e07a86";
      ctx.beginPath();
      ctx.ellipse(x, y + ry * 1.1, rx * 0.6, ry * 0.42, 0, 0, TAU);
      ctx.fill();
    }
    ctx.restore();
  }
  function colourAt(body, key, r, sx, sy, fallback) {
    const got = body.voiceTints || (body.voiceTints = {});
    if (got[key]) return got[key];
    let out = fallback;
    try {
      const c = document.createElement("canvas");
      c.width = 1;
      c.height = 1;
      const g = c.getContext("2d");
      g.drawImage(body.ch.partsPic.img, r[0] + r[2] * sx, r[1] + r[3] * sy, 1, 1, 0, 0, 1, 1);
      const d = g.getImageData(0, 0, 1, 1).data;
      if (d[3] > 160) out = [d[0], d[1], d[2]];
    } catch (e) {
    }
    return got[key] = out;
  }
  var rgb = (c, lift = 0) => typeof c === "string" ? c : `rgb(${c.map((x) => Math.round(x + (255 - x) * lift)).join(",")})`;
  function quadMouth(ctx, body, hp) {
    const ch = body.ch, s = ch.voice, m = MOUTH[ch.id], P2 = body.P.head;
    if (!s || s.open < 0.02 || !m || !P2 || ch.life) return;
    ctx.save();
    ctx.translate(hp.x, hp.y);
    ctx.rotate(hp.rot);
    ctx.scale(body.hs || 1, body.hs || 1);
    mouthShape(ctx, (m[0] - 0.34) * P2[2], (m[1] - 0.7) * P2[3], m[2] * P2[2], s.open);
    ctx.restore();
  }
  function frogSac(ctx, body, r) {
    const ch = body.ch, s = ch.voice;
    if (!s || s.sac < 0.02 || !r || !ch.partsPic.ok) return;
    const bw = body.bw, bh = body.bh, rad = bh * 0.21 * Math.sqrt(s.sac), skin = colourAt(body, "throat", r, 0.74, 0.62, [226, 220, 176]);
    const x = bw * (0.8 - 0.5), y = bh * (0.7 - 0.5) + rad * 0.25;
    ctx.save();
    ctx.globalAlpha *= 0.94;
    ctx.fillStyle = rgb(skin, 0.3);
    ctx.beginPath();
    ctx.ellipse(x, y, rad * 1.08, rad, 0, 0, TAU);
    ctx.fill();
    ctx.globalAlpha *= 0.4;
    ctx.fillStyle = "#fff";
    ctx.beginPath();
    ctx.ellipse(x + rad * 0.3, y + rad * 0.25, rad * 0.32, rad * 0.2, -0.5, 0, TAU);
    ctx.fill();
    ctx.restore();
  }
  function flyerMouth(ctx, body) {
    const ch = body.ch, s = ch.voice;
    if (!s || s.open < 0.02 || ch.life || !ch.partsPic.ok) return;
    const bw = body.bw, bh = body.bh, at = (p) => [(p[0] - 0.5) * bw, (p[1] - 0.5) * bh];
    if (body.bat) {
      const m = MOUTH[ch.id];
      if (m) mouthShape(ctx, (m[0] - 0.5) * bw, (m[1] - 0.5) * bh, m[2] * bw, s.open);
      return;
    }
    const k = BEAK[ch.id];
    if (!k) return;
    const A = at(k.a), B = at(k.b), C = at(k.c), ang = s.open * k.swing, cs = Math.cos(ang), sn = Math.sin(ang);
    const turn = (p) => [A[0] + (p[0] - A[0]) * cs - (p[1] - A[1]) * sn, A[1] + (p[0] - A[0]) * sn + (p[1] - A[1]) * cs];
    const B2 = turn(B), C2 = turn(C), r = body.P.body;
    const tint = colourAt(body, "beak", r, lerp((k.a[0] + k.b[0]) / 2, k.c[0], 0.3), lerp((k.a[1] + k.b[1]) / 2, k.c[1], 0.3), k.tint);
    ctx.save();
    ctx.fillStyle = "#5a1c22";
    ctx.beginPath();
    ctx.moveTo(A[0], A[1]);
    ctx.lineTo(C[0], C[1]);
    ctx.lineTo(C2[0], C2[1]);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = rgb(tint);
    ctx.beginPath();
    ctx.moveTo(A[0], A[1]);
    ctx.lineTo(C2[0], C2[1]);
    ctx.lineTo(B2[0], B2[1]);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }
  var cleanName = (s) => String(s || "").split(/[\\/]/).pop().replace(/[^A-Za-z0-9._-]/g, "");
  var P = {
    el: null,
    armed: false,
    playing: false,
    timer: 0,
    requests: [],
    cfg: {
      url: (id) => "sounds/" + cleanName(id) + ".m4a",
      // the web: sounds/<animal id>.m4a; the iPhone page sets "snd-<animal id>.m4a"
      index: SOUND_INDEX,
      // "sounds/index.json"; null: the site has none, or the index is handed over (the iPhone app)
      // The iPhone app: play(ev) asks the app to play the recording and stop() asks it to be quiet. With play set
      // this page never makes an audio element and never plays anything itself. null on the web.
      play: null,
      stop: null,
      // Sounds never play while the page is hidden. (In the iPhone app the page is only ever shown on screen, and its
      // own idea of being hidden is not trusted there: see scene.js.)
      hidden: () => typeof document !== "undefined" && document.hidden && !window.WF_OWN_STILLNESS
    }
  };
  function voiceConfig(o) {
    Object.assign(P.cfg, o || {});
  }
  function soundUrl(id, e) {
    try {
      return String(P.cfg.url(id, e) || "") || null;
    } catch (err) {
      return null;
    }
  }
  var silence = null;
  function silentWav() {
    if (silence) return silence;
    const n = 400, b = new Uint8Array(44 + n), dv = new DataView(b.buffer), put = (o, s2) => {
      for (let i = 0; i < s2.length; i++) b[o + i] = s2.charCodeAt(i);
    };
    put(0, "RIFF");
    dv.setUint32(4, 36 + n, true);
    put(8, "WAVEfmt ");
    dv.setUint32(16, 16, true);
    dv.setUint16(20, 1, true);
    dv.setUint16(22, 1, true);
    dv.setUint32(24, 8e3, true);
    dv.setUint32(28, 8e3, true);
    dv.setUint16(32, 1, true);
    dv.setUint16(34, 8, true);
    put(36, "data");
    dv.setUint32(40, n, true);
    b.fill(128, 44);
    let s = "";
    for (const x of b) s += String.fromCharCode(x);
    return silence = "data:audio/wav;base64," + btoa(s);
  }
  function done() {
    P.playing = false;
    clearTimeout(P.timer);
  }
  function element() {
    if (!P.el) {
      P.el = new Audio();
      P.el.preload = "auto";
      P.el.addEventListener("ended", done);
      P.el.addEventListener("error", done);
    }
    return P.el;
  }
  function voiceStop() {
    if (P.cfg.play) {
      if (P.playing && P.cfg.stop) {
        try {
          P.cfg.stop();
        } catch (e) {
        }
      }
      done();
      return;
    }
    try {
      if (P.el) P.el.pause();
    } catch (e) {
    }
    done();
  }
  function voicePlay(ev) {
    if (ev && ev.type === "voiceStop") {
      if (P.cfg.play) voiceStop();
      return false;
    }
    if (!ev || !ev.sound || !ev.file || !P.cfg.play && typeof Audio === "undefined") return false;
    const r = { id: ev.id, why: ev.why, file: ev.file, played: false, skipped: null };
    P.requests.push(r);
    if (P.requests.length > 50) P.requests.shift();
    if (P.cfg.hidden()) {
      r.skipped = "hidden";
      return false;
    }
    if (P.playing) {
      r.skipped = "busy";
      return false;
    }
    const cap = Math.min(MAX_CALL, ev.seconds > 0 ? ev.seconds : MAX_CALL) * 1e3 + 200;
    if (P.cfg.play) {
      try {
        r.played = !!P.cfg.play(ev);
      } catch (e) {
        r.played = false;
      }
      if (!r.played) {
        r.skipped = "error";
        return false;
      }
      P.playing = true;
      clearTimeout(P.timer);
      P.timer = setTimeout(done, cap);
      return true;
    }
    try {
      const el = element();
      el.muted = false;
      el.volume = 0.9;
      el.src = ev.file;
      P.playing = true;
      r.played = true;
      const p = el.play();
      if (p && p.catch) p.catch(() => {
        r.played = false;
        r.skipped = "blocked";
        done();
      });
      clearTimeout(P.timer);
      P.timer = setTimeout(voiceStop, cap);
    } catch (e) {
      r.played = false;
      r.skipped = "error";
      done();
    }
    return r.played;
  }
  function soundOnly(world, c, why) {
    const e = entryOf(c.id);
    if (!usable(e) || isOff(world) || c.hidden) return false;
    return voicePlay({ type: "voice", id: c.id, why, sound: true, file: soundUrl(c.id, e), seconds: Math.min(MAX_CALL, e.env.length * ENV_STEP, e.seconds > 0 ? +e.seconds : Infinity) });
  }
  function voiceTap(world, id, { still: still2 = false, gentle: gentle2 = false } = {}) {
    const c = findChar(world, id);
    if (!c) return false;
    if (still2) return soundOnly(world, c, "tap");
    return voiceCall(world, c.id, { why: "tap", delay: TAP_DELAY, amount: gentle2 ? GENTLE_AMOUNT : 1 });
  }
  function voiceAsk(world, who, { still: still2 = false, gentle: gentle2 = false } = {}) {
    const c = findChar(world, who);
    if (!c) return false;
    if (still2) return soundOnly(world, c, "ask");
    return voiceCall(world, c.id, { why: "ask", amount: gentle2 ? GENTLE_AMOUNT : 1 });
  }
  function voiceScene(world, { off = null, rate = 1 } = {}) {
    world.onVoice = voicePlay;
    world.voiceOff = off;
    world.voiceRate = rate > 0 ? rate : 1;
  }
  var loading = null;
  function loadVoiceIndex() {
    if (loading) return loading;
    const url = P.cfg.index;
    loading = INDEX || !url || typeof fetch !== "function" ? Promise.resolve(INDEX) : fetch(url).then((r) => r.ok ? r.json() : null).then((j) => {
      if (j && !INDEX) setVoiceIndex(j);
      return INDEX;
    }).catch(() => INDEX);
    return loading;
  }
  function arm() {
    if (P.armed) return;
    P.armed = true;
    if (!P.cfg.play) try {
      const el = element();
      el.muted = true;
      el.src = silentWav();
      const p = el.play();
      if (p && p.then) p.then(() => {
        if (!P.playing) el.pause();
        el.muted = false;
      }).catch(() => {
        el.muted = false;
      });
    } catch (e) {
    }
    loadVoiceIndex();
  }
  var wired = false;
  function voiceWire() {
    if (wired || typeof document === "undefined") return;
    wired = true;
    document.addEventListener("pointerdown", arm, true);
    document.addEventListener("keydown", arm, true);
    document.addEventListener("visibilitychange", () => {
      if (P.cfg.hidden()) voiceStop();
    });
    window.__wfVoice = {
      setIndex(index) {
        setVoiceIndex(index);
        loading = Promise.resolve(INDEX);
        return !!INDEX;
      },
      get index() {
        return INDEX;
      },
      get requests() {
        return P.requests.slice();
      },
      get armed() {
        return P.armed;
      },
      get playing() {
        return P.playing;
      },
      get hasElement() {
        return !!P.el;
      },
      config: voiceConfig,
      load: loadVoiceIndex,
      stop: voiceStop,
      silence: silentWav,
      credits: voiceCreditLines,
      kinds: Object.keys(KIND)
    };
  }
  function voiceCreditLines(index = INDEX, nameOf = (id) => id) {
    const sounds = index && index.sounds && typeof index.sounds === "object" ? index.sounds : {};
    const clean = (s) => String(s == null ? "" : s).replace(/\s+/g, " ").trim().replace(/[.]+$/, "");
    return Object.keys(sounds).filter((id) => sounds[id] && typeof sounds[id] === "object" && sounds[id].off !== true).map((id) => {
      const e = sounds[id], bits = [clean(nameOf(id) || id)];
      bits.push("Recording: " + (clean(e.credit) || "recordist not named"));
      if (clean(e.licence)) bits.push("Licence: " + clean(e.licence));
      if (clean(e.source)) bits.push("Source: " + clean(e.source));
      const relative = clean(typeof e.standin === "string" ? e.standin : e.standinName);
      if (e.standin || relative) bits.push("This is a recording of a close relative" + (relative ? ": " + relative : ""));
      if (typeof e.note === "string" && clean(e.note)) bits.push(clean(e.note));
      return { id, name: bits[0], text: bits.join(". ") + "." };
    }).sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
  }

  // js/four-spot-celebration.js
  var PARTY = "party";
  var ALL_FOUND_LINE = "You found all four secret spots!";
  var PARTY_LINE = `${ALL_FOUND_LINE} The animals jump for joy.`;
  var PARTY_GAP = 0.6;
  var PARTY_BEATS = [0.05, 0.8];
  var PARTY_WAIT = 40;
  var isLastSpot = (firstTime, found) => !!firstTime && found.size === 4;
  function celebrationTrick(all, quiet, then, trick) {
    return all && !quiet && then !== "sleep" ? PARTY : trick;
  }
  function celebrationLine(all, trick, line) {
    return !all ? line : trick === PARTY ? PARTY_LINE : `${ALL_FOUND_LINE} ${line}`;
  }
  function planParty(world, instant, trick) {
    world.party = trick === PARTY && !instant ? { t: 0, i: 0, go: false, here: /* @__PURE__ */ new Set() } : null;
    return trick === PARTY ? null : trick;
  }
  function stepParty(world, dt) {
    const p = world.party;
    if (!p) return;
    p.t += dt;
    if (!p.go) {
      for (const c of world.chars) if (!c.plan || p.here.has(c)) {
        p.here.add(c);
        c.wait = Math.max(c.wait || 0, 1.5);
      }
      if (p.here.size < world.chars.length && p.t < PARTY_WAIT) return;
      p.go = true;
      p.t = 0;
      for (const c of world.chars) c.wait = Math.max(c.wait || 0, world.chars.length * PARTY_GAP + 3);
    }
    while (p.i < world.chars.length && p.t >= p.i * PARTY_GAP) {
      const c = world.chars[p.i++];
      if (c.state === "sleep") continue;
      c.plan = null;
      c.wait = Math.max(c.wait || 0, 3);
      c.startTrick(PARTY);
    }
    if (p.i >= world.chars.length) world.party = null;
  }
  function partyBeat(c, beat2, jumps) {
    if (!beat2(PARTY_BEATS)) return;
    c.squash.v = 4;
    if (jumps) c.jump(0.8);
    else c.nod = -0.6;
    c.world.burst(c, "star", 7);
    c.world.burst(c, "petal", 7);
  }

  // js/thunder-flinch.js
  var GAP = 8;
  var SPREAD = 7;
  var FIRST = [3, 6];
  var RISE = 0.35;
  var FALL = 1.15;
  var GLOW_PEAK = 0.16;
  var DOWN2 = 0.55;
  var FLINCH = 1.7;
  var WORDS = "Rumble! The animals duck, then peek back up.";
  var QUIET_WORDS = "Rumble! The animals hear the thunder.";
  function rng2(seed) {
    let a = seed >>> 0;
    return () => {
      a = a + 1831565813 >>> 0;
      let t = Math.imul(a ^ a >>> 15, a | 1);
      t ^= t + Math.imul(t ^ t >>> 7, t | 61);
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  var ease = (x) => x * x * (3 - 2 * x);
  var clamp01 = (x) => Math.max(0, Math.min(1, x));
  function glowAt(age) {
    if (!(age >= 0) || age >= RISE + FALL) return 0;
    return age < RISE ? ease(age / RISE) : 1 - ease((age - RISE) / FALL);
  }
  function state(world) {
    if (!world.thunder) world.thunder = { rand: rng2(((world.seed | 0) ^ 2135587861) >>> 0), next: null, last: null, at: null, count: 0, quiet: 0, on: false };
    return world.thunder;
  }
  function clear(world) {
    for (const c of world.chars) if (c.startle) {
      c.startle = null;
      if (!c.trick) c.duck = 0;
    }
  }
  function thunderTick(world, dt, jumpy) {
    const th = state(world), hush = !!(world.hush && world.hush());
    if (!jumpy) {
      if (th.on) {
        th.on = false;
        th.next = null;
        th.last = null;
        clear(world);
      }
      return;
    }
    if (!th.on) {
      th.on = true;
      th.next = world.time + FIRST[0] + th.rand() * (FIRST[1] - FIRST[0]);
      if (th.at != null) th.next = Math.max(th.next, th.at + GAP + 1);
    }
    if (hush) {
      if (th.last != null) th.last = null;
      clear(world);
    }
    if (world.time >= th.next) {
      th.next = world.time + GAP + 1 + th.rand() * SPREAD;
      th.count++;
      th.at = world.time;
      if (hush) th.quiet++;
      else {
        th.last = world.time;
        for (const c of world.chars) {
          const wait = 0.06 + th.rand() * 0.3;
          if (!c.airborne && !c.trick) c.startle = { t: -wait, up: false, bare: !!c.hung };
        }
      }
    }
    if (hush) return;
    for (const c of world.chars) {
      const s = c.startle;
      if (!s) continue;
      if (c.trick || c.airborne) {
        c.startle = null;
        continue;
      }
      s.t += dt;
      if (s.t < 0) continue;
      const deep = c.state === "sleep" ? 0.25 : 0.6, down = s.t < DOWN2;
      if (!s.bare) c.duck = (c.duck || 0) + ((down ? deep : 0) - (c.duck || 0)) * (1 - Math.exp(-(down ? 14 : 7) * dt));
      if (!down && !s.up) {
        s.up = true;
        if (s.bare) c.squash.v += 1.4;
        else if (c.state !== "sleep") {
          c.squash.v += 2.2;
          c.nod = -0.35;
        }
      }
      if (s.t >= FLINCH) {
        c.startle = null;
        if (!s.bare) c.duck = 0;
      }
    }
  }
  function thunderCalm(world) {
    if (world.thunder) world.thunder.last = null;
    clear(world);
  }
  var startled = (c) => !!(c.startle && c.startle.t >= 0);
  function thunderInfo(world) {
    const th = world.thunder;
    if (!th) return { on: false, count: 0, quiet: 0, glow: 0, last: null, next: null, gap: GAP };
    return { on: th.on, count: th.count, quiet: th.quiet, glow: th.last == null ? 0 : glowAt(world.time - th.last), last: th.last, next: th.next, gap: GAP };
  }
  function thunderShow(ctx, sc2, L, hush, say) {
    const world = sc2.world, th = world.thunder;
    if (!th) return 0;
    if (th.count > 0 && sc2.thunderSaid !== sc2.key && !(sc2.cmd && sc2.t - sc2.cmd.at < 3.5)) {
      sc2.thunderSaid = sc2.key;
      if (say) say(th.quiet ? QUIET_WORDS : WORDS);
    }
    const g = hush ? 0 : thunderInfo(world).glow;
    if (g <= 1e-3) return 0;
    const grad = ctx.createLinearGradient(0, 0, 0, L.H), a = GLOW_PEAK * clamp01(g);
    grad.addColorStop(0, `rgba(255,253,240,${a.toFixed(4)})`);
    grad.addColorStop(0.55, `rgba(255,253,240,${(a * 0.6).toFixed(4)})`);
    grad.addColorStop(1, `rgba(255,253,240,${(a * 0.25).toFixed(4)})`);
    ctx.save();
    ctx.globalAlpha = 1;
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, L.W, L.H);
    ctx.restore();
    return a;
  }

  // js/fetch-the-hat.js
  var FETCH = {
    landed: 1,
    // seconds after the fall before anyone goes for the hat (it has stopped bouncing)
    wait: 0.4,
    // seconds of rest before the animal sets off
    reach: 0.45,
    // body sizes: nearer than this, the animal does not walk, it only turns and dips
    stand: 0.3,
    // body sizes: how far short of the hat it stops, so the hat is under its head
    dip: 0.45,
    // seconds into the dip when the hat goes back on
    hold: 0.9,
    // seconds the dip lasts
    giveUp: 30,
    // seconds a hat may lie before it fades as it used to
    fade: 1.6
    // a prop that nobody holds is gone after this long (the engine's old rule)
  };
  var canFetch = (ch) => !ch.flyer && !ch.hung && ch.shape !== "snake";
  function keepHat(ch, prop) {
    if (prop && canFetch(ch)) {
      prop.owner = ch;
      prop.held = true;
      prop.W = ch.world.W;
    }
    return prop;
  }
  function hatOf(ch) {
    for (const p of ch.world.props) if (p.held && p.owner === ch) return p;
    return null;
  }
  var letGo = (p) => {
    p.held = false;
    p.owner = null;
    p.t = Math.min(p.t, FETCH.fade - 1);
  };
  function fetchStep(ch, resting) {
    if (ch.hatDip && ch.state !== "eat") ch.hatDip = false;
    const hat = hatOf(ch);
    if (!hat) {
      ch.fetch = null;
      return false;
    }
    const size = ch.size, dist = hat.x - ch.x, dir = Math.sign(dist) || ch.facing;
    if (ch.fetch === "dip") {
      if (ch.state !== "eat" || ch.plan) {
        ch.fetch = null;
        return true;
      }
      if (ch.stateT >= FETCH.dip && !ch.airborne) {
        ch.accessoryOn = true;
        ch.fetch = null;
        ch.fetched = (ch.fetched || 0) + 1;
        ch.world.props = ch.world.props.filter((p) => p !== hat);
        return false;
      }
      return true;
    }
    if (ch.fetch === "walk") {
      if (ch.plan && ch.plan.fetch) return true;
      if (ch.plan || !resting || Math.abs(dist) > size * FETCH.reach * 1.5) {
        ch.fetch = null;
        return true;
      }
      startDip(ch, dist, dir);
      return true;
    }
    if (!resting || ch.restT < FETCH.wait || hat.t < FETCH.landed) return true;
    if (Math.abs(dist) <= size * FETCH.reach) {
      startDip(ch, dist, dir);
      return true;
    }
    ch.plan = { x: hat.x - dir * size * FETCH.stand, then: "rest", delay: 0, started: false, trick: null, fetch: true };
    ch.pose = null;
    ch.fetch = "walk";
    return true;
  }
  function startDip(ch, dist, dir) {
    if (Math.abs(dist) > ch.size * 0.08) ch.face(dir);
    ch.setState("eat");
    ch.stateT = 0;
    ch.hold = FETCH.hold;
    ch.pose = null;
    ch.nod = 0.6;
    ch.fetch = "dip";
    ch.hatDip = true;
  }
  function hatsStep(world, dt) {
    for (const p of world.props) {
      if (!p.held) continue;
      const o = p.owner;
      if (!o || o.world !== world || !world.chars.includes(o) || o.accessoryOn || !o.restCell || p.t > FETCH.giveUp) {
        letGo(p);
        continue;
      }
      if (p.t > FETCH.landed) {
        if (world.W && p.W && p.W !== world.W) {
          p.x *= world.W / p.W;
          p.W = world.W;
          if (o.size) p.s = o.size * 0.34;
        }
        if (typeof world.ground === "function" && o.d != null) p.ground = world.ground(o.d);
        if (world.W) p.x = Math.max(p.s, Math.min(world.W - p.s, p.x));
        p.vx = 0;
        p.vy = 0;
        p.vr = 0;
        p.y = p.ground - p.s * 0.2;
        p.rot *= Math.exp(-4 * dt);
      }
    }
  }
  var hatStays = (p) => p.held || p.t < FETCH.fade;
  var hatAlpha = (p) => p.held ? 1 : Math.max(0, Math.min(1, FETCH.fade - p.t));

  // js/puddles-snow-caps.js
  var TAU2 = Math.PI * 2;
  var clamp3 = (v, a, b) => Math.max(a, Math.min(b, v));
  var WET = { rainy: 1, stormy: 1 };
  var CAP_SECONDS = 8;
  var CAP_SHOWS = 0.08;
  var PUDDLE_HALF = 0.3;
  var BIT_LIFE = 0.8;
  var quietNow = (world) => !!world.quiet || !!(world.hush && world.hush());
  var hops = (c) => !c.flyer && c.shape !== "snake";
  function layPuddles(world) {
    const wet = !!WET[world.mood], key = wet ? world.chars.map((c) => c.id).join() : "";
    if (world.puddleKey === key && world.puddles) return world.puddles;
    world.puddleKey = key;
    world.puddles = [];
    if (!wet || !world.chars.length) return world.puddles;
    const walkers = world.chars.filter(hops), owners = walkers.length ? walkers : world.chars;
    const n = 3 + Math.floor(world.rand() * 2);
    for (let i = 0; i < n; i++) {
      const c = owners[Math.floor(world.rand() * owners.length) % owners.length];
      world.puddles.push({ id: c.id, f: 0.08 + world.rand() * 0.84, k: 0.8 + world.rand() * 0.5 });
    }
    return world.puddles;
  }
  function puddlePlace(world, p) {
    const c = world.chars.find((k) => k.id === p.id);
    if (!c) return null;
    const lo = Math.min(c.low, c.high), hi = Math.max(c.low, c.high);
    return { x: lo + (hi - lo) * p.f, y: world.ground(c.d), rx: c.size * PUDDLE_HALF * p.k, ry: c.size * 0.036 * p.k, size: c.size };
  }
  function inPuddle(place, x, gy, size) {
    return !!place && Math.abs(x - place.x) <= place.rx && Math.abs(gy - place.y) <= size * 0.15;
  }
  function groundTick(world, dt) {
    const puddles = layPuddles(world), snowing = world.mood === "snowy", quiet = quietNow(world);
    if (!world.snowBits) world.snowBits = [];
    for (const c of world.chars) {
      const air = !!c.airborne, was = !!c.psAir;
      c.psAir = air;
      if (was && !air && hops(c) && !quiet && !c.hidden && puddles.length) {
        const gy = world.ground(c.d);
        if (puddles.some((p) => inPuddle(puddlePlace(world, p), c.x, gy, c.size))) {
          world.burst(c, "water", 8);
          world.puddleSplashes = (world.puddleSplashes || 0) + 1;
        }
      }
      let cap = c.cap || 0;
      const resting = (c.state === "rest" || c.state === "sleep") && !air && !c.hung && !(c.plan && c.plan.started) && Math.abs(c.vx) < c.pace * 0.06;
      if (!snowing || c.hung) cap = Math.max(0, cap - dt / 1.5);
      else if (air) {
        if (cap >= CAP_SHOWS && !quiet) {
          throwCap(world, c, cap);
          cap = 0;
        } else cap = Math.max(0, cap - dt / 0.6);
      } else if (resting) cap = Math.min(1, cap + dt / CAP_SECONDS);
      c.cap = cap;
    }
    for (const b of world.snowBits) {
      b.t += dt;
      b.vy += b.g * dt;
      b.x += b.vx * dt;
      b.y += b.vy * dt;
    }
    if (world.snowBits.length) world.snowBits = world.snowBits.filter((b) => b.t < BIT_LIFE);
  }
  function throwCap(world, c, cap) {
    const a = c.accessoryPoint(), s = c.size, n = 4 + Math.round(cap * 3);
    if (a.none || c.hidden) return;
    for (let i = 0; i < n; i++) {
      const r = world.rand(), r2 = world.rand();
      world.snowBits.push({ x: a.x + (r - 0.5) * s * 0.14, y: a.y - capLift(c), vx: (r - 0.5) * s * 1.6 - c.facing * s * 0.3, vy: -(0.5 + r2 * 0.9) * s, g: s * 5, r: s * (0.018 + 0.02 * r2) * (0.6 + 0.4 * cap), t: 0 });
    }
    world.capsThrown = (world.capsThrown || 0) + 1;
  }
  var capLift = (c) => c.accessoryOn ? c.size * 0.34 * (22 / 40) : 0;
  function drawPuddles(ctx, world) {
    const puddles = layPuddles(world);
    if (!puddles.length || world.photos) return;
    ctx.save();
    for (const p of puddles) {
      const q = puddlePlace(world, p);
      if (!q) continue;
      const y = q.y + q.size * 0.012;
      ctx.globalAlpha = 0.26;
      ctx.fillStyle = "#bfe0f2";
      ctx.beginPath();
      ctx.ellipse(q.x, y, q.rx, q.ry, 0, 0, TAU2);
      ctx.fill();
      ctx.globalAlpha = 0.3;
      ctx.fillStyle = "#ffffff";
      ctx.beginPath();
      ctx.ellipse(q.x - q.rx * 0.2, y - q.ry * 0.3, q.rx * 0.45, q.ry * 0.28, 0, 0, TAU2);
      ctx.fill();
    }
    ctx.restore();
  }
  function drawCaps(ctx, world) {
    for (const c of world.chars) {
      const cap = c.cap || 0;
      const gone = c.gone || 0;
      if (cap < CAP_SHOWS || c.hung || gone > 0.97) continue;
      const a = c.accessoryPoint();
      if (a.none) continue;
      const s = c.size, w = s * (0.07 + 0.07 * cap), h = s * (0.02 + 0.055 * cap);
      ctx.save();
      ctx.translate(a.x, a.y);
      ctx.rotate(a.rot || 0);
      ctx.translate(0, -capLift(c) + s * 0.012);
      ctx.globalAlpha *= clamp3((cap - CAP_SHOWS) / 0.1 + 0.35, 0, 1) * clamp3((1 - gone) / 0.6, 0, 1);
      ctx.beginPath();
      ctx.moveTo(-w, 0);
      ctx.bezierCurveTo(-w, -h * 1.25, w, -h * 1.25, w, 0);
      ctx.bezierCurveTo(w * 0.5, h * 0.3, -w * 0.5, h * 0.3, -w, 0);
      ctx.closePath();
      ctx.fillStyle = "#ffffff";
      ctx.fill();
      ctx.globalAlpha *= 0.4;
      ctx.lineWidth = Math.max(0.6, s * 6e-3);
      ctx.strokeStyle = "#b9cbe0";
      ctx.stroke();
      ctx.restore();
    }
    if (world.snowBits && world.snowBits.length) {
      ctx.save();
      ctx.fillStyle = "#ffffff";
      for (const b of world.snowBits) {
        ctx.globalAlpha = clamp3((BIT_LIFE - b.t) / (BIT_LIFE * 0.5), 0, 1);
        ctx.beginPath();
        ctx.arc(b.x, b.y, b.r, 0, TAU2);
        ctx.fill();
      }
      ctx.restore();
    }
  }
  function groundInfo(world) {
    const puddles = layPuddles(world);
    return {
      puddles: puddles.length,
      drawn: puddles.length > 0 && !world.photos,
      quiet: quietNow(world),
      places: puddles.map((p) => {
        const q = puddlePlace(world, p);
        return q ? { id: p.id, x: q.x / (world.W || 1), half: q.rx / (world.W || 1) } : null;
      }),
      splashes: world.puddleSplashes || 0,
      capsThrown: world.capsThrown || 0,
      snowBits: world.snowBits ? world.snowBits.length : 0,
      caps: world.chars.map((c) => c.cap || 0)
    };
  }

  // js/stage-tricks.js
  var TAU3 = Math.PI * 2;
  var clamp4 = (v, a, b) => Math.max(a, Math.min(b, v));
  var STAGE_LEVELS = [null, "hop", "flip", "special", "duet", "party", "conga"];
  var DUET_WAIT = 2.6;
  var CONGA_GAP = 0.28;
  function stageBody(c) {
    if (c.flyer) return c.hung || c.hover || c.shape === "bat" ? "bat" : "bird";
    if (c.shape === "snake") return "snake";
    if (c.rig && c.rig.style === "sloth") return "sloth";
    return c.shape === "frog" ? "frog" : "quad";
  }
  var STAGE_MOVES = {
    hop: { quad: "hop", frog: "hop", sloth: "bob", snake: "bob", bird: "bob", bat: "bob" },
    flip: { quad: "jump and turn", frog: "jump and turn", sloth: "slow turn", snake: "coil and sway", bird: "loop the loop", bat: "loop" },
    special: { quad: "special", frog: "special", sloth: "special", snake: "special", bird: "special", bat: "special" },
    duet: { quad: "jump together", frog: "high jump and splash", sloth: "arm wave", snake: "rear up", bird: "bob together", bat: "bob together" },
    party: { quad: "party", frog: "party", sloth: "party", snake: "party", bird: "party", bat: "party" },
    conga: { quad: "wave hop", frog: "wave hop", sloth: "arm wave", snake: "sway", bird: "bob", bat: "bob" },
    bow: { quad: "bow", frog: "bow", sloth: "bow", snake: "bow", bird: "bow", bat: "bow" }
  };
  var stageMove = (kind, body) => STAGE_MOVES[kind] && STAGE_MOVES[kind][body] || kind;
  function ensure(w) {
    return w.stage || (w.stage = { t: 0, level: 0, streak: 0, last: null, move: null, hero: null, friend: null, cheers: 0, looks: 0, queue: [], duet: null });
  }
  var ready = (c) => !!c && c.state !== "sleep" && !c.hidden && c.hideAt == null;
  var byId = (w, id) => w.chars.find((c) => c.id === id) || null;
  function unhurry(c) {
    if (c && c.stageHurry) {
      c.stageHurry = false;
      c.resize(c.size);
    }
  }
  function tidy(w, s) {
    for (const c of w.chars) unhurry(c);
    s.duet = null;
    s.queue = [];
  }
  function later(s, at, id, kind) {
    s.queue.push({ at, id, kind });
    s.queue.sort((a, b) => a.at - b.at);
  }
  function hero(w, id) {
    return id && byId(w, id) || w.chars.find((c) => !c.hidden && c.hideAt == null) || null;
  }
  function hopOnce(c) {
    const b = stageBody(c);
    c.squash.v = 3;
    if (b === "quad" || b === "frog") c.jump(0.55);
    else c.nod = b === "snake" ? 0.7 : -0.45;
  }
  function stageCheer(w, level, { motion = "full", streak = null, hero: heroId = null } = {}) {
    const s = ensure(w), lv = clamp4(Math.floor(Number(level) || 0), 0, STAGE_LEVELS.length - 1);
    if (lv < 1) return null;
    tidy(w, s);
    const h = hero(w, heroId);
    s.level = lv;
    s.streak = streak == null ? lv : streak;
    s.cheers++;
    s.hero = h ? h.id : null;
    s.friend = null;
    if (motion === "still" || !h) {
      s.last = "stars";
      s.move = "stars";
      return s.last;
    }
    if (h.state === "sleep") {
      h.setState("rest");
      h.pose = null;
      h.asleep = 0;
    }
    for (const c of w.chars) c.wait = Math.max(c.wait || 0, 4);
    h.plan = null;
    w.poi = { x: h.x, t: w.time };
    const others = w.chars.filter((c) => c !== h && ready(c));
    let kind = motion === "gentle" ? "hop" : STAGE_LEVELS[lv];
    if (kind === "conga" && !others.length) kind = "flip";
    if (kind === "hop") hopOnce(h);
    else if (kind === "flip") h.startTrick("flip");
    else if (kind === "special") h.act("special");
    else if (kind === "duet") {
      const f = others.slice().sort((a, b) => Math.abs(a.x - h.x) - Math.abs(b.x - h.x))[0] || null;
      if (f) {
        f.goTo(h.x + (Math.sign(f.x - h.x) || 1) * (h.size + f.size) * 0.45, "rest");
        if (!f.flyer) {
          f.stageHurry = true;
          f.pace *= 2.2;
        }
        s.friend = f.id;
      }
      s.duet = { hero: h.id, friend: f ? f.id : null, t: 0 };
    } else if (kind === "party") {
      for (const c of w.chars) c.plan = null;
      planParty(w, false, PARTY);
    } else if (kind === "conga") {
      [h, ...others].sort((a, b) => a.x - b.x).forEach((c, i) => later(s, s.t + CONGA_GAP * i, c.id, "conga"));
    }
    s.last = kind;
    s.move = stageMove(kind, stageBody(h));
    return kind;
  }
  function stageFinish(w, { motion = "full", hero: heroId = null } = {}) {
    const s = ensure(w), h = hero(w, heroId);
    tidy(w, s);
    s.hero = h ? h.id : null;
    s.friend = null;
    s.cheers++;
    s.level = 5;
    if (motion === "still" || !h) {
      s.last = "stars";
      s.move = "stars";
      return s.last;
    }
    if (motion === "gentle") {
      hopOnce(h);
      s.last = "hop";
      s.move = stageMove("hop", stageBody(h));
      return s.last;
    }
    for (const c of w.chars) {
      c.plan = null;
      c.wait = Math.max(c.wait || 0, 4);
    }
    planParty(w, false, PARTY);
    const after = w.chars.length * PARTY_GAP + 2.4;
    w.chars.forEach((c, i) => later(s, s.t + after + 0.15 * i, c.id, "bow"));
    s.last = "party";
    s.move = "party";
    return s.last;
  }
  function stageLook(w, x, { motion = "full", hero: heroId = null } = {}) {
    const s = ensure(w), h = hero(w, heroId);
    s.level = 0;
    s.streak = 0;
    s.looks++;
    s.last = "look";
    s.move = "look";
    s.hero = h ? h.id : null;
    if (motion === "still" || !h) return s.last;
    if (x != null && isFinite(x)) w.poi = { x: clamp4(x, 0, w.W), t: w.time };
    if (h.state !== "sleep") h.nod = -0.25;
    return s.last;
  }
  function stageStep(w, dt) {
    const s = w.stage;
    if (!s) return;
    s.t += dt;
    const d = s.duet;
    if (d) {
      const h = byId(w, d.hero), f = d.friend ? byId(w, d.friend) : null;
      d.t += dt;
      if (!h) {
        unhurry(f);
        s.duet = null;
      } else if (f && f.plan && d.t < DUET_WAIT) {
        if (Math.floor(d.t / 0.5) !== Math.floor((d.t - dt) / 0.5)) h.nod = -0.3;
        if (f) w.poi = { x: f.x, t: w.time };
      } else {
        unhurry(f);
        for (const c of [h, f]) {
          if (!ready(c)) continue;
          if (c.plan) {
            if (c.flyer) continue;
            c.plan = null;
          }
          c.wait = Math.max(c.wait || 0, 3);
          c.startTrick("duet");
        }
        s.duet = null;
      }
    }
    while (s.queue.length && s.queue[0].at <= s.t + 1e-9) {
      const q = s.queue.shift(), c = byId(w, q.id);
      if (!ready(c)) continue;
      c.plan = null;
      c.wait = Math.max(c.wait || 0, 3);
      c.startTrick(q.kind);
    }
  }
  function stageInfo(w) {
    const s = w && w.stage;
    if (!s) return { level: 0, streak: 0, last: null, move: null, hero: null, friend: null, cheers: 0, looks: 0, pending: 0, tricks: {} };
    const tricks = {};
    for (const c of w.chars) tricks[c.id] = c.trick ? c.trick.kind : null;
    return {
      level: s.level,
      streak: s.streak,
      last: s.last,
      move: s.move,
      hero: s.hero,
      friend: s.friend,
      cheers: s.cheers,
      looks: s.looks,
      pending: s.queue.length + (s.duet ? 1 : 0) + (w.party ? 1 : 0),
      tricks
    };
  }
  var watched = null;
  function stageWatch(w) {
    watched = w || null;
  }
  var stageReport = (fallback) => stageInfo(watched || fallback || null);
  function beat(k, times, key = "sb") {
    let n = -1;
    for (const at of times) if (k.s >= at) n++;
    if (n > (k[key] == null ? -1 : k[key])) {
      k[key] = n;
      return true;
    }
    return false;
  }
  function spin(c, k, p) {
    if (p <= 0) return;
    if (p >= 1) {
      if (c.facing !== k.f0) {
        c.flipTo = 0;
        c.facing = k.f0;
      }
      return;
    }
    const cs = Math.cos(TAU3 * p);
    c.flipTo = 0;
    c.facing = cs >= 0 ? k.f0 : -k.f0;
    c.turn = Math.max(0.1, Math.abs(cs));
  }
  function loop(c, k) {
    const T = 1.3, t0 = 0.08, p = (k.s - t0) / T;
    if (p <= 0) return false;
    if (k.R == null) {
      k.x0 = c.x;
      k.y0 = c.y;
      k.up = c.hung ? -1 : 1;
      const room = c.hung ? (c.y - c.size * 0.3) / 2 : c.size;
      k.R = Math.max(c.size * 0.1, Math.min(c.size * 0.4, room));
      c.world.burst(c, "star", 5);
    }
    if (p >= 1) {
      if (!k.home) {
        k.home = true;
        c.x = k.x0;
        c.y = k.y0;
        c.vx = 0;
        c.vy = 0;
        c.landing = true;
        c.face(k.f0);
        c.world.burst(c, "star", 5);
      }
      return k.s > t0 + T + 0.3;
    }
    const th = TAU3 * p, om = TAU3 / T;
    c.airborne = true;
    c.landing = p > 0.85;
    c.x = clamp4(k.x0 + k.f0 * k.R * Math.sin(th), c.size * 0.3, Math.max(c.size * 0.3, c.world.W - c.size * 0.3));
    c.y = Math.max(0, k.y0 + k.up * k.R * (1 - Math.cos(th)));
    c.vx = k.f0 * k.R * Math.cos(th) * om;
    c.vy = k.up * k.R * Math.sin(th) * om;
    c.face(Math.cos(th) >= 0 ? k.f0 : -k.f0);
    return false;
  }
  var RUN = {
    flip(c, k) {
      const w = c.world, b = k.body;
      if (b === "bird" || b === "bat") return loop(c, k);
      if (b === "snake") {
        c.nod = 0.75 + 0.3 * Math.sin(k.s * 5);
        if (beat(k, [0.45, 1.05])) {
          c.face(-c.facing);
          w.burst(c, "star", 5);
        }
        return k.s > 1.6;
      }
      const slow = b === "sloth", T = slow ? 1.8 : 0.5, t0 = 0.1;
      if (!slow && beat(k, [0.05])) {
        c.jump(0.85);
        c.squash.v = 3;
        w.burst(c, "star", 6);
      }
      spin(c, k, (k.s - t0) / T);
      if (k.s > t0 + T && !k.landed) {
        k.landed = true;
        w.burst(c, slow ? "petal" : "star", 6);
      }
      return k.s > t0 + T + (slow ? 0.15 : 0.45);
    },
    duet(c, k) {
      const w = c.world, b = k.body;
      if (b === "snake") c.nod = 0.85 + 0.2 * Math.sin(k.s * 6);
      if (beat(k, [0.05, 0.8])) {
        c.squash.v = 4;
        if (b === "frog") c.jump(1);
        else if (b === "quad") c.jump(0.8);
        else if (b === "sloth") c.armWave = { from: k.sb ? c.armWave.from : c.t, to: c.t + 1.1, rate: 2.6 };
        else if (b !== "snake") c.nod = -0.6;
        w.burst(c, "star", 6);
        if (k.sb === 1) w.burst(c, "petal", 6);
      }
      if (b === "frog" && beat(k, [0.72, 1.47], "wb")) w.burst(c, "water", 10);
      return k.s > 1.9;
    },
    conga(c, k) {
      const b = k.body;
      if (k.sb == null) c.face(1);
      if (beat(k, [0.05, 0.65, 1.25])) {
        c.squash.v = 2.5;
        if (b === "quad" || b === "frog") c.jump(0.45);
        else if (b === "sloth") c.armWave = { from: k.sb ? c.armWave.from : c.t, to: c.t + 0.9, rate: 2.6 };
        else c.nod = b === "snake" ? 0.8 : -0.5;
        if (k.sb === 2) c.world.burst(c, "petal", 5);
      }
      return k.s > 1.8;
    },
    bow(c, k, dt) {
      const down = k.s < 0.75;
      if (down) c.nod = k.body === "snake" ? 0.9 : 0.8;
      c.duck = down ? Math.min(0.3, (c.duck || 0) + dt * 1.2) : Math.max(0, (c.duck || 0) - dt * 2);
      if (beat(k, [0.8])) {
        c.squash.v = 2.5;
        c.world.burst(c, "petal", 8);
      }
      return k.s > 1.3;
    }
  };
  function stageTrick(c, k, dt) {
    const run = RUN[k.kind];
    if (!run) return;
    if (k.s == null) {
      k.s = 0;
      k.body = stageBody(c);
      k.f0 = c.facing;
    }
    k.s += dt;
    if (run(c, k, dt)) k.t = 99;
  }
  function stageArm(c) {
    const a = c.armWave;
    if (!a || !(c.t >= a.from && c.t < a.to)) return null;
    const e = clamp4(Math.min((c.t - a.from) * 4, (a.to - c.t) * 4), 0, 1), ph = (c.t - a.from) * a.rate;
    return { w: e * e * (3 - 2 * e), x: 0.5 + 0.22 * Math.sin(ph), y: 0.7 + 0.2 * Math.cos(ph * 2) };
  }

  // js/critters.js
  var STEP = 1 / 60;
  var TAU4 = Math.PI * 2;
  var RAD = Math.PI / 180;
  var clamp5 = (v, a, b) => Math.max(a, Math.min(b, v));
  var lerp2 = (a, b, t) => a + (b - a) * t;
  var smooth = (t) => {
    t = clamp5(t, 0, 1);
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
  function spring2(o, target, stiff, damp, dt) {
    if (SNAP || !Number.isFinite(o.x) || !Number.isFinite(o.v)) {
      o.x = target;
      o.v = 0;
      return target;
    }
    return spring(o, target, stiff, damp, dt);
  }
  var dampFor = (stiff, ratio) => 2 * Math.sqrt(stiff) * ratio;
  var pictures = /* @__PURE__ */ new Map();
  var onPicture = null;
  function picture(src) {
    let p = pictures.get(src);
    if (!p) {
      p = { img: null, ok: false, failed: false };
      if (typeof Image !== "undefined") {
        const im = new Image();
        im.onload = () => {
          let told = false;
          const done2 = () => {
            if (told) return;
            told = true;
            p.ok = true;
            if (onPicture) onPicture();
          };
          try {
            if (typeof im.decode === "function" && typeof setTimeout === "function") {
              im.decode().then(done2, done2);
              setTimeout(done2, 500);
            } else done2();
          } catch (e) {
            done2();
          }
        };
        let tries = 0;
        im.onerror = () => {
          if (tries < 3 && typeof setTimeout === "function") {
            const wait = [500, 1500, 4e3][tries++];
            setTimeout(() => {
              try {
                im.src = src;
              } catch (e) {
                p.failed = true;
                if (onPicture) onPicture();
              }
            }, wait);
            return;
          }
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
  var SNAKE_PACE = { "snake-sfgarter": 1.6, "snake-kingcobra": 1.1, "snake-racer": 0.9, "snake-roundisland": 0.7 };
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
        let d = clamp5(s, 0, 1) * T;
        for (let i = 0; i < seg.length; i++) {
          if (d <= seg[i] || i === seg.length - 1) {
            const u = seg[i] ? Math.min(1, d / seg[i]) : 0;
            return [lerp2(pts[i][0], pts[i + 1][0], u), lerp2(pts[i][1], pts[i + 1][1], u)];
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
    const min = Math.abs(a - b) * 1.02 + 1e-3;
    if (d < min) {
      if (d < 1e-4) {
        dx = 0;
        dy = 1;
        d = 1;
      }
      bx = ax + dx / d * min;
      by = ay + dy / d * min;
      dx = bx - ax;
      dy = by - ay;
      d = min;
    }
    const along = (a * a - b * b + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a * a - along * along));
    const px = ax + dx / d * along, py = ay + dy / d * along, ox = -dy / d * off, oy = dx / d * off;
    if (!side) side = px + ox - 0.6 * (py + oy) > px - ox - 0.6 * (py - oy) ? 1 : -1;
    return { jx: px + ox * side, jy: py + oy * side, ex: bx, ey: by };
  }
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
  var QUAD_KINDS = {
    // Giant pandas: a slow, rolling, flat-footed four-beat walk, head carried low and swinging.
    //   (headK: how stiff the neck is, so how quickly the head turns; liftF: front feet carried higher than back ones)
    bear: {
      ride: 0.975,
      hip: 0.3,
      leg: 0.95,
      span: 0.56,
      stride: 1.3,
      duty: 0.68,
      lag: 0.22,
      lift: 0.14,
      liftF: 1.15,
      vault: 1,
      heel: 0.4,
      toe: 0.25,
      elbow: 1,
      knee: -1,
      headLow: 0.12,
      nod: 0.06,
      settle: 0.36,
      up: 1,
      ease: 14,
      headK: 70,
      fast: { from: 2.3, off: [0.52, 0.66, 0, 0.12], duty: 0.42, stride: 2.4, lift: 0.3, air: 0.1 }
    },
    // Red pandas: lighter and quicker on their feet, nearer a trot, the long tail held out behind.
    red: {
      ride: 0.96,
      hip: 0.25,
      leg: 0.92,
      droop: 0.2,
      stride: 1.35,
      duty: 0.62,
      lag: 0.32,
      lift: 0.16,
      liftF: 1.1,
      vault: 0.8,
      heel: 0.42,
      toe: 0.3,
      elbow: 1,
      knee: -1,
      headLow: 0.04,
      nod: 0.05,
      settle: 0.24,
      up: 0.95,
      ease: 18,
      headK: 110,
      fast: { from: 2.1, off: [0.5, 0.6, 0, 0.08], duty: 0.4, stride: 2.4, lift: 0.32, air: 0.14 }
    },
    // Koalas: an awkward waddling walk on the ground; in a hurry, a bounding gallop with the back feet landing together.
    koala: {
      ride: 0.93,
      hip: 0.22,
      leg: 0.88,
      stride: 1.1,
      duty: 0.66,
      lag: 0.27,
      lift: 0.17,
      liftF: 1.1,
      vault: 1,
      heel: 0.32,
      toe: 0.3,
      elbow: 1,
      knee: -1,
      headLow: 0.02,
      nod: 0.07,
      settle: 0.34,
      up: 1.05,
      sleepUp: 0.55,
      ease: 14,
      headK: 55,
      fast: { from: 1.5, off: [0.5, 0.58, 0, 0.06], duty: 0.42, stride: 2, lift: 0.3, air: 0.12 }
    },
    // Sloths on the ground: belly almost dragging, one long hooked arm at a time reaching far ahead, then hauling.
    sloth: {
      ride: 0.48,
      hip: 0.2,
      stride: 1.35,
      duty: 0.82,
      lag: 0.25,
      lift: 0.3,
      liftF: 1.5,
      vault: 0.25,
      heel: 0.3,
      toe: 0.7,
      elbow: 1,
      knee: -1,
      headLow: -0.1,
      nod: 0.03,
      settle: 1.2,
      up: 0.9,
      ease: 5,
      headK: 14,
      turn: 0.4,
      reachF: 0.5,
      reachB: 0.3,
      surge: 0.07
    },
    // Patagonian maras: long straight legs, a neat walk; at speed a bounding gallop, and now and then a stiff-legged stot.
    mara: {
      ride: 0.96,
      hip: 0.14,
      grazeRot: 0.75,
      grazeLow: 0.8,
      stride: 1.25,
      duty: 0.62,
      lag: 0.25,
      lift: 0.22,
      vault: 0.75,
      heel: 0.7,
      toe: 0.2,
      elbow: -1,
      knee: 1,
      headLow: 0,
      nod: 0.04,
      settle: 0.2,
      up: 0,
      ease: 18,
      headK: 130,
      fast: { from: 2.2, off: [0.5, 0.6, 0, 0.1], duty: 0.36, stride: 3, lift: 0.34, air: 0.16 },
      stot: { off: [0.03, 0.07, 0, 0.04], duty: 0.34, stride: 2.4, lift: 0.36, air: 0.4 }
    },
    // Guinea pigs: tiny legs under a low body, a level-backed scurrying trot.
    cavy: {
      ride: 0.86,
      hip: 0.3,
      legScale: 0.6,
      grazeRot: 0.2,
      stride: 1.5,
      duty: 0.6,
      lag: 0.5,
      lift: 0.16,
      vault: 0.3,
      heel: 0.5,
      toe: 0.2,
      elbow: 1,
      knee: -1,
      headLow: 0.03,
      nod: 0.02,
      settle: 0.14,
      up: 0,
      ease: 24,
      headK: 170,
      fast: { from: 2.2, off: [0.5, 0, 0, 0.5], duty: 0.5, stride: 1.9, lift: 0.2, air: 0 }
    }
  };
  function quadLegShape(pic, r, hipShare) {
    const key = r[0] + ":" + r[1];
    pic.quadGeo = pic.quadGeo || {};
    if (pic.quadGeo[key]) return pic.quadGeo[key];
    const w = r[2], h = r[3], hipY = h * hipShare;
    let colW = w * 0.5, kx = w * 0.42, ax = w * 0.42, hx = w * 0.42, ankY = h * 0.86, kneeY = hipY + (h * 0.86 - hipY) * 0.5, toe = w * 0.45, kr = w * 0.27, ar = w * 0.25, lum = 128;
    try {
      const c = document.createElement("canvas");
      c.width = w;
      c.height = h;
      const x = c.getContext("2d");
      x.drawImage(pic.img, r[0], r[1], w, h, 0, 0, w, h);
      const d = x.getImageData(0, 0, w, h).data, lo = new Int16Array(h), hi = new Int16Array(h);
      for (let y = 0; y < h; y++) {
        let l = -1, e = -1;
        for (let i = 0; i < w; i++) if (d[(y * w + i) * 4 + 3] > 90) {
          if (l < 0) l = i;
          e = i;
        }
        lo[y] = l;
        hi[y] = e;
      }
      const wid = (y) => hi[y] < 0 ? 0 : hi[y] - lo[y] + 1, mid = (y) => (lo[y] + hi[y]) / 2;
      let colY = Math.round(h * 0.6);
      colW = w;
      for (let y = Math.round(h * 0.45); y < h * 0.8; y++) if (wid(y) > 0 && wid(y) < colW) {
        colW = wid(y);
        colY = y;
      }
      let footTop = Math.round(h * 0.88);
      for (let y = colY; y < h - 2; y++) if (hi[y] > hi[colY] + colW * 0.2) {
        footTop = y;
        break;
      }
      ankY = Math.round(clamp5(footTop - colW * 0.04, h * 0.66, h * 0.93));
      ax = lo[ankY] + Math.min(wid(ankY), colW * 1.15) / 2;
      for (let y = footTop; y < h; y++) if (hi[y] - ax > toe || y === footTop) toe = hi[y] - ax;
      const len = ankY - hipY, yH = Math.round(hipY);
      kneeY = hipY + len * 0.5;
      if (wid(yH) > colW * 1.3) {
        let y = Math.round(hipY + len * 0.3);
        while (y < ankY && wid(y) > colW * 1.3) y++;
        kneeY = clamp5(y, hipY + len * 0.42, hipY + len * 0.6);
      }
      kneeY = Math.round(kneeY);
      kx = lo[kneeY] + Math.min(wid(kneeY), colW * 1.3) / 2;
      hx = lerp2(kx, mid(yH), 0.3);
      kr = Math.min(wid(kneeY), colW * 1.5) / 2;
      ar = Math.min(wid(ankY), colW * 1.15) / 2;
      let sum = 0, cnt = 0;
      for (let i = 0; i < d.length; i += 28) if (d[i + 3] > 200) {
        sum += d[i] * 0.3 + d[i + 1] * 0.6 + d[i + 2] * 0.1;
        cnt++;
      }
      if (cnt) lum = sum / cnt;
    } catch (e) {
    }
    const g = {
      hipY,
      kneeY,
      ankY,
      hx,
      kx,
      ax,
      colW,
      kr,
      ar,
      lum,
      toe: Math.max(toe, colW * 0.3) * 0.55,
      t: Math.hypot(kx - hx, kneeY - hipY),
      s: Math.hypot(ax - kx, ankY - kneeY),
      aT: Math.atan2(kneeY - hipY, kx - hx),
      aS: Math.atan2(ankY - kneeY, ax - kx)
    };
    pic.quadGeo[key] = g;
    return g;
  }
  function quadPiece(ctx, img, r, x0, x1, y0, y1, px, py, x, y, rot, sc2) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(rot);
    if (sc2 !== 1) ctx.scale(sc2, sc2);
    ctx.drawImage(img, r[0] + x0, r[1] + y0, x1 - x0, y1 - y0, x0 - px, y0 - py, x1 - x0, y1 - y0);
    ctx.restore();
  }
  function quadJoint(ctx, img, r, cx, cy, rad, x, y, rot, sc2) {
    const x0 = Math.max(0, cx - rad), y0 = Math.max(0, cy - rad), x1 = Math.min(r[2], cx + rad), y1 = Math.min(r[3], cy + rad);
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(rot);
    if (sc2 !== 1) ctx.scale(sc2, sc2);
    ctx.beginPath();
    ctx.arc(0, 0, rad, 0, TAU4);
    ctx.clip();
    ctx.drawImage(img, r[0] + x0, r[1] + y0, x1 - x0, y1 - y0, x0 - cx, y0 - cy, x1 - x0, y1 - y0);
    ctx.restore();
  }
  function quadFar(pic, shade) {
    const key = shade ? "quadFarShade" : "quadFarHaze";
    if (pic[key] === void 0) {
      pic[key] = null;
      try {
        const c = document.createElement("canvas");
        c.width = pic.img.naturalWidth;
        c.height = pic.img.naturalHeight;
        const x = c.getContext("2d");
        x.drawImage(pic.img, 0, 0);
        x.globalCompositeOperation = "source-atop";
        x.fillStyle = shade ? "rgba(40,36,36,0.22)" : "rgba(150,160,172,0.24)";
        x.fillRect(0, 0, c.width, c.height);
        pic[key] = c;
      } catch (e) {
        pic[key] = null;
      }
    }
    return pic[key];
  }
  var quadFrac = (v) => v - Math.floor(v);
  var QuadBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P2 = this.P, id = String(ch.id || ""), sloth = ch.rig.style === "sloth";
      const K = this.K = QUAD_KINDS[sloth ? "sloth" : id.startsWith("koala") ? "koala" : id === "capy-mara" ? "mara" : id.startsWith("capy") ? "cavy" : id.includes("red") ? "red" : id.startsWith("panda") ? "bear" : ch.move === "run" ? "mara" : "bear"];
      this.bw = P2.body[2];
      this.bh = P2.body[3];
      const raw = Math.min(P2.front[3], P2.back[3]) * 0.8;
      this.ls = K.legScale || 1;
      this.L = raw / 0.8 * (K.leg || 0.8) * this.ls;
      this.span = this.bw * (K.span || 0.5);
      this.H = this.L * K.ride;
      this.seat = this.bh * (0.5 - K.hip) * 0.96;
      this.joey = ch.rig.style === "joey";
      const neckless = ch.life && K === QUAD_KINDS.mara;
      this.nx = neckless ? 0.43 : 0.4;
      this.ny = neckless ? 0.42 : 0.24;
      this.hs = neckless ? 0.86 : 1;
      this.grazeRot = (K.grazeRot || 0) * (neckless ? 0.6 : 1);
      this.grazeDrop = neckless ? 0.3 : 0;
      const far = this.bw * 0.07, rf = (K.reachF || 0) * this.L, rb = (K.reachB || 0) * this.L, L = this.L;
      this.hipX = [this.span / 2, this.span / 2 + far, -this.span / 2, -this.span / 2 + far];
      this.rest = [this.span / 2 + rf + L * 0.03, this.span / 2 + rf + far - L * 0.05, -this.span / 2 - rb - L * 0.03, -this.span / 2 - rb + far + L * 0.05];
      this.off = [1 - K.lag, quadFrac(1.5 - K.lag), 0, 0.5];
      this.feet = [0, 1, 2, 3].map(() => ({ x: 0, from: 0, u: 1, sw: false, lift: 0, pitch: 0, set: false }));
      this.ph = ch.rand();
      this.fast = 0;
      this.stot = 0;
      this.still = 1;
      this.air = 0;
      this.up = 0;
      this.graze = 0;
      this.surge = 0;
      this.lastFacing = ch.facing;
      this.hb = this.H;
      this.hf = this.H;
      this.bob = 0;
      this.lie = ch.asleep;
      this.head = { x: 0, v: 0 };
      this.tail = { x: 0, v: 0 };
      this.wag = 0;
      this.ta = [0, 0, 0, 0, 0];
      this.tv = [0, 0, 0, 0, 0];
      this.give = { x: 0, v: 0 };
      this.fallV = 0;
      this.fall = 0;
      this.wasGround = true;
      this.hk = K.headK || 90;
      this.hd = dampFor(this.hk, 0.62);
      this.natural = raw * (sloth ? 0.6 : 0.9) + this.bh * 0.62 + P2.head[3] * 0.55;
      this.fit = sloth ? 0.66 : 0.8;
    }
    update(dt) {
      const ch = this.ch, K = this.K, k = ch.k, L = this.L, lie = this.lie = approach(this.lie, ch.asleep, 14, dt), feet = this.feet;
      const ground = !ch.airborne, vabs = Math.abs(ch.vx), moving = ground && vabs > ch.pace * 0.05, sp = clamp5(vabs / (ch.pace + 1e-6), 0, 1);
      const F2 = K.fast, T = K.stot, lps = vabs / (k * L + 1e-6), quick = !!F2 && moving && lps > F2.from;
      this.fast = approach(this.fast, quick ? 1 : 0, 5, dt);
      this.stot = approach(this.stot, T && quick && Math.sin(ch.t * 0.9 + ch.seedPhase) > 0.5 ? 1 : 0, 5, dt);
      const g = this.fast, st2 = this.stot;
      let duty = K.duty, S2 = K.stride, lift = K.lift, air = 0;
      if (g > 1e-3) {
        duty = lerp2(duty, F2.duty, g);
        S2 = lerp2(S2, F2.stride, g);
        lift = lerp2(lift, F2.lift, g);
        air = F2.air * g;
      }
      if (st2 > 1e-3) {
        duty = lerp2(duty, T.duty, st2);
        S2 = lerp2(S2, T.stride, st2);
        lift = lerp2(lift, T.lift, st2);
        air = lerp2(air, T.air, st2);
      }
      S2 *= L * (0.62 + 0.38 * sp);
      lift *= L;
      if (SNAP || !feet[0].set) for (let i = 0; i < 4; i++) {
        const ft = feet[i];
        ft.x = ch.x + ch.facing * this.rest[i] * k;
        ft.sw = false;
        ft.u = 1;
        ft.lift = 0;
        ft.pitch = 0;
        ft.set = true;
      }
      if (ch.facing !== this.lastFacing) {
        for (let i = 0; i < 4; i++) {
          const ft = feet[i];
          ft.x = 2 * ch.x - ft.x;
          ft.from = 2 * ch.x - ft.from;
        }
        this.lastFacing = ch.facing;
      }
      const dl = (Math.sign(ch.vx) || ch.facing) * ch.facing, dph = moving ? vabs * dt / (S2 * k) : 0;
      this.ph = quadFrac(this.ph + dph);
      this.still = moving ? 0 : this.still + dt;
      let swinging = 0, worst = -1, worstD = L * 0.16;
      for (let i = 0; i < 4; i++) if (feet[i].sw) swinging++;
      for (let i = 0; i < 4; i++) {
        const ft = feet[i];
        let o = this.off[i];
        if (g > 1e-3) o = lerp2(o, F2.off[i], g);
        if (st2 > 1e-3) o = lerp2(o, T.off[i], st2);
        const p = quadFrac(this.ph + o), home = this.rest[i];
        if (!ground) {
          ft.x = ch.x + ch.facing * home * k;
          ft.sw = false;
          ft.u = 1;
          ft.lift = 0;
          ft.pitch = approach(ft.pitch, 0, 20, dt);
          continue;
        }
        let want = 0;
        if (ft.sw) {
          const to = ch.x + ch.facing * (home + (moving ? dl * duty * S2 * 0.5 : 0)) * k;
          if (moving) {
            const up2 = p >= duty ? (p - duty) / (1 - duty) : p < duty * 0.5 ? 1 : 0;
            ft.u += dph / (1 - duty) + Math.max(0, up2 - ft.u) * Math.min(1, dt * 9);
          } else ft.u += dt / K.settle;
          if (ft.u >= 1) {
            ft.u = 1;
            ft.sw = false;
            ft.x = to;
            ft.lift = 0;
          } else {
            ft.x = lerp2(ft.from, to, smooth(ft.u));
            ft.lift = lift * (i < 2 ? K.liftF || 1 : 1) * (moving ? 1 : 0.55) * Math.pow(Math.sin(Math.PI * Math.pow(ft.u, 0.8)), 0.8);
          }
          want = lerp2(K.heel, -K.toe, smooth(ft.u * 1.2));
        } else {
          const local = (ft.x - ch.x) * ch.facing / k, behind = (home - local) * dl;
          if (moving) {
            if (p >= duty && behind > S2 * 0.1 || behind > S2 * (duty * 0.5 + 0.2)) {
              ft.sw = true;
              ft.u = 0;
              ft.from = ft.x;
            } else {
              const ts = p / duty;
              want = p < duty ? ts > 0.7 && behind > 0 ? K.heel * smooth((ts - 0.7) / 0.3) : ts < 0.1 ? -K.toe * (1 - ts / 0.1) : 0 : 0;
            }
          } else if (Math.abs(home - local) > worstD) {
            worst = i;
            worstD = Math.abs(home - local);
          }
        }
        ft.pitch = approach(ft.pitch, want, 26, dt);
      }
      if (!moving && ground && swinging === 0 && worst >= 0 && this.still > K.settle * 0.4) {
        const ft = feet[worst];
        ft.sw = true;
        ft.u = 0;
        ft.from = ft.x;
      }
      const hipH = (a, b) => {
        let n = 0, h = 0;
        for (let i = a; i <= b; i++) {
          const ft = feet[i];
          if (!ft.sw) {
            const d = (ft.x - ch.x) * ch.facing / k - this.rest[i];
            h += Math.sqrt(Math.max(this.H * this.H * 0.25, this.H * this.H - d * d * K.vault));
            n++;
          }
        }
        return n ? h / n : this.H + air * L * Math.sin(Math.PI * clamp5((feet[a].u + feet[b].u) / 2, 0, 1));
      };
      const still2 = moving ? 0 : 1, sit = smooth(Math.min(1, ch.sit * 2)) * still2, eating = ch.state === "eat" && still2 && ground;
      this.up = approach(this.up, eating && K.up && !lie ? 1 : 0, 4, dt);
      this.graze = approach(this.graze, eating && !K.up ? 1 : 0, 4, dt);
      this.air = approach(this.air, ground ? 0 : 1, 14, dt);
      this.fall = approach(this.fall, ground ? 0 : clamp5(-ch.vy / (ch.g * 0.12 + 1e-6), 0, 1), 10, dt);
      const up = this.up, low = Math.max(sit, up), seat = this.seat, napUp = K.sleepUp || 0;
      let hb = ground ? hipH(2, 3) : this.H, hf = ground ? hipH(0, 1) : this.H;
      if (g > 1e-3) {
        const mid = (hb + hf) / 2, d = clamp5(hf - hb, -this.span * 0.3, this.span * 0.3);
        hb = mid - d / 2;
        hf = mid + d / 2;
      }
      hf = lerp2(hf, Math.max(seat, hf * (K.grazeLow || 0.9)), this.graze);
      hb = lerp2(hb, seat, low);
      hf = lerp2(hf, hf * 0.88, sit * (1 - up));
      hf = lerp2(hf, seat + this.span * Math.sin(K.up || 0), up);
      hb = lerp2(hb, seat, lie);
      hf = lerp2(hf, seat + this.span * Math.sin(napUp), lie);
      if (!ground) this.fallV = ch.vy;
      else if (!this.wasGround && !SNAP) this.give.v += clamp5(-this.fallV / (ch.g * 0.3 + 1e-6), 0, 1.4) * 5;
      this.wasGround = ground;
      spring2(this.give, 0, 150, dampFor(150, 0.42), dt);
      const give = clamp5(this.give.x, -0.25, 0.6) * L;
      const breath = ground ? Math.sin(ch.t * ch.breathRate + ch.seedPhase) * L * 0.012 * (1 + ch.pant) * (1 - g) : 0;
      this.hb = approach(this.hb, hb - give * 0.8, K.ease, dt);
      this.hf = approach(this.hf, hf - give + breath, K.ease, dt);
      const idle = !moving && ground && lie < 0.5 ? smooth(clamp5((this.still - 1) / 2.5, 0, 1)) : 0;
      this.surge = approach(this.surge, (moving && K.surge ? Math.sin(this.ph * TAU4 * 2 + 1.2) * K.surge * L : 0) + idle * Math.sin(ch.t * 0.42 + ch.seedPhase * 3) * 0.035 * L * (1 - up), 8, dt);
      const chew = up * (0.22 + 0.05 * Math.sin(ch.t * 13) + 0.2 * Math.max(0, Math.sin(ch.t * 1.7 + ch.seedPhase)));
      const sniffing = (ch.sniff > 0 ? (0.55 + 0.12 * Math.sin(ch.t * 16)) * (1 - up) : 0) + this.graze * this.grazeRot;
      const stride = moving ? Math.sin((this.ph - K.lag) * TAU4 * 2 + 0.5) * K.nod * (1 - g) + K.headLow * sp + air * 0.5 * Math.sin(this.ph * TAU4 + 1) : 0;
      if (ch.flick) this.head.v += ch.flick * 2.4 * Math.sqrt(this.hk / 90);
      spring2(this.head, stride + ch.look * 0.3 + lie * (0.42 + napUp * 0.6) + ch.nod + sniffing + chew + Math.sin(ch.t * 0.8 + ch.seedPhase) * 0.05 + ch.tilt + this.give.x * 0.12, this.hk, this.hd, dt);
      this.wag = Math.max(0, this.wag - dt);
      spring(this.tail, 0.12 - 0.3 * sp + (moving ? Math.sin(this.ph * TAU4 + 0.8) * 0.09 : 0) + ch.wind * 0.3 + (this.wag > 0 ? Math.sin(ch.t * 14) * 0.4 * Math.min(1, this.wag * 2.5) : Math.sin(ch.t * 1.3 + ch.seedPhase) * 0.07) - lie * 0.3 + up * 0.5 - this.give.x * 0.4, 60, 9, dt);
      this.ta[0] = this.tail.x - (K.droop || 0.5);
      const ta = this.ta, tv = this.tv;
      for (let i = 1; i < ta.length; i++) {
        const to = ta[i - 1] + 0.14;
        if (SNAP || !Number.isFinite(ta[i] + tv[i])) {
          ta[i] = to;
          tv[i] = 0;
          continue;
        }
        const kk = 170 - i * 28;
        tv[i] += ((to - ta[i]) * kk - tv[i] * dampFor(kk, 0.5)) * dt;
        ta[i] = clamp5(ta[i] + tv[i] * dt, to - 1.2, to + 1.2);
      }
      this.top = (this.hb + this.hf) / 2 + this.bh * 0.62 + this.P.head[3] * 0.5 * (1 - lie * 0.6) + up * this.span * 0.25;
    }
    frame() {
      const breathe = 1 + Math.sin(this.ch.t * this.ch.breathRate + this.ch.seedPhase) * 0.032 * (1 + this.ch.pant) + voiceOf(this.ch).sac * 0.07;
      const rot = -Math.asin(clamp5((this.hf - this.hb) / this.span, -0.92, 0.92));
      return { rot, cx: -(this.span / 2) * (1 - Math.cos(rot)) + this.surge, cy: -((this.hb + this.hf) / 2 + this.bh * this.K.hip) - this.bob, breathe };
    }
    at(f, lx, ly) {
      const c = Math.cos(f.rot), s = Math.sin(f.rot);
      return { x: f.cx + lx * c - ly * s, y: f.cy + lx * s + ly * c };
    }
    // Where the neck joins the head and how the head is turned: the head stays nearly level as the body pitches.
    headPose(f) {
      const lie = this.lie, n = this.at(f, this.bw * this.nx, -this.bh * lerp2(this.ny, 0.24, lie));
      n.y += lie * this.bh * 0.16 + this.graze * this.grazeDrop * this.bh;
      n.rot = f.rot * 0.3 + this.head.x;
      return n;
    }
    // The top of the skull, turned and lowered exactly as the head picture is drawn, so a hat stays on while the
    // animal eats, sits, looks round or sleeps.
    headAnchor() {
      const n = this.headPose(this.frame()), a = n.rot, hw = this.P.head[2] * this.hs, hh = this.P.head[3] * this.hs;
      const crown = this.ch.rig.crown || QUAD_CROWN[this.ch.id] || [0.48, 0.12];
      const ox = (crown[0] - 0.34) * hw, oy = (crown[1] - 0.7) * hh, c = Math.cos(a), s = Math.sin(a);
      return { x: n.x + ox * c - oy * s, y: n.y + ox * s + oy * c, rot: a };
    }
    // Where a paw goes when the animal sits up to eat: the near one holds the food at the mouth, the far one steadies it.
    paw(hp, farS) {
      const hw = this.P.head[2], hh = this.P.head[3], c = Math.cos(hp.rot), s = Math.sin(hp.rot);
      const lx = hw * (farS ? 0.58 : 0.52), ly = hh * (farS ? 0.44 : 0.3) + hh * 0.05 * Math.sin(this.ch.t * 1.7 + this.ch.seedPhase);
      return { x: hp.x + lx * c - ly * s, y: hp.y + lx * s + ly * c };
    }
    // One leg: a thigh, a shank and a foot cut from the leg picture, turning at the hip, the knee and the ankle.
    leg(ctx, f, hp, i) {
      const P2 = this.P, K = this.K, ch = this.ch, front = i < 2, farS = i & 1;
      const name = front ? farS && P2.frontFar ? "frontFar" : "front" : farS && P2.backFar ? "backFar" : "back", r = P2[name];
      if (!r || !ch.partsPic.ok) return;
      const ls = this.ls, L = this.L, g = quadLegShape(ch.partsPic, r, 1 - L / ls / r[3]), ft = this.feet[i];
      const a = (r[3] - g.ankY) * ls, tl = g.toe * ls, len = (g.t + g.s) * ls, depth = farS ? -L * 0.04 : 0;
      const hip = this.at(f, this.hipX[i], this.bh * K.hip);
      hip.y += depth;
      let th = ft.pitch, c = Math.cos(th), s = Math.sin(th);
      const fx = (ft.x - ch.x) * ch.facing / ch.k, gy = depth - ft.lift;
      let ax = th > 0 ? fx + tl - tl * c + a * s : fx + a * s, ay = th > 0 ? gy - tl * s - a * c : gy - a * c;
      const mix = (w2, x, y, t2) => {
        ax = lerp2(ax, x, w2);
        ay = lerp2(ay, y, w2);
        th = lerp2(th, t2, w2);
      };
      const lie = this.lie, up = this.up, sit = smooth(Math.min(1, ch.sit * 2)) * (Math.abs(ch.vx) > ch.pace * 0.05 ? 0 : 1);
      if (!front && sit > 0.01) mix(sit * (1 - up), hip.x + L * 0.34, depth - a, 0);
      if (up > 0.01) {
        if (front) {
          const p = this.paw(hp, farS);
          mix(up, p.x, p.y, 0.9);
        } else mix(up, hip.x + len * 0.8, depth - a * 0.8, -1.15);
      }
      if (lie > 0.01) mix(lie, hip.x + L * (front ? 0.85 : 0.62), depth - a, 0);
      if (this.air > 0.01) {
        const fl = this.fall;
        mix(this.air, hip.x + L * (front ? lerp2(0.36, 0.3, fl) : lerp2(-0.4, -0.12, fl)), hip.y + len * (front ? lerp2(0.58, 0.95, fl) : lerp2(0.72, 0.95, fl)), front ? lerp2(-0.45, -0.15, fl) : lerp2(0.9, 0.2, fl));
      }
      if (i === 2 && ch.scratch > 0 && !ch.airborne) {
        const w2 = smooth(Math.min(1, ch.scratch * 3));
        mix(w2, hip.x + L * 0.55, hip.y + L * (0.2 + 0.06 * Math.sin(ch.t * 26)), 0.4);
      }
      if (i === 0 && ch.armWave && !ch.airborne) {
        const aw = stageArm(ch);
        if (aw) mix(aw.w, hip.x + L * aw.x, hip.y - L * aw.y, -0.6);
      }
      {
        const lo = Math.abs(g.t - g.s) * ls * 1.05 + 1, qx = ax - hip.x, qy = ay - hip.y, qd = Math.hypot(qx, qy);
        if (qd < lo) {
          if (qd < 1e-3) ay = hip.y + lo;
          else {
            ax = hip.x + qx / qd * lo;
            ay = hip.y + qy / qd * lo;
          }
        }
      }
      let kn = reach(hip.x, hip.y, ax, ay, g.t * ls, g.s * ls, front ? K.elbow : K.knee);
      if (kn.jy > depth - g.kr * ls * 0.5) kn = reach(hip.x, hip.y, ax, ay, g.t * ls, g.s * ls, front ? -K.elbow : -K.knee);
      const img = farS && (ch.life ? quadFar(ch.partsPic, g.lum > 75) : this.farPicture()) || ch.partsPic.img, w = r[2];
      const aS = Math.atan2(kn.ey - kn.jy, kn.ex - kn.jx) - g.aS, aT = Math.atan2(kn.jy - hip.y, kn.jx - hip.x) - g.aT;
      quadJoint(ctx, img, r, g.kx, g.kneeY, g.kr, kn.jx, kn.jy, (aS + aT) / 2, ls);
      quadJoint(ctx, img, r, g.ax, g.ankY, g.ar, kn.ex, kn.ey, aS, ls);
      quadPiece(ctx, img, r, 0, w, g.ankY - 1, r[3], g.ax, g.ankY, kn.ex, kn.ey, th, ls);
      quadPiece(ctx, img, r, 0, w, g.kneeY - 1, g.ankY + 1, g.kx, g.kneeY, kn.jx, kn.jy, aS, ls);
      quadPiece(ctx, img, r, 0, w, 0, g.kneeY + 1, g.hx, g.hipY, hip.x, hip.y, aT, ls);
      if (this.dbg) {
        ctx.fillStyle = farS ? "#0ff" : "#ff0";
        for (const q of [[hip.x, hip.y], [kn.jx, kn.jy], [kn.ex, kn.ey], [fx, gy]]) ctx.fillRect(q[0] - 4, q[1] - 4, 8, 8);
      }
    }
    draw(ctx) {
      const P2 = this.P, f = this.frame(), ch = this.ch, hp = this.headPose(f), up = this.up;
      if (!this.feet[0].set) return;
      this.leg(ctx, f, hp, 3);
      this.leg(ctx, f, hp, 1);
      if (ch.rig.tail && P2.extra) {
        const t0 = this.at(f, -this.bw * 0.4, this.bh * 0.1), seg = P2.extra[2] * 0.94 / this.ta.length, pts = [[t0.x, t0.y]];
        for (const a of this.ta) {
          const p = pts[pts.length - 1];
          pts.push([p[0] - Math.cos(a + f.rot) * seg, Math.min(-P2.extra[3] * 0.3, p[1] - Math.sin(a + f.rot) * seg)]);
        }
        this.bent(ctx, "extra", pts, { cap: 0.06, across: true });
      }
      ctx.save();
      ctx.translate(f.cx, f.cy);
      ctx.rotate(f.rot);
      ctx.scale(1, f.breathe);
      this.part(ctx, "body", this.bw / 2, this.bh / 2);
      ctx.restore();
      this.leg(ctx, f, hp, 2);
      const food = !ch.rig.tail && P2.extra, held = up > 0.5;
      if (!held) this.leg(ctx, f, hp, 0);
      if (food && this.graze > 0.02) {
        ctx.save();
        ctx.globalAlpha *= clamp5(this.graze * 1.5, 0, 1);
        this.put(ctx, "extra", hp.x + (Math.cos(hp.rot) * 0.6 + Math.sin(hp.rot) * 0.1) * P2.head[2], 0, 0, P2.extra[2] / 2, P2.extra[3], 0.6, 0.6);
        ctx.restore();
      }
      this.put(ctx, this.eyesShut() && P2.headShut ? "headShut" : "head", hp.x, hp.y, hp.rot, P2.head[2] * 0.34, P2.head[3] * 0.7, this.hs, this.hs);
      quadMouth(ctx, this, hp);
      if (held) {
        if (food) {
          const p = this.paw(hp, 0);
          ctx.save();
          ctx.globalAlpha *= clamp5(up * 2 - 1, 0, 1);
          this.put(ctx, "extra", p.x, p.y, hp.rot - 0.55, P2.extra[2] * 0.5, P2.extra[3] * 0.72, 0.62, 0.62);
          ctx.restore();
        }
        this.leg(ctx, f, hp, 0);
      }
    }
  };
  var FROG_HOP = { duty: 0.7, off: [0.42, 0.92, 0, 0.5], stride: 0.5, rise: 0.2, hand: 0.14, sway: 0, wave: 0, pump: 2.4 };
  var FROG_TOAD = { duty: 0.68, off: [0.42, 0.92, 0, 0.5], stride: 0.85, rise: 0.7, hand: 0.22, sway: 0.3, wave: 0, pump: 2.9 };
  var FROG_WAVER = Object.assign({}, FROG_TOAD, { wave: 1 });
  var FROG_CREEP = { duty: 0.8, off: [0.3, 0.8, 0, 0.5], stride: 0.8, rise: 0.62, hand: 0.42, sway: 1, wave: 0, pump: 1.7 };
  function frogStyle(ch) {
    if (ch.move === "hop") return FROG_HOP;
    if (ch.id === "golden") return FROG_WAVER;
    if (/leaf|bluesided/.test(ch.id)) return FROG_CREEP;
    return FROG_TOAD;
  }
  var FrogBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P2 = this.P, m = this.m = ch.rig.limb != null ? ch.rig.limb : ch.move === "hop" ? 0.55 : 0.64;
      this.bw = P2.body[2];
      this.bh = P2.body[3];
      this.lt = P2.thigh[3] * 0.8 * m;
      this.ls = P2.shin[3] * 0.8 * m;
      this.la = P2.arm[3] * 0.84 * m;
      const fm = this.fm = ch.move === "hop" ? m : m * 0.78;
      this.lf = P2.foot[2] * 0.86 * fm;
      this.footH = P2.foot[3] * fm;
      this.kneeR = P2.thigh[2] * m * 0.36;
      this.reachL = this.lt + this.ls;
      this.sitH = this.lt * 0.3 + this.footH * 0.7;
      this.st = frogStyle(ch);
      this.hopper = ch.move === "hop";
      this.rest = [this.bw * 0.34, this.bw * 0.43, -this.bw * 0.24, -this.bw * 0.18];
      this.ft = null;
      this.ph = ch.rand();
      this.walk = 0;
      this.faced = ch.facing;
      this.sit = ch.rig.sit != null ? ch.rig.sit : 0;
      this.pitch = { x: this.sit, v: 0 };
      this.hip = this.sitH;
      this.fwd = 0;
      this.wasAir = false;
      this.airT = 0;
      this.land = 0;
      this.power = 1;
      this.fp = 0;
      this.legs = [0, 1].map(() => ({ held: false, fly: 0, ox: 0, oy: 0, fa: 0, hx: 0, hy: 0, kx: 0, ky: 0, ax: 0, ay: 0, rot: 0, flip: 1 }));
      this.arms = [0, 1].map(() => ({ off: false, fly: 0, ox: 0, oy: 0, sx: 0, sy: 0, ex: 0, ey: 0, hx: 0, hy: 0 }));
      this.waveA = 0;
      this.swallow = 0;
      this.nod0 = 0;
      this.ready = false;
      this.strA = 0;
      this.hand = { x: 0, y: 0 };
      this.settle = { x: 0, v: 0 };
      this.natural = this.bh * 0.95 + this.sitH;
      this.fit = 0.66;
    }
    eyesShut() {
      return super.eyesShut() || this.swallow > 0 && this.swallow < 0.3;
    }
    // a frog shuts its eyes to swallow: they sink in and push the food down
    plant() {
      const ch = this.ch;
      if (!this.ft) this.ft = this.rest.map(() => ({ x: 0, lift: 0, u: 1, from: 0, walk: false }));
      for (let i = 0; i < 4; i++) {
        const o = this.ft[i];
        o.x = ch.x + ch.facing * this.rest[i] * ch.k;
        o.lift = 0;
        o.u = 1;
      }
    }
    // Walking: each hand and foot stays where it was put while the body travels over it, then lifts and swings
    // forward when its turn in the cycle comes. Standing still, a limb left out of place steps back under the body.
    gait(dt, moving) {
      const ch = this.ch, st2 = this.st, k = ch.k, S2 = st2.stride * this.bw * k, dir = Math.sign(ch.vx) || ch.facing;
      const d = moving ? Math.abs(ch.vx) * dt / S2 : 0, ph0 = this.ph;
      this.ph += d;
      let busy = 0;
      for (let i = 0; i < 4; i++) if (this.ft[i].u < 1) busy++;
      for (let i = 0; i < 4; i++) {
        const o = this.ft[i], home = ch.x + ch.facing * this.rest[i] * k, high = i < 2 ? st2.hand * this.la : this.lt * 0.3;
        if (o.u < 1) {
          o.u = Math.min(1, o.u + Math.max(o.walk ? d / (1 - st2.duty) : 0, dt / (o.walk && moving ? 2 : 0.24)));
          o.x = lerp2(o.from, home + (moving ? dir * S2 * st2.duty * 0.5 : 0), smooth(o.u));
          o.lift = o.u >= 1 ? 0 : Math.sin(Math.PI * o.u) * high * (o.walk ? 1 : 0.5);
        } else {
          const behind = (home - o.x) * dir;
          if (moving && (Math.floor(this.ph - st2.off[i]) > Math.floor(ph0 - st2.off[i]) || behind > S2 * (st2.duty * 0.5 + 0.14))) {
            o.from = o.x;
            o.u = 0;
            o.walk = true;
          } else if (!moving && Math.abs(home - o.x) > S2 * 0.1 && busy === 0) {
            o.from = o.x;
            o.u = 0;
            o.walk = false;
            busy = 1;
          }
        }
      }
    }
    update(dt) {
      const ch = this.ch, st2 = this.st, k = ch.k, air = ch.airborne, L = this.reachL, la = this.la, bw = this.bw, bh = this.bh, gy = ch.y / k;
      if (!this.ft || SNAP || ch.facing !== this.faced) {
        this.plant();
        this.faced = ch.facing;
      }
      if (air && !this.wasAir) {
        this.airT = 0;
        this.legs[0].held = this.legs[1].held = true;
        this.power = clamp5(Math.hypot(ch.vx, ch.vy) / (ch.size * 2.6), 0.25, 1);
      }
      if (!air && this.wasAir) {
        this.plant();
        this.land = 1;
        this.legs[0].held = this.legs[1].held = false;
        if (!SNAP) this.settle.v += 5 + 4 * this.power;
      }
      spring2(this.settle, 0, 170, dampFor(170, 0.4), dt);
      this.wasAir = air;
      this.land = Math.max(0, this.land - dt * 3.2);
      if (air) this.airT += dt;
      const moving = !air && Math.abs(ch.vx) > ch.pace * 0.06;
      if (!air) this.gait(dt, moving);
      this.walk = approach(this.walk, moving ? 1 : 0, 6, dt);
      if (!this.hopper) {
        this.rest[2] = -bw * (0.27 - 0.03 * this.walk);
        this.rest[3] = this.rest[2] + bw * 0.06;
      }
      const w = this.walk, push = air ? 0 : ch.launch, eating = ch.state === "eat" && !air, special = ch.state === "special" && !air;
      let fp = 0;
      if (air) {
        const tl = (ch.vy + Math.sqrt(ch.vy * ch.vy + 2 * ch.g * Math.max(0, ch.y))) / ch.g;
        fp = this.airT / (this.airT + tl + 1e-6);
      }
      this.fp = fp;
      if (eating && ch.nod > 0.4 && this.nod0 <= 0.4) this.swallow = 0.62;
      this.nod0 = ch.nod;
      this.swallow = Math.max(0, this.swallow - dt);
      const gulpDip = this.swallow > 0 && this.swallow < 0.3 ? Math.sin(Math.PI * this.swallow / 0.3) : 0, lunge = eating ? clamp5(ch.nod * 1.6, 0, 1) : 0;
      const squash = Math.sin(Math.PI * Math.min(1, this.land * 1.2)), beat2 = Math.sin(this.ph * TAU4 * 2);
      const ground = this.sitH * (1 - 0.3 * ch.crouch - 0.36 * ch.asleep - 0.4 * squash - 0.3 * clamp5(this.settle.x, -0.4, 0.8)) + w * this.lt * (st2.rise + 0.05 * beat2);
      this.hip = approach(this.hip, air ? L * 0.5 : lerp2(ground, L * 0.62, push), air ? 7 : push > 0 ? 40 : this.land > 0 ? 13 : 16, dt);
      this.fwd = approach(this.fwd, air ? 0 : push * L * 0.75 + lunge * bw * 0.2 + w * st2.sway * bw * 0.035 * Math.sin(this.ph * TAU4 * 2 + 1), air ? 5 : push > 0 ? 40 : 18, dt);
      let pitch = this.sit + ch.asleep * 0.22 + gulpDip * 0.07 + ch.tilt * 0.3 + clamp5(this.settle.x, -0.4, 0.8) * 0.08;
      if (air) pitch = this.sit + clamp5(-Math.atan2(ch.vy, Math.abs(ch.vx) + ch.size * 0.5) * 0.62 + 0.14, -0.24, 0.42);
      else if (push > 0) pitch = this.sit - 0.16 * push;
      else pitch += w * (clamp5(Math.asin(clamp5((this.hip + bh * 0.08 - la * 0.84) / (bw * 0.5), -0.2, 0.6)), 0, 0.34) + 0.025 * Math.sin(this.ph * TAU4 * 2 + 2.2)) - 0.1 * ch.crouch + lunge * 0.1;
      if (ch.flick) this.pitch.v += ch.flick * 0.9;
      spring(this.pitch, pitch + ch.nod * 0.5, 120, 14, dt);
      this.top = this.hip + bh;
      const f = this.frame();
      const th = clamp5(Math.atan2(ch.vy, Math.abs(ch.vx) + ch.size * 0.4), lerp2(0.85, -0.45, clamp5(Math.abs(ch.vx) / (ch.size * 1.5), 0, 1)), 1.15), ext = L * lerp2(0.6, 0.985, this.power);
      const fold = air ? smooth((fp - 0.5) / 0.5) * 0.8 : 1, R = L * 0.975, toeR = this.lf * 0.9;
      for (let j = 0; j < 2; j++) {
        const lg = this.legs[j], o = this.ft[2 + j], hp = this.at(f, -bw * 0.3, bh * 0.3);
        if (j) {
          hp.x += bw * 0.06;
          hp.y -= bh * 0.03;
        }
        let ax = (o.x - ch.x) * ch.facing / k, ay = gy - this.footH * 0.3 - o.lift, rot = o.u < 1 ? Math.asin(Math.min(1, o.lift / (this.lf * 0.9))) * (1 - 1.5 * smooth((o.u - 0.25) / 0.6)) : 0, flip = 1, over = false;
        if (j === 1) this.strA = approach(this.strA, ch.stretch > 0 && !air && !(st2.wave && special) ? Math.sin(Math.PI * Math.min(1, ch.stretch / 0.9)) : 0, air ? 60 : 24, dt);
        if (j === 1 && this.strA > 2e-3) {
          const a = this.strA;
          ax -= L * 0.8 * a;
          ay -= this.footH * 0.35 * a;
          flip = 1 - 2 * smooth(a * 1.4);
        }
        if (flip === 1 && Math.hypot(ax - hp.x, ay - hp.y) > R) {
          const tx = ax + toeR, D = Math.hypot(hp.x - tx, hp.y - ay), c = (D * D + toeR * toeR - R * R) / (2 * D * toeR);
          if (c >= 1) over = true;
          const b = Math.acos(clamp5(c, -1, 1)), to = Math.atan2(hp.y - ay, hp.x - tx), a1 = to - b;
          ax = tx + Math.cos(a1) * toeR;
          ay = ay + Math.sin(a1) * toeR;
          rot = a1 + Math.PI;
        }
        if (air && lg.held && (over || this.airT > 0.12)) {
          lg.held = false;
          lg.ox = ax - hp.x;
          lg.oy = ay - hp.y;
          lg.fa = rot;
        }
        if (!lg.held) {
          const rate = 26 - j * 6;
          lg.ox = approach(lg.ox, lerp2(-Math.cos(th) * ext, -0.1 * L, fold), rate, dt);
          lg.oy = approach(lg.oy, lerp2(Math.sin(th) * ext, 0.4 * L, fold), rate, dt);
          lg.fa = approach(lg.fa, lerp2(Math.PI - th, 0, fold), rate, dt);
        }
        lg.fly = approach(lg.fly, air && !lg.held ? 1 : 0, air ? 60 : 14, dt);
        if (lg.fly > 2e-3) {
          ax = lerp2(ax, hp.x + lg.ox, lg.fly);
          ay = Math.min(lerp2(ay, hp.y + lg.oy, lg.fly), gy - this.footH * 0.3);
          rot = lerp2(rot, lg.fa, lg.fly);
        }
        if (rot > 0 && rot < Math.PI) {
          const lim = Math.asin(clamp5((gy - ay) / (this.lf * 1.08), 0, 1));
          rot = rot < Math.PI / 2 ? Math.min(rot, lim) : Math.max(rot, Math.PI - lim);
        }
        const kn = reach(hp.x, hp.y, ax, ay, this.lt, this.ls, -1);
        let kx = kn.jx, ky = kn.jy;
        const g = (1 - lg.fly) * (1 - push) * (1 - smooth((Math.hypot(kn.ex - hp.x, kn.ey - hp.y) / L - 0.72) / 0.2));
        if (g > 2e-3) {
          const drop = (gy - hp.y) * (0.12 + 0.22 * w), s = clamp5((hp.x + bw * 0.12 - kn.ex) / (bw * 0.6), 0, 1), run = Math.sqrt(Math.max(0, this.lt * this.lt * 0.85 - drop * drop));
          kx = lerp2(kx, hp.x + lerp2(1, -0.3, s) * run, g);
          ky = lerp2(ky, hp.y + drop, g);
        }
        lg.hx = hp.x;
        lg.hy = hp.y;
        lg.kx = kx;
        lg.ky = Math.min(ky, gy - this.kneeR);
        lg.ax = kn.ex;
        lg.ay = kn.ey;
        lg.rot = rot;
        lg.flip = flip;
      }
      const waving = st2.wave && (ch.reachT > 0 && !eating || special && ch.stateT > 0.25 && ch.stateT < 2.3);
      this.waveA = approach(this.waveA, waving ? 1 : 0, waving ? 9 : 7, dt);
      const reachQ = smooth((fp - 0.3) / 0.4), lifted = air || push > 0.3;
      for (let j = 0; j < 2; j++) {
        const ar = this.arms[j], o = this.ft[j], sh = this.at(f, bw * 0.2, bh * 0.22);
        if (j) sh.x += bw * 0.07;
        let hx = (o.x - ch.x) * ch.facing / k, hy = gy - la * 0.03 - o.lift;
        const hx0 = hx, hy0 = hy;
        if (j === 0 && !air) {
          if (this.waveA > 2e-3) {
            const a = ch.t * 8.5;
            hx = lerp2(hx, sh.x + la * (0.62 + 0.2 * Math.cos(a)), this.waveA);
            hy = lerp2(hy, sh.y - la * (0.2 + 0.3 * Math.sin(a)), this.waveA);
          } else if (ch.reachT > 0) {
            const a = Math.sin(Math.PI * Math.min(1, ch.reachT / (eating ? 0.5 : 0.8)));
            if (eating) {
              const mo = this.at(f, bw * 0.45, bh * 0.02);
              hx = lerp2(hx, mo.x, a);
              hy = lerp2(hy, mo.y, a);
            } else {
              hx += la * 0.5 * a;
              hy -= la * 0.7 * a;
            }
          }
        }
        if (j === 0) {
          const e = this.hand;
          e.x = approach(e.x, hx - hx0, 30, dt);
          e.y = approach(e.y, hy - hy0, 30, dt);
          hx = hx0 + e.x;
          hy = hy0 + e.y;
        }
        if (lifted && !ar.off) {
          ar.ox = hx - sh.x;
          ar.oy = hy - sh.y;
        }
        ar.off = lifted;
        if (lifted || ar.fly > 2e-3) {
          const rate = 24 - j * 5;
          if (lifted) {
            ar.ox = approach(ar.ox, lerp2(-0.34 * la, 0.6 * la, reachQ), rate, dt);
            ar.oy = approach(ar.oy, lerp2(0.68 * la, 0.74 * la, reachQ), rate, dt);
          }
          ar.fly = approach(ar.fly, lifted ? 1 : 0, lifted ? 40 : 20, dt);
          hx = lerp2(hx, sh.x + ar.ox, ar.fly);
          hy = Math.min(lerp2(hy, sh.y + ar.oy, ar.fly), gy - la * 0.03);
        }
        const el = reach(sh.x, sh.y, hx, hy, la * 0.52, la * 0.52, 1);
        ar.sx = sh.x;
        ar.sy = sh.y;
        ar.ex = el.jx;
        ar.ey = el.jy;
        ar.hx = el.ex;
        ar.hy = el.ey;
      }
      this.ready = true;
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
    bone(ctx, name, ax, ay, bx, by, base) {
      const r = this.P[name] || this.P[base], m = this.m, len = Math.hypot(bx - ax, by - ay);
      ctx.save();
      ctx.translate(ax, ay);
      ctx.rotate(Math.atan2(by - ay, bx - ax) - Math.PI / 2);
      ctx.scale(m, len / (r[3] * 0.8));
      this.part(ctx, this.P[name] ? name : base, r[2] / 2, r[3] * 0.1);
      ctx.restore();
    }
    drawLeg(ctx, j, sfx) {
      const P2 = this.P, lg = this.legs[j], m = this.fm;
      this.put(ctx, P2["foot" + sfx] ? "foot" + sfx : "foot", lg.ax, lg.ay, lg.rot, P2.foot[2] * 0.07, P2.foot[3] * 0.5, m * lg.flip, m);
      this.bone(ctx, "shin" + sfx, lg.kx, lg.ky, lg.ax, lg.ay, "shin");
      this.bone(ctx, "thigh" + sfx, lg.hx, lg.hy, lg.kx, lg.ky, "thigh");
    }
    drawArm(ctx, j, sfx) {
      const P2 = this.P, ar = this.arms[j];
      this.bent(ctx, P2["arm" + sfx] ? "arm" + sfx : "arm", [[ar.sx, ar.sy], [ar.ex, ar.ey], [ar.hx, ar.hy]], { cap: 0.08, wide: this.m });
    }
    draw(ctx) {
      if (!this.ready) return;
      const P2 = this.P, f = this.frame(), ch = this.ch, air = ch.airborne, name = this.eyesShut() && P2.bodyShut ? "bodyShut" : "body", r = P2[name];
      this.drawLeg(ctx, 1, "Far");
      this.drawArm(ctx, 1, "Far");
      const flank = 1 + Math.sin(ch.t * (ch.asleep > 0.5 ? 1.6 : 3.1) + ch.seedPhase) * 0.014 * (air ? 0 : 1);
      const deep = Math.min(1, ch.gulp) + (this.swallow > 0 && this.swallow < 0.3 ? 1 : 0);
      const throat = air ? 0 : voiceOf(ch).sac * 0.45 + (0.5 + 0.5 * Math.sin(ch.t * TAU4 * this.st.pump * (deep > 0 ? 0.6 : 1) + ch.seedPhase)) * (0.1 + 0.16 * Math.min(1, deep)) * (1 - 0.7 * ch.asleep);
      ctx.save();
      ctx.translate(f.cx, f.cy);
      ctx.rotate(f.rot);
      ctx.scale(1, flank * (1 - 0.08 * ch.asleep));
      frogSac(ctx, this, r);
      this.part(ctx, name, this.bw / 2, this.bh / 2);
      if (throat > 4e-3 && r && ch.partsPic.ok) {
        const x0 = 0.52, x1 = 0.92, y0 = 0.42, y1 = 0.76, sh = r[3] * (y1 - y0);
        ctx.drawImage(ch.partsPic.img, r[0] + r[2] * x0, r[1] + r[3] * y0, r[2] * (x1 - x0), sh, r[2] * (x0 - 0.5), r[3] * (y0 - 0.5), r[2] * (x1 - x0), sh * (1 + throat));
      }
      ctx.restore();
      this.drawArm(ctx, 0, "");
      this.drawLeg(ctx, 0, "");
    }
  };
  var CROWN = { sihek: [0.4, 0.07], alala: [0.66, 0.08] };
  var FLYER_KIND = {
    alala: { hz: 4.6, up: 1.15, dn: 0.85, fwd: 0.7, D: 0.44, glide: 1, fold: 0.6, lag: 0.09, bob: 0.1, rock: 0.07, gait: "walk", perch: 0 },
    // a crow: deep, deliberate beats; walks, hops when it hurries
    sihek: { hz: 9, up: 0.8, dn: 0.55, fwd: 0.8, D: 0.45, fold: 0.45, lag: 0.07, bob: 0.045, rock: 0.03, gait: "hop", perch: -0.2 },
    // a kingfisher: fast shallow beats; sits upright, only hops
    fox: { hz: 3.6, up: 1, dn: 1.05, fwd: 1.35, D: 0.46, fold: 0.75, lag: 0.11, bob: 0.13, rock: 0.1 },
    // a flying fox: slow deep beats that reach far forward
    tiny: { hz: 11, up: 0.95, dn: 0.9, fwd: 1.2, D: 0.47, fold: 0.6, lag: 0.1, bob: 0.07, rock: 0.06, flutter: 1 }
    // a tiny bat: a fast flutter, never quite steady
  };
  function flyerStroke(u, D, o) {
    u -= Math.floor(u);
    if (u < D) {
      o.e = Math.cos(Math.PI * u / D);
      o.fold = 0;
    } else {
      const v = (u - D) / (1 - D);
      o.e = -Math.cos(Math.PI * v);
      o.fold = Math.sin(Math.PI * v);
    }
    return o;
  }
  var FlyerBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P2 = this.P;
      this.bat = ch.rig.plan === "bat";
      this.K = FLYER_KIND[this.bat ? /flyingfox|spectacled/.test(ch.id) ? "fox" : "tiny" : ch.id === "sihek" ? "sihek" : "alala"];
      this.bw = P2.body[2];
      this.bh = P2.body[3];
      this.ws = P2.wing[3];
      this.wingScale = ch.rig.wingScale || Math.min(ch.rig.plan === "bat" ? 1.4 : 0.98, 1.25 * this.bw / this.ws);
      this.flap = ch.rand() * TAU4;
      this.open = 0;
      this.pitch = { x: 0, v: 0 };
      this.tail = { x: 0, v: 0 };
      this.sway = { x: 0, v: 0 };
      this.legL = P2.leg ? P2.leg[3] * 0.85 : this.bh * 0.5;
      this.natural = this.bat ? this.bw * 1.05 + this.legL * 0.6 : this.bh + this.legL;
      this.fit = this.bat ? 0.78 : 0.62;
      this.perch = this.bat ? 1 : 0;
      this.gear = 1;
      this.reach = 0;
      this.crown = ch.rig.crown || CROWN[ch.id] || [0.6, 0.06];
      this.hipH = this.legL + this.bh * 0.2;
      this.boneA = this.hipH * 0.47;
      this.boneB = this.hipH * 0.6;
      this.feet = this.bat ? null : [{ x: 0, u: 1, from: 0, to: 0, lift: 0, rest: -this.bw * 0.04 }, { x: 0, u: 1, from: 0, to: 0, lift: 0, rest: this.bw * 0.06 }];
      this.next = 0;
      this.still = 0;
      this.hopping = false;
      this.hopY = 0;
      this.hip = this.hipH * 0.93;
      this.sink = { x: 0, v: 0 };
      this.lurch = { x: 0, v: 0 };
      this.bobS = { x: 0, v: 0 };
      this.wasAir = false;
      this.airT = 0;
      this.push = 0;
      this.plantX = 0;
      this.alt = 0;
      this.lagY = 0;
      this.peckAmt = 0;
      this.hangS = this.bat ? 1 : 0;
      this.hang = this.hangS;
      this.fan = 0;
      this.effort = 0;
      this.s1 = { e: 1, fold: 0 };
      this.s2 = { e: 1, fold: 0 };
      this.f = { x: 0, y: 0, rot: 0 };
      this.stand = this.legL;
      this.glide = 0;
      this.puff = { x: 0, v: 0 };
    }
    // Where foot i is, forward of the body, in body units.
    rel(i) {
      return (this.feet[i].x - this.ch.x) * this.ch.facing / this.ch.k;
    }
    plantFeet() {
      for (const ft of this.feet) {
        ft.x = this.ch.x + this.ch.facing * ft.rest * this.ch.k;
        ft.u = 1;
        ft.lift = 0;
      }
      this.hopping = false;
    }
    // Walking and hopping. A walking bird swings one foot at a time while the other stays planted where it was put
    // down; a hopping bird leaves the ground with both feet together. Either way a foot on the ground never slides.
    ground(dt) {
      const ch = this.ch, k = ch.k, feet = this.feet, H = this.hipH, sp = Math.abs(ch.vx) / k, moving = Math.abs(ch.vx) > ch.pace * 0.06, dir = (Math.sign(ch.vx) || ch.facing) * ch.facing;
      if (SNAP || Math.abs(this.rel(0)) > H * 3 || Math.abs(this.rel(1)) > H * 3) this.plantFeet();
      const hops2 = this.K.gait === "hop" || sp > H * 2.1;
      const S2 = H * (hops2 ? 1.25 : 0.68);
      const T = hops2 ? 0.24 : clamp5(0.7 * S2 / (sp + 1e-6), 0.13, 0.3);
      let swinging = false;
      for (const ft of feet) if (ft.u < 1) {
        ft.u = Math.min(1, ft.u + dt / ft.T);
        ft.x = lerp2(ft.from, ft.to, smooth(ft.u));
        ft.lift = Math.sin(Math.PI * ft.u) * ft.h;
        swinging = true;
        if (ft.u >= 1) {
          ft.lift = 0;
          if (this.hopping && ft === feet[0]) {
            this.hopping = false;
            this.sink.v += 2.2;
            if (this.tail) this.tail.v -= 5;
          }
        }
      }
      this.hopY = this.hopping ? Math.sin(Math.PI * feet[0].u) * H * 0.3 : 0;
      this.still = moving || swinging ? 0 : this.still + dt;
      const go = (ft, toRel, T2, h) => {
        ft.from = ft.x;
        ft.to = ch.x + ch.facing * toRel * k + ch.vx * T2;
        ft.u = 0;
        ft.T = T2;
        ft.h = h;
      };
      if (!swinging) {
        if (hops2) {
          const r0 = this.rel(0) - feet[0].rest;
          if (moving && r0 * dir < -S2 * 0.22 || !moving && this.still > 0.2 && Math.abs(r0) > S2 * 0.12) {
            for (const ft of feet) go(ft, ft.rest + (moving ? dir * S2 * 0.3 : 0), T, H * 0.22);
            this.hopping = true;
            this.pitch.v -= 1.5;
          }
        } else if (moving) {
          const ft = feet[this.next], other = feet[this.next ^ 1], back = (this.rel(this.next ^ 1) - other.rest) * dir;
          if (back < -S2 * 0.5 + 1.25 * sp * T) {
            go(ft, ft.rest + dir * (S2 * 0.5 + 0.25 * sp * T), T, H * 0.2);
            this.next ^= 1;
          }
        } else if (this.still > 0.3) {
          const d0 = Math.abs(this.rel(0) - feet[0].rest), d1 = Math.abs(this.rel(1) - feet[1].rest), i = d0 > d1 ? 0 : 1;
          if (Math.max(d0, d1) > S2 * 0.14) {
            go(feet[i], feet[i].rest, 0.2, H * 0.1);
            this.next = i ^ 1;
          }
        }
      }
      let rise = 0, thrust = -1;
      if (!hops2) {
        for (const ft of feet) if (ft.u < 1) {
          rise += ft.lift / (ft.h + 1e-6);
          thrust = ft.u < 0.4 ? lerp2(-1, 1, smooth(ft.u / 0.4)) : lerp2(1, -1, (ft.u - 0.4) / 0.6);
        }
      }
      spring(this.bobS, moving || swinging ? rise * H * 0.05 - (hops2 && !this.hopping && moving ? clamp5(-(this.rel(0) - feet[0].rest) * dir / (S2 * 0.22), 0, 1) * H * 0.1 : 0) : 0, 300, 26, dt);
      spring(this.lurch, moving && !hops2 ? thrust : 0, 220, 22, dt);
    }
    update(dt) {
      const ch = this.ch, K = this.K, flying = ch.airborne, bat = this.bat, k = ch.k;
      if (flying && !this.wasAir) {
        this.flap = 0;
        this.airT = 0;
        this.push = bat ? 0 : 1;
        this.plantX = ch.x;
      }
      if (!flying && this.wasAir && !bat) {
        this.plantFeet();
        this.sink.v += 3;
      }
      this.wasAir = flying;
      this.airT = flying ? this.airT + dt : 0;
      const stretchOpen = ch.wingStretch > 0 ? (bat ? 0.28 : 0.85) * Math.sin(Math.PI * Math.min(1, ch.wingStretch / 0.9)) : 0;
      this.open = approach(this.open, flying ? 1 : stretchOpen, flying ? 14 : 9, dt);
      const effort = flying ? clamp5(0.55 + ch.vy / (ch.pace * 0.8) + Math.abs(Number.isFinite(ch.ax) ? ch.ax : 0) * 0.4, 0.25, 1.3) : 0;
      this.effort = approach(Number.isFinite(this.effort) ? this.effort : 0, effort, 6, dt);
      const gliding = !!K.glide && flying && !ch.landing && this.airT > 0.5 && ch.vy < -ch.pace * 0.15;
      this.glide = approach(this.glide, gliding ? 1 : 0, gliding ? 2.5 : 6, dt);
      this.flap += dt * TAU4 * K.hz * (0.45 + 0.55 * this.effort) * (1 - 0.8 * this.glide) * (ch.tempo || 1);
      if (!Number.isFinite(this.flap)) this.flap = 0;
      const u = this.flap / TAU4 - Math.floor(this.flap / TAU4);
      const down = !flying || ch.landing || !bat && ch.vy < 0 && ch.y < ch.size * 0.3;
      this.gear = approach(this.gear, down ? 1 : 0, down ? 12 : 5, dt);
      this.reach = approach(this.reach, flying && down ? 1 : 0, 10, dt);
      let pitch = 0;
      if (flying) pitch = clamp5(-ch.vy / (Math.abs(ch.vx) + ch.pace * 0.6), -0.6, 0.6) * 0.6 - K.rock * Math.cos(TAU4 * (u - K.D * 0.5)) - (bat ? 0.1 : 0.4 * this.reach);
      if (bat) {
        this.hangS = flying ? Math.min(this.hangS, 1 - smooth((this.airT - 0.07) / 0.4)) : approach(this.hangS, 1, 8, dt);
        this.hang = this.hangS;
        this.fan = approach(this.fan, !flying && ch.pant > 0 && K === FLYER_KIND.fox ? 1 : 0, 3, dt);
        if (ch.flick && !flying) this.sway.v += ch.flick * 0.8;
        spring(this.pitch, pitch + ch.nod * 0.4 + (flying ? 0 : ch.tilt * 0.5), 70, 11, dt);
        spring(this.tail, 0, 60, 9, dt);
        spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
        this.stand = this.legL * this.gear * (1 - 0.3 * ch.asleep);
        this.top = this.bh;
        return;
      }
      this.hang = 0;
      if (!flying) this.ground(dt);
      else {
        this.hopping = false;
        this.hopY = 0;
        spring(this.bobS, 0, 300, 26, dt);
        spring(this.lurch, 0, 220, 22, dt);
      }
      const moving = !flying && Math.abs(ch.vx) > ch.pace * 0.06;
      let peck = ch.peck > 0 ? Math.abs(Math.sin(ch.peck * 7)) : 0;
      if (ch.state === "eat" && ch.peck > 0) {
        const c = ch.stateT % 1.7 / 1.7;
        peck = c < 0.6 ? Math.pow(Math.abs(Math.sin(c / 0.6 * TAU4)), 0.7) : 0;
      }
      let whack = 0;
      if (K.gait === "hop") {
        const c = ch.stateT % 2.6 / 2.6;
        whack = ch.state === "eat" && ch.peck > 0 ? c < 0.55 ? 0.75 * Math.pow(Math.abs(Math.sin(c / 0.55 * Math.PI * 3)), 2) - 0.1 : c < 0.92 ? -0.45 - 0.07 * Math.sin(c * 80) : 0 : 0.3 * peck;
        peck = 0;
      }
      this.whack = approach(this.whack || 0, flying ? 0 : whack, 30, dt);
      this.peckAmt = approach(this.peckAmt, flying ? 0 : peck, 26, dt);
      const bc = (ch.t * 0.37 + ch.seedPhase) % 1, dip = K.gait === "hop" && !flying && !moving && ch.asleep < 0.3 && bc < 0.16 ? Math.sin(Math.PI * bc / 0.16) * Math.abs(Math.sin(TAU4 * bc / 0.08)) : 0;
      spring(this.sink, 0, 160, 15, dt);
      if (ch.flick && !flying) {
        if (this.tail) this.tail.v += ch.flick * 7;
      }
      spring2(this.puff, flying ? -0.3 : 0.6 * (ch.shiver || 0) + (ch.shakeT > 0 ? 1.2 * Math.sin(Math.PI * clamp5(1 - ch.shakeT / 0.7, 0, 1)) : 0) + ch.asleep, 40, dampFor(40, 0.5), dt);
      const upright = (K.perch || 0) * (flying || moving ? 0 : 1) * (1 - this.peckAmt) * (1 - 0.5 * ch.asleep);
      spring(this.pitch, pitch + ch.nod * 0.4 + this.peckAmt * 1.15 + upright + (flying ? 0 : ch.look * 0.12 + ch.tilt * 0.4 + this.lurch.x * 0.045 - dip * 0.16 + (this.hopping ? 0.12 * Math.cos(Math.PI * this.feet[0].u) : 0)), flying ? 70 : 110, flying ? 11 : 14, dt);
      spring(this.tail, flying ? -this.pitch.x * 0.5 - 0.22 * Math.cos(TAU4 * (u - K.D * 0.6)) * (0.5 + 0.5 * this.effort) - 0.5 * this.reach : Math.sin(ch.t * 2.1 + ch.seedPhase) * 0.06 + ch.wind * 0.2 + dip * 0.5 + this.peckAmt * 0.25 - this.lurch.x * 0.05 - upright * 0.6, 60, 9, dt);
      spring(this.sway, ch.wind * 0.22 + Math.sin(ch.t * 1.1 + ch.seedPhase) * 0.04, 22, 2.2, dt);
      this.alt = approach(this.alt, ch.y, 9, dt);
      this.lagY = (ch.y - this.alt) / k * (ch.y < this.alt ? clamp5(ch.y / (ch.size * 0.35), 0, 1) : 1) + (flying && this.push > 0 && this.airT < 0.2 ? this.hipH * 0.3 * Math.sin(Math.PI * this.airT / 0.2) : 0);
      if (flying && this.push > 0) {
        const hx = (ch.x - this.plantX) * ch.facing / k, hy = ch.y / k - this.lagY + this.hip;
        if (this.push >= 1 && (Math.hypot(hx, hy) > (this.boneA + this.boneB) * 0.97 || this.airT > 0.3)) this.push = 0.99;
        if (this.push < 1) this.push = Math.max(0, this.push - dt * 7);
      } else if (!flying) this.push = 0;
      const Hh = this.hipH * (0.93 - 0.42 * ch.asleep - 0.42 * this.peckAmt - 0.2 * dip - clamp5(this.sink.x, -0.1, 0.4)) + this.bobS.x;
      this.hip = approach(this.hip, flying ? this.legL * this.gear + this.bh * 0.2 : Hh, 30, dt);
      this.stand = this.hip - this.bh * 0.2;
      this.top = this.stand + this.bh + this.hopY;
    }
    // Where the middle of the body picture is, and how it is turned, for this moment.
    frame() {
      const f = this.f, ch = this.ch, K = this.K, u = this.flap / TAU4 - Math.floor(this.flap / TAU4);
      const beat2 = ch.airborne ? -Math.cos(TAU4 * (u - K.D - 0.1)) * this.bh * K.bob * Math.min(1, this.airT * 4) * (1 - this.glide) : 0;
      if (this.bat) {
        const hang = this.hang, twigY = -ch.hangHeight / ch.k, fl = K.flutter && ch.airborne ? 1 - hang : 0;
        f.rot = lerp2(this.pitch.x, Math.PI / 2 + this.sway.x - ch.nod * 0.5 * hang, smooth(hang));
        f.x = Math.sin(this.sway.x) * this.bw * 0.4 * hang + fl * Math.sin(ch.t * 9.1 + ch.seedPhase) * this.bw * 0.05;
        f.y = lerp2(-ch.y / ch.k, twigY + this.legL * 0.7 + this.bw * 0.5, hang) + beat2 * (1 - hang) + fl * Math.sin(ch.t * 13.3 + ch.seedPhase * 2) * this.bh * 0.06;
        return f;
      }
      const hipY = this.bh * 0.3, rot = this.pitch.x + (this.whack || 0);
      f.rot = rot;
      f.x = this.lurch.x * this.bw * 0.035 + this.peckAmt * this.bw * 0.16 + hipY * Math.sin(rot);
      f.y = -this.hip - this.hopY - hipY * Math.cos(rot) + beat2 * clamp5(ch.y / (ch.size * 0.35), 0, 1) + this.lagY;
      return f;
    }
    // The top of the head, turned with the body, so a hat sits on the head and nods with it.
    headAnchor() {
      if (this.bat) return null;
      const f = this.frame(), lx = (this.crown[0] - 0.5) * this.bw, ly = (this.crown[1] - 0.5) * this.bh, c = Math.cos(f.rot), s = Math.sin(f.rot);
      return { x: f.x + lx * c - ly * s, y: f.y + lx * s + ly * c, rot: f.rot };
    }
    // One wing, from the shoulder (the origin) through the wrist to the tip.
    //   th1, th2: how far the inner and outer wing are raised (radians; below level is negative)
    //   a1, a2: how far each leans back (forward is negative); l1, l2: how long each is drawn; chord: how broad
    // Seen from the side a level wing points at the viewer and all but vanishes; it never swings round like a clock
    // hand. Below the body the picture is mirrored, so the front edge of the wing stays in front.
    wingAt(ctx, far, th1, th2, a1, a2, l1, l2, chord, alpha) {
      const P2 = this.P, name = far && P2.wingFar ? "wingFar" : "wing", len = P2.wing[3] * this.wingScale * (this.bat ? 1 : 1.3), side = far ? 1 : -1, cam = 0.22;
      let m1 = Math.sin(th1) + side * cam * Math.cos(th1), m2 = Math.sin(th2) + side * cam * Math.cos(th2);
      const flip = m1 * 0.45 * l1 + m2 * 0.6 * l2 < 0 ? -1 : 1;
      const least = this.K.hz > 8 ? 0.3 : 0.11;
      m1 = Math.max(least, m1 * flip);
      m2 = Math.max(least, m2 * flip);
      const wx = -Math.sin(a1) * m1 * len * 0.45 * l1, wy = -Math.cos(a1) * m1 * len * 0.45 * l1;
      const tx = wx - Math.sin(a2) * m2 * len * 0.6 * l2, ty = wy - Math.cos(a2) * m2 * len * 0.6 * l2;
      ctx.save();
      if (flip < 0) ctx.scale(1, -1);
      this.bent(ctx, name, [[0, 0], [wx, wy], [tx, ty]], { cap: 0.04, up: true, wide: this.wingScale * (far ? 0.92 : 1) * chord, px: this.bat ? this.ch.rig.wingRoot || (/painted/.test(this.ch.id) ? 0.5 : this.ch.life ? 0.9 : 0.8) : 0.8, alpha });
      ctx.restore();
    }
    // A wing in flight: an extended, forward-reaching downstroke; an upstroke with the wrist folded and the wing
    // drawn in; the outer wing always a moment behind the inner.
    wing(ctx, far) {
      const K = this.K, ch = this.ch, o = this.open, u = this.flap / TAU4 + (far ? 0.035 : 0);
      const s1 = flyerStroke(u, K.D, this.s1), s2 = flyerStroke(u - K.lag, K.D, this.s2), amp = (0.72 + 0.34 * this.effort) * (0.35 + 0.65 * o) * (1 - 0.82 * this.glide), flare = 0.3 * this.reach + 0.2 * this.glide;
      const th1 = (s1.e > 0 ? K.up : K.dn) * s1.e * amp + flare, th2 = (s2.e > 0 ? K.up : K.dn) * s2.e * amp * 1.15 + flare;
      const a1 = lerp2(0.15, -K.fwd, (1 - s1.e) / 2) + 0.35 * this.reach, a2 = lerp2(0.25, -K.fwd * 1.15, (1 - s2.e) / 2) + K.fold * s2.fold * 0.9 + 0.35 * this.reach;
      this.wingAt(ctx, far, th1, th2, a1, a2, (1 - 0.3 * K.fold * s1.fold) * (0.4 + 0.6 * o), (1 - 0.5 * K.fold * s2.fold) * (0.4 + 0.6 * o), 1 - 0.3 * K.fold * s2.fold, clamp5(o * 3 - 0.6, 0, 1));
    }
    draw(ctx) {
      const P2 = this.P, ch = this.ch, o = this.open, bat = this.bat, f = this.frame(), K = this.K;
      if (bat) {
        const twigY = -ch.hangHeight / ch.k, hang = this.hang, air2 = ch.airborne;
        const st2 = ch.wingStretch > 0 && !air2 ? Math.sin(Math.PI * Math.min(1, ch.wingStretch / 0.9)) : 0, fan = this.fan * (1 - ch.asleep);
        if (hang > 0.02 && P2.extra && !ch.roost) {
          ctx.save();
          ctx.globalAlpha *= clamp5(hang * 1.5, 0, 1);
          this.part(ctx, "extra", -(-P2.extra[2] / 2), -(twigY - P2.extra[3] * 0.5));
          ctx.restore();
        }
        if (hang > 0.5 && P2.leg) {
          const tx = this.sway.x * this.legL * 0.3, ty = twigY + (P2.extra ? P2.extra[3] * 0.1 : 0), c2 = Math.cos(f.rot), sn = Math.sin(f.rot);
          const hx = f.x - this.bw * 0.3 * c2 - tx, hy = f.y - this.bw * 0.3 * sn - ty, reach2 = Math.hypot(hx, hy), len = P2.leg[3] * 0.9;
          const ok = Number.isFinite(reach2) && reach2 > 1e-6 && hy > 0;
          this.put(ctx, "leg", tx, ty, ok ? Math.atan2(-hx, hy) : this.sway.x, P2.leg[2] / 2, P2.leg[3] * 0.1, 1, ok ? clamp5(reach2 / len, 1, 1.8) : 1);
        }
        ctx.save();
        ctx.translate(f.x, f.y);
        ctx.rotate(f.rot);
        const flying = air2 || hang < 0.9;
        if (flying && P2.leg && hang < 0.5) this.put(ctx, "leg", -this.bw * 0.3, this.bh * 0.16, -Math.PI / 2 + 0.25 + 0.2 * Math.sin(this.flap - 1), P2.leg[2] / 2, P2.leg[3] * 0.95, K.flutter && !ch.life ? 0.36 : 0.5, K.flutter && !ch.life ? 0.36 : 0.5);
        if (flying && o > 0.2) {
          ctx.save();
          ctx.translate(this.bw * 0.07, -this.bh * 0.18);
          this.wing(ctx, true);
          ctx.restore();
        }
        const breathe = 1 + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.02 * (1 + ch.pant) * hang;
        ctx.save();
        ctx.scale(1, breathe);
        this.part(ctx, this.eyesShut() && P2.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
        ctx.restore();
        flyerMouth(ctx, this);
        if (flying && o > 0.2) {
          ctx.save();
          ctx.translate(this.bw * 0.01, -this.bh * 0.14);
          this.wing(ctx, false);
          ctx.restore();
        }
        if (hang > 0.4 && P2.wingFold) {
          const wrap3 = 0.9 + 0.08 * ch.asleep + 0.05 * ch.shiver - 0.12 * Math.max(st2, fan);
          ctx.save();
          ctx.translate(-this.bw * 0.4, this.bh * 0.06);
          ctx.rotate(-Math.PI / 2 - 0.05);
          ctx.scale(wrap3 * Math.min(1, this.bh * 0.8 / P2.wingFold[2]), this.bw * 0.72 / P2.wingFold[3]);
          this.part(ctx, "wingFold", P2.wingFold[2] / 2, P2.wingFold[3] * 0.04, clamp5((hang - 0.4) * 2.5, 0, 1));
          ctx.restore();
        }
        if (!flying && (st2 > 0.02 || fan > 0.02)) {
          const a = Math.max(st2, fan), beat2 = fan > st2 ? Math.sin(ch.t * 13 + ch.seedPhase) : 0;
          ctx.save();
          ctx.translate(this.bw * 0.08, -this.bh * 0.12);
          this.wingAt(ctx, false, 0.75 + 0.3 * beat2 * fan, 0.9 + 0.45 * beat2 * fan + 0.2 * st2, -0.9 + 0.5 * st2, -0.5 + 0.9 * st2 + 0.3 * beat2 * fan, 0.5 + 0.4 * a, 0.3 + 0.6 * a, 0.85, Math.min(1, a * 4));
          ctx.restore();
        }
        ctx.restore();
        return;
      }
      const air = ch.airborne, c = Math.cos(f.rot), s = Math.sin(f.rot), hipY = this.bh * 0.3, g = this.gear, L = this.boneA + this.boneB;
      const leg = (i) => {
        const dx = this.feet[i].rest, hx = f.x + dx * c - hipY * s, hy = f.y + dx * s + hipY * c;
        let fx, fy;
        if (air) {
          const tx = hx + (-0.62 * c - 0.2 * s) * L, ty = hy + (-0.62 * s + 0.2 * c) * L;
          const d = ch.y / ch.k - hy, lx = hx + (0.1 + 0.3 * this.reach) * L * clamp5((d - 0.93 * L) / (0.4 * L), 0, 1), ly = hy + Math.min(d, (0.9 + 0.09 * clamp5(1 - (d - 0.99 * L) / (0.3 * L), 0, 1)) * L);
          fx = lerp2(tx, lx, g);
          fy = lerp2(ty, ly, g);
          if (this.push > 0) {
            const p = smooth(this.push);
            fx = lerp2(fx, this.rel(i), p);
            fy = lerp2(fy, ch.y / ch.k - this.feet[i].lift, p);
          }
        } else {
          fx = this.rel(i);
          fy = -this.feet[i].lift;
        }
        const kn = reach(hx, hy, fx, fy, this.boneA, this.boneB, 1), skip = clamp5((L - P2.leg[3]) / this.boneA, 0, 0.9);
        this.bent(ctx, i && P2.legFar ? "legFar" : "leg", [[lerp2(hx, kn.jx, skip), lerp2(hy, kn.jy, skip)], [kn.jx, kn.jy], [kn.ex, kn.ey]], { px: 0.5, far: i === 1 && !P2.legFar });
      };
      if (P2.leg) {
        leg(1);
        leg(0);
      }
      ctx.save();
      ctx.translate(f.x, f.y);
      ctx.rotate(f.rot);
      const fluff = 1 + 0.05 * clamp5(this.puff.x, -0.4, 1.5) + Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.015 * (1 + ch.pant);
      if (P2.tail) this.put(ctx, "tail", -this.bw * 0.4, this.bh * 0.02, this.tail.x - 0.1, P2.tail[2] * 0.95, P2.tail[3] * 0.5, 1, 1 + 0.3 * this.reach);
      if (o > 0.05 && air) {
        ctx.save();
        ctx.translate(this.bw * 0.1, -this.bh * 0.14);
        this.wing(ctx, true);
        ctx.restore();
      }
      ctx.save();
      ctx.scale(fluff, fluff);
      this.part(ctx, this.eyesShut() && P2.bodyShut ? "bodyShut" : "body", this.bw / 2, this.bh / 2);
      ctx.restore();
      flyerMouth(ctx, this);
      if (o > 0.05) {
        ctx.save();
        ctx.translate(this.bw * 0.04, -this.bh * 0.1);
        if (air) this.wing(ctx, false);
        else this.wingAt(ctx, false, 1 * o, 1.2 * o, 0.75, 0.95 - 0.3 * o, 0.45 + 0.55 * o, 0.45 + 0.55 * o, 1, Math.min(1, o * 3));
        ctx.restore();
      }
      if (o < 0.95 && P2.wingFold) {
        ctx.save();
        ctx.translate(this.bw * 0.05, -this.bh * 0.08);
        ctx.rotate(K.gait === "walk" ? 0.7 : 0.4);
        ctx.scale(0.8, 0.8);
        this.part(ctx, "wingFold", P2.wingFold[2] * 0.78, P2.wingFold[3] * 0.1, clamp5(1 - o * 2.5, 0, 1));
        ctx.restore();
      }
      ctx.restore();
    }
  };
  var SNAKE_KIND = {
    "snake-kingcobra": { lam: 7.4, amp: 1.2, slow: 0.2, rect: 1, go: 0.1, rest: 0.5, peri: 0.4, tongue: 3.4 },
    "snake-racer": { lam: 5.8, amp: 1.05, slow: 0.55, rect: 0.3, go: 0.05, rest: 0.16, peri: 0.5, tongue: 2.6 },
    "snake-roundisland": { lam: 6.6, amp: 0.95, slow: 0.3, rect: 1, go: 0.12, rest: 0.3, peri: 0.6, tongue: 3 },
    "snake-sfgarter": { lam: 4.7, amp: 1.35, slow: 0.75, rect: 0, go: 0.15, rest: 0.34, peri: 0.5, tongue: 1.5 }
  };
  var SNAKE_CAP = 256;
  var SnakeBody = class extends Body {
    constructor(ch) {
      super(ch);
      const P2 = this.P, th = P2.strip[3], n = 30, m = n * 5;
      this.K = SNAKE_KIND[ch.id] || SNAKE_KIND["snake-racer"];
      this.n = n;
      this.th = th;
      this.len = th * 12.5;
      this.seg = this.len / n;
      this.natural = this.len;
      this.fit = 1.75;
      this.top = th * 1.6;
      this.depth = 0.5;
      this.hood = P2.head[3] > P2.head[2];
      this.pts = [];
      for (let i = 0; i <= n; i++) this.pts.push({ x: -i * this.seg, z: 0, h: 0 });
      this.tu = new Float64Array(SNAKE_CAP);
      this.tz = new Float64Array(SNAKE_CAP);
      this.tc = new Float64Array(SNAKE_CAP);
      this.ts = new Float64Array(SNAKE_CAP);
      this.ti = -1;
      this.tn = 0;
      this.tk = 0;
      this.hu = 0;
      this.hz = 0;
      this.hc = 0;
      this.dir = 1;
      this.bu = 0;
      this.arc = Math.PI;
      this.arcZ = 0;
      this.over = 0;
      this.gone = 0;
      this.phase = ch.rand() * TAU4;
      this.A = this.K.amp * th * 0.8;
      this.lane = 0;
      this.turnS = ch.rand() < 0.5 ? 1 : -1;
      this.lift = { x: 0, v: 0 };
      this.coil = 0;
      this.still = 0;
      this.lazy = false;
      this.peri = 0;
      this.periOn = 0;
      this.perT = 1.5 + ch.rand() * 3;
      this.tongue = 0;
      this.flick = 0;
      this.tWait = 0.6 + ch.rand() * 2;
      this.rip = 0;
      this.sway = 0;
      this.hface = 1;
      this.spd = 0;
      this.hd = new Float32Array(n);
      this.cl = new Float32Array(n);
      this.cf = new Float32Array(n + 1);
      this.cx = new Float32Array(n + 1);
      this.cy = new Float32Array(n + 1);
      this.ck = new Float32Array(n + 1);
      this.qx = new Float32Array(m + 1);
      this.qy = new Float32Array(m + 1);
      this.qk = new Float32Array(m + 1);
      this.ql = new Float32Array(m + 1);
      this.ang = new Float32Array(m);
      this.key = new Float32Array(m);
      this.ord = new Int16Array(m);
      for (let j = 0; j < m; j++) this.ord[j] = m - 1 - j;
    }
    eyesShut() {
      return this.ch.asleep > 0.5;
    }
    // snakes have no eyelids: they never blink
    put(u, z, c, s) {
      const i = this.ti = (this.ti + 1) % SNAKE_CAP;
      this.tu[i] = u;
      this.tz[i] = z;
      this.tc[i] = c;
      this.ts[i] = s;
      if (this.tn < SNAKE_CAP) this.tn++;
    }
    // Lays a first path behind the head, as if the snake had just slithered in.
    seed() {
      const ch = this.ch, U = ch.x / ch.k, dir = ch.facing, ds = this.th * 0.1, N = Math.min(SNAKE_CAP - 2, Math.ceil(this.len * 1.7 / ds)), lam = this.K.lam * this.th;
      this.tk = ch.k;
      this.dir = dir;
      this.lane = 0;
      this.arc = Math.PI;
      this.over = 0;
      this.tn = 0;
      this.ti = -1;
      let s = 0, pu = 0, pz = 0;
      for (let j = N; j >= 0; j--) {
        const u = U - dir * j * ds, z = this.A * Math.sin(this.phase - j * ds * TAU4 / lam);
        if (j < N) s += Math.hypot(u - pu, z - pz);
        pu = u;
        pz = z;
        this.put(u, z, 0, s);
      }
      this.hu = this.bu = U;
      this.hz = pz;
      this.hc = 0;
    }
    // Records where the head goes. Its side-to-side weave depends only on the ground it has covered, so a snake
    // that stops keeps its bends, and one that turns round leads a U-turn into the next lane for the body to follow.
    follow(dt) {
      const ch = this.ch, th = this.th, K = this.K, X = ch.x / ch.k, R = th * 1.5;
      if (this.tk !== ch.k || Math.abs(X - this.bu) > this.len * 0.6) this.seed();
      const dX = X - this.bu;
      this.bu = X;
      if (Math.abs(dX) > 1e-7 && (dX > 0 ? 1 : -1) !== this.dir) {
        this.over -= this.dir * R * Math.sin(this.arc);
        this.dir = -this.dir;
        this.arc = 0;
        this.arcZ = this.lane;
        this.turnS = this.lane > th * 0.3 ? -1 : this.lane < -th * 0.3 ? 1 : -this.turnS;
      }
      let bulge = 0;
      if (this.arc < Math.PI) {
        this.arc = SNAP ? Math.PI : Math.min(Math.PI, this.arc + dt * Math.PI / clamp5(2.4 * R * ch.k / (ch.pace + 1e-6), 0.45, 1.2));
        this.lane = this.arcZ + this.turnS * R * (1 - Math.cos(this.arc));
        bulge = -this.dir * R * Math.sin(this.arc);
      }
      this.over = approach(this.over, 0, 6, dt);
      const U = X + bulge + this.over, moved = Math.abs(U - this.hu);
      if (moved > 1e-7) {
        const e = 1 - Math.exp(-moved / (th * 1.5));
        this.A += (K.amp * th * lerp2(K.slow, 1, smooth(this.spd / 0.7)) - this.A) * e;
        this.phase += moved * TAU4 / (K.lam * th);
        if (this.arc >= Math.PI) this.lane *= Math.exp(-moved / (this.len * 4));
        this.gone += moved;
      }
      this.hu = U;
      this.hc = this.lane;
      this.hz = this.lane + this.A * Math.sin(this.phase) * (1 - 0.85 * Math.sin(this.arc));
      const i = this.ti, gap = Math.hypot(U - this.tu[i], this.hz - this.tz[i]);
      if (gap >= th * 0.1) this.put(U, this.hz, this.lane, this.ts[i] + gap);
    }
    // Puts p where the head was when it had covered `s` of its path, as a point `d` back along the body: the bends
    // are narrow just behind the head (it is held steady) and widen toward the tail.
    at(s, d, p) {
      const C = SNAKE_CAP, ts = this.ts, th = this.th;
      let li = this.li, age = this.age;
      while (ts[li] > s && age < this.tn - 1) {
        li = (li - 1 + C) % C;
        age++;
      }
      while (age > 0 && ts[(li + 1) % C] <= s) {
        li = (li + 1) % C;
        age--;
      }
      this.li = li;
      this.age = age;
      const up = (li + 1) % C, top = age === 0, us = top ? this.sH : ts[up], uu = top ? this.hu : this.tu[up], uz = top ? this.hz : this.tz[up], uc = top ? this.hc : this.tc[up];
      const ls = ts[li], w = us > ls ? clamp5((s - ls) / (us - ls), 0, 1) : 1, c = lerp2(this.tc[li], uc, w);
      const env = (0.22 + 0.78 * smooth(d / (th * 3.6))) * (1 + 0.3 * d / this.len);
      p.x = lerp2(this.tu[li], uu, w);
      p.z = c + (lerp2(this.tz[li], uz, w) - c) * env + this.rip * th * 0.45 * Math.sin(d * TAU4 / (this.K.lam * th) - this.ch.t * 5) * smooth(d / (th * 2.5));
      p.h = 0;
    }
    update(dt) {
      const ch = this.ch, th = this.th, K = this.K, n = this.n, seg = this.seg, pts = this.pts;
      const sp = this.spd = clamp5(Math.abs(ch.vx) / (ch.pace + 1e-6), 0, 1);
      this.follow(dt);
      const resting = ch.state === "rest" && !ch.plan && sp < 0.05, awake = ch.asleep < 0.1;
      if (resting && this.still === 0) this.lazy = ch.rand() < 0.45;
      this.still = resting ? this.still + dt : 0;
      if (resting && awake) {
        this.perT -= dt;
        if (this.perT <= 0) {
          this.periOn = this.periOn ? 0 : 1;
          this.perT = this.periOn ? 1.4 + ch.rand() * 1.8 : 2.2 + ch.rand() * 4;
        }
      } else {
        this.periOn = 0;
        if (this.perT < 0.9) this.perT = 0.9;
      }
      this.peri = approach(this.peri, this.periOn, 3, dt);
      const coilTo = ch.state === "sleep" ? 1 : resting && this.lazy && !this.hood && this.still > 2.4 ? 0.8 : 0;
      this.coil = approach(this.coil, coilTo, coilTo > this.coil ? 2 : 3.2, dt);
      let want = (sp > 0.08 ? K.go : K.rest) + this.peri * K.peri;
      if (!this.hood) want = lerp2(want, Math.min(want, 0.2 + 0.12 * this.peri), this.coil);
      if (ch.state === "eat") want += 0.4;
      want = want * (1 - 0.85 * ch.asleep) + ch.nod * (ch.nod < 0 ? 1.4 : this.hood ? 0.6 : 0.8);
      spring(this.lift, want, 40, 9, dt);
      if (ch.flick && awake) this.tongue = 0.3;
      if (this.tongue > 0) {
        this.flick = Math.max(this.flick, 0.58);
        this.tongue = 0;
      }
      this.flick = Math.max(0, this.flick - dt);
      this.tWait -= dt * (sp > 0.08 ? 1.4 : 1);
      if (this.tWait <= 0 && awake) {
        this.flick = 0.58 + Math.floor(ch.rand() * 3) * 0.3;
        this.tWait = K.tongue * (0.5 + ch.rand());
      }
      this.rip = approach(this.rip, clamp5(ch.ripple, 0, 1), 5, dt);
      this.sway = approach(this.sway, ch.look * 0.8 + ch.tilt * 1.5 + this.peri * Math.sin(ch.t * 1.6 + ch.seedPhase) * 0.9 + (ch.state === "special" ? Math.sin(ch.stateT * 3) * 0.8 : 0), 5, dt);
      const sH = this.sH = this.ts[this.ti] + Math.hypot(this.hu - this.tu[this.ti], this.hz - this.tz[this.ti]);
      this.li = this.ti;
      this.age = 0;
      this.at(sH, 0, pts[0]);
      let s = sH, gain = 1;
      for (let i = 1; i <= n; i++) {
        const p = pts[i], q = pts[i - 1], d = i * seg;
        let step = seg * gain;
        for (let pass = 0; pass < 3; pass++) {
          this.at(s - step, d, p);
          const got = Math.hypot(p.x - q.x, p.z - q.z);
          if (got < seg * 0.05 || Math.abs(got - seg) < seg * 0.01) break;
          step *= clamp5(seg / got, 0.5, 2);
        }
        gain = step / seg;
        s -= step;
      }
      const cm = smooth(this.coil);
      if (cm > 2e-3) {
        const hd = this.hd, cl = this.cl, sense = this.dir;
        for (let i = 0; i < n; i++) {
          const dx = pts[i].x - pts[i + 1].x, dz = pts[i].z - pts[i + 1].z;
          let a = Math.atan2(dz, dx);
          if (i > 0) {
            while (a - hd[i - 1] > Math.PI) a -= TAU4;
            while (a - hd[i - 1] < -Math.PI) a += TAU4;
          }
          hd[i] = a;
          cl[i] = Math.hypot(dx, dz);
        }
        let coiled = hd[0];
        for (let i = 0; i < n; i++) {
          if (i > 0) coiled -= sense * seg / (th * ((this.hood ? 1.25 : 0.85) + 1.15 * i / n));
          const a = lerp2(hd[i], coiled, cm), l = lerp2(cl[i], seg, cm);
          pts[i + 1].x = pts[i].x - Math.cos(a) * l;
          pts[i + 1].z = pts[i].z - Math.sin(a) * l;
        }
        for (let i = 0; i <= n; i++) pts[i].h = cm * th * 1.05 * smooth(1 - i / (n * 0.7));
      }
      const L = this.lift.x, Lc = clamp5(L, 0, 1), Dl = th * (this.hood ? 2.2 + 1.8 * Lc : 2 + 2.1 * Lc);
      const top = this.hood ? lerp2(1.5, 0.95, ch.asleep) - 0.2 * sp + 0.1 * this.sway * Lc : clamp5(1.4 * L, -0.25, 1.3);
      const ib = Math.min(n - 1, Math.ceil(Dl / seg));
      this.hface = approach(this.hface, (pts[0].x - pts[2].x) * ch.facing < 0 ? -1 : 1, 14, dt);
      let aimTo = Math.atan2(pts[0].z - pts[1].z, pts[0].x - pts[1].x);
      if (this.aim === void 0 || SNAP) this.aim = aimTo;
      while (aimTo - this.aim > Math.PI) aimTo -= TAU4;
      while (aimTo - this.aim < -Math.PI) aimTo += TAU4;
      this.aim = approach(this.aim, aimTo, 8, dt);
      const stiff = this.hood ? 1 : clamp5(Lc * 2.5, 0, 1);
      let ox = pts[ib].x, oz = pts[ib].z, oh = pts[ib].h, bx = ox, bz = oz, bh = oh;
      for (let i = ib - 1; i >= 0; i--) {
        const p = pts[i], u = clamp5(1 - i * seg / Dl, 0, 1);
        let lie = Math.atan2(p.z - oz, p.x - ox);
        while (lie - this.aim > Math.PI) lie -= TAU4;
        while (lie - this.aim < -Math.PI) lie += TAU4;
        const way = lerp2(lie, this.aim, smooth(u * 1.6) * stiff), pit = this.hood ? top * smooth(u * 1.2) : top * (0.92 * Math.sin(Math.PI * u) + 0.2 * u), c = Math.cos(pit) * seg;
        bh += seg * Math.sin(pit) + (p.h - oh);
        bx += Math.cos(way) * c;
        bz += Math.sin(way) * c;
        ox = p.x;
        oz = p.z;
        oh = p.h;
        p.x = bx;
        p.z = bz + this.sway * th * 0.6 * u * u * Lc;
        p.h = Math.max(oh, bh);
      }
      for (let i = 0; i <= n; i++) pts[i].x = (pts[i].x - this.bu) * ch.facing;
      this.top = Math.max(th * 1.6, pts[0].h + (this.hood ? th * 3.6 : th * 1.3));
    }
    // Where the tongue leaves the snout in the tongue picture (found once, by looking at the picture), so the part
    // of the tongue beyond the snout can wave up and down. Null when it cannot be told: the tongue then only flicks.
    tongueRoot() {
      if (this.troot === void 0) {
        this.troot = null;
        try {
          const r = this.P.headTongue, x = Math.min(r[2] - 3, this.P.head[2] - 1), c = document.createElement("canvas");
          c.width = 1;
          c.height = r[3];
          const g = c.getContext("2d");
          g.drawImage(this.ch.partsPic.img, r[0] + x, r[1], 1, r[3], 0, 0, 1, r[3]);
          const d = g.getImageData(0, 0, 1, r[3]).data;
          let sum = 0, cnt = 0;
          for (let y = 0; y < r[3]; y++) if (d[y * 4 + 3] > 90) {
            sum += y;
            cnt++;
          }
          if (cnt && cnt < r[3] * 0.25) this.troot = { x, y: sum / cnt };
        } catch (e) {
          this.troot = null;
        }
      }
      return this.troot;
    }
    // Where the neck is cut off in a head picture (found once per picture, by looking at it): for a side-view head
    // the top and bottom of the neck at the picture's left edge; for the upright hood the left and right of the neck
    // at its foot. The head is then scaled and placed so that neck is exactly as thick as the body it sits on.
    neckOf(name) {
      const got = this.necks || (this.necks = {});
      if (got[name]) return got[name];
      const r = this.P[name], up = this.hood;
      let a = up ? r[2] * 0.13 : r[3] - 1 - this.P.strip[3] * 1.09, b = up ? r[2] * 0.55 : r[3] - 1;
      try {
        const w = up ? r[2] : 1, h = up ? 1 : r[3], c = document.createElement("canvas");
        c.width = w;
        c.height = h;
        const g = c.getContext("2d");
        g.drawImage(this.ch.partsPic.img, r[0] + (up ? 0 : 3), r[1] + (up ? r[3] - 5 : 0), w, h, 0, 0, w, h);
        const d = g.getImageData(0, 0, w, h).data;
        let lo = -1, hi = -1;
        for (let i = 0; i < w * h; i++) if (d[i * 4 + 3] > 128) {
          if (lo < 0) lo = i;
          hi = i;
        }
        if (hi > lo + 4) {
          a = lo;
          b = hi;
        }
      } catch (e) {
      }
      return got[name] = [a, b];
    }
    // Draws the head picture with its pivot at the origin. With the tongue out, its tip waves up and down.
    face(ctx, name, px, py) {
      const root = name === "headTongue" ? this.tongueRoot() : null;
      if (!root) {
        this.part(ctx, name, px, py);
        return;
      }
      const r = this.P[name], img = this.ch.partsPic.img, wave = Math.sin(this.flick % 0.3 / 0.3 * TAU4 * 2) * 0.5;
      ctx.drawImage(img, r[0], r[1], root.x, r[3], -px, -py, root.x, r[3]);
      ctx.save();
      ctx.translate(root.x - px, root.y - py);
      ctx.rotate(wave);
      ctx.drawImage(img, r[0] + root.x, r[1], r[2] - root.x, r[3], -0.5, -root.y, r[2] - root.x + 0.5, r[3]);
      ctx.restore();
    }
    // The top of the head, as it was last drawn (so a hat sits on the head wherever the head is).
    headAnchor() {
      return this.hat || { x: this.th, y: -this.th * 1.3, rot: 0 };
    }
    draw(ctx) {
      const P2 = this.P, pts = this.pts, n = this.n, th = this.th, strip = P2.strip, pic = this.ch.partsPic, ch = this.ch;
      if (!pic.ok) return;
      const f = this.depth, ground = -th * 0.5, SUB = 5, m = n * SUB;
      const cx = this.cx, cy = this.cy, ck = this.ck, qx = this.qx, qy = this.qy, qk = this.qk, L = this.ql, ang = this.ang, key = this.key, ord = this.ord;
      for (let i = 0; i <= n; i++) {
        const p = pts[i];
        cx[i] = p.x;
        cy[i] = ground - p.z * f - p.h;
        ck[i] = p.h - 0.6 * p.z;
      }
      const cf = this.cf;
      for (let i = 0; i < n; i++) {
        const dx = pts[i].x - pts[i + 1].x, dz = pts[i].z - pts[i + 1].z;
        cf[i] = clamp5((0.05 - dx / (Math.hypot(dx, dz) || 1)) / 0.1, 0, 1);
      }
      cf[n] = cf[n - 1];
      ctx.save();
      ctx.globalAlpha *= 0.16;
      ctx.strokeStyle = "#000";
      ctx.lineWidth = th * 0.8;
      ctx.lineCap = "round";
      ctx.lineJoin = "round";
      ctx.beginPath();
      for (let i = 0; i <= n; i += 2) {
        const p = pts[i], y = ground - p.z * f + th * 0.42 - Math.min(p.h, th) * 0.25;
        if (i) ctx.lineTo(p.x, y);
        else ctx.moveTo(p.x, y);
      }
      ctx.stroke();
      ctx.restore();
      for (let i = 0; i < n; i++) {
        const a = Math.max(0, i - 1), b = i + 1, c2 = Math.min(n, i + 2);
        for (let k = 0; k < SUB; k++) {
          const u = k / SUB, u2 = u * u, u3 = u2 * u, j = i * SUB + k;
          qx[j] = 0.5 * (2 * cx[i] + (cx[b] - cx[a]) * u + (2 * cx[a] - 5 * cx[i] + 4 * cx[b] - cx[c2]) * u2 + (3 * cx[i] - cx[a] - 3 * cx[b] + cx[c2]) * u3);
          qy[j] = 0.5 * (2 * cy[i] + (cy[b] - cy[a]) * u + (2 * cy[a] - 5 * cy[i] + 4 * cy[b] - cy[c2]) * u2 + (3 * cy[i] - cy[a] - 3 * cy[b] + cy[c2]) * u3);
          qk[j] = lerp2(ck[i], ck[b], u);
        }
      }
      qx[m] = cx[n];
      qy[m] = cy[n];
      qk[m] = ck[n];
      L[0] = 0;
      for (let j = 0; j < m; j++) {
        const dx = qx[j] - qx[j + 1], dy = qy[j] - qy[j + 1];
        L[j + 1] = L[j] + Math.hypot(dx, dy);
        ang[j] = Math.atan2(dy, dx);
        key[j] = (qk[j] + qk[j + 1]) * 0.5;
      }
      for (let a = 1; a < m; a++) {
        const v = ord[a], kv = key[v];
        let b = a - 1;
        while (b >= 0 && key[ord[b]] > kv) {
          ord[b + 1] = ord[b];
          b--;
        }
        ord[b + 1] = v;
      }
      const total = L[m] || 1, tail = P2.tailTip, tailFrom = tail ? total * 0.74 : total;
      const kTex = strip[3] / th, sw = strip[2], room = Math.max(4, sw - 14), wTail = th * (1 - 0.42 * 0.74 * 0.74);
      const breath = Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.035, creep = clamp5(this.spd * 8, 0, 1) * (1 - smooth(this.spd / 0.6)) * this.K.rect * 0.05, cw = th * 2.4;
      for (let o = 0; o < m; o++) {
        const j = ord[o], ax = qx[j + 1], ay = qy[j + 1], d = L[j + 1] - L[j];
        if (d < 1e-3) continue;
        const a = ang[j], mid = (L[j] + L[j + 1]) * 0.5, t = mid / total, ci = j / SUB | 0, over = lerp2(cf[ci], cf[ci + 1], j / SUB - ci);
        let sx, sy, sWid, sHt, w, mir = false;
        if (tail && mid > tailFrom) {
          const span = total - tailFrom, tw = tail[2] - 4, u0 = Math.max(0, (L[j] - tailFrom) / span), u1 = Math.min(1, (L[j + 1] - tailFrom) / span);
          sx = tail[0] + 1 + (1 - u1) * tw;
          sy = tail[1];
          sWid = Math.max(0.5, (u1 - u0) * tw);
          sHt = tail[3];
          w = wTail;
        } else {
          w = th * (1 - 0.42 * t * t) * (1 + breath * Math.sin(Math.PI * clamp5(t * 2.2, 0, 1)) + creep * Math.sin((mid - this.gone) * TAU4 / cw));
          sWid = Math.min(12, Math.max(1, d * kTex));
          sHt = strip[3];
          sy = strip[1];
          const at = L[j + 1] * kTex % (2 * room);
          mir = at >= room;
          sx = strip[0] + 1 + (mir ? Math.max(0, at - room - sWid) : room - at);
        }
        if (j < m - 1) {
          const was = ang[j + 1];
          let da = a - was;
          while (da > Math.PI) da -= TAU4;
          while (da < -Math.PI) da += TAU4;
          const steps = Math.min(40, Math.floor(Math.abs(da) / 0.06));
          const fw = Math.min(sWid, 1.5), fsx = mir ? sx + sWid - fw : sx;
          for (let k = 1; k <= steps; k++) {
            ctx.save();
            ctx.translate(ax, ay);
            ctx.rotate(was + da * k / (steps + 1));
            if (over > 0.5) ctx.scale(1, -1);
            ctx.drawImage(pic.img, fsx, sy, fw, sHt, -1.25, -w / 2, 2.5, w);
            ctx.restore();
          }
        }
        ctx.save();
        ctx.translate(ax, ay);
        ctx.rotate(a);
        if (over < 1) {
          ctx.save();
          if (mir) ctx.scale(-1, 1);
          ctx.drawImage(pic.img, sx, sy, sWid, sHt, mir ? -d - 0.75 : -0.75, -w / 2, d + 1.5, w);
          ctx.restore();
        }
        if (over > 0) {
          ctx.scale(mir ? -1 : 1, -1);
          if (over < 1) ctx.globalAlpha *= over;
          ctx.drawImage(pic.img, sx, sy, sWid, sHt, mir ? -d - 0.75 : -0.75, -w / 2, d + 1.5, w);
        }
        ctx.restore();
      }
      const hx = qx[0], hy = qy[0], ha = Math.atan2(hy - cy[1], hx - cx[1]);
      const name = this.eyesShut() && P2.headShut ? "headShut" : this.flick > 0 && this.flick % 0.3 > 0.07 && P2.headTongue ? "headTongue" : "head";
      if (this.hood) {
        const nk2 = this.neckOf(name), s = th / (nk2[1] - nk2[0] + 1);
        const fx = (Math.abs(this.hface) < 0.3 ? this.hface < 0 ? -0.3 : 0.3 : this.hface) * lerp2(0.95, 1.06, smooth(this.lift.x)), rot = ha + Math.PI / 2;
        const px2 = (nk2[0] + nk2[1]) / 2, py = P2[name][3] * 0.985, tx = P2.head[2] * 0.2 * s * fx, ty = -P2.head[3] * 0.93 * s, c2 = Math.cos(rot), sn2 = Math.sin(rot);
        this.hat = { x: hx + c2 * tx - sn2 * ty, y: hy + sn2 * tx + c2 * ty, rot: rot * 0.5 };
        ctx.save();
        ctx.translate(hx, hy);
        ctx.rotate(rot);
        ctx.scale(s * fx, s);
        this.face(ctx, name, px2, py);
        ctx.restore();
        return;
      }
      const sg = this.hface < 0 ? -1 : 1, wide = Math.max(0.3, Math.abs(this.hface)), hdp = P2[name], nk = this.neckOf(name), hs = strip[3] / (nk[1] - nk[0] + 1), neckY = (nk[0] + nk[1]) / 2, px = strip[3] * 0.3;
      let tilt = sg < 0 ? ha - Math.PI : ha;
      while (tilt > Math.PI) tilt -= TAU4;
      while (tilt < -Math.PI) tilt += TAU4;
      tilt = clamp5(tilt, -0.9, 0.9);
      const lx = (hdp[2] * 0.62 - px) * hs * sg * wide, ly = -neckY * hs, c = Math.cos(tilt), sn = Math.sin(tilt);
      this.hat = { x: hx + c * lx - sn * ly, y: hy + sn * lx + c * ly, rot: tilt * sg };
      ctx.save();
      ctx.translate(hx, hy);
      ctx.rotate(tilt);
      ctx.scale(hs * sg * wide, hs);
      this.face(ctx, name, px, neckY);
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
        const snake = ch.shape === "snake", a = ch.asleep, ground = !ch.airborne, sp = clamp5(Math.abs(ch.vx) / (ch.pace * 0.5 + 1e-6), 0, 1);
        ctx.save();
        if (ch.hover) ctx.translate(0, Math.sin(ch.t * 2.4 + ch.seedPhase) * 5);
        else if (ground && !snake) ctx.translate(0, -Math.abs(Math.sin(this.step * Math.PI)) * 5 * sp);
        let rot = ch.nod * 0.14;
        if (ground && !snake) rot += (Math.sin(this.step * Math.PI) * 0.03 + 0.03) * sp;
        if (ch.airborne && !ch.flyer) rot += clamp5(-ch.vy / (ch.g * 0.35 + 1e-6), -1, 1) * 0.14;
        ctx.rotate(rot);
        const breathe = Math.sin(ch.t * ch.breathRate + ch.seedPhase) * 0.012, slither = snake ? Math.sin(this.step * TAU4) * 0.03 * sp : 0, flap = ch.hover ? Math.sin(ch.t * 11) * 0.035 : 0;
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
      this.seedPhase = this.rand() * TAU4;
      const life = world.lifeRigs && world.lifeRigs[spec.id] || null;
      this.life = !!life;
      this.photo = !life && !!(world.photos && world.photos.has(spec.id));
      this.sheet = picture(world.base + (this.photo ? "photo-" : "") + spec.id + ".webp");
      const rig = life || !this.photo && world.rigs && world.rigs[spec.id];
      this.rig = rig || { plan: "sprite", parts: {} };
      this.partsPic = rig ? picture(world.base + (life ? "photo-" : "") + spec.id + "-parts.webp") : { ok: false };
      if (life && world.solid) world.solid.want(spec.id);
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
      this.idle = makeRng(fnv(spec.id + "/idle") ^ Math.imul(world.seed + 7, 2246822519));
      this.tilt = 0;
      this.tiltTo = 0;
      this.flick = 0;
      this.microT = 1 + this.idle() * 2.5;
      this.blinkAgain = 0;
      this.lookWas = 0;
      this.shiverAmt = 0;
      this.hunch = 0;
      this.leanS = { x: 0, v: 0 };
      this.shakePh = 0;
      this.err = 0;
      this.body = new (BODIES[this.rig.plan] || SpriteBody)(this);
      this.flyer = this.rig.plan === "bat" || this.rig.plan === "bird" || this.rig.plan === "sprite" && this.move === "fly";
      this.resize(spec.size);
    }
    resize(size) {
      this.size = size;
      this.k = size * this.body.fit / this.body.natural;
      this.pace = size * (PACE[this.move] || 0.42) * (this.id === "lemurleaf" || this.id === "bluesided" ? 0.6 : this.rig.style === "sloth" ? 0.45 : SNAKE_PACE[this.id] || 1);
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
      return this.photo || this.life ? 0 : REST_CELL[this.world.mood] || 0;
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
      this.plan = { x: clamp5(x, this.low + off, this.high + off), then: then || "rest", delay, started: false, trick };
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
            if (p.trick && p.then !== "sleep") {
              this.startTrick(p.trick);
              this.wait = Math.max(this.wait, 2.6);
            }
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
    // A fidget's own little hop. With reduced motion (world.quiet) nobody leaves the ground by itself: it is a small stretch instead.
    bounce(power) {
      if (this.world.quiet) this.squash.v = 1.6;
      else this.jump(power);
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
      this.world.props.push(keepHat(this, { kind: ACCESSORY[this.restCell], x: a.x, y: a.y, vx: -this.facing * this.size * 0.75 + this.wind * this.size, vy: -this.size * 0.9, rot: 0, vr: (this.rand() - 0.5) * 4, s: this.size * 0.34, t: 0, ground: this.world.ground(this.d) }));
    }
    // The drawer of this animal's 3D model, when the model is what is drawn just now; otherwise null.
    get solid() {
      const s = this.world.solid;
      return s && this.life && this.poseMix < 0.02 && s.ready(this) ? s : null;
    }
    // Where the 3D model stands: the point on the ground under the animal (a bat: the middle of its body), with the
    // same shiver, lean and squash as the flat puppet. The model turns by itself, so there is no mirroring here.
    solidPlace() {
      const dz = this.dz || 0, near = 1 + 0.07 * dz, sq = this.squash.x, gy = this.world.ground(this.d) + dz * this.size * 0.07;
      const hu = 0.035 * (this.hunch || 0);
      return {
        x: this.x + (this.shiver ? Math.sin(this.t * 70) * this.size * 6e-3 * this.shiver : 0),
        y: gy - (this.hung ? lerp2(this.y, this.perchY, this.body.hang || 0) : this.y),
        lean: this.leanNow(),
        sx: (2 - sq) * near * (1 + hu * 0.5),
        sy: sq * near * (1 - 0.55 * (this.duck || 0)) * (1 - hu)
      };
    }
    accessoryPoint() {
      const solid = this.solid, crown = solid && solid.crown(this, this.solidPlace());
      if (crown) return { x: crown.x, y: crown.y, rot: 0 };
      const h = this.body.headAnchor && this.body.headAnchor();
      const gy = this.world.ground(this.d);
      if (!h) return { x: this.x, y: gy - this.size * 0.8, rot: 0, none: true };
      return { x: this.x + h.x * this.k * this.facing, y: gy - this.y + h.y * this.k, rot: h.rot * this.facing };
    }
    // ---- eating and the special behaviour, acted out by the puppet (called every step while they last)
    perform() {
      const plan = this.rig.plan, eat = this.state === "eat", t = this.stateT, b = this.body;
      const beat2 = (every) => Math.floor(t / every) !== Math.floor((t - STEP) / every);
      if (this.photo) {
        if (eat) {
          if (beat2(0.8)) this.nod = 0.5;
        } else if (beat2(1.3)) {
          this.squash.v = 3;
          this.nod = -0.4;
        }
        return;
      }
      if (plan === "quad") {
        if (eat) this.sniff = 0.3;
        else {
          this.sit = 0.6;
          if (beat2(0.9)) b.wag = 0.7;
          this.lookBias = Math.sin(t * 2.2);
          this.lookHold = 0.3;
          if (beat2(1.6)) this.nod = -0.35;
        }
      } else if (plan === "frog") {
        if (eat) {
          if (beat2(1)) {
            this.nod = 0.55;
            this.reachT = 0.5;
            this.squash.v += 1.5;
          }
          this.gulp = 1;
        } else {
          this.gulp = 1.6;
          if (beat2(1.3)) this.stretch = 0.9;
          if (t > 2.6 && t < 2.7 && this.id !== "golden") this.jump(0.45);
        }
      } else if (plan === "bird") {
        if (eat) this.peck = 0.6;
        else {
          if (beat2(1.4)) this.wingStretch = 0.9;
          if (beat2(0.7)) this.nod = -0.4;
          if (b.tail && beat2(0.5)) b.tail.v += 6;
        }
      } else if (plan === "bat") {
        if (eat) {
          if (beat2(0.45)) this.nod = 0.5;
        } else {
          if (beat2(1.5)) this.wingStretch = 0.9;
          if (beat2(1.5) && b.sway) b.sway.v += 2;
        }
      } else if (plan === "snake") {
        if (eat) {
          if (beat2(0.5)) b.tongue = 0.3;
          if (beat2(1.2)) this.nod = -0.5;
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
        } else if (!this.flyer && this.shape !== "snake") this.bounce(0.18);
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
        } else this.bounce(0.22);
      } else if (plan === "frog") {
        if (r < 0.35) this.gulp = 1.6;
        else if (r < 0.55) {
          this.stretch = 0.9;
        } else if (r < 0.75) {
          this.reachT = 0.8;
        } else if (r < 0.9) {
          this.body.blink = 0.4;
          this.nod = 0.25;
        } else this.bounce(0.3);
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
      const foot = !!p && this.rig.plan === "bird" && (p.foot != null ? p.foot : p.foot = !this.airborne && !this.hung && Math.abs(p.x - this.x) < this.size * (this.id === "sihek" ? 0.45 : 0.8));
      if (foot) want = clamp5(want, -this.size * 0.48, this.size * 0.48);
      if (this.flyer && !foot) this.fly(dt, p, want, arrived);
      else if (this.rig.plan === "frog" && this.move === "hop" || this.rig.plan === "sprite" && this.move === "hop") this.hopAlong(dt, p, arrived);
      else {
        const before = this.vx;
        this.vx = approach(this.vx, want, this.move === "run" ? 5 : 7, dt);
        this.ax = dt > 0 ? (this.vx - before) / (dt * (top + 1e-6)) : 0;
        this.x += this.vx * dt;
        if (arrived && Math.abs(this.vx) < top * 0.08) this.arrive();
      }
      if (this.airborne && !this.flyer) {
        this.vy -= this.g * dt;
        this.y += this.vy * dt;
        if (this.y <= 0 && this.vy < 0) {
          this.y = 0;
          this.airborne = false;
          this.squash.v -= clamp5(-this.vy / this.g, 0, 1) * 9;
          this.vy = 0;
          if (this.hopping) {
            this.vx = 0;
            this.hopping = false;
            this.hopPause = 0.18 + this.rand() * 0.35;
          }
        }
      }
      this.x = clamp5(this.x, 0, this.world.W);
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
        if (this.flipTo) {
          this.launch = 0;
          return;
        }
        this.launch = Math.min(1, this.launch + dt / 0.1);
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
        const dist = Math.abs(p.x - this.x), near = clamp5(dist / (this.size * 1.4), 0, 1);
        this.landing = !this.hung && dist < this.size * 1.1 && dist < this.trip * 0.6;
        const done2 = 1 - clamp5(dist / this.trip, 0, 1);
        const targetY = this.hung ? perchY + this.size * (this.roost ? 0.7 : -0.28) * Math.sin(Math.PI * done2) : lerp2(perchY, cruise, smooth(near * 1.3));
        const before = this.vx;
        this.vx = approach(this.vx, want, 3.2, dt);
        this.ax = dt > 0 ? (this.vx - before) / (dt * (this.pace + 1e-6)) : 0;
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
      const beat2 = (times) => {
        let n = -1;
        for (const at of times) if (k.t >= at) n++;
        if (n > k.beat) {
          k.beat = n;
          return true;
        }
        return false;
      };
      if (k.kind === "splash") {
        if (beat2([0.05, 0.6, 1.15])) {
          this.squash.v = -4;
          if (jumps) this.jump(0.4);
          else this.nod = 0.6;
          w.burst(this, "water", 12);
        }
      } else if (k.kind === "shake") {
        if (beat2([0.05, 0.7, 1.4])) {
          this.squash.v = 3;
          this.nod = -0.55;
          w.burst(this, "leaf", 6);
        }
      } else if (k.kind === "peek") {
        this.duck = approach(this.duck || 0, k.t < 0.9 ? 1 : 0, k.t < 0.9 ? 9 : 22, dt);
        if (beat2([0.9])) {
          if (jumps) this.jump(0.85);
          else this.nod = -0.6;
          this.squash.v = 4;
          w.burst(this, "petal", 12);
        }
      } else if (k.kind === "twirl") {
        if (beat2([0.05, 0.5, 0.95, 1.4])) {
          if (this.rig.plan === "snake") this.ripple = 1.5;
          else this.face(-this.facing);
          if (k.beat % 2 === 0) w.burst(this, "star", 7);
        }
      } else if (k.kind === "party") partyBeat(this, beat2, jumps);
      stageTrick(this, k, dt);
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
      seekUpdate(this, dt);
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
      const hatDown = fetchStep(this, resting);
      if (resting && this.restT > 1.2 && this.restCell && !this.accessoryOn && !this.hung && !hatDown) this.accessoryOn = true;
      if (this.accessoryOn && (this.hung || this.airborne && this.rig.plan === "bat")) this.dropAccessory();
      this.asleep = approach(this.asleep, this.state === "sleep" ? 1 : 0, 3, dt);
      this.poseMix = approach(this.poseMix, this.pose ? 1 : 0, 9, dt);
      if (this.pose) this.lastPose = this.pose;
      spring(this.squash, 1, 160, 13, dt);
      this.squash.x = clamp5(this.squash.x, 0.7, 1.3);
      if (Math.abs(this.vx) > this.pace * 0.06 && !this.airborne) this.dz = approach(this.dz || 0, this.dzTo || 0, 1.1, dt);
      const tr = this.body.K && this.body.K.turn || 1;
      if (this.flipTo && this.flipTo !== this.facing) {
        this.turn = approach(this.turn, 0, 16 * tr, dt);
        if (this.turn < 0.16) {
          this.facing = this.flipTo;
          this.flipTo = 0;
        }
      } else {
        this.flipTo = 0;
        this.turn = approach(this.turn, 1, 12 * tr, dt);
      }
      this.nod = approach(this.nod, 0, 4, dt);
      this.wind = (fx.wind || 0) * (0.55 + 0.45 * Math.sin(w.time * 0.9 + this.seedPhase) * Math.sin(w.time * 2.3));
      this.pant = fx.pant || 0;
      this.breathRate = fx.pant ? 5 : this.asleep > 0.5 ? 1.3 : 2.2;
      const wasShaking = this.shakeT > 0;
      if (fx.shake && resting) {
        this.shakeT -= dt;
        if (this.shakeT < -6 - this.rand() * 5) {
          this.shakeT = 0.7;
          w.splash(this);
          this.squash.v -= 1.2;
        }
      } else if (this.shakeT > 0) this.shakeT -= dt;
      if (this.shakeT > 0) this.shakePh += dt * (62 - 24 * (1 - this.shakeT / 0.7));
      else if (wasShaking) this.squash.v += 1;
      const shivering = fx.shiver && resting && Math.sin(this.t * 0.7 + this.seedPhase) > 0.3 ? 1 : 0;
      this.shiverAmt = approach(this.shiverAmt, shivering, shivering ? 5 : 2.5, dt);
      this.shiver = this.shiverAmt > 0.02 ? this.shiverAmt : 0;
      this.hunch = approach(this.hunch, fx.shiver && resting ? 1 : 0, 1.2, dt);
      spring2(this.leanS, this.wind * 0.07, 30, dampFor(30, 0.45), dt);
      const open = this.body.blink <= 0;
      this.body.blink -= dt;
      if (this.body.blink < -2.2 - this.rand() * 3.5) this.body.blink = 0.13;
      if (open && this.body.blink > 0 && this.idle() < 0.22) this.blinkAgain = 0.24;
      if (this.blinkAgain > 0) {
        this.blinkAgain -= dt;
        if (this.blinkAgain <= 0 && this.body.blink <= 0) this.body.blink = 0.1;
      }
      const target = w.interest(this);
      const lookTo = target == null ? this.lookBias * 0.9 : clamp5((target - this.x) * this.facing / (this.size * 2), -1, 1) * -0.6;
      if (Math.abs(lookTo - this.lookWas) > 0.45 && this.body.blink < -0.3 && this.asleep < 0.5) this.body.blink = 0.1;
      this.lookWas = lookTo;
      this.look = approach(this.look, lookTo, 4, dt);
      this.idleLife(dt, resting);
      if (resting && target != null && Math.sign(target - this.x) !== this.facing && Math.abs(target - this.x) > this.size * 0.6 && this.restT > 0.8) {
        this.face(-this.facing);
      }
      this.body.update(dt);
      this.flick = 0;
      this.heal();
    }
    // Small things a resting animal does without deciding to: a head tilt held for a while, a quick twitch (an ear
    // flick, a shake at a fly), all on its own random numbers. Reduced motion keeps the tilts, smaller, and no twitches.
    idleLife(dt, resting) {
      const quiet = !!this.world.quiet, awake = resting && this.asleep < 0.3 && !this.startle;
      this.microT -= dt;
      if (this.microT <= 0) {
        const r = this.idle();
        this.microT = 1.4 + this.idle() * 3.4;
        if (awake) {
          if (r < 0.42) this.tiltTo = (this.idle() - 0.5) * 0.26;
          else if (r < 0.62) this.tiltTo = 0;
          else if (r < 0.82 && !quiet) this.flick = this.idle() < 0.5 ? -1 : 1;
        }
      }
      if (!awake) this.tiltTo = 0;
      this.tilt = approach(this.tilt, this.tiltTo * (quiet ? 0.5 : 1), 2.6, dt);
    }
    // Nothing in an animal's movement may ever become "not a number" and stay that way (it would vanish from the
    // scene): anything broken goes back to standing quietly on the ground in its own stretch.
    heal() {
      if (Number.isFinite(this.x) && Number.isFinite(this.y) && Number.isFinite(this.vx) && Number.isFinite(this.vy) && Number.isFinite(this.squash.x) && Number.isFinite(this.squash.v)) return;
      this.x = Number.isFinite(this.x) ? this.x : clamp5((this.low + this.high) / 2, 0, this.world.W);
      this.vx = 0;
      this.vy = 0;
      this.ax = 0;
      this.y = this.hung ? this.perchY || 0 : 0;
      this.airborne = false;
      this.squash.x = 1;
      this.squash.v = 0;
    }
    // How far the body leans this moment: into the wind, and to and fro while shaking itself dry.
    leanNow() {
      const shake = this.shakeT > 0 ? Math.sin(this.shakePh) * 0.1 * Math.sin(Math.PI * clamp5(1 - this.shakeT / 0.7, 0, 1)) : 0;
      return (Number.isFinite(this.leanS.x) ? this.leanS.x : this.wind * 0.07) + shake;
    }
    box() {
      const dz = this.dz || 0, gy = this.world.ground(this.d) + dz * this.size * 0.07, h = Math.max(this.size * 0.5, this.body.top * this.k) * (1 + 0.07 * dz);
      if (this.hung) {
        const mid = gy - lerp2(this.y, this.perchY, this.body.hang || 0);
        return { x: this.x, top: mid - this.size * 0.5, bottom: mid + this.size * 0.5, w: this.size };
      }
      const bottom = gy - this.y;
      const solid = this.solid, crown = solid && solid.crown(this, this.solidPlace());
      const top = crown ? Math.min(crown.y, bottom - this.size * 0.3) : bottom - h;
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
      const lean = this.leanNow();
      const jitter = this.shiver ? Math.sin(this.t * 70) * this.size * 6e-3 * this.shiver : 0;
      const hu = 0.035 * (this.hunch || 0), dip = 1 - 0.05 * (1 - clamp5(this.turn, 0, 1)) * (this.hung ? 0 : 1);
      const air = clamp5(Math.abs(this.y) / (this.size * 1.2), 0, 1);
      const rx = this.photo && this.sheet.ok ? this.photoBox().w / 256 * this.size * 0.42 : this.size * (this.rig.plan === "snake" ? 0.5 : 0.32);
      ctx.save();
      ctx.globalAlpha *= (this.rig.plan === "snake" ? 0 : this.photo ? 0.28 : 0.2) * (1 - 0.6 * air);
      ctx.fillStyle = "#000";
      ctx.beginPath();
      ctx.ellipse(this.x, gy + this.size * 0.01, rx * (1 - 0.4 * air), this.size * 0.045 * (1 - 0.4 * air), 0, 0, TAU4);
      ctx.fill();
      ctx.restore();
      const solid = this.solid;
      this.solidDrawn = !!solid && solid.draw(ctx, this, this.solidPlace());
      ctx.save();
      ctx.translate(this.x + jitter, gy - (this.hung ? 0 : this.y));
      ctx.rotate(lean);
      ctx.scale(this.facing * this.turn * yaw * (2 - sq) * near * (1 + hu * 0.5), sq * near * (1 - 0.55 * (this.duck || 0)) * (1 - hu) * dip);
      const mix = this.poseMix;
      if (this.solidDrawn) {
      } else if (mix < 0.98 && !(this.body.sprite && mix > 0.5)) {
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
      if (this.solidDrawn && this.accessoryOn) {
        const a = this.accessoryPoint();
        if (!a.none) drawProp(ctx, ACCESSORY[this.restCell], a.x, a.y, a.rot, this.size * 0.34, 1);
      }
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
  var propBlends = typeof WeakMap === "function" ? /* @__PURE__ */ new WeakMap() : null;
  function propBlend(ctx, light, deep, box) {
    let map = propBlends && propBlends.get(ctx);
    if (propBlends && !map) {
      map = /* @__PURE__ */ new Map();
      try {
        propBlends.set(ctx, map);
      } catch (e) {
        map = null;
      }
    }
    const key = map ? light + deep + box[0] + "," + box[1] + "," + box[2] + "," + box[3] : "";
    let g = map ? map.get(key) : null;
    if (!g) {
      g = ctx.createLinearGradient(box[0], box[1], box[2], box[3]);
      g.addColorStop(0, light);
      g.addColorStop(1, deep);
      if (map) map.set(key, g);
    }
    return g;
  }
  var PROP_BOX = [-20, -22, 20, 6];
  function drawProp(ctx, kind, x, y, rot, s, alpha) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(rot);
    ctx.scale(s / 40, s / 40);
    ctx.globalAlpha *= alpha;
    ctx.lineJoin = "round";
    ctx.lineCap = "round";
    const paint = (light, deep, make, box = PROP_BOX) => {
      const g = propBlend(ctx, light, deep, box);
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
      ctx.ellipse(cx, cy, rx, ry, -0.4, 0, TAU4);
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
      paint("#f6dc9a", "#d9a94e", () => ctx.ellipse(0, 0, 20, 5.2, 0, 0, TAU4), [-20, -5, 20, 6]);
      shade(() => ctx.ellipse(0, 0.6, 11.5, 3, 0, 0, TAU4));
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
      paint("#fffaf2", "#e6d5c0", () => ctx.arc(0, -19, 4.4, 0, TAU4), [-4, -23, 4, -15]);
      shine(-4.5, -11.5, 3, 1.7, 0.3);
    } else if (kind === "nightcap") {
      paint("#a9b4ee", "#6f7bcf", () => {
        ctx.moveTo(-11.5, -1);
        ctx.bezierCurveTo(-9, -17, 2, -21, 15, -14.5);
        ctx.bezierCurveTo(8, -11, 10.5, -6, 11.5, -1);
        ctx.closePath();
      });
      paint("#fffaf2", "#e3d6ec", () => ctx.arc(15.5, -14, 3.9, 0, TAU4), [12, -18, 19, -10]);
      paint("#fff8ee", "#e4d9ea", () => ctx.roundRect(-13, -4, 26, 6.4, 3.2), [-13, -4, 13, 3]);
      shine(-4, -11, 3, 1.6, 0.3);
    }
    ctx.restore();
  }
  function oops(c, e) {
    try {
      c.heal();
    } catch (e2) {
    }
    if (c.err++ === 0 && typeof console !== "undefined") console.warn("critters: " + c.id + ": " + (e && e.message));
  }
  var World = class {
    // solid: the drawer of true 3D models (scene3d.js), or null. Where it has a finished model of a lifelike animal
    // and the device can draw it, that model is drawn in place of the flat puppet. It never changes what an animal does.
    constructor({ seed = 1, base = "sprites/", rigs = null, photos = null, lifeRigs = null, solid = null } = {}) {
      this.seed = seed;
      this.base = base;
      this.rigs = rigs;
      this.photos = photos;
      this.lifeRigs = lifeRigs;
      this.solid = solid;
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
        const size = sizeOf2(m) * (bat ? 0.62 : 1), home = bat && roost && !(this.photos && this.photos.has(m.id) && !(this.lifeRigs && this.lifeRigs[m.id])) ? { x: roost.x + m.index * size * 0.55, h: Math.max(size * 0.5, ground(m.d) - roost.y) } : null;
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
          x: home ? home.x : clamp5((m.home + m.spacing * m.index) * W, 0, W),
          facing: m.index % 2 ? -1 : 1,
          roost: home
        };
        const c = old.get(m.id);
        const life = this.lifeRigs && this.lifeRigs[m.id] || null;
        if (c && (c.photo ? !life && !!(this.photos && this.photos.has(m.id)) : c.rig === (life || this.rigs && this.rigs[m.id] || c.rig))) {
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
      trick = planParty(this, instant, trick);
      for (const c of this.chars) {
        const tx = clamp5(x, c.low, c.high) + c.spacing * c.slot;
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
          const right = clamp5(x, lead.low, lead.high) > lead.x, order = right ? last3 - c.slot : c.slot;
          c.goTo(tx, then, order ? 0.3 * order + c.rand() * 0.25 : c.rand() * 0.15, trick);
        }
      }
    }
    // Copycat wave: a tapped animal jumps, and the friends in its group jump after it one by one, nearest first, 0.3 s
    // apart (the same slot delay sendAll uses). A sleeping friend is left asleep. wave false (reduced motion) taps only the one.
    wave = [];
    poke(id, wave = true) {
      const c = this.chars.find((k) => k.id === id);
      if (!c) return;
      c.poke();
      this.poi = { x: c.x, t: this.time };
      const lead = c.leader || c, near = (k) => Math.abs(k.slot - c.slot);
      this.wave = this.wave.filter((w) => (w.c.leader || w.c) !== lead);
      if (!wave) return;
      const friends = this.chars.filter((k) => k !== c && (k.leader || k) === lead && k.state !== "sleep" && !k.hidden && k.hideAt == null).sort((a, b) => near(a) - near(b) || a.slot - b.slot);
      friends.forEach((k, i) => this.wave.push({ c: k, t: 0.3 * (i + 1), from: c.id }));
    }
    copycats(dt) {
      for (const w of this.wave) {
        w.t -= dt;
        if (w.t <= 1e-6 && this.chars.includes(w.c) && w.c.state !== "sleep" && !w.c.hidden && w.c.hideAt == null) w.c.poke();
      }
      this.wave = this.wave.filter((w) => w.t > 1e-6);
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
        const r = this.rand(), r2 = this.rand(), r32 = this.rand(), fromAbove = kind === "leaf";
        this.drops.push({
          kind,
          s,
          t: 0,
          ph: r * 9,
          rot: r2 * TAU4,
          vr: (r32 - 0.5) * (kind === "water" ? 0 : 7),
          col: b.cols[i % b.cols.length],
          x: c.x + (r - 0.5) * s * (fromAbove ? 1.3 : 0.6),
          y: fromAbove ? box.top - s * (0.5 + r2 * 0.5) : kind === "water" ? box.bottom - s * 0.05 : box.top + s * 0.25,
          vx: fromAbove ? (r32 - 0.5) * s * 0.3 : (r - 0.5) * s * b.spread,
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
    // Animal voices (voice.js): asks an animal to call. who: its id, or its place in the cast. False when it cannot.
    callOut(who, opts) {
      return voiceCall(this, who, opts);
    }
    settle() {
      thunderCalm(this);
      voiceCalm(this);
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
      thunderTick(this, dt, (WEATHER[this.mood] || {}).jumpy);
      if (this.wave.length) this.copycats(dt);
      voiceTick(this, dt);
      for (const c of this.chars) {
        try {
          c.update(dt);
        } catch (e) {
          oops(c, e);
        }
      }
      groundTick(this, dt);
      if (this.party) stepParty(this, dt);
      if (this.stage) stageStep(this, dt);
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
      hatsStep(this, dt);
      this.props = this.props.filter(hatStays);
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
      drawPuddles(ctx, this);
      for (const p of this.props) if (lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, hatAlpha(p));
      for (const c of [...this.chars].sort((a, b) => a.d + (a.dz || 0) * 0.01 - b.d - (b.dz || 0) * 0.01)) {
        ctx.save();
        try {
          seekDraw(ctx, c);
        } catch (e) {
          oops(c, e);
        }
        ctx.restore();
      }
      drawCaps(ctx, this);
      for (const p of this.props) if (!lying(p)) drawProp(ctx, p.kind, p.x, p.y, p.rot, p.s, hatAlpha(p));
      if (this.drops.length) {
        ctx.save();
        for (const d of this.drops) {
          const b = BITS[d.kind];
          if (!b) {
            ctx.fillStyle = "#cfe9ff";
            ctx.globalAlpha = 1 - d.t / 0.6;
            ctx.beginPath();
            ctx.arc(d.x, d.y, 2, 0, TAU4);
            ctx.fill();
            continue;
          }
          ctx.save();
          ctx.globalAlpha = clamp5((b.life - d.t) / (b.life * 0.4), 0, 1);
          ctx.translate(d.x, d.y);
          ctx.rotate(d.rot);
          ctx.scale(d.s, d.s);
          ctx.fillStyle = d.col;
          ctx.beginPath();
          if (d.kind === "water") ctx.arc(0, 0, 0.035, 0, TAU4);
          else if (d.kind === "leaf") ctx.ellipse(0, 0, 0.075, 0.032, 0, 0, TAU4);
          else if (d.kind === "petal") ctx.ellipse(0, 0, 0.045, 0.028, 0, 0, TAU4);
          else for (let i = 0; i < 8; i++) {
            const r = i % 2 ? 0.022 : 0.06, a = i / 8 * TAU4;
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
          fetch: c.fetch || null,
          fetched: c.fetched || 0,
          leader: c.leader ? c.leader.id : null,
          asleep: c.asleep,
          roost: c.roost ? c.roost.x : null,
          gear: c.body.gear != null ? c.body.gear : null,
          trick: c.trick ? c.trick.kind : null,
          hidden: !!c.hidden,
          hiding: c.hideAt == null ? null : c.hideAt,
          /* doing: what a caption may name; never for one whole photograph, which cannot show it */
          doing: c.photo || c.hidden || c.trick || c.airborne || c.hatDip || c.plan && c.plan.started ? null : c.state === "eat" || c.state === "special" || c.state === "sleep" ? c.state : null,
          cap: c.cap || 0,
          puddles: (this.puddles || []).length,
          startled: startled(c),
          copy: (this.wave.find((w) => w.c === c) || { t: null }).t,
          voice: voiceInfo(c)
          /* calling: { on, open, sac, level, t, kind } (voice.js) */
        };
      });
    }
  };
  function whenPicturesChange(fn) {
    onPicture = fn;
  }

  // js/mesh3d.js
  var TAU5 = Math.PI * 2;
  var DEG = Math.PI / 180;
  var clamp6 = (v, a, b) => Math.max(a, Math.min(b, v));
  var lerp3 = (a, b, t) => a + (b - a) * t;
  var smooth2 = (t) => {
    t = clamp6(t, 0, 1);
    return t * t * (3 - 2 * t);
  };
  var frac = (v) => v - Math.floor(v);
  var wrap = (a) => {
    a = (a + Math.PI) % TAU5;
    if (a < 0) a += TAU5;
    return a - Math.PI;
  };
  function keyed(keys, u) {
    if (u <= keys[0][0]) return keys[0][1];
    for (let i = 1; i < keys.length; i++) {
      if (u <= keys[i][0]) {
        const a = keys[i - 1], b = keys[i];
        return lerp3(a[1], b[1], smooth2((u - a[0]) / (b[0] - a[0] || 1)));
      }
    }
    return keys[keys.length - 1][1];
  }
  var quatX = (a) => [Math.sin(a / 2), 0, 0, Math.cos(a / 2)];
  var quatY = (a) => [0, Math.sin(a / 2), 0, Math.cos(a / 2)];
  var quatZ = (a) => [0, 0, Math.sin(a / 2), Math.cos(a / 2)];
  var quatConj = (q) => [-q[0], -q[1], -q[2], q[3]];
  function quatMul(a, b) {
    return [
      a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
      a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
      a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
      a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
    ];
  }
  var unit = (v) => {
    const l = Math.hypot(v[0], v[1], v[2]) || 1;
    return [v[0] / l, v[1] / l, v[2] / l];
  };
  function quatFromTo(a, b) {
    const d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    if (d > 0.999999) return [0, 0, 0, 1];
    if (d < -0.999999) {
      const ax = Math.abs(a[2]) < 0.9 ? unit([a[1], -a[0], 0]) : unit([0, a[2], -a[1]]);
      return [ax[0], ax[1], ax[2], 0];
    }
    const q = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0], 1 + d];
    const l = Math.hypot(q[0], q[1], q[2], q[3]);
    return [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
  }
  function quatSlerp(a, b, t) {
    let d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3], s = 1;
    if (d < 0) {
      d = -d;
      s = -1;
    }
    let ka = 1 - t, kb = t;
    if (d < 0.9995) {
      const th = Math.acos(d), sn = Math.sin(th);
      ka = Math.sin((1 - t) * th) / sn;
      kb = Math.sin(t * th) / sn;
    }
    const q = [ka * a[0] + kb * s * b[0], ka * a[1] + kb * s * b[1], ka * a[2] + kb * s * b[2], ka * a[3] + kb * s * b[3]];
    const l = Math.hypot(q[0], q[1], q[2], q[3]) || 1;
    return [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
  }
  function m4rigid(q, pivot, t, out) {
    const x = q[0], y = q[1], z = q[2], w = q[3], m = out || new Float32Array(16);
    m[3] = m[7] = m[11] = 0;
    m[0] = 1 - 2 * (y * y + z * z);
    m[1] = 2 * (x * y + w * z);
    m[2] = 2 * (x * z - w * y);
    m[4] = 2 * (x * y - w * z);
    m[5] = 1 - 2 * (x * x + z * z);
    m[6] = 2 * (y * z + w * x);
    m[8] = 2 * (x * z + w * y);
    m[9] = 2 * (y * z - w * x);
    m[10] = 1 - 2 * (x * x + y * y);
    const px = pivot[0], py = pivot[1], pz = pivot[2];
    m[12] = px + (t ? t[0] : 0) - (m[0] * px + m[4] * py + m[8] * pz);
    m[13] = py + (t ? t[1] : 0) - (m[1] * px + m[5] * py + m[9] * pz);
    m[14] = pz + (t ? t[2] : 0) - (m[2] * px + m[6] * py + m[10] * pz);
    m[15] = 1;
    return m;
  }
  function m4mulInto(out, oo, a, ao, b, bo) {
    for (let c = 0; c < 4; c++) {
      for (let r = 0; r < 4; r++) {
        let s = 0;
        for (let k = 0; k < 4; k++) s += a[ao + k * 4 + r] * b[bo + c * 4 + k];
        out[oo + c * 4 + r] = s;
      }
    }
  }
  function m4rigidInverse(m, o = 0) {
    const r = new Float32Array(16);
    for (let c = 0; c < 3; c++) for (let k = 0; k < 3; k++) r[c * 4 + k] = m[o + k * 4 + c];
    const tx = m[o + 12], ty = m[o + 13], tz = m[o + 14];
    r[12] = -(r[0] * tx + r[4] * ty + r[8] * tz);
    r[13] = -(r[1] * tx + r[5] * ty + r[9] * tz);
    r[14] = -(r[2] * tx + r[6] * ty + r[10] * tz);
    r[15] = 1;
    return r;
  }
  function m4point(m, p) {
    return [
      m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
      m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
      m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14]
    ];
  }
  var KINDS = { float32: [Float32Array, 4], int8: [Int8Array, 1], uint8: [Uint8Array, 1], uint16: [Uint16Array, 2], uint32: [Uint32Array, 4] };
  var WANTED = [["positions", "float32", 3], ["normals", "int8", 3], ["colours", "uint8", 3], ["joints", "uint8", 4], ["weights", "uint8", 4], ["indices", null, 3]];
  function parseW3D(meta, buffer, picture2) {
    if (!meta || meta.format !== "w3d" || meta.version !== 1 && meta.version !== 2) throw new Error("w3d: not a version 1 or 2 model description");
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
      model.picture = picture2 || null;
    }
    if (!Array.isArray(meta.bones) || meta.bones.length !== meta.counts.bones || !meta.bones.length) throw new Error("w3d: bad bone list");
    meta.bones.forEach((b, i) => {
      if (b.parent >= i) throw new Error("w3d: bone " + i + " comes before its parent");
    });
    return model;
  }
  function loadPicture(url) {
    return new Promise((resolve) => {
      if (typeof Image === "undefined") {
        resolve(null);
        return;
      }
      const img = new Image();
      img.onload = () => {
        if (!(img.width > 0 && img.height > 0)) {
          resolve(null);
          return;
        }
        let done2 = false;
        const finish2 = () => {
          if (!done2) {
            done2 = true;
            resolve(img);
          }
        };
        try {
          if (typeof img.decode === "function" && typeof setTimeout === "function") {
            img.decode().then(finish2, finish2);
            setTimeout(finish2, 1500);
          } else finish2();
        } catch (e) {
          finish2();
        }
      };
      img.onerror = () => resolve(null);
      img.src = url;
    });
  }
  async function loadW3D(dir, id) {
    const folder = String(dir).replace(/\/?$/, "/"), base = folder + id + ".w3d.";
    const get = async (url) => {
      const r = await fetch(url);
      if (!r.ok) throw new Error("w3d: could not load " + url + " (" + r.status + ")");
      return r;
    };
    const mesh = get(base + "bin").then((r) => r.arrayBuffer());
    mesh.catch(() => {
    });
    const meta = await (await get(base + "json")).json();
    const file = meta && meta.texture && typeof meta.texture.file === "string" && /^[A-Za-z0-9.-]+$/.test(meta.texture.file) ? meta.texture.file : null;
    const picture2 = file ? loadPicture(folder + file) : null;
    return parseW3D(meta, await mesh, await picture2);
  }
  function restPose(model) {
    return model.bones.map(() => ({ q: [0, 0, 0, 1], t: [0, 0, 0] }));
  }
  var LOCAL = new Float32Array(16);
  var NO_TURN = [0, 0, 0, 1];
  function boneMatrices(model, pose, out) {
    const bones = model.bones, n = bones.length;
    out = out || new Float32Array(n * 16);
    for (let i = 0; i < n; i++) {
      const b = bones[i], p = pose && pose[i], local = m4rigid(p && p.q ? p.q : NO_TURN, b.head, p && p.t, LOCAL);
      if (b.parent >= 0) m4mulInto(out, i * 16, out, b.parent * 16, local, 0);
      else out.set(local, i * 16);
    }
    return out;
  }
  function boneIndex(model, name) {
    const i = model.bones.findIndex((b) => b.name === name);
    if (i < 0) throw new Error("mesh3d: bone " + name + " is missing (is this the right plan for this model?)");
    return i;
  }
  var boneDir = (b) => unit([b.tail[0] - b.head[0], b.tail[1] - b.head[1], b.tail[2] - b.head[2]]);
  var VERTEX_SHADER = `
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
  var FRAGMENT_SHADER = `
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
  var LIGHT = {
    sky: [0.98, 0.98, 1],
    ground: [0.7, 0.68, 0.66],
    key: [0.22, 0.21, 0.18],
    keyFrom: [-0.45, 0.75, 0.6],
    under: 0.9,
    rim: [0.11, 0.105, 0.1],
    grain: 0.06,
    occlusion: 0.2
  };
  var BREATH_SHARE = { chest: 1, spine: 0.8, pelvis: 0.3, neck: 0.25, body: 1 };
  var ATTRIBUTES = ["aPos", "aNor", "aCol", "aJnt", "aWgt", "aUV"];
  function boneColour(i) {
    const h = i * 137.508 % 360 / 60, v = i % 2 ? 235 : 170, x = v * (1 - Math.abs(h % 2 - 1)), lo = 40;
    const rgb2 = h < 1 ? [v, x, 0] : h < 2 ? [x, v, 0] : h < 3 ? [0, v, x] : h < 4 ? [0, x, v] : h < 5 ? [x, 0, v] : [v, 0, x];
    return rgb2.map((c) => Math.round(lo + c * (255 - lo) / 255));
  }
  var PROGRAMS = typeof WeakMap === "function" ? /* @__PURE__ */ new WeakMap() : null;
  function programFor(gl, nb, swell) {
    const key = nb + (swell ? "s" : "p"), share = PROGRAMS && typeof gl.isProgram === "function";
    let kept = share ? PROGRAMS.get(gl) : null;
    if (share && !kept) PROGRAMS.set(gl, kept = /* @__PURE__ */ new Map());
    const had = kept && kept.get(key);
    if (had) {
      if (gl.isProgram(had.program)) return had;
      kept.delete(key);
    }
    const shaders = [];
    let prog = null;
    try {
      const shader = (type, src) => {
        const s = gl.createShader(type);
        if (!s) throw new Error("mesh3d: no shader could be made (is the graphics context lost?)");
        shaders.push(s);
        gl.shaderSource(s, src);
        gl.compileShader(s);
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
      try {
        if (prog) gl.deleteProgram(prog);
        for (const s of shaders) gl.deleteShader(s);
      } catch (e2) {
      }
      throw e;
    }
  }
  var Mesh3D = class {
    // canvas: the canvas to draw on (it gets its own WebGL context). model: from loadW3D / parseW3D.
    constructor(canvas, model) {
      this.canvas = canvas;
      this.model = model;
      this.disposed = false;
      this.attribs = [];
      this.boneColours = null;
      this.uvBuf = null;
      this.texture = null;
      this.indexBuf = null;
      this.program = null;
      const opts = { alpha: true, premultipliedAlpha: true, antialias: true, depth: true, preserveDrawingBuffer: true };
      const gl = this.gl = canvas.getContext("webgl", opts) || canvas.getContext("experimental-webgl", opts);
      if (!gl) throw new Error("mesh3d: this device could not start WebGL");
      if (gl.isContextLost && gl.isContextLost()) throw new Error("mesh3d: the graphics context is lost just now");
      try {
        this.setUp(gl, model);
      } catch (e) {
        this.dispose();
        throw e;
      }
    }
    setUp(gl, model) {
      const nb = model.bones.length, room = gl.getParameter(gl.MAX_VERTEX_UNIFORM_VECTORS) || 128;
      if (nb * 4 + 8 > room) throw new Error("mesh3d: too many bones (" + nb + ") for this device");
      this.swellOK = nb * 5 + 10 <= room;
      const made = programFor(gl, nb, this.swellOK), prog = this.program = made.program;
      gl.useProgram(prog);
      this.uniform = made.uniform;
      this.uSwell = made.uSwell;
      if (!this.uSwell) this.swellOK = false;
      this.swell = new Float32Array(nb);
      this.breathShare = model.bones.map((b) => BREATH_SHARE[b.name] || 0);
      for (const [name, data, size, type, norm] of [
        ["aPos", model.positions, 3, gl.FLOAT, false],
        ["aNor", model.normals, 3, gl.BYTE, true],
        ["aCol", model.colours, 3, gl.UNSIGNED_BYTE, true],
        ["aJnt", model.joints, 4, gl.UNSIGNED_BYTE, false],
        ["aWgt", model.weights, 4, gl.UNSIGNED_BYTE, true]
      ]) {
        const loc = made.locs[name];
        if (!(loc >= 0)) throw new Error("mesh3d: shader input " + name + " not found");
        const buf = gl.createBuffer();
        if (!buf) throw new Error("mesh3d: no buffer could be made (is the graphics context lost?)");
        this.attribs.push({ name, loc, buf, size, type, norm });
        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
      }
      this.boneColours = null;
      this.uvLoc = made.locs.aUV;
      this.uvBuf = null;
      this.skinned = false;
      this.texture = gl.createTexture();
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.texture);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 1, 1, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255]));
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
      if (model.uvs && model.picture && this.uvLoc >= 0) {
        try {
          const pic = model.picture, w = pic.width, h = pic.height, pow2 = (v) => v > 0 && (v & v - 1) === 0;
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, pic);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
          if (pow2(w) && pow2(h)) {
            gl.generateMipmap(gl.TEXTURE_2D);
            gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
          } else gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
          if (gl.getError() !== gl.NO_ERROR) throw new Error("the skin picture was refused");
          this.uvBuf = gl.createBuffer();
          gl.bindBuffer(gl.ARRAY_BUFFER, this.uvBuf);
          gl.bufferData(gl.ARRAY_BUFFER, model.uvs, gl.STATIC_DRAW);
          this.skinned = true;
        } catch (e) {
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 1, 1, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255]));
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
          this.uvBuf = null;
          this.skinned = false;
        }
      }
      const exact = gl.getShaderPrecisionFormat ? gl.getShaderPrecisionFormat(gl.FRAGMENT_SHADER, gl.HIGH_FLOAT) : null;
      this.grainOK = !!(exact && exact.precision > 0);
      this.indexType = gl.UNSIGNED_SHORT;
      if (model.indices instanceof Uint32Array) {
        if (!gl.getExtension("OES_element_index_uint")) throw new Error("mesh3d: this device cannot draw models with more than 65535 corners");
        this.indexType = gl.UNSIGNED_INT;
      }
      this.indexBuf = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.indexBuf);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, model.indices, gl.STATIC_DRAW);
      this.count = model.indices.length;
      this.mats = new Float32Array(nb * 16);
      this.viewMat = new Float32Array(16);
      const err = gl.getError();
      if (err !== gl.NO_ERROR) throw new Error("mesh3d: the model could not be set up (WebGL error " + err + ")");
    }
    // Is the graphics context gone (the device took the graphics memory back)? Nothing can be drawn until it returns.
    lost() {
      return this.disposed || !this.gl || (this.gl.isContextLost ? this.gl.isContextLost() : false);
    }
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
      const w = gl.drawingBufferWidth || this.canvas.width, h = gl.drawingBufferHeight || this.canvas.height;
      if (!(w > 0 && h > 0)) throw new Error("mesh3d: the canvas has no size");
      const yaw = view.yaw || 0, pitch = view.pitch || 0, scale = view.scale || 0.8, c = view.center || [0, 0.4, 0];
      const R = m4rigid(quatMul(quatX(pitch), quatY(-yaw)), [0, 0, 0], null);
      const sx = 2 * scale * (h / w), sy = 2 * scale, sz = -0.2, V = this.viewMat;
      for (let col = 0; col < 3; col++) {
        V[col * 4] = R[col * 4] * sx;
        V[col * 4 + 1] = R[col * 4 + 1] * sy;
        V[col * 4 + 2] = R[col * 4 + 2] * sz;
        V[col * 4 + 3] = 0;
      }
      V[12] = -(V[0] * c[0] + V[4] * c[1] + V[8] * c[2]);
      V[13] = -(V[1] * c[0] + V[5] * c[1] + V[9] * c[2]);
      V[14] = -(V[2] * c[0] + V[6] * c[1] + V[10] * c[2]);
      V[15] = 1;
      const k = LIGHT.keyFrom, kl = Math.hypot(k[0], k[1], k[2]), key = [0, 0, 0];
      for (let i = 0; i < 3; i++) key[i] = (R[i * 4] * k[0] + R[i * 4 + 1] * k[1] + R[i * 4 + 2] * k[2]) / kl;
      boneMatrices(this.model, pose, this.mats);
      gl.viewport(0, 0, w, h);
      gl.clearColor(0, 0, 0, 0);
      gl.clearDepth(1);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LEQUAL);
      gl.disable(gl.CULL_FACE);
      gl.disable(gl.BLEND);
      gl.useProgram(this.program);
      gl.uniformMatrix4fv(u["uBones[0]"], false, this.mats);
      gl.uniformMatrix4fv(u.uView, false, V);
      gl.uniform3fv(u.uKeyDir, key);
      gl.uniform3fv(u.uKeyCol, LIGHT.key);
      gl.uniform3fv(u.uSky, LIGHT.sky);
      gl.uniform3fv(u.uGround, LIGHT.ground);
      gl.uniform3f(u.uEye, R[2], R[6], R[10]);
      const plain = !!view.bones || !this.skinned;
      gl.uniform3fv(u.uRim, view.bones ? [0, 0, 0] : LIGHT.rim);
      gl.uniform1f(u.uUnder, LIGHT.under);
      const occ = typeof view.occlusion === "number" && isFinite(view.occlusion) ? clamp6(view.occlusion, 0, 0.6) : LIGHT.occlusion;
      gl.uniform1f(u.uOcc, view.bones ? 0 : occ);
      if (this.swellOK) {
        const b = typeof view.breathe === "number" && isFinite(view.breathe) && !view.bones ? clamp6(view.breathe, -0.02, 0.02) : 0;
        for (let i = 0; i < this.swell.length; i++) this.swell[i] = b * this.breathShare[i];
        gl.uniform1fv(this.uSwell, this.swell);
      }
      gl.uniform1f(u.uGrain, view.bones || !this.grainOK ? 0 : LIGHT.grain);
      gl.uniform1f(u.uUseTex, plain ? 0 : 1);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.texture);
      gl.uniform1i(u.uTex, 0);
      if (this.uvLoc >= 0) {
        if (this.uvBuf) {
          gl.bindBuffer(gl.ARRAY_BUFFER, this.uvBuf);
          gl.enableVertexAttribArray(this.uvLoc);
          gl.vertexAttribPointer(this.uvLoc, 2, gl.UNSIGNED_SHORT, true, 0, 0);
        } else {
          gl.disableVertexAttribArray(this.uvLoc);
          gl.vertexAttrib2f(this.uvLoc, 0, 0);
        }
      }
      for (const a of this.attribs) {
        const buf = a.name === "aCol" && view.bones ? this.boneColourBuffer() : a.buf;
        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.enableVertexAttribArray(a.loc);
        gl.vertexAttribPointer(a.loc, a.size, a.type, a.norm, 0, 0);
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
        data[i * 3] = c[0];
        data[i * 3 + 1] = c[1];
        data[i * 3 + 2] = c[2];
      }
      this.boneColours = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, this.boneColours);
      gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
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
      for (let y = 0; y < h; y += s) for (let x = 0; x < w; x += s) {
        all++;
        if (px[(y * w + x) * 4 + 3] > 0) n++;
      }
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
      } catch (e) {
      }
      this.attribs = [];
      this.boneColours = this.uvBuf = this.texture = this.indexBuf = this.program = null;
    }
  };
  var walkerLag = 0.22;
  var lateral = (lag) => [1 - lag, frac(1.5 - lag), 0, 0.5];
  var WALKER = {
    stride: 1.3,
    duty: 0.7,
    lag: walkerLag,
    off: lateral(walkerLag),
    period: 1,
    lift: 0.13,
    vault: 1,
    ride: 0.95,
    air: 0,
    heel: 0.4,
    toe: 0.04,
    curl: 0.75,
    curlHind: 0.3,
    biasFront: -0.22,
    hockFold: 0,
    minReach: 0.5,
    bendFront: -1,
    bendHind: 1,
    headLow: 0.22,
    nod: 0.06,
    sway: 0.1,
    roll: 0.035,
    shift: 0.03,
    shoulder: 0.05
  };
  var kindOf = (base, change) => {
    const k = Object.assign({}, base, change);
    if (change.lag != null && !change.off) k.off = lateral(k.lag);
    return k;
  };
  var GAITS = {
    // Heavy walker (giant panda), measured from film: one stride about a second, each foot down about 70% of
    // it, feet landing hind, same-side fore, other hind, other fore; legs swinging 25-30 degrees either way,
    // back level, head low and swaying. The front paws do not march: they reach less far, swing through
    // with a bent wrist and are put down flat.
    walker: WALKER,
    // Hopper (mara): the forefeet reach out while the hind feet stay planted, then both hind feet swing
    // through together under the body. The hind leg is a Z: knee forward, hock backward.
    // The hind leg folds only a little as it swings (hockFold, minReach), so each part stays a straight, stiff piece.
    hopper: {
      stride: 1.25,
      duty: 0.6,
      lag: 0.5,
      off: [0.5, 0.56, 0, 0.05],
      period: 0.7,
      lift: 0.16,
      vault: 0.75,
      ride: 0.96,
      air: 0.1,
      heel: 0.35,
      toe: 0.15,
      curl: 0.3,
      curlHind: 0.3,
      biasFront: 0,
      hockFold: 0.35,
      minReach: 0.72,
      bendFront: 1,
      bendHind: 1,
      headLow: 0,
      nod: 0.04,
      sway: 0.02,
      roll: 0.015,
      shift: 0.015,
      shoulder: 0.04
    },
    // The kinds below are walkers with their own way of moving (the flat puppet's QUAD_KINDS in critters.js, for the
    // same animals). Their legs are short next to the body, so the steps are long for the leg and the body rides up
    // and down over them; that is what makes a short-legged walk read at all.
    // Giant pandas: a slow, rolling, pigeon-toed walk; the big body rolls from side to side over the planted feet.
    bear: kindOf(WALKER, { stride: 1.5, vault: 0.7, lift: 0.15, roll: 0.07, shift: 0.05, sway: 0.12, headLow: 0.18, nod: 0.07, shoulder: 0.07 }),
    // Red pandas: lighter and quicker, nearer a trot, the head carried level.
    red: kindOf(WALKER, {
      stride: 1.45,
      duty: 0.62,
      lag: 0.32,
      period: 0.7,
      lift: 0.17,
      vault: 0.6,
      heel: 0.42,
      curl: 0.6,
      headLow: 0.05,
      nod: 0.05,
      sway: 0.06,
      roll: 0.03,
      shift: 0.025,
      shoulder: 0.06
    }),
    // Koalas on the ground: an awkward waddle, rolling a lot, the paws lifted high and the head bobbing.
    koala: kindOf(WALKER, {
      stride: 1.3,
      duty: 0.66,
      lag: 0.27,
      period: 0.9,
      lift: 0.18,
      vault: 0.8,
      heel: 0.32,
      curl: 0.85,
      curlHind: 0.4,
      headLow: 0.02,
      nod: 0.08,
      sway: 0.12,
      roll: 0.09,
      shift: 0.06,
      shoulder: 0.08,
      biasFront: -0.1
    }),
    // Sloths on the ground: the belly almost dragging, one long hooked arm at a time reaching far ahead and high, then
    // a slow haul; every foot stays down most of the time.
    sloth: kindOf(WALKER, {
      stride: 1.5,
      duty: 0.8,
      lag: 0.25,
      period: 2.6,
      lift: 0.3,
      vault: 0.6,
      ride: 0.82,
      heel: 0.3,
      toe: 0.2,
      curl: 1.1,
      curlHind: 0.5,
      biasFront: 0.15,
      minReach: 0.4,
      headLow: -0.06,
      nod: 0.03,
      sway: 0.1,
      roll: 0.06,
      shift: 0.05,
      shoulder: 0.12,
      surge: 0.07
    }),
    // Guinea pigs: tiny legs under a low body, a level-backed scurrying trot (diagonal feet together).
    cavy: kindOf(WALKER, {
      stride: 1.6,
      duty: 0.6,
      lag: 0.5,
      period: 0.36,
      lift: 0.18,
      vault: 0.3,
      heel: 0.5,
      toe: 0.1,
      curl: 0.4,
      biasFront: -0.1,
      headLow: 0.03,
      nod: 0.02,
      sway: 0.03,
      roll: 0.02,
      shift: 0.02,
      shoulder: 0.03
    })
  };
  function gaitFor(model) {
    const plan = model && model.meta && model.meta.plan, id = String(model && model.meta && model.meta.id || "");
    if (plan !== "walker") return GAITS[plan] ? plan : "walker";
    if (id.startsWith("sloth")) return "sloth";
    if (id.startsWith("koala")) return "koala";
    if (id === "capy-guineapig" || id.startsWith("cavy")) return "cavy";
    if (id.startsWith("panda") && id.includes("red")) return "red";
    if (id.startsWith("panda")) return "bear";
    return "walker";
  }
  function rigOf(model) {
    if (model.rig) return model.rig;
    const B = model.bones;
    if (!Array.isArray(model.legs) || model.legs.length !== 4) throw new Error("mesh3d: a walking pose needs four legs");
    const legs = model.legs.map((l) => {
      const hip = B[l.upper].head, knee = B[l.lower].head, ankle = B[l.foot].head, toe = B[l.foot].tail;
      const a1 = Math.hypot(knee[0] - hip[0], knee[1] - hip[1]), a2 = Math.hypot(ankle[0] - knee[0], ankle[1] - knee[1]);
      const z = !!l.z, bottom = l.bottom || 0, end = z ? toe : ankle;
      const rest3 = Math.atan2(toe[1] - ankle[1], toe[0] - ankle[0]);
      return {
        upper: l.upper,
        lower: l.lower,
        foot: l.foot,
        parent: B[l.upper].parent,
        front: !!l.front,
        z,
        bottom,
        hip,
        a1,
        a2,
        dir1: [(knee[0] - hip[0]) / (a1 || 1), (knee[1] - hip[1]) / (a1 || 1), (knee[2] - hip[2]) / (a1 || 1)],
        // upper bone, per unit of side-view length
        dir2: [(ankle[0] - knee[0]) / (a2 || 1), (ankle[1] - knee[1]) / (a2 || 1), (ankle[2] - knee[2]) / (a2 || 1)],
        // lower bone, the same
        reach0: Math.hypot(ankle[0] - hip[0], ankle[1] - hip[1]),
        // hip to ankle (hock) in the model's own stance
        grow1: 0,
        grow2: 0,
        // how much longer the upper / lower bone is made (only for a leg lifted in the model)
        rest1: Math.atan2(knee[1] - hip[1], knee[0] - hip[0]),
        rest2: Math.atan2(ankle[1] - knee[1], ankle[0] - knee[0]),
        rest3,
        aim3: rest3,
        // the foot's angle in the model, and the angle it should have standing
        footLen: Math.hypot(toe[0] - ankle[0], toe[1] - ankle[1]),
        offX: end[0] - hip[0],
        // where the foot stands, forward of the hip
        endY: end[1] - bottom,
        // its height with the foot on the ground (a foot lifted in the model is put down)
        endZ: end[2],
        drop: hip[1] - (ankle[1] - bottom)
      };
    });
    const borrow = (a, b) => {
      const A = legs[a], P2 = legs[b];
      A.offX = P2.offX;
      A.aim3 = P2.rest3;
      A.drop = P2.drop;
      A.reach0 = P2.reach0;
      A.grow1 = Math.max(0, P2.a1 - A.a1);
      A.grow2 = Math.max(0, P2.a2 - A.a2) + (A.z ? Math.max(0, P2.footLen - A.footLen) : 0);
      A.a1 += A.grow1;
      A.a2 += A.grow2;
    };
    for (const [a, b] of [[0, 1], [2, 3]]) {
      if (legs[a].bottom - legs[b].bottom > 0.02) borrow(a, b);
      else if (legs[b].bottom - legs[a].bottom > 0.02) borrow(b, a);
    }
    const mean = (a, b, f) => (f(legs[a]) + f(legs[b])) / 2;
    const rig = {
      legs,
      pelvis: boneIndex(model, "pelvis"),
      spine: boneIndex(model, "spine"),
      chest: boneIndex(model, "chest"),
      neck: boneIndex(model, "neck"),
      head: boneIndex(model, "head"),
      dropFront: mean(0, 1, (l) => l.drop),
      dropHind: mean(2, 3, (l) => l.drop),
      reachFront: mean(0, 1, (l) => l.a1 + l.a2),
      reachHind: mean(2, 3, (l) => l.a1 + l.a2),
      span: Math.max(0.05, mean(0, 1, (l) => l.hip[0]) - mean(2, 3, (l) => l.hip[0]))
    };
    model.rig = rig;
    return rig;
  }
  var standHeight = (rig, K, front) => Math.min(front ? rig.dropFront : rig.dropHind, K.ride * (front ? rig.reachFront : rig.reachHind));
  function gaitInfo(model, gait) {
    const K = GAITS[gait || gaitFor(model)] || GAITS.walker, rig = rigOf(model);
    const leg = (standHeight(rig, K, true) + standHeight(rig, K, false)) / 2, strideLength = K.stride * leg;
    return { gait: K, legLength: leg, strideLength, period: K.period, naturalSpeed: strideLength / K.period };
  }
  function strideAt(model, speed, gait) {
    const info = gaitInfo(model, gait), sp = clamp6((speed > 0 ? speed : 0) / info.naturalSpeed, 0, 1);
    return info.gait.stride * info.legLength * (0.62 + 0.38 * sp) * stepShare(speed, info.naturalSpeed);
  }
  var stepShare = (speed, natural) => Math.sqrt(clamp6((speed > 0 ? speed : 0) / (0.3 * natural), 0, 1));
  function solveLeg(pose, leg, ex, ey, footTurn, K) {
    const a1 = leg.a1, a2 = leg.a2;
    let d = Math.hypot(ex, ey) || 1e-6;
    const far = (a1 + a2) * 0.999, near = Math.max(Math.abs(a1 - a2) * 1.001 + 1e-6, (K.minReach || 0) * leg.reach0), len = clamp6(d, Math.min(near, far), far);
    ex *= len / d;
    ey *= len / d;
    d = len;
    const along = (a1 * a1 - a2 * a2 + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a1 * a1 - along * along));
    const ux = ex / d, uy = ey / d, bend = leg.front ? K.bendFront : K.bendHind;
    const jx = ux * along - uy * off * bend, jy = uy * along + ux * off * bend;
    const turn1 = wrap(Math.atan2(jy, jx) - leg.rest1), turn2 = wrap(Math.atan2(ey - jy, ex - jx) - leg.rest2);
    pose[leg.upper].q = quatZ(turn1);
    pose[leg.lower].q = quatZ(wrap(turn2 - turn1));
    pose[leg.foot].q = quatZ(wrap(footTurn - turn2));
    pose[leg.lower].t = leg.grow1 ? [leg.dir1[0] * leg.grow1, leg.dir1[1] * leg.grow1, leg.dir1[2] * leg.grow1] : [0, 0, 0];
    pose[leg.foot].t = leg.grow2 ? [leg.dir2[0] * leg.grow2, leg.dir2[1] * leg.grow2, leg.dir2[2] * leg.grow2] : [0, 0, 0];
  }
  var pitchOf = (mats, i) => Math.atan2(mats[i * 16 + 1], mats[i * 16]);
  function reachLeg(model, pose, legIndex, target, footAngle, gait) {
    const rig = rigOf(model), leg = rig.legs[legIndex], K = GAITS[gait || gaitFor(model)] || GAITS.walker;
    if (!leg || !target) return pose;
    const mats = boneMatrices(model, pose), inv = m4rigidInverse(mats, leg.parent * 16);
    const t = m4point(inv, [target[0], target[1], leg.endZ]), body = pitchOf(mats, leg.parent);
    const ex = t[0] - leg.hip[0], ey = t[1] - leg.hip[1];
    const foot = typeof footAngle === "number" && isFinite(footAngle) ? footAngle : leg.aim3;
    solveLeg(pose, leg, ex, ey, foot - leg.rest3 - body, K);
    return pose;
  }
  function quadWalkPose(model, time, speed, opts = {}) {
    const info = gaitInfo(model, opts.gait), K = info.gait, rig = rigOf(model), L = info.legLength;
    const sp = clamp6(speed / info.naturalSpeed, 0, 1);
    const S2 = K.stride * L * (0.62 + 0.38 * sp);
    const ph = frac(opts.phase != null ? opts.phase : speed > 0 ? time * speed / S2 : 0);
    const go = smooth2(clamp6(speed / (0.3 * info.naturalSpeed), 0, 1));
    const half = S2 * K.duty * 0.5, step = stepShare(speed, info.naturalSpeed);
    const feet = rig.legs.map((leg, i) => {
      const p = frac(ph + K.off[i]), H = standHeight(rig, K, leg.front), reach2 = leg.front ? rig.reachFront : rig.reachHind;
      const low = Math.sqrt(Math.max(H * H * 0.25, H * H - half * half * K.vault));
      let dx, lift = 0, want, h, w, arc = 0;
      if (p < K.duty) {
        const ts = p / K.duty;
        dx = half * (1 - 2 * ts);
        h = Math.sqrt(Math.max(H * H * 0.25, H * H - dx * dx * K.vault));
        w = 0.15 + Math.sin(Math.PI * ts);
        want = ts > 0.7 ? K.heel * smooth2((ts - 0.7) / 0.3) : ts < 0.1 ? -K.toe * (1 - ts / 0.1) : 0;
      } else {
        const u = (p - K.duty) / (1 - K.duty);
        arc = Math.max(0, Math.sin(Math.PI * u));
        dx = lerp3(-half, half, smooth2(u));
        lift = K.lift * reach2 * Math.pow(arc, 0.8);
        h = low + K.air * reach2 * arc;
        w = 0.15;
        want = lerp3(lerp3(K.heel, leg.front ? K.curl : K.curlHind, smooth2(u / 0.3)), -K.toe, smooth2((u - 0.55) / 0.45));
      }
      if (leg.front) dx += K.biasFront * half;
      return { dx: dx * step, lift: lift * go, want: want * go, arc: arc * go, ar: arc, h: lerp3(H, h, go), w };
    });
    const reachDown = (i) => {
      const leg = rig.legs[i], r = (leg.a1 + leg.a2) * 0.97, dx = leg.offX + feet[i].dx;
      return Math.sqrt(Math.max(r * r * 0.3, r * r - dx * dx));
    };
    const foldUp = (i) => {
      const leg = rig.legs[i], near = Math.max(Math.abs(leg.a1 - leg.a2) * 1.001, (K.minReach || 0) * leg.reach0) * 1.03, dx = leg.offX + feet[i].dx;
      return Math.sqrt(Math.max(0, near * near - dx * dx));
    };
    const end = (a2, b) => {
      const h0 = (feet[a2].h * feet[a2].w + feet[b].h * feet[b].w) / (feet[a2].w + feet[b].w);
      let h = h0, floor = 0;
      for (const i of [a2, b]) {
        if (rig.legs[i].z) continue;
        const planted = (1 - feet[i].ar) * go;
        h -= Math.max(0, h - reachDown(i)) * planted;
        floor = Math.max(floor, foldUp(i) * (1 - feet[i].ar));
      }
      return Math.max(h, Math.min(floor, h0), h0 * 0.9);
    };
    const dF = end(0, 1) - rig.dropFront, dH = end(2, 3) - rig.dropHind, pitch = Math.atan2(dF - dH, rig.span);
    const fin = (v) => typeof v === "number" && isFinite(v) ? v : 0;
    const lean = clamp6(fin(opts.lean), -0.35, 0.35), dip = clamp6(fin(opts.dip), -0.1, 0.1), extraRoll = clamp6(fin(opts.roll), -0.2, 0.2);
    const roll = K.roll || 0, a = feet.map((f) => f.arc);
    const rollH = roll * (a[3] - a[2]) + extraRoll, rollF = roll * (a[1] - a[0]) + extraRoll * 0.7;
    const shiftZ = (K.shift || 0) * L * (a[0] + a[2] - (a[1] + a[3])) * 0.5;
    const twistH = (K.shoulder || 0) * 0.6 * (a[3] - a[2]), twistF = (K.shoulder || 0) * (a[1] - a[0]);
    const surge = (K.surge || 0) * L * Math.sin(ph * TAU5 * 2 + 1.2) * go;
    const pose = restPose(model);
    pose[rig.pelvis].t = [surge, dH - dip, shiftZ];
    pose[rig.pelvis].q = quatMul(quatZ(pitch + lean), quatMul(quatY(twistH), quatX(rollH)));
    const swing = Math.sin(ph * TAU5) * K.sway * go;
    const down = (Math.sin((ph - K.lag) * TAU5 * 2 + 0.5) * K.nod + K.headLow) * go;
    pose[rig.spine].q = quatMul(quatY(swing * 0.3 - twistH * 0.6), quatX(-rollH * 0.5));
    pose[rig.chest].q = quatMul(quatY(twistF - twistH * 0.4), quatX(rollF - rollH * 0.5));
    pose[rig.neck].q = quatMul(quatMul(quatY(Math.sin(ph * TAU5 + 0.6) * K.sway * go - twistF * 0.5), quatZ(-down * 0.6 - lean * 0.3)), quatX(-rollF * 0.5));
    pose[rig.head].q = quatMul(quatMul(quatY(Math.sin(ph * TAU5 + 1.2) * K.sway * 0.5 * go - twistF * 0.3), quatZ(-down * 0.4 - lean * 0.3)), quatX(-rollF * 0.4));
    const mats = boneMatrices(model, pose);
    rig.legs.forEach((leg, i) => {
      const ft = feet[i], inv = m4rigidInverse(mats, leg.parent * 16), body = pitchOf(mats, leg.parent);
      const homeX = leg.hip[0] + leg.offX + ft.dx;
      let ex, ey, footTurn;
      if (leg.z) {
        const phi = leg.aim3 - ft.want - K.hockFold * ft.arc - body;
        const t = m4point(inv, [homeX, leg.endY + ft.lift, leg.endZ]);
        ex = t[0] - leg.footLen * Math.cos(phi) - leg.hip[0];
        ey = t[1] - leg.footLen * Math.sin(phi) - leg.hip[1];
        footTurn = phi - leg.rest3;
      } else {
        const heel = Math.max(0, ft.want);
        const t = m4point(inv, [homeX, leg.endY + ft.lift + leg.footLen * Math.sin(heel) * 0.9, leg.endZ]);
        ex = t[0] - leg.hip[0];
        ey = t[1] - leg.hip[1];
        footTurn = leg.aim3 - leg.rest3 - ft.want - body;
      }
      solveLeg(pose, leg, ex, ey, footTurn, K);
    });
    return pose;
  }
  var FROG = {
    period: 1.4,
    pushStart: 0.1,
    takeOff: 0.21,
    landing: 0.39,
    settled: 0.47,
    chestUp: 40 * DEG,
    // how steep the body gets during the push (from the horizontal)
    jumpHeight: 0.55,
    // top of the jump, in body lengths
    open: 0.92,
    // how far the folded hind leg opens (1 = dead straight)
    hipTurn: 162 * DEG,
    // the most the thigh swings back at the hip (before `open` is applied)
    legBack: [-1, -0.3, 0.1],
    // where the stretched leg points, in the sitting body's own frame after levelling it (z is to the leg's own side)
    armBack: 0.6,
    armForward: 0.7
    // how far the arm swings back along the body / forward to land (radians, at the shoulder)
  };
  function frogRig(model) {
    if (model.frog) return model.frog;
    const B = model.bones, side = (tag) => tag === "L" ? -1 : 1;
    const limb = (names) => names.map((n) => {
      const i = boneIndex(model, n);
      return { i, dir: boneDir(B[i]) };
    });
    const rig = {
      pelvis: boneIndex(model, "pelvis"),
      spine: boneIndex(model, "spine"),
      head: boneIndex(model, "head"),
      arms: ["L", "R"].map((t) => ({ s: side(t), chain: limb(["A" + t + "_upper", "A" + t + "_lower", "A" + t + "_hand"]) })),
      legs: ["L", "R"].map((t) => ({ s: side(t), chain: limb(["L" + t + "_thigh", "L" + t + "_shin", "L" + t + "_foot"]) }))
    };
    const a = B[rig.pelvis].head, b = B[rig.head].head;
    rig.restPitch = Math.atan2(b[1] - a[1], b[0] - a[0]);
    model.frog = rig;
    return rig;
  }
  function frogHopPose(model, time, opts = {}) {
    const F2 = FROG, rig = frogRig(model), u = frac(opts.phase != null ? opts.phase : time / F2.period);
    const R = rig.restPitch, up = clamp6(F2.chestUp - R, 0, 25 * DEG);
    const mid = (F2.takeOff + F2.landing) / 2;
    const stretch = keyed([[F2.pushStart, 0], [F2.takeOff, 1], [F2.landing - 0.06, 1], [F2.landing, 0.75], [F2.landing + 0.05, 0], [1, 0]], u);
    const arms = keyed([[F2.pushStart, 0], [F2.takeOff, -1], [mid - 0.02, -0.6], [F2.landing - 0.03, 1], [F2.landing + 0.02, 0.3], [F2.settled, 0], [1, 0]], u);
    const tilt = keyed([[F2.pushStart, 0], [F2.pushStart + 0.06, up], [F2.takeOff, up * 0.8], [mid, -R * 0.6], [F2.landing, -R - 10 * DEG], [F2.settled, 0], [1, 0]], u);
    const rise = keyed([
      [0, 0],
      [F2.pushStart - 0.03, -0.02],
      [F2.pushStart, -0.02],
      [F2.takeOff, F2.jumpHeight * 0.45],
      [mid, F2.jumpHeight],
      [F2.landing, F2.jumpHeight * 0.2],
      [F2.landing + 0.05, 0],
      [1, 0]
    ], u);
    const pose = restPose(model);
    pose[rig.pelvis].t = [0, rise, 0];
    pose[rig.pelvis].q = quatZ(tilt);
    pose[rig.head].q = quatZ(-tilt * 0.25);
    const none = [0, 0, 0, 1], amount = stretch * F2.open;
    const cr = Math.cos(R), sr = Math.sin(R);
    for (const leg of rig.legs) {
      const [thigh, shin, foot] = leg.chain;
      const lb = F2.legBack, back = unit([lb[0] * cr - lb[1] * sr, lb[0] * sr + lb[1] * cr, lb[2] * leg.s]);
      let hip = quatFromTo(thigh.dir, back);
      const angle = 2 * Math.acos(clamp6(hip[3], -1, 1));
      if (angle > F2.hipTurn) hip = quatSlerp(none, hip, F2.hipTurn / angle);
      pose[thigh.i].q = quatSlerp(none, hip, amount);
      pose[shin.i].q = quatSlerp(none, quatFromTo(shin.dir, thigh.dir), amount);
      pose[foot.i].q = quatSlerp(none, quatFromTo(foot.dir, shin.dir), amount);
    }
    const armTurn = arms < 0 ? arms * F2.armBack : arms * F2.armForward;
    for (const arm2 of rig.arms) pose[arm2.chain[0].i].q = quatZ(armTurn);
    return pose;
  }
  var BAT = {
    period: 0.11,
    // seconds for one beat
    amp: 55 * DEG,
    bias: 6 * DEG,
    // the wing swings this far above and below level (bias: a little more below)
    sweep: 26 * DEG,
    // how far forward the wing is at the bottom of the stroke
    pitch: 10 * DEG,
    rock: 3 * DEG,
    bob: 0.03
  };
  function batRig(model) {
    if (model.bat) return model.bat;
    const wing = (t) => ({ s: t === "L" ? -1 : 1, arm: boneIndex(model, "W" + t + "_arm"), fore: boneIndex(model, "W" + t + "_fore"), hand: boneIndex(model, "W" + t + "_hand") });
    model.bat = { body: boneIndex(model, "body"), head: boneIndex(model, "head"), wings: [wing("L"), wing("R")], legs: [boneIndex(model, "LL_leg"), boneIndex(model, "LR_leg")] };
    return model.bat;
  }
  function batWings(pose, rig, flap, sweep, fold) {
    for (const w of rig.wings) {
      const s = w.s;
      pose[w.arm].q = quatMul(quatX(s * flap), quatY(s * (sweep - 0.35 * fold)));
      pose[w.fore].q = quatMul(quatX(s * flap * 0.2), quatY(s * 0.9 * fold));
      pose[w.hand].q = quatMul(quatX(s * flap * 0.25), quatY(-s * 1.9 * fold));
    }
  }
  function batFlapPose(model, time, opts = {}) {
    const K = BAT, rig = batRig(model), u = frac(opts.phase != null ? opts.phase : time / K.period);
    const pose = restPose(model);
    const flap = -K.amp * Math.cos(TAU5 * u) + K.bias;
    const sweep = K.sweep * (1 - Math.cos(TAU5 * u)) / 2;
    const fold = u > 0.5 ? Math.sin(Math.PI * (u - 0.5) / 0.5) : 0;
    pose[rig.body].q = quatZ(K.pitch + K.rock * Math.sin(TAU5 * u + 0.8));
    pose[rig.body].t = [0, -K.bob * Math.cos(TAU5 * (u - 0.05)), 0];
    batWings(pose, rig, flap, sweep, fold);
    for (const leg of rig.legs) pose[leg].q = quatZ(-K.pitch * 0.5);
    return pose;
  }
  function batHangPose(model) {
    const rig = batRig(model), pose = restPose(model);
    pose[rig.body].q = quatZ(-Math.PI / 2);
    pose[rig.head].q = quatZ(0.3);
    for (const w of rig.wings) {
      const s = w.s;
      pose[w.arm].q = quatMul(quatX(s * 1.3), quatY(-s * 0.3));
      pose[w.fore].q = quatMul(quatX(s * 0.7), quatY(s * 0.8));
      pose[w.hand].q = quatMul(quatX(s * 0.8), quatY(-s * 1.6));
    }
    return pose;
  }

  // js/data/models3d.js
  var MODELS3D = {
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
    "sloth-southern-maned": { plan: "walker" }
  };

  // js/scene3d.js
  var TAU6 = Math.PI * 2;
  var clamp7 = (v, a, b) => Math.max(a, Math.min(b, v));
  var lerp4 = (a, b, t) => a + (b - a) * t;
  var smooth3 = (t) => {
    t = clamp7(t, 0, 1);
    return t * t * (3 - 2 * t);
  };
  var frac2 = (v) => v - Math.floor(v);
  var wrap2 = (a) => {
    a = (a + Math.PI) % TAU6;
    if (a < 0) a += TAU6;
    return a - Math.PI;
  };
  var num = (v, otherwise) => typeof v === "number" && isFinite(v) ? v : otherwise;
  var TILT = 0.14;
  var QUARTER = 0.16;
  var FOLD = 0.34;
  function engineState(ch, unit2) {
    const b = ch.body || {}, vabs = Math.abs(num(ch.vx, 0));
    const st2 = {
      side: ch.facing === -1 ? -1 : 1,
      // which way it faces: 1 right, -1 left
      speed: vabs / Math.max(1e-6, unit2),
      // body lengths a second
      go: clamp7(vabs / (num(ch.pace, 1) * 0.3 + 1e-6), 0, 1),
      // 0 standing .. 1 properly on the move
      phase: num(b.ph, 0),
      // the engine's own step cycle (four legs)
      hind: 1,
      front: 1,
      pitch: 0,
      up: clamp7(num(b.up, 0), 0, 1),
      // how high each end is carried (1 = standing), body tilt, sitting up to eat
      head: num(ch.nod, 0),
      look: num(ch.look, 0),
      // head lowered (radians) and looking round
      launch: clamp7(num(ch.launch, 0), 0, 1),
      pause: Math.max(0, num(ch.hopPause, 0)),
      // a frog's hop: pushing off, and just landed
      air: ch.airborne ? 1 : 0,
      rise: num(ch.vy, 0) / (num(ch.g, 1) * 0.22 + 1e-6),
      // off the ground; going up (+) or coming down (-)
      flap: typeof b.flap === "number" ? frac2(b.flap / TAU6) : 0,
      hang: clamp7(num(b.hang, 0), 0, 1)
      // a bat's wing beat, and hanging at its roost
    };
    if (b.H > 0 && b.span > 0 && typeof b.hb === "number" && typeof b.hf === "number") {
      st2.hind = b.hb / b.H;
      st2.front = b.hf / b.H;
      st2.pitch = Math.asin(clamp7((b.hf - b.hb) / b.span, -0.92, 0.92));
      st2.head = lerp4(num(b.head && b.head.x, 0), num(ch.nod, 0), st2.go);
    }
    return st2;
  }
  function yawOf(ch, plan) {
    const t = clamp7((num(ch.turn, 1) - 0.16) / 0.84, 0, 1), a = lerp4(Math.PI / 2, QUARTER, t), right = ch.facing !== -1;
    let yaw = right ? a : Math.PI - a;
    if (plan === "bat") {
      const hang = smooth3(num(ch.body && ch.body.hang, 0)) * (ch.airborne ? 0 : 1);
      yaw = lerp4(yaw, right ? -Math.PI / 2 : Math.PI * 1.5, hang);
    }
    return yaw;
  }
  var rootOf = (model) => Math.max(0, model.bones.findIndex((b) => b.parent < 0));
  var clonePose = (pose) => pose.map((p) => ({ q: p.q.slice(), t: p.t.slice() }));
  function mixPose(a, b, w) {
    if (w <= 1e-3) return a;
    if (w >= 0.999) return b;
    return a.map((p, i) => ({ q: quatSlerp(p.q, b[i].q, w), t: [lerp4(p.t[0], b[i].t[0], w), lerp4(p.t[1], b[i].t[1], w), lerp4(p.t[2], b[i].t[2], w)] }));
  }
  function crouchPose(model, lower, pitch, up) {
    const r4 = (v) => Math.round(v * 1e4) / 1e4;
    lower = r4(lower);
    pitch = r4(pitch);
    up = r4(up);
    const memo = model.crouchMemo || (model.crouchMemo = /* @__PURE__ */ new Map()), key = lower + "|" + pitch + "|" + up;
    let pose = memo.get(key);
    if (!pose) {
      pose = crouchSolve(model, lower, pitch, up);
      if (memo.size >= 12) memo.delete(memo.keys().next().value);
      memo.set(key, pose);
    }
    const copy = clonePose(pose);
    copy.pitch = pose.pitch;
    return copy;
  }
  function crouchSolve(model, lower, pitch, up) {
    const gait = gaitFor(model), base = quadWalkPose(model, 0, 0, { phase: 0, gait }), rig = model.rig;
    base.pitch = 0;
    if (!rig || !Array.isArray(rig.legs) || rig.legs.length !== 4 || rig.pelvis == null) return base;
    const K = GAITS[gait] || GAITS.walker, pel = base[rig.pelvis], span = rig.span || 0.4;
    const stand = 2 * Math.atan2(pel.q[2], pel.q[3]);
    const nearOf = (l) => Math.max(Math.abs(l.a1 - l.a2) * 1.001 + 1e-6, FOLD * l.reach0);
    const stub = (l) => rig.legs.some((o) => o !== l && o.front === l.front && l.reach0 < 0.5 * o.reach0);
    const room = (front) => {
      let r = Infinity;
      for (const l of rig.legs) if (l.front === front && !stub(l)) r = Math.min(r, Math.max(0, l.drop + pel.t[1] - nearOf(l)));
      return isFinite(r) ? r : 0;
    };
    const roomFront = room(true), most = (s) => Math.asin(clamp7(s / span, -0.9, 0.9));
    const solve = (sink2, tilt2) => {
      const pose2 = base.map((p) => ({ q: p.q.slice(), t: p.t.slice() })), P2 = stand + tilt2;
      pose2[rig.pelvis].t = [pel.t[0], pel.t[1] - sink2, pel.t[2]];
      pose2[rig.pelvis].q = quatZ(P2);
      const mats = boneMatrices(model, pose2);
      for (const leg of rig.legs) {
        const o = leg.parent * 16, inv = m4rigidInverse(mats, o);
        let homeX = leg.hip[0] + leg.offX, ex, ey, footTurn;
        if (leg.z) {
          const phi = leg.aim3 - P2, t = m4point(inv, [homeX, leg.endY, leg.endZ]);
          ex = t[0] - leg.footLen * Math.cos(phi) - leg.hip[0];
          ey = t[1] - leg.footLen * Math.sin(phi) - leg.hip[1];
          footTurn = phi - leg.rest3;
        } else {
          const hip = m4point(mats.subarray(o, o + 16), leg.hip), h = hip[1] - leg.endY, near2 = nearOf(leg);
          if (Math.abs(h) < near2 && Math.hypot(homeX - hip[0], h) < near2) homeX = hip[0] + Math.sqrt(near2 * near2 - h * h);
          const t = m4point(inv, [homeX, leg.endY, leg.endZ]);
          ex = t[0] - leg.hip[0];
          ey = t[1] - leg.hip[1];
          footTurn = leg.aim3 - leg.rest3 - P2;
        }
        const a1 = leg.a1, a2 = leg.a2;
        let d = Math.hypot(ex, ey) || 1e-6;
        const far = (a1 + a2) * 0.999, near = nearOf(leg), len = clamp7(d, Math.min(near, far), far);
        ex *= len / d;
        ey *= len / d;
        d = len;
        const along = (a1 * a1 - a2 * a2 + d * d) / (2 * d), off = Math.sqrt(Math.max(0, a1 * a1 - along * along));
        const ux = ex / d, uy = ey / d, bend = leg.front ? K.bendFront : K.bendHind;
        const jx = ux * along - uy * off * bend, jy = uy * along + ux * off * bend;
        const turn1 = wrap2(Math.atan2(jy, jx) - leg.rest1), turn2 = wrap2(Math.atan2(ey - jy, ex - jx) - leg.rest2);
        pose2[leg.upper].q = quatZ(turn1);
        pose2[leg.lower].q = quatZ(wrap2(turn2 - turn1));
        pose2[leg.foot].q = quatZ(wrap2(footTurn - turn2));
      }
      return pose2;
    };
    let sink = clamp7(lower, 0, room(false));
    const least = Math.asin(clamp7((sink - roomFront) / span, -0.9, 0.9));
    let tilt = lerp4(clamp7(pitch, least, Math.max(least, most(sink))), Math.max(pitch, least), clamp7(up, 0, 1));
    let pose = solve(sink, tilt);
    const GROUND = -0.03, pivot = model.bones[rig.pelvis].head[0], free = up > 1e-3;
    if (rig.legs.some((l) => l.front && stub(l))) {
      for (let n = 0; n < 5; n++) {
        const low = quickBounds(model, pose).low, lever = low[0] - pivot;
        if (!(low[1] < GROUND) || lever < 0.35 * span || !free && tilt > most(sink) - 1e-4) break;
        tilt = Math.min(free ? Infinity : most(sink), tilt + Math.asin(clamp7((GROUND - low[1] + 2e-3) / lever, 0, 0.9)));
        pose = solve(sink, tilt);
      }
    }
    const lowest = quickBounds(model, pose).min[1], root = pose[rig.pelvis];
    if (lowest < GROUND) root.t = [root.t[0], root.t[1] - lowest + GROUND, root.t[2]];
    pose.pitch = tilt;
    return pose;
  }
  function solidPose(model, st2) {
    const plan = model.meta.plan;
    if (plan === "frog") {
      const F2 = FROG;
      const phase = st2.air ? lerp4(F2.takeOff, F2.landing, clamp7(0.5 - 0.5 * num(st2.rise, 0), 0, 1)) : st2.launch > 0 ? lerp4(F2.pushStart, F2.takeOff, st2.launch) : st2.pause > 0 ? lerp4(F2.settled, F2.landing, clamp7(st2.pause / 0.5, 0, 1)) : 0.7;
      const pose2 = frogHopPose(model, 0, { phase }), root = pose2[rootOf(model)];
      root.t = [root.t[0], Math.min(0, root.t[1]), root.t[2]];
      return pose2;
    }
    if (plan === "bat") {
      const fly = batFlapPose(model, 0, { phase: num(st2.flap, 0) }), hang = st2.air ? 0 : smooth3(num(st2.hang, 0));
      return hang > 1e-3 ? mixPose(fly, batHangPose(model), hang) : fly;
    }
    const gait = gaitFor(model);
    let pose = quadWalkPose(model, 0, num(st2.speed, 0), { phase: num(st2.phase, 0), gait, lean: num(st2.lean, 0), dip: num(st2.dip, 0), roll: num(st2.roll, 0) });
    const rig = model.rig, go = clamp7(num(st2.go, 0), 0, 1);
    const low = Math.max(1 - num(st2.hind, 1), 1 - num(st2.front, 1), num(st2.up, 0)), w = smooth3((low - 0.03) / 0.1) * (1 - go);
    let tilt = 0;
    if (w > 1e-3 && rig && rig.legs) {
      const hip = rig.legs.reduce((s, l) => s + (l.front ? 0 : l.drop / 2), 0);
      const down = crouchPose(model, (1 - num(st2.hind, 1)) * hip, num(st2.pitch, 0), num(st2.up, 0));
      tilt = down.pitch * w;
      pose = mixPose(pose, down, w);
    }
    if (rig && rig.neck != null && rig.head != null) {
      const down = clamp7(num(st2.head, 0), -0.7, 1.2) + 0.7 * tilt, turn = clamp7(Math.abs(num(st2.look, 0)), 0, 1) * 0.6 * (st2.side === -1 ? -1 : 1);
      for (const [i, share] of [[rig.neck, 0.45], [rig.head, 0.55]]) pose[i].q = quatMul(quatMul(quatY(-turn * share), quatZ(-down * share)), pose[i].q);
    }
    if (!rig || !Array.isArray(rig.legs) || rig.legs.length !== 4) return pose;
    const air = smooth3(clamp7(num(st2.air, 0), 0, 1));
    if (air > 1e-3) {
      const tuck = clonePose(pose), mats = boneMatrices(model, tuck), rise = (clamp7(num(st2.rise, 0), -1, 1) + 1) / 2;
      const hips = rig.legs.map((leg) => m4point(mats.subarray(leg.parent * 16, leg.parent * 16 + 16), leg.hip));
      rig.legs.forEach((leg, i) => {
        const r = leg.a1 + leg.a2, fwd = leg.front ? lerp4(0.2, 0.5, rise) : lerp4(-0.05, -0.5, rise), dn = lerp4(0.92, 0.66, rise);
        reachLeg(model, tuck, i, [hips[i][0] + fwd * r, hips[i][1] - dn * r], leg.aim3 - (leg.front ? 0.5 : 0.9) * rise, gait);
      });
      pose = mixPose(pose, tuck, air);
    }
    const paws = smooth3(clamp7(num(st2.up, 0), 0, 1)) * (1 - go) * (1 - air);
    if (paws > 1e-3 && rig.head != null) {
      const hold = clonePose(pose), mats = boneMatrices(model, hold), hb = model.bones[rig.head], o = rig.head * 16, m = mats.subarray(o, o + 16);
      const a = m4point(m, hb.head), b = m4point(m, hb.tail), mouth = [lerp4(a[0], b[0], 0.7), lerp4(a[1], b[1], 0.7) - 0.06];
      rig.legs.forEach((leg, i) => {
        if (leg.front) reachLeg(model, hold, i, [mouth[0] - 0.03 * (i % 2), mouth[1] - 0.025 * (i % 2)], leg.aim3 + 1.1, gait);
      });
      pose = mixPose(pose, hold, paws);
    }
    return air > 0.5 ? pose : restOnGround(model, clearGround(model, pose, rig), rig);
  }
  function restOnGround(model, pose, rig) {
    const b = quickBounds(model, pose);
    if (!(b.min[1] < GROUND_IN) || b.lowIndex < 0 || rig.pelvis == null) return pose;
    const W = model.weights, J = model.joints, i = b.lowIndex;
    let k = 0;
    for (let j = 1; j < 4; j++) if (W[i * 4 + j] > W[i * 4 + k]) k = j;
    const bone = J[i * 4 + k], limit = bone === rig.pelvis || bone === rig.spine || bone === rig.chest ? -0.03 : GROUND_IN;
    if (!(b.min[1] < limit - 1e-3)) return pose;
    const root = pose[rig.pelvis], lift = Math.min(0.08, limit - b.min[1]);
    root.t = [root.t[0], root.t[1] + lift, root.t[2]];
    return pose;
  }
  function quickBounds(model, pose) {
    let pick = model.boundCorners;
    if (!pick) {
      const P3 = model.positions, J2 = model.joints, W2 = model.weights, n = P3.length / 3, nb = model.bones.length, D = 48, dirs = [];
      for (let k = 0; k < D; k++) {
        const y = 1 - 2 * (k + 0.5) / D, r = Math.sqrt(1 - y * y), a = k * 2.399963;
        dirs.push([Math.cos(a) * r, y, Math.sin(a) * r]);
      }
      const best = new Float64Array(nb * D).fill(-Infinity), who = new Int32Array(nb * D).fill(-1);
      for (let i = 0; i < n; i++) {
        let k = 0;
        for (let j = 1; j < 4; j++) if (W2[i * 4 + j] > W2[i * 4 + k]) k = j;
        const b = J2[i * 4 + k], x = P3[i * 3], y = P3[i * 3 + 1], z = P3[i * 3 + 2];
        if (b >= nb) continue;
        for (let d = 0; d < D; d++) {
          const v = dirs[d][0] * x + dirs[d][1] * y + dirs[d][2] * z, s = b * D + d;
          if (v > best[s]) {
            best[s] = v;
            who[s] = i;
          }
        }
      }
      pick = model.boundCorners = Int32Array.from(new Set(Array.from(who).filter((i) => i >= 0)));
    }
    const m = boneMatrices(model, pose), P2 = model.positions, J = model.joints, W = model.weights;
    let x0 = Infinity, y0 = Infinity, z0 = Infinity, x1 = -Infinity, y1 = -Infinity, z1 = -Infinity, lx = 0, ly = Infinity, lz = 0, lowIndex = -1;
    for (let c = 0; c < pick.length; c++) {
      const i = pick[c], x = P2[i * 3], y = P2[i * 3 + 1], z = P2[i * 3 + 2];
      let ox = 0, oy = 0, oz = 0;
      for (let k = 0; k < 4; k++) {
        const w = W[i * 4 + k] / 255;
        if (!w) continue;
        const o = J[i * 4 + k] * 16;
        ox += w * (m[o] * x + m[o + 4] * y + m[o + 8] * z + m[o + 12]);
        oy += w * (m[o + 1] * x + m[o + 5] * y + m[o + 9] * z + m[o + 13]);
        oz += w * (m[o + 2] * x + m[o + 6] * y + m[o + 10] * z + m[o + 14]);
      }
      if (ox < x0) x0 = ox;
      if (ox > x1) x1 = ox;
      if (oy < y0) y0 = oy;
      if (oy > y1) y1 = oy;
      if (oz < z0) z0 = oz;
      if (oz > z1) z1 = oz;
      if (oy < ly) {
        lx = ox;
        ly = oy;
        lz = oz;
        lowIndex = i;
      }
    }
    return { min: [x0, y0, z0], max: [x1, y1, z1], low: [lx, ly, lz], lowIndex };
  }
  var GROUND_IN = -0.012;
  function clearGround(model, pose, rig) {
    for (let n = 0; n < 3; n++) {
      const b = quickBounds(model, pose);
      if (!(b.min[1] < GROUND_IN) || b.lowIndex < 0) return pose;
      const W = model.weights, J = model.joints, i = b.lowIndex;
      let k = 0;
      for (let j = 1; j < 4; j++) if (W[i * 4 + j] > W[i * 4 + k]) k = j;
      const bone = J[i * 4 + k], leg = rig.legs.find((l) => l.foot === bone || l.lower === bone);
      const turn = leg ? leg.foot : bone === rig.head || bone === rig.neck ? rig.neck : -1;
      if (turn < 0) return pose;
      const mats = boneMatrices(model, pose), o = turn * 16, joint = m4point(mats.subarray(o, o + 16), model.bones[turn].head);
      const lever = b.low[0] - joint[0], depth = GROUND_IN * 0.5 - b.low[1];
      if (Math.abs(lever) < 0.02) return pose;
      const a = clamp7(Math.asin(clamp7(depth / Math.abs(lever), 0, 0.9)) * Math.sign(lever), -0.5, 0.5);
      pose[turn].q = quatMul(quatZ(a), pose[turn].q);
    }
    return pose;
  }
  function measure(model) {
    const B = model.bones, plan = model.meta.plan, P2 = model.positions, n = P2.length / 3;
    let bb = model.meta.bbox;
    if (!bb || !Array.isArray(bb.min) || !Array.isArray(bb.max)) {
      bb = { min: [Infinity, Infinity, Infinity], max: [-Infinity, -Infinity, -Infinity] };
      for (let i = 0; i < n; i++) for (let a = 0; a < 3; a++) {
        const v = P2[i * 3 + a];
        if (v < bb.min[a]) bb.min[a] = v;
        if (v > bb.max[a]) bb.max[a] = v;
      }
    }
    let anchor = [(bb.min[0] + bb.max[0]) / 2, 0, 0];
    if (Array.isArray(model.legs) && model.legs.length === 4) {
      const hipX = (front) => {
        let s = 0, c = 0;
        for (const l of model.legs) if (!!l.front === front && B[l.upper]) {
          s += B[l.upper].head[0];
          c++;
        }
        return c ? s / c : anchor[0];
      };
      anchor = [(hipX(true) + hipX(false)) / 2, 0, 0];
    }
    if (plan === "bat") anchor = B[rootOf(model)].head.slice();
    let halfW = 0;
    for (const x of [bb.min[0], bb.max[0]]) for (const z of [bb.min[2], bb.max[2]]) halfW = Math.max(halfW, Math.hypot(x - anchor[0], z - anchor[2]));
    halfW += plan === "frog" ? 0.85 : 0.25;
    let up = bb.max[1] - anchor[1] + 0.4, down = anchor[1] - bb.min[1] + 0.25;
    if (plan === "bat") up = down = halfW = Math.max(up, down, halfW);
    const head = B.findIndex((b) => b.name === "head");
    let crown = head >= 0 ? B[head].tail.slice() : [anchor[0], bb.max[1], anchor[2]];
    if (head >= 0) {
      let best = -Infinity;
      for (let i = 0; i < n; i++) {
        let k = 0;
        for (let j = 1; j < 4; j++) if (model.weights[i * 4 + j] > model.weights[i * 4 + k]) k = j;
        if (model.joints[i * 4 + k] === head && P2[i * 3 + 1] > best) {
          best = P2[i * 3 + 1];
          crown = [P2[i * 3], P2[i * 3 + 1], P2[i * 3 + 2]];
        }
      }
    }
    return { anchor, halfW, up, down, span: Math.max(2 * halfW, up + down), head, crown };
  }
  var GROW = 1.4;
  function lengthOf(ch, spec) {
    const b = ch.body || {}, P2 = b.P || {}, k = num(ch.k, 1);
    let len = num(ch.size, 100) * 0.8;
    if (b.bw > 0 && P2.head && typeof b.nx === "number") len = (b.bw * (0.5 + b.nx) + P2.head[2] * 0.66 * num(b.hs, 1)) * k;
    else if (b.bw > 0) len = b.bw * k;
    return len * num(spec && spec.scale, 1) * GROW;
  }
  var turnOf = (yaw) => m4rigid(quatMul(quatX(TILT), quatY(-yaw)), [0, 0, 0], null);
  var seen = (R, p, a) => [R[0] * (p[0] - a[0]) + R[4] * (p[1] - a[1]) + R[8] * (p[2] - a[2]), R[1] * (p[0] - a[0]) + R[5] * (p[1] - a[1]) + R[9] * (p[2] - a[2])];
  var waiting = /* @__PURE__ */ new Map();
  function loadPacked(url, id) {
    return new Promise((resolve, reject) => {
      if (!window.__wfModel3D) {
        window.__wfModel3D = (meta, text, picture2) => {
          const w = meta && waiting.get(meta.id);
          if (!w) return;
          waiting.delete(meta.id);
          try {
            let bytes = null;
            if (typeof Uint8Array.fromBase64 === "function") {
              try {
                bytes = Uint8Array.fromBase64(text);
              } catch (e) {
                bytes = null;
              }
            }
            if (!bytes) {
              const raw = atob(text);
              bytes = new Uint8Array(raw.length);
              for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
            }
            const finish2 = (pic) => {
              try {
                w.resolve(parseW3D(meta, bytes.buffer, pic));
              } catch (e) {
                w.reject(e);
              }
            };
            if (meta.texture && typeof picture2 === "string" && picture2.startsWith("data:image/")) loadPicture(picture2).then(finish2, () => finish2(null));
            else finish2(null);
          } catch (e) {
            w.reject(e);
          }
        };
      }
      waiting.set(id, { resolve, reject });
      const s = document.createElement("script");
      s.async = true;
      s.onerror = () => {
        waiting.delete(id);
        s.remove();
        reject(new Error("no packed model for " + id));
      };
      s.onload = () => {
        s.remove();
        if (waiting.has(id)) {
          waiting.delete(id);
          reject(new Error("the packed model for " + id + " held nothing"));
        }
      };
      s.src = url;
      document.head.appendChild(s);
    });
  }
  function spring3(s, target, omega, zeta, dt) {
    if (dt > 0) {
      const n = Math.min(12, Math.ceil(dt * 120)), h = dt / n;
      for (let i = 0; i < n; i++) {
        const a = omega * omega * (target - s.x) - 2 * zeta * omega * s.v;
        s.v += a * h;
        s.x += s.v * h;
      }
    }
    if (!isFinite(s.x) || !isFinite(s.v)) {
      s.x = target;
      s.v = 0;
    }
    return s.x;
  }
  var quatAngle = (a, b) => 2 * Math.acos(Math.min(1, Math.abs(a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3])));
  var STILL = [0, 0, 0, 1];
  var BLEND = 0.14;
  var Motion = class {
    constructor(e) {
      this.e = e;
      this.t = null;
      this.epoch = -1;
      this.reset({});
    }
    reset(st2) {
      this.phase = frac2(num(st2.phase, 0));
      this.speed = num(st2.speed, 0);
      this.air = num(st2.air, 0);
      this.lean = { x: 0, v: 0 };
      this.dip = { x: 0, v: 0 };
      this.look = { x: num(st2.look, 0), v: 0 };
      this.head = { x: num(st2.head, 0), v: 0 };
      this.body = {};
      for (const k of ["hind", "front", "pitch", "up"]) this.body[k] = { x: num(st2[k], k === "hind" || k === "front" ? 1 : 0), v: 0 };
      this.off = null;
      this.last = null;
      this.pose = null;
    }
    // The pose to show for this engine state, and how far the chest is puffed out by breathing.
    step(ch, st2, epoch) {
      const model = this.e.model, plan = model.meta.plan, now = num(ch.t, null);
      let dt = 0, fresh = this.t == null || now == null || this.epoch !== epoch;
      if (!fresh) {
        dt = now - this.t;
        if (dt < 0 || dt > 0.5) fresh = true;
      }
      if (fresh) {
        dt = 0;
        this.reset(st2);
      }
      this.t = now;
      this.epoch = epoch;
      const calm = ch.world && ch.world.quiet ? 0.5 : 1, s = Object.assign({}, st2);
      if (plan === "walker" || plan === "hopper") {
        const speed = Math.max(0, num(st2.speed, 0));
        if (dt > 0) {
          const S2 = strideAt(model, speed, gaitFor(model));
          if (S2 > 1e-4) this.phase = frac2(this.phase + speed * dt / S2);
        }
        s.phase = this.phase;
        const acc = dt > 0 ? clamp7((speed - this.speed) / dt, -3, 3) : 0;
        this.speed = speed;
        if (dt > 0 && this.air > 0.5 && !(num(st2.air, 0) > 0.5)) this.dip.v += 0.3 * calm;
        const t = num(ch.t, 0), seed = num(ch.seedPhase, 0), idle = (1 - clamp7(num(st2.go, 0), 0, 1)) * calm;
        s.roll = idle * 0.03 * Math.sin(t * 0.45 + seed) * Math.sin(t * 0.17 + seed * 2.3);
        s.lean = spring3(this.lean, clamp7(acc * 0.05, -0.1, 0.1) * calm, 9, 0.4, dt) + idle * 0.012 * Math.sin(t * 0.31 + seed * 1.7);
        s.dip = spring3(this.dip, clamp7(acc * 4e-3, 0, 0.012) * calm, 12, 0.45, dt);
        s.look = spring3(this.look, num(st2.look, 0), 9, 0.8, dt);
        s.head = spring3(this.head, num(st2.head, 0), 13, 0.55, dt);
        for (const k of ["hind", "front", "pitch", "up"]) s[k] = spring3(this.body[k], num(st2[k], k === "hind" || k === "front" ? 1 : 0), 6, 1, dt);
      }
      this.air = num(st2.air, 0);
      const target = solidPose(model, s);
      let shown = target;
      if (plan !== "bat" && this.last && this.pose && this.last.length === target.length) {
        if (dt > 0) {
          const pace = (plan === "walker" || plan === "hopper") && this.speed > 0 ? this.speed / Math.max(1e-4, strideAt(model, this.speed, gaitFor(model))) : 0;
          const turnMax = 0.3 + (8 + 10 * Math.min(3, pace)) * dt, moveMax = 0.03 + 0.6 * dt;
          let jump = false;
          for (let i = 0; i < target.length && !jump; i++) {
            const a = this.last[i], b = target[i];
            jump = quatAngle(a.q, b.q) > turnMax || Math.hypot(a.t[0] - b.t[0], a.t[1] - b.t[1], a.t[2] - b.t[2]) > moveMax;
          }
          if (jump) this.off = target.map((p, i) => ({ q: quatMul(this.pose[i].q, quatConj(p.q)), t: [0, 1, 2].map((k) => this.pose[i].t[k] - p.t[k]) }));
          if (this.off) {
            const f = Math.exp(-dt / BLEND);
            let left = 0;
            for (const o of this.off) {
              o.q = quatSlerp(STILL, o.q, f);
              o.t = o.t.map((v) => v * f);
              left = Math.max(left, quatAngle(o.q, STILL), 10 * Math.hypot(o.t[0], o.t[1], o.t[2]));
            }
            if (left < 2e-3) this.off = null;
          }
        }
        if (this.off) {
          shown = target.map((p, i) => ({ q: quatMul(this.off[i].q, p.q), t: [p.t[0] + this.off[i].t[0], p.t[1] + this.off[i].t[1], p.t[2] + this.off[i].t[2]] }));
          if ((plan === "walker" || plan === "hopper") && model.rig && !(num(st2.air, 0) > 0.5)) restOnGround(model, shown, model.rig);
        }
      }
      this.last = target;
      this.pose = shown;
      const sleep = clamp7(num(ch.asleep, 0), 0, 1), pant = clamp7(num(ch.pant, 0), 0, 1);
      const amp = (45e-4 + 2e-3 * sleep + 15e-4 * pant) * (1 - 0.5 * clamp7(num(st2.go, 0), 0, 1)) * (st2.air ? 0.5 : 1);
      const breathe = amp * (0.5 + 0.5 * Math.sin(num(ch.t, 0) * num(ch.breathRate, 2.2) + num(ch.seedPhase, 0)));
      return { pose: shown, breathe };
    }
  };
  var GL_OPTIONS = { alpha: true, premultipliedAlpha: true, antialias: true, depth: true, preserveDrawingBuffer: true };
  var SIZES = [256, 384, 512, 768, 1024];
  var LIVE = 6;
  var IDLE = 1800;
  var ON_SHOW = 60;
  var LOST_WAIT = 3e3;
  var LOAD_WAIT = 45e3;
  var Solid3D = class {
    constructor() {
      this.models = /* @__PURE__ */ new Map();
      this.canvas = null;
      this.gl = null;
      this.dead = false;
      this.lost = false;
      this.onChange = null;
      this.base = null;
      this.tick = 0;
      this.epoch = 0;
      this.lostTicks = 0;
      this.restarts = 0;
      this.top = 0;
      this.pending = /* @__PURE__ */ new Set();
      this.motions = /* @__PURE__ */ new WeakMap();
      if (typeof document !== "undefined" && document.addEventListener) {
        try {
          document.addEventListener("visibilitychange", () => {
            if (!document.hidden) this.epoch++;
          });
        } catch (e) {
        }
      }
    }
    // Is there a graphics context to draw models with? Asked once; "no" is final (the scene then stays flat). A context
    // the device took away is waited for; if it never comes back, a fresh canvas is tried (twice at most).
    usable() {
      if (this.dead) return false;
      if (this.gl) {
        if (!this.lost) return true;
        if (this.gl.isContextLost && !this.gl.isContextLost()) {
          this.lost = false;
          this.forget();
          this.epoch++;
          this.resume();
          return true;
        }
        if (++this.lostTicks < LOST_WAIT || this.restarts >= 2) return false;
        this.restarts++;
        this.dropCanvas();
      }
      try {
        if (typeof document === "undefined") throw new Error("no page");
        const c = document.createElement("canvas");
        c.width = c.height = SIZES[0];
        const gl = c.getContext("webgl", GL_OPTIONS) || c.getContext("experimental-webgl", GL_OPTIONS);
        if (!gl) throw new Error("no WebGL");
        c.addEventListener("webglcontextlost", (e) => {
          e.preventDefault();
          if (c !== this.canvas) return;
          this.lost = true;
          this.lostTicks = 0;
          this.forget();
          this.changed();
        });
        c.addEventListener("webglcontextrestored", () => {
          if (c !== this.canvas) return;
          this.lost = false;
          this.forget();
          this.epoch++;
          this.resume();
          this.changed();
        });
        this.canvas = c;
        this.gl = gl;
        this.lostTicks = 0;
        this.top = 0;
        this.lost = !!(gl.isContextLost && gl.isContextLost());
        if (this.lost) return false;
      } catch (e) {
        if (this.restarts === 0) this.dead = true;
        return false;
      }
      this.resume();
      return true;
    }
    // Lets go of the canvas whose context was lost (its graphics memory is already gone).
    dropCanvas() {
      this.forget();
      this.canvas = null;
      this.gl = null;
      this.lost = false;
      this.lostTicks = 0;
    }
    // Models asked for while there was no context are fetched now.
    resume() {
      const ids = [...this.pending];
      this.pending.clear();
      for (const id of ids) this.want(id);
    }
    forget() {
      for (const e of this.models.values()) {
        e.mesh = null;
        e.checked = false;
      }
    }
    changed() {
      if (this.onChange) {
        try {
          this.onChange();
        } catch (e) {
        }
      }
    }
    // The biggest the shared canvas may be on this device.
    maxSize() {
      if (!this.top) {
        let top = SIZES[SIZES.length - 1];
        try {
          const gl = this.gl, dims = gl.getParameter(gl.MAX_VIEWPORT_DIMS), rb = gl.getParameter(gl.MAX_RENDERBUFFER_SIZE);
          if (dims && dims[0] > 0) top = Math.min(top, dims[0], dims[1]);
          if (rb > 0) top = Math.min(top, rb);
        } catch (e) {
        }
        if (typeof navigator !== "undefined" && navigator.deviceMemory > 0 && navigator.deviceMemory <= 2) top = Math.min(top, 768);
        this.top = SIZES.filter((s) => s <= top).pop() || SIZES[0];
      }
      return this.top;
    }
    // Starts fetching an animal's model in the background, if it has one. Until it is ready the flat puppet is drawn.
    // A model whose files could not be fetched is tried once more the next time it is asked for (a new day, a new cast).
    want(id) {
      const spec = Object.prototype.hasOwnProperty.call(MODELS3D, id) ? MODELS3D[id] : null;
      if (!spec) return;
      const had = this.models.get(id);
      if (had && !(had.state === "failed" && had.fetchFailed && had.tries < 2)) return;
      if (!this.usable()) {
        if (!this.dead) this.pending.add(id);
        return;
      }
      const e = { id, spec, state: "loading", model: null, geo: null, mesh: null, checked: false, errors: 0, lastUse: 0, tries: (had ? had.tries : 0) + 1, fetchFailed: false };
      this.models.set(id, e);
      let timer = null;
      const fail = (fetching) => {
        if (timer) {
          clearTimeout(timer);
          timer = null;
        }
        if (e.state !== "loading" || this.models.get(id) !== e) return;
        e.state = "failed";
        e.model = null;
        e.mesh = null;
        e.fetchFailed = !!fetching;
        this.changed();
      };
      try {
        if (this.base == null) this.base = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "models3d/";
        const packed = typeof location !== "undefined" && location.protocol === "file:";
        if (typeof setTimeout === "function") timer = setTimeout(() => fail(true), LOAD_WAIT);
        (packed ? loadPacked(this.base + id + ".w3d.js", id) : loadW3D(this.base || ".", id)).then((model) => {
          if (e.state !== "loading" || this.models.get(id) !== e) return;
          try {
            if (model.meta.plan !== spec.plan) throw new Error("the model's plan is not the listed one");
            solidPose(model, engineState({}, 1));
            e.geo = measure(model);
            e.model = model;
            e.state = "ready";
          } catch (err) {
            fail(false);
            return;
          }
          if (timer) {
            clearTimeout(timer);
            timer = null;
          }
          this.changed();
        }, () => fail(true));
      } catch (err) {
        fail(false);
      }
    }
    entry(ch) {
      const e = ch && this.models.get(ch.id);
      return e && e.state === "ready" && this.usable() ? e : null;
    }
    // Can this animal be drawn from its model right now?
    ready(ch) {
      return !!this.entry(ch);
    }
    // A model that keeps going wrong is drawn flat from now on, and its graphics memory is given back.
    retire(e) {
      e.state = "failed";
      if (e.mesh) e.mesh.dispose();
      e.mesh = null;
    }
    // Gives back the graphics memory of models not drawn for a while (the animals of another day), and of the least
    // recently drawn ones when too many are kept, so moving from day to day never piles up memory.
    sweep(keep) {
      const live = [...this.models.values()].filter((e) => e.mesh && e !== keep);
      for (const e of live) if (this.tick - e.lastUse > IDLE) {
        e.mesh.dispose();
        e.mesh = null;
      }
      const still2 = live.filter((e) => e.mesh && this.tick - e.lastUse > ON_SHOW).sort((a, b) => a.lastUse - b.lastUse);
      while (still2.length >= LIVE) {
        const e = still2.shift();
        e.mesh.dispose();
        e.mesh = null;
      }
    }
    motionOf(ch, e) {
      let m = this.motions.get(ch);
      if (!m || m.e !== e) {
        m = new Motion(e);
        this.motions.set(ch, m);
      }
      return m;
    }
    // Draws the animal from its model into the scene. at: { x, y, lean, sx, sy } is the animal's place (the ground
    // point under it, in scene pixels) with the engine's lean and squash. Answers false, having drawn nothing, when
    // the model cannot be drawn: the caller then draws the flat puppet in the same frame.
    draw(ctx, ch, at) {
      const e = this.entry(ch);
      if (!e) return false;
      if (!ctx || !at || ![at.x, at.y, at.sx, at.sy].every((v) => typeof v === "number" && isFinite(v))) return false;
      if (ctx.canvas && !(ctx.canvas.width > 0 && ctx.canvas.height > 0)) return false;
      const g = e.geo, unit2 = lengthOf(ch, e.spec);
      let size;
      this.tick++;
      try {
        if (!(unit2 > 0) || !isFinite(unit2) || this.gl.isContextLost()) return false;
        if (!e.mesh || e.mesh.disposed) {
          this.sweep(e);
          e.mesh = new Mesh3D(this.canvas, e.model);
        } else if (this.tick % 240 === 0) this.sweep(e);
        const mesh = e.mesh;
        e.lastUse = this.tick;
        const yaw = yawOf(ch, e.model.meta.plan), R = turnOf(yaw), mid = (g.up - g.down) / 2;
        const zoom = ctx.getTransform ? Math.abs(ctx.getTransform().a) || 1 : 1;
        const need = g.span * unit2 * zoom * Math.max(Math.abs(at.sx), Math.abs(at.sy), 1), top = this.maxSize();
        size = Math.min(top, Math.max(this.canvas.width, SIZES.find((s2) => s2 >= need) || top));
        if (this.canvas.width !== size || this.canvas.height !== size) {
          this.canvas.width = size;
          this.canvas.height = size;
        }
        const center = [g.anchor[0] + R[1] * mid, g.anchor[1] + R[5] * mid, g.anchor[2] + R[9] * mid];
        const st2 = engineState(ch, unit2), moved = this.motionOf(ch, e).step(ch, st2, this.epoch);
        mesh.draw(moved.pose, { yaw, pitch: TILT, scale: 1 / g.span, center, breathe: moved.breathe, occlusion: st2.air ? 0 : void 0 });
        if (this.gl.isContextLost()) return false;
        if (!e.checked) {
          e.checked = true;
          if (!(mesh.coverage(4) > 0)) {
            this.retire(e);
            return false;
          }
        }
        e.errors = 0;
      } catch (err) {
        if (!(this.gl && this.gl.isContextLost && this.gl.isContextLost())) {
          if (++e.errors >= 3) this.retire(e);
          else if (e.mesh) {
            e.mesh.dispose();
            e.mesh = null;
          }
        }
        return false;
      }
      const s = size / g.span, h = g.up + g.down;
      ctx.save();
      try {
        ctx.translate(at.x, at.y);
        if (at.lean) ctx.rotate(at.lean);
        ctx.scale(at.sx, at.sy);
        ctx.drawImage(this.canvas, size / 2 - g.halfW * s, size / 2 - h / 2 * s, 2 * g.halfW * s, h * s, -g.halfW * unit2, -g.up * unit2, 2 * g.halfW * unit2, h * unit2);
      } catch (err) {
        this.retire(e);
        ctx.restore();
        return false;
      }
      ctx.restore();
      return true;
    }
    // Where the top of the model's skull is in the scene (pixels), following the pose and the camera: the place a
    // hat sits, and the top of the animal for name tags, taps and sleepy Zs. Null when the model is not in use.
    crown(ch, at) {
      const e = this.entry(ch);
      if (!e || !at) return null;
      try {
        const g = e.geo, unit2 = lengthOf(ch, e.spec), m = this.motions.get(ch);
        const pose = m && m.e === e && m.pose ? m.pose : solidPose(e.model, engineState(ch, unit2));
        let p = g.crown;
        if (g.head >= 0) {
          const mm = boneMatrices(e.model, pose);
          p = m4point(mm.subarray(g.head * 16, g.head * 16 + 16), g.crown);
        }
        const v = seen(turnOf(yawOf(ch, e.model.meta.plan)), p, g.anchor);
        const x = at.x + v[0] * unit2 * at.sx, y = at.y - v[1] * unit2 * at.sy;
        return isFinite(x) && isFinite(y) ? { x, y } : null;
      } catch (err) {
        return null;
      }
    }
    // For tests and for looking into a problem: is there WebGL, and how far each model has got.
    status() {
      const models = {};
      for (const [id, e] of this.models) models[id] = e.state;
      return { webgl: !this.dead && !!this.gl && !this.lost, models };
    }
  };
  var solid3d = new Solid3D();
  function whenModelsChange(fn) {
    solid3d.onChange = fn;
  }
  if (typeof window !== "undefined") window.__wf3d = () => solid3d.status();

  // js/data/rigs.js
  var RIGS = { "alala": { "cells": { "0": [0.109, 0.039, 0.887, 0.961], "3": [0.059, 0.043, 0.941, 0.961], "4": [0.039, 0.18, 0.961, 0.961], "5": [0.082, 0.039, 0.914, 0.957] }, "parts": { "body": [0, 302, 285, 209], "bodyShut": [287, 302, 285, 209], "leg": [0, 513, 137, 201], "legFar": [139, 513, 137, 201], "tail": [278, 513, 202, 148], "wing": [0, 0, 202, 300], "wingFar": [204, 0, 202, 300], "wingFold": [408, 0, 169, 292] }, "plan": "bird" }, "bat-flyingfox": { "cells": { "0": [0.211, 0.039, 0.789, 0.961], "3": [0.238, 0.039, 0.758, 0.961], "4": [0.043, 0.094, 0.961, 0.961], "5": [0.219, 0.039, 0.785, 0.961] }, "parts": { "body": [0, 302, 259, 201], "bodyShut": [261, 302, 259, 201], "extra": [0, 505, 263, 123], "leg": [265, 505, 55, 118], "wing": [140, 0, 184, 210], "wingFar": [326, 0, 184, 210], "wingFold": [0, 0, 138, 300] }, "plan": "bat" }, "bat-painted": { "cells": { "0": [0.215, 0.043, 0.781, 0.961], "3": [0.039, 0.195, 0.957, 0.957], "4": [0.039, 0.32, 0.961, 0.957], "5": [0.215, 0.039, 0.785, 0.961] }, "parts": { "body": [0, 302, 239, 211], "bodyShut": [241, 302, 239, 211], "extra": [0, 515, 229, 121], "leg": [482, 302, 74, 127], "wing": [0, 0, 206, 300], "wingFar": [208, 0, 206, 300], "wingFold": [416, 0, 97, 260] }, "plan": "bat" }, "bat-spectacled": { "cells": { "0": [0.238, 0.039, 0.754, 0.961], "3": [0.246, 0.039, 0.754, 0.961], "4": [0.039, 0.199, 0.961, 0.961], "5": [0.246, 0.039, 0.75, 0.957] }, "parts": { "body": [258, 302, 254, 210], "bodyShut": [0, 302, 256, 211], "extra": [0, 515, 198, 102], "leg": [514, 302, 87, 115], "wing": [129, 0, 229, 263], "wingFar": [360, 0, 229, 263], "wingFold": [0, 0, 127, 300] }, "plan": "bat" }, "bat-white": { "cells": { "0": [0.129, 0.043, 0.863, 0.961], "3": [0.141, 0.039, 0.859, 0.961], "4": [0.039, 0.266, 0.961, 0.961], "5": [0.137, 0.043, 0.867, 0.961] }, "parts": { "body": [266, 302, 266, 237], "bodyShut": [0, 302, 264, 238], "extra": [0, 542, 286, 147], "leg": [288, 542, 92, 109], "wing": [135, 0, 200, 249], "wingFar": [337, 0, 200, 249], "wingFold": [0, 0, 133, 300] }, "plan": "bat" }, "bluesided": { "cells": { "0": [0.043, 0.113, 0.961, 0.961], "3": [0.039, 0.258, 0.957, 0.961], "4": [0.039, 0.254, 0.961, 0.961], "5": [0.039, 0.461, 0.961, 0.961] }, "parts": { "arm": [0, 0, 154, 259], "armFar": [156, 0, 154, 259], "body": [0, 261, 297, 238], "bodyShut": [299, 261, 300, 237], "foot": [70, 501, 265, 170], "footFar": [337, 501, 265, 170], "shin": [601, 261, 68, 224], "shinFar": [0, 501, 68, 224], "thigh": [312, 0, 106, 240], "thighFar": [420, 0, 106, 240] }, "plan": "frog" }, "capy-guineapig": { "cells": { "0": [0.039, 0.352, 0.926, 0.961], "3": [0.039, 0.41, 0.957, 0.961], "4": [0.113, 0.043, 0.879, 0.961], "5": [0.043, 0.312, 0.961, 0.961] }, "parts": { "back": [234, 211, 132, 183], "backFar": [368, 211, 132, 183], "body": [0, 0, 300, 209], "extra": [0, 419, 113, 130], "front": [502, 211, 89, 169], "frontFar": [593, 211, 89, 169], "head": [302, 0, 232, 206], "headShut": [0, 211, 232, 206] }, "plan": "quad" }, "capy-mara": { "cells": { "0": [0.164, 0.043, 0.836, 0.961], "3": [0.039, 0.25, 0.953, 0.961], "4": [0.043, 0.246, 0.957, 0.961], "5": [0.039, 0.152, 0.957, 0.957] }, "parts": { "back": [375, 0, 110, 243], "backFar": [487, 0, 110, 243], "body": [74, 281, 300, 180], "extra": [376, 281, 115, 73], "front": [599, 0, 72, 242], "frontFar": [0, 281, 72, 242], "head": [0, 0, 186, 279], "headShut": [188, 0, 185, 279] }, "plan": "quad" }, "glass-balionotus": { "cells": { "0": [0.039, 0.176, 0.957, 0.957], "3": [0.043, 0.34, 0.961, 0.961], "4": [0.043, 0.07, 0.957, 0.961], "5": [0.039, 0.438, 0.957, 0.961] }, "parts": { "arm": [0, 0, 105, 262], "armFar": [107, 0, 105, 262], "body": [0, 264, 298, 257], "bodyShut": [214, 0, 298, 258], "foot": [80, 523, 300, 152], "footFar": [382, 523, 300, 152], "shin": [572, 264, 78, 202], "shinFar": [0, 523, 78, 202], "thigh": [300, 264, 134, 218], "thighFar": [436, 264, 134, 218] }, "plan": "frog" }, "glass-manduriacu": { "cells": { "0": [0.039, 0.164, 0.961, 0.961], "3": [0.039, 0.328, 0.961, 0.961], "4": [0.066, 0.039, 0.934, 0.961], "5": [0.043, 0.43, 0.961, 0.961] }, "parts": { "arm": [0, 280, 127, 261], "armFar": [129, 280, 127, 261], "body": [0, 0, 300, 278], "bodyShut": [302, 0, 299, 277], "foot": [79, 543, 236, 131], "footFar": [317, 543, 236, 131], "shin": [546, 280, 77, 226], "shinFar": [0, 543, 77, 226], "thigh": [258, 280, 142, 245], "thighFar": [402, 280, 142, 245] }, "plan": "frog" }, "glass-mashpi": { "cells": { "0": [0.039, 0.215, 0.961, 0.961], "3": [0.039, 0.383, 0.961, 0.961], "4": [0.039, 0.039, 0.961, 0.961], "5": [0.039, 0.492, 0.961, 0.957] }, "parts": { "arm": [0, 268, 97, 261], "armFar": [99, 268, 97, 261], "body": [0, 0, 300, 266], "bodyShut": [302, 0, 299, 266], "foot": [0, 531, 270, 148], "footFar": [272, 531, 270, 148], "shin": [462, 268, 70, 203], "shinFar": [534, 268, 70, 203], "thigh": [198, 268, 130, 219], "thighFar": [330, 268, 130, 219] }, "plan": "frog" }, "glass-nouns": { "cells": { "0": [0.043, 0.273, 0.961, 0.961], "3": [0.039, 0.281, 0.961, 0.961], "4": [0.039, 0.129, 0.961, 0.961], "5": [0.039, 0.52, 0.961, 0.961] }, "parts": { "arm": [0, 266, 124, 254], "armFar": [126, 266, 124, 254], "body": [0, 0, 300, 264], "bodyShut": [302, 0, 300, 264], "foot": [0, 522, 272, 132], "footFar": [274, 522, 272, 132], "shin": [530, 266, 83, 207], "shinFar": [615, 266, 83, 207], "thigh": [252, 266, 137, 240], "thighFar": [391, 266, 137, 240] }, "plan": "frog" }, "golden": { "cells": { "0": [0.055, 0.043, 0.941, 0.957], "3": [0.039, 0.199, 0.961, 0.957], "4": [0.039, 0.164, 0.961, 0.957], "5": [0.039, 0.254, 0.961, 0.961] }, "parts": { "arm": [0, 0, 104, 295], "armFar": [106, 0, 104, 295], "body": [0, 297, 299, 246], "bodyShut": [301, 297, 300, 246], "foot": [85, 545, 284, 152], "footFar": [371, 545, 284, 152], "shin": [603, 297, 83, 239], "shinFar": [0, 545, 83, 239], "thigh": [212, 0, 137, 253], "thighFar": [351, 0, 137, 253] }, "plan": "frog" }, "golfodulcean": { "cells": { "0": [0.039, 0.254, 0.961, 0.961], "3": [0.039, 0.336, 0.961, 0.957], "4": [0.043, 0.273, 0.961, 0.961], "5": [0.043, 0.477, 0.961, 0.961] }, "parts": { "arm": [0, 0, 101, 244], "armFar": [103, 0, 101, 244], "body": [0, 246, 300, 195], "bodyShut": [302, 246, 300, 195], "foot": [0, 443, 237, 118], "footFar": [239, 443, 237, 118], "shin": [460, 0, 73, 206], "shinFar": [535, 0, 73, 206], "thigh": [206, 0, 125, 226], "thighFar": [333, 0, 125, 226] }, "plan": "frog" }, "harlequin": { "cells": { "0": [0.098, 0.039, 0.902, 0.961], "3": [0.043, 0.238, 0.961, 0.961], "4": [0.039, 0.07, 0.961, 0.957], "5": [0.039, 0.363, 0.961, 0.961] }, "parts": { "arm": [0, 0, 119, 292], "armFar": [121, 0, 119, 292], "body": [242, 0, 300, 279], "bodyShut": [0, 294, 299, 277], "foot": [81, 573, 262, 157], "footFar": [345, 573, 262, 157], "shin": [597, 294, 79, 236], "shinFar": [0, 573, 79, 236], "thigh": [301, 294, 146, 255], "thighFar": [449, 294, 146, 255] }, "plan": "frog" }, "koala-joey": { "cells": { "0": [0.062, 0.039, 0.938, 0.961], "3": [0.09, 0.039, 0.906, 0.961], "4": [0.043, 0.211, 0.961, 0.957], "5": [0.113, 0.039, 0.887, 0.961] }, "parts": { "back": [272, 0, 168, 267], "backFar": [442, 0, 168, 267], "body": [0, 0, 270, 282], "extra": [302, 532, 156, 147], "front": [0, 284, 111, 246], "frontFar": [113, 284, 111, 246], "head": [226, 284, 299, 235], "headShut": [0, 532, 300, 234] }, "plan": "quad", "style": "joey" }, "koala-nsw": { "cells": { "0": [0.141, 0.043, 0.859, 0.957], "3": [0.098, 0.039, 0.895, 0.957], "4": [0.043, 0.152, 0.961, 0.961], "5": [0.137, 0.039, 0.863, 0.961] }, "parts": { "back": [0, 0, 148, 239], "backFar": [150, 0, 148, 239], "body": [0, 459, 275, 180], "extra": [277, 459, 161, 135], "front": [300, 0, 126, 237], "frontFar": [428, 0, 126, 237], "head": [0, 241, 300, 216], "headShut": [302, 241, 299, 216] }, "plan": "quad" }, "koala-qld": { "cells": { "0": [0.062, 0.039, 0.934, 0.961], "3": [0.07, 0.039, 0.926, 0.957], "4": [0.039, 0.238, 0.957, 0.961], "5": [0.141, 0.043, 0.863, 0.961] }, "parts": { "back": [0, 0, 162, 267], "backFar": [164, 0, 162, 267], "body": [0, 497, 269, 186], "extra": [271, 497, 209, 186], "front": [328, 0, 110, 251], "frontFar": [440, 0, 110, 251], "head": [302, 269, 300, 225], "headShut": [0, 269, 300, 226] }, "plan": "quad" }, "koala-vic": { "cells": { "0": [0.082, 0.039, 0.918, 0.961], "3": [0.137, 0.039, 0.859, 0.961], "4": [0.039, 0.203, 0.961, 0.961], "5": [0.148, 0.039, 0.848, 0.961] }, "parts": { "back": [0, 0, 174, 264], "backFar": [176, 0, 174, 264], "body": [0, 486, 280, 196], "extra": [282, 486, 150, 176], "front": [352, 0, 135, 253], "frontFar": [489, 0, 135, 253], "head": [302, 266, 295, 216], "headShut": [0, 266, 300, 218] }, "plan": "quad" }, "lemurleaf": { "cells": { "0": [0.043, 0.18, 0.957, 0.961], "3": [0.043, 0.277, 0.961, 0.957], "4": [0.117, 0.039, 0.879, 0.957], "5": [0.043, 0.469, 0.957, 0.961] }, "parts": { "arm": [0, 0, 105, 252], "armFar": [107, 0, 105, 252], "body": [0, 254, 291, 205], "bodyShut": [293, 254, 293, 205], "foot": [0, 461, 300, 165], "footFar": [302, 461, 300, 165], "shin": [309, 0, 46, 226], "shinFar": [452, 0, 46, 226], "thigh": [214, 0, 93, 226], "thighFar": [357, 0, 93, 226] }, "plan": "frog" }, "panda-chinese-red": { "cells": { "0": [0.156, 0.039, 0.84, 0.961], "3": [0.074, 0.125, 0.918, 0.961], "4": [0.219, 0.039, 0.781, 0.961], "5": [0.039, 0.41, 0.961, 0.961] }, "parts": { "back": [460, 0, 140, 208], "backFar": [0, 221, 140, 208], "body": [396, 221, 300, 180], "extra": [0, 431, 277, 164], "front": [142, 221, 125, 189], "frontFar": [269, 221, 125, 189], "head": [0, 0, 228, 219], "headShut": [230, 0, 228, 219] }, "plan": "quad", "tail": true }, "panda-giant": { "cells": { "0": [0.137, 0.039, 0.859, 0.961], "3": [0.156, 0.043, 0.84, 0.961], "4": [0.039, 0.074, 0.961, 0.961], "5": [0.051, 0.039, 0.949, 0.961] }, "parts": { "back": [0, 0, 197, 275], "backFar": [199, 0, 197, 275], "body": [157, 531, 300, 229], "extra": [398, 0, 159, 267], "front": [494, 277, 155, 248], "frontFar": [0, 531, 155, 248], "head": [0, 277, 245, 252], "headShut": [247, 277, 245, 252] }, "plan": "quad" }, "panda-qinling": { "cells": { "0": [0.254, 0.191, 0.91, 0.961], "3": [0.113, 0.039, 0.887, 0.961], "4": [0.164, 0.316, 0.895, 0.961], "5": [0.039, 0.234, 0.961, 0.961] }, "parts": { "back": [0, 507, 151, 231], "backFar": [153, 507, 151, 231], "body": [312, 0, 300, 254], "extra": [523, 264, 142, 239], "front": [0, 0, 154, 262], "frontFar": [156, 0, 154, 262], "head": [263, 264, 258, 240], "headShut": [0, 264, 261, 241] }, "plan": "quad" }, "panda-red": { "cells": { "0": [0.199, 0.043, 0.793, 0.961], "3": [0.066, 0.043, 0.93, 0.957], "4": [0.207, 0.039, 0.789, 0.961], "5": [0.039, 0.387, 0.957, 0.961] }, "parts": { "back": [0, 0, 140, 228], "backFar": [142, 0, 140, 228], "body": [0, 436, 296, 193], "extra": [298, 436, 300, 170], "front": [284, 0, 115, 222], "frontFar": [401, 0, 115, 222], "head": [0, 230, 226, 204], "headShut": [228, 230, 226, 204] }, "plan": "quad", "tail": true }, "sihek": { "cells": { "0": [0.039, 0.059, 0.961, 0.961], "3": [0.039, 0.137, 0.957, 0.961], "4": [0.074, 0.039, 0.922, 0.957], "5": [0.074, 0.043, 0.922, 0.961] }, "parts": { "body": [0, 302, 285, 229], "bodyShut": [287, 302, 285, 229], "leg": [574, 302, 104, 125], "legFar": [0, 533, 104, 125], "tail": [106, 533, 213, 103], "wing": [0, 0, 219, 300], "wingFar": [221, 0, 219, 300], "wingFold": [442, 0, 175, 271] }, "plan": "bird" }, "sloth-maned": { "cells": { "0": [0.039, 0.238, 0.957, 0.961], "3": [0.039, 0.133, 0.961, 0.961], "4": [0.039, 0.336, 0.961, 0.961], "5": [0.043, 0.113, 0.961, 0.961] }, "parts": { "back": [260, 0, 129, 248], "backFar": [391, 0, 129, 248], "body": [0, 503, 300, 217], "extra": [302, 503, 144, 169], "front": [0, 0, 128, 281], "frontFar": [130, 0, 128, 281], "head": [0, 283, 239, 218], "headShut": [241, 283, 240, 218] }, "plan": "quad", "style": "sloth" }, "sloth-pygmy": { "cells": { "0": [0.039, 0.102, 0.961, 0.961], "3": [0.043, 0.039, 0.961, 0.957], "4": [0.039, 0.371, 0.961, 0.961], "5": [0.039, 0.105, 0.961, 0.961] }, "parts": { "back": [220, 0, 133, 225], "backFar": [355, 0, 133, 225], "body": [0, 274, 300, 193], "extra": [226, 469, 170, 173], "front": [0, 0, 108, 272], "frontFar": [110, 0, 108, 272], "head": [302, 274, 222, 187], "headShut": [0, 469, 224, 186] }, "plan": "quad", "style": "sloth" }, "sloth-southern-maned": { "cells": { "0": [0.039, 0.078, 0.961, 0.957], "3": [0.09, 0.039, 0.91, 0.957], "4": [0.043, 0.395, 0.961, 0.961], "5": [0.074, 0.039, 0.926, 0.961] }, "parts": { "back": [302, 253, 117, 199], "backFar": [421, 253, 117, 199], "body": [0, 253, 300, 209], "extra": [540, 253, 126, 133], "front": [0, 0, 102, 251], "frontFar": [104, 0, 102, 251], "head": [208, 0, 220, 219], "headShut": [430, 0, 220, 219] }, "plan": "quad", "style": "sloth" }, "snake-kingcobra": { "cells": { "0": [0.082, 0.039, 0.914, 0.957], "3": [0.039, 0.496, 0.957, 0.961], "4": [0.133, 0.039, 0.859, 0.961], "5": [0.039, 0.359, 0.957, 0.957] }, "parts": { "extra": [0, 232, 236, 88], "head": [0, 0, 164, 230], "headShut": [166, 0, 164, 230], "headTongue": [332, 0, 186, 230], "strip": [238, 232, 300, 53], "tailTip": [0, 322, 251, 53] }, "plan": "snake" }, "snake-racer": { "cells": { "0": [0.039, 0.188, 0.957, 0.961], "3": [0.039, 0.516, 0.957, 0.957], "4": [0.039, 0.492, 0.961, 0.961], "5": [0.039, 0.406, 0.957, 0.961] }, "parts": { "extra": [0, 125, 283, 96], "head": [255, 0, 214, 121], "headShut": [471, 0, 210, 120], "headTongue": [0, 0, 253, 123], "strip": [0, 223, 300, 53], "tailTip": [285, 125, 262, 54] }, "plan": "snake" }, "snake-roundisland": { "cells": { "0": [0.051, 0.043, 0.949, 0.957], "3": [0.039, 0.512, 0.957, 0.961], "4": [0.277, 0.039, 0.723, 0.957], "5": [0.039, 0.355, 0.961, 0.957] }, "parts": { "extra": [0, 105, 267, 92], "head": [0, 0, 217, 103], "headShut": [219, 0, 217, 103], "headTongue": [438, 0, 238, 103], "strip": [269, 105, 300, 55], "tailTip": [0, 199, 259, 54] }, "plan": "snake" }, "snake-sfgarter": { "cells": { "0": [0.043, 0.113, 0.961, 0.957], "3": [0.039, 0.52, 0.961, 0.957], "4": [0.039, 0.66, 0.961, 0.961], "5": [0.043, 0.309, 0.961, 0.961] }, "parts": { "extra": [290, 126, 281, 101], "head": [0, 0, 262, 124], "headShut": [264, 0, 260, 124], "headTongue": [0, 126, 288, 124], "strip": [288, 252, 300, 76], "tailTip": [0, 252, 286, 77] }, "plan": "snake" } };

  // js/data/photos.js
  var PHOTOS = { "animals": ["alala", "bat-flyingfox", "bat-painted", "bat-spectacled", "bat-white", "bluesided", "capy-guineapig", "capy-mara", "glass-balionotus", "glass-manduriacu", "glass-mashpi", "glass-nouns", "golden", "golfodulcean", "harlequin", "koala-joey", "koala-nsw", "koala-qld", "koala-vic", "lemurleaf", "panda-chinese-red", "panda-giant", "panda-qinling", "panda-red", "sihek", "sloth-maned", "sloth-pygmy", "sloth-southern-maned", "snake-kingcobra", "snake-racer", "snake-roundisland", "snake-sfgarter"], "lands": ["antigua", "atlantic", "caribbean", "choco", "costarica", "escudo", "eucalypt", "golfodulce", "hawaii", "himalaya", "moleques", "palmyra", "panama", "patagonia", "qinling", "roundisland", "sfpeninsula", "sichuan", "thai", "wettropics"] };

  // js/data/photorigs.js
  var PHOTO_RIGS = { "alala": { "parts": { "body": [296, 302, 280, 206], "bodyShut": [0, 514, 283, 206], "leg": [0, 302, 146, 210], "legFar": [148, 302, 146, 210], "tail": [285, 514, 218, 158], "wing": [182, 0, 210, 299], "wingFar": [394, 0, 210, 299], "wingFold": [0, 0, 180, 300] }, "plan": "bird" }, "bat-flyingfox": { "parts": { "body": [0, 302, 253, 196], "bodyShut": [255, 302, 257, 195], "extra": [0, 500, 266, 139], "leg": [268, 500, 57, 126], "wing": [154, 0, 194, 218], "wingFar": [350, 0, 194, 218], "wingFold": [0, 0, 152, 300] }, "plan": "bat" }, "bat-painted": { "parts": { "body": [0, 302, 251, 223], "bodyShut": [253, 302, 249, 223], "extra": [0, 527, 237, 137], "leg": [504, 302, 83, 142], "wing": [0, 0, 213, 300], "wingFar": [215, 0, 213, 300], "wingFold": [430, 0, 102, 260] }, "plan": "bat" }, "bat-spectacled": { "parts": { "body": [280, 302, 277, 219], "bodyShut": [0, 302, 278, 220], "extra": [0, 524, 204, 125], "leg": [559, 302, 86, 127], "wing": [131, 0, 237, 257], "wingFar": [370, 0, 237, 257], "wingFold": [0, 0, 129, 300] }, "plan": "bat" }, "bat-white": { "parts": { "body": [0, 302, 267, 227], "bodyShut": [269, 302, 267, 227], "extra": [0, 531, 296, 160], "leg": [298, 531, 100, 127], "wing": [134, 0, 237, 249], "wingFar": [373, 0, 237, 249], "wingFold": [0, 0, 132, 300] }, "plan": "bat" }, "bluesided": { "parts": { "arm": [0, 0, 150, 255], "armFar": [152, 0, 150, 255], "body": [304, 0, 300, 235], "bodyShut": [234, 257, 297, 232], "foot": [0, 494, 264, 166], "footFar": [266, 494, 264, 166], "shin": [533, 257, 78, 226], "shinFar": [613, 257, 78, 226], "thigh": [0, 257, 115, 235], "thighFar": [117, 257, 115, 235] }, "plan": "frog" }, "capy-guineapig": { "parts": { "back": [302, 216, 142, 208], "backFar": [446, 216, 142, 208], "body": [0, 216, 300, 210], "extra": [236, 428, 137, 146], "front": [0, 428, 116, 193], "frontFar": [118, 428, 116, 193], "head": [0, 0, 229, 214], "headShut": [231, 0, 231, 214] }, "plan": "quad" }, "capy-mara": { "parts": { "back": [0, 0, 130, 251], "backFar": [132, 0, 130, 251], "body": [215, 253, 300, 181], "extra": [517, 253, 124, 80], "front": [264, 0, 90, 249], "frontFar": [356, 0, 90, 249], "head": [448, 0, 213, 236], "headShut": [0, 253, 213, 236] }, "plan": "quad" }, "glass-balionotus": { "parts": { "arm": [0, 0, 106, 251], "armFar": [108, 0, 106, 251], "body": [216, 0, 300, 244], "bodyShut": [0, 253, 300, 243], "foot": [81, 498, 284, 147], "footFar": [367, 498, 284, 147], "shin": [570, 253, 79, 191], "shinFar": [0, 498, 79, 191], "thigh": [302, 253, 132, 206], "thighFar": [436, 253, 132, 206] }, "plan": "frog" }, "glass-manduriacu": { "parts": { "arm": [0, 275, 128, 261], "armFar": [130, 275, 128, 261], "body": [0, 0, 299, 273], "bodyShut": [301, 0, 300, 273], "foot": [80, 538, 234, 130], "footFar": [316, 538, 234, 130], "shin": [548, 275, 78, 227], "shinFar": [0, 538, 78, 227], "thigh": [260, 275, 142, 243], "thighFar": [404, 275, 142, 243] }, "plan": "frog" }, "glass-mashpi": { "parts": { "arm": [0, 269, 103, 262], "armFar": [105, 269, 103, 262], "body": [0, 0, 295, 267], "bodyShut": [297, 0, 300, 266], "foot": [0, 533, 270, 145], "footFar": [272, 533, 270, 145], "shin": [470, 269, 71, 209], "shinFar": [543, 269, 71, 209], "thigh": [210, 269, 128, 222], "thighFar": [340, 269, 128, 222] }, "plan": "frog" }, "glass-nouns": { "parts": { "arm": [0, 251, 114, 241], "armFar": [116, 251, 114, 241], "body": [0, 0, 300, 249], "bodyShut": [302, 0, 299, 247], "foot": [0, 494, 259, 133], "footFar": [261, 494, 259, 133], "shin": [504, 251, 80, 198], "shinFar": [586, 251, 80, 198], "thigh": [232, 251, 134, 230], "thighFar": [368, 251, 134, 230] }, "plan": "frog" }, "golden": { "parts": { "arm": [0, 0, 104, 286], "armFar": [106, 0, 104, 286], "body": [0, 288, 300, 236], "bodyShut": [302, 288, 298, 236], "foot": [82, 526, 271, 148], "footFar": [355, 526, 271, 148], "shin": [602, 288, 80, 231], "shinFar": [0, 526, 80, 231], "thigh": [212, 0, 139, 244], "thighFar": [353, 0, 139, 244] }, "plan": "frog" }, "golfodulcean": { "parts": { "arm": [0, 0, 100, 251], "armFar": [102, 0, 100, 251], "body": [0, 253, 299, 197], "bodyShut": [301, 253, 300, 197], "foot": [0, 452, 249, 121], "footFar": [251, 452, 249, 121], "shin": [460, 0, 81, 211], "shinFar": [543, 0, 81, 211], "thigh": [204, 0, 126, 230], "thighFar": [332, 0, 126, 230] }, "plan": "frog" }, "harlequin": { "parts": { "arm": [0, 0, 124, 299], "armFar": [126, 0, 124, 299], "body": [252, 0, 300, 288], "bodyShut": [0, 301, 299, 285], "foot": [85, 588, 271, 173], "footFar": [358, 588, 271, 173], "shin": [607, 301, 83, 243], "shinFar": [0, 588, 83, 243], "thigh": [301, 301, 151, 265], "thighFar": [454, 301, 151, 265] }, "plan": "frog" }, "koala-joey": { "parts": { "back": [274, 0, 182, 286], "backFar": [458, 0, 182, 286], "body": [0, 0, 272, 286], "extra": [302, 561, 175, 167], "front": [0, 288, 128, 271], "frontFar": [130, 288, 128, 271], "head": [260, 288, 299, 247], "headShut": [0, 561, 300, 245] }, "plan": "quad", "style": "joey" }, "koala-nsw": { "parts": { "back": [0, 0, 153, 241], "backFar": [155, 0, 153, 241], "body": [0, 469, 263, 176], "extra": [265, 469, 165, 141], "front": [310, 0, 135, 236], "frontFar": [447, 0, 135, 236], "head": [0, 243, 300, 224], "headShut": [302, 243, 299, 223] }, "plan": "quad" }, "koala-qld": { "parts": { "back": [0, 0, 186, 284], "backFar": [188, 0, 186, 284], "body": [0, 530, 291, 203], "extra": [293, 530, 227, 188], "front": [376, 0, 135, 268], "frontFar": [513, 0, 135, 268], "head": [0, 286, 299, 242], "headShut": [301, 286, 300, 241] }, "plan": "quad" }, "koala-vic": { "parts": { "back": [0, 0, 201, 295], "backFar": [203, 0, 201, 295], "body": [299, 576, 284, 195], "extra": [0, 809, 175, 186], "front": [406, 0, 151, 277], "frontFar": [0, 297, 151, 277], "head": [153, 297, 300, 232], "headShut": [0, 576, 297, 231] }, "plan": "quad" }, "lemurleaf": { "parts": { "arm": [0, 0, 102, 254], "armFar": [104, 0, 102, 254], "body": [0, 256, 288, 194], "bodyShut": [290, 256, 288, 194], "foot": [0, 452, 300, 161], "footFar": [302, 452, 300, 161], "shin": [309, 0, 50, 229], "shinFar": [462, 0, 50, 229], "thigh": [208, 0, 99, 229], "thighFar": [361, 0, 99, 229] }, "plan": "frog" }, "panda-chinese-red": { "parts": { "back": [475, 0, 162, 221], "backFar": [0, 227, 162, 221], "body": [0, 450, 300, 179], "extra": [302, 450, 280, 172], "front": [164, 227, 139, 207], "frontFar": [305, 227, 139, 207], "head": [0, 0, 233, 225], "headShut": [235, 0, 238, 223] }, "plan": "quad", "tail": true }, "panda-giant": { "parts": { "back": [0, 0, 229, 274], "backFar": [231, 0, 229, 274], "body": [169, 535, 300, 229], "extra": [462, 0, 172, 268], "front": [510, 276, 167, 253], "frontFar": [0, 535, 167, 253], "head": [0, 276, 253, 257], "headShut": [255, 276, 253, 256] }, "plan": "quad" }, "panda-qinling": { "parts": { "back": [263, 531, 171, 242], "backFar": [436, 531, 171, 242], "body": [350, 0, 300, 260], "extra": [0, 279, 178, 250], "front": [0, 0, 173, 277], "frontFar": [175, 0, 173, 277], "head": [180, 279, 260, 244], "headShut": [0, 531, 261, 244] }, "plan": "quad" }, "panda-red": { "parts": { "back": [0, 0, 149, 233], "backFar": [151, 0, 149, 233], "body": [0, 440, 297, 195], "extra": [299, 440, 300, 174], "front": [302, 0, 125, 229], "frontFar": [429, 0, 125, 229], "head": [0, 235, 232, 203], "headShut": [234, 235, 229, 203] }, "plan": "quad", "tail": true }, "sihek": { "parts": { "body": [0, 302, 280, 227], "bodyShut": [282, 302, 281, 227], "leg": [565, 302, 110, 128], "legFar": [0, 531, 110, 128], "tail": [112, 531, 214, 102], "wing": [0, 0, 218, 300], "wingFar": [220, 0, 218, 300], "wingFold": [440, 0, 174, 275] }, "plan": "bird" }, "sloth-maned": { "parts": { "back": [292, 0, 144, 254], "backFar": [438, 0, 144, 254], "body": [0, 532, 300, 230], "extra": [302, 532, 154, 175], "front": [0, 0, 144, 292], "frontFar": [146, 0, 144, 292], "head": [0, 294, 256, 236], "headShut": [258, 294, 257, 234] }, "plan": "quad", "style": "sloth" }, "sloth-pygmy": { "parts": { "back": [252, 0, 147, 237], "backFar": [401, 0, 147, 237], "body": [0, 292, 300, 203], "extra": [222, 497, 168, 177], "front": [0, 0, 124, 290], "frontFar": [126, 0, 124, 290], "head": [302, 292, 221, 192], "headShut": [0, 497, 220, 191] }, "plan": "quad", "style": "sloth" }, "sloth-southern-maned": { "parts": { "back": [256, 0, 145, 226], "backFar": [403, 0, 145, 226], "body": [0, 502, 300, 219], "extra": [302, 502, 152, 153], "front": [0, 0, 126, 277], "frontFar": [128, 0, 126, 277], "head": [0, 279, 234, 221], "headShut": [236, 279, 234, 221] }, "plan": "quad", "style": "sloth" }, "snake-kingcobra": { "parts": { "extra": [0, 232, 232, 88], "head": [197, 0, 165, 229], "headShut": [364, 0, 165, 229], "headTongue": [0, 0, 195, 230], "strip": [0, 322, 300, 55], "tailTip": [234, 232, 252, 57] }, "plan": "snake" }, "snake-racer": { "parts": { "extra": [0, 119, 279, 90], "head": [0, 0, 212, 117], "headShut": [214, 0, 210, 117], "headTongue": [426, 0, 247, 117], "strip": [281, 119, 300, 49], "tailTip": [0, 211, 262, 49] }, "plan": "snake" }, "snake-roundisland": { "parts": { "extra": [0, 106, 268, 92], "head": [0, 0, 217, 104], "headShut": [219, 0, 217, 104], "headTongue": [438, 0, 244, 104], "strip": [270, 106, 300, 55], "tailTip": [0, 200, 259, 52] }, "plan": "snake" }, "snake-sfgarter": { "parts": { "extra": [264, 126, 282, 100], "head": [0, 0, 263, 124], "headShut": [0, 126, 262, 122], "headTongue": [265, 0, 295, 124], "strip": [0, 250, 300, 78], "tailTip": [302, 250, 285, 78] }, "plan": "snake" } };

  // js/data/doing.js
  var DOING = {
    "glass-manduriacu": { eat: "snapping up a tiny insect", special: "puffing its throat to call", sleep: "sleeping, tucked down flat" },
    "glass-balionotus": { eat: "catching a tiny bug to eat", special: "calling with a puffed-up throat", sleep: "fast asleep, eyes shut" },
    "glass-nouns": { eat: "gulping down a little insect", special: "puffing its throat, stretching a leg", sleep: "having a nap, tucked in tight" },
    "glass-mashpi": { eat: "snapping up a small bug", special: "calling, then stretching a leg", sleep: "sleeping, flat and still" },
    "sloth-pygmy": { eat: "chewing leaves, very slowly", special: "sitting up for a slow look around", sleep: "curled up for a long nap" },
    "sloth-maned": { eat: "munching young leaves, slowly", special: "having a slow look around", sleep: "sleeping, curled up small" },
    "sloth-southern-maned": { eat: "chewing soft forest leaves", special: "sitting up and looking about", sleep: "fast asleep, curled up" },
    "koala-nsw": { eat: "munching eucalyptus leaves", special: "sitting up to look around", sleep: "having a long, sleepy nap" },
    "koala-qld": { eat: "chewing eucalyptus leaves", special: "sitting and looking about", sleep: "fast asleep. Koalas nap a lot" },
    "koala-vic": { eat: "eating eucalyptus leaves", special: "sitting up for a good look", sleep: "snoozing the day away" },
    "koala-joey": { eat: "munching leaves with her joey", special: "looking around with her joey", sleep: "napping, her joey close by" },
    "panda-giant": { eat: "sitting up to munch bamboo", special: "sitting and looking all around", sleep: "snoozing after all that bamboo" },
    "panda-qinling": { eat: "holding bamboo and munching", special: "sitting up to look about", sleep: "having a big, sleepy nap" },
    "panda-red": { eat: "nibbling bamboo leaves", special: "sitting up, tail swishing", sleep: "curled up, fast asleep" },
    "panda-chinese-red": { eat: "munching bamboo leaves", special: "swishing its long, stripy tail", sleep: "sleeping, curled up snug" },
    "capy-mara": { eat: "nibbling the grass", special: "sitting up to keep watch", sleep: "resting with its legs tucked in" },
    "capy-guineapig": { eat: "nibbling a blade of grass", special: "sitting up to sniff the air", sleep: "having a quiet rest" },
    "bat-white": { eat: "nibbling a small fig", special: "stretching out its wings", sleep: "asleep, wrapped in its wings" },
    "bat-flyingfox": { eat: "licking sweet nectar from flowers", special: "stretching its big wings wide", sleep: "asleep upside down, wings folded" },
    "bat-painted": { eat: "munching a tiny moth", special: "opening its orange and black wings", sleep: "asleep, hanging by its feet" },
    "bat-spectacled": { eat: "eating a rainforest fruit", special: "stretching and swaying", sleep: "asleep, hanging upside down" },
    "snake-kingcobra": { eat: "tasting the air with its tongue", special: "rising up tall and swaying", sleep: "asleep in a neat coil" },
    "snake-racer": { eat: "flicking its tongue to smell", special: "lifting its head for a look", sleep: "coiled up, fast asleep" },
    "snake-roundisland": { eat: "smelling the air with its tongue", special: "reaching up and swaying gently", sleep: "sleeping in a tidy coil" },
    "snake-sfgarter": { eat: "tasting the air, tongue flicking", special: "lifting its head up high", sleep: "curled in a coil, asleep" },
    "golden": { eat: "catching a tiny insect", special: "waving a foot to signal to frogs", sleep: "sleeping, tucked down low" },
    "harlequin": { eat: "snapping up a little bug", special: "puffing its throat and stretching", sleep: "fast asleep, tucked in" },
    "lemurleaf": { eat: "catching an insect, slow and sure", special: "stretching a long, thin leg", sleep: "asleep, legs pulled in tight" },
    "bluesided": { eat: "gulping down a tiny insect", special: "stretching, then a little hop", sleep: "sleeping, blue sides tucked away" },
    "golfodulcean": { eat: "snapping up tiny insects", special: "calling with a puffed-up throat", sleep: "having a nap, eyes shut" },
    "sihek": { eat: "tapping its catch on the perch", special: "stretching its wings, bobbing its head", sleep: "asleep, feathers fluffed up" },
    "alala": { eat: "pecking up small berries", special: "stretching its wings, flicking its tail", sleep: "asleep, all fluffed up" }
  };

  // js/doing-captions.js
  var DOING_STATES = ["eat", "special", "sleep"];
  var DOING_GAP = 6;
  var DOING_AFTER_SPOT = 4;
  function doingCaption(id, state2) {
    const d = state2 && DOING[id];
    return d && DOING_STATES.includes(state2) && d[state2] || "";
  }
  function doingLine(name, caption) {
    if (!caption) return "";
    return `${name}: ${caption}${/[.!?]$/.test(caption) ? "" : "."}`;
  }
  var LINE_STYLE = "display:none;font-style:normal;font-size:.625rem;font-weight:500;max-width:9.5rem;margin:1px auto 0;white-space:normal";
  var doingTagHtml = () => `<em class="doing" style="${LINE_STYLE}"></em>`;
  function liveLine() {
    let el = document.getElementById("doingLive");
    if (el) return el;
    const by = document.getElementById("spotsLive");
    if (!by || !by.parentNode) return null;
    el = document.createElement("p");
    el.id = "doingLive";
    el.className = by.className;
    el.setAttribute("aria-live", "polite");
    el.style.cssText = "position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap";
    by.parentNode.insertBefore(el, by.nextSibling);
    return el;
  }
  function noteDoing(sc2, i, state2, name) {
    const e = sc2.els[i], m = sc2.members[i];
    if (!e || !m) return false;
    const text = doingCaption(m.id, state2);
    const line = e.tag && e.tag.querySelector(".doing");
    let changed = false;
    if (line && line.textContent !== text) {
      line.textContent = text;
      line.style.display = text ? "block" : "none";
      changed = true;
      if (sc2.tagSizes && sc2.tagSizes[i]) sc2.tagSizes[i] = [e.tag.offsetWidth, e.tag.offsetHeight];
    }
    const said = sc2.doingSaid || (sc2.doingSaid = {});
    if (said[m.id] !== (state2 || null)) {
      said[m.id] = state2 || null;
      const t = sc2.t || 0, quietSpot = sc2.cmd && t - sc2.cmd.at < DOING_AFTER_SPOT, tooSoon = sc2.doingSaidAt != null && t - sc2.doingSaidAt < DOING_GAP && t >= sc2.doingSaidAt;
      if (text && m.index === 0 && !quietSpot && !tooSoon) {
        const live = liveLine();
        if (live) {
          live.textContent = doingLine(name || m.s.common, text);
          sc2.doingSaidAt = t;
          sc2.doingSaidFor = m.id;
        }
      } else if (!text && sc2.doingSaidFor === m.id) {
        const live = liveLine();
        if (live) live.textContent = "";
        sc2.doingSaidFor = null;
      }
    }
    return changed;
  }

  // js/follow-finger.js
  var clamp8 = (v, a, b) => Math.max(a, Math.min(b, v));
  var FOLLOW_LINE = "The animals are following you.";
  var FOLLOW_START = 16;
  var FOLLOW_GIVE_UP = 10;
  var st = { active: false, x: null, sends: 0, drags: 0 };
  var followInfo = () => ({ ...st });
  function dragKind(dx, dy) {
    const ax = Math.abs(dx), ay = Math.abs(dy);
    if (ay > FOLLOW_GIVE_UP && ay >= ax) return "scroll";
    if (ax >= FOLLOW_START && ax > ay * 2) return "follow";
    return "wait";
  }
  function paradeTo(world, x) {
    world.poi = { x, t: world.time };
    const order = [...world.chars].sort((a, b) => Math.abs(a.x - x) - Math.abs(b.x - x) || a.slot - b.slot);
    order.forEach((c, rank) => {
      const off = c.spacing * c.slot, tx = clamp8(x, c.low, c.high) + off, p = c.plan;
      if (p && p.follow) {
        p.x = tx;
        if (p.started) {
          p.back = false;
          p.foot = null;
          p.side = 0;
        }
      } else {
        if (c.state === "sleep") c.setState("rest");
        c.pose = null;
        c.goTo(tx, "rest", Math.min(0.9, 0.16 * rank));
        c.plan.follow = true;
      }
      if (c.flyer && c.airborne) c.trip = Math.max(c.trip || 1, Math.abs(tx - c.x));
    });
  }
  function wireFollow({ now, still: still2, redraw, say }) {
    if (typeof window === "undefined" || typeof document === "undefined") return;
    let drag = null, swallow = false, swallowTimer = 0;
    const layer = document.getElementById("spots");
    if (layer) layer.style.touchAction = "pan-y";
    const send = (clientX) => {
      const sc2 = now();
      if (!sc2 || !sc2.canvas || !sc2.layout || still2()) return;
      const box = sc2.canvas.getBoundingClientRect(), px = clamp8(clientX - box.left, 0, sc2.layout.W);
      paradeTo(sc2.world, px);
      st.x = px / sc2.layout.W;
      st.sends++;
      drag.sentX = clientX;
      redraw();
    };
    const end = () => {
      drag = null;
      st.active = false;
    };
    document.addEventListener("pointerdown", (e) => {
      const t = e.target;
      if (!e.isPrimary || e.pointerType === "mouse" && e.button !== 0 || !(t && t.closest && t.closest("#spots .spot"))) {
        end();
        return;
      }
      drag = { id: e.pointerId, x0: e.clientX, y0: e.clientY, on: false, sentX: e.clientX };
      st.active = false;
    }, true);
    window.addEventListener("pointermove", (e) => {
      if (!drag || e.pointerId !== drag.id) return;
      if (!drag.on) {
        if (still2() || !now()) {
          end();
          return;
        }
        const kind = dragKind(e.clientX - drag.x0, e.clientY - drag.y0);
        if (kind === "scroll") {
          end();
          return;
        }
        if (kind !== "follow") return;
        drag.on = true;
        st.active = true;
        st.drags++;
        say(FOLLOW_LINE);
        send(e.clientX);
        return;
      }
      if (still2()) {
        end();
        return;
      }
      const sc2 = now(), stepPx = Math.max(10, (sc2 && sc2.layout && sc2.layout.W || 400) * 0.03);
      if (Math.abs(e.clientX - drag.sentX) >= stepPx) send(e.clientX);
    }, true);
    window.addEventListener("pointerup", (e) => {
      if (!drag || e.pointerId !== drag.id) return;
      const was = drag.on;
      if (was) {
        if (!still2() && e.clientX !== drag.sentX) send(e.clientX);
        e.stopPropagation();
        swallow = true;
        clearTimeout(swallowTimer);
        swallowTimer = setTimeout(() => {
          swallow = false;
        }, 350);
      }
      end();
    }, true);
    window.addEventListener("pointercancel", (e) => {
      if (drag && e.pointerId === drag.id) end();
    }, true);
    window.addEventListener("click", (e) => {
      if (!swallow) return;
      swallow = false;
      clearTimeout(swallowTimer);
      e.stopImmediatePropagation();
      e.preventDefault();
    }, true);
  }

  // js/album.js
  var ALBUM_KEY = "wf-album";
  function cleanSpots(saved) {
    const src = saved && typeof saved === "object" && saved.spots && typeof saved.spots === "object" ? saved.spots : {}, out = {};
    for (const l of LANDSCAPES) {
      const a = Array.isArray(src[l.id]) ? [...new Set(src[l.id].filter((n) => Number.isInteger(n) && n >= 0 && n < 4))].sort() : [];
      if (a.length) out[l.id] = a;
    }
    return out;
  }
  var spots = null;
  function albumSpots() {
    if (!spots) spots = cleanSpots(store.get(ALBUM_KEY, null));
    return spots;
  }
  function noteSpot(landId, n) {
    if (S.demo || S.embedded || !LANDSCAPES.some((l) => l.id === landId) || !(Number.isInteger(n) && n >= 0 && n < 4)) return false;
    const all = albumSpots(), had = all[landId] || [];
    if (had.includes(n)) return false;
    all[landId] = [...had, n].sort();
    store.set(ALBUM_KEY, { spots: all });
    return true;
  }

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
  var clamp9 = (v, a, b) => Math.max(a, Math.min(b, v));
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
        if (high < low) low = high = clamp9((low + high) / 2, m, Math.max(m, 1 - m - span));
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
  wireFollow({ now: () => sc, still: () => still(), redraw: () => draw(true), say: (text) => toast(text) });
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
    noteSpot(sc.land.id, n);
    if (seekTap(sc, n, firstTime, still() || gentle(), (line2) => {
      toast(line2);
      renderSpotsLine(null, line2);
      draw(true);
    })) return;
    const then = n === 3 && sc.mood === "clearNight" ? "sleep" : SPOT_ACTIONS[n];
    sc.cmd = { spot: n, x: spot.x, at: sc.t, instant: still() };
    const box = clientX != null && sc.canvas ? sc.canvas.getBoundingClientRect() : null;
    const px = box ? clamp9(clientX - box.left, 0, sc.layout.W) : spot.x * sc.layout.W;
    sc.cmd.x = px / sc.layout.W;
    const quiet = still() || gentle(), all = isLastSpot(firstTime, sc.found), trick = celebrationTrick(all, quiet, then, quiet ? null : spotTrick(spot.name));
    sc.world.sendAll(px, gentle() && then === "hop" ? "rest" : then, still(), trick);
    if (still()) sc.world.settle();
    const line = then === "sleep" ? "Shh. The animals settle down for a nap." : trick ? TRICK_LINES[trick] : `The animals are by ${String(spot.name).replace(/^(a|an) /i, "the ")}.`;
    const said = celebrationLine(all, trick, line);
    toast(said);
    renderSpotsLine(firstTime ? spot.name : null, said);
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
    const key = sc && sc.args.tagsAbove ? document.getElementById("tags") : null;
    if (key) {
      el.style.top = 4 + (sc.args.topPad || 0) + "px";
      key.style.transition = "opacity .35s";
      key.style.opacity = "0";
    }
    el.textContent = text;
    el.style.opacity = "1";
    clearTimeout(toast.timer);
    toast.timer = setTimeout(() => {
      el.style.opacity = "0";
      const k = document.getElementById("tags");
      if (k) k.style.opacity = "";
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
    const scale = clamp9(W / 430, 0.68, 1.5), picH = W / 1.5, picTop = fromTop ? 0 : H - picH;
    const floor = H - (bottomPad != null ? bottomPad : wide ? 6 : 30);
    const yFar = picTop + picH * 0.74;
    const yNear = Math.max(yFar + 30, Math.min(picTop + picH * 0.9, floor - TAG_ROOM));
    return { W, H, scale, picH, picTop, yFar, yNear, wide, floor };
  }
  function setScene(args) {
    const { day, land, list, mood, night: isNight, W, H, wide, fromTop, bottomPad } = args;
    if (!(W > 0) || !(H > 0)) return sc;
    const key = `${day}:${land.id}`, set = artStyle(S.art).set || "";
    const prev = sc;
    let fresh = false;
    try {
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
          world: new World({
            seed: day,
            base: SPRITES,
            rigs: RIGS,
            photos: set === "photo" ? new Set(PHOTOS.animals) : null,
            lifeRigs: set === "photo" ? { ...PHOTO_RIGS } : null,
            solid: set === "photo" ? solid3d : null
          })
        };
        fresh = true;
      }
      sc.args = args;
      sc.mood = mood;
      sc.night = !!isNight;
      sc.layout = layoutFor(W, H, wide, { fromTop, bottomPad });
      sc.world.setMood(mood);
      sc.world.hush = () => still() || gentle();
      sc.world.quiet = gentle();
      voiceScene(sc.world, { off: () => S.sounds === false, rate: S.speed });
      sc.world.setCast(sc.members, { W: sc.layout.W, ground: groundAt, sizeOf, roost: roostNow() });
      if (fresh || still()) sc.world.settle();
      build();
      draw(true);
      return sc;
    } catch (err) {
      if (fresh) {
        sc = prev;
        try {
          if (sc) {
            build();
            draw(true);
          } else clearStage();
        } catch (again) {
          sc = null;
          clearStage();
        }
      }
      throw err;
    }
  }
  function clearStage() {
    for (const id of ["spots", "animals", "tags"]) {
      const el = document.getElementById(id);
      if (el) el.innerHTML = "";
    }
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
    document.getElementById("spots").innerHTML = land.spots.map((s, n2) => {
      const w = L.W / 4, left = clamp9(s.x * L.W - w / 2, 0, L.W - w);
      return `<button type="button" class="spot" data-spot="${n2}" style="left:${left.toFixed(1)}px;top:${top.toFixed(1)}px;width:${w.toFixed(1)}px;height:${Math.max(44, bottom - top).toFixed(1)}px"><span class="spotname">${esc(spotLabel(s.name))}</span></button>`;
    }).join("");
    const words = RESTING_WORDS[restCell(sc.mood)];
    let dpr = Math.min(3, window.devicePixelRatio || 1);
    if (dpr > 2 && L.W * L.H * dpr * dpr > 32e5) dpr = Math.max(2, Math.sqrt(32e5 / (L.W * L.H)));
    document.getElementById("animals").innerHTML = `<canvas id="critterCanvas" aria-hidden="true" width="${Math.round(L.W * dpr)}" height="${Math.round(L.H * dpr)}" style="width:${L.W}px;height:${L.H}px"></canvas>` + sc.members.map((a) => {
      const w = sc.set === "photo" && PHOTOS.animals.includes(a.id) ? RESTING_WORDS[0] : words;
      return `<button type="button" class="critter" data-id="${a.id}" data-kind="${esc(a.kind)}" data-wx="${sc.mood}" aria-haspopup="dialog" aria-label="${esc(a.s.common)}, ${esc(w)}. Learn more"></button>`;
    }).join("");
    sc.canvas = document.getElementById("critterCanvas");
    sc.dpr = dpr;
    sc.ctx = null;
    if (sc.mood === "foggy") sc.canvas.style.opacity = "0.86";
    applyArtStyle(S.art, { night: sc.night });
    const legend = !!sc.args.tagsAbove, n = sc.members.length || 1, base = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/";
    const keyW = legend ? Math.floor((L.W - 12 - 6 * (n - 1)) / n) : 0;
    document.getElementById("tags").classList.toggle("key", legend);
    sc.keyOrder = null;
    document.getElementById("tags").innerHTML = sc.members.map((a) => `<div class="tag" data-card="${a.id}"${legend ? ` style="max-width:${keyW}px"` : ""}>${legend && n > 1 ? `<span class="tagpic" style="background-image:url(${base}${a.id}.webp);background-position:${cellPos(restCell(sc.mood))}"></span><span class="tagwords">` : ""}<b>${esc(shortName(a.s.common))}</b><i>${esc(a.s.latin)}</i>${doingTagHtml()}${legend && n > 1 ? "</span>" : ""}</div>`).join("");
    sc.els = sc.members.map((a) => {
      const el = document.querySelector(`#animals .critter[data-id="${a.id}"]`);
      el.addEventListener("pointerdown", () => {
        if (!still()) sc.world.poke(a.id, !gentle());
        voiceTap(sc.world, a.id, { still: still(), gentle: gentle() });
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
    if (still() || gentle()) seekEnd(sc.world);
    const L = sc.layout, ctx = sc.ctx || (sc.ctx = sc.canvas.getContext("2d")), info = sc.world.info();
    if (ctx) {
      ctx.setTransform(sc.dpr, 0, 0, sc.dpr, 0, 0);
      ctx.clearRect(0, 0, L.W, L.H);
      ctx.globalAlpha = 1;
      sc.world.draw(ctx);
      ctx.globalAlpha = 1;
      sc.glow = thunderShow(ctx, sc, L, still() || gentle(), toast);
    }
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
      if (e.last.hid !== f.hidden) {
        seekVeil(e.el, e.tag, f.hidden);
        e.last.hid = f.hidden;
      }
      if (e.last.doing !== f.doing) {
        e.last.doing = f.doing;
        if (noteDoing(sc, i, f.doing, shortName(sc.members[i].s.common))) moved = true;
      }
    });
    sc.info = info;
    if (moved && sc.tagSizes) placeTags();
  }
  whenPicturesChange(() => {
    if (sc) {
      const bad = sc.world.photos ? sc.world.chars.filter((c) => c.photo && c.sheet.failed || c.life && c.partsPic.failed) : [];
      if (bad.length) {
        for (const c of bad) {
          if (c.life) delete sc.world.lifeRigs[c.id];
          else sc.world.photos.delete(c.id);
        }
        sc.world.setCast(sc.members, { W: sc.layout.W, ground: groundAt, sizeOf, roost: roostNow() });
        if (still()) sc.world.settle();
      }
    }
    draw(true);
  });
  whenModelsChange(() => draw(true));
  function placeKey() {
    const L = sc.layout, top = 4 + (sc.args.topPad || 0), gap = 6;
    const order = sc.keyOrder || (sc.keyOrder = (sc.info || sc.world.info()).map((f, i) => [f.x, i]).sort((p, q) => p[0] - q[0]).map((p) => p[1]));
    const total = order.reduce((sum, i) => sum + sc.tagSizes[i][0], 0) + gap * (order.length - 1);
    let x = Math.max(6, (L.W - total) / 2);
    for (const i of order) {
      const st2 = sc.els[i].tag.style, l = x.toFixed(1) + "px", tp = top.toFixed(1) + "px";
      if (st2.left !== l) st2.left = l;
      if (st2.top !== tp) st2.top = tp;
      x += sc.tagSizes[i][0] + gap;
    }
  }
  function placeTags() {
    if (sc.args.tagsAbove) {
      placeKey();
      return;
    }
    const L = sc.layout, floor = L.floor, ceil = 2 + (sc.args.topPad || 0);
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
    const own = (g) => {
      const o = g.self, sz = o.top - 4 - o.head;
      return sc.args.tagsAbove && !o.hung ? 3 * hit(g, { left: o.x - sz * 0.42, w: sz * 0.84, top: o.head - sz * 0.22, h: sz * 1.22 }) : 0;
    };
    const bodies = (g) => own(g) + items.reduce((sum, o) => sum + (o === g.self && !o.hung ? 0 : hit(g, o.body)), 0);
    const overlap = (g) => bodies(g) + 20 * placed.reduce((sum, p) => sum + Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top)), 0);
    for (const g of items) {
      const size = g.top - 4 - g.head, mid = g.head + size / 2 - g.h / 2;
      const under = Math.min(g.top, floor - g.h);
      const cands = [[g.x - g.w / 2, under], [g.x - g.w * 0.95, under], [g.x - g.w * 0.05, under], [g.x - g.w * 1.3, under], [g.x + g.w * 0.3, under], [g.x - g.w / 2, g.head - g.h - 4 - (sc.args.tagsAbove ? size * 0.22 : 0)], [g.x - g.w / 2, g.head - g.h * 2 - 8 - (sc.args.tagsAbove ? size * 0.22 : 0)], [g.x + size / 2 + 4, mid], [g.x - size / 2 - 4 - g.w, mid]].map(([l2, t]) => ({ left: clampX(l2, g.w), top: Math.max(ceil, Math.min(floor - g.h, t)) }));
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
      const st2 = g.e.tag.style, l = g.left.toFixed(1) + "px", tp = g.top.toFixed(1) + "px";
      if (st2.left !== l) st2.left = l;
      if (st2.top !== tp) st2.top = tp;
      placed.push(g);
    }
  }
  var hiddenPage = () => document.hidden && !window.WF_OWN_STILLNESS || window.WF_AWAY === true;
  var last = 0;
  var lastDraw = 0;
  var running = false;
  var lastTick = 0;
  var frameErrors = 0;
  function frame(now, fromTimer) {
    if (!fromTimer) requestAnimationFrame(frame);
    if (!fromTimer) lastTick = now;
    try {
      tick(now);
    } catch (err) {
      if (++frameErrors <= 3) {
        const text = "frame: " + (err && err.message ? err.message : String(err));
        try {
          if (typeof window.WF_REPORT === "function") window.WF_REPORT(text, false);
          else console.error(text);
        } catch (e) {
        }
      }
    }
  }
  function tick(now) {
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
    photos: sc.world.chars.filter((c) => c.photo || c.life).map((c) => c.id),
    puppets: sc.world.chars.filter((c) => c.life).map((c) => c.id),
    solid: sc.world.chars.filter((c) => c.solidDrawn).map((c) => c.id),
    land: sc.land.id,
    mood: sc.mood,
    t: sc.t,
    found: [...sc.found].sort(),
    cmd: sc.cmd,
    seek: seekState(sc.world),
    follow: followInfo(),
    props: sc.world.props.length,
    thunder: { ...thunderInfo(sc.world), drawn: sc.glow || 0 },
    party: !!sc.world.party,
    bits: sc.world.drops.map((d) => d.kind || "drop"),
    ground: groundInfo(sc.world),
    // { puddles, drawn, places, splashes, caps, capsThrown, snowBits }
    stage: stageReport(sc.world),
    // quiz rewards (stage-tricks.js): { level, streak, last, move, hero, friend, cheers, looks, pending, tricks }
    voice: voiceState(sc.world),
    // { calling, waiting, t, seconds, count, log: [{ id, at, why, sound, file, seconds, kind, recorded }] } (voice.js)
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
        fetch: f.fetch,
        fetched: f.fetched,
        gear: f.gear,
        trick: f.trick,
        hidden: f.hidden,
        hiding: f.hiding,
        doing: f.doing,
        caption: doingCaption(m.id, f.doing),
        startled: f.startled,
        copy: f.copy,
        voice: f.voice,
        asleep: f.asleep,
        roost: f.roost == null ? null : f.roost / sc.layout.W,
        top: f.top,
        bottom: f.bottom,
        vx: f.vx / f.size
      };
    })
  };
  var sceneNow = () => sc;
  var callOut = (who) => !!sc && voiceAsk(sc.world, who, { still: still() || S.tab !== "forecast", gentle: gentle() });
  voiceWire();
  if (window.__wfVoice) window.__wfVoice.callOut = callOut;

  // js/stage-page.js
  var STAR = "M20 3l5.2 10.6 11.7 1.7-8.5 8.2 2 11.6L20 29.6 9.6 35.1l2-11.6-8.5-8.2 11.7-1.7z";
  function starsEl(n) {
    const count = Math.max(1, Math.min(5, Math.floor(Number(n) || 1)));
    const el = document.createElement("div");
    el.className = "wf-stage-stars";
    el.dataset.stars = String(count);
    el.setAttribute("role", "img");
    el.setAttribute("aria-label", count === 1 ? "1 star" : `${count} stars`);
    el.style.cssText = "position:absolute;left:0;right:0;top:8px;display:flex;justify-content:center;gap:6px;pointer-events:none;z-index:8";
    el.innerHTML = Array.from({ length: count }, () => `<svg viewBox="0 0 40 40" width="34" height="34" aria-hidden="true"><path d="${STAR}" fill="#ffd84d" stroke="#7a5a00" stroke-width="2" stroke-linejoin="round"/></svg>`).join("");
    return el;
  }
  function showStars(host, n) {
    if (!host) return 0;
    const old = host.querySelector(":scope > .wf-stage-stars");
    if (old) old.remove();
    if (!(n > 0)) return 0;
    const el = starsEl(n);
    host.appendChild(el);
    return Number(el.dataset.stars);
  }
  function sparkleOn(tag) {
    if (!tag || !tag.isConnected) return false;
    const sp = document.createElement("span");
    sp.className = "wf-stage-sparkle";
    sp.setAttribute("aria-hidden", "true");
    sp.style.cssText = "position:absolute;left:50%;top:-20px;width:30px;height:30px;margin-left:-15px;pointer-events:none;z-index:9";
    sp.innerHTML = '<svg viewBox="0 0 40 40" width="30" height="30"><path d="M20 2 L24 16 L38 20 L24 24 L20 38 L16 24 L2 20 L16 16Z" fill="#fff6b0" stroke="#7a5a00" stroke-width="1.5"/><circle cx="33" cy="8" r="3" fill="#fff6b0"/><circle cx="7" cy="31" r="2.4" fill="#fff6b0"/></svg>';
    tag.appendChild(sp);
    try {
      sp.animate([{ transform: "scale(.2) rotate(0deg)", opacity: 0 }, { transform: "scale(1.15) rotate(25deg)", opacity: 1, offset: 0.3 }, { transform: "scale(.9) rotate(60deg)", opacity: 0 }], { duration: 1200, easing: "ease-out" });
    } catch (e) {
    }
    setTimeout(() => sp.remove(), 1200);
    return true;
  }
  function stageCall(world, id, gentle2) {
    try {
      return typeof world.callOut === "function" ? !!world.callOut(id, { why: "ask", amount: gentle2 ? 0.3 : 1 }) : false;
    } catch (e) {
      return false;
    }
  }
  var lastSeq = -1;
  var page = { stars: 0, sparkles: 0, calls: 0, motion: "full" };
  function stageSetup() {
    const spots2 = document.getElementById("spots");
    if (spots2) spots2.hidden = true;
  }
  function pageStage(o, sc2, { still: still2 = false, reduced: reduced2 = false } = {}) {
    if (!sc2 || !sc2.world) return null;
    const w = sc2.world, seq = Number(o && o.seq);
    stageWatch(w);
    const report2 = () => ({ ...stageInfo(w), ...page, seq: lastSeq });
    if (!o || !(seq > lastSeq)) return report2();
    lastSeq = seq;
    const motion = still2 || reduced2 || o.motion === "still" ? "still" : o.motion === "gentle" ? "gentle" : "full";
    const land = document.getElementById("land");
    page.motion = motion;
    if (o.act === "cheer" || o.act === "finish") {
      const kind = o.act === "finish" ? stageFinish(w, { motion }) : stageCheer(w, o.level, { motion, streak: o.streak });
      const info = stageInfo(w);
      page.stars = showStars(land, kind === "stars" ? Math.min(5, info.level || 1) : 0);
      if (kind === "hop" && info.hero && sparkleOn(document.querySelector(`#tags .tag[data-card="${info.hero}"]`))) page.sparkles++;
      if (kind && kind !== "stars" && info.level >= 3 && info.hero && stageCall(w, info.hero, motion === "gentle")) page.calls++;
    } else if (o.act === "look") {
      stageLook(w, typeof o.x === "number" && isFinite(o.x) ? o.x * sc2.layout.W : null, { motion });
      page.stars = showStars(land, 0);
    } else if (o.act === "reset") {
      page.stars = showStars(land, 0);
    }
    return report2();
  }

  // js/ios-scene.js
  voiceConfig({
    url: (id) => "snd-" + String(id).replace(/[^A-Za-z0-9._-]/g, "") + ".m4a",
    index: null,
    play: (ev) => {
      post({ type: "voice", id: String(ev.id), file: String(ev.file), seconds: +ev.seconds || 0 });
      return true;
    },
    stop: () => post({ type: "voiceStop" })
  });
  var post = (m) => {
    try {
      window.webkit.messageHandlers.wf.postMessage(m);
    } catch (e) {
      (window.__wfPosted = window.__wfPosted || []).push(m);
    }
  };
  var report = (where, err, fatal) => {
    const text = where + ": " + (err && err.message ? err.message : String(err));
    try {
      if (typeof window.WF_REPORT === "function") window.WF_REPORT(text, !!fatal);
    } catch (e) {
    }
    try {
      console.error("[scene] " + text);
    } catch (e) {
    }
  };
  var last2 = null;
  var builtW = 0;
  var builtH = 0;
  function show() {
    if (!last2) return;
    const { landscape, animals } = dayPlan(last2.day);
    setScene({ day: last2.day, land: landscape, list: animals, mood: last2.mood, night: !!last2.night, W: window.innerWidth, H: window.innerHeight, wide: true, fromTop: !last2.stage, bottomPad: last2.bottomPad, topPad: last2.topPad, tagsAbove: !last2.stage });
    builtW = window.innerWidth;
    builtH = window.innerHeight;
  }
  function showSafely(where) {
    try {
      show();
      return true;
    } catch (err) {
      report(where, err, !sceneNow());
      return false;
    }
  }
  var lastKey = null;
  var waitingShown = false;
  function tellShown() {
    const pic = document.getElementById("landPic");
    if (!pic || pic.complete && (pic.naturalWidth || pic.getAttribute("src"))) {
      post({ type: "shown" });
      return;
    }
    if (waitingShown) return;
    waitingShown = true;
    const done2 = () => {
      pic.removeEventListener("load", done2);
      pic.removeEventListener("error", done2);
      if (!waitingShown) return;
      waitingShown = false;
      post({ type: "shown" });
    };
    pic.addEventListener("load", done2);
    pic.addEventListener("error", done2);
  }
  window.WFScene = {
    set(o) {
      if (!o || typeof o !== "object") return;
      S.tab = "forecast";
      S.calm = !!o.calm;
      S.speed = typeof o.speed === "number" && o.speed > 0 ? o.speed : 1;
      S.embedded = true;
      S.sounds = o.sounds !== false;
      if (!S.sounds) voiceStop();
      S.art = typeof o.style === "string" ? o.style : "storybook";
      last2 = { day: o.day, mood: o.mood || "sunny", night: o.night, bottomPad: typeof o.bottomPad === "number" ? o.bottomPad : 28, stage: !!o.stage, topPad: typeof o.topPad === "number" && o.topPad > 0 ? o.topPad : 0 };
      let key = null;
      try {
        key = JSON.stringify(o);
      } catch (e) {
        key = null;
      }
      const same = key != null && key === lastKey && !!sceneNow();
      let ok = true;
      if (!same) {
        try {
          if (last2.stage) stageSetup();
        } catch (err) {
          report("stage", err);
        }
        ok = showSafely("set");
        lastKey = ok ? key : null;
      }
      try {
        startScene();
      } catch (err) {
        report("start", err);
      }
      if (!ok && !sceneNow()) return;
      tellShown();
      const sc2 = sceneNow();
      if (sc2 && !same) post({ type: "spots", found: [...sc2.found].sort(), name: "" });
    },
    // Animal voices (voice.js). The app calls WFScene.sounds(index) once with the contents of sounds-index.json, and
    // WFScene.set({ ..., sounds: false }) when "Animal sounds" is switched off. WFScene.callOut(id or place in the cast)
    // makes one of today's animals call (for the language quizzes); it answers false when that animal cannot just now.
    sounds(index) {
      try {
        setVoiceIndex(index);
      } catch (err) {
        report("sounds", err);
      }
    },
    callOut(who) {
      try {
        return callOut(who);
      } catch (err) {
        report("callOut", err);
        return false;
      }
    },
    // The app's view has left the screen (or come back). Off screen the scene's clock stops (scene.js), so nothing
    // is worked out or drawn for nobody, and a call that was going on stops.
    away(on) {
      window.WF_AWAY = !!on;
      if (on) {
        try {
          voiceStop();
        } catch (err) {
          report("away", err);
        }
      }
    }
  };
  var resizeTimer = 0;
  window.addEventListener("resize", () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => {
      if (sceneNow() && window.innerWidth === builtW && window.innerHeight === builtH) return;
      if (showSafely("resize")) tellShown();
    }, 60);
  });
  document.addEventListener("click", (e) => {
    const target = e.target && e.target.closest ? e.target : null;
    if (!target) return;
    const spot = target.closest(".spot"), animal = target.closest(".critter, .tag");
    if (spot) {
      const n = +spot.dataset.spot;
      try {
        sendTo(n, e.detail > 0 ? e.clientX : null);
      } catch (err) {
        report("spot", err);
      }
      const sc2 = sceneNow();
      if (sc2) post({ type: "spots", found: [...sc2.found].sort(), name: sc2.land.spots[n] && sc2.land.spots[n].name || "" });
    } else if (animal && (animal.classList.contains("tag") || S.calm || S.speed <= 0)) {
      const id = animal.dataset.id || animal.dataset.card;
      if (id) post({ type: "animal", id });
    }
  });
  window.WFScene.stage = (o) => {
    try {
      return pageStage(o, sceneNow(), { still: S.calm || S.speed <= 0, reduced: !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) });
    } catch (err) {
      report("stage", err);
      return null;
    }
  };
  post({ type: "ready" });
})();
