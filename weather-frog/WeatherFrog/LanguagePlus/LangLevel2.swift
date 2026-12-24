import Foundation

// Language Animals, level 2: the second, bigger set of words, phrases, units, stories, chants and little
// conversations for one language (web/data/lang/<code>.level2.json; in the app lang-<code>-level2.json).
//
//   - The model reads the file tolerantly: any field may be missing, one damaged entry never loses the rest.
//   - `LangLevel2.load` reads it only when lang-index.json lists the language under "level2", so a missing
//     optional file is never asked for blind. With no file every feature simply runs on level 1.
//   - `LangLevel2.merged` adds the level 2 word cards to the level 1 pack the features receive: level 1 wins
//     every id, "skip" entries and empty ones are left out, "sure": false is kept (the card shows its dotted
//     mark), and words that share a picture are kept apart as rival answers through their "avoid" lists.
//   - `LangFiller` puts words into the level 2 phrases. It refuses anything it cannot vouch for: a phrase
//     filled "facts" only ever says what the animal records say; "live" only today's real weather or day;
//     "authored" never (those lines live in the written stories). It gives nil rather than a doubtful sentence.

// MARK: - The model

/// A piece of text in the file: English, the words in the language, Latin letters, a sound guide, and the
/// feminine form where the language needs one ("f": { t, tr, say }).
struct LangL2Text: Decodable, Equatable {
    var en: String = ""
    var t: String = ""
    var tr: String = ""
    var say: String = ""
    var tf: String = ""
    var trf: String = ""
    var sayf: String = ""
    var skip: Bool = false
    var sure: Bool?
    /// Chant lines: "call" or "response", and the true meaning of what was written.
    var who: String = ""
    var gloss: String = ""

    init(en: String = "", t: String = "", tr: String = "", say: String = "", tf: String = "", trf: String = "",
         sayf: String = "", skip: Bool = false, sure: Bool? = nil) {
        self.en = en
        self.t = t
        self.tr = tr
        self.say = say
        self.tf = tf
        self.trf = trf
        self.sayf = sayf
        self.skip = skip
        self.sure = sure
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        en = c.langString("en") ?? ""
        t = c.langString("t") ?? ""
        tr = c.langString("tr") ?? ""
        say = c.langString("say") ?? ""
        skip = c.langBool("skip") ?? false
        sure = c.langBool("sure")
        who = c.langString("who") ?? ""
        gloss = c.langString("gloss") ?? ""
        if let f = try? c.decodeIfPresent(LangL2Plain.self, forKey: LangKey("f")) {
            tf = f.t
            trf = f.tr
            sayf = f.say
        }
        if tf.isEmpty { tf = c.langString("tf") ?? "" }
        if trf.isEmpty { trf = c.langString("trf") ?? "" }
        if sayf.isEmpty { sayf = c.langString("sayf") ?? "" }
    }

    /// Usable: not skipped and has words in the language.
    var usable: Bool { !skip && !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The feminine form when asked for and present, otherwise the usual one.
    func form(feminine: Bool) -> (t: String, tr: String, say: String) {
        if feminine, !tf.isEmpty { return (tf, trf, sayf) }
        return (t, tr, say)
    }
}

/// Just t / tr / say, for the "f" and "obj" objects.
struct LangL2Plain: Decodable, Equatable {
    var t: String = ""
    var tr: String = ""
    var say: String = ""

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        t = c.langString("t") ?? ""
        tr = c.langString("tr") ?? ""
        say = c.langString("say") ?? ""
    }
}

struct LangL2Group: Decodable, Equatable, Identifiable {
    var id: String = ""
    var text = LangL2Text()

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        text = (try? LangL2Text(from: decoder)) ?? LangL2Text()
    }
}

/// A level 2 word card with its extra chunks ("loc", "to", "inf", "me", "when", "obj").
struct LangL2Word: Decodable, Equatable, Identifiable {
    static let chunkNames = ["loc", "to", "inf", "me", "when", "obj"]

    var id: String = ""
    var group: String = ""
    var icon: String = ""
    var text = LangL2Text()
    var chunks: [String: LangL2Text] = [:]

    init(id: String, group: String = "", icon: String = "", text: LangL2Text, chunks: [String: LangL2Text] = [:]) {
        self.id = id
        self.group = group
        self.icon = icon
        self.text = text
        self.chunks = chunks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        group = c.langString("group") ?? ""
        icon = c.langString("icon") ?? ""
        text = (try? LangL2Text(from: decoder)) ?? LangL2Text()
        for name in LangL2Word.chunkNames {
            if let chunk = try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey(name)) { chunks[name] = chunk }
        }
    }
}

/// Which words may fill one {placeholder}, and in which form.
struct LangL2Slot: Decodable, Equatable {
    /// "animals" for the animal names of the level 1 file; otherwise empty.
    var from: String = ""
    var groups: [String] = []
    var ids: [String] = []
    /// "t", "obj", "inf", "loc", "to", "me" or "when".
    var form: String = "t"
    /// "nouns" keeps nouns only.
    var only: String = ""

    init(from: String = "", groups: [String] = [], ids: [String] = [], form: String = "t", only: String = "") {
        self.from = from
        self.groups = groups
        self.ids = ids
        self.form = form
        self.only = only
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        from = c.langString("from") ?? ""
        groups = LangLevel2.strings(c, "groups")
        ids = LangLevel2.strings(c, "ids")
        form = c.langString("form") ?? "t"
        if form.isEmpty { form = "t" }
        only = c.langString("only") ?? ""
    }
}

struct LangL2Phrase: Decodable, Equatable, Identifiable {
    var id: String = ""
    var text = LangL2Text()
    var slots: [String: LangL2Slot] = [:]
    /// "any", "live", "facts" or "authored".
    var fill: String = ""
    /// Word ids that break this phrase.
    var not: [String] = []
    /// Whom the feminine pattern is for: "animal", "speaker", or empty (worked out from the slots).
    var fFor: String = ""

    init(id: String, text: LangL2Text, slots: [String: LangL2Slot], fill: String, not: [String] = [], fFor: String = "") {
        self.id = id
        self.text = text
        self.slots = slots
        self.fill = fill
        self.not = not
        self.fFor = fFor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        text = (try? LangL2Text(from: decoder)) ?? LangL2Text()
        let decoded: [String: LangLossy<LangL2Slot>]? = try? c.decodeIfPresent([String: LangLossy<LangL2Slot>].self, forKey: LangKey("slots"))
        for (name, entry) in decoded ?? [:] {
            if let slot = entry.value { slots[name] = slot }
        }
        fill = c.langString("fill") ?? ""
        not = LangLevel2.strings(c, "not")
        fFor = c.langString("fFor") ?? ""
    }
}

/// An animal's grammatical gender and its object form.
struct LangL2AnimalForm: Decodable, Equatable {
    var en: String = ""
    var g: String = ""
    var obj: LangL2Text?

    init(en: String = "", g: String = "", obj: LangL2Text? = nil) {
        self.en = en
        self.g = g
        self.obj = obj
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        en = c.langString("en") ?? ""
        g = (c.langString("g") ?? "").lowercased()
        obj = try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey("obj"))
    }
}

struct LangL2Page: Decodable, Equatable {
    var text = LangL2Text()
    var picture: String = ""
    var words: [String] = []

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        text = (try? LangL2Text(from: decoder)) ?? LangL2Text()
        picture = c.langString("picture") ?? ""
        words = LangLevel2.strings(c, "words")
    }
}

struct LangL2Unit: Decodable, Equatable, Identifiable {
    var id: String = ""
    var title = LangL2Text()
    var animal: String = ""
    var habitat: String = ""
    var words: [String] = []
    var phrases: [String] = []
    var more: [String] = []

    init(id: String, title: LangL2Text = LangL2Text(), animal: String = "", habitat: String = "", words: [String] = [],
         phrases: [String] = [], more: [String] = []) {
        self.id = id
        self.title = title
        self.animal = animal
        self.habitat = habitat
        self.words = words
        self.phrases = phrases
        self.more = more
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        title = (try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey("title"))) ?? LangL2Text()
        animal = c.langString("animal") ?? ""
        habitat = c.langString("habitat") ?? ""
        words = LangLevel2.strings(c, "words")
        phrases = LangLevel2.strings(c, "phrases")
        more = LangLevel2.strings(c, "more")
    }
}

struct LangL2Story: Decodable, Equatable, Identifiable {
    var id: String = ""
    var unit: String = ""
    var title = LangL2Text()
    var pages: [LangL2Page] = []

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        unit = c.langString("unit") ?? ""
        title = (try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey("title"))) ?? LangL2Text()
        let list: [LangLossy<LangL2Page>]? = try? c.decodeIfPresent([LangLossy<LangL2Page>].self, forKey: LangKey("pages"))
        pages = (list ?? []).compactMap { $0.value }
    }
}

struct LangL2Chant: Decodable, Equatable, Identifiable {
    var id: String = ""
    var unit: String = ""
    var title = LangL2Text()
    var words: [String] = []
    var lines: [LangL2Text] = []

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        unit = c.langString("unit") ?? ""
        title = (try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey("title"))) ?? LangL2Text()
        words = LangLevel2.strings(c, "words")
        let list: [LangLossy<LangL2Text>]? = try? c.decodeIfPresent([LangLossy<LangL2Text>].self, forKey: LangKey("lines"))
        lines = (list ?? []).compactMap { $0.value }
    }
}

struct LangL2Exchange: Decodable, Equatable, Identifiable {
    var id: String = ""
    var unit: String = ""
    var picture: String = ""
    var words: [String] = []
    var q = LangL2Text()
    var a = LangL2Text()

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        unit = c.langString("unit") ?? ""
        picture = c.langString("picture") ?? ""
        words = LangLevel2.strings(c, "words")
        q = (try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey("q"))) ?? LangL2Text()
        a = (try? c.decodeIfPresent(LangL2Text.self, forKey: LangKey("a"))) ?? LangL2Text()
    }
}

/// The whole level 2 file for one language.
struct LangLevel2: Decodable, Equatable {
    var version: Int = 1
    var level: Int = 2
    var code: String = ""
    var groups: [LangL2Group] = []
    var words: [LangL2Word] = []
    /// Extra chunks for level 1 words: moreForms["walks"]["inf"], moreForms["red"]["f"] (a colour's feminine).
    var moreForms: [String: [String: LangL2Text]] = [:]
    var animalForms: [String: LangL2AnimalForm] = [:]
    var phrases: [LangL2Phrase] = []
    /// facts[animal id][home | eats | does | is | colours | drinks] = word ids.
    var facts: [String: [String: [String]]] = [:]
    var units: [LangL2Unit] = []
    var stories: [LangL2Story] = []
    var chants: [LangL2Chant] = []
    var conversation: [LangL2Exchange] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        version = c.langInt("version") ?? 1
        level = c.langInt("level") ?? 2
        code = c.langString("code") ?? ""
        groups = LangLevel2.list(c, "groups").filter { !$0.id.isEmpty }
        words = LangLevel2.list(c, "words").filter { !$0.id.isEmpty }

        let more: [String: [String: LangLossy<LangL2Text>]]? =
            try? c.decodeIfPresent([String: [String: LangLossy<LangL2Text>]].self, forKey: LangKey("moreForms"))
        for (id, chunks) in more ?? [:] {
            var kept: [String: LangL2Text] = [:]
            for (name, entry) in chunks { if let text = entry.value { kept[name] = text } }
            moreForms[id] = kept
        }
        // A colour's feminine may be written as { "f": {...} } straight under the id: read that as chunk "f".
        let raw: [String: LangLossy<LangL2FOnly>]? = try? c.decodeIfPresent([String: LangLossy<LangL2FOnly>].self, forKey: LangKey("moreForms"))
        for (id, entry) in raw ?? [:] {
            if let f = entry.value?.f, !f.t.isEmpty {
                moreForms[id, default: [:]]["f"] = LangL2Text(t: f.t, tr: f.tr, say: f.say)
            }
        }

        let forms: [String: LangLossy<LangL2AnimalForm>]? =
            try? c.decodeIfPresent([String: LangLossy<LangL2AnimalForm>].self, forKey: LangKey("animalForms"))
        for (id, entry) in forms ?? [:] { if let form = entry.value { animalForms[id] = form } }

        phrases = LangLevel2.list(c, "phrases").filter { !$0.id.isEmpty }

        let decodedFacts: [String: [String: LangLossy<[LangLossy<String>]>]]? =
            try? c.decodeIfPresent([String: [String: LangLossy<[LangLossy<String>]>]].self, forKey: LangKey("facts"))
        for (animal, kinds) in decodedFacts ?? [:] {
            var kept: [String: [String]] = [:]
            for (kind, entry) in kinds {
                kept[kind] = (entry.value ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
            }
            facts[animal] = kept
        }

        units = LangLevel2.list(c, "units").filter { !$0.id.isEmpty }
        stories = LangLevel2.list(c, "stories").filter { !$0.id.isEmpty }
        chants = LangLevel2.list(c, "chants").filter { !$0.id.isEmpty }
        conversation = LangLevel2.list(c, "conversation").filter { !$0.id.isEmpty }
    }

    static func list<T: Decodable>(_ c: KeyedDecodingContainer<LangKey>, _ name: String) -> [T] {
        let decoded: [LangLossy<T>]? = try? c.decodeIfPresent([LangLossy<T>].self, forKey: LangKey(name))
        return (decoded ?? []).compactMap { $0.value }
    }

    static func strings(_ c: KeyedDecodingContainer<LangKey>, _ name: String) -> [String] {
        let decoded: [LangLossy<String>]? = try? c.decodeIfPresent([LangLossy<String>].self, forKey: LangKey(name))
        return (decoded ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
    }

    // MARK: Reading

    /// Reads a level 2 file. Nil for anything that is not a JSON object.
    static func decode(_ data: Data) -> LangLevel2? {
        try? JSONDecoder().decode(LangLevel2.self, from: data)
    }

    /// The codes lang-index.json lists under "level2".
    static func indexCodes(_ data: Data) -> [String] {
        struct Index: Decodable { var level2: [LangLossy<String>]? }
        let index: Index? = try? JSONDecoder().decode(Index.self, from: data)
        var result: [String] = []
        for entry in index?.level2 ?? [] {
            guard let code = entry.value?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty,
                  code.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), !result.contains(code) else { continue }
            result.append(code)
        }
        return result
    }

    /// The languages that have level 2 in this bundle, as lang-index.json says. Empty when it does not say.
    static func listedCodes(bundle: Bundle = .main) -> [String] {
        guard let url = bundle.url(forResource: "lang-index", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return indexCodes(data)
    }

    private static var cache: [String: LangLevel2] = [:]
    private static var missing: Set<String> = []
    private static let lock = NSLock()

    /// The level 2 file for a language, or nil. The file is looked for only when lang-index.json lists the
    /// language under "level2"; the answer is kept for the rest of the session.
    static func load(code: String, bundle: Bundle = .main) -> LangLevel2? {
        guard !code.isEmpty else { return nil }
        let useCache = bundle == .main
        if useCache {
            lock.lock()
        }
        defer {
            if useCache { lock.unlock() }
        }
        if useCache {
            if let found = cache[code] { return found }
            if missing.contains(code) { return nil }
        }
        var result: LangLevel2?
        if listedCodes(bundle: bundle).contains(code),
           let url = bundle.url(forResource: "lang-\(code)-level2", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = decode(data) {
            result = decoded
        }
        if useCache {
            if let result = result { cache[code] = result } else { missing.insert(code) }
        }
        return result
    }

    // MARK: Looking things up

    func word(_ id: String) -> LangL2Word? {
        words.first { $0.id == id }
    }

    func phrase(_ id: String) -> LangL2Phrase? {
        phrases.first { $0.id == id }
    }

    func unit(_ id: String) -> LangL2Unit? {
        units.first { $0.id == id }
    }

    func story(unit: String) -> LangL2Story? {
        stories.first { $0.unit == unit }
    }

    func chants(unit: String) -> [LangL2Chant] {
        chants.filter { $0.unit == unit }
    }

    func conversation(unit: String) -> [LangL2Exchange] {
        conversation.filter { $0.unit == unit }
    }

    /// The units in teaching order (as the file lists them).
    var orderedUnits: [LangL2Unit] { units }

    /// "m", "f", "n" or empty: from animalForms, else the level 1 file.
    func gender(animal id: String, pack: LanguagePack) -> String {
        let here = animalForms[id]?.g ?? ""
        if !here.isEmpty { return here }
        return pack.animals[id]?.g ?? ""
    }

    // MARK: Merging into the level 1 pack

    /// The level 1 pack with the level 2 word cards added after its own. Level 1 always wins an id; a level 2
    /// word that is skipped or empty is left out; a word that shares its picture with another lists that word in
    /// "avoid", so no game offers the two as rival answers. Phrases are not added: they are used through
    /// `LangFiller` only, so no level 1 feature can show a pattern with a gap in it.
    func merged(into pack: LanguagePack) -> LanguagePack {
        var result = pack
        var groupIDs = Set(result.groups.map { $0.id })
        for group in groups where !groupIDs.contains(group.id) && !group.text.skip {
            result.groups.append(LanguageGroup(id: group.id, en: group.text.en, t: group.text.t, tr: group.text.tr, say: group.text.say))
            groupIDs.insert(group.id)
        }
        var ids = Set(result.words.map { $0.id })
        var added: [LanguageWord] = []
        for word in words where !ids.contains(word.id) && word.text.usable {
            ids.insert(word.id)
            added.append(LanguageWord(id: word.id, group: word.group, t: word.text.t, en: word.text.en, say: word.text.say,
                                      tr: word.text.tr, icon: word.icon, tf: word.text.tf, trf: word.text.trf,
                                      sayf: word.text.sayf, sure: word.text.sure))
        }
        // The same-picture rule: a new word avoids every other word whose picture is the same.
        let everyone = result.words + added
        for index in added.indices {
            let picture = LanguageIcon.parse(added[index].icon)
            guard picture != .letter else { continue }
            let twins = everyone.filter { $0.id != added[index].id && LanguageIcon.parse($0.icon) == picture }.map { $0.id }
            for twin in twins where !added[index].avoid.contains(twin) { added[index].avoid.append(twin) }
        }
        result.words.append(contentsOf: added)
        return result
    }

    /// The pack the features receive: level 1 merged with level 2 when the language has it, else level 1 alone.
    static func merged(_ pack: LanguagePack, bundle: Bundle = .main) -> LanguagePack {
        guard let level2 = load(code: pack.code, bundle: bundle), level2.code.isEmpty || level2.code == pack.code else { return pack }
        return level2.merged(into: pack)
    }
}

/// moreForms entry read only for a top-level "f".
private struct LangL2FOnly: Decodable {
    var f: LangL2Plain?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        f = try? c.decodeIfPresent(LangL2Plain.self, forKey: LangKey("f"))
    }
}

// MARK: - The sentence filler (pure)

/// A finished sentence in the language and in English.
struct LangL2Sentence: Equatable {
    var t: String
    var tr: String
    var say: String
    var en: String
}

/// How the caller came by the words it offers.
enum LangFillSource: Equatable {
    /// Words the child or the game picked.
    case any
    /// From today's real weather or date (use `LangFiller.live`).
    case live
}

enum LangFiller {
    /// Which facts list a "facts" phrase's slot is checked against.
    static let factKinds: [String: [String: String]] = [
        "iscolour": ["colour": "colours"],
        "animalcan": ["activity": "does"],
        "isquality": ["quality": "is"],
        "livesin": ["home": "home"],
        "isat": ["home": "home"],
        "eatsfood": ["food": "eats"],
        "drinks": ["food": "drinks"],
        "doesat": ["action": "does", "home": "home"]
    ]

    /// Sensible clothes for each weather in "When ..., I wear ...". Anything else is not paired.
    static let wearPairs: [String: Set<String>] = [
        "iscold": ["scarf", "coat", "gloves", "winterhat", "boots"],
        "issnowing": ["scarf", "coat", "gloves", "winterhat", "boots"],
        "israining": ["raincoat", "boots", "leafumbrella"],
        "ishot": ["sunhat"],
        "issunny": ["sunhat"]
    ]

    /// The "it is ..." word for a weather mood, or nil (a clear night is not "sunny").
    static func weatherWord(mood: String) -> String? {
        switch mood {
        case "sunny": return "issunny"
        case "cloudy": return "iscloudy"
        case "foggy": return "isfoggy"
        case "rainy": return "israining"
        case "stormy": return "isstormy"
        case "snowy": return "issnowing"
        case "windy": return "iswindy"
        case "hot": return "ishot"
        case "cold": return "iscold"
        default: return nil
        }
    }

    /// The day word for a date ("monday" ... "sunday").
    static func dayWord(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let weekday = calendar.component(.weekday, from: date)
        return names[max(0, min(6, weekday - 1))]
    }

    /// A "live" phrase from the real weather and date: "Today it is raining.", "Today is Monday.".
    static func live(_ phraseID: String, level2: LangLevel2, pack: LanguagePack, weather: LangWeatherNow,
                     date: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> LangL2Sentence? {
        guard let phrase = level2.phrase(phraseID), phrase.fill == "live", phrase.slots.count == 1,
              let name = phrase.slots.keys.first else { return nil }
        let value: String?
        switch phraseID {
        case "todayweather": value = weatherWord(mood: weather.mood)
        case "todayis": value = dayWord(date, calendar: calendar)
        default: value = nil
        }
        guard let chosen = value else { return nil }
        return build(phrase, values: [name: chosen], level2: level2, pack: pack, speaker: "", noAction: [])
    }

    /// Puts words into a phrase. `values` maps each slot name to a word id or (for animal slots) an animal id.
    /// `speaker` is "f" for a girl speaking (Hebrew, and "me" feelings), else the masculine form is used.
    /// Gives nil whenever the result could be untrue or ungrammatical.
    static func fill(_ phraseID: String, values: [String: String], level2: LangLevel2, pack: LanguagePack,
                     source: LangFillSource = .any, speaker: String = "", noAction: [String] = []) -> LangL2Sentence? {
        guard let phrase = level2.phrase(phraseID) else { return nil }
        switch phrase.fill {
        case "any", "facts": break
        // A live phrase is made only from the real weather or day, through `live`.
        case "live": return nil
        // "authored" and anything unknown: only in written lines.
        default: return nil
        }
        _ = source
        return build(phrase, values: values, level2: level2, pack: pack, speaker: speaker, noAction: noAction)
    }

    /// Every value that may go into one slot of a phrase, in the content's order (word ids or animal ids).
    /// Facts and pairings are not checked here: `fill` checks them for the whole sentence.
    static func candidates(_ phraseID: String, slot name: String, level2: LangLevel2, pack: LanguagePack) -> [String] {
        guard let phrase = level2.phrase(phraseID), let slot = phrase.slots[name] else { return [] }
        if slot.from == "animals" {
            let ids = AnimalLibrary.all.map { $0.id }.filter { pack.animals[$0] != nil }
            let others = pack.animals.keys.filter { !ids.contains($0) }.sorted()
            return (ids + others).filter { piece(animal: $0, slot: slot, phrase: phrase, level2: level2, pack: pack) != nil }
        }
        let all = pack.words.map { $0.id } + level2.words.map { $0.id }
        var seen = Set<String>()
        return all.filter { id in
            guard !seen.contains(id) else { return false }
            seen.insert(id)
            return piece(word: id, slot: slot, phrase: phrase, level2: level2, pack: pack, feminine: false) != nil
        }
    }

    /// One filled slot.
    struct Piece: Equatable {
        var t: String
        var tr: String
        var say: String
        var en: String
        var hasTr: Bool
    }

    static func isNoun(_ english: String) -> Bool {
        let lower = english.lowercased()
        return lower.hasPrefix("the ") || lower.hasPrefix("a ") || lower.hasPrefix("an ")
    }

    static func piece(animal id: String, slot: LangL2Slot, phrase: LangL2Phrase, level2: LangLevel2, pack: LanguagePack) -> Piece? {
        guard slot.from == "animals", !phrase.not.contains(id),
              let name = pack.animals[id], !name.t.isEmpty, name.sure != false else { return nil }
        let english = name.en.isEmpty ? (level2.animalForms[id]?.en ?? "") : name.en
        guard !english.isEmpty else { return nil }
        switch slot.form {
        case "t":
            return Piece(t: name.t, tr: name.tr, say: name.say, en: english, hasTr: !name.tr.isEmpty)
        case "obj":
            if let obj = level2.animalForms[id]?.obj {
                guard obj.usable, obj.sure != false else { return nil }
                return Piece(t: obj.t, tr: obj.tr, say: obj.say, en: english, hasTr: !obj.tr.isEmpty)
            }
            return Piece(t: name.t, tr: name.tr, say: name.say, en: english, hasTr: !name.tr.isEmpty)
        default:
            return nil
        }
    }

    static func piece(word id: String, slot: LangL2Slot, phrase: LangL2Phrase, level2: LangLevel2, pack: LanguagePack,
                      feminine: Bool, speakerFeminine: Bool = false) -> Piece? {
        guard slot.from != "animals", !phrase.not.contains(id) else { return nil }
        let level1 = pack.word(id: id)
        let level2Word = level1 == nil ? level2.word(id) : nil
        guard level1 != nil || level2Word != nil else { return nil }
        let group = level1?.group ?? level2Word?.group ?? ""
        guard slot.ids.contains(id) || slot.groups.contains(group) else { return nil }
        // The card itself must be usable and sure.
        if let word = level1 {
            guard !word.t.isEmpty, word.sure != false else { return nil }
        }
        if let word = level2Word {
            guard word.text.usable, word.text.sure != false else { return nil }
        }
        let baseEnglish = level1?.en ?? level2Word?.text.en ?? ""
        if slot.only == "nouns", !isNoun(baseEnglish) { return nil }

        func chunk(_ name: String) -> LangL2Text? {
            if let word = level2Word { return word.chunks[name] }
            return level2.moreForms[id]?[name]
        }

        switch slot.form {
        case "t":
            if let word = level1 {
                // Feminine agreement: the level 1 word's own feminine, or (colours) the one in moreForms.
                var form = word.form(gender: feminine ? "f" : "")
                if feminine, word.tf.isEmpty, let f = level2.moreForms[id]?["f"], f.usable {
                    form = (f.t, f.tr, f.say)
                }
                return Piece(t: form.t, tr: form.tr, say: form.say, en: baseEnglish, hasTr: !form.tr.isEmpty)
            }
            guard let text = level2Word?.text else { return nil }
            let form = text.form(feminine: feminine)
            return Piece(t: form.t, tr: form.tr, say: form.say, en: baseEnglish, hasTr: !form.tr.isEmpty)
        case "obj":
            if let obj = chunk("obj") {
                guard obj.usable, obj.sure != false else { return nil }
                return Piece(t: obj.t, tr: obj.tr, say: obj.say, en: baseEnglish, hasTr: !obj.tr.isEmpty)
            }
            if let word = level1 {
                return Piece(t: word.t, tr: word.tr, say: word.say, en: baseEnglish, hasTr: !word.tr.isEmpty)
            }
            guard let text = level2Word?.text else { return nil }
            return Piece(t: text.t, tr: text.tr, say: text.say, en: baseEnglish, hasTr: !text.tr.isEmpty)
        case "inf", "loc", "to", "me", "when":
            // Only words that really have this form may fill the slot.
            guard let found = chunk(slot.form), found.usable, found.sure != false, !found.en.isEmpty else { return nil }
            let form = found.form(feminine: slot.form == "me" ? speakerFeminine : false)
            return Piece(t: form.t, tr: form.tr, say: form.say, en: found.en, hasTr: !form.tr.isEmpty)
        default:
            return nil
        }
    }

    /// The animal slot's name, when the phrase has one ("animal" first).
    static func animalSlot(_ phrase: LangL2Phrase) -> String? {
        if phrase.slots["animal"]?.from == "animals" { return "animal" }
        return phrase.slots.filter { $0.value.from == "animals" }.keys.sorted().first
    }

    private static func placeholders(_ text: String) -> [String] {
        var result: [String] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{") {
            let after = rest[rest.index(after: open)...]
            guard let close = after.firstIndex(of: "}") else { break }
            result.append(String(after[..<close]))
            rest = after[after.index(after: close)...]
        }
        return result
    }

    static func build(_ phrase: LangL2Phrase, values: [String: String], level2: LangLevel2, pack: LanguagePack,
                      speaker: String, noAction: [String]) -> LangL2Sentence? {
        guard phrase.text.usable, phrase.text.sure != false, !phrase.slots.isEmpty else { return nil }
        // Every slot gets exactly one value, and no value is used twice ("the frog and the frog").
        guard Set(values.keys) == Set(phrase.slots.keys) else { return nil }
        let chosen = phrase.slots.keys.compactMap { values[$0] }
        guard Set(chosen).count == chosen.count else { return nil }
        // Each placeholder appears exactly once in the pattern, and matches the English.
        let inPattern = placeholders(phrase.text.t)
        guard inPattern.count == phrase.slots.count, Set(inPattern) == Set(phrase.slots.keys),
              Set(placeholders(phrase.text.en)) == Set(phrase.slots.keys) else { return nil }

        let animalName = animalSlot(phrase)
        let animalID = animalName.flatMap { values[$0] }
        let animalFeminine = animalID.map { level2.gender(animal: $0, pack: pack) == "f" } ?? false
        let speakerFeminine = speaker.lowercased() == "f"

        // Facts: every checked slot must be listed for this animal.
        if phrase.fill == "facts" {
            guard let animal = animalID, let kinds = factKinds[phrase.id], let known = level2.facts[animal] else { return nil }
            for (slotName, kind) in kinds {
                guard let value = values[slotName], (known[kind] ?? []).contains(value) else { return nil }
            }
            if ["doesat", "animalcan"].contains(phrase.id), noAction.contains(animal) { return nil }
        }
        if phrase.id == "whenwear" {
            guard let weather = values["weather"], let clothes = values["clothes"],
                  wearPairs[weather]?.contains(clothes) == true else { return nil }
        }

        var pieces: [String: Piece] = [:]
        for (name, slot) in phrase.slots {
            guard let value = values[name] else { return nil }
            let found: Piece?
            if slot.from == "animals" {
                found = piece(animal: value, slot: slot, phrase: phrase, level2: level2, pack: pack)
            } else {
                // Words agree with the animal (feelings, sizes, colours, Hebrew verbs) only in the plain form.
                let agrees = animalName != nil && slot.form == "t"
                found = piece(word: value, slot: slot, phrase: phrase, level2: level2, pack: pack,
                              feminine: agrees && animalFeminine, speakerFeminine: speakerFeminine)
            }
            guard let got = found, !got.t.isEmpty, !got.en.isEmpty else { return nil }
            pieces[name] = got
        }

        // The pattern's own feminine: for the animal or for the speaker.
        let patternFor = phrase.fFor.isEmpty ? (animalName != nil ? "animal" : "speaker") : phrase.fFor
        let feminine = patternFor == "animal" ? animalFeminine : speakerFeminine
        let pattern = phrase.text.form(feminine: feminine)

        guard let t = LanguagePack.fill(pattern.t, values: pieces.mapValues { $0.t }),
              let en = LanguagePack.fill(phrase.text.en, values: pieces.mapValues { $0.en }) else { return nil }
        var tr = ""
        if !pattern.tr.isEmpty, pieces.values.allSatisfy({ $0.hasTr }) {
            tr = LanguagePack.fill(pattern.tr, values: pieces.mapValues { $0.tr }) ?? ""
        }
        var say = ""
        if !pattern.say.isEmpty, pieces.values.allSatisfy({ !$0.say.isEmpty }) {
            say = LanguagePack.fill(pattern.say, values: pieces.mapValues { $0.say }) ?? ""
        }
        return LangL2Sentence(t: t, tr: tr, say: say, en: en)
    }

    /// A few true example sentences for a phrase, for showing in a unit: "facts" phrases from the animal records
    /// (the guide animal first), "any" phrases from the unit's own words, "live" from today. At most `limit`.
    static func examples(_ phraseID: String, unit: LangL2Unit, level2: LangLevel2, pack: LanguagePack,
                         weather: LangWeatherNow, date: Date = Date(), noAction: [String] = [], limit: Int = 2) -> [LangL2Sentence] {
        guard let phrase = level2.phrase(phraseID) else { return [] }
        if phrase.fill == "live" {
            return live(phraseID, level2: level2, pack: pack, weather: weather, date: date).map { [$0] } ?? []
        }
        guard phrase.fill == "any" || phrase.fill == "facts" else { return [] }
        let animalName = animalSlot(phrase)
        // The animal first, so a facts phrase can take the other words from that animal's records.
        let names = phrase.slots.keys.sorted { a, b in
            if a == animalName { return true }
            if b == animalName { return false }
            return a < b
        }
        let kinds = phrase.fill == "facts" ? (factKinds[phraseID] ?? [:]) : [:]
        var options: [String: [String]] = [:]
        let unitWords = unit.words + unit.more
        for name in names {
            var list = candidates(phraseID, slot: name, level2: level2, pack: pack)
            if phrase.slots[name]?.from == "animals" {
                // The guide animal first.
                if let index = list.firstIndex(of: unit.animal) { list.insert(list.remove(at: index), at: 0) }
            } else {
                let inUnit = list.filter { unitWords.contains($0) }
                list = inUnit + list.filter { !unitWords.contains($0) }
            }
            guard !list.isEmpty else { return [] }
            // Facts slots keep every candidate (the records pick from them); others a short list.
            options[name] = kinds[name] != nil ? list : Array(list.prefix(12))
        }
        var results: [LangL2Sentence] = []
        var seen = Set<String>()
        // Walk the combinations in order (small lists, so this stays quick).
        func walk(_ index: Int, _ values: [String: String]) {
            guard results.count < limit else { return }
            if index == names.count {
                if let sentence = fill(phraseID, values: values, level2: level2, pack: pack, noAction: noAction),
                   !seen.contains(sentence.t) {
                    seen.insert(sentence.t)
                    results.append(sentence)
                }
                return
            }
            let name = names[index]
            var choices = options[name] ?? []
            if let kind = kinds[name], let animal = animalName.flatMap({ values[$0] }) {
                let known = level2.facts[animal]?[kind] ?? []
                choices = known.filter { choices.contains($0) }
            }
            for value in choices {
                guard results.count < limit else { return }
                var next = values
                next[name] = value
                walk(index + 1, next)
            }
        }
        walk(0, [:])
        return results
    }
}
