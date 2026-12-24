import SwiftUI
import UIKit

// Language Animals "plus", feature 8: Fill the Gap (a sentence with one word missing, and a picture).
//
// The child sees a picture and a sentence with one word missing (the gap is drawn as a lily pad), hears the
// sentence with a short quiet pause where the word belongs, and picks the missing word from 2 to 4 tiles.
// Nothing is timed or counted against the child: the shared round runner gives the kind feedback and saves
// each answer.
//
// Which sentence an item gets:
//   a clothes word   "{animal} wears {clothes}."  The animal is the one in the word's own picture, so the
//                    picture and the sentence always agree. A clothes word with no picture cannot be asked.
//   an action word   "{animal} {action}."  The same rule. Animals in the plus file's noAction list are left
//                    out, and where the language has a feminine form of the action (Hebrew) it follows the animal.
//   an animal        the same two sentences with the animal's name missing, only once the animal is in box 4 or 5.
//   a weather sentence ("m:sunny")  one word of the sentence is missing. The other tiles are the words that
//                    stand in the same place in the language's other weather sentences ("Hace sol / viento /
//                    calor"), so every tile makes a real sentence and only one matches the weather sign.
//   a weather word   ("w:sun")  the weather sentence with the same sign, when the missing word is that word.
// Colours, numbers, body, nature and hello words have no sentence here: no round is made for them.
//
// The other tiles always come from the same kind of word, so every choice is good grammar, and never one
// that would also be true of the picture (the same picture, or the same outfit on another animal).
//
// Tiles: written words (reading, skill r) or speaker tiles (listening, skill l). With a voice: speaker tiles
// in boxes 0-1 (a child who cannot read yet can still play), written words in box 2, and from box 3 the two
// take turns. With no voice for the language (Belize Kriol): written words with the sound guide under each.
// Nothing is ever read with another language's voice.

/// The kind of sentence an item can have here.
enum LangGapSlot: String, Equatable {
    case clothes, action, weather, animal, mood
}

/// What the answer tiles are.
enum LangGapTiles: String, Equatable {
    /// Written in the language.
    case text
    /// Speaker tiles: each plays its word and has a "Choose" button.
    case sound
}

/// A word from another weather sentence that could stand in the gap.
struct LangGapMate: Equatable {
    /// The other sentence's key ("m:windy").
    var id: String
    var t: String
    var icon: String
}

/// A sentence with its gap.
struct LangGapCloze: Equatable {
    /// The item the answer is saved under. Every token of the gap carries this key.
    var key: String
    var slot: LangGapSlot
    /// The picture beside the sentence, as an icon spec.
    var picture: String
    /// The whole sentence in the language, in English and (when the language has it) in Latin letters.
    var t: String
    var en: String
    var tr: String
    /// The sentence split on spaces, in reading order (for Hebrew: logical order, first word first).
    var tokens: [LangToken]
    /// The gap is the tokens `gapStart ..< gapEnd`.
    var gapStart: Int
    var gapEnd: Int
    /// Marks around the gap that stay on screen ("¡" before, "." after).
    var lead: String
    var trail: String
    /// The words that belong in the gap, without those marks.
    var answer: String
    /// What is said before and after the quiet moment. Empty when there is nothing to say.
    var before: String
    var after: String
    var animalKey: String
    var wordKey: String
    /// For weather sentences: the words that could stand in the gap in other weather sentences.
    var mates: [LangGapMate]
}

/// One answer tile.
struct LangGapOption: Equatable, Identifiable {
    /// The item's key (for a weather sentence's other tiles: that sentence's key).
    var id: String
    var t: String
    var tr: String
    var say: String
    var isRight: Bool
}

/// One piece of the sentence as it is drawn, in reading order.
enum LangGapPiece: Equatable {
    case word(String)
    case gap(lead: String, trail: String)
}

/// One Fill the Gap round.
struct LangGapRound: LangRound {
    let key: String
    let skill: LangSkill
    let tiles: LangGapTiles
    let cloze: LangGapCloze
    /// The tiles in the order shown; the right one is among them.
    let options: [LangGapOption]

    /// Hear-again says the sentence without the missing word, so it never gives the answer away.
    var replayText: String? {
        let said = [cloze.before, cloze.after].filter { !$0.isEmpty }.joined(separator: " ")
        return said.isEmpty ? nil : said
    }

    var peekText: String? {
        cloze.en.isEmpty ? nil : cloze.en
    }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangGapRoundView(round: self, api: api))
    }
}

enum LangGap {
    static let title = "Fill the gap"
    /// Rounds in one sitting, at most.
    static let size = 6
    /// The quiet moment where the missing word belongs.
    static let pauseSeconds: TimeInterval = 0.6
    /// An animal's name is only ever the missing word from this box on.
    static let animalGapBox = 4

    // MARK: Small helpers

    private static let startMarks: Set<Character> = ["¡", "¿", "«", "\"", "“", "„", "(", "["]
    private static let endMarks: Set<Character> = [".", ",", "!", "?", ";", ":", "…", "»", "\"", "”", ")", "]"]

    /// A word with the marks around it taken off: "¡sol!" gives ("¡", "sol", "!").
    static func bare(_ token: String) -> (lead: String, core: String, trail: String) {
        var characters = Array(token)
        var leadCount = 0
        while leadCount < characters.count, startMarks.contains(characters[leadCount]) { leadCount += 1 }
        let lead = String(characters[0..<leadCount])
        characters.removeFirst(leadCount)
        var trailCount = 0
        while trailCount < characters.count, endMarks.contains(characters[characters.count - 1 - trailCount]) { trailCount += 1 }
        // Something has to be left: a token that is all marks keeps them.
        if trailCount >= characters.count { trailCount = 0 }
        let trail = String(characters[(characters.count - trailCount)...])
        characters.removeLast(trailCount)
        return (lead, String(characters), trail)
    }

    /// A word as it is compared: no marks around it, lower case.
    static func norm(_ token: String) -> String {
        bare(token).core.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func hasLetter(_ text: String) -> Bool {
        text.contains { $0.isLetter }
    }

    private static func words(_ text: String, _ ctx: LangPlusContext) -> [String] {
        // At spaces; in Chinese and Japanese at the content's own words (LangScript).
        LangScript.words(text, code: ctx.code, known: LangScript.knownWords(ctx.content))
    }

    /// "animal:golden:6" gives ("animal", "golden", 6); nil for no picture. `cell` is nil unless it is an animal.
    static func iconParts(_ icon: String) -> (kind: String, id: String, cell: Int?)? {
        let parts = icon.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, !parts[1].isEmpty else { return nil }
        var cell: Int? = nil
        if parts[0] == "animal" {
            let given = parts.count > 2 ? (Int(parts[2]) ?? 0) : 0
            cell = min(9, max(0, given))
        }
        return (parts[0], parts[1], cell)
    }

    /// The kind of sentence a key can have here, or nil.
    static func slot(_ ctx: LangPlusContext, _ key: String) -> LangGapSlot? {
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        switch entry.kind {
        case "a":
            return .animal
        case "m":
            return .mood
        case "w":
            switch entry.group {
            case "clothes": return .clothes
            case "actions": return .action
            case "weather": return .weather
            default: return nil
            }
        default:
            return nil
        }
    }

    /// A word as it stands beside this animal: where the language has a feminine form of an action (Hebrew)
    /// and the animal is feminine, that form is used.
    static func form(_ ctx: LangPlusContext, _ wordKey: String, animalKey: String) -> LangEntry? {
        guard var entry = ctx.get(wordKey) else { return nil }
        guard entry.group == "actions", let word = ctx.content.word(id: LangPlusContext.itemID(of: wordKey)) else { return entry }
        let gender = ctx.content.animals[LangPlusContext.itemID(of: animalKey)]?.g ?? ""
        let shape = word.form(gender: gender)
        if !shape.t.isEmpty { entry.t = shape.t }
        if !shape.tr.isEmpty { entry.tr = shape.tr }
        if !shape.say.isEmpty { entry.say = shape.say }
        return entry
    }

    private static func noAction(_ ctx: LangPlusContext) -> [String] {
        ctx.plus?.noAction ?? []
    }

    /// The action word for how an animal moves ("w:hops"), when the language has it.
    static func moveWordKey(_ ctx: LangPlusContext, animalID: String) -> String? {
        let moves = ["hop": "hops", "climb": "climbs", "walk": "walks", "run": "runs", "fly": "flies", "slither": "slithers"]
        guard let animal = AnimalLibrary.animal(id: animalID), let wordID = moves[animal.move] else { return nil }
        let key = LangPlusContext.wordKey(wordID)
        return ctx.get(key) == nil ? nil : key
    }

    // MARK: The sentence and its gap

    /// Turns a split sentence into a cloze: finds the run of tokens that belong to `key`.
    private static func finish(key: String, slot: LangGapSlot, picture: String, t: String, en: String, tr: String,
                               tokens: [LangToken], animalKey: String, wordKey: String) -> LangGapCloze? {
        let places = tokens.indices.filter { tokens[$0].key == key }
        guard let start = places.first, let last = places.last else { return nil }
        let end = last + 1
        // The missing word must be one unbroken run, and something of the sentence has to be left.
        guard end - start == places.count, tokens.count > places.count else { return nil }
        let lead = bare(tokens[start].t).lead
        let trail = bare(tokens[end - 1].t).trail
        var gapWords = tokens[start..<end].map { $0.t }
        gapWords[0] = String(gapWords[0].dropFirst(lead.count))
        gapWords[gapWords.count - 1] = String(gapWords[gapWords.count - 1].dropLast(trail.count))
        let sep = LangScript.looksSpaceless(t) ? "" : " " // Chinese and Japanese have no spaces between words
        let before = tokens[..<start].map { $0.t }.joined(separator: sep)
        let after = tokens[end...].map { $0.t }.joined(separator: sep)
        return LangGapCloze(key: key, slot: slot, picture: picture, t: t, en: en, tr: tr, tokens: tokens,
                            gapStart: start, gapEnd: end, lead: lead, trail: trail,
                            answer: gapWords.joined(separator: sep),
                            before: hasLetter(before) ? before : "", after: hasLetter(after) ? after : "",
                            animalKey: animalKey, wordKey: wordKey, mates: [])
    }

    private static func sentence(_ ctx: LangPlusContext, key: String, slot: LangGapSlot, phraseID: String,
                                 animalKey: String, wordKey: String, picture: String) -> LangGapCloze? {
        let name = phraseID == "wears" ? "clothes" : "action"
        guard let pattern = ctx.phrase(phraseID), pattern.t.contains("{animal}"), pattern.t.contains("{\(name)}"),
              let animal = ctx.get(animalKey), !animal.t.isEmpty,
              let word = form(ctx, wordKey, animalKey: animalKey), !word.t.isEmpty else { return nil }
        let slots: [String: String] = ["animal": animalKey, name: wordKey]
        let lookup: (String) -> LangEntry? = { value in
            value == wordKey ? word : ctx.get(value)
        }
        guard let filled = LangPicker.fill(t: pattern.t, en: pattern.en, slots: slots, code: ctx.code, known: LangScript.knownWords(ctx.content), lookup: lookup) else { return nil }
        var romanised = ""
        if !pattern.tr.isEmpty {
            let latinLookup: (String) -> LangEntry? = { value in
                guard var entry = lookup(value) else { return nil }
                if !entry.tr.isEmpty { entry.t = entry.tr }
                return entry
            }
            romanised = LangPicker.fill(t: pattern.tr, en: "", slots: slots, lookup: latinLookup)?.t ?? ""
        }
        return finish(key: key, slot: slot, picture: picture, t: filled.t, en: filled.en, tr: romanised,
                      tokens: filled.tokens, animalKey: animalKey, wordKey: wordKey)
    }

    private static func wordCloze(_ ctx: LangPlusContext, _ key: String, slot: LangGapSlot) -> LangGapCloze? {
        // No picture of an animal with it: no sentence.
        guard let entry = ctx.get(key), let picture = iconParts(entry.icon), picture.kind == "animal" else { return nil }
        if slot == .action && noAction(ctx).contains(picture.id) { return nil }
        return sentence(ctx, key: key, slot: slot, phraseID: slot == .clothes ? "wears" : "does",
                        animalKey: LangPlusContext.animalKey(picture.id), wordKey: key, picture: entry.icon)
    }

    private static func animalCloze(_ ctx: LangPlusContext, _ key: String, anyBox: Bool) -> LangGapCloze? {
        if !anyBox && ctx.store.item(ctx.code, key).b < animalGapBox { return nil }
        let id = LangPlusContext.itemID(of: key)
        let skip = noAction(ctx).contains(id)
        // A clothes or action word whose own picture shows this animal.
        for group in ["clothes", "actions"] {
            if group == "actions" && skip { continue }
            for wordKey in ctx.keys("w", group: group) {
                guard let word = ctx.get(wordKey), let picture = iconParts(word.icon),
                      picture.kind == "animal", picture.id == id else { continue }
                if let made = sentence(ctx, key: key, slot: .animal, phraseID: group == "clothes" ? "wears" : "does",
                                       animalKey: key, wordKey: wordKey, picture: word.icon) {
                    return made
                }
            }
        }
        // Otherwise how the animal moves, beside its plain picture.
        guard !skip, let move = moveWordKey(ctx, animalID: id) else { return nil }
        return sentence(ctx, key: key, slot: .animal, phraseID: "does", animalKey: key, wordKey: move, picture: "animal:" + id)
    }

    /// A weather sentence with one word missing. The word is the one place where this sentence differs from
    /// the most other weather sentences; those sentences' words become the other tiles. `scoreKey` is the
    /// item the answer is saved under: the sentence itself, or a weather word when that is the missing word.
    private static func moodCloze(_ ctx: LangPlusContext, _ moodKey: String, scoreKey: String) -> LangGapCloze? {
        guard let me = ctx.get(moodKey), !me.t.isEmpty, !me.icon.isEmpty else { return nil }
        let mine = words(me.t, ctx)
        // A one-word sentence would be all gap.
        guard mine.count >= 2 else { return nil }
        var others: [(entry: LangEntry, tokens: [String])] = []
        for key in ctx.keys("m") where key != moodKey {
            guard let entry = ctx.get(key), !entry.t.isEmpty, !entry.icon.isEmpty, entry.icon != me.icon else { continue }
            let tokens = words(entry.t, ctx)
            if tokens.count == mine.count { others.append((entry: entry, tokens: tokens)) }
        }
        var best = -1
        var mates: [(entry: LangEntry, tokens: [String])] = []
        for index in mine.indices {
            var found: [(entry: LangEntry, tokens: [String])] = []
            for other in others {
                var fits = true
                for place in mine.indices {
                    let theirs = norm(other.tokens[place])
                    let ours = norm(mine[place])
                    if place == index {
                        if theirs.isEmpty || theirs == ours { fits = false }
                    } else if theirs != ours {
                        fits = false
                    }
                    if !fits { break }
                }
                if fits { found.append(other) }
            }
            if !found.isEmpty && found.count >= mates.count {
                best = index
                mates = found
            }
        }
        guard best >= 0, !norm(mine[best]).isEmpty else { return nil }
        var tokens: [LangToken] = []
        for (index, word) in mine.enumerated() {
            tokens.append(LangToken(t: word, key: index == best ? scoreKey : nil))
        }
        guard var made = finish(key: scoreKey, slot: .mood, picture: me.icon, t: me.t, en: me.en, tr: me.tr,
                                tokens: tokens, animalKey: "", wordKey: "") else { return nil }
        var seen: Set<String> = [norm(made.answer)]
        var icons: Set<String> = [me.icon]
        for mate in mates {
            let word = bare(mate.tokens[best]).core
            let plain = norm(word)
            guard !seen.contains(plain), !icons.contains(mate.entry.icon) else { continue }
            seen.insert(plain)
            icons.insert(mate.entry.icon)
            made.mates.append(LangGapMate(id: mate.entry.key, t: word, icon: mate.entry.icon))
        }
        return made.mates.isEmpty ? nil : made
    }

    private static func weatherCloze(_ ctx: LangPlusContext, _ key: String) -> LangGapCloze? {
        guard let word = ctx.get(key), !word.icon.isEmpty, let lastWord = words(word.t, ctx).last else { return nil }
        let wanted = norm(lastWord)
        guard !wanted.isEmpty else { return nil }
        for moodKey in ctx.keys("m") {
            guard let mood = ctx.get(moodKey), mood.icon == word.icon,
                  var made = moodCloze(ctx, moodKey, scoreKey: key), norm(made.answer) == wanted else { continue }
            made.slot = .weather
            return made
        }
        return nil
    }

    /// The sentence with its gap for an item, or nil when the item has no usable sentence here.
    /// `anyBox` lets an animal's name be the gap whatever its box (for tests).
    static func makeCloze(_ ctx: LangPlusContext, _ key: String, anyBox: Bool = false) -> LangGapCloze? {
        guard let kind = slot(ctx, key) else { return nil }
        switch kind {
        case .clothes, .action:
            return wordCloze(ctx, key, slot: kind)
        case .animal:
            return animalCloze(ctx, key, anyBox: anyBox)
        case .mood:
            return moodCloze(ctx, key, scoreKey: key)
        case .weather:
            return weatherCloze(ctx, key)
        }
    }

    /// The sentence as it is drawn before the answer: its words in reading order, with one piece for the gap.
    static func pieces(_ cloze: LangGapCloze) -> [LangGapPiece] {
        var result: [LangGapPiece] = []
        for (index, token) in cloze.tokens.enumerated() {
            if index == cloze.gapStart {
                result.append(.gap(lead: cloze.lead, trail: cloze.trail))
            } else if index < cloze.gapStart || index >= cloze.gapEnd {
                result.append(.word(token.t))
            }
        }
        return result
    }

    // MARK: The tiles

    /// True when this other item would also be true of the picture, so it must not be offered.
    static func fitsPicture(_ ctx: LangPlusContext, _ cloze: LangGapCloze, _ entry: LangEntry) -> Bool {
        if !entry.icon.isEmpty && entry.icon == cloze.picture { return true }
        let shown = iconParts(cloze.picture)
        let other = iconParts(entry.icon)
        // Cells 6 to 9 are outfits: the same cell on another animal shows the same clothes.
        if cloze.slot == .clothes, let shown = shown, let other = other,
           shown.kind == "animal", other.kind == "animal", shown.cell == other.cell {
            return true
        }
        if cloze.slot == .animal {
            let id = LangPlusContext.itemID(of: entry.key)
            if let shown = shown, shown.kind == "animal", shown.id == id { return true }
            // Two frogs look like one answer.
            let mine = ctx.content.animals[LangPlusContext.itemID(of: cloze.key)]?.kind ?? ""
            let theirs = ctx.content.animals[id]?.kind ?? ""
            if !mine.isEmpty && mine == theirs { return true }
        }
        return false
    }

    /// The tiles in the order shown, the right one among them, or nil when there is nothing else to offer.
    /// `count` nil means 2, 3 or 4 by the item's box.
    static func makeOptions(_ ctx: LangPlusContext, _ cloze: LangGapCloze, count: Int? = nil) -> [LangGapOption]? {
        var generator = SystemRandomNumberGenerator()
        return makeOptions(ctx, cloze, count: count, using: &generator)
    }

    static func makeOptions<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ cloze: LangGapCloze, count: Int? = nil,
                                                      using generator: inout G) -> [LangGapOption]? {
        let byBox = LangProgressStore.choiceCount(box: ctx.store.item(ctx.code, cloze.key).b)
        let wanted = min(4, max(2, count ?? byBox))
        var others: [LangGapOption] = []
        let own: LangGapOption
        if cloze.slot == .mood || cloze.slot == .weather {
            for mate in cloze.mates.shuffled(using: &generator).prefix(wanted - 1) {
                others.append(LangGapOption(id: mate.id, t: mate.t, tr: "", say: "", isRight: false))
            }
            own = LangGapOption(id: cloze.key, t: cloze.answer, tr: "", say: "", isRight: true)
        } else {
            guard let target = ctx.get(cloze.key) else { return nil }
            let keys = LangPicker.distractors(ctx, cloze.key, n: 999, mode: .meaning, requirePicture: false, using: &generator)
            for key in keys {
                if others.count >= wanted - 1 { break }
                guard let entry = ctx.get(key), entry.group == target.group, !fitsPicture(ctx, cloze, entry) else { continue }
                let shown = cloze.slot == .action ? (form(ctx, key, animalKey: cloze.animalKey) ?? entry) : entry
                others.append(LangGapOption(id: key, t: shown.t, tr: shown.tr, say: shown.say, isRight: false))
            }
            let mine = cloze.slot == .action ? (form(ctx, cloze.key, animalKey: cloze.animalKey) ?? target) : target
            own = LangGapOption(id: cloze.key, t: mine.t, tr: mine.tr, say: mine.say, isRight: true)
        }
        guard !others.isEmpty else { return nil }
        var all = [own]
        all.append(contentsOf: others)
        return all.shuffled(using: &generator)
    }

    /// Written or speaker tiles, by the item's box, how often it has been answered, and whether there is a voice.
    static func tiles(box: Int, answered: Int, hasVoice: Bool) -> LangGapTiles {
        guard hasVoice else { return .text }
        if box <= 1 { return .sound }
        if box == 2 { return .text }
        // From box 3 the two take turns.
        return answered % 2 == 0 ? .text : .sound
    }

    static func tiles(_ ctx: LangPlusContext, _ key: String) -> LangGapTiles {
        let item = ctx.store.item(ctx.code, key)
        return tiles(box: item.b, answered: item.n, hasVoice: ctx.hasVoice)
    }

    // MARK: Rounds and sittings

    /// A round about one item, or nil when it has no usable sentence here (colours, numbers, a word with no
    /// picture, an animal below box 4, nothing else to offer).
    static func gapRound(_ ctx: LangPlusContext, _ key: String, tiles wanted: LangGapTiles? = nil, count: Int? = nil,
                         anyBox: Bool = false) -> LangGapRound? {
        guard let made = makeCloze(ctx, key, anyBox: anyBox), let options = makeOptions(ctx, made, count: count) else { return nil }
        let kind: LangGapTiles = ctx.hasVoice ? (wanted ?? tiles(ctx, key)) : .text
        return LangGapRound(key: key, skill: kind == .sound ? .l : .r, tiles: kind, cloze: made, options: options)
    }

    /// The same round as the registry and the other features (Today's Hop) see it.
    static func round(_ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        gapRound(ctx, key)
    }

    /// Every key that has a usable sentence here, in the content's order: clothes, actions, weather words,
    /// weather sentences, animals.
    static func poolKeys(_ ctx: LangPlusContext, anyBox: Bool = false) -> [String] {
        var all = ctx.keys("w", group: "clothes")
        all.append(contentsOf: ctx.keys("w", group: "actions"))
        all.append(contentsOf: ctx.keys("w", group: "weather"))
        all.append(contentsOf: ctx.keys("m"))
        all.append(contentsOf: ctx.keys("a"))
        return all.filter { key in
            guard let made = makeCloze(ctx, key, anyBox: anyBox) else { return false }
            return makeOptions(ctx, made, count: 2) != nil
        }
    }

    /// The items for one sitting: only ones the child has already met, ready ones first.
    static func sessionKeys(_ ctx: LangPlusContext) -> [String] {
        let met = poolKeys(ctx).filter { ctx.store.item(ctx.code, $0).b >= 1 }
        return LangPicker.pickSession(ctx, pool: met, size: size, maxNew: 0)
    }

    static func sessionRounds(_ ctx: LangPlusContext) -> [LangGapRound] {
        sessionKeys(ctx).compactMap { gapRound(ctx, $0) }
    }

    /// True when the language has at least one sentence that can be asked (whatever the child has met so far).
    static func canPlay(_ ctx: LangPlusContext) -> Bool {
        var keys = ctx.keys("w", group: "clothes")
        keys.append(contentsOf: ctx.keys("w", group: "actions"))
        keys.append(contentsOf: ctx.keys("m"))
        return keys.contains { key in
            guard let made = makeCloze(ctx, key) else { return false }
            return makeOptions(ctx, made, count: 2) != nil
        }
    }

    // MARK: Drawing

    /// The lily pad that stands for the missing word, drawn here in code: an oval leaf with a notch.
    static func padImage(humming: Bool) -> UIImage {
        let scale = min(2.0, max(1.0, UIFontMetrics.default.scaledValue(for: 1.0)))
        let size = CGSize(width: 76 * scale, height: 34 * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let path = UIBezierPath()
            path.move(to: center)
            var degrees = 20.0
            while degrees <= 340.0 {
                let angle = degrees * Double.pi / 180
                path.addLine(to: CGPoint(x: center.x + CGFloat(cos(angle)) * (size.width / 2 - 2),
                                         y: center.y + CGFloat(sin(angle)) * (size.height / 2 - 2)))
                degrees += 4
            }
            path.close()
            (humming ? UIColor(red: 0.62, green: 0.90, blue: 0.56, alpha: 1) : UIColor(red: 0.36, green: 0.72, blue: 0.36, alpha: 1)).setFill()
            path.fill()
            UIColor.white.setStroke()
            path.lineWidth = humming ? 4 : 2
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    /// The sentence as one piece of text, so it wraps and runs in the language's own direction. Before the
    /// answer the gap is the lily pad; afterwards the missing words stand there, underlined.
    static func sentenceText(_ cloze: LangGapCloze, code: String, filled: Bool, humming: Bool) -> Text {
        var result = Text(verbatim: "")
        var first = true
        for piece in pieces(cloze) {
            if !first { result = result + Text(verbatim: LangScript.joiner(code)) }
            first = false
            switch piece {
            case .word(let word):
                result = result + Text(LanguagePack.attributed(word, code: code))
            case .gap(let lead, let trail):
                let middle: Text = filled
                    ? Text(LanguagePack.attributed(cloze.answer, code: code)).underline()
                    : Text(Image(uiImage: padImage(humming: humming))).baselineOffset(-8)
                result = result + Text(verbatim: lead) + middle + Text(verbatim: trail)
            }
        }
        return result
    }

    // MARK: The feature

    static let feature = LangFeature(
        id: "gap",
        title: LangGap.title,
        icon: "animal:glass-manduriacu:7",
        order: 8,
        available: { ctx in LangGap.canPlay(ctx) },
        makeView: { ctx in AnyView(LangGapView(ctx: ctx)) },
        makeRound: { ctx, key in LangGap.round(ctx, key) }
    )
}

// MARK: - One round's screen

struct LangGapRoundView: View {
    let round: LangGapRound
    @ObservedObject var api: LangRoundAPI
    @State private var faded: Set<String> = []
    @State private var wobbling: String?
    /// The missing words are standing in the sentence (after the answer, right or wrong).
    @State private var filled = false
    /// The quiet moment: the lily pad is lit.
    @State private var humming = false
    /// Goes up whenever something new is said, so an older "say the rest" never talks over it.
    @State private var speechTurn = 0
    @Environment(\.palette) private var palette

    private var ctx: LangPlusContext { api.ctx }
    private var cloze: LangGapCloze { round.cloze }
    private var showsAnswer: Bool { api.result != nil || filled }

    var body: some View {
        VStack(spacing: 18) {
            Text(round.tiles == .sound ? "Which one is the missing word?" : "Which word is missing?")
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ctx.picture(cloze.picture, size: 150)
                .accessibilityHidden(true)
            sentence
            if filled {
                LanguageRomanised(text: cloze.tr, centered: true)
            }
            if ctx.hasVoice && !showsAnswer {
                Button {
                    sayWithGap()
                } label: {
                    Label("Hear the sentence", systemImage: "speaker.wave.2.fill")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
                ForEach(Array(round.options.enumerated()), id: \.element.id) { position, option in
                    tile(option, position: position)
                }
            }
        }
        .onAppear { sayWithGap() }
        .onDisappear { speechTurn += 1 }
    }

    /// The sentence in the language's own direction; the rest of the screen stays left to right.
    private var sentence: some View {
        LangGap.sentenceText(cloze, code: ctx.code, filled: filled, humming: humming)
            .font(.title.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .environment(\.layoutDirection, ctx.isRightToLeft ? .rightToLeft : .leftToRight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sentenceLabel)
    }

    private var sentenceLabel: Text {
        if filled { return Text(LanguagePack.attributed(cloze.t, code: ctx.code)) }
        let before = cloze.tokens[..<cloze.gapStart].map { $0.t }.joined(separator: LangScript.joiner(ctx.code))
        let after = cloze.tokens[cloze.gapEnd...].map { $0.t }.joined(separator: LangScript.joiner(ctx.code))
        return Text(LanguagePack.attributed(before, code: ctx.code)) + Text(", missing word, ")
            + Text(LanguagePack.attributed(after, code: ctx.code))
    }

    /// Says the part before the gap, waits a quiet moment (nothing is said for the gap), then says the rest.
    private func sayWithGap() {
        guard ctx.hasVoice, !showsAnswer else { return }
        speechTurn += 1
        let turn = speechTurn
        let rest: () -> Void = {
            guard turn == speechTurn, !showsAnswer else { return }
            humming = true
            DispatchQueue.main.asyncAfter(deadline: .now() + LangGap.pauseSeconds) {
                guard turn == speechTurn else { return }
                humming = false
                guard !showsAnswer, !cloze.after.isEmpty else { return }
                api.say(cloze.after)
            }
        }
        if cloze.before.isEmpty {
            rest()
        } else {
            api.say(cloze.before, finished: rest)
        }
    }

    @ViewBuilder
    private func tile(_ option: LangGapOption, position: Int) -> some View {
        let isFaded = faded.contains(option.id)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Group {
            if round.tiles == .sound {
                VStack(spacing: 8) {
                    Button {
                        speechTurn += 1
                        humming = false
                        api.say(option.t)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.title)
                            .frame(minWidth: 64, minHeight: 64)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hear sound \(position + 1)")
                    Button {
                        tap(option)
                    } label: {
                        Text("Choose")
                            .font(.headline)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .background(Color.white, in: Capsule())
                            .foregroundStyle(palette.card)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Choose sound \(position + 1)")
                }
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 132)
                .background(palette.card.opacity(0.94), in: shape)
            } else {
                Button {
                    tap(option)
                } label: {
                    VStack(spacing: 4) {
                        LanguageTargetText(text: option.t, pack: ctx.content, font: .title3.bold(), centered: true)
                        LanguageRomanised(text: option.tr, centered: true)
                        if !ctx.hasVoice { LanguageSayGuide(say: option.say, centered: true) }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 132)
                    .background(palette.card.opacity(0.94), in: shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LanguagePack.attributed(option.t, code: ctx.code)))
            }
        }
        // The right answer is marked with a border and a tick, not by colour alone.
        .overlay(shape.stroke(Color.white, lineWidth: showsAnswer && option.isRight ? 4 : 0))
        .overlay(alignment: .topTrailing) {
            if showsAnswer && option.isRight {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .padding(6)
                    .accessibilityLabel("This one")
            }
        }
        .opacity(isFaded ? 0.35 : 1)
        .rotationEffect(.degrees(wobbling == option.id ? 5 : 0))
        .disabled(isFaded)
    }

    private func tap(_ option: LangGapOption) {
        if option.isRight {
            if api.result == .wrong {
                // The right one, after a miss: on to the next round.
                api.finish()
                return
            }
            guard api.result == nil, !filled else { return }
            speechTurn += 1
            humming = false
            filled = true
            if ctx.hasVoice {
                // The whole sentence, now that it is whole; the answer is saved when it has been said.
                api.say(cloze.t) { api.answer(.right) }
            } else {
                api.answer(.right)
            }
            return
        }
        guard !faded.contains(option.id), !filled else { return }
        if ctx.reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) { _ = faded.insert(option.id) }
        } else {
            // One small wobble, then the tile fades.
            withAnimation(.easeInOut(duration: 0.1).repeatCount(3, autoreverses: true)) { wobbling = option.id }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeOut(duration: 0.3)) {
                    wobbling = nil
                    _ = faded.insert(option.id)
                }
            }
        }
        guard api.result == nil else { return }
        speechTurn += 1
        humming = false
        filled = true
        api.answer(.wrong)
        // The runner has started the sentence without its word; the missing word itself is what helps now.
        if let right = round.options.first(where: { $0.isRight }) { api.say(right.t) }
    }
}

// MARK: - The feature's screen

struct LangGapView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var rounds: [LangGapRound]

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        _rounds = State(initialValue: LangGap.sessionRounds(ctx))
    }

    var body: some View {
        if rounds.isEmpty {
            empty
        } else {
            LangRoundRunner(ctx: ctx, rounds: rounds.map { $0 as any LangRound }, title: LangGap.title,
                            again: {
                                // A fresh pick: what is ready comes first.
                                let fresh = LangGap.sessionRounds(ctx)
                                return (fresh.isEmpty ? rounds : fresh).map { $0 as any LangRound }
                            },
                            onDone: { ctx.close() })
        }
    }

    /// Nothing met yet: a sentence with a hole in it is no way to meet a word for the first time.
    private var empty: some View {
        VStack(spacing: 16) {
            Text(LangGap.title)
                .font(.title.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ctx.picture(LangGap.feature.icon, size: 110)
                .accessibilityHidden(true)
            Text("Meet a few more words first. Then come back and find the missing words.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                ctx.close()
            } label: {
                Text("Back")
                    .font(.headline)
                    .padding(.horizontal, 28)
                    .frame(minHeight: 52)
                    .background(Color.white, in: Capsule())
                    .foregroundStyle(palette.card)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: 700)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
    }
}
