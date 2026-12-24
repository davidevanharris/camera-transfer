import SwiftUI

// Language Animals "plus", feature 9: Careful Ears (sound-alike listening).
//
// Two small listening games made from words the child has already met:
//   "Which one is it?"     hear one word and choose between two that sound alike (pictures first, written
//                          words once the word is a flower, box 4 or more). The shared choice round does this.
//   "Same or different?"   hear two words, one after the other, and tap "Same" or "Different".
// The pairs are worked out here from the words themselves (LangPicker: the "sound" choices and the sound
// distance); no new content is needed. With fewer than four pairs the screen says "Meet a few more words
// first". Where the device has no voice for the language the feature is not offered at all: it is all
// listening, and a language is never read with another language's voice.
//
// Kind rules for "Same or different?": a right answer is saved as "right" (listening) for the first word;
// the other answer is saved as "helped", never "wrong", so a word never loses a box here. Telling close
// sounds apart is hard. After the other answer both words are shown with their pictures and said again.
// The second word is always said at the slow rate, in "same" rounds and in "different" rounds alike: a word
// said twice is then not the very same sound twice, and the speed of the second word gives nothing away.

/// Two met words that sound alike. `a` comes before `b` in the language file.
struct LangEarsPair: Equatable {
    var a: String
    var b: String
    /// 0 (the same) to 1 (nothing alike).
    var distance: Double
}

/// One "Same or different?" round: the word said first, the word said second (the same key when `same`).
struct LangEarsSpec: Equatable {
    var key: String
    var other: String
    var same: Bool
}

enum LangEarsGame: String, Equatable {
    case which
    case same

    var title: String {
        switch self {
        case .which: return "Which one is it?"
        case .same: return "Same or different?"
        }
    }

    var hint: String {
        switch self {
        case .which: return "Hear a word. Tap the one you heard."
        case .same: return "Hear two words. Are they the same?"
        }
    }
}

enum LangEars {
    /// Two words are sound-alikes when their distance is at most this.
    static let threshold = 0.5
    /// The closest pairs kept.
    static let maxPairs = 12
    /// Fewer pairs than this: "Meet a few more words first".
    static let minPairs = 4
    /// Rounds in one sitting, at most.
    static let roundCount = 6
    /// The quiet moment between the two words, in seconds.
    static let gap: TimeInterval = 0.45
    static let title = "Careful ears"

    // MARK: Pairs

    /// The words the child has met (level 1 or more), in the file's order.
    static func seenWords(_ ctx: LangPlusContext) -> [String] {
        ctx.keys("w").filter { ctx.store.level(ctx.code, $0) >= 1 }
    }

    /// The sound-alike pairs among the words the child has met. For each met word, its nearest sound-alike
    /// among the other met words, kept when the distance is at most `threshold`. A pair is listed once
    /// whichever word found it, closest pairs first, at most `maxPairs`. Words that sound the same once
    /// accents are taken off never pair.
    static func pairs(_ ctx: LangPlusContext) -> [LangEarsPair] {
        let all = ctx.keys("w")
        var order: [String: Int] = [:]
        for (index, key) in all.enumerated() { order[key] = index }
        let seen = Set(seenWords(ctx))
        var found: [String: LangEarsPair] = [:]
        for key in all where seen.contains(key) {
            guard let entry = ctx.get(key) else { continue }
            var nearest: (key: String, distance: Double)?
            for candidate in LangPicker.distractors(ctx, key, n: all.count, mode: .sound) where seen.contains(candidate) {
                guard let other = ctx.get(candidate) else { continue }
                let distance = LangPicker.soundDistance(entry.t, other.t, languageCode: ctx.code)
                if distance > 0 {
                    nearest = (candidate, distance)
                    break
                }
            }
            guard let near = nearest, near.distance <= threshold else { continue }
            let keyFirst = (order[key] ?? 0) <= (order[near.key] ?? 0)
            let pair = LangEarsPair(a: keyFirst ? key : near.key, b: keyFirst ? near.key : key, distance: near.distance)
            let name = pair.a + "|" + pair.b
            if found[name] == nil { found[name] = pair }
        }
        let sorted = found.values.sorted { x, y in
            if x.distance != y.distance { return x.distance < y.distance }
            let xa = order[x.a] ?? 0, ya = order[y.a] ?? 0
            if xa != ya { return xa < ya }
            return (order[x.b] ?? 0) < (order[y.b] ?? 0)
        }
        return Array(sorted.prefix(maxPairs))
    }

    static func enoughPairs(_ ctx: LangPlusContext) -> Bool {
        pairs(ctx).count >= minPairs
    }

    /// Up to `roundCount` (first word, second word) from the pairs, in a mixed order, no word first twice:
    /// each pair once with one of its words first, then (when more are needed) the pairs the other way round.
    static func firsts<G: RandomNumberGenerator>(_ pairs: [LangEarsPair], using generator: inout G) -> [(first: String, second: String)] {
        var turned: [[String]] = []
        for pair in pairs.shuffled(using: &generator) {
            turned.append(Bool.random(using: &generator) ? [pair.a, pair.b] : [pair.b, pair.a])
        }
        var result: [(first: String, second: String)] = []
        var used = Set<String>()
        for pass in 0..<2 {
            for words in turned {
                if result.count >= roundCount { break }
                let first = words[pass]
                let second = words[1 - pass]
                guard !used.contains(first) else { continue }
                used.insert(first)
                result.append((first: first, second: second))
            }
        }
        return result
    }

    // MARK: Game A: which one is it?

    /// Up to six words to ask, each one a word of a pair, none twice.
    static func targets<G: RandomNumberGenerator>(_ pairs: [LangEarsPair], using generator: inout G) -> [String] {
        firsts(pairs, using: &generator).map { $0.first }
    }

    /// Hear the word and choose between two that sound alike: pictures up to box 3, written words from
    /// box 4. Nil when the device has no voice for the language or there is nothing else to offer.
    static func whichRound(_ ctx: LangPlusContext, _ key: String) -> LangChoiceRound? {
        guard ctx.hasVoice, let entry = ctx.get(key) else { return nil }
        let box = ctx.store.item(ctx.code, key).b
        guard let kinds = LangRounds.shape(prompt: .hear, answers: box >= 4 ? .text : .picture, hasVoice: true,
                                           hasPicture: entry.hasPicture) else { return nil }
        // The nearest word that does NOT sound just the same: LangPicker's "sound" list can start with a word
        // that differs only by an accent (papá / papa), and two choices that sound alike to the ear would both
        // be right in a listening game.
        let near = LangPicker.distractors(ctx, key, n: 8, mode: .sound, requirePicture: kinds.answers == .picture)
            .first { other in
                guard let o = ctx.get(other) else { return false }
                return LangPicker.soundDistance(entry.t, o.t, languageCode: ctx.code) > 0
            }
        guard let other = near else { return nil }
        return LangChoiceRound(key: key, skill: kinds.answers == .text ? .r : .l, prompt: kinds.prompt,
                               answers: kinds.answers, options: [key, other].shuffled())
    }

    static func whichRounds<G: RandomNumberGenerator>(_ ctx: LangPlusContext, pairs: [LangEarsPair], using generator: inout G) -> [LangChoiceRound] {
        targets(pairs, using: &generator).compactMap { whichRound(ctx, $0) }
    }

    // MARK: Game B: same or different?

    /// An even number of rounds (six when there are words enough), half "same" (the word is said twice)
    /// and half "different" (the word, then its sound-alike), mixed.
    static func plan<G: RandomNumberGenerator>(_ pairs: [LangEarsPair], using generator: inout G) -> [LangEarsSpec] {
        var picks = firsts(pairs, using: &generator)
        if picks.count % 2 == 1 { picks.removeLast() }
        let half = picks.count / 2
        let kinds = (0..<picks.count).map { $0 < half }.shuffled(using: &generator)
        var result: [LangEarsSpec] = []
        for (index, pick) in picks.enumerated() {
            let same = kinds[index]
            result.append(LangEarsSpec(key: pick.first, other: same ? pick.first : pick.second, same: same))
        }
        return result
    }

    /// What is saved for an answer: "right" for the right one, otherwise "helped". Never "wrong".
    static func result(same: Bool, saidSame: Bool) -> LangResult {
        same == saidSame ? .right : .helped
    }

    /// Nil when the device has no voice for the language, a word is unknown, or a "different" round would
    /// say the same word twice.
    static func sameRound(_ ctx: LangPlusContext, _ spec: LangEarsSpec) -> LangEarsSameRound? {
        let other = spec.same ? spec.key : spec.other
        guard ctx.hasVoice, let first = ctx.get(spec.key), let second = ctx.get(other),
              spec.same || other != spec.key else { return nil }
        return LangEarsSameRound(key: spec.key, other: other, same: spec.same, replay: first.t + ". " + second.t)
    }

    static func sameRounds<G: RandomNumberGenerator>(_ ctx: LangPlusContext, pairs: [LangEarsPair], using generator: inout G) -> [LangEarsSameRound] {
        plan(pairs, using: &generator).compactMap { sameRound(ctx, $0) }
    }

    /// The rounds for one sitting of a game, with a fresh mix of pairs.
    static func rounds(_ ctx: LangPlusContext, game: LangEarsGame) -> [any LangRound] {
        var generator = SystemRandomNumberGenerator()
        let found = pairs(ctx)
        switch game {
        case .which:
            return whichRounds(ctx, pairs: found, using: &generator).map { $0 as any LangRound }
        case .same:
            return sameRounds(ctx, pairs: found, using: &generator).map { $0 as any LangRound }
        }
    }

    // MARK: The feature

    static let feature = LangFeature(
        id: "ears",
        title: LangEars.title,
        icon: "wx:wind",
        order: 9,
        // All listening: not offered where the device has no voice for the language (Belize Kriol).
        available: { ctx in ctx.hasVoice && ctx.keys("w").count >= 2 },
        makeView: { ctx in AnyView(LangEarsView(ctx: ctx)) },
        makeRound: { ctx, key in LangEars.whichRound(ctx, key) }
    )
}

// MARK: - The "Same or different?" round

struct LangEarsSameRound: LangRound {
    let key: String
    /// The word said second; the same as `key` in a "same" round.
    let other: String
    let same: Bool
    /// Both words, for the runner's hear-again button.
    let replay: String

    var skill: LangSkill { .l }
    var replayText: String? { replay }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangEarsSameView(round: self, api: api))
    }
}

/// Says the first word, waits a moment, then says the second word slowly. Starting again or stopping
/// drops whatever was still to come.
final class LangEarsPlayer: ObservableObject {
    private var token = 0

    func play(_ ctx: LangPlusContext, first: String, second: String, slowFirst: Bool) {
        token += 1
        let mine = token
        ctx.say(first, slow: slowFirst) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + LangEars.gap) {
                guard let self = self, self.token == mine else { return }
                ctx.say(second, slow: true)
            }
        }
    }

    func stop() {
        token += 1
    }
}

/// A triangle, so "Different" is a dot and a triangle and "Same" is two dots: shape, not colour.
struct LangEarsTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct LangEarsSameView: View {
    let round: LangEarsSameRound
    @ObservedObject var api: LangRoundAPI
    @StateObject private var player = LangEarsPlayer()
    /// What the child tapped: true for "Same". Nil until they answer.
    @State private var said: Bool?
    @Environment(\.palette) private var palette

    private var ctx: LangPlusContext { api.ctx }
    private var answered: Bool { said != nil }
    private var wasRight: Bool { said == round.same }

    var body: some View {
        VStack(spacing: 18) {
            Text("Listen to the two words. Are they the same word, or different?")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                play()
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 40))
                    .frame(width: 96, height: 96)
                    .background(Color.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hear the two words in \(ctx.languageName)")
            HStack(spacing: 12) {
                answerButton(true)
                answerButton(false)
            }
            .environment(\.layoutDirection, .leftToRight)
            if answered {
                if !wasRight {
                    Text(round.same ? "Listen once more. It was the same word, two times."
                                    : "Listen once more. They were two different words.")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 12) {
                    wordTile(round.key)
                    if !round.same { wordTile(round.other) }
                }
                .environment(\.layoutDirection, .leftToRight)
                if !wasRight && api.result == nil {
                    Button {
                        player.stop()
                        ctx.stopSaying()
                        api.answer(.helped)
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
        }
        .onAppear { play() }
        .onDisappear { player.stop() }
    }

    private func play() {
        player.play(ctx, first: round.key, second: round.other, slowFirst: api.slow)
    }

    private func choose(_ saysSame: Bool) {
        guard said == nil, api.result == nil else { return }
        said = saysSame
        if LangEars.result(same: round.same, saidSame: saysSame) == .right {
            player.stop()
            api.answer(.right)
        } else {
            // Both words again, now with their pictures. "Next" saves the answer as "helped".
            play()
        }
    }

    private func answerButton(_ isSame: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let isRight = isSame == round.same
        return Button {
            choose(isSame)
        } label: {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 28, height: 28)
                    if isSame {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 28, height: 28)
                    } else {
                        LangEarsTriangle()
                            .fill(Color.white)
                            .frame(width: 30, height: 28)
                    }
                }
                .accessibilityHidden(true)
                Text(isSame ? "Same" : "Different")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(palette.card.opacity(0.94), in: shape)
        }
        .buttonStyle(.plain)
        // The right answer is marked with a border and a tick, not by colour alone.
        .overlay(shape.stroke(Color.white, lineWidth: answered && isRight ? 4 : 0))
        .overlay(alignment: .topTrailing) {
            if answered && isRight {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .padding(6)
                    .accessibilityLabel("This one")
            }
        }
        .opacity(answered && !isRight ? 0.35 : 1)
        .disabled(answered)
        .accessibilityLabel(isSame ? "Same" : "Different")
    }

    @ViewBuilder
    private func wordTile(_ key: String) -> some View {
        if let entry = ctx.get(key) {
            VStack(spacing: 6) {
                ctx.picture(key, size: 96)
                    .accessibilityHidden(true)
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .title3.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                LanguageSpeakerButton(languageName: ctx.languageName) {
                    player.stop()
                    api.say(key)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

// MARK: - The screen

struct LangEarsView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var sitting: Sitting?

    struct Sitting: Identifiable {
        let id = UUID()
        let game: LangEarsGame
        let rounds: [any LangRound]
    }

    init(ctx: LangPlusContext) {
        self.ctx = ctx
    }

    var body: some View {
        if let sitting = sitting {
            LangRoundRunner(ctx: ctx, rounds: sitting.rounds, title: sitting.game.title,
                            again: {
                                // A fresh mix of pairs.
                                let fresh = LangEars.rounds(ctx, game: sitting.game)
                                return fresh.isEmpty ? sitting.rounds : fresh
                            },
                            onDone: { self.sitting = nil })
                .id(sitting.id)
        } else {
            menu
        }
    }

    private var menu: some View {
        let ready = LangEars.enoughPairs(ctx)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(LangEars.title)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if ready {
                    Text("Some words sound nearly the same. Listen carefully!")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        tile(.which)
                        tile(.same)
                    }
                } else {
                    waitCard
                }
            }
            .padding(16)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
    }

    /// Too few sound-alike pairs among the words met so far.
    private var waitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Meet a few more words first.")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("This game uses words that sound alike. It opens when you know some more.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                ctx.close()
            } label: {
                Text("Back to the games")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(Color.white, in: Capsule())
                    .foregroundStyle(palette.card)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func tile(_ game: LangEarsGame) -> some View {
        Button {
            start(game)
        } label: {
            VStack(spacing: 8) {
                Group {
                    if game == .which {
                        Image(systemName: "ear.fill")
                            .font(.system(size: 36))
                            .frame(height: 40)
                    } else {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 26, height: 26)
                            LangEarsTriangle()
                                .fill(Color.white)
                                .frame(width: 28, height: 26)
                        }
                        .frame(height: 40)
                        .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .accessibilityHidden(true)
                Text(game.title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(game.hint)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(game.title) \(game.hint)")
    }

    private func start(_ game: LangEarsGame) {
        ctx.stopSaying()
        let rounds = LangEars.rounds(ctx, game: game)
        if !rounds.isEmpty {
            sitting = Sitting(game: game, rounds: rounds)
        }
    }
}
