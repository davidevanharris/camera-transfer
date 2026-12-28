import Foundation

// Language Animals, levels 3 to 6 for older learners (docs/language-advanced-spec.md, section 7).
// This file holds the model, the loader, the pure engine and the saved records. The screens are in
// LangAdvancedViews.swift. Nothing here throws: a missing or damaged file, section or field is read as
// empty, and a drill of a type this version does not know is skipped.
// Young children never see any of this: the feature is available only when an older age group is set.

// MARK: - Decoding helpers

extension KeyedDecodingContainer where K == LangKey {
    /// A list whose damaged entries are dropped; empty when missing.
    func advList<T: Decodable>(_ name: String) -> [T] {
        let list: [LangLossy<T>]? = try? decodeIfPresent([LangLossy<T>].self, forKey: LangKey(name))
        return (list ?? []).compactMap { $0.value }
    }

    /// One value, or nil when missing or damaged.
    func advOne<T: Decodable>(_ name: String) -> T? {
        (try? decodeIfPresent(T.self, forKey: LangKey(name))) ?? nil
    }

    /// Text that may be written as a string or as a number.
    func advText(_ name: String) -> String {
        if let s = langString(name) { return s }
        if let n = langInt64(name) { return String(n) }
        return ""
    }
}

/// A line in English and in the language: `{en, t, tr?, nq?}`. A plain string is read as both.
struct LangAdvT: Decodable, Equatable, Hashable {
    var en: String = ""
    var t: String = ""
    var tr: String = ""
    var nq: String = ""

    init(en: String = "", t: String = "", tr: String = "", nq: String = "") {
        self.en = en
        self.t = t
        self.tr = tr
        self.nq = nq
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let s = try? single.decode(String.self) {
            en = s
            t = s
            return
        }
        let c = try decoder.container(keyedBy: LangKey.self)
        en = c.langString("en") ?? ""
        t = c.langString("t") ?? ""
        tr = c.langString("tr") ?? ""
        nq = c.langString("nq") ?? ""
    }

    /// The language's text, else the English.
    var any: String { t.isEmpty ? en : t }
    var isEmpty: Bool { en.isEmpty && t.isEmpty }
}

// MARK: - The framework (advanced-framework.json)

struct LangAdvFramework: Decodable, Equatable {
    struct Band: Decodable, Equatable {
        var id: String = ""
        var en: String = ""
        var levels: [Int] = []
        var advanced: Bool = false

        init(id: String, en: String, levels: [Int], advanced: Bool) {
            self.id = id
            self.en = en
            self.levels = levels
            self.advanced = advanced
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            id = c.langString("id") ?? ""
            en = c.langString("en") ?? ""
            levels = c.advList("levels")
            advanced = c.langBool("advanced") ?? false
        }
    }

    struct Language: Decodable, Equatable {
        var levels: [Int] = []
        var track: String = ""
        var standard: String = ""
        var why: String = ""
        var afterLevel4: String = ""

        init(levels: [Int]) { self.levels = levels }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            levels = c.advList("levels")
            track = c.langString("track") ?? ""
            standard = c.langString("standard") ?? ""
            why = c.langString("why") ?? ""
            afterLevel4 = c.langString("afterLevel4") ?? ""
        }
    }

    struct CanDo: Decodable, Equatable, Identifiable {
        var id: String = ""
        var skill: String = ""
        var en: String = ""

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            id = c.langString("id") ?? ""
            skill = c.langString("skill") ?? ""
            en = c.langString("en") ?? ""
        }
    }

    struct Point: Decodable, Equatable, Identifiable {
        var id: String = ""
        var en: String = ""
        var notes: [String: String] = [:]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            id = c.langString("id") ?? ""
            en = c.langString("en") ?? ""
            let raw: [String: LangLossy<String>]? = try? c.decodeIfPresent([String: LangLossy<String>].self, forKey: LangKey("notes"))
            notes = (raw ?? [:]).compactMapValues { $0.value }
        }
    }

    struct UnitPlan: Decodable, Equatable, Identifiable {
        var id: String = ""
        var title: String = ""
        var grammar: [String] = []
        var animal: String = ""
        var habitat: String = ""
        var topic: String = ""

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            id = c.langString("id") ?? ""
            title = c.langString("title") ?? ""
            grammar = c.advList("grammar")
            animal = c.langString("animal") ?? ""
            habitat = c.langString("habitat") ?? ""
            topic = c.langString("topic") ?? ""
        }
    }

    struct Level: Decodable, Equatable {
        var level: Int = 0
        var cefr: String = ""
        var name: String = ""
        var plain: String = ""
        var audience: String = ""
        var cando: [CanDo] = []
        var grammar: [Point] = []
        var units: [UnitPlan] = []

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            level = c.langInt("level") ?? 0
            cefr = c.langString("cefr") ?? ""
            name = c.langString("name") ?? ""
            plain = c.langString("plain") ?? ""
            audience = c.langString("audience") ?? ""
            cando = c.advList("cando")
            grammar = c.advList("grammar")
            units = c.advList("units")
        }
    }

    struct ExerciseType: Decodable, Equatable {
        var id: String = ""
        var en: String = ""
        var voice: Bool = false

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            id = c.langString("id") ?? ""
            en = c.langString("en") ?? ""
            voice = c.langBool("voice") ?? false
        }
    }

    var version: Int = 0
    var honesty: [String] = []
    var bands: [Band] = []
    var languages: [String: Language] = [:]
    var levels: [Level] = []
    var exerciseTypes: [ExerciseType] = []
    /// `formKeys.<code>.<pos>`: the form keys allowed per language and part of speech ("all" for every language).
    var formKeys: [String: [String: [String]]] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        version = c.langInt("version") ?? 0
        honesty = c.advList("honesty")
        if let learner = try? c.nestedContainer(keyedBy: LangKey.self, forKey: LangKey("learner")) {
            bands = learner.advList("bands")
        }
        let langs: [String: LangLossy<Language>]? = try? c.decodeIfPresent([String: LangLossy<Language>].self, forKey: LangKey("languages"))
        languages = (langs ?? [:]).compactMapValues { $0.value }
        levels = c.advList("levels")
        exerciseTypes = c.advList("exerciseTypes")
        if let keys = try? c.nestedContainer(keyedBy: LangKey.self, forKey: LangKey("formKeys")) {
            var all: [String: [String: [String]]] = [:]
            for key in keys.allKeys {
                if let table = try? keys.decode([String: [String]].self, forKey: key) { all[key.stringValue] = table }
            }
            formKeys = all
        }
    }

    func band(_ id: String) -> Band? { bands.first { $0.id == id } }
    func level(_ n: Int) -> Level? { levels.first { $0.level == n } }
}

// MARK: - A level file (<code>.level<N>.json)

struct LangAdvSource: Decodable, Equatable {
    var id: String = ""
    var what: String = ""
    var year: String = ""

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        what = c.langString("what") ?? ""
        year = c.advText("year")
    }
}

/// A table cell: plain text or `{t, tr, nq}`.
struct LangAdvCell: Decodable, Equatable, Hashable {
    var t: String = ""
    var tr: String = ""
    var nq: String = ""

    init(t: String, tr: String = "", nq: String = "") {
        self.t = t
        self.tr = tr
        self.nq = nq
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let s = try? single.decode(String.self) {
            t = s
            return
        }
        let c = try decoder.container(keyedBy: LangKey.self)
        t = c.langString("t") ?? ""
        tr = c.langString("tr") ?? ""
        nq = c.langString("nq") ?? ""
    }
}

struct LangAdvTable: Decodable, Equatable {
    struct Row: Decodable, Equatable {
        var h: String = ""
        var cells: [LangAdvCell] = []

        init(h: String, cells: [LangAdvCell]) {
            self.h = h
            self.cells = cells
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: LangKey.self)
            h = c.langString("h") ?? ""
            cells = c.advList("cells")
        }
    }

    var caption = LangAdvT()
    var cols: [String] = []
    var rows: [Row] = []

    init(caption: LangAdvT = LangAdvT(), cols: [String] = [], rows: [Row] = []) {
        self.caption = caption
        self.cols = cols
        self.rows = rows
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        caption = c.advOne("caption") ?? LangAdvT()
        cols = c.advList("cols")
        rows = c.advList("rows")
    }

    /// The cell at row `r`, column `c`, or nil.
    func cell(_ r: Int, _ c: Int) -> LangAdvCell? {
        guard rows.indices.contains(r), rows[r].cells.indices.contains(c) else { return nil }
        return rows[r].cells[c]
    }

    /// Every cell with text, as [row, column].
    var filled: [[Int]] {
        var out: [[Int]] = []
        for (r, row) in rows.enumerated() {
            for (c, cell) in row.cells.enumerated() where !cell.t.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append([r, c])
            }
        }
        return out
    }
}

struct LangAdvExample: Decodable, Equatable, Hashable {
    var t: String = ""
    var en: String = ""
    var tr: String = ""
    var hl: [String] = []

    init(t: String, en: String = "", tr: String = "", hl: [String] = []) {
        self.t = t
        self.en = en
        self.tr = tr
        self.hl = hl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        t = c.langString("t") ?? ""
        en = c.langString("en") ?? ""
        tr = c.langString("tr") ?? ""
        hl = c.advList("hl")
    }
}

struct LangAdvGrammarEntry: Decodable, Equatable, Identifiable {
    var id: String = ""
    var title = LangAdvT()
    var explain = LangAdvT()
    var table: LangAdvTable?
    var examples: [LangAdvExample] = []
    var src: String = ""

    init(id: String, title: LangAdvT = LangAdvT(), explain: LangAdvT = LangAdvT(), table: LangAdvTable? = nil,
         examples: [LangAdvExample] = [], src: String = "") {
        self.id = id
        self.title = title
        self.explain = explain
        self.table = table
        self.examples = examples
        self.src = src
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        title = c.advOne("title") ?? LangAdvT()
        explain = c.advOne("explain") ?? LangAdvT()
        table = c.advOne("table")
        examples = c.advList("examples")
        src = c.advText("src")
    }

    /// True when the table has at least two cells to hide and check.
    var hasTable: Bool { (table?.filled.count ?? 0) >= 2 }
}

struct LangAdvWord: Decodable, Equatable, Identifiable {
    var id: String = ""
    var t: String = ""
    var en: String = ""
    var pos: String = ""
    var theme: String = ""
    /// Form key to text; true or false values are kept as "true" or "false".
    var forms: [String: String] = [:]
    var say: String = ""
    var tr: String = ""
    var st: String = ""
    var nq: String = ""
    /// Japanese: the reading in hiragana of a word written with kanji.
    var kana: String = ""
    var ex: LangAdvExample?
    var sure: Bool?

    init(id: String, t: String, en: String = "", pos: String = "", theme: String = "", forms: [String: String] = [:],
         say: String = "", tr: String = "") {
        self.id = id
        self.t = t
        self.en = en
        self.pos = pos
        self.theme = theme
        self.forms = forms
        self.say = say
        self.tr = tr
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        t = c.langString("t") ?? ""
        en = c.langString("en") ?? ""
        pos = c.langString("pos") ?? ""
        theme = c.langString("theme") ?? c.langString("group") ?? ""
        kana = c.langString("kana") ?? ""
        let raw: [String: LangJSON]? = try? c.decodeIfPresent([String: LangJSON].self, forKey: LangKey("forms"))
        var kept: [String: String] = [:]
        for (key, value) in raw ?? [:] {
            switch value {
            case .string(let s): kept[key] = s
            case .bool(let b): kept[key] = b ? "true" : "false"
            case .int(let n): kept[key] = String(n)
            default: break
            }
        }
        forms = kept
        say = c.langString("say") ?? ""
        tr = c.langString("tr") ?? ""
        st = c.langString("st") ?? ""
        nq = c.langString("nq") ?? ""
        ex = c.advOne("ex")
        sure = c.langBool("sure")
    }
}

struct LangAdvGloss: Decodable, Equatable {
    var a: String = ""
    var en: String = ""
    var w: String = ""
    var n = LangAdvT()

    init(a: String, en: String, w: String = "", n: LangAdvT = LangAdvT()) {
        self.a = a
        self.en = en
        self.w = w
        self.n = n
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        a = c.langString("a") ?? ""
        en = c.langString("en") ?? ""
        w = c.langString("w") ?? ""
        n = c.advOne("n") ?? LangAdvT()
    }
}

/// What a reading question expects.
enum LangAdvQAnswer: Equatable {
    case index(Int)
    case truth(Bool)
    case order([Int])
    case texts([String])
    case none
}

struct LangAdvQuestion: Decodable, Equatable, Identifiable {
    var id: String = ""
    /// choice, truefalse, order or short.
    var type: String = ""
    var q = LangAdvT()
    var options: [String] = []
    var items: [String] = []
    var answer: LangAdvQAnswer = .none
    /// The paragraph that holds the answer, for "Show me where"; nil when not given.
    var whereAt: Int?

    init(id: String, type: String, q: LangAdvT = LangAdvT(), options: [String] = [], items: [String] = [],
         answer: LangAdvQAnswer, whereAt: Int? = nil) {
        self.id = id
        self.type = type
        self.q = q
        self.options = options
        self.items = items
        self.answer = answer
        self.whereAt = whereAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        type = c.langString("type") ?? ""
        q = c.advOne("q") ?? LangAdvT()
        options = c.advList("options")
        items = c.advList("items")
        whereAt = c.langInt("where")
        let raw: LangJSON = c.advOne("answer") ?? .null
        switch raw {
        case .bool(let b): answer = .truth(b)
        case .int, .number: answer = raw.intValue.map { .index($0) } ?? .none
        case .array(let list):
            let ints = list.compactMap { $0.intValue }
            let texts = list.compactMap { $0.stringValue }
            if type == "order" || (!ints.isEmpty && texts.isEmpty) {
                answer = .order(ints)
            } else {
                answer = .texts(texts)
            }
        case .string(let s): answer = .texts([s])
        default: answer = .none
        }
    }
}

struct LangAdvFact: Decodable, Equatable {
    var claim: String = ""
    var src: String = ""
    var year: String = ""

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        claim = c.langString("claim") ?? ""
        src = c.advText("src")
        year = c.advText("year")
    }
}

struct LangAdvText: Decodable, Equatable, Identifiable {
    var id: String = ""
    var kind: String = ""
    var title = LangAdvT()
    var body: [String] = []
    var gloss: [LangAdvGloss] = []
    var questions: [LangAdvQuestion] = []
    var facts: [LangAdvFact] = []
    var invented: Bool = false
    var who: [String] = []
    /// Data notes only.
    var table: LangAdvTable?
    /// Romanised paragraphs (Russian, Hebrew), when given.
    var tr: [String] = []
    /// Chinese and Japanese: each paragraph cut into pieces that join back to it exactly.
    var tok: [[String]] = []
    /// Japanese: a kana line per paragraph, when given.
    var kana: [String] = []

    init(id: String, kind: String = "reading", title: LangAdvT = LangAdvT(), body: [String], gloss: [LangAdvGloss] = [],
         questions: [LangAdvQuestion] = [], invented: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.gloss = gloss
        self.questions = questions
        self.invented = invented
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        kind = c.langString("kind") ?? ""
        title = c.advOne("title") ?? LangAdvT()
        body = c.advList("body")
        gloss = c.advList("gloss")
        questions = c.advList("questions")
        facts = c.advList("facts")
        invented = c.langBool("invented") ?? false
        who = c.advList("who")
        table = c.advOne("table")
        tr = c.advList("tr")
        tok = c.advList("tok")
        kana = c.advList("kana")
    }
}

struct LangAdvWriting: Decodable, Equatable, Identifiable {
    var id: String = ""
    var kind: String = ""
    var prompt = LangAdvT()
    /// [fewest, most] words wanted; may be empty.
    var words: [Int] = []
    /// Chinese and Japanese: [fewest, most] characters wanted; may be empty.
    var chars: [Int] = []
    var checklist: [LangAdvT] = []
    var useful: [LangAdvT] = []
    var lookWords: [String] = []
    var lookGrammar: [String] = []
    var model = LangAdvT()

    init(id: String, prompt: LangAdvT = LangAdvT(), words: [Int] = [], checklist: [LangAdvT] = [],
         lookWords: [String] = [], model: LangAdvT = LangAdvT()) {
        self.id = id
        self.prompt = prompt
        self.words = words
        self.checklist = checklist
        self.lookWords = lookWords
        self.model = model
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        kind = c.langString("kind") ?? ""
        prompt = c.advOne("prompt") ?? LangAdvT()
        words = c.advList("words")
        chars = c.advList("chars")
        checklist = c.advList("checklist")
        useful = c.advList("useful")
        if let look = try? c.nestedContainer(keyedBy: LangKey.self, forKey: LangKey("look")) {
            lookWords = look.advList("words")
            lookGrammar = look.advList("g")
        }
        model = c.advOne("model") ?? LangAdvT()
    }
}

// MARK: Drills

struct LangAdvCloze: Decodable, Equatable {
    var id = ""
    var t = ""
    var en = ""
    var tr = ""
    var answers: [[String]] = []
    var options: [String] = []
    var g = ""
    var w = ""

    init(id: String, t: String, en: String = "", answers: [[String]], options: [String] = [], g: String = "", w: String = "") {
        self.id = id
        self.t = t
        self.en = en
        self.answers = answers
        self.options = options
        self.g = g
        self.w = w
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        t = c.langString("t") ?? ""
        en = c.langString("en") ?? ""
        tr = c.langString("tr") ?? ""
        answers = c.advList("answers")
        options = c.advList("options")
        g = c.langString("g") ?? ""
        w = c.langString("w") ?? ""
    }
}

struct LangAdvReorder: Decodable, Equatable {
    var id = ""
    var tokens: [String] = []
    var accept: [[Int]] = []
    var en = ""
    var tr = ""
    var g = ""

    init(id: String, tokens: [String], accept: [[Int]], en: String = "") {
        self.id = id
        self.tokens = tokens
        self.accept = accept
        self.en = en
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        tokens = c.advList("tokens")
        accept = c.advList("accept")
        en = c.langString("en") ?? ""
        tr = c.langString("tr") ?? ""
        g = c.langString("g") ?? ""
    }
}

struct LangAdvPair: Equatable, Hashable {
    var left: String
    var right: String
}

struct LangAdvMatch: Decodable, Equatable {
    var id = ""
    var kind = ""
    var pairs: [LangAdvPair] = []
    var words: [String] = []

    init(id: String, kind: String = "word-en", pairs: [LangAdvPair]) {
        self.id = id
        self.kind = kind
        self.pairs = pairs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        kind = c.langString("kind") ?? ""
        let raw: [[String]] = c.advList("pairs")
        pairs = raw.compactMap { $0.count >= 2 ? LangAdvPair(left: $0[0], right: $0[1]) : nil }
        words = c.advList("words")
    }
}

struct LangAdvTableDrill: Decodable, Equatable {
    var id = ""
    var grammar = ""
    /// Cells to hide, as [row, column]. Empty in the file when `hideCount` is used; filled by the engine.
    var hide: [[Int]] = []
    var hideCount = 0
    /// Filled by the engine from the unit's grammar entry.
    var table: LangAdvTable?
    var title = LangAdvT()

    init(id: String, grammar: String, hide: [[Int]] = [], hideCount: Int = 0, table: LangAdvTable? = nil, title: LangAdvT = LangAdvT()) {
        self.id = id
        self.grammar = grammar
        self.hide = hide
        self.hideCount = hideCount
        self.table = table
        self.title = title
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        grammar = c.langString("grammar") ?? ""
        hide = c.advList("hide")
        hideCount = c.langInt("hideCount") ?? 0
    }
}

struct LangAdvFormsDrill: Decodable, Equatable {
    var id = ""
    var word = ""
    var ask: [String] = []
    /// Filled by the engine from the unit's words.
    var resolved: LangAdvWord?

    init(id: String, word: String, ask: [String], resolved: LangAdvWord? = nil) {
        self.id = id
        self.word = word
        self.ask = ask
        self.resolved = resolved
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        word = c.langString("word") ?? ""
        ask = c.advList("ask")
    }
}

struct LangAdvNear: Decodable, Equatable {
    var t = ""
    var note = LangAdvT()

    init(t: String, note: LangAdvT = LangAdvT()) {
        self.t = t
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        t = c.langString("t") ?? ""
        note = c.advOne("note") ?? LangAdvT()
    }
}

/// translate, rephrase and transform share one shape.
struct LangAdvTranslate: Decodable, Equatable {
    var id = ""
    /// "en" or "t": which side the prompt is in (translate only).
    var from = "en"
    var prompt = ""
    var instruction = LangAdvT()
    var accept: [String] = []
    var near: [LangAdvNear] = []
    var en = ""
    var g = ""

    init(id: String, from: String = "en", prompt: String, instruction: LangAdvT = LangAdvT(), accept: [String], near: [LangAdvNear] = []) {
        self.id = id
        self.from = from
        self.prompt = prompt
        self.instruction = instruction
        self.accept = accept
        self.near = near
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        from = c.langString("from") ?? "en"
        prompt = c.langString("prompt") ?? ""
        instruction = c.advOne("instruction") ?? LangAdvT()
        accept = c.advList("accept")
        near = c.advList("near")
        en = c.langString("en") ?? ""
        g = c.langString("g") ?? ""
    }
}

struct LangAdvFix: Decodable, Equatable {
    var id = ""
    var t = ""
    var accept: [String] = []
    var whereAt: [Int] = []
    var why = LangAdvT()
    var g = ""

    init(id: String, t: String, accept: [String], why: LangAdvT = LangAdvT()) {
        self.id = id
        self.t = t
        self.accept = accept
        self.why = why
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        t = c.langString("t") ?? ""
        accept = c.advList("accept")
        whereAt = c.advList("where")
        why = c.advOne("why") ?? LangAdvT()
        g = c.langString("g") ?? ""
    }
}

/// dictation, and the look-cover-write items made from it.
struct LangAdvDictation: Decodable, Equatable {
    var id = ""
    var t = ""
    var tr = ""
    var en = ""
    var accept: [String] = []
    var g = ""
    /// For an English spelling item turned into look-cover-write: the word id.
    var w = ""

    init(id: String, t: String, en: String = "", accept: [String] = [], w: String = "") {
        self.id = id
        self.t = t
        self.en = en
        self.accept = accept
        self.w = w
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        t = c.langString("t") ?? ""
        tr = c.langString("tr") ?? ""
        en = c.langString("en") ?? ""
        accept = c.advList("accept")
        g = c.langString("g") ?? ""
    }
}

struct LangAdvMinPair: Decodable, Equatable {
    var id = ""
    var a = LangAdvT()
    var b = LangAdvT()
    /// 0 for a, 1 for b: picked by the engine and spoken.
    var spoken = 0

    init(id: String, a: LangAdvT, b: LangAdvT, spoken: Int = 0) {
        self.id = id
        self.a = a
        self.b = b
        self.spoken = spoken
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        a = c.advOne("a") ?? LangAdvT()
        b = c.advOne("b") ?? LangAdvT()
    }
}

struct LangAdvListen: Decodable, Equatable {
    var id = ""
    var t = ""
    var tr = ""
    var en = ""
    var q = LangAdvT()
    var options: [String] = []
    var answer = 0
    /// True when there is no voice: the sentence is shown and read instead.
    var asText = false

    init(id: String, t: String, q: LangAdvT = LangAdvT(), options: [String], answer: Int, asText: Bool = false) {
        self.id = id
        self.t = t
        self.q = q
        self.options = options
        self.answer = answer
        self.asText = asText
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        t = c.langString("t") ?? ""
        tr = c.langString("tr") ?? ""
        en = c.langString("en") ?? ""
        q = c.advOne("q") ?? LangAdvT()
        options = c.advList("options")
        answer = c.langInt("answer") ?? 0
    }
}

struct LangAdvSpell: Decodable, Equatable {
    var id = ""
    var word = ""
    var resolved: LangAdvWord?

    init(id: String, word: String, resolved: LangAdvWord? = nil) {
        self.id = id
        self.word = word
        self.resolved = resolved
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        word = c.langString("word") ?? ""
    }
}

/// One drill, by its `type`. An unknown type fails to decode, so a lossy list skips it.
enum LangAdvDrill: Decodable, Equatable {
    case cloze(LangAdvCloze)
    case reorder(LangAdvReorder)
    case match(LangAdvMatch)
    case table(LangAdvTableDrill)
    case forms(LangAdvFormsDrill)
    case translate(LangAdvTranslate)
    case rephrase(LangAdvTranslate)
    case transform(LangAdvTranslate)
    case fix(LangAdvFix)
    case dictation(LangAdvDictation)
    case lookcover(LangAdvDictation)
    case minpair(LangAdvMinPair)
    case listen(LangAdvListen)
    case spell(LangAdvSpell)

    struct Unknown: Error {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        switch c.langString("type") ?? "" {
        case "cloze": self = .cloze(try LangAdvCloze(from: decoder))
        case "reorder": self = .reorder(try LangAdvReorder(from: decoder))
        case "match": self = .match(try LangAdvMatch(from: decoder))
        case "table": self = .table(try LangAdvTableDrill(from: decoder))
        case "forms": self = .forms(try LangAdvFormsDrill(from: decoder))
        case "translate": self = .translate(try LangAdvTranslate(from: decoder))
        case "rephrase": self = .rephrase(try LangAdvTranslate(from: decoder))
        case "transform": self = .transform(try LangAdvTranslate(from: decoder))
        case "fix": self = .fix(try LangAdvFix(from: decoder))
        case "dictation": self = .dictation(try LangAdvDictation(from: decoder))
        case "lookcover": self = .lookcover(try LangAdvDictation(from: decoder))
        case "minpair": self = .minpair(try LangAdvMinPair(from: decoder))
        case "listen": self = .listen(try LangAdvListen(from: decoder))
        case "spell": self = .spell(try LangAdvSpell(from: decoder))
        default: throw Unknown()
        }
    }

    var type: String {
        switch self {
        case .cloze: return "cloze"
        case .reorder: return "reorder"
        case .match: return "match"
        case .table: return "table"
        case .forms: return "forms"
        case .translate: return "translate"
        case .rephrase: return "rephrase"
        case .transform: return "transform"
        case .fix: return "fix"
        case .dictation: return "dictation"
        case .lookcover: return "lookcover"
        case .minpair: return "minpair"
        case .listen: return "listen"
        case .spell: return "spell"
        }
    }

    var id: String {
        switch self {
        case .cloze(let d): return d.id
        case .reorder(let d): return d.id
        case .match(let d): return d.id
        case .table(let d): return d.id
        case .forms(let d): return d.id
        case .translate(let d), .rephrase(let d), .transform(let d): return d.id
        case .fix(let d): return d.id
        case .dictation(let d), .lookcover(let d): return d.id
        case .minpair(let d): return d.id
        case .listen(let d): return d.id
        case .spell(let d): return d.id
        }
    }

    /// The grammar point the drill practises, or "".
    var grammarID: String {
        switch self {
        case .cloze(let d): return d.g
        case .reorder(let d): return d.g
        case .table(let d): return d.grammar
        case .translate(let d), .rephrase(let d), .transform(let d): return d.g
        case .fix(let d): return d.g
        case .dictation(let d), .lookcover(let d): return d.g
        default: return ""
        }
    }

    /// The word the drill practises, or "".
    var wordID: String {
        switch self {
        case .cloze(let d): return d.w
        case .forms(let d): return d.word
        case .spell(let d): return d.word
        case .lookcover(let d): return d.w
        default: return ""
        }
    }

    /// True for the types that need the device voice.
    var needsVoice: Bool {
        switch self {
        case .dictation, .minpair, .spell: return true
        case .listen(let d): return !d.asText
        default: return false
        }
    }
}

struct LangAdvUnit: Decodable, Equatable, Identifiable {
    var id: String = ""
    var title = LangAdvT()
    var animal: String = ""
    var habitat: String = ""
    var can: [String] = []
    var topic: String = ""
    var grammar: [LangAdvGrammarEntry] = []
    var words: [LangAdvWord] = []
    var texts: [LangAdvText] = []
    var drills: [LangAdvDrill] = []
    var writing: [LangAdvWriting] = []

    init(id: String, title: LangAdvT = LangAdvT(), grammar: [LangAdvGrammarEntry] = [], words: [LangAdvWord] = [],
         texts: [LangAdvText] = [], drills: [LangAdvDrill] = [], writing: [LangAdvWriting] = []) {
        self.id = id
        self.title = title
        self.grammar = grammar
        self.words = words
        self.texts = texts
        self.drills = drills
        self.writing = writing
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        title = c.advOne("title") ?? LangAdvT()
        animal = c.langString("animal") ?? ""
        habitat = c.langString("habitat") ?? ""
        can = c.advList("can")
        topic = c.langString("topic") ?? ""
        grammar = c.advList("grammar")
        words = c.advList("words")
        texts = c.advList("texts")
        drills = c.advList("drills")
        writing = c.advList("writing")
    }
}

struct LangLevelFile: Decodable, Equatable {
    var version: Int = 0
    var level: Int = 0
    var code: String = ""
    var cefr: String = ""
    var reviewed: Bool = false
    var about: String = ""
    var src: [LangAdvSource] = []
    var placement: [LangAdvDrill] = []
    var units: [LangAdvUnit] = []
    /// Extra everyday words some files carry outside the units.
    var core: [LangAdvWord] = []

    init(version: Int = 1, level: Int, code: String, units: [LangAdvUnit] = [], placement: [LangAdvDrill] = []) {
        self.version = version
        self.level = level
        self.code = code
        self.units = units
        self.placement = placement
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        version = c.langInt("version") ?? 0
        level = c.langInt("level") ?? 0
        code = c.langString("code") ?? ""
        cefr = c.langString("cefr") ?? ""
        reviewed = c.langBool("reviewed") ?? false
        about = c.langString("about") ?? ""
        src = c.advList("src")
        placement = c.advList("placement")
        units = c.advList("units")
        core = c.advList("core")
    }

    func unit(_ id: String) -> LangAdvUnit? { units.first { $0.id == id } }

    func source(_ id: String) -> LangAdvSource? { src.first { $0.id == id } }
}

// MARK: - Engine values

enum LangAdvResult: String, Equatable {
    case right, helped, wrong
    /// The app does not know this answer: the learner compares and judges it.
    case judge

    /// As the progress store keeps it (a judged answer is never stored as such).
    var stored: LangResult {
        switch self {
        case .right: return .right
        case .helped: return .helped
        case .wrong, .judge: return .wrong
        }
    }
}

/// What the learner gave.
enum LangAdvAnswer: Equatable {
    /// One typed text.
    case text(String)
    /// One text per gap, per hidden cell or per asked form, in order.
    case texts([String])
    /// Token order (reorder) or item order (reading questions).
    case order([Int])
    /// A chosen option; for true or false, 1 is true and 0 is false.
    case index(Int)
    /// Match: for each left side in order, the index of the right side chosen.
    case pairs([Int])
}

struct LangAdvCheck: Equatable {
    var result: LangAdvResult
    /// The accepted answer(s) to show beside the learner's; "" when there is nothing to show.
    var show: String = ""
    /// "Check the accents", a near-miss note or the reason for a fix.
    var note: String = ""
    /// Dictation: where the learner's text first differs, in characters; nil when it does not.
    var firstDifference: Int?
}

struct LangAdvWordRef: Equatable {
    /// 1 to 6.
    var level: Int
    var word: LangAdvWord
    /// The progress key: "v<N>:<id>" for levels 3 to 6, "w:<id>" for levels 1 and 2.
    var key: String
}

struct LangAdvWordIndex: Equatable {
    var byText: [String: LangAdvWordRef] = [:]
    var byID: [String: LangAdvWordRef] = [:]

    func lookup(_ text: String, code: String) -> LangAdvWordRef? {
        byText[LangAdvanced.fold(LangAdvanced.normalise(text, code: code), code: code)]
    }
}

struct LangAdvGlossHit: Equatable {
    /// The text as it stands where it was tapped.
    var surface: String
    var en: String
    /// The dictionary form, when known.
    var base: String = ""
    var note: String = ""
    var wordKey: String?
    var say: String = ""
}

struct LangAdvGrammarHit: Equatable, Identifiable {
    var level: Int
    var unitID: String
    var pointID: String
    var title: LangAdvT
    /// The full entry from a level file; nil when only the framework's line is known.
    var entry: LangAdvGrammarEntry?
    var note: String = ""
    var id: String { "\(level):\(pointID)" }
}

struct LangAdvMirror: Equatable {
    var words: Int
    /// [fewest, most] wanted, or empty.
    var range: [Int]
    var used: [String]
    var longest: [String]
    var repeated: [String]
    /// "words", or "chars" in Chinese and Japanese.
    var unit: String = "words"
}

/// The level check for older learners (spec 2.2).
struct LangAdvPlacementState: Codable, Equatable {
    /// The levels offered, lowest first.
    var levels: [Int]
    var level: Int
    var asked: Int = 0
    var rightRun: Int = 0
    var missRun: Int = 0
    /// Items answered since the level last moved.
    var held: Int = 0
    var done: Bool = false

    /// `levels` are the study levels offered (3 and up); 2 is added and stands for "levels 1 and 2".
    init(levels: [Int], start: Int) {
        let sorted = Array(Set([2] + levels.filter { $0 >= 3 && $0 <= 6 })).sorted()
        self.levels = sorted
        level = sorted.contains(start) ? start : sorted[sorted.count > 1 ? 1 : 0]
        done = level == 2
    }
}

/// A seeded generator, so sets and tests can be repeated.
struct LangAdvRNG: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - The engine (pure)

enum LangAdvanced {
    static let bandIDs = ["u11", "s1", "s2", "ug", "gr"]
    static let olderBands = ["s1", "s2", "ug", "gr"]

    /// Used when the framework file is missing: the same table as the framework's `learner.bands`.
    static let defaultBandLevels: [String: [Int]] = [
        "u11": [1, 2], "s1": [1, 2, 3, 4], "s2": [1, 2, 3, 4, 5], "ug": [1, 2, 3, 4, 5, 6], "gr": [1, 2, 3, 4, 5, 6],
    ]
    static let defaultBandNames: [String: String] = [
        "u11": "Under 11", "s1": "11 to 13", "s2": "14 to 17", "ug": "University", "gr": "Graduate",
    ]
    /// Used when the framework file is missing: `languages.<code>.levels`.
    static let defaultLanguageLevels: [String: [Int]] = [
        "en": [3, 4, 5, 6], "es": [3, 4, 5, 6], "fr": [3, 4, 5, 6], "pt": [3, 4, 5, 6], "ru": [3, 4, 5, 6],
        "it": [3, 4, 5, 6], "he": [3, 4, 5, 6], "bzj": [3, 4],
        "zh": [3, 4, 5, 6], "hi": [3, 4, 5, 6], "ar": [3, 4, 5, 6], "bn": [3, 4, 5, 6], "id": [3, 4, 5, 6], "ur": [3, 4, 5, 6],
        "de": [3, 4, 5, 6], "ja": [3, 4, 5, 6], "pcm": [3, 4], "arz": [3, 4], "mr": [3, 4, 5, 6], "vi": [3, 4, 5, 6],
        "te": [3, 4, 5, 6], "ha": [3, 4, 5, 6], "tr": [3, 4, 5, 6],
    ]
    /// The plain subtitles, when the framework is missing.
    static let defaultPlain: [Int: String] = [
        3: "Everyday language", 4: "Telling, explaining, giving reasons", 5: "Articles and argument",
        6: "Graduate reading and writing",
    ]

    static func bandName(_ band: String, framework: LangAdvFramework?) -> String {
        if let name = framework?.band(band)?.en, !name.isEmpty { return name }
        return defaultBandNames[band] ?? band
    }

    static func plain(_ level: Int, framework: LangAdvFramework?) -> String {
        if let text = framework?.level(level)?.plain, !text.isEmpty { return text }
        return defaultPlain[level] ?? ""
    }

    /// Every level (1 to 6) this age group may see in this language, lowest first, as the web's
    /// `offeredLevels`: a level is offered only if the band and the language both list it. Under 11 (or no
    /// band) is always [1, 2]; Belize Kriol never goes above 4.
    static func offeredLevels(band: String, code: String, framework: LangAdvFramework?) -> [Int] {
        guard olderBands.contains(band) else { return [1, 2] }
        let bandLevels: [Int]
        if let found = framework?.band(band), !found.levels.isEmpty {
            bandLevels = found.levels
        } else {
            bandLevels = defaultBandLevels[band] ?? [1, 2]
        }
        let langLevels = framework?.languages[code]?.levels ?? defaultLanguageLevels[code] ?? []
        var out: [Int] = []
        for n in bandLevels where (1...6).contains(n) && !out.contains(n) {
            if n <= 2 { out.append(n); continue }
            guard langLevels.contains(n) else { continue }
            if stopAtFour.contains(code) && n > 4 { continue }
            out.append(n)
        }
        return out.sorted()
    }

    /// The order of the track screen: study levels (3 and up) only; Graduate lists level 6 first, everyone
    /// else lowest first.
    static func trackOrder(band: String, levels: [Int]) -> [Int] {
        let list = levels.filter { $0 >= 3 }.sorted()
        return band == "gr" ? list.reversed() : list
    }

    /// The study levels (3 to 6) to list, in track order; empty for under 11.
    static func studyLevels(band: String, code: String, framework: LangAdvFramework?) -> [Int] {
        trackOrder(band: band, levels: offeredLevels(band: band, code: code, framework: framework))
    }

    // MARK: Normalising

    /// The rules of the framework's `answerRules.normalise`.
    static func normalise(_ text: String, code: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            let v = scalar.value
            switch v {
            case 0x2018, 0x2019, 0x201A, 0x201B, 0x02BC, 0x0060, 0x00B4, 0x2032:
                scalars.append("'")
                continue
            case 0x201C, 0x201D, 0x201E, 0x201F, 0x00AB, 0x00BB, 0x2033:
                scalars.append("\"")
                continue
            case 0x00A0, 0x2009, 0x202F:
                scalars.append(" ")
                continue
            default:
                break
            }
            if code == "ru" {
                if v == 0x0301 || v == 0x0300 { continue }
                if v == 0x0451 { scalars.append("е"); continue }
                if v == 0x0401 { scalars.append("Е"); continue }
            }
            if code == "he" {
                if v == 0x05BE { scalars.append("-"); continue }
                if (0x0591...0x05C7).contains(v) && v != 0x05C0 && v != 0x05C3 && v != 0x05C6 { continue }
            }
            if code == "es" && (v == 0x00BF || v == 0x00A1) { continue }
            scalars.append(scalar)
        }
        var s = scriptRules(String(scalars), code: code).lowercased()
        s = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        while let last = s.last, ".!?…。．！？؟۔।॥".contains(last) {
            s.removeLast()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        if LangScript.noSpaces(code) { s = s.filter { !$0.isWhitespace } }
        return s
    }

    /// Accents and other marks removed (for "helped: check the accents" and for search).
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }

    private enum Match { case exact, accents, none }

    private static func compare(_ given: String, _ accepted: [String], code: String) -> Match {
        let g = normalise(given, code: code)
        guard !g.isEmpty else {
            // A gap whose answer is only a punctuation mark that normalising drops (Spanish ¿, final 。 or ؟):
            // compare the marks themselves.
            let mark: (String) -> String = { $0.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace } }
            let gm = mark(given)
            guard !gm.isEmpty else { return .none }
            return accepted.contains(where: { normalise($0, code: code).isEmpty && mark($0) == gm }) ? .exact : .none
        }
        let wanted = accepted.map { normalise($0, code: code) }
        if wanted.contains(g) { return .exact }
        if code == "vi", wanted.contains(where: { viTones($0) == viTones(g) }) { return .exact }
        let gf = fold(g, code: code)
        if wanted.contains(where: { fold($0, code: code) == gf }) { return .accents }
        if code == "de", wanted.contains(where: { fold(germanSpelled($0)) == fold(germanSpelled(g)) }) { return .accents }
        return .none
    }

    /// The accepted form that the learner's text matches once accents are ignored, else the first one.
    private static func shown(_ given: String, _ accepted: [String], code: String) -> String {
        let gf = fold(normalise(given, code: code), code: code)
        return accepted.first(where: { fold(normalise($0, code: code), code: code) == gf }) ?? accepted.first ?? ""
    }

    static let accentNote = "Check the accents"

    /// Several parts (gaps, hidden cells, asked forms), each against its own accepted list.
    private static func checkParts(_ given: [String], _ accepted: [[String]], code: String, joiner: String = " · ") -> LangAdvCheck {
        guard !accepted.isEmpty else { return LangAdvCheck(result: .wrong) }
        var worst = Match.exact
        for (i, list) in accepted.enumerated() {
            let answer = i < given.count ? given[i] : ""
            switch compare(answer, list, code: code) {
            case .exact: break
            case .accents: if worst == .exact { worst = .accents }
            case .none: worst = .none
            }
        }
        let show = accepted.enumerated().map { i, list in shown(i < given.count ? given[i] : "", list, code: code) }.joined(separator: joiner)
        switch worst {
        case .exact: return LangAdvCheck(result: .right, show: show)
        case .accents: return LangAdvCheck(result: .helped, show: show, note: helpedNote(code))
        case .none: return LangAdvCheck(result: .wrong, show: show)
        }
    }

    private static func texts(_ answer: LangAdvAnswer) -> [String] {
        switch answer {
        case .text(let s): return [s]
        case .texts(let list): return list
        default: return []
        }
    }

    /// Where two texts first differ, in characters of the learner's text; nil when equal.
    static func firstDifference(_ given: String, _ wanted: String) -> Int? {
        let a = Array(given)
        let b = Array(wanted)
        for i in 0..<min(a.count, b.count) where a[i] != b[i] { return i }
        return a.count == b.count ? nil : min(a.count, b.count)
    }

    /// Checks one answer on the device. Translations the app does not know come back as `.judge`: the app
    /// never says an unlisted translation is wrong.
    static func checkAnswer(_ drill: LangAdvDrill, given: LangAdvAnswer, code: String) -> LangAdvCheck {
        switch drill {
        case .cloze(let d):
            if case .index(let i) = given {
                let pick = d.options.indices.contains(i) ? d.options[i] : ""
                return checkParts([pick], d.answers, code: code)
            }
            return checkParts(texts(given), d.answers, code: code)

        case .reorder(let d):
            let show = d.accept.first.map { order in order.compactMap { d.tokens.indices.contains($0) ? d.tokens[$0] : nil }.joined(separator: LangScript.noSpaces(code) ? "" : " ") } ?? ""
            guard case .order(let order) = given else { return LangAdvCheck(result: .wrong, show: show) }
            if d.accept.contains(order) { return LangAdvCheck(result: .right, show: show) }
            // Two tokens with the same text may stand in either place.
            let words = order.compactMap { d.tokens.indices.contains($0) ? normalise(d.tokens[$0], code: code) : nil }
            for accepted in d.accept {
                let wanted = accepted.compactMap { d.tokens.indices.contains($0) ? normalise(d.tokens[$0], code: code) : nil }
                if wanted == words { return LangAdvCheck(result: .right, show: show) }
            }
            return LangAdvCheck(result: .wrong, show: show)

        case .match(let d):
            let show = d.pairs.map { "\($0.left) = \($0.right)" }.joined(separator: "\n")
            guard case .pairs(let chosen) = given, chosen.count == d.pairs.count else { return LangAdvCheck(result: .wrong, show: show) }
            for (i, pick) in chosen.enumerated() {
                guard d.pairs.indices.contains(pick) else { return LangAdvCheck(result: .wrong, show: show) }
                // Right sides that read the same after normalising count as the same choice.
                if normalise(d.pairs[pick].right, code: code) != normalise(d.pairs[i].right, code: code) {
                    return LangAdvCheck(result: .wrong, show: show)
                }
            }
            return LangAdvCheck(result: .right, show: show)

        case .table(let d):
            guard let table = d.table else { return LangAdvCheck(result: .wrong) }
            let wanted: [[String]] = d.hide.map { pos in
                guard pos.count >= 2, let cell = table.cell(pos[0], pos[1]) else { return [""] }
                return [cell.t]
            }
            return checkParts(texts(given), wanted, code: code)

        case .forms(let d):
            guard let word = d.resolved else { return LangAdvCheck(result: .wrong) }
            let wanted: [[String]] = d.ask.map { key in
                let value = word.forms[key] ?? ""
                // "a / b" lists two accepted forms.
                return value.components(separatedBy: " / ").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            return checkParts(texts(given), wanted, code: code)

        case .translate(let d), .rephrase(let d), .transform(let d):
            let answer = texts(given).first ?? ""
            let accepted = d.accept.joined(separator: "\n")
            switch compare(answer, d.accept, code: code) {
            case .exact: return LangAdvCheck(result: .right, show: shown(answer, d.accept, code: code))
            case .accents: return LangAdvCheck(result: .helped, show: shown(answer, d.accept, code: code), note: helpedNote(code))
            case .none: break
            }
            let g = normalise(answer, code: code)
            if let near = d.near.first(where: { !g.isEmpty && fold(normalise($0.t, code: code)) == fold(g) }) {
                return LangAdvCheck(result: .helped, show: accepted, note: near.note.en.isEmpty ? near.note.t : near.note.en)
            }
            return LangAdvCheck(result: .judge, show: accepted)

        case .fix(let d):
            let answer = texts(given).first ?? ""
            let why = d.why.en.isEmpty ? d.why.t : d.why.en
            switch compare(answer, d.accept, code: code) {
            case .exact: return LangAdvCheck(result: .right, show: shown(answer, d.accept, code: code), note: why)
            case .accents: return LangAdvCheck(result: .helped, show: shown(answer, d.accept, code: code), note: helpedNote(code))
            case .none: return LangAdvCheck(result: .wrong, show: d.accept.first ?? "", note: why)
            }

        case .dictation(let d), .lookcover(let d):
            let answer = texts(given).first ?? ""
            let accepted = [d.t] + d.accept
            switch compare(answer, accepted, code: code) {
            case .exact: return LangAdvCheck(result: .right, show: d.t)
            case .accents: return LangAdvCheck(result: .helped, show: d.t, note: helpedNote(code))
            case .none:
                return LangAdvCheck(result: .wrong, show: d.t,
                                    firstDifference: firstDifference(normalise(answer, code: code), normalise(d.t, code: code)))
            }

        case .spell(let d):
            let wanted = d.resolved?.t ?? ""
            let answer = texts(given).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let tricky = d.resolved?.forms["tricky"] ?? ""
            if !wanted.isEmpty && answer == wanted { return LangAdvCheck(result: .right, show: wanted, note: tricky) }
            return LangAdvCheck(result: .wrong, show: wanted, note: tricky, firstDifference: firstDifference(answer, wanted))

        case .minpair(let d):
            let spoken = d.spoken == 1 ? d.b : d.a
            guard case .index(let i) = given else { return LangAdvCheck(result: .wrong, show: spoken.t) }
            return LangAdvCheck(result: i == d.spoken ? .right : .wrong, show: spoken.t)

        case .listen(let d):
            let show = d.options.indices.contains(d.answer) ? d.options[d.answer] : ""
            guard case .index(let i) = given else { return LangAdvCheck(result: .wrong, show: show) }
            return LangAdvCheck(result: i == d.answer ? .right : .wrong, show: show)
        }
    }

    /// Checks a reading question.
    static func checkQuestion(_ q: LangAdvQuestion, given: LangAdvAnswer, code: String) -> LangAdvCheck {
        switch q.answer {
        case .index(let wanted):
            let show = q.options.indices.contains(wanted) ? q.options[wanted] : ""
            if case .index(let i) = given, i == wanted { return LangAdvCheck(result: .right, show: show) }
            return LangAdvCheck(result: .wrong, show: show)
        case .truth(let wanted):
            let show = wanted ? "True" : "False"
            if case .index(let i) = given, (i == 1) == wanted { return LangAdvCheck(result: .right, show: show) }
            return LangAdvCheck(result: .wrong, show: show)
        case .order(let wanted):
            let show = wanted.compactMap { q.items.indices.contains($0) ? q.items[$0] : nil }.joined(separator: " → ")
            if case .order(let order) = given, order == wanted { return LangAdvCheck(result: .right, show: show) }
            return LangAdvCheck(result: .wrong, show: show)
        case .texts(let accepted):
            let answer = texts(given).first ?? ""
            switch compare(answer, accepted, code: code) {
            case .exact: return LangAdvCheck(result: .right, show: shown(answer, accepted, code: code))
            case .accents: return LangAdvCheck(result: .helped, show: shown(answer, accepted, code: code), note: helpedNote(code))
            case .none: return LangAdvCheck(result: .judge, show: accepted.joined(separator: "\n"))
            }
        case .none:
            return LangAdvCheck(result: .judge)
        }
    }

    // MARK: Generated drills

    /// Form keys that describe a word rather than ask for a form.
    static let notAsked: Set<String> = ["g", "anim", "asp", "pair", "binyan", "root", "family", "syll", "tricky", "aux",
                                        "form", "group", "type", "sep", "grade", "kana", "mwtr"]

    /// Plain names for form keys, for the "Give the form" question.
    static func formLabel(_ key: String) -> String {
        let persons: [String: String] = ["1s": "I", "2s": "you (one)", "3s": "he, she", "1p": "we", "2p": "you (all)", "3p": "they",
                                         "ms": "masculine", "fs": "feminine", "mp": "masculine plural", "fp": "feminine plural",
                                         "3ms": "he", "3fs": "she", "m": "masculine", "f": "feminine", "n": "neuter", "p": "plural",
                                         "1ms": "I (a man speaking)", "3m": "he", "3nm": "she or it", "3ns": "it (neuter)", "1": "I",
                                         "2i": "you (tui, close)", "2": "you (tumi)", "2h": "you (apni, polite)", "3": "he or she",
                                         "3h": "he or she (polite)", "tum": "tum (familiar you)", "aap": "aap (polite you)",
                                         "s": "one person", "np": "non-past"]
        let tenses: [String: String] = ["pres": "present", "pret": "preterite (finished past)", "impf": "imperfect", "fut": "future",
                                        "subj": "present subjunctive", "subjfut": "future subjunctive", "past": "past", "imp": "command",
                                        "hab": "habitual", "prog": "progressive", "perf": "present perfect", "aor": "aorist",
                                        "aorneg": "negative aorist", "evid": "-mIş past (heard or inferred)", "cond": "conditional",
                                        "nec": "must (-mAlI)", "pot": "can (-(y)Abil)", "neg": "negative", "subj2": "Konjunktiv II",
                                        "rel": "relative participle", "pass": "passive", "poss": "possessive"]
        let whole: [String: String] = ["pl": "plural", "fpl": "feminine plural", "f": "feminine", "comp": "comparative", "sup": "superlative",
                                       "inf": "infinitive", "ger": "gerund", "pp": "past participle", "ppr": "present participle",
                                       "3s": "he/she/it form", "past": "past", "ing": "-ing form", "cs": "construct form",
                                       "cpl": "construct plural", "noun": "related noun", "short.m": "short form (masculine)",
                                       "mp": "masculine plural", "fp": "feminine plural", "m": "masculine", "n": "neuter", "p": "plural",
                                       "mw": "measure word", "masu": "polite -masu form", "te": "te-form", "ta": "plain past (-ta)",
                                       "nai": "plain negative (-nai)", "pot": "potential (can)", "pass": "passive", "caus": "causative",
                                       "vol": "volitional (let's)", "cond": "conditional", "neg": "negative", "masdar": "verbal noun (masdar)",
                                       "ap": "active participle", "elative": "elative (comparative and superlative)", "du": "dual",
                                       "vn": "verbal noun", "cp": "conjunctive participle", "imp": "command", "obl": "oblique form",
                                       "acc": "accusative", "dat": "dative", "loc": "locative", "abl": "ablative", "gen": "genitive"]
        if let name = whole[key] { return name }
        let parts = key.split(separator: ".").map(String.init)
        let cases: [String: String] = ["nom": "nominative", "gen": "genitive", "dat": "dative", "acc": "accusative", "ins": "instrumental", "pre": "prepositional",
                                       "loc": "locative", "abl": "ablative", "obl": "oblique"]
        if parts.count == 2, let c = cases[parts[0]] {
            return c + (parts[1] == "s" ? " singular" : " plural")
        }
        if parts.count == 2, let tense = tenses[parts[0]] {
            return tense + ", " + (persons[parts[1]] ?? parts[1])
        }
        return key
    }

    /// Hidden-cell drills from a grammar table: up to `count` drills, each hiding `hide` cells picked afresh.
    static func tableDrills<R: RandomNumberGenerator>(_ entry: LangAdvGrammarEntry, count: Int, hide: Int = 4, rng: inout R) -> [LangAdvDrill] {
        guard let table = entry.table, count > 0 else { return [] }
        let filled = table.filled
        guard filled.count >= 2 else { return [] }
        let n = min(max(1, hide), max(1, filled.count - 1))
        var out: [LangAdvDrill] = []
        for i in 0..<count {
            let picked = Array(filled.shuffled(using: &rng).prefix(n)).sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
            out.append(.table(LangAdvTableDrill(id: "\(entry.id)#t\(i + 1)", grammar: entry.id, hide: picked, hideCount: n,
                                                table: table, title: entry.title)))
        }
        return out
    }

    /// The form keys that may be asked of a word in this language.
    static func askableKeys(_ word: LangAdvWord, code: String, framework: LangAdvFramework?) -> [String] {
        var allowed: Set<String>?
        if let fw = framework, !fw.formKeys.isEmpty {
            var set = Set<String>()
            for table in [fw.formKeys["all"], fw.formKeys[code]] {
                if let table = table {
                    set.formUnion(table[word.pos] ?? [])
                    set.formUnion(table["any"] ?? [])
                }
            }
            allowed = set
        }
        let tNorm = normalise(word.t, code: code)
        return word.forms.keys.sorted().filter { key in
            guard !notAsked.contains(key), let value = word.forms[key] else { return false }
            if let allowed = allowed, !allowed.contains(key) { return false }
            let v = value.trimmingCharacters(in: .whitespaces)
            if v.isEmpty || v == "true" || v == "false" { return false }
            return normalise(v, code: code) != tNorm
        }
    }

    /// "Give the form" drills made from a word's `forms`, one key each.
    static func formDrills(_ word: LangAdvWord, code: String, framework: LangAdvFramework?) -> [LangAdvDrill] {
        askableKeys(word, code: code, framework: framework).map { key in
            .forms(LangAdvFormsDrill(id: "\(word.id)#f.\(key)", word: word.id, ask: [key], resolved: word))
        }
    }

    /// A mixed practice set from a unit. Table drills get their cells, forms and spelling drills their word;
    /// with no voice, dictation and spelling become look-cover-write, listening becomes a reading question
    /// and sound pairs are left out. Fewer than `size` drills are filled up with generated table and form drills.
    static func buildSet<R: RandomNumberGenerator>(_ unit: LangAdvUnit, size: Int = 10, kinds: Set<String>? = nil,
                                                   hasVoice: Bool, code: String, framework: LangAdvFramework? = nil,
                                                   rng: inout R) -> [LangAdvDrill] {
        let hasVoice = hasVoice && !LangScript.isVoiceless(code)
        let grammar = Dictionary(unit.grammar.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let words = Dictionary(unit.words.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var pool: [LangAdvDrill] = []
        for drill in unit.drills {
            if let kinds = kinds, !kinds.contains(drill.type) { continue }
            if let ready = prepare(drill, grammar: grammar, words: words, hasVoice: hasVoice, code: code, rng: &rng) {
                pool.append(ready)
            }
        }
        pool.shuffle(using: &rng)
        var set = Array(pool.prefix(max(0, size)))
        if set.count < size {
            var extra: [LangAdvDrill] = []
            if kinds == nil || kinds!.contains("table") {
                for entry in unit.grammar where entry.hasTable {
                    extra += tableDrills(entry, count: 1, rng: &rng)
                }
            }
            if kinds == nil || kinds!.contains("forms") {
                for word in unit.words {
                    if let one = formDrills(word, code: code, framework: framework).shuffled(using: &rng).first { extra.append(one) }
                }
            }
            extra.shuffle(using: &rng)
            let used = Set(set.map { $0.id })
            for drill in extra where set.count < size && !used.contains(drill.id) {
                set.append(drill)
            }
        }
        return set
    }

    /// One drill made ready to show, or nil when it cannot run here.
    static func prepare<R: RandomNumberGenerator>(_ drill: LangAdvDrill, grammar: [String: LangAdvGrammarEntry],
                                                  words: [String: LangAdvWord], hasVoice: Bool, code: String,
                                                  rng: inout R) -> LangAdvDrill? {
        switch drill {
        case .table(var d):
            guard let entry = grammar[d.grammar], let table = entry.table, table.filled.count >= 2 else { return nil }
            d.table = table
            d.title = entry.title
            let valid = d.hide.filter { $0.count >= 2 && table.cell($0[0], $0[1]).map { !$0.t.isEmpty } == true }
            if valid.isEmpty {
                let n = min(max(1, d.hideCount > 0 ? d.hideCount : 4), table.filled.count - 1)
                d.hide = Array(table.filled.shuffled(using: &rng).prefix(n)).sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
            } else {
                d.hide = valid
            }
            return .table(d)
        case .forms(var d):
            guard let word = words[d.word] else { return nil }
            d.resolved = word
            d.ask = d.ask.filter { key in
                guard let v = word.forms[key] else { return false }
                return !v.isEmpty && v != "true" && v != "false"
            }
            return d.ask.isEmpty ? nil : .forms(d)
        case .spell(var d):
            guard let word = words[d.word], !word.t.isEmpty else { return nil }
            d.resolved = word
            if hasVoice { return .spell(d) }
            return .lookcover(LangAdvDictation(id: d.id, t: word.t, en: word.en, w: word.id))
        case .dictation(let d):
            guard !d.t.isEmpty else { return nil }
            return hasVoice ? drill : .lookcover(d)
        case .listen(var d):
            guard !d.options.isEmpty else { return nil }
            if !hasVoice { d.asText = true }
            return .listen(d)
        case .minpair(var d):
            guard hasVoice, !d.a.t.isEmpty, !d.b.t.isEmpty else { return nil }
            d.spoken = Bool.random(using: &rng) ? 1 : 0
            return .minpair(d)
        case .cloze(let d):
            return d.answers.isEmpty ? nil : drill
        case .reorder(let d):
            return d.tokens.count < 2 || d.accept.isEmpty ? nil : drill
        case .match(let d):
            return d.pairs.count < 2 ? nil : drill
        case .translate(let d), .rephrase(let d), .transform(let d):
            return d.accept.isEmpty ? nil : drill
        case .fix(let d):
            return d.accept.isEmpty ? nil : drill
        case .lookcover(let d):
            return d.t.isEmpty ? nil : drill
        }
    }

    // MARK: Words and glosses

    private static let articles: Set<String> = [
        "el", "la", "los", "las", "un", "una", "le", "les", "l'", "o", "a", "os", "as", "il", "lo", "gli", "i", "the", "an", "to",
        "um", "uma", "des", "du", "de", "uno", "di",
    ]

    /// Lower-cased (and normalised) `t` and every form to its word, across the levels given. Words met
    /// earlier in the list win. `basics` are levels 1 and 2 (keys "w:<id>").
    static func wordIndex(_ levels: [LangLevelFile], basics: [LangAdvWordRef] = []) -> LangAdvWordIndex {
        var index = LangAdvWordIndex()
        func add(_ ref: LangAdvWordRef, code: String) {
            if index.byID[ref.word.id] == nil { index.byID[ref.word.id] = ref }
            var texts = [ref.word.t, ref.word.st, ref.word.nq, ref.word.kana]
            for (key, value) in ref.word.forms where !notAsked.contains(key) || key == "aux" {
                texts += value.components(separatedBy: " / ")
            }
            for text in texts {
                let norm = fold(normalise(text, code: code), code: code)
                guard !norm.isEmpty, norm != "true", norm != "false" else { continue }
                if index.byText[norm] == nil { index.byText[norm] = ref }
                let parts = norm.split(separator: " ").map(String.init)
                if parts.count == 2, articles.contains(parts[0]), index.byText[parts[1]] == nil {
                    index.byText[parts[1]] = ref
                }
                if norm.hasPrefix("l'") {
                    let rest = String(norm.dropFirst(2))
                    if !rest.isEmpty, index.byText[rest] == nil { index.byText[rest] = ref }
                }
            }
        }
        for file in levels {
            for unit in file.units {
                for word in unit.words {
                    add(LangAdvWordRef(level: file.level, word: word, key: "v\(file.level):\(word.id)"), code: file.code)
                }
            }
            for word in file.core {
                add(LangAdvWordRef(level: file.level, word: word, key: "v\(file.level):\(word.id)"), code: file.code)
            }
        }
        let code = levels.first?.code ?? ""
        for ref in basics { add(ref, code: code) }
        return index
    }

    /// Letters, marks, digits and the joiners inside a word.
    private static func isWordChar(_ ch: Character) -> Bool {
        if ch.isLetter || ch.isNumber { return true }
        if ch == "'" || ch == "’" || ch == "-" || ch == "־" || ch == "״" || ch == "׳" { return true }
        return ch.unicodeScalars.allSatisfy { $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .spacingMark }
    }

    /// The whole word that covers a character offset, with its start; nil on a space or a mark.
    static func wordAt(_ paragraph: String, offset: Int) -> (word: String, start: Int)? {
        let chars = Array(paragraph)
        guard chars.indices.contains(offset), isWordChar(chars[offset]) else { return nil }
        var a = offset
        var b = offset
        while a > 0, isWordChar(chars[a - 1]) { a -= 1 }
        while b + 1 < chars.count, isWordChar(chars[b + 1]) { b += 1 }
        var word = String(chars[a...b])
        var start = a
        while let first = word.first, "'’-".contains(first) { word.removeFirst(); start += 1 }
        while let last = word.last, "'’-".contains(last) { word.removeLast() }
        return word.isEmpty ? nil : (word, start)
    }

    /// The gloss for a tap at a character offset in one paragraph of a text: the longest gloss entry that
    /// covers the place (case ignored), then the word index (Hebrew also tries without a one- or
    /// two-letter prefix), else nil.
    static func glossAt(_ text: LangAdvText, paragraph: Int, offset: Int, index: LangAdvWordIndex, code: String) -> LangAdvGlossHit? {
        guard text.body.indices.contains(paragraph) else { return nil }
        let p = text.body[paragraph]
        var best: (gloss: LangAdvGloss, length: Int, surface: String)?
        for gloss in text.gloss where !gloss.a.isEmpty {
            var from = p.startIndex
            while from < p.endIndex, let r = p.range(of: gloss.a, options: [.caseInsensitive], range: from..<p.endIndex) {
                let lo = p.distance(from: p.startIndex, to: r.lowerBound)
                let hi = p.distance(from: p.startIndex, to: r.upperBound)
                if lo <= offset && offset < hi {
                    let length = hi - lo
                    if best == nil || length > best!.length { best = (gloss, length, String(p[r])) }
                    break
                }
                from = r.upperBound
            }
        }
        if let best = best {
            let ref = best.gloss.w.isEmpty ? nil : index.byID[best.gloss.w]
            let note = best.gloss.n.en.isEmpty ? best.gloss.n.t : best.gloss.n.en
            return LangAdvGlossHit(surface: best.surface, en: best.gloss.en, base: ref?.word.t ?? "", note: note,
                                   wordKey: ref?.key, say: ref?.word.say ?? "")
        }
        if LangScript.noSpaces(code) { return spacelessGloss(text, paragraph: paragraph, offset: offset, index: index, code: code) }
        guard let found = wordAt(p, offset: offset) else { return nil }
        var tries = [found.word]
        if code == "he" {
            let prefixes: Set<Character> = ["ו", "ה", "ב", "ל", "מ", "ש", "כ"]
            let letters = Array(normalise(found.word, code: code))
            if letters.count > 2, prefixes.contains(letters[0]) {
                tries.append(String(letters.dropFirst()))
                if letters.count > 3, prefixes.contains(letters[1]) { tries.append(String(letters.dropFirst(2))) }
            }
        }
        for attempt in tries {
            if let ref = index.lookup(attempt, code: code) {
                return LangAdvGlossHit(surface: found.word, en: ref.word.en, base: ref.word.t, wordKey: ref.key, say: ref.word.say)
            }
        }
        return nil
    }

    // MARK: Grammar reference

    /// Grammar points whose title, explanation, table cells or examples contain the query, accents and case
    /// ignored. An empty query gives every point. Framework points missing from the files fill the gaps
    /// for the levels the files cover, with the framework's line and note.
    static func searchGrammar(_ levels: [LangLevelFile], framework: LangAdvFramework?, query: String, code: String) -> [LangAdvGrammarHit] {
        let q = fold(normalise(query, code: code), code: code)
        func hits(_ fields: [String]) -> Bool {
            guard !q.isEmpty else { return true }
            return fields.contains { fold(normalise($0, code: code), code: code).contains(q) }
        }
        var out: [LangAdvGrammarHit] = []
        var seen = Set<String>()
        for file in levels.sorted(by: { $0.level < $1.level }) {
            for unit in file.units {
                for entry in unit.grammar {
                    let key = "\(file.level):\(entry.id)"
                    guard !seen.contains(key) else { continue }
                    var fields = [entry.title.en, entry.title.t, entry.explain.en, entry.explain.t]
                    if let table = entry.table {
                        fields += [table.caption.en, table.caption.t] + table.cols
                        for row in table.rows { fields += [row.h] + row.cells.flatMap { [$0.t, $0.tr] } }
                    }
                    for ex in entry.examples { fields += [ex.t, ex.en, ex.tr] }
                    if hits(fields) {
                        seen.insert(key)
                        out.append(LangAdvGrammarHit(level: file.level, unitID: unit.id, pointID: entry.id, title: entry.title, entry: entry))
                    }
                }
            }
            if let plan = framework?.level(file.level) {
                for point in plan.grammar where !seen.contains("\(file.level):\(point.id)") {
                    let note = point.notes[code] ?? ""
                    guard hits([point.en, note]) else { continue }
                    seen.insert("\(file.level):\(point.id)")
                    let unitID = plan.units.first(where: { $0.grammar.contains(point.id) })?.id ?? ""
                    out.append(LangAdvGrammarHit(level: file.level, unitID: unitID, pointID: point.id,
                                                 title: LangAdvT(en: point.en), entry: nil, note: note))
                }
            }
        }
        return out
    }

    // MARK: Writing desk

    /// The desk's mirror: word count against the range, which `look` words appear, the three longest
    /// sentences and words used four times or more. It counts; it never judges.
    static func mirror(_ draft: String, writing: LangAdvWriting?, code: String) -> LangAdvMirror {
        if LangScript.noSpaces(code) { return spacelessMirror(draft, writing: writing, code: code) }
        let tokens = draft.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
        // Plain words, for whole-word search: punctuation becomes space.
        let plain = " " + normalise(draft, code: code).map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == "'" || ch == "-" || ch.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .nonspacingMark })) ? ch : " "
        }.split(separator: " ").joined(separator: " ") + " "
        var used: [String] = []
        for word in writing?.lookWords ?? [] {
            let w = normalise(word, code: code)
            guard !w.isEmpty, !used.contains(word) else { continue }
            if plain.contains(" " + w + " ") || fold(plain, code: code).contains(" " + fold(w, code: code) + " ") { used.append(word) }
        }
        var sentences: [String] = []
        var current = ""
        for ch in draft {
            current.append(ch)
            if ".!?…\n。！？؟۔।".contains(ch) {
                let s = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.contains(where: { $0.isLetter }) { sentences.append(s) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if tail.contains(where: { $0.isLetter }) { sentences.append(tail) }
        func count(_ s: String) -> Int { s.split(whereSeparator: { $0.isWhitespace }).count }
        let longest = sentences.enumerated().sorted { a, b in
            count(a.element) != count(b.element) ? count(a.element) > count(b.element) : a.offset < b.offset
        }.prefix(3).map { $0.element }
        var counts: [String: Int] = [:]
        for token in plain.split(separator: " ").map({ fold(String($0), code: code) }) where token.count >= 3 {
            counts[token, default: 0] += 1
        }
        let repeated = counts.filter { $0.value >= 4 }
            .sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }
            .map { $0.key }
        return LangAdvMirror(words: tokens.count, range: writing?.words.count == 2 ? writing!.words : [],
                             used: used, longest: Array(longest), repeated: repeated)
    }

    // MARK: Level check

    static let placementLeast = 12
    static let placementMost = 20
    static let placementHeld = 4

    /// One answer in the level check: two right in a row moves up a level, two misses in a row moves down.
    /// It stops at "levels 1 and 2", after 20 items, or after at least 12 items once the level has held for
    /// 4 items (the same rule as the web's `stepPlacement`). "I don't know" is a miss.
    static func stepPlacement(_ state: LangAdvPlacementState, right: Bool) -> LangAdvPlacementState {
        var s = state
        guard !s.done else { return s }
        s.asked += 1
        if right {
            s.rightRun += 1
            s.missRun = 0
        } else {
            s.missRun += 1
            s.rightRun = 0
        }
        var moved = false
        if let at = s.levels.firstIndex(of: s.level) {
            if s.rightRun >= 2, at + 1 < s.levels.count {
                s.level = s.levels[at + 1]
                moved = true
            } else if s.missRun >= 2, at > 0 {
                s.level = s.levels[at - 1]
                moved = true
            }
        }
        if moved {
            s.rightRun = 0
            s.missRun = 0
            s.held = 0
        } else {
            s.held += 1
        }
        if s.level == 2 || s.asked >= placementMost || (s.asked >= placementLeast && s.held >= placementHeld) { s.done = true }
        return s
    }

    /// The level the check suggests.
    static func placementResult(_ state: LangAdvPlacementState) -> Int {
        state.level
    }

    static func placementLine(_ level: Int) -> String {
        level <= 2 ? "Levels 1 and 2 look like a good place to start" : "Level \(level) looks like a good place to start"
    }

    // MARK: Loading

    static let frameworkResource = "lang-advanced-framework"

    static func levelResource(code: String, level: Int) -> String { "lang-\(code)-level\(level)" }

    static func decodeFramework(_ data: Data) -> LangAdvFramework? {
        try? JSONDecoder().decode(LangAdvFramework.self, from: data)
    }

    /// The framework from the app bundle, or nil (the app then uses the built-in band table).
    static func loadFramework(bundle: Bundle = .main) -> LangAdvFramework? {
        guard let url = bundle.url(forResource: frameworkResource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decodeFramework(data)
    }

    /// Decodes a level file. With `strict`, it must be version 1, of this level and language, with ten units
    /// l<N>u01 to l<N>u10 in order; otherwise nil.
    static func decodeLevel(_ data: Data, code: String, level: Int, strict: Bool = true) -> LangLevelFile? {
        guard let file = try? JSONDecoder().decode(LangLevelFile.self, from: data) else { return nil }
        guard !strict || isValid(file, code: code, level: level) else { return nil }
        return file
    }

    static func isValid(_ file: LangLevelFile, code: String, level: Int) -> Bool {
        guard file.version == 1, file.level == level, file.code == code, file.units.count == 10 else { return false }
        for (i, unit) in file.units.enumerated() where unit.id != String(format: "l%du%02d", level, i + 1) { return false }
        return true
    }

    private static var cache: [String: LangLevelFile] = [:]
    private static let cacheLock = NSLock()

    /// A level file from the app bundle, or nil when it is missing or fails the checks ("This level is not ready yet").
    static func loadLevel(code: String, level: Int, bundle: Bundle = .main) -> LangLevelFile? {
        let name = levelResource(code: code, level: level)
        cacheLock.lock()
        if let hit = cache[name] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        guard let url = bundle.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = decodeLevel(data, code: code, level: level) else { return nil }
        cacheLock.lock()
        // Each level is about a megabyte of words: only the language in use is kept, so trying one language
        // after another never fills the memory. (A screen that is open holds its own copy.)
        let keep = "lang-\(code)-level"
        for other in Array(cache.keys) where !other.hasPrefix(keep) { cache[other] = nil }
        cache[name] = file
        cacheLock.unlock()
        return file
    }

    private static var warmingCode = ""

    /// Reads a language's study levels into the cache away from the main thread, so "Study levels" opens at
    /// once instead of reading several megabytes while the screen waits. Safe to call again and again.
    static func warmLevels(code: String, levels: [Int]) {
        guard !code.isEmpty, !levels.isEmpty else { return }
        cacheLock.lock()
        warmingCode = code
        cacheLock.unlock()
        DispatchQueue.global(qos: .utility).async {
            for level in levels {
                // Another language has been chosen since: stop, and leave the cache to that one.
                LangAdvanced.cacheLock.lock()
                let current = LangAdvanced.warmingCode
                LangAdvanced.cacheLock.unlock()
                guard current == code else { return }
                _ = LangAdvanced.loadLevel(code: code, level: level)
            }
        }
    }

    /// The progress key for a word of a study level.
    static func wordKey(level: Int, id: String) -> String { "v\(level):\(id)" }
    static func grammarKey(_ id: String) -> String { "g:\(id)" }
}

// MARK: - Saved: unit state and drafts (langAdvanced.v1.<code>)

struct LangAdvUnitState: Codable, Equatable {
    var read: [String] = []
    var sets: Int = 0
    var wrote: [String] = []
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["read", "sets", "wrote"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        read = c.advList("read")
        sets = max(0, c.langInt("sets") ?? 0)
        wrote = c.advList("wrote")
        extra = c.langExtra(known: LangAdvUnitState.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(read, forKey: LangKey("read"))
        try c.encode(sets, forKey: LangKey("sets"))
        try c.encode(wrote, forKey: LangKey("wrote"))
        try c.langEncodeExtra(extra, known: LangAdvUnitState.known)
    }
}

struct LangAdvDraft: Codable, Equatable {
    var text: String = ""
    var ticks: [Bool] = []
    /// Milliseconds since 1970.
    var at: Int64 = 0
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["text", "ticks", "at"]

    init(text: String = "", ticks: [Bool] = [], at: Int64 = 0) {
        self.text = text
        self.ticks = ticks
        self.at = at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        text = c.langString("text") ?? ""
        ticks = c.advList("ticks")
        at = c.langInt64("at") ?? 0
        extra = c.langExtra(known: LangAdvDraft.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(text, forKey: LangKey("text"))
        try c.encode(ticks, forKey: LangKey("ticks"))
        try c.encode(at, forKey: LangKey("at"))
        try c.langEncodeExtra(extra, known: LangAdvDraft.known)
    }
}

struct LangAdvRecord: Codable, Equatable {
    var v: Int = 1
    var units: [String: LangAdvUnitState] = [:]
    var drafts: [String: LangAdvDraft] = [:]
    var mine: [String] = []
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["v", "units", "drafts", "mine"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        v = c.langInt("v") ?? 1
        let u: [String: LangLossy<LangAdvUnitState>]? = try? c.decodeIfPresent([String: LangLossy<LangAdvUnitState>].self, forKey: LangKey("units"))
        units = (u ?? [:]).compactMapValues { $0.value }
        let d: [String: LangLossy<LangAdvDraft>]? = try? c.decodeIfPresent([String: LangLossy<LangAdvDraft>].self, forKey: LangKey("drafts"))
        drafts = (d ?? [:]).compactMapValues { $0.value }
        mine = c.advList("mine")
        extra = c.langExtra(known: LangAdvRecord.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(1, forKey: LangKey("v"))
        try c.encode(units, forKey: LangKey("units"))
        try c.encode(drafts, forKey: LangKey("drafts"))
        try c.encode(mine, forKey: LangKey("mine"))
        try c.langEncodeExtra(extra, known: LangAdvRecord.known)
    }

    static func decode(_ data: Data?) -> LangAdvRecord {
        guard let data = data, let record = try? JSONDecoder().decode(LangAdvRecord.self, from: data) else { return LangAdvRecord() }
        return record
    }
}

/// The unit state, drafts and "my words" for one language, on this device only.
final class LangAdvStore: ObservableObject {
    static let prefix = "langAdvanced.v1."

    let code: String
    private let defaults: UserDefaults
    @Published private(set) var record: LangAdvRecord

    init(code: String, defaults: UserDefaults = .standard) {
        self.code = code
        self.defaults = defaults
        self.record = LangAdvRecord.decode(defaults.data(forKey: LangAdvStore.prefix + code))
    }

    private func change(_ edit: (inout LangAdvRecord) -> Void) {
        var copy = record
        edit(&copy)
        guard copy != record else { return }
        record = copy
        if let data = try? JSONEncoder().encode(copy) {
            defaults.set(data, forKey: LangAdvStore.prefix + code)
        }
    }

    func unit(_ id: String) -> LangAdvUnitState { record.units[id] ?? LangAdvUnitState() }

    func markRead(unit: String, text: String) {
        change { r in
            var u = r.units[unit] ?? LangAdvUnitState()
            if !u.read.contains(text) { u.read.append(text) }
            r.units[unit] = u
        }
    }

    func finishedSet(unit: String) {
        change { r in
            var u = r.units[unit] ?? LangAdvUnitState()
            u.sets += 1
            r.units[unit] = u
        }
    }

    func draft(_ id: String) -> LangAdvDraft? { record.drafts[id] }

    func saveDraft(_ id: String, unit: String, text: String, ticks: [Bool], at: Int64) {
        change { r in
            r.drafts[id] = LangAdvDraft(text: text, ticks: ticks, at: at)
            var u = r.units[unit] ?? LangAdvUnitState()
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !u.wrote.contains(id) { u.wrote.append(id) }
            r.units[unit] = u
        }
    }

    func deleteDraft(_ id: String) {
        change { r in r.drafts[id] = nil }
    }

    /// "Clear my writing": every draft goes.
    func clearDrafts() {
        change { r in r.drafts = [:] }
    }

    func addMine(_ key: String) {
        change { r in if !r.mine.contains(key) { r.mine.append(key) } }
    }

    func removeMine(_ key: String) {
        change { r in r.mine.removeAll { $0 == key } }
    }
}

// MARK: - Settings: the age group and the study level (langSettings.v1, fields "learner" and "adv")

/// `adv.<code>`: the study level chosen or found by the level check.
struct LangAdvChoice: Equatable {
    var level: Int
    var said: Int
    var placed: Bool

    init(level: Int, said: Int, placed: Bool) {
        self.level = level
        self.said = said
        self.placed = placed
    }

    init?(json: LangJSON?) {
        guard case .object(let o)? = json, let level = o["level"]?.intValue else { return nil }
        self.level = level
        self.said = o["said"]?.intValue ?? level
        self.placed = o["placed"]?.boolValue ?? false
    }

    var json: LangJSON {
        .object(["level": .int(Int64(level)), "said": .int(Int64(said)), "placed": .bool(placed)])
    }
}

extension LangProgressStore {
    /// The device's age group: "u11" (the default), "s1", "s2", "ug" or "gr".
    var learnerBand: String {
        guard case .object(let o)? = settings.extra["learner"], let band = o["band"]?.stringValue,
              LangAdvanced.bandIDs.contains(band) else { return "u11" }
        return band
    }

    /// True when an older age group is set.
    var isOlderLearner: Bool { LangAdvanced.olderBands.contains(learnerBand) }

    /// Sets the age group. `by` is "card" or "grownup". "u11" clears it.
    func setLearnerBand(_ band: String, by: String = "card") {
        guard band != "u11", LangAdvanced.bandIDs.contains(band) else {
            clearLearnerBand()
            return
        }
        settings.extra["learner"] = .object(["band": .string(band), "by": .string(by == "grownup" ? "grownup" : "card")])
    }

    /// Back to under 11: nothing advanced is listed. The study levels already chosen are kept for later.
    func clearLearnerBand() {
        settings.extra["learner"] = nil
    }

    /// The grown-up's switch: hide the "I am 11 or older" line on this device.
    /// Kept as `learnerLine: false`, the same field as the web app.
    var olderLineHidden: Bool { setting("learnerLine")?.boolValue == false }

    func setOlderLineHidden(_ hidden: Bool) {
        setSetting("learnerLine", hidden ? .bool(false) : nil)
    }

    func advChoice(_ code: String) -> LangAdvChoice? {
        guard case .object(let all)? = settings.extra["adv"] else { return nil }
        return LangAdvChoice(json: all[code])
    }

    /// Keeps the study level for a language. A level found by the level check is never lowered by later
    /// mistakes; only a new choice or check changes it.
    func setAdvChoice(_ code: String, _ choice: LangAdvChoice) {
        guard !code.isEmpty else { return }
        var all: [String: LangJSON] = [:]
        if case .object(let o)? = settings.extra["adv"] { all = o }
        all[code] = choice.json
        settings.extra["adv"] = .object(all)
    }
}
