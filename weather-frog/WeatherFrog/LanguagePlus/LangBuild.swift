import SwiftUI

// Language Animals "plus", feature 5: Build a Sentence.
//
// The child sees a picture (an animal in its clothes, or doing something), hears the sentence, and taps
// word tiles in order to build it. Tapping a tile says that word. A tile that is the next word locks into
// the line; any other tile wobbles and stays in the tray. There is no way to fail: the first miss only
// means the sentence counts as built with help, and a second miss on the same gap makes the right tile pulse.
//
// Everything comes from what the language file already has: the "wears", "does" and "here" sentence
// patterns, the animal names, and the clothes and action words. Only words the child already knows a
// little (box 2 and up) are used. The first half of this file is plain logic and is unit-tested; the
// second half is the screen.

// MARK: - The pieces

/// One word tile.
struct LangBuildTile: Equatable {
    /// The words on the tile, as they stand in the sentence (capital letter and full stop included).
    var t: String
    /// The item the words came from, or nil for a word of the pattern itself.
    var key: String?
    /// True when the tile is a whole item (so its Latin spelling and sound guide belong to it).
    var whole: Bool
    var tr: String = ""
    var say: String = ""
    /// True for a tile that is not part of the sentence.
    var isExtra: Bool = false
}

/// Which sentence and which picture go with a word.
struct LangBuildScene: Equatable {
    /// "wears", "does" or "here".
    var phrase: String
    /// The item the round is scored on: the clothes or action word, or the animal for a "here" sentence.
    var key: String
    /// The animal's key ("a:golden").
    var animal: String
    /// The clothes or action word's key; nil for a "here" sentence.
    var word: String?
    /// An icon spec ("animal:golden:6").
    var picture: String
    /// The word as it is said beside this animal (Hebrew action words change with the animal); nil for "here".
    var form: LangEntry?
}

/// One round, worked out before anything is drawn.
struct LangBuildPlan: Equatable {
    var scene: LangBuildScene
    var filled: LangFilled
    /// The sentence in Latin letters, when the language gives one.
    var tr: String
    /// The sentence as tiles in reading order (for Hebrew: first word first, whatever side it is drawn on).
    var target: [LangBuildTile]
    /// The target tiles and the extra ones, mixed.
    var tray: [LangBuildTile]
    /// How many extra tiles are in the tray.
    var extras: Int

    var phrase: String { scene.phrase }
    var key: String { scene.key }
    var animal: String { scene.animal }
    var word: String? { scene.word }
    var picture: String { scene.picture }
}

/// The judge for one round, with no screen. Tiles are compared by their words, in reading order, so two
/// tiles that read the same may stand in for each other.
struct LangBuildBoard: Equatable {
    struct Tap: Equatable {
        /// The tile was the next word and is now used up.
        var ok: Bool
        /// A used tile, or a tap after the end: nothing happened.
        var ignored: Bool = false
        /// The gap the tap was judged against.
        var slot: Int
        var done: Bool = false
        /// From the second miss on one gap: the tray place of the right tile.
        var pulse: Int? = nil
    }

    let target: [String]
    let tray: [String]
    private(set) var slot = 0
    private(set) var misses = 0
    private(set) var used: Set<Int> = []
    private var missesHere = 0

    init(plan: LangBuildPlan) {
        target = plan.target.map { $0.t }
        tray = plan.tray.map { $0.t }
    }

    var done: Bool { slot >= target.count }

    /// "right" with no miss at all, otherwise "helped". Never "wrong".
    var result: LangResult { misses == 0 ? .right : .helped }

    mutating func tap(_ index: Int) -> Tap {
        guard !done, tray.indices.contains(index), !used.contains(index) else {
            return Tap(ok: false, ignored: true, slot: slot)
        }
        if tray[index] == target[slot] {
            used.insert(index)
            slot += 1
            missesHere = 0
            return Tap(ok: true, slot: slot - 1, done: done)
        }
        misses += 1
        missesHere += 1
        var pulse: Int?
        if missesHere >= 2 {
            pulse = tray.indices.first { !used.contains($0) && tray[$0] == target[slot] }
        }
        return Tap(ok: false, slot: slot, pulse: pulse)
    }
}

// MARK: - The logic

enum LangBuild {
    static let clothesGroup = "clothes"
    static let actionsGroup = "actions"
    /// A word must be at least this box (level 2, a sprout) before it is used here.
    static let minBox = 2
    /// From this box a name of several words is split into one tile per word.
    static let splitBox = 4
    static let sessionSize = 5

    /// The picture cell that shows a piece of clothing on every animal.
    static let wearCells: [String: Int] = ["sunhat": 6, "leafumbrella": 7, "scarf": 8, "nightcap": 9]
    /// How an animal travels (animals.json) and the action word for it.
    static let moveWords: [String: String] = ["hop": "hops", "climb": "climbs", "walk": "walks", "run": "runs",
                                              "fly": "flies", "slither": "slithers"]
    /// Each animal's way of travelling, from the app's own list.
    static let libraryMoves: [String: String] = Dictionary(AnimalLibrary.all.map { ($0.id, $0.move) },
                                                           uniquingKeysWith: { first, _ in first })

    /// The feature, for the registry: `features.append(LangBuild.feature)`.
    static let feature = LangFeature(
        id: "build",
        title: "Build a Sentence",
        icon: "animal:golden:6",
        order: 5,
        available: { ctx in !LangBuild.candidates(ctx).isEmpty },
        makeView: { ctx in AnyView(LangBuildView(ctx: ctx)) },
        makeRound: { ctx, key in LangBuild.makeRound(ctx, key) }
    )

    // MARK: Small helpers

    static func box(_ ctx: LangPlusContext, _ key: String) -> Int {
        ctx.store.item(ctx.code, key).b
    }

    /// How many times an item has been built into a sentence.
    static func builtTimes(_ ctx: LangPlusContext, _ key: String) -> Int {
        let counts = ctx.store.item(ctx.code, key).sk.b
        return counts.count > 1 ? counts[1] : 0
    }

    /// "animal:golden:6" gives ("golden", 6); anything else gives nil.
    static func animalIcon(_ icon: String) -> (id: String, cell: Int)? {
        if case .animal(let id, let cell) = LanguageIcon.parse(icon) { return (id, cell) }
        return nil
    }

    /// A tile's words made plain for comparing only: lower case, no punctuation at either end.
    static func plain(_ text: String) -> String {
        let keep = CharacterSet.letters.union(.decimalDigits).union(.nonBaseCharacters)
        let trimmed = text.precomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in: keep.inverted)
        return trimmed.split(separator: " ").joined(separator: " ")
    }

    /// The punctuation at the end of a tile ("." in "sombrero.").
    static func tail(_ text: String) -> String {
        var result = ""
        for character in text.reversed() {
            if character.isLetter || character.isNumber { break }
            result.insert(character, at: result.startIndex)
        }
        return result
    }

    /// The sentence pattern, unless the language has none or its translators marked it "not sure yet".
    static func pattern(_ ctx: LangPlusContext, _ id: String) -> LanguageSentence? {
        guard let found = ctx.phrase(id), !found.t.isEmpty, found.sure != false else { return nil }
        return found
    }

    /// "clothes", "action" or "animal" for a key this feature can build a sentence around; nil for anything else.
    static func slot(_ ctx: LangPlusContext, _ key: String) -> String? {
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        switch entry.kind {
        case "a": return "animal"
        case "w":
            if entry.group == clothesGroup { return "clothes" }
            if entry.group == actionsGroup { return "action" }
            return nil
        default: return nil
        }
    }

    /// The action word ("w:hops") for the way an animal travels, when the language has that word.
    static func moveWord(_ ctx: LangPlusContext, animalID: String, moves: [String: String]? = nil) -> String? {
        guard let move = (moves ?? libraryMoves)[animalID], let wordID = moveWords[move] else { return nil }
        let key = LangPlusContext.wordKey(wordID)
        return ctx.get(key) == nil ? nil : key
    }

    /// The action word as it is said beside this animal. Hebrew action words have a second form for a
    /// feminine animal. Nil when the word has two forms and the file does not say which the animal takes.
    static func actionForm(_ ctx: LangPlusContext, _ wordKey: String, animalID: String) -> LangEntry? {
        guard var entry = ctx.get(wordKey) else { return nil }
        guard let word = ctx.content.word(id: LangPlusContext.itemID(of: wordKey)), !word.tf.isEmpty else { return entry }
        let gender = ctx.content.animals[animalID]?.g ?? ""
        if gender == "f" {
            entry.t = word.tf
            if !word.trf.isEmpty { entry.tr = word.trf }
            if !word.sayf.isEmpty { entry.say = word.sayf }
            return entry
        }
        return gender == "m" ? entry : nil
    }

    /// The animals a sentence may be about, best first: today's animals the child knows (box 2 and up),
    /// other known animals, today's animals, then any. One is picked from the best group that has any.
    static func chooseAnimal<G: RandomNumberGenerator>(_ ctx: LangPlusContext, allowed: (String) -> Bool = { _ in true },
                                                       using generator: inout G) -> String? {
        var all: [String] = []
        for key in ctx.keys("a") {
            let id = LangPlusContext.itemID(of: key)
            guard let entry = ctx.get(key), !entry.t.isEmpty, allowed(id) else { continue }
            all.append(id)
        }
        guard !all.isEmpty else { return nil }
        let today = Set(ctx.animalsToday)
        let known = all.filter { box(ctx, LangPlusContext.animalKey($0)) >= minBox }
        let tiers: [[String]] = [known.filter { today.contains($0) }, known, all.filter { today.contains($0) }, all]
        for tier in tiers where !tier.isEmpty {
            return tier.randomElement(using: &generator)
        }
        return nil
    }

    // MARK: The sentence and its picture

    /// Which sentence and which picture go with `key`: a clothes word (the "wears" pattern), an action
    /// word ("does") or an animal ("here"). `animal` (an id) fixes the animal; `moves` replaces the app's
    /// list of how each animal travels (tests).
    /// - clothes: the four pieces every animal can wear are drawn on the chosen animal; any other clothes
    ///   word is shown with the animal in its own picture; a clothes word with no animal picture is not used.
    /// - action: an animal that really moves that way (its own moving picture); else the animal in the
    ///   word's picture; else any animal, shown resting. Animals in the plus file's noAction list are never
    ///   used, nor is an animal whose form of the word is not known.
    static func scene<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ key: String, animal: String? = nil,
                                                moves: [String: String]? = nil, using generator: inout G) -> LangBuildScene? {
        guard let kind = slot(ctx, key), let entry = ctx.get(key) else { return nil }
        func has(_ id: String) -> Bool {
            guard let found = ctx.get(LangPlusContext.animalKey(id)) else { return false }
            return !found.t.isEmpty
        }

        if kind == "animal" {
            guard pattern(ctx, "here") != nil else { return nil }
            let id = LangPlusContext.itemID(of: key)
            return LangBuildScene(phrase: "here", key: key, animal: key, word: nil, picture: "animal:\(id):0", form: nil)
        }

        let icon = animalIcon(entry.icon)
        if kind == "clothes" {
            guard pattern(ctx, "wears") != nil else { return nil }
            if let cell = wearCells[LangPlusContext.itemID(of: key)] {
                var chosen: String?
                if let animal = animal, has(animal) {
                    chosen = animal
                } else {
                    chosen = chooseAnimal(ctx, using: &generator)
                }
                guard let id = chosen else { return nil }
                return LangBuildScene(phrase: "wears", key: key, animal: LangPlusContext.animalKey(id), word: key,
                                      picture: "animal:\(id):\(cell)", form: entry)
            }
            guard let icon = icon, has(icon.id) else { return nil }
            if let animal = animal, animal != icon.id { return nil }
            return LangBuildScene(phrase: "wears", key: key, animal: LangPlusContext.animalKey(icon.id), word: key,
                                  picture: entry.icon, form: entry)
        }

        guard pattern(ctx, "does") != nil else { return nil }
        let barred = Set(ctx.plus?.noAction ?? [])
        func allowed(_ id: String) -> Bool {
            !barred.contains(id) && actionForm(ctx, key, animalID: id) != nil
        }
        func travels(_ id: String) -> Bool {
            moveWord(ctx, animalID: id, moves: moves) == key
        }
        func made(_ id: String, _ picture: String) -> LangBuildScene {
            LangBuildScene(phrase: "does", key: key, animal: LangPlusContext.animalKey(id), word: key, picture: picture,
                           form: actionForm(ctx, key, animalID: id))
        }
        if let animal = animal {
            guard has(animal), allowed(animal) else { return nil }
            if travels(animal) { return made(animal, "animal:\(animal):1") }
            if let icon = icon, icon.id == animal { return made(animal, entry.icon) }
            return made(animal, "animal:\(animal):0")
        }
        if let mover = chooseAnimal(ctx, allowed: { allowed($0) && travels($0) }, using: &generator) {
            return made(mover, "animal:\(mover):1")
        }
        if let icon = icon, has(icon.id), allowed(icon.id) {
            return made(icon.id, entry.icon)
        }
        if let any = chooseAnimal(ctx, allowed: { allowed($0) }, using: &generator) {
            return made(any, "animal:\(any):0")
        }
        return nil
    }

    /// True when the picture would also be a fair picture of this other word, so it must not be offered
    /// as a wrong tile.
    static func fitsPicture(_ ctx: LangPlusContext, picture: String, key: String, moves: [String: String]? = nil) -> Bool {
        guard let entry = ctx.get(key) else { return false }
        if !entry.icon.isEmpty && entry.icon == picture { return true }
        guard let shown = animalIcon(picture) else { return false }
        let own = animalIcon(entry.icon)
        // The same clothes cell on another animal is the same clothes (the scarf picture also shows the woolly hat).
        if entry.group == clothesGroup, let own = own, own.cell >= 6, own.cell == shown.cell { return true }
        if entry.group == actionsGroup {
            if shown.cell == 1, moveWord(ctx, animalID: shown.id, moves: moves) == key { return true }
            if let own = own, own.id == shown.id, own.cell == shown.cell { return true }
        }
        return false
    }

    // MARK: Tiles

    /// The sentence as tiles, in reading order. Words of the pattern are one tile each. A name of several
    /// words ("un paraguas de hoja") is ONE tile while its item is in box 3 or lower, and one tile per word
    /// from box 4. Punctuation stays on its word; capitals stay as written.
    static func tiles(_ ctx: LangPlusContext, _ tokens: [LangToken], forms: [String: LangEntry] = [:]) -> [LangBuildTile] {
        var result: [LangBuildTile] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            guard let key = token.key else {
                result.append(LangBuildTile(t: token.t, key: nil, whole: false))
                index += 1
                continue
            }
            var end = index
            while end < tokens.count && tokens[end].key == key { end += 1 }
            let run = Array(tokens[index..<end])
            let entry = forms[key] ?? ctx.get(key)
            if run.count == 1 || box(ctx, key) < splitBox {
                result.append(LangBuildTile(t: run.map { $0.t }.joined(separator: LangScript.joiner(ctx.code)), key: key, whole: true,
                                            tr: entry?.tr ?? "", say: entry?.say ?? ""))
            } else {
                for piece in run {
                    result.append(LangBuildTile(t: piece.t, key: key, whole: false))
                }
            }
            index = end
        }
        return result
    }

    /// How many extra (wrong) tiles to add: none the first time a pattern is ever built, one after that,
    /// two once the word is in box 4 or 5. "Ever built" is read from the progress itself (the building
    /// counts of that pattern's words).
    static func extraCount(_ ctx: LangPlusContext, _ scene: LangBuildScene) -> Int {
        let group: [String]
        switch scene.phrase {
        case "wears": group = ctx.keys("w", group: clothesGroup)
        case "does": group = ctx.keys("w", group: actionsGroup)
        default: group = ctx.keys("a")
        }
        guard group.contains(where: { builtTimes(ctx, $0) > 0 }) else { return 0 }
        return box(ctx, scene.key) >= splitBox ? 2 : 1
    }

    /// Extra tiles: words of the same kind as the gap (other clothes for "wears", other actions for
    /// "does"; clothes for "here", which cannot make a sentence there). Never one the picture would also
    /// fit, never one that reads the same as a tile already there. They copy the gap's punctuation so the
    /// full stop gives nothing away.
    static func extraTiles<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ scene: LangBuildScene, target: [LangBuildTile],
                                                     count: Int, moves: [String: String]? = nil,
                                                     using generator: inout G) -> [LangBuildTile] {
        guard count > 0 else { return [] }
        let pool = scene.phrase == "does" ? ctx.keys("w", group: actionsGroup) : ctx.keys("w", group: clothesGroup)
        var taken = Set(target.map { plain($0.t) })
        let own = target.filter { $0.key != nil && $0.key == scene.word }
        let split = own.count > 1 || (own.count == 1 && !own[0].whole)
        let ending = own.last.map { tail($0.t) } ?? ""
        let animalID = LangPlusContext.itemID(of: scene.animal)
        var result: [LangBuildTile] = []
        for key in pool.filter({ $0 != scene.word }).shuffled(using: &generator) {
            if result.count >= count { break }
            guard var entry = ctx.get(key), !entry.t.isEmpty,
                  !fitsPicture(ctx, picture: scene.picture, key: key, moves: moves) else { continue }
            if scene.phrase == "does" {
                guard let form = actionForm(ctx, key, animalID: animalID) else { continue }
                entry = form
            }
            let words = LangScript.words(entry.t, code: ctx.code, known: LangScript.knownWords(ctx.content))
            // When the word itself is in separate tiles, so is the extra: its last word that is not already there.
            var text = entry.t
            var whole = true
            if split && words.count > 1 {
                guard let free = words.last(where: { !taken.contains(plain($0)) }) else { continue }
                text = free
                whole = false
            }
            guard !taken.contains(plain(text)) else { continue }
            taken.insert(plain(text))
            result.append(LangBuildTile(t: text + ending, key: key, whole: whole, tr: whole ? entry.tr : "",
                                        say: whole ? entry.say : "", isExtra: true))
        }
        return result
    }

    // MARK: A round

    /// The whole round for `key`, or nil when no sentence with a picture can be made (colours, numbers, a
    /// clothes word with no picture). `extras` forces the number of extra tiles (tests).
    static func plan<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ key: String, animal: String? = nil, extras: Int? = nil,
                                               moves: [String: String]? = nil, using generator: inout G) -> LangBuildPlan? {
        guard let chosen = LangBuild.scene(ctx, key, animal: animal, moves: moves, using: &generator),
              let sentence = LangBuild.pattern(ctx, chosen.phrase) else { return nil }
        let gap = chosen.phrase == "wears" ? "clothes" : "action"
        var slots: [String: String] = ["animal": chosen.animal]
        if let word = chosen.word { slots[gap] = word }
        let form = chosen.form
        let lookup: (String) -> LangEntry? = { wanted in
            if let form = form, wanted == form.key { return form }
            return ctx.get(wanted)
        }
        guard let filled = LangPicker.fill(t: sentence.t, en: sentence.en, slots: slots, code: ctx.code, known: LangScript.knownWords(ctx.content), lookup: lookup),
              filled.tokens.count >= 2 else { return nil }

        var forms: [String: LangEntry] = [:]
        if let form = form { forms[form.key] = form }
        let target = tiles(ctx, filled.tokens, forms: forms)
        guard target.count >= 2 else { return nil }

        var latin: [String: String] = ["animal": ctx.get(chosen.animal)?.tr ?? ""]
        if let form = form { latin[gap] = form.tr }
        let tr = sentence.tr.isEmpty ? "" : (LanguagePack.fill(sentence.tr, values: latin) ?? "")

        let wanted = extras.map { max(0, $0) } ?? extraCount(ctx, chosen)
        let extra = extraTiles(ctx, chosen, target: target, count: wanted, moves: moves, using: &generator)
        var tray = (target + extra).shuffled(using: &generator)
        // A tray that already reads as the answer is no puzzle: turn it round.
        if Array(tray.prefix(target.count)).map({ $0.t }) == target.map({ $0.t }), let first = tray.first {
            tray.removeFirst()
            tray.append(first)
        }
        return LangBuildPlan(scene: chosen, filled: filled, tr: tr, target: target, tray: tray, extras: extra.count)
    }

    static func plan(_ ctx: LangPlusContext, _ key: String, animal: String? = nil, extras: Int? = nil,
                     moves: [String: String]? = nil) -> LangBuildPlan? {
        var generator = SystemRandomNumberGenerator()
        return plan(ctx, key, animal: animal, extras: extras, moves: moves, using: &generator)
    }

    /// The words this feature can use now: clothes and action words in box 2 or higher that have a
    /// sentence and a picture.
    static func candidates(_ ctx: LangPlusContext, moves: [String: String]? = nil) -> [String] {
        var generator = SystemRandomNumberGenerator()
        let keys = ctx.keys("w", group: clothesGroup) + ctx.keys("w", group: actionsGroup)
        var result: [String] = []
        for key in keys where box(ctx, key) >= minBox {
            if LangBuild.scene(ctx, key, moves: moves, using: &generator) != nil { result.append(key) }
        }
        return result
    }

    /// The plans for one sitting: words that are ready to review first, then the rest mixed, and one
    /// "here" sentence when the child already knows an animal.
    static func session<G: RandomNumberGenerator>(_ ctx: LangPlusContext, size: Int = sessionSize, moves: [String: String]? = nil,
                                                  using generator: inout G) -> [LangBuildPlan] {
        let pool = candidates(ctx, moves: moves)
        let due = ctx.store.due(ctx.code, keys: pool, limit: size)
        let rest = pool.filter { !due.contains($0) }.shuffled(using: &generator)
        var plans: [LangBuildPlan] = []
        for key in (due + rest).prefix(size) {
            if let made = LangBuild.plan(ctx, key, moves: moves, using: &generator) { plans.append(made) }
        }
        guard !plans.isEmpty else { return [] }
        func known(_ key: String) -> Bool { ctx.get(key) != nil && box(ctx, key) >= minBox }
        let today = ctx.animalsToday.map { LangPlusContext.animalKey($0) }.filter { known($0) }
        let others = ctx.keys("a").filter { known($0) }
        if let who = (today.isEmpty ? others : today).randomElement(using: &generator),
           let here = LangBuild.plan(ctx, who, moves: moves, using: &generator) {
            plans.insert(here, at: min(1, plans.count))
        }
        return plans
    }

    static func sessionRounds(_ ctx: LangPlusContext) -> [any LangRound] {
        var generator = SystemRandomNumberGenerator()
        var rounds: [any LangRound] = []
        for made in session(ctx, using: &generator) {
            rounds.append(LangBuildRound(plan: made))
        }
        return rounds
    }

    /// A round about one word or animal, for Today's Hop. Nil for anything that has no sentence here.
    static func makeRound(_ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        guard let made = plan(ctx, key) else { return nil }
        return LangBuildRound(plan: made)
    }

    /// What is saved when the sentence is finished: the animal in a clothes or action sentence is noted
    /// as "seen" (it was looked at and heard, not asked about), and the round's own item gets the result
    /// through the runner, once. A round that has come back is not saved again.
    static func score(_ plan: LangBuildPlan, result: LangResult, api: LangRoundAPI) {
        guard !api.answered else { return }
        if !api.isRepeat, plan.word != nil, plan.animal != plan.key {
            api.ctx.store.record(api.ctx.code, plan.animal, skill: .b, result: .seen)
        }
        api.answer(result)
    }
}

// MARK: - The round on screen

struct LangBuildRound: LangRound {
    let plan: LangBuildPlan

    var key: String { plan.key }
    var skill: LangSkill { .b }
    var replayText: String? { plan.filled.t }
    var peekText: String? { plan.filled.en }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangBuildRoundView(plan: plan, api: api))
    }
}

struct LangBuildRoundView: View {
    let plan: LangBuildPlan
    @ObservedObject var api: LangRoundAPI
    @State private var board: LangBuildBoard
    @State private var wobbling: Int?
    @State private var dimmed: Int?
    @State private var pulsing: Int?
    @State private var finished = false
    @State private var hopping = false
    @State private var faded = false
    @State private var nudged = false
    @State private var guide = ""
    @Environment(\.palette) private var palette

    init(plan: LangBuildPlan, api: LangRoundAPI) {
        self.plan = plan
        self.api = api
        _board = State(initialValue: LangBuildBoard(plan: plan))
    }

    private var ctx: LangPlusContext { api.ctx }

    /// Tiles and gaps run right to left for Hebrew; the rest of the screen does not.
    private var direction: LayoutDirection { ctx.isRightToLeft ? .rightToLeft : .leftToRight }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 120), spacing: 10)] }

    var body: some View {
        VStack(spacing: 16) {
            Text("Tap the words to build the sentence.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ctx.picture(plan.picture, size: 150)
                .offset(y: hopping ? -16 : 0)
                .opacity(faded ? 0.55 : 1)
                .accessibilityHidden(true)
            answerLine
            if finished {
                finishedLines
            } else {
                tray
                if nudged {
                    Text("Nearly! Try another tile.")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !guide.isEmpty {
                    Text(guide)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Sound guide: \(guide)")
                }
            }
        }
        .onAppear {
            api.say(plan.filled.t)
        }
    }

    // MARK: The line being built

    private var answerLine: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(plan.target.enumerated()), id: \.offset) { position, tile in
                slotView(position, tile)
            }
        }
        .environment(\.layoutDirection, direction)
        .padding(10)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(Color.white, style: StrokeStyle(lineWidth: 2, dash: finished ? [] : [6, 5])))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your sentence")
    }

    @ViewBuilder
    private func slotView(_ position: Int, _ tile: LangBuildTile) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if position < board.slot {
            face(tile)
                .padding(8)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(palette.card.opacity(0.94), in: shape)
                .overlay(shape.stroke(Color.white, lineWidth: 3))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(LanguagePack.attributed(tile.t, code: ctx.code)))
        } else {
            // An empty place: a line to stand a word on, thicker for the place that comes next.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Capsule()
                    .fill(Color.white.opacity(position == board.slot ? 1 : 0.5))
                    .frame(height: position == board.slot ? 5 : 3)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Empty place \(position + 1)")
        }
    }

    @ViewBuilder
    private func face(_ tile: LangBuildTile) -> some View {
        VStack(spacing: 2) {
            LanguageTargetText(text: tile.t, pack: ctx.content, font: .title3.bold(), centered: true)
            LanguageRomanised(text: tile.tr, centered: true)
        }
    }

    // MARK: The tiles

    private var tray: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(plan.tray.enumerated()), id: \.offset) { index, tile in
                trayTile(index, tile)
            }
        }
        .environment(\.layoutDirection, direction)
    }

    @ViewBuilder
    private func trayTile(_ index: Int, _ tile: LangBuildTile) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let isUsed = board.used.contains(index)
        let isPulsing = pulsing == index
        face(tile)
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(palette.card.opacity(0.94), in: shape)
            // The tile to try next is marked by a thick dashed edge and a pointing hand, not by colour alone.
            .overlay(shape.stroke(Color.white, style: StrokeStyle(lineWidth: isPulsing ? 4 : 0, dash: [7, 5])))
            .overlay(alignment: .topTrailing) {
                if isPulsing {
                    Image(systemName: "hand.point.up.left.fill")
                        .font(.headline)
                        .padding(4)
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(isPulsing && !ctx.reduceMotion ? 1.06 : 1)
            .rotationEffect(.degrees(wobbling == index ? 5 : 0))
            .opacity(isUsed ? 0 : (dimmed == index ? 0.45 : 1))
            .contentShape(shape)
            .onTapGesture {
                tap(index)
            }
            // With no voice for the language, holding a tile shows its sound guide in large letters.
            .onLongPressGesture(minimumDuration: 0.5) {
                showGuide(tile)
            }
            .allowsHitTesting(!isUsed)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LanguagePack.attributed(tile.t, code: ctx.code)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                tap(index)
            }
            .accessibilityAction(named: Text("Sound guide")) {
                showGuide(tile)
            }
            .accessibilityHidden(isUsed)
    }

    private func showGuide(_ tile: LangBuildTile) {
        guard !ctx.hasVoice, !tile.say.isEmpty else { return }
        guide = tile.say
    }

    // MARK: When the sentence is whole

    @ViewBuilder
    private var finishedLines: some View {
        VStack(spacing: 6) {
            LanguageRomanised(text: plan.tr, centered: true)
            if !ctx.hasVoice {
                // No voice: the sentence is shown, not spoken, with the sound guides a grown-up can read aloud.
                let guides = plan.target.filter { $0.whole && !$0.say.isEmpty }.map { $0.say }
                if !guides.isEmpty {
                    LanguageSayGuide(say: guides.joined(separator: " … "), centered: true)
                }
            }
        }
    }

    // MARK: Taps

    private func tap(_ index: Int) {
        guard !finished, plan.tray.indices.contains(index) else { return }
        var next = board
        let outcome = next.tap(index)
        guard !outcome.ignored else { return }
        board = next
        guide = ""
        let tile = plan.tray[index]
        if outcome.ok {
            pulsing = nil
            if outcome.done {
                finish(result: next.result)
            } else {
                // Tapping a tile says that word.
                api.say(tile.t)
            }
            return
        }
        api.say(tile.t)
        nudged = true
        pulsing = outcome.pulse
        if ctx.reduceMotion {
            // No wobble: the tile dims for a moment and stays where it is.
            withAnimation(.easeOut(duration: 0.2)) { dimmed = index }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                withAnimation(.easeIn(duration: 0.2)) { dimmed = nil }
            }
        } else {
            withAnimation(.easeInOut(duration: 0.1).repeatCount(3, autoreverses: true)) { wobbling = index }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeOut(duration: 0.15)) { wobbling = nil }
            }
        }
    }

    private func finish(result: LangResult) {
        finished = true
        if ctx.reduceMotion {
            withAnimation(.easeInOut(duration: 0.3)) { faded = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeInOut(duration: 0.3)) { faded = false }
            }
        } else {
            withAnimation(.easeOut(duration: 0.18).repeatCount(4, autoreverses: true)) { hopping = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                withAnimation(.easeIn(duration: 0.15)) { hopping = false }
            }
        }
        // The finished sentence is spoken first (shown only, when there is no voice); the kind words from
        // the runner follow it. If the child leaves while it is being said, the voice stops and this still runs.
        let plan = self.plan
        let api = self.api
        api.say(plan.filled.t) {
            LangBuild.score(plan, result: result, api: api)
        }
    }
}

// MARK: - The feature's own screen

struct LangBuildView: View {
    @ObservedObject var ctx: LangPlusContext
    @State private var rounds: [any LangRound]
    @Environment(\.palette) private var palette

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        _rounds = State(initialValue: LangBuild.sessionRounds(ctx))
    }

    var body: some View {
        if rounds.isEmpty {
            // Nothing is ready yet (the tile is normally not shown then): say so kindly and offer the way back.
            VStack(spacing: 16) {
                Text("Build a Sentence")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Your clothes and action words are still seeds. Play with them a little more, then come back to build sentences.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    ctx.close()
                } label: {
                    Text("Back")
                        .font(.headline)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 52)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.sheet.ignoresSafeArea())
        } else {
            LangRoundRunner(ctx: ctx, rounds: rounds, title: "Build a Sentence",
                            again: { LangBuild.sessionRounds(ctx) },
                            onDone: { ctx.close() })
        }
    }
}
