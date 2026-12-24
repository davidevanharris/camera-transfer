import SwiftUI

// Language Animals "plus", feature 12: Sound Guide and Letters.
//
// The child looks through the special sounds and letters of the language, one card at a time. A card shows
// the letter or letters, what they sound like ("ny in canyon"), and two or three words with those letters
// marked; each word can be heard. Looking at a card is saved as "seen" for the sound ("s:<id>").
//   The cards come from the plus file (plus.sounds). Without them, a language that is not written in our
//   letters (Russian, Hebrew) still gets one card for each first letter in its word list, with words as
//   examples and no "sounds like" line (nothing is saved for those: there is no sound to save them under).
//   Any other language without plus.sounds does not get this feature.
//   Cards whose example words the child has already met come first.
// "Find the letter" (only for a language that is not written in our letters): six rounds. A word the child
//   has met is heard and shown large with its first letter marked; the child taps that letter among three.
//   It is saved (reading) under the sound that has this letter when the plus file has one. Otherwise it is
//   not scored: the runner only notes that the word was looked at ("seen").
// With no voice for the language (Belize Kriol, or a device without one) nothing is read aloud: the cards
// show the sound guides in large type and the line "Read these aloud together."
// The marked letters are found in the word as written: the first place they come, capitals and small
// letters alike. A letter and the signs that sit on it (Hebrew vowel points, the stress mark over a Russian
// vowel) are one letter and are marked together; "ñ" is its own letter and is not found by "n".

// MARK: - Small values

/// One letter as a reader sees it: a character with the signs that sit on it.
struct LangSoundLetter: Equatable {
    /// As written, signs and all.
    var text: String
    /// The bare letter, small.
    var plain: String
    /// The signs on it (vowel points, a stress mark), after the letter has been put in its composed form.
    var marks: [Unicode.Scalar]
}

/// Where some letters sit in a word. `start` and `end` count letters as a reader sees them (a letter with
/// its signs is one), `end` being one past the last. `before + match + after` is the word.
struct LangSoundMatch: Equatable {
    var start: Int
    var end: Int
    var before: String
    var match: String
    var after: String
}

/// The words that start with one letter.
struct LangSoundLetterGroup: Equatable {
    var letter: String
    var words: [String]
}

/// One card. `key` is "s:<id>" for a card from the plus file and nil for a first-letter card.
struct LangSoundCard: Equatable, Identifiable {
    var id: String
    var key: String?
    var letters: String
    /// "ny in canyon"; empty when the file does not say.
    var like: String
    /// Up to three example words (keys), the ones the child has met first.
    var words: [String]
    /// True when the child has met one of the card's words.
    var met: Bool
}

/// One planned "Find the letter" round.
struct LangSoundsStep: Equatable {
    /// A word the child has met.
    var word: String
    /// Its first letter, bare and small.
    var letter: String
    /// The sound to save under ("s:<id>"), or nil when the plus file has no sound for this letter.
    var key: String?
    /// The letter and two other first letters, mixed.
    var choices: [String]
}

// MARK: - The feature

enum LangSounds {
    static let title = "Sounds and Letters"
    static let gameTitle = "Find the letter"
    static let icon = "animal:alala"
    static let roundCount = 6
    static let choiceCount = 3
    static let maxExamples = 3
    static let grownUpLine = "Read these aloud together."

    static let feature = LangFeature(
        id: "sounds",
        title: LangSounds.title,
        icon: LangSounds.icon,
        order: 12,
        available: { ctx in !LangSounds.cards(ctx).isEmpty },
        makeView: { ctx in AnyView(LangSoundsView(ctx: ctx)) },
        makeRound: { ctx, key in
            guard let made = LangSounds.lentRound(ctx, key) else { return nil }
            return made
        })

    // MARK: Letters

    /// A character as a letter with its signs.
    static func letterOf(_ character: Character) -> LangSoundLetter {
        let scalars = Array(String(character).precomposedStringWithCanonicalMapping.unicodeScalars)
        guard let first = scalars.first else {
            return LangSoundLetter(text: String(character), plain: "", marks: [])
        }
        return LangSoundLetter(text: String(character), plain: String(Character(first)).lowercased(),
                               marks: Array(scalars.dropFirst()))
    }

    /// A letter in a word matches a wanted letter when it is the same character and carries every sign the
    /// wanted one has. It may carry more: a Hebrew letter keeps its points, a Russian vowel its stress mark.
    static func matches(_ have: LangSoundLetter, _ want: LangSoundLetter) -> Bool {
        have.plain == want.plain && want.marks.allSatisfy { have.marks.contains($0) }
    }

    /// "Ш ш" or "ch, tch" in a file: each spelling is looked for.
    static func variants(_ letters: String) -> [String] {
        letters.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "/" }).map { String($0) }
    }

    /// Where the letters first come in the text (capitals and small letters alike), or nil when they are
    /// not there or there are none.
    static func match(_ text: String, _ letters: String) -> LangSoundMatch? {
        let characters = Array(text)
        let have = characters.map { letterOf($0) }
        var bestStart: Int?
        var bestEnd = 0
        for variant in variants(letters) {
            let want = variant.map { letterOf($0) }
            guard !want.isEmpty, want.count <= have.count else { continue }
            var found: Int?
            for start in 0...(have.count - want.count) {
                var same = true
                for offset in 0..<want.count where !matches(have[start + offset], want[offset]) {
                    same = false
                    break
                }
                if same {
                    found = start
                    break
                }
            }
            guard let start = found else { continue }
            if let current = bestStart, current <= start { continue }
            bestStart = start
            bestEnd = start + want.count
        }
        guard let start = bestStart else { return nil }
        return piece(characters, start, bestEnd)
    }

    private static func piece(_ characters: [Character], _ start: Int, _ end: Int) -> LangSoundMatch {
        LangSoundMatch(start: start, end: end, before: String(characters[..<start]),
                       match: String(characters[start..<end]), after: String(characters[end...]))
    }

    /// The first letter of the text, or nil when it has no letter.
    static func firstLetter(_ text: String) -> LangSoundLetter? {
        guard let character = text.first(where: { $0.isLetter }) else { return nil }
        return letterOf(character)
    }

    /// Where the first letter of the text sits, or nil when it has no letter.
    static func firstLetterMatch(_ text: String) -> LangSoundMatch? {
        let characters = Array(text)
        guard let index = characters.firstIndex(where: { $0.isLetter }) else { return nil }
        return piece(characters, index, index + 1)
    }

    /// True for a letter of our (Latin) alphabet, accented or not.
    static func isLatin(_ plain: String) -> Bool {
        guard let value = plain.unicodeScalars.first?.value else { return false }
        return (0x41...0x24F).contains(value) || (0x1E00...0x1EFF).contains(value)
    }

    /// True when the language's words are not written in our letters: Russian, Hebrew.
    static func isNonLatin(_ ctx: LangPlusContext) -> Bool {
        var all = 0
        var other = 0
        for key in ctx.keys("w") {
            guard let entry = ctx.get(key), let first = firstLetter(entry.t) else { continue }
            all += 1
            if !isLatin(first.plain) { other += 1 }
        }
        return all > 0 && other * 2 > all
    }

    static func met(_ ctx: LangPlusContext, _ key: String) -> Bool {
        ctx.store.item(ctx.code, key).b >= 1
    }

    /// The different first letters of the word list, in the order they first come, each with the words that
    /// start with it. Empty for a language written in our letters.
    static func letterList(_ ctx: LangPlusContext) -> [LangSoundLetterGroup] {
        guard isNonLatin(ctx) else { return [] }
        var groups: [LangSoundLetterGroup] = []
        for key in ctx.keys("w") {
            // A Chinese character (or a kanji) is a whole word, not a letter: no first-letter card for it.
            guard let entry = ctx.get(key), let first = firstLetter(entry.t), !isLatin(first.plain),
                  !LangScript.isHan(first.plain) else { continue }
            if let index = groups.firstIndex(where: { $0.letter == first.plain }) {
                groups[index].words.append(key)
            } else {
                groups.append(LangSoundLetterGroup(letter: first.plain, words: [key]))
            }
        }
        return groups
    }

    // MARK: Cards

    /// The usable entries of plus.sounds: those with an id and letters.
    static func soundEntries(_ ctx: LangPlusContext) -> [LangPlusSound] {
        (ctx.plus?.sounds ?? []).filter {
            !$0.id.isEmpty && !$0.letters.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func card(_ ctx: LangPlusContext, id: String, key: String?, letters: String, like: String,
                             words: [String]) -> LangSoundCard {
        var real: [String] = []
        for word in words where word.hasPrefix("w:") && !real.contains(word) {
            if let entry = ctx.get(word), !entry.t.isEmpty { real.append(word) }
        }
        let known = real.filter { met(ctx, $0) }
        let examples = Array((known + real.filter { !known.contains($0) }).prefix(maxExamples))
        return LangSoundCard(id: id, key: key, letters: letters, like: like, words: examples, met: !known.isEmpty)
    }

    /// The cards to show. Cards with a word the child has met come first; otherwise the file's order is kept.
    static func cards(_ ctx: LangPlusContext) -> [LangSoundCard] {
        var all: [LangSoundCard] = []
        let entries = soundEntries(ctx)
        if !entries.isEmpty {
            for sound in entries {
                all.append(card(ctx, id: sound.id, key: LangPlusContext.soundKey(sound.id),
                                letters: sound.letters.trimmingCharacters(in: .whitespacesAndNewlines),
                                like: sound.like.trimmingCharacters(in: .whitespacesAndNewlines), words: sound.words))
            }
        } else {
            for group in letterList(ctx) {
                all.append(card(ctx, id: "letter:" + group.letter, key: nil, letters: group.letter, like: "",
                                words: group.words))
            }
        }
        return all.filter { $0.met } + all.filter { !$0.met }
    }

    /// Saves "seen" for a card's sound, once in a visit. First-letter cards have no sound: nothing is saved.
    /// Returns true when something was saved.
    @discardableResult
    static func noteViewed(_ ctx: LangPlusContext, _ card: LangSoundCard, viewed: inout Set<String>) -> Bool {
        guard let key = card.key, !viewed.contains(card.id) else { return false }
        viewed.insert(card.id)
        ctx.store.record(ctx.code, key, skill: .l, result: .seen)
        return true
    }

    /// The sound ("s:<id>") whose letters are this one letter, or nil. With several, the one that names the
    /// most signs.
    static func soundKey(_ ctx: LangPlusContext, for wanted: LangSoundLetter) -> String? {
        var best: String?
        var most = -1
        for sound in soundEntries(ctx) {
            for variant in variants(sound.letters) {
                let want = variant.map { letterOf($0) }
                guard want.count == 1, matches(wanted, want[0]), want[0].marks.count > most else { continue }
                best = LangPlusContext.soundKey(sound.id)
                most = want[0].marks.count
            }
        }
        return best
    }

    // MARK: Find the letter

    /// True when "Find the letter" can be played: not our letters, three different first letters, and a
    /// word already met.
    static func canPlay(_ ctx: LangPlusContext) -> Bool {
        let list = letterList(ctx)
        guard list.count >= choiceCount else { return false }
        return list.contains { group in group.words.contains { met(ctx, $0) } }
    }

    /// The rounds of one sitting. Different letters are asked before one comes twice, and no word is asked
    /// twice. Empty when the game cannot be played.
    static func plan(_ ctx: LangPlusContext, rounds: Int = LangSounds.roundCount) -> [LangSoundsStep] {
        var generator = SystemRandomNumberGenerator()
        return plan(ctx, rounds: rounds, using: &generator)
    }

    static func plan<G: RandomNumberGenerator>(_ ctx: LangPlusContext, rounds: Int = LangSounds.roundCount,
                                               using generator: inout G) -> [LangSoundsStep] {
        guard rounds > 0, canPlay(ctx) else { return [] }
        let letters = letterList(ctx).map { $0.letter }
        var pool: [LangSoundsStep] = []
        var firsts: [String: LangSoundLetter] = [:]
        for key in ctx.keys("w") where met(ctx, key) {
            guard let entry = ctx.get(key), let first = firstLetter(entry.t), letters.contains(first.plain) else { continue }
            firsts[key] = first
            pool.append(LangSoundsStep(word: key, letter: first.plain, key: nil, choices: []))
        }
        pool.shuffle(using: &generator)
        var used = Set<String>()
        var fresh: [LangSoundsStep] = []
        var again: [LangSoundsStep] = []
        for step in pool {
            if used.insert(step.letter).inserted { fresh.append(step) } else { again.append(step) }
        }
        var steps: [LangSoundsStep] = []
        for var step in (fresh + again).prefix(rounds) {
            let others = Array(letters.filter { $0 != step.letter }.shuffled(using: &generator).prefix(choiceCount - 1))
            step.choices = ([step.letter] + others).shuffled(using: &generator)
            if let first = firsts[step.word] { step.key = soundKey(ctx, for: first) }
            steps.append(step)
        }
        return steps
    }

    /// The round for one planned step, or nil when the word is unknown or its letter is not among the choices.
    static func round(_ ctx: LangPlusContext, _ step: LangSoundsStep) -> LangSoundsLetterRound? {
        guard let entry = ctx.get(step.word), let first = firstLetter(entry.t),
              let marked = firstLetterMatch(entry.t),
              step.choices.count >= 2, step.choices.contains(first.plain) else { return nil }
        return LangSoundsLetterRound(key: step.key ?? step.word, soundKey: step.key, word: step.word,
                                     letter: first.plain, choices: step.choices, marked: marked,
                                     replayText: step.word, peekText: entry.en)
    }

    /// The rounds of one "Find the letter" sitting.
    static func rounds(_ ctx: LangPlusContext) -> [any LangRound] {
        var made: [any LangRound] = []
        for step in plan(ctx) {
            if let round = round(ctx, step) { made.append(round) }
        }
        return made
    }

    /// One "Find the letter" round for a sound ("s:<id>"): a word the child has met that starts with its
    /// letter. Nil for any other key, for a language written in our letters, and when no such word has been met.
    static func lentRound(_ ctx: LangPlusContext, _ key: String) -> LangSoundsLetterRound? {
        guard LangPlusContext.kind(of: key) == "s", canPlay(ctx) else { return nil }
        let letters = letterList(ctx).map { $0.letter }
        for word in ctx.keys("w") where met(ctx, word) {
            guard let entry = ctx.get(word), let first = firstLetter(entry.t), soundKey(ctx, for: first) == key else { continue }
            let others = Array(letters.filter { $0 != first.plain }.shuffled().prefix(choiceCount - 1))
            let step = LangSoundsStep(word: word, letter: first.plain, key: key, choices: ([first.plain] + others).shuffled())
            return round(ctx, step)
        }
        return nil
    }
}

// MARK: - The letter round

/// "Which letter does the word start with?" `key` is what the runner saves under: the sound when the plus
/// file has one for this letter (scored, reading), otherwise the word itself, which is only ever noted as
/// "seen" (not scored).
struct LangSoundsLetterRound: LangRound {
    let key: String
    /// "s:<id>", or nil when this round is not scored.
    let soundKey: String?
    let word: String
    /// The right answer: the word's first letter, bare and small.
    let letter: String
    let choices: [String]
    /// Where the first letter sits in the word.
    let marked: LangSoundMatch
    let replayText: String?
    let peekText: String?

    var skill: LangSkill { .r }
    var scored: Bool { soundKey != nil }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangSoundsLetterRoundView(round: self, api: api))
    }
}

/// What a letter round is doing. The screen draws this; the tests drive it.
final class LangSoundsLetterState: ObservableObject {
    let round: LangSoundsLetterRound
    let api: LangRoundAPI
    /// Wrong tiles that have been tapped: they fade and can no longer be tapped.
    @Published private(set) var faded: Set<String> = []
    /// A wrong tile was tapped in a round that is not scored.
    @Published private(set) var missed = false
    /// The right tile was tapped in a round that is not scored; "Next" moves on.
    @Published private(set) var found = false

    init(round: LangSoundsLetterRound, api: LangRoundAPI) {
        self.round = round
        self.api = api
    }

    /// The right tile is ringed once the child has answered (or, when not scored, found or missed it).
    var showsAnswer: Bool {
        round.scored ? api.result != nil : (found || missed)
    }

    /// Returns true when the tap was a miss (so the screen can wobble the tile).
    @discardableResult
    func tap(_ choice: String) -> Bool {
        if choice == round.letter {
            if round.scored {
                if api.result == nil {
                    api.answer(.right)
                } else if api.result == .wrong {
                    // The right one, after a miss: on to the next round.
                    api.finish()
                }
            } else {
                found = true
            }
            return false
        }
        guard round.choices.contains(choice), !faded.contains(choice), !found else { return false }
        faded.insert(choice)
        if round.scored {
            if api.result == nil { api.answer(.wrong) }
        } else {
            missed = true
            api.say(round.word)
        }
        return true
    }

    /// "Next" in a round that is not scored: the runner notes the word as looked at and moves on.
    func next() {
        guard !round.scored, found else { return }
        api.answer(.seen)
    }
}

struct LangSoundsLetterRoundView: View {
    let round: LangSoundsLetterRound
    @ObservedObject var api: LangRoundAPI
    @StateObject private var state: LangSoundsLetterState
    @State private var wobbling: String?
    @Environment(\.palette) private var palette

    init(round: LangSoundsLetterRound, api: LangRoundAPI) {
        self.round = round
        self.api = api
        _state = StateObject(wrappedValue: LangSoundsLetterState(round: round, api: api))
    }

    private var ctx: LangPlusContext { api.ctx }

    var body: some View {
        VStack(spacing: 18) {
            Text("Which letter does the word start with?")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            promptView
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
                ForEach(round.choices, id: \.self) { choice in
                    tile(choice)
                }
            }
            if !round.scored && state.found {
                Text("You found it!")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Button {
                    state.next()
                } label: {
                    Label("Next", systemImage: "arrow.right")
                        .font(.headline)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 52)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear {
            api.say(round.word)
        }
    }

    @ViewBuilder
    private var promptView: some View {
        if let entry = ctx.get(round.word) {
            VStack(spacing: 6) {
                if ctx.hasVoice {
                    Button {
                        api.say(round.word)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.title)
                            .frame(minWidth: 64, minHeight: 64)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hear it in \(ctx.languageName)")
                }
                LangSoundsMarkedText(text: entry.t, match: round.marked, pack: ctx.content,
                                     font: .system(size: 44, weight: .bold), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                LanguageSayGuide(say: entry.say, centered: true)
            }
        }
    }

    @ViewBuilder
    private func tile(_ choice: String) -> some View {
        let isRight = choice == round.letter
        let isFaded = state.faded.contains(choice)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Button {
            let missed = state.tap(choice)
            if missed && !ctx.reduceMotion {
                // One small wobble; the tile fades as well.
                withAnimation(.easeInOut(duration: 0.1).repeatCount(3, autoreverses: true)) { wobbling = choice }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(.easeOut(duration: 0.2)) { wobbling = nil }
                }
            }
        } label: {
            LanguageTargetText(text: choice, pack: ctx.content, font: .system(size: 48, weight: .bold), centered: true)
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 110)
                .background(palette.card.opacity(0.94), in: shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LanguagePack.attributed(choice, code: ctx.code)))
        // The right answer is marked with a border and a tick, not by colour alone.
        .overlay(shape.stroke(Color.white, lineWidth: state.showsAnswer && isRight ? 4 : 0))
        .overlay(alignment: .topTrailing) {
            if state.showsAnswer && isRight {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .padding(6)
                    .accessibilityLabel("This one")
            }
        }
        .opacity(isFaded ? 0.35 : 1)
        .rotationEffect(.degrees(wobbling == choice ? 5 : 0))
        .disabled(isFaded)
        .animation(.easeOut(duration: 0.3), value: isFaded)
    }
}

// MARK: - Marked text

/// Words in the language with some letters marked: underlined, heavier and in another colour, so the mark
/// is never told by colour alone. VoiceOver reads the words in their language; Hebrew is set from the right.
struct LangSoundsMarkedText: View {
    var text: String
    var match: LangSoundMatch?
    var pack: LanguagePack
    var font: Font = .title2.bold()
    var centered = false
    @Environment(\.layoutDirection) private var direction

    private var marked: Text {
        guard let match = match else {
            return Text(LanguagePack.attributed(text, code: pack.code))
        }
        let before = Text(LanguagePack.attributed(match.before, code: pack.code))
        let middle = Text(LanguagePack.attributed(match.match, code: pack.code))
            .underline()
            .fontWeight(.black)
            .foregroundColor(Color(hex: 0xFFD84A))
        let after = Text(LanguagePack.attributed(match.after, code: pack.code))
        return before + middle + after
    }

    var body: some View {
        let rightToLeft = pack.isRightToLeft
        marked
            .font(font)
            .multilineTextAlignment(rightToLeft ? .leading : (centered ? .center : .leading))
            .fixedSize(horizontal: false, vertical: true)
            // In a right-to-left setting the leading edge is the right-hand one.
            .frame(maxWidth: .infinity, alignment: rightToLeft ? .leading : (centered ? .center : .leading))
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : direction)
    }
}

// MARK: - The cards

struct LangSoundsView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var cards: [LangSoundCard] = []
    @State private var index = 0
    @State private var viewed: Set<String> = []
    @State private var peeked = false
    @State private var rounds: [any LangRound] = []
    @State private var playing = false

    var body: some View {
        if playing, !rounds.isEmpty {
            LangRoundRunner(ctx: ctx, rounds: rounds, title: LangSounds.gameTitle,
                            again: { LangSounds.rounds(ctx) },
                            onDone: { playing = false })
        } else {
            cardScreen
        }
    }

    private var current: LangSoundCard? {
        cards.indices.contains(index) ? cards[index] : nil
    }

    private var showsEnglish: Bool {
        ctx.code != "en" && (peeked || ctx.store.settings.peekAlways)
    }

    private var cardScreen: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(LangSounds.title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let card = current {
                    if cards.count > 1 { dots }
                    LanguageTargetText(text: card.letters, pack: ctx.content, font: .system(size: 72, weight: .bold), centered: true)
                    if !card.like.isEmpty {
                        Text("Sounds like \(card.like)")
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !ctx.hasVoice {
                        Text(LangSounds.grownUpLine)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(card.words, id: \.self) { word in
                        example(word, letters: card.letters)
                    }
                    if ctx.code != "en", !ctx.store.settings.peekAlways, !peeked, !card.words.isEmpty {
                        Button {
                            peeked = true
                        } label: {
                            Label("Peek at the English", systemImage: "eye.fill")
                                .font(.headline)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 48)
                                .background(Color.white.opacity(0.18), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 12) {
                        if index > 0 {
                            quietButton("Go back") { open(index - 1, in: cards) }
                        }
                        if index < cards.count - 1 {
                            mainButton("Next sound") { open(index + 1, in: cards) }
                        }
                    }
                    if LangSounds.canPlay(ctx) {
                        quietButton("Play “Find the letter”") { play() }
                    } else if LangSounds.isNonLatin(ctx) {
                        Text("Meet a few words first. Then you can play “Find the letter”.")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                quietButton("Done") { ctx.close() }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.sheet.ignoresSafeArea())
        .onAppear {
            if cards.isEmpty {
                let made = LangSounds.cards(ctx)
                cards = made
                open(0, in: made)
            }
        }
        .onDisappear {
            ctx.stopSaying()
        }
    }

    /// One dot for each card. They always run from left to right, in every language.
    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { position, _ in
                Circle()
                    .fill(position < index ? Color.white : Color.white.opacity(0.3))
                    .overlay(Circle().stroke(Color.white, lineWidth: position == index ? 2 : 0))
                    .frame(width: 12, height: 12)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound \(min(index + 1, cards.count)) of \(cards.count)")
    }

    @ViewBuilder
    private func example(_ word: String, letters: String) -> some View {
        if let entry = ctx.get(word) {
            HStack(spacing: 12) {
                ctx.picture(word, size: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    LangSoundsMarkedText(text: entry.t, match: LangSounds.match(entry.t, letters), pack: ctx.content,
                                         font: .title2.bold())
                    LanguageRomanised(text: entry.tr)
                    if ctx.hasVoice {
                        LanguageSayGuide(say: entry.say)
                    } else if !entry.say.isEmpty {
                        // No voice: the sound guide in large type, for a grown-up to read aloud.
                        Text(entry.say)
                            .font(.title.bold())
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel("Sound guide: \(entry.say)")
                    }
                    if showsEnglish, !entry.en.isEmpty {
                        Text(entry.en)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel("In English: \(entry.en)")
                    }
                }
                if ctx.hasVoice {
                    VStack(spacing: 8) {
                        hearButton("speaker.wave.2.fill", label: "Hear it in \(ctx.languageName)") { ctx.say(word, slow: false) }
                        hearButton("tortoise.fill", label: "Hear it slowly") { ctx.say(word, slow: true) }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func hearButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(minWidth: 48, minHeight: 48)
                .background(Color.white.opacity(0.18), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func mainButton(_ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(words)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Color.white, in: Capsule())
                .foregroundStyle(palette.card)
        }
        .buttonStyle(.plain)
    }

    private func quietButton(_ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(words)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Turns to a card: notes it as looked at (once in a visit) and says its first word when there is a voice.
    private func open(_ position: Int, in list: [LangSoundCard]) {
        guard list.indices.contains(position) else { return }
        index = position
        peeked = false
        let card = list[position]
        var seen = viewed
        LangSounds.noteViewed(ctx, card, viewed: &seen)
        viewed = seen
        ctx.stopSaying()
        if ctx.hasVoice, let first = card.words.first { ctx.say(first) }
    }

    private func play() {
        let made = LangSounds.rounds(ctx)
        guard !made.isEmpty else { return }
        ctx.stopSaying()
        rounds = made
        playing = true
    }
}
