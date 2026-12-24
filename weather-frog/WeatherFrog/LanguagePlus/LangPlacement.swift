import SwiftUI

// Language Animals "plus", feature 14: Quick Peek (a gentle start for a child who already knows some words).
// The same game as web/js/langplus/placement.js.
//
// The child is asked "Do you know some words already?". After "Yes" come ten quick hear-and-tap rounds, shown
// as "Which ones do the animals already know with you?". It is not a test and it never shows a score:
//   right on the first try   the word starts as a sprout (box 2, ready again tomorrow) through store.place().
//                            It does not count as one of today's new words, and a box is never lowered.
//   a miss                   nothing is saved and nothing is said about it: the right picture is marked, the
//                            child taps it and the next word comes. The word does not come back in this game.
//   three misses in a row    the game stops early with "Great, let's meet some new words!".
//   8 or more right          the other words of every group whose two asked words were both right start as
//                            sprouts too.
// Afterwards settings.placed[code] is true and the tile is gone until a grown-up asks for the game again.
//
// settings.placed[code]:  missing = never played (offered when the device has a voice for the language);
// false = a grown-up asked for it again (offered even with no voice, then with written words); true = done,
// or answered "Not yet". The "How much do you know?" card (LangLevel.swift) asks the same first question in
// its own way: once it has been answered the question is not asked twice. Its plan (`levelPlan`) decides the
// rest: "new" hides this game, "some" plays it with 10 words, "lots" with 16 words and the group rule applied
// group by group. The level check itself marks placed[code] = true when it finishes.
//
// The shared round runner is not used: it would save every answer in the usual way, bring a missed word back
// and end with a list of plants. The rounds here are drawn by this file.

/// What the first question and the size of the game are, from the level card and settings.placed.
struct LangPlacementPlan: Equatable {
    /// Words asked at most.
    var size: Int
    /// True: a group is placed when its two asked words were both right, whatever the total.
    var perGroup: Bool
    /// True: "Do you know some words already?" is still to be asked.
    var ask: Bool
}

/// One hear-and-tap round: the word is heard (or read, with no voice) and the child taps one of three pictures.
struct LangPlacementRound: Equatable {
    let key: String
    /// .hear with a voice for the language, .text without one.
    let prompt: LangPromptKind
    /// The pictures in the order shown; the word itself is one of them.
    let options: [String]
}

/// Where one game is. `run` is the number of misses in a row.
struct LangPlacementGame: Equatable {
    var keys: [String]
    var at = 0
    var right: [String] = []
    var missed: [String] = []
    var run = 0
    var over: Bool
    var early = false

    init(_ keys: [String]) {
        var seen = Set<String>()
        self.keys = keys.filter { seen.insert($0).inserted }
        over = self.keys.isEmpty
    }

    /// The word in front, or nil when the game is over.
    var current: String? { !over && at < keys.count ? keys[at] : nil }

    /// Notes the answer to the word in front and moves on. Three misses in a row end the game.
    mutating func step(_ wasRight: Bool) {
        guard !over, at < keys.count else { return }
        let key = keys[at]
        if wasRight {
            right.append(key)
            run = 0
        } else {
            missed.append(key)
            run += 1
        }
        at += 1
        if run >= LangPlacement.stopAfter {
            over = true
            early = true
        } else if at >= keys.count {
            over = true
        }
    }
}

/// What the end of a game did.
struct LangPlacementResult: Equatable {
    /// Group ids, in the file's order, whose other words were placed.
    var groups: [String]
    /// The words that really moved up at the end (a higher box stays as it is).
    var extra: [String]
    var early: Bool
}

enum LangPlacement {
    static let size = 10        // words asked, at most
    static let perGroup = 2     // words asked from one group, at most
    static let choices = 3      // pictures to choose from
    static let stopAfter = 3    // misses in a row that end the game early
    static let pass = 8         // right answers (out of ten) from which whole groups are placed
    static let box = 2          // where a known word starts
    static let minWords = 4     // with fewer words to ask there is no game
    static let pause: TimeInterval = 0.9   // how long the kind word stays before the next round
    static let title = "Quick peek"

    enum Words {
        static let ask = "Do you know some words already?"
        static let yes = "Yes, some"
        static let no = "Not yet"
        static let game = "Which ones do the animals already know with you?"
        static let early = "Great, let's meet some new words!"
        static let end = "Thank you! Now the animals know where to start."
        static let done = "Done"
        static let close = "Close. Nothing is lost."
        static let wellDone = "Well done!"
    }

    enum PlacedState: String, Equatable {
        case never, asked, done
    }

    // MARK: What is kept

    static func placedState(_ ctx: LangPlusContext) -> PlacedState {
        switch ctx.store.settings.placed[ctx.code] {
        case .some(true): return .done
        case .some(false): return .asked
        case .none: return .never
        }
    }

    /// Writes settings.placed[code] (true: done). Every other language's mark is kept.
    static func markPlaced(_ ctx: LangPlusContext, _ value: Bool = true) {
        guard !ctx.code.isEmpty, ctx.store.settings.placed[ctx.code] != value else { return }
        ctx.store.settings.placed[ctx.code] = value
    }

    /// For the grown-up area ("Run Quick Peek again"): the tile comes back, also where there is no voice.
    static func again(_ ctx: LangPlusContext) {
        markPlaced(ctx, false)
    }

    static func plan(_ ctx: LangPlusContext) -> LangPlacementPlan {
        let level = ctx.store.learnerLevel(ctx.code)
        let wanted = levelPlan(level)
        return LangPlacementPlan(size: wanted.placement && wanted.sampleSize > 0 ? wanted.sampleSize : size,
                                 perGroup: wanted.perGroup,
                                 ask: level == nil && placedState(ctx) == .never)
    }

    // MARK: Choosing the words (pure)

    /// One or two words from each group, the earliest in the file: first one word from every group in the
    /// file's order, then a second one from every group, until there are `size`. Only words that have a
    /// picture, and only words that are not sprouts yet (box 0 or 1).
    static func sample(_ ctx: LangPlusContext, size: Int = LangPlacement.size, perGroup: Int = LangPlacement.perGroup) -> [String] {
        var order: [String] = []
        var byGroup: [String: [String]] = [:]
        for group in ctx.content.groups where !group.id.isEmpty && byGroup[group.id] == nil {
            order.append(group.id)
            byGroup[group.id] = []
        }
        for key in ctx.keys("w") {
            guard let entry = ctx.get(key), !entry.t.isEmpty, entry.hasPicture, !entry.group.isEmpty,
                  ctx.store.item(ctx.code, key).b < box else { continue }
            if byGroup[entry.group] == nil {
                order.append(entry.group)
                byGroup[entry.group] = []
            }
            if (byGroup[entry.group]?.count ?? 0) < perGroup { byGroup[entry.group]?.append(key) }
        }
        let wanted = max(0, size)
        var out: [String] = []
        for pass in 0..<max(0, perGroup) {
            for id in order {
                guard out.count < wanted, let list = byGroup[id], pass < list.count else { continue }
                out.append(list[pass])
            }
        }
        return out
    }

    /// One round with three pictures, or nil when there is nothing to choose from.
    static func round(_ ctx: LangPlusContext, _ key: String) -> LangPlacementRound? {
        guard let entry = ctx.get(key), entry.hasPicture, !entry.t.isEmpty else { return nil }
        let others = LangPicker.distractors(ctx, key, n: choices - 1, mode: .meaning, requirePicture: true)
        guard !others.isEmpty else { return nil }
        return LangPlacementRound(key: key, prompt: ctx.hasVoice ? .hear : .text, options: ([key] + others).shuffled())
    }

    /// The rounds for one game: `sample` with the size from `plan`, without the words that have nothing to
    /// choose from.
    static func rounds(_ ctx: LangPlusContext) -> [LangPlacementRound] {
        sample(ctx, size: plan(ctx).size).compactMap { round(ctx, $0) }
    }

    // MARK: The game

    /// Right on the first try: the word is placed in box 2 (never lowered). A miss saves nothing at all.
    @discardableResult
    static func answer(_ ctx: LangPlusContext, _ game: inout LangPlacementGame, right: Bool) -> LangOutcome? {
        guard let key = game.current else { return nil }
        let outcome = right ? ctx.store.place(ctx.code, key, box: box) : nil
        game.step(right)
        return outcome
    }

    /// How many right answers it takes before whole groups are placed: 8 of ten (four fifths of a shorter game).
    static func passMark(_ asked: Int) -> Int {
        asked >= size ? pass : max(1, Int((Double(asked) * 0.8).rounded(.up)))
    }

    /// Group ids, in the order asked, whose two asked words were both right. Without `perGroup` the list is
    /// empty unless enough of the whole game was right (`passMark`).
    static func knownGroups(_ ctx: LangPlusContext, _ game: LangPlacementGame, perGroup byGroup: Bool = false) -> [String] {
        let right = Set(game.right)
        if !byGroup && right.count < passMark(game.keys.count) { return [] }
        var order: [String] = []
        var tally: [String: (asked: Int, right: Int)] = [:]
        for key in game.keys.prefix(game.at) {
            guard let group = ctx.get(key)?.group, !group.isEmpty else { continue }
            if tally[group] == nil { order.append(group) }
            var t = tally[group] ?? (0, 0)
            t.asked += 1
            if right.contains(key) { t.right += 1 }
            tally[group] = t
        }
        return order.filter { id in
            guard let t = tally[id] else { return false }
            return t.asked >= perGroup && t.right == t.asked
        }
    }

    /// Places the other words of every known group in box 2 and marks the language as placed.
    @discardableResult
    static func finish(_ ctx: LangPlusContext, _ game: LangPlacementGame, perGroup byGroup: Bool = false) -> LangPlacementResult {
        let groups = knownGroups(ctx, game, perGroup: byGroup)
        let right = Set(game.right)
        var extra: [String] = []
        for group in groups {
            for key in ctx.keys("w", group: group) where !right.contains(key) {
                if ctx.store.place(ctx.code, key, box: box).promoted { extra.append(key) }
            }
        }
        markPlaced(ctx, true)
        return LangPlacementResult(groups: groups, extra: extra, early: game.early)
    }

    /// Is the game offered as a tile?
    static func available(_ ctx: LangPlusContext) -> Bool {
        let state = placedState(ctx)
        if state == .done { return false }
        if state == .never && (!ctx.hasVoice || ctx.store.learnerLevel(ctx.code) == .starting) { return false }
        return sample(ctx, size: minWords).count >= minWords
    }

    // MARK: The feature

    static let feature = LangFeature(
        id: "placement",
        title: LangPlacement.title,
        icon: "wx:sun",
        order: 14,
        available: { ctx in LangPlacement.available(ctx) },
        makeView: { ctx in AnyView(LangPlacementView(ctx: ctx)) }
    )
}

// MARK: - The screen

struct LangPlacementView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var view: Stage = .ask
    @State private var plan: LangPlacementPlan?
    @State private var game = LangPlacementGame([])
    @State private var rounds: [LangPlacementRound] = []
    @State private var missedHere = false
    @State private var praised: String?
    @State private var faded: Set<String> = []
    @State private var generation = 0
    @State private var began: Date?
    @State private var timed = false
    @State private var started = false

    enum Stage: Equatable {
        case ask, rounds, end(early: Bool)
    }

    init(ctx: LangPlusContext) {
        self.ctx = ctx
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(LangPlacement.title)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                if case .rounds = view { dots }
                switch view {
                case .ask: askCard
                case .rounds: roundView
                case .end(let early): endCard(early)
                }
            }
            .padding(16)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
        .onAppear {
            guard !started else { return }
            started = true
            let made = LangPlacement.plan(ctx)
            plan = made
            if !made.ask { play() }
        }
        .onDisappear(perform: leave)
    }

    // MARK: Parts

    private var animal: some View {
        Group {
            if let who = ctx.animalsToday.first {
                ctx.picture("animal:" + who, size: 96).accessibilityHidden(true)
            }
        }
    }

    /// Where the child is in the game, and nothing about right or wrong. Always left to right.
    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(Array(game.keys.indices), id: \.self) { index in
                Circle()
                    .fill(Color.white.opacity(index < game.at ? 0.95 : 0.3))
                    .frame(width: index == game.at ? 14 : 10, height: index == game.at ? 14 : 10)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Word \(min(game.at + 1, max(1, game.keys.count))) of \(game.keys.count)")
    }

    private func bigButton(_ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(words)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Color.white.opacity(0.2), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var askCard: some View {
        VStack(spacing: 16) {
            animal
            Text(LangPlacement.Words.ask)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // Both answers look the same: neither is the "right" one.
            HStack(spacing: 12) {
                bigButton(LangPlacement.Words.yes) { play() }
                bigButton(LangPlacement.Words.no) {
                    LangPlacement.markPlaced(ctx, true)
                    view = .end(early: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder
    private var roundView: some View {
        if game.at < rounds.count, !game.over {
            let round = rounds[game.at]
            VStack(spacing: 16) {
                Text(LangPlacement.Words.game)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                prompt(round)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
                    ForEach(round.options, id: \.self) { option in
                        tile(option, round: round)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                if let praised = praised {
                    LanguageTargetText(text: praised, pack: ctx.content, font: .title2.bold(), centered: true)
                }
            }
            .id(round.key)
            .onAppear { if round.prompt == .hear { ctx.say(round.key) } }
        }
    }

    @ViewBuilder
    private func prompt(_ round: LangPlacementRound) -> some View {
        if round.prompt == .hear {
            HStack(spacing: 14) {
                speakerButton(slow: false) { ctx.say(round.key) }
                speakerButton(slow: true) { ctx.say(round.key, slow: true) }
            }
        } else if let entry = ctx.get(round.key) {
            // No voice: the written word, its Latin spelling and the sound guide a grown-up can read aloud.
            VStack(spacing: 4) {
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                LanguageSayGuide(say: entry.say, centered: true)
            }
        }
    }

    private func speakerButton(slow: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: slow ? "tortoise.fill" : "speaker.wave.2.fill")
                .font(.system(size: slow ? 28 : 40))
                .frame(width: slow ? 72 : 96, height: slow ? 72 : 96)
                .background(Color.white.opacity(0.18), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(slow ? "Hear it slowly" : "Hear it in \(ctx.languageName)")
    }

    private func tile(_ option: String, round: LangPlacementRound) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let marked = (missedHere || praised != nil) && option == round.key
        let isFaded = faded.contains(option)
        return Button {
            tap(option, round: round)
        } label: {
            ctx.picture(option, size: 100)
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 124)
                .background(palette.card.opacity(0.94), in: shape)
        }
        .buttonStyle(.plain)
        // The right picture is marked with a border, not by colour alone. Nothing marks the missed one as wrong.
        .overlay(shape.stroke(Color.white, lineWidth: marked ? 4 : 0))
        .opacity(isFaded ? 0.35 : 1)
        .disabled(isFaded || praised != nil)
        .accessibilityLabel(Text(LanguagePack.attributed(ctx.get(option)?.t ?? "", code: ctx.code)))
        .accessibilityHint(marked && missedHere ? Text("This one") : Text(""))
    }

    private func endCard(_ early: Bool) -> some View {
        VStack(spacing: 16) {
            animal
            Text(early ? LangPlacement.Words.early : LangPlacement.Words.end)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            bigButton(LangPlacement.Words.done) { ctx.close() }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: What happens

    private func play() {
        rounds = LangPlacement.rounds(ctx)
        game = LangPlacementGame(rounds.map { $0.key })
        began = Date()
        timed = false
        resetRound()
        if game.over { done() } else { view = .rounds }
    }

    private func resetRound() {
        missedHere = false
        praised = nil
        faded = []
        generation += 1
    }

    private func tap(_ option: String, round: LangPlacementRound) {
        guard game.current == round.key, praised == nil else { return }
        if option == round.key {
            if missedHere {
                // The child tapped the right picture after a miss: nothing was saved, on to the next word.
                LangPlacement.answer(ctx, &game, right: false)
                next()
            } else {
                LangPlacement.answer(ctx, &game, right: true)
                praised = ctx.content.phrase(id: "yes")?.t ?? LangPlacement.Words.wellDone
                let mine = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + LangPlacement.pause) {
                    guard mine == generation else { return }
                    next()
                }
            }
            return
        }
        guard !missedHere else { return }
        missedHere = true
        // The other pictures fade; the right one is marked and the word is said again (when there is a voice).
        let fade = { faded = Set(round.options.filter { $0 != round.key }) }
        if ctx.reduceMotion { fade() } else { withAnimation(.easeOut(duration: 0.3), fade) }
        ctx.say(round.key)
    }

    private func next() {
        resetRound()
        ctx.stopSaying()
        if game.over { done() }
    }

    private func done() {
        let result = LangPlacement.finish(ctx, game, perGroup: plan?.perGroup ?? false)
        addTime()
        view = .end(early: result.early)
    }

    private func addTime() {
        guard !timed, let began = began else { return }
        timed = true
        ctx.store.addTime(ctx.code, seconds: min(20 * 60, Int(Date().timeIntervalSince(began).rounded())))
    }

    /// Leaving in the middle keeps what was answered; the first question is not asked a second time.
    private func leave() {
        generation += 1
        if !game.over && game.at > 0 { LangPlacement.markPlaced(ctx, true) }
        addTime()
        ctx.stopSaying()
    }
}
