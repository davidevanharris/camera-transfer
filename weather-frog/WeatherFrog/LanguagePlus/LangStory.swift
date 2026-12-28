import SwiftUI
import AVFoundation

// Language Animals "plus", feature 6: Story Time. A tiny picture story about today's animal and today's
// weather, made here from the words and sentence patterns the language file already has (nothing is
// downloaded and no new picture is used). A language's plus file may also bring stories written by hand.
//
// Each page is read aloud by a voice of the language (never by another language's voice). Where the voice
// tells the app which word it has reached, that word lights up; where it does not, the whole sentence is
// lit and no timing is made up. Tapping a word says it and shows its picture. A peek button shows the
// English for the page. At the end come two gentle picture questions through the shared round runner.
// Looking at a page, or tapping a word, saves "seen" for the words on it: once for each page in one reading.
//
// Which words go into today's story: the ones that are ready to be looked at again first, then well-known
// ones, then other met ones. At most two word cards that have never been met are used in one story, and
// those show their picture without being tapped. The animals' names and the weather sentence are set by
// the day, so they do not count towards the two.

// MARK: - A story

/// One line of a page: a sentence, or one word card on a line of its own.
struct LangStoryLine: Equatable {
    /// The words in reading order (for Hebrew: logical order, first word first).
    var tokens: [LangToken]
    var en: String = ""
    /// In Latin letters (Russian, Hebrew); empty otherwise.
    var tr: String = ""
}

struct LangStoryPage: Equatable, Identifiable {
    /// "here", "mood", "wears", "does", "friend" or "bye" in today's story; "p1", "p2", ... in a written one.
    var id: String
    var lines: [LangStoryLine]
    /// An icon spec ("animal:golden:6", "wx:rain"), or empty.
    var picture: String = ""
    /// The whole page in the language, each line closed with a full stop.
    var t: String = ""
    var en: String = ""
    var tr: String = ""
    /// A sound guide for the whole page, when there is one.
    var say: String = ""
    /// The items saved as "seen" when the page is looked at.
    var words: [String] = []
    /// The items whose picture is on the page without a tap (never-met words, and the colour or number).
    var show: [String] = []
}

struct LangStoryBook: Equatable, Identifiable {
    /// "today" for the made story; the story's own id for a written one.
    var id: String
    /// The title in the language, or empty.
    var titleT: String = ""
    var titleEn: String = ""
    var pages: [LangStoryPage]
    /// Every item in the story, each once, in the order they come.
    var keys: [String] = []
    /// The never-met word cards used (at most two).
    var fresh: [String] = []
}

/// One word on a page as the screen shows it: `id` counts the page's words from 0 across its lines.
struct LangStoryWord: Identifiable, Equatable {
    var id: Int
    var token: LangToken
}

struct LangStoryRow: Identifiable, Equatable {
    var id: Int
    var words: [LangStoryWord]
    var tr: String
}

/// What is lit while a page is read aloud.
enum LangStoryHighlight: Equatable {
    case none
    /// The whole sentence: the voice has not said which word it is on.
    case all
    /// The word the voice says it has reached.
    case word(Int)
}

// MARK: - Making stories

enum LangStory {
    static let maxNewWords = 2
    static let minPages = 3
    /// "I'll read it myself", kept with the other Language Animals settings.
    static let selfSetting = "storySelf"

    /// Registered in LangPlusRegistry with `features.append(LangStory.feature)`.
    static let feature = LangFeature(
        id: "story",
        title: "Story time",
        icon: "wx:rainbow",
        order: 6,
        // There is a story to tell when today's can be made or the language brings one of its own.
        available: { ctx in LangStory.build(ctx) != nil || !LangStory.authored(ctx).isEmpty },
        makeView: { ctx in AnyView(LangStoryView(ctx: ctx)) }
    )

    // MARK: Small text helpers

    /// The text with a full stop, unless it already ends a sentence.
    static func closed(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var body = Substring(trimmed)
        if let last = body.last, "\"»”)".contains(last) { body = body.dropLast() }
        // Also the Chinese and Japanese full stop, the Arabic question mark and the danda (।) of Hindi, Marathi, Bengali.
        if let end = body.last, ".!?…。！？؟।॥".contains(end) { return trimmed }
        return trimmed + "."
    }

    /// Lower-cased, without stress marks or punctuation, for finding a word card's words in a sentence.
    static func bare(_ text: String) -> String {
        let plain = LanguagePack.speakable(text).lowercased()
        let dropped: Set<Character> = [".", ",", "!", "?", "¡", "¿", ";", ":", "\"", "«", "»", "“", "”", "(", ")", "…",
                                       "。", "、", "！", "？", "，", "：", "「", "」", "؟", "،", "؛", "।", "॥"]
        return String(plain.filter { !dropped.contains($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in list where !seen.contains(entry) {
            seen.insert(entry)
            result.append(entry)
        }
        return result
    }

    /// Words at spaces; in Chinese and Japanese at the content's own words (LangScript).
    private static func splitWords(_ text: String, _ ctx: LangPlusContext) -> [String] {
        LangScript.words(text, code: ctx.code, known: LangScript.knownWords(ctx.content))
    }

    // MARK: Weather and movement

    /// The word id for what the animals wear in this weather (the same table as FrogMood.restingCell), or
    /// nil on a cloudy, foggy or windy day, when they wear nothing.
    static func clothesWord(forMood mood: String) -> String? {
        switch mood {
        case "sunny", "hot": return "sunhat"
        case "rainy", "stormy": return "leafumbrella"
        case "snowy", "cold": return "scarf"
        case "clearNight": return "nightcap"
        default: return nil
        }
    }

    /// The picture cell that shows an animal wearing it.
    static func clothesCell(_ wordID: String) -> Int {
        switch wordID {
        case "sunhat": return 6
        case "leafumbrella": return 7
        case "scarf": return 8
        case "nightcap": return 9
        default: return 0
        }
    }

    /// The action word for how an animal moves ("w:hops"), or nil.
    static func moveWord(for animalID: String) -> String? {
        let moves = ["hop": "hops", "climb": "climbs", "walk": "walks", "run": "runs", "fly": "flies", "slither": "slithers"]
        guard let animal = AnimalLibrary.animal(id: animalID), let word = moves[animal.move] else { return nil }
        return LangPlusContext.wordKey(word)
    }

    // MARK: Pages

    /// With no voice of the language a grown-up reads the page: the sound guides of its words in reading
    /// order ("la RA-na · som-BRE-ro"). Empty when none of its words has one.
    static func guide(_ ctx: LangPlusContext, _ lines: [LangStoryLine]) -> String {
        var out: [String] = []
        for line in lines {
            for token in line.tokens {
                guard let key = token.key, let entry = ctx.get(key) else { continue }
                let say = entry.say.trimmingCharacters(in: .whitespacesAndNewlines)
                if !say.isEmpty && out.last != say { out.append(say) }
            }
        }
        return out.joined(separator: " · ")
    }

    static func makePage(id: String, lines: [LangStoryLine?], picture: String, words: [String] = [],
                         say: String = "", show: [String] = [], ctx: LangPlusContext? = nil) -> LangStoryPage? {
        let good = lines.compactMap { $0 }.filter { !$0.tokens.isEmpty }
        guard !good.isEmpty else { return nil }
        var keys: [String] = []
        for line in good {
            for token in line.tokens {
                if let key = token.key { keys.append(key) }
            }
        }
        let hasLatin = good.allSatisfy { !$0.tr.isEmpty }
        let sep = ctx.map { LangScript.joiner($0.code) } ?? " "
        return LangStoryPage(
            id: id,
            lines: good,
            picture: picture,
            t: good.map { closed($0.tokens.map { $0.t }.joined(separator: sep)) }.joined(separator: sep),
            en: good.map { closed($0.en) }.filter { !$0.isEmpty }.joined(separator: " "),
            tr: hasLatin ? good.map { closed($0.tr) }.joined(separator: " ") : "",
            say: say.isEmpty ? (ctx.map { guide($0, good) } ?? "") : say,
            words: unique(keys + words),
            show: unique(show)
        )
    }

    /// One word card on a line of its own ("Hola").
    static func wordLine(_ ctx: LangPlusContext, _ key: String) -> LangStoryLine? {
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        var tokens = splitWords(entry.t, ctx).map { LangToken(t: $0, key: key) }
        guard !tokens.isEmpty else { return nil }
        tokens[0].t = LangPicker.capitalised(tokens[0].t)
        return LangStoryLine(tokens: tokens, en: LangPicker.capitalised(entry.en), tr: LangPicker.capitalised(entry.tr))
    }

    /// A sentence from one of the language file's patterns. A pattern the translators marked as not yet
    /// sure is not used. `forms` replaces an item's words (an action word beside a feminine animal).
    static func patternLine(_ ctx: LangPlusContext, _ id: String, slots: [String: String],
                            forms: [String: LangEntry] = [:]) -> LangStoryLine? {
        guard let pattern = ctx.content.surePhrase(id: id) else { return nil }
        let lookup: (String) -> LangEntry? = { forms[$0] ?? ctx.get($0) }
        guard let filled = LangPicker.fill(t: pattern.t, en: pattern.en, slots: slots, code: ctx.code, known: LangScript.knownWords(ctx.content), lookup: lookup),
              !filled.tokens.isEmpty else { return nil }
        var latin = ""
        if !pattern.tr.isEmpty {
            var values: [String: String] = [:]
            for (name, value) in slots {
                let entry = lookup(value)
                let spelled = entry?.tr ?? ""
                values[name] = spelled.isEmpty ? (entry?.t ?? value) : spelled
            }
            latin = LanguagePack.fill(pattern.tr, values: values) ?? ""
        }
        return LangStoryLine(tokens: filled.tokens, en: filled.en, tr: latin)
    }

    // MARK: Today's story

    /// "Today's story": up to six pages.
    ///   here    a hello word, and "<today's animal> is here."
    ///   mood    today's weather sentence, with the weather sign
    ///   wears   "<animal> is wearing <clothes>." with the clothes that suit the weather (none on a cloudy day)
    ///   does    "<animal> <action>." (left out for an animal in the plus file's noAction list)
    ///   friend  a second animal of today, "... is here.", and a colour or number word with its swatch or dots
    ///   bye     a goodbye word
    /// A page whose words or pattern the language does not have is left out; fewer than three pages give nil.
    /// `moveOf` gives an animal's action word key and `random` picks among equally good words; both are for
    /// tests, and the app's own are used when they are left out.
    static func build(_ ctx: LangPlusContext,
                      moveOf: ((String) -> String?)? = nil,
                      random: ((Int) -> Int)? = nil) -> LangStoryBook? {
        let mood = ctx.weather.mood
        let night = !ctx.weather.isDay || mood == "clearNight"
        let today = ctx.animalsToday.filter { !(ctx.get(LangPlusContext.animalKey($0))?.t ?? "").isEmpty }
        guard let who = today.first else { return nil }
        let whoKey = LangPlusContext.animalKey(who)
        let store = ctx.store
        let code = ctx.code
        let now = store.nowMs

        func isNew(_ key: String) -> Bool {
            store.item(code, key).b < 1
        }
        // 0 ready to look at again, 1 well known, 2 met, 3 never met.
        func rank(_ key: String) -> Int {
            let item = store.item(code, key)
            if item.b < 1 { return 3 }
            if item.due <= now { return 0 }
            return item.b >= 3 ? 1 : 2
        }
        var newLeft = maxNewWords
        var fresh: [String] = []
        // The best of the candidates that the language has; a never-met word only while the story has room.
        func pick(_ candidates: [String], mix: Bool = false) -> String? {
            var have: [String] = []
            for key in candidates where !have.contains(key) {
                guard let entry = ctx.get(key), !entry.t.isEmpty else { continue }
                if newLeft <= 0 && isNew(key) { continue }
                have.append(key)
            }
            let ranks = have.map { rank($0) }
            guard let best = ranks.min() else { return nil }
            var top: [String] = []
            for (index, key) in have.enumerated() where ranks[index] == best { top.append(key) }
            var chosen = top[0]
            if mix && top.count > 1 {
                let index = random?(top.count) ?? Int.random(in: 0..<top.count)
                chosen = top[min(max(index, 0), top.count - 1)]
            }
            if isNew(chosen) {
                newLeft -= 1
                fresh.append(chosen)
            }
            return chosen
        }

        // What matters most for today is chosen first, so the two never-met words go to the weather and the animal.
        var clothes: String?
        if ctx.content.surePhrase(id: "wears") != nil, let wordID = clothesWord(forMood: mood) {
            clothes = pick([LangPlusContext.wordKey(wordID)])
        }
        var action: String?
        if ctx.content.surePhrase(id: "does") != nil, !(ctx.plus?.noAction ?? []).contains(who) {
            let move: String?
            if let moveOf = moveOf {
                move = moveOf(who)
            } else {
                move = moveWord(for: who)
            }
            if let move = move { action = pick([move]) }
        }
        let hello = pick(["w:hi"])
        let others = ctx.content.surePhrase(id: "here") != nil ? today.dropFirst().map { LangPlusContext.animalKey($0) } : []
        var extra: String?
        if !others.isEmpty {
            extra = pick(ctx.keys("w", group: "colours") + ctx.keys("w", group: "numbers"), mix: true)
        }
        let bye = pick(night ? ["w:goodnight", "w:bye", "w:seeyou"] : ["w:bye", "w:seeyou"])
        func showIfNew(_ key: String?) -> [String] {
            guard let key = key, fresh.contains(key) else { return [] }
            return [key]
        }

        var pages: [LangStoryPage] = []
        let helloLine = hello.flatMap { wordLine(ctx, $0) }
        if let page = makePage(id: "here", lines: [helloLine, patternLine(ctx, "here", slots: ["animal": whoKey])],
                               picture: "animal:\(who):0", words: [whoKey], show: showIfNew(hello), ctx: ctx) {
            pages.append(page)
        }

        let moodKey = LangPlusContext.moodKey(mood)
        if let entry = ctx.get(moodKey), !entry.t.isEmpty {
            let line = LangStoryLine(tokens: splitWords(entry.t, ctx).map { LangToken(t: $0, key: nil) }, en: entry.en, tr: entry.tr)
            if let page = makePage(id: "mood", lines: [line], picture: entry.icon, words: [moodKey], say: entry.say) {
                pages.append(page)
            }
        }

        if let clothes = clothes, let line = patternLine(ctx, "wears", slots: ["animal": whoKey, "clothes": clothes]) {
            let cell = clothesCell(LangPlusContext.itemID(of: clothes))
            if let page = makePage(id: "wears", lines: [line], picture: "animal:\(who):\(cell)", show: showIfNew(clothes), ctx: ctx) {
                pages.append(page)
            }
        }

        if let action = action {
            // Beside a feminine animal an action word takes its feminine form, in the languages that have one (Hebrew).
            var forms: [String: LangEntry] = [:]
            if let entry = ctx.get(action), let word = ctx.content.word(id: LangPlusContext.itemID(of: action)) {
                let form = word.form(gender: ctx.content.animals[who]?.g ?? "")
                var changed = entry
                changed.t = form.t
                changed.tr = form.tr.isEmpty ? entry.tr : form.tr
                changed.say = form.say.isEmpty ? entry.say : form.say
                forms[action] = changed
            }
            if let line = patternLine(ctx, "does", slots: ["animal": whoKey, "action": action], forms: forms),
               let page = makePage(id: "does", lines: [line], picture: "animal:\(who):1", show: showIfNew(action), ctx: ctx) {
                pages.append(page)
            }
        }

        if !others.isEmpty {
            let ranks = others.map { rank($0) }
            let best = ranks.min() ?? 0
            let friend = others[ranks.firstIndex(of: best) ?? 0]
            if let line = patternLine(ctx, "here", slots: ["animal": friend]) {
                let extraLine = extra.flatMap { wordLine(ctx, $0) }
                if let page = makePage(id: "friend", lines: [line, extraLine],
                                       picture: "animal:\(LangPlusContext.itemID(of: friend)):0",
                                       show: extra.map { [$0] } ?? [], ctx: ctx) {
                    pages.append(page)
                }
            }
        }

        if let bye = bye, let page = makePage(id: "bye", lines: [wordLine(ctx, bye)],
                                              picture: "animal:\(who):\(night ? 5 : 0)", show: showIfNew(bye), ctx: ctx) {
            pages.append(page)
        }

        guard pages.count >= minPages else { return nil }
        let used = unique(pages.flatMap { $0.words })
        return LangStoryBook(id: "today",
                             titleT: LangPicker.capitalised(ctx.plus?.prompt("today")?.t ?? ""),
                             titleEn: "Today's story",
                             pages: pages,
                             keys: used,
                             fresh: fresh.filter { used.contains($0) })
    }

    // MARK: Stories written by hand (the plus file)

    /// What is wrong with a written story, in plain words; empty when it can be shown. A story may only use
    /// word cards the language file has ("w:<id>"), so every word can be tapped, heard and saved.
    static func problems(_ ctx: LangPlusContext, _ story: LangPlusStory) -> [String] {
        var bad: [String] = []
        if story.id.isEmpty { bad.append("the story has no id") }
        if story.pages.isEmpty {
            bad.append("the story has no pages")
            return bad
        }
        if story.pages.count > 12 { bad.append("the story has more than 12 pages") }
        for (index, page) in story.pages.enumerated() {
            let name = "page \(index + 1)"
            if page.t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                bad.append("\(name) has no words in the language")
            }
            if !page.picture.isEmpty && LanguageIcon.parse(page.picture) == .letter {
                bad.append("\(name) has a picture the app does not have")
            }
            for key in page.words where LangPlusContext.kind(of: key) != "w" || ctx.get(key) == nil {
                bad.append("\(name) uses a word that is not in the language file: \(key)")
            }
        }
        return bad
    }

    /// Marks the words of a sentence that belong to a word card, so a tap can show its picture. A card's
    /// words are looked for as they are written; when the sentence drops the card's first word ("un", "la"),
    /// the rest is tried. `loose` are the cards whose words are not in the sentence.
    static func link(_ ctx: LangPlusContext, text: String, keys: [String]) -> (tokens: [LangToken], loose: [String]) {
        var tokens = splitWords(text, ctx).map { LangToken(t: $0, key: nil) }
        var loose: [String] = []
        for key in keys {
            let want = splitWords(bare(ctx.get(key)?.t ?? ""), ctx)
            var tries: [[String]] = []
            if !want.isEmpty { tries.append(want) }
            if want.count > 1 { tries.append(Array(want.dropFirst())) }
            var hit = false
            for run in tries where !hit {
                guard run.count <= tokens.count else { continue }
                for start in 0...(tokens.count - run.count) where !hit {
                    var matches = true
                    for (offset, word) in run.enumerated() {
                        let token = tokens[start + offset]
                        if token.key != nil || bare(token.t) != word {
                            matches = false
                            break
                        }
                    }
                    if matches {
                        for offset in 0..<run.count { tokens[start + offset].key = key }
                        hit = true
                    }
                }
            }
            if !hit { loose.append(key) }
        }
        return (tokens, loose)
    }

    /// The plus file's stories that have nothing wrong with them, ready to show (an id only once).
    static func authored(_ ctx: LangPlusContext) -> [LangStoryBook] {
        var result: [LangStoryBook] = []
        for story in ctx.plus?.stories ?? [] {
            guard problems(ctx, story).isEmpty, !result.contains(where: { $0.id == story.id }) else { continue }
            var pages: [LangStoryPage] = []
            for (index, page) in story.pages.enumerated() {
                let keys = unique(page.words)
                let linked = link(ctx, text: page.t.trimmingCharacters(in: .whitespacesAndNewlines), keys: keys)
                let newOnes = keys.filter { !linked.loose.contains($0) && ctx.store.item(ctx.code, $0).b < 1 }
                let line = LangStoryLine(tokens: linked.tokens, en: page.en, tr: page.tr)
                if let made = makePage(id: "p\(index + 1)", lines: [line], picture: page.picture, words: keys,
                                       say: page.say, show: linked.loose + newOnes, ctx: ctx) {
                    pages.append(made)
                }
            }
            guard !pages.isEmpty else { continue }
            result.append(LangStoryBook(id: story.id, titleT: story.title.t, titleEn: story.title.en, pages: pages,
                                        keys: unique(pages.flatMap { $0.words }), fresh: []))
        }
        return result
    }

    // MARK: The two questions

    /// Up to two picture questions about the story: who was in it (an animal), and what was in it (a word
    /// card with a picture). They are the runner's ordinary rounds and are saved in the ordinary way.
    static func questions(_ ctx: LangPlusContext, _ book: LangStoryBook) -> [any LangRound] {
        var rounds: [any LangRound] = []
        var tried = Set<String>()
        func ask(_ key: String) {
            guard rounds.count < 2, !tried.contains(key) else { return }
            tried.insert(key)
            guard let entry = ctx.get(key), entry.hasPicture,
                  let round = LangRounds.choice(ctx, key, prompt: .hear, answers: .picture) else { return }
            rounds.append(round)
        }
        let animals = book.keys.filter { LangPlusContext.kind(of: $0) == "a" }
        let words = book.keys.filter { LangPlusContext.kind(of: $0) == "w" }
        if let first = animals.first { ask(first) }
        for key in words { ask(key) }
        for key in animals.dropFirst() { ask(key) }
        return rounds
    }

    // MARK: Reading aloud

    /// The words a voice is given for a page, and where each word of the page starts in that text, counted
    /// as the voice counts (UTF-16 units), so a "word reached" call can be matched to the word on screen.
    static func spoken(_ page: LangStoryPage) -> (text: String, starts: [Int]) {
        var text = ""
        var starts: [Int] = []
        for line in page.lines {
            for (index, token) in line.tokens.enumerated() {
                if !text.isEmpty { text += " " }
                starts.append(text.utf16.count)
                let plain = LanguagePack.speakable(token.t)
                text += index == line.tokens.count - 1 ? closed(plain) : plain
            }
        }
        return (text, starts)
    }

    /// The index of the word that holds that place in the spoken text, or -1.
    static func tokenIndex(starts: [Int], at location: Int) -> Int {
        var found = -1
        for (index, start) in starts.enumerated() where start <= location { found = index }
        return found
    }

    /// The page's lines as the screen lays them out, with each word numbered across the page.
    static func rows(_ page: LangStoryPage) -> [LangStoryRow] {
        var rows: [LangStoryRow] = []
        var next = 0
        for (index, line) in page.lines.enumerated() {
            var words: [LangStoryWord] = []
            for token in line.tokens {
                words.append(LangStoryWord(id: next, token: token))
                next += 1
            }
            rows.append(LangStoryRow(id: index, words: words, tr: line.tr))
        }
        return rows
    }
}

// MARK: - Reading one story

/// Where the child is in a story, and what has been saved. No screen of its own, so it is unit-tested.
final class LangStoryReader: ObservableObject {
    let ctx: LangPlusContext
    let book: LangStoryBook
    @Published private(set) var index = 0
    /// The word that was tapped last on this page (its number across the page), or nil.
    @Published private(set) var tapped: Int?
    private var saved = Set<String>()
    private var startedAt = Date()

    init(ctx: LangPlusContext, book: LangStoryBook) {
        self.ctx = ctx
        self.book = book
        markPage()
    }

    var page: LangStoryPage {
        book.pages[min(max(index, 0), book.pages.count - 1)]
    }

    var isFirst: Bool { index <= 0 }
    var isLast: Bool { index >= book.pages.count - 1 }

    /// The item the tapped word belongs to, or nil.
    var tappedKey: String? {
        guard let tapped = tapped else { return nil }
        let tokens = page.lines.flatMap { $0.tokens }
        return tapped < tokens.count ? tokens[tapped].key : nil
    }

    /// The tapped word as written, when it belongs to no word card.
    var tappedText: String? {
        guard let tapped = tapped else { return nil }
        let tokens = page.lines.flatMap { $0.tokens }
        return tapped < tokens.count ? tokens[tapped].t : nil
    }

    func go(to wanted: Int) {
        let target = min(max(wanted, 0), book.pages.count - 1)
        guard target != index else { return }
        tapped = nil
        index = target
        markPage()
    }

    func next() { go(to: index + 1) }
    func back() { go(to: index - 1) }

    /// "Seen" is saved once for each item on each page in one reading, however often the page is heard,
    /// turned back to or tapped.
    private func markSeen(_ key: String) {
        let id = "\(index)|\(key)"
        guard !key.isEmpty, !saved.contains(id) else { return }
        saved.insert(id)
        ctx.store.record(ctx.code, key, skill: .l, result: .seen)
    }

    private func markPage() {
        for key in page.words { markSeen(key) }
    }

    /// A word was tapped. Gives back the words to say: a name of several words is said whole.
    @discardableResult
    func tap(_ position: Int) -> String? {
        let tokens = page.lines.flatMap { $0.tokens }
        guard position >= 0, position < tokens.count else { return nil }
        tapped = position
        guard let key = tokens[position].key else { return tokens[position].t }
        markSeen(key)
        var first = position
        var last = position
        while first > 0 && tokens[first - 1].key == key { first -= 1 }
        while last + 1 < tokens.count && tokens[last + 1].key == key { last += 1 }
        return tokens[first...last].map { $0.t }.joined(separator: LangScript.joiner(ctx.code))
    }

    /// True once a word of the story is well known: then "I'll read it myself" is offered.
    var canReadAlone: Bool {
        book.keys.contains { ctx.store.level(ctx.code, $0) >= 3 }
    }

    /// Adds the reading time to today's total. Safe to call more than once.
    func saveTime() {
        let seconds = Int(Date().timeIntervalSince(startedAt).rounded())
        startedAt = Date()
        ctx.store.addTime(ctx.code, seconds: min(seconds, 20 * 60))
    }
}

// MARK: - The voice for a page

/// Reads a page with a voice of the language and says which word the voice has reached, when the voice
/// tells it. A voice that says nothing about words leaves the whole sentence lit: no timing is made up.
final class LangStoryNarrator: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var starts: [Int] = []
    /// The utterance being read, held (not only its address): a late "cancelled" for the page before can then
    /// never be taken for the new page's end when the new utterance is made at the same address.
    private var current: AVSpeechUtterance?
    private var onWord: ((Int) -> Void)?
    private var onEnd: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Stops whatever is being read and starts `text`. `onEnd` is called on the main thread once, when the
    /// words end or are cut off.
    func read(_ text: String, starts: [Int], voice: AVSpeechSynthesisVoice, slow: Bool,
              onWord: @escaping (Int) -> Void, onEnd: @escaping () -> Void) {
        stop()
        guard !text.isEmpty else {
            onEnd()
            return
        }
        // Play even when the ring switch is off, as the context's own voice does.
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = slow ? LangVoice.slowRate : LangVoice.normalRate
        self.starts = starts
        self.onWord = onWord
        self.onEnd = onEnd
        current = utterance
        synthesizer.speak(utterance)
    }

    func stop() {
        current = nil
        onWord = nil
        let ended = onEnd
        onEnd = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        ended?()
    }

    private func finished(_ utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let current = self.current, current === utterance else { return }
            self.current = nil
            self.onWord = nil
            let ended = self.onEnd
            self.onEnd = nil
            ended?()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                           utterance: AVSpeechUtterance) {
        let location = characterRange.location
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let current = self.current, current === utterance else { return }
            let index = LangStory.tokenIndex(starts: self.starts, at: location)
            if index >= 0 { self.onWord?(index) }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finished(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finished(utterance)
    }
}

// MARK: - Laying words out

/// Words in rows that wrap, each row in the middle. It follows the layout direction it is given, so
/// Hebrew words run from the right.
struct LangStoryFlow: Layout {
    var spacing: CGFloat = 6

    private struct Arrangement {
        var frames: [CGRect] = []
        var size: CGSize = .zero
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> Arrangement {
        var result = Arrangement()
        var rows: [[Int]] = [[]]
        var rowWidths: [CGFloat] = [0]
        var rowHeights: [CGFloat] = [0]
        var sizes: [CGSize] = []
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            sizes.append(size)
            let row = rows.count - 1
            let needed = rowWidths[row] + (rows[row].isEmpty ? 0 : spacing) + size.width
            if !rows[row].isEmpty && needed > width {
                rows.append([index])
                rowWidths.append(size.width)
                rowHeights.append(size.height)
            } else {
                rows[row].append(index)
                rowWidths[row] = needed
                rowHeights[row] = max(rowHeights[row], size.height)
            }
        }
        let widest = rowWidths.max() ?? 0
        let full = width.isFinite ? width : widest
        result.frames = Array(repeating: .zero, count: subviews.count)
        var y: CGFloat = 0
        for (row, members) in rows.enumerated() {
            var x = max(0, (full - rowWidths[row]) / 2)
            for index in members {
                let size = sizes[index]
                result.frames[index] = CGRect(x: x, y: y + (rowHeights[row] - size.height) / 2, width: size.width, height: size.height)
                x += size.width + spacing
            }
            y += rowHeights[row] + (row < rows.count - 1 ? spacing : 0)
        }
        result.size = CGSize(width: full, height: y)
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, width: bounds.width)
        for (index, subview) in subviews.enumerated() where index < arrangement.frames.count {
            let frame = arrangement.frames[index]
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

// MARK: - The screens

/// Story Time: the list of stories (only when the language brings its own as well), a story, its two
/// questions, and "The end".
struct LangStoryView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var stage: Stage = .start
    /// Changes when a story is started afresh, so its screen starts afresh too.
    @State private var turn = 0

    enum Stage {
        case start
        case menu
        case reading(LangStoryBook, fromMenu: Bool)
        case questions(LangStoryBook, fromMenu: Bool, rounds: [any LangRound])
        case finished(LangStoryBook, fromMenu: Bool)
    }

    var body: some View {
        Group {
            switch stage {
            case .start:
                Color.clear
            case .menu:
                menu
            case .reading(let book, let fromMenu):
                LangStoryReaderView(ctx: ctx, book: book,
                                    backToMenu: menuAction(fromMenu),
                                    onEnd: { ended(book, fromMenu: fromMenu) })
                    .id(turn)
            case .questions(let book, let fromMenu, let rounds):
                LangRoundRunner(ctx: ctx, rounds: rounds, title: "Who was it? What was it?",
                                again: { LangStory.questions(ctx, book) },
                                onDone: { stage = .finished(book, fromMenu: fromMenu) })
                    .id(turn)
            case .finished(let book, let fromMenu):
                endCard(book, fromMenu: fromMenu)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
        .onAppear {
            guard case .start = stage else { return }
            if LangStory.authored(ctx).isEmpty, let today = LangStory.build(ctx) {
                stage = .reading(today, fromMenu: false)
            } else {
                stage = .menu
            }
        }
    }

    /// What "Stories" on a story's first page does; nil when the story was not opened from the list.
    private func menuAction(_ fromMenu: Bool) -> (() -> Void)? {
        guard fromMenu else { return nil }
        return { stage = .menu }
    }

    private func start(_ book: LangStoryBook, fromMenu: Bool) {
        ctx.stopSaying()
        turn += 1
        stage = .reading(book, fromMenu: fromMenu)
    }

    private func ended(_ book: LangStoryBook, fromMenu: Bool) {
        let rounds = LangStory.questions(ctx, book)
        turn += 1
        if rounds.isEmpty {
            stage = .finished(book, fromMenu: fromMenu)
        } else {
            stage = .questions(book, fromMenu: fromMenu, rounds: rounds)
        }
    }

    private func storyButton(_ book: LangStoryBook) -> some View {
        Button {
            start(book, fromMenu: true)
        } label: {
            VStack(spacing: 8) {
                ctx.picture(book.pages.first?.picture ?? "", size: 72)
                if book.titleT.isEmpty || book.id == "today" {
                    Text(book.titleEn.isEmpty ? "A story" : book.titleEn)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LanguageTargetText(text: book.titleT, pack: ctx.content, font: .headline, centered: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private var menu: some View {
        let today = LangStory.build(ctx)
        let written = LangStory.authored(ctx)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Story time")
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if today == nil && written.isEmpty {
                    Text("The story is not ready today. Look again tomorrow.")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    if let today = today {
                        storyButton(today)
                    }
                    ForEach(written) { book in
                        storyButton(book)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
    }

    private func endCard(_ book: LangStoryBook, fromMenu: Bool) -> some View {
        VStack(spacing: 16) {
            Text("The end")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if let animal = ctx.animalsToday.first {
                LangHopper(reduceMotion: ctx.reduceMotion) {
                    ctx.picture(LangPlusContext.animalKey(animal), size: 120)
                }
            }
            Text("You read the whole story.")
                .font(.title3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                // Both choices are the same size: neither is the "right" one.
                Button {
                    let again = book.id == "today" ? (LangStory.build(ctx) ?? book) : book
                    start(again, fromMenu: fromMenu)
                } label: {
                    Text("Read it again")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    ctx.close()
                } label: {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white)
    }
}

/// One story, a page at a time.
struct LangStoryReaderView: View {
    @ObservedObject var ctx: LangPlusContext
    /// Goes back to the list of stories from the first page; nil when there is no list.
    var backToMenu: (() -> Void)?
    /// Called when the child goes on from the last page.
    var onEnd: () -> Void

    @StateObject private var reader: LangStoryReader
    @State private var narrator = LangStoryNarrator()
    @State private var highlight: LangStoryHighlight = .none
    @State private var peeking = false
    @State private var showGuide = false
    @State private var readsAlone: Bool
    @State private var heardThisPage = false
    @Environment(\.palette) private var palette

    init(ctx: LangPlusContext, book: LangStoryBook, backToMenu: (() -> Void)? = nil, onEnd: @escaping () -> Void) {
        self.ctx = ctx
        self.backToMenu = backToMenu
        self.onEnd = onEnd
        _reader = StateObject(wrappedValue: LangStoryReader(ctx: ctx, book: book))
        _readsAlone = State(initialValue: ctx.store.settingBool(LangStory.selfSetting))
    }

    /// "I'll read it myself" is on, and offered.
    private var alone: Bool { readsAlone && reader.canReadAlone }

    var body: some View {
        let page = reader.page
        VStack(spacing: 12) {
            header
            ScrollView {
                VStack(spacing: 14) {
                    if !page.picture.isEmpty {
                        ctx.picture(page.picture, size: 150)
                    }
                    textBlock(page)
                    if peeking || ctx.store.settings.peekAlways, !page.en.isEmpty {
                        Text(page.en)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("In English: \(page.en)")
                    }
                    if showGuide, !page.say.isEmpty {
                        Text(page.say)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Sound guide: \(page.say)")
                    }
                    tappedCard
                    shownWords(page)
                }
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            tools(page)
            nav
        }
        .padding(16)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
        .onAppear { pageShown() }
        .onChange(of: reader.index) { pageShown() }
        .onDisappear {
            quiet()
            reader.saveTime()
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 12) {
            if reader.book.titleT.isEmpty {
                Text(reader.book.titleEn.isEmpty ? "A story" : reader.book.titleEn)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            } else {
                LanguageTargetText(text: reader.book.titleT, pack: ctx.content, font: .title2.bold())
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            // One dot for each page. They always run from left to right, in every language.
            HStack(spacing: 6) {
                ForEach(0..<reader.book.pages.count, id: \.self) { position in
                    Circle()
                        .fill(position < reader.index ? Color.white : Color.white.opacity(0.3))
                        .overlay(Circle().stroke(Color.white, lineWidth: position == reader.index ? 2 : 0))
                        .frame(width: 12, height: 12)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(reader.index + 1) of \(reader.book.pages.count)")
        }
    }

    private func textBlock(_ page: LangStoryPage) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 6) {
            ForEach(LangStory.rows(page)) { row in
                LangStoryFlow(spacing: 6) {
                    ForEach(row.words) { word in
                        wordButton(word)
                    }
                }
                // Only the words run from the right in Hebrew; the rest of the screen does not turn round.
                .environment(\.layoutDirection, ctx.isRightToLeft ? .rightToLeft : .leftToRight)
                LanguageRomanised(text: row.tr, centered: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: shape)
        // The whole sentence is marked with a dashed line (a shape, not only a colour) while it is read.
        .overlay(shape.stroke(Color.white.opacity(highlight == .all ? 1 : 0), style: StrokeStyle(lineWidth: 3, dash: [8, 6])))
    }

    private func wordButton(_ word: LangStoryWord) -> some View {
        let isNow = highlight == .word(word.id)
        let isTapped = reader.tapped == word.id
        return Button {
            tap(word.id)
        } label: {
            Text(LanguagePack.attributed(word.token.t, code: ctx.code))
                .font(.title2.bold())
                .underline(isNow)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 48)
                .background(isNow ? Color.white : Color.white.opacity(isTapped ? 0.3 : 0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(isNow ? palette.card : Color.white)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isTapped ? .isSelected : [])
    }

    private func wordCard(_ entry: LangEntry, size: CGFloat) -> some View {
        HStack(spacing: 12) {
            if entry.hasPicture {
                ctx.picture(entry.key, size: size)
            }
            VStack(spacing: 2) {
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .title3.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                LanguageSayGuide(say: entry.say, centered: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// The word that was tapped: its picture, how it is written and how to say it.
    @ViewBuilder
    private var tappedCard: some View {
        if let key = reader.tappedKey, let entry = ctx.get(key) {
            wordCard(entry, size: 88)
        } else if let text = reader.tappedText {
            LanguageTargetText(text: text, pack: ctx.content, font: .title2.bold(), centered: true)
                .padding(10)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    /// Words that show their picture without a tap: never-met words, and the colour or number.
    @ViewBuilder
    private func shownWords(_ page: LangStoryPage) -> some View {
        let entries = page.show.compactMap { ctx.get($0) }
        if !entries.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                ForEach(entries) { entry in
                    wordCard(entry, size: 72)
                }
            }
        }
    }

    private func tools(_ page: LangStoryPage) -> some View {
        let hidden = alone && !heardThisPage
        return VStack(spacing: 10) {
            if reader.canReadAlone {
                Button {
                    readsAlone.toggle()
                    ctx.store.setSetting(LangStory.selfSetting, .bool(readsAlone))
                    heardThisPage = false
                    if readsAlone { quiet() }
                } label: {
                    Label("I'll read it myself", systemImage: readsAlone ? "checkmark.circle.fill" : "circle")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(readsAlone ? .isSelected : [])
            }
            HStack(spacing: 12) {
                if ctx.hasVoice {
                    if hidden {
                        Button {
                            heardThisPage = true
                            hear(slow: false)
                        } label: {
                            Text("I read it. Now let me hear it")
                                .font(.headline)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 52)
                                .background(Color.white.opacity(0.18), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        toolButton("speaker.wave.2.fill", label: "Hear the page", on: false) { hear(slow: false) }
                        toolButton("tortoise.fill", label: "Hear the page slowly", on: false) { hear(slow: true) }
                    }
                } else if !page.say.isEmpty {
                    toolButton("text.bubble.fill", label: "Sound guide", on: showGuide) { showGuide.toggle() }
                }
                if !ctx.store.settings.peekAlways, !page.en.isEmpty {
                    toolButton("eye.fill", label: "Peek at the English", on: peeking) { peeking.toggle() }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func toolButton(_ symbol: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(minWidth: 52, minHeight: 52)
                .background(on ? Color.white : Color.white.opacity(0.18), in: Circle())
                .foregroundStyle(on ? palette.card : Color.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var nav: some View {
        HStack(spacing: 12) {
            if !reader.isFirst || backToMenu != nil {
                Button {
                    quiet()
                    if reader.isFirst {
                        backToMenu?()
                    } else {
                        reader.back()
                    }
                } label: {
                    Text(reader.isFirst ? "Stories" : "Back")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button {
                quiet()
                if reader.isLast {
                    reader.saveTime()
                    onEnd()
                } else {
                    reader.next()
                }
            } label: {
                Text(reader.isLast ? "The end" : "Next")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.white, in: Capsule())
                    .foregroundStyle(palette.card)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Doing

    /// Stops every voice and takes the light off the words.
    private func quiet() {
        narrator.stop()
        ctx.stopSaying()
        highlight = .none
    }

    private func pageShown() {
        quiet()
        peeking = false
        showGuide = false
        heardThisPage = false
        if !alone && ctx.hasVoice { hear(slow: false) }
    }

    private func hear(slow: Bool) {
        quiet()
        // Only ever a voice of the language itself; with none, nothing is said.
        guard ctx.hasVoice, let voice = LangPlusContext.systemVoice(ctx.content) else { return }
        let spoken = LangStory.spoken(reader.page)
        let shown = reader.index
        // The whole sentence, until the voice itself says which word it is on.
        highlight = .all
        narrator.read(spoken.text, starts: spoken.starts, voice: voice, slow: slow || ctx.store.settings.slow,
                      onWord: { position in
                          if reader.index == shown { highlight = .word(position) }
                      },
                      onEnd: {
                          if reader.index == shown { highlight = .none }
                      })
    }

    private func tap(_ position: Int) {
        quiet()
        if let words = reader.tap(position) {
            ctx.say(words, slow: nil)
        }
    }
}
