import SwiftUI

// Language Animals "plus": the round runner (specification 3.7). A feature hands it a list of rounds; it
// shows them one at a time with progress dots, a hear-again button, a slow button, a peek button and a
// close button, records each answer once, and ends with the plants that were helped.
// There is no timer, no score and no way to lose: a wrong tap shows the right answer and the "almost" phrase.

// MARK: - A round

/// One question (or one card to look at) about one item.
protocol LangRound {
    /// The item's key ("w:rain").
    var key: String { get }
    var skill: LangSkill { get }
    /// What the hear-again button says. Nil means the item's own words.
    var replayText: String? { get }
    /// What the peek button shows. Nil means the item's English.
    var peekText: String? { get }
    /// The round's own screen. Call `api.answer` once when the child has answered; after a wrong answer,
    /// show the right one and call `api.finish()` when the child taps it.
    func body(api: LangRoundAPI) -> AnyView
}

extension LangRound {
    var replayText: String? { nil }
    var peekText: String? { nil }
}

/// What a round's screen is given.
final class LangRoundAPI: ObservableObject {
    let ctx: LangPlusContext
    let key: String
    /// True when this is a second go at an item missed earlier in the session: nothing is recorded.
    let isRepeat: Bool
    /// The child looked at the English. A right answer after that counts as "helped".
    @Published fileprivate(set) var peeked = false
    /// What was recorded for this round; nil until the child answers.
    @Published fileprivate(set) var result: LangResult?
    /// The slow (turtle) button is on.
    @Published var slow: Bool

    fileprivate var answerHandler: (LangResult) -> Void = { _ in }
    fileprivate var finishHandler: () -> Void = {}

    fileprivate init(ctx: LangPlusContext, key: String, isRepeat: Bool, slow: Bool) {
        self.ctx = ctx
        self.key = key
        self.isRepeat = isRepeat
        self.slow = slow
    }

    var answered: Bool { result != nil }

    /// Tells the runner what happened. Only the first call in a round counts.
    func answer(_ result: LangResult) {
        guard self.result == nil else { return }
        answerHandler(result)
    }

    /// Moves on after a wrong answer has been shown and the child has tapped the right one.
    func finish() {
        guard result != nil else { return }
        finishHandler()
    }

    /// Says a word (pass its key) or any text, slowly when the slow button is on.
    func say(_ textOrKey: String, slow: Bool? = nil, finished: (() -> Void)? = nil) {
        ctx.say(textOrKey, slow: slow ?? self.slow, finished: finished)
    }
}

// MARK: - The runner's state

final class LangRunnerModel: ObservableObject {
    /// Told each answer as it is recorded; the runner view passes it to the stage above the quiz.
    var onResult: ((LangResult) -> Void)?
    struct Step: Identifiable {
        let id: Int
        let round: any LangRound
        let isRepeat: Bool
    }

    enum Banner: Equatable {
        /// A kind word in the language, with its English for peeking.
        case praise(t: String, en: String)
        /// Plain kind words in English.
        case kind(String)
        /// The "almost" phrase with the right word.
        case almost(t: String, en: String)
    }

    @Published private(set) var steps: [Step] = []
    @Published private(set) var index = 0
    @Published private(set) var api: LangRoundAPI?
    @Published private(set) var banner: Banner?
    @Published private(set) var finished = false
    /// The items practised this session, in order, each once.
    @Published private(set) var practised: [String] = []
    @Published var slow: Bool

    let ctx: LangPlusContext
    private var repeats: [String: Int] = [:]
    private var nextID = 0
    private var generation = 0
    /// Set by `leave()`: the screen has closed.
    private var gone = false
    private var startedAt = Date()
    /// How many times an item may come back in one session.
    static let maxRepeats = 2
    /// A missed item comes back after this many other rounds, when there are that many left.
    static let repeatGap = 2

    init(ctx: LangPlusContext, rounds: [any LangRound]) {
        self.ctx = ctx
        self.slow = ctx.store.settings.slow
        start(rounds)
    }

    var current: Step? {
        index < steps.count ? steps[index] : nil
    }

    func start(_ rounds: [any LangRound]) {
        generation += 1
        gone = false
        repeats = [:]
        practised = []
        finished = false
        index = 0
        steps = rounds.map { round in
            nextID += 1
            return Step(id: nextID, round: round, isRepeat: false)
        }
        startedAt = Date()
        begin()
    }

    private func begin() {
        generation += 1
        banner = nil
        guard let step = current else {
            api = nil
            finished = true
            saveTime()
            return
        }
        let made = LangRoundAPI(ctx: ctx, key: step.round.key, isRepeat: step.isRepeat, slow: slow)
        made.answerHandler = { [weak self] result in self?.answered(result) }
        // Only the round in front may move on, and only once: two quick taps on the right tile after a miss
        // (or a late call from a round already gone) would otherwise skip the next round.
        made.finishHandler = { [weak self, weak made] in
            guard let self = self, let made = made, let front = self.api, front === made else { return }
            self.advance()
        }
        api = made
    }

    /// Records the answer (once, and never for a repeat) and shows what comes next.
    func answered(_ given: LangResult) {
        guard let step = current, let api = api, api.result == nil else { return }
        var result = given
        if result == .right && api.peeked { result = .helped }
        api.result = result
        onResult?(result)   // the stage (LangStage.swift): a right answer cheers, a wrong one only looks
        if !step.isRepeat {
            ctx.store.record(ctx.code, step.round.key, skill: step.round.skill, result: result)
        }
        if !practised.contains(step.round.key) { practised.append(step.round.key) }
        // The screen has closed (an answer can arrive as the voice is stopped on the way out): the answer is
        // kept, but nothing more is said or shown.
        guard !gone else { return }

        let mine = generation
        switch result {
        case .seen:
            advance()
        case .right:
            if let line = ctx.praise() {
                banner = .praise(t: line.t, en: line.en)
                ctx.say(line.t, slow: false) { [weak self] in self?.advanceSoon(mine) }
            } else {
                banner = .kind("Well done!")
                advanceSoon(mine)
            }
        case .helped:
            banner = .kind("You listened carefully.")
            advanceSoon(mine)
        case .wrong:
            let key = step.round.key
            if let almost = LangPicker.almost(ctx, key) {
                banner = .almost(t: almost.t, en: almost.en)
            } else {
                banner = .kind("Almost! Have another look.")
            }
            // The word is said again; the child then taps the right answer (or "Next") to go on.
            ctx.say(step.round.replayText ?? key, slow: slow)
            let count = repeats[key] ?? 0
            if count < LangRunnerModel.maxRepeats {
                repeats[key] = count + 1
                nextID += 1
                let again = Step(id: nextID, round: step.round, isRepeat: true)
                steps.insert(again, at: min(index + 1 + LangRunnerModel.repeatGap, steps.count))
            }
        }
    }

    private func advanceSoon(_ mine: Int) {
        // Long enough to read the kind words when there is no voice to wait for.
        let wait = ctx.hasVoice ? 0.5 : 1.4
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self = self, self.generation == mine else { return }
            self.advance()
        }
    }

    func advance() {
        guard !finished else { return }
        ctx.stopSaying()
        if let speech = ctx.speech {
            // The child's recording is dropped as soon as the round ends.
            Task { @MainActor in speech.endRound() }
        }
        index += 1
        begin()
    }

    func peek() {
        // The round's screen watches its own api; the runner's screen watches this model.
        objectWillChange.send()
        api?.peeked = true
    }

    func replay(slow slowly: Bool? = nil) {
        guard let step = current else { return }
        ctx.say(step.round.replayText ?? step.round.key, slow: slowly ?? slow)
    }

    func toggleSlow() {
        slow.toggle()
        api?.slow = slow
        if slow { replay(slow: true) }
    }

    /// The English for the round in front, for the peek button.
    var peekText: String {
        guard let step = current else { return "" }
        return step.round.peekText ?? ctx.get(step.round.key)?.en ?? ""
    }

    /// Adds the time spent to today's total. Safe to call more than once.
    func saveTime() {
        let seconds = Int(Date().timeIntervalSince(startedAt).rounded())
        startedAt = Date()
        // A screen left open for hours is not hours of practice.
        ctx.store.addTime(ctx.code, seconds: min(seconds, 20 * 60))
    }

    func leave() {
        generation += 1
        gone = true
        ctx.stopSaying()
        if !finished { saveTime() }
    }
}

// MARK: - The runner's screen

struct LangRoundRunner: View {
    @ObservedObject var ctx: LangPlusContext
    var title: String
    /// Makes a fresh list of rounds for "Again". Nil plays the same rounds again.
    var again: (() -> [any LangRound])?
    /// Called by "Done" and by the close button. Everything is already saved.
    var onDone: () -> Void

    private let rounds: [any LangRound]
    @StateObject private var model: LangRunnerModel
    @Environment(\.palette) private var palette
    @State private var showGuide = false
    /// The strip of the animated scene above the quiz: right answers make the animals do things.
    @StateObject private var stage = LangStageModel()

    init(ctx: LangPlusContext, rounds: [any LangRound], title: String = "",
         again: (() -> [any LangRound])? = nil, onDone: @escaping () -> Void) {
        self.ctx = ctx
        self.rounds = rounds
        self.title = title
        self.again = again
        self.onDone = onDone
        _model = StateObject(wrappedValue: LangRunnerModel(ctx: ctx, rounds: rounds))
    }

    var body: some View {
        VStack(spacing: 14) {
            header
            LangStageView(stage: stage, mood: ctx.weather.mood, night: !ctx.weather.isDay, animals: ctx.animalsToday, reduceMotion: ctx.reduceMotion)
            if model.finished {
                endCard
            } else if let step = model.current, let api = model.api {
                dots
                ScrollView {
                    VStack(spacing: 16) {
                        step.round.body(api: api)
                            .id(step.id)
                        bannerView
                        if showGuide, let entry = ctx.get(step.round.key), !entry.say.isEmpty {
                            Text(entry.say)
                                .font(.largeTitle.bold())
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("Sound guide: \(entry.say)")
                        }
                        if api.peeked || ctx.store.settings.peekAlways, ctx.code != "en", !model.peekText.isEmpty {
                            Text(model.peekText)
                                .font(.title3)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("In English: \(model.peekText)")
                        }
                    }
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                tools(api: api)
            }
        }
        .padding(16)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
        .onChange(of: model.index) { showGuide = false }
        .onAppear { model.onResult = { [stage] result in stage.answered(result) } }
        .onChange(of: model.finished) { _, done in if done { stage.finish() } else { stage.reset() } }   // the end of a set: the party
        .onDisappear { model.leave() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button {
                model.leave()
                onDone()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(minWidth: 48, minHeight: 48)
                    .background(Color.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop for now. Everything is saved.")
        }
    }

    /// One dot for each round. They always run from left to right, in every language.
    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.steps.enumerated()), id: \.element.id) { position, _ in
                Circle()
                    .fill(position < model.index ? Color.white : Color.white.opacity(0.3))
                    .overlay(Circle().stroke(Color.white, lineWidth: position == model.index ? 2 : 0))
                    .frame(width: 12, height: 12)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Round \(min(model.index + 1, model.steps.count)) of \(model.steps.count)")
    }

    @ViewBuilder
    private var bannerView: some View {
        if let banner = model.banner {
            HStack(spacing: 12) {
                if case .praise = banner, let animal = ctx.animalsToday.first {
                    LangHopper(reduceMotion: true) {   // fades in only: the hop is done by the animal on the stage
                        ctx.picture(LangPlusContext.animalKey(animal), size: 56)
                    }
                }
                VStack(spacing: 4) {
                    switch banner {
                    case .praise(let t, let en):
                        LanguageTargetText(text: t, pack: ctx.content, font: .title2.bold(), centered: true)
                        if ctx.store.settings.peekAlways, ctx.code != "en", !en.isEmpty {
                            Text(en).font(.subheadline)
                        }
                    case .kind(let words):
                        Text(words)
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    case .almost(let t, let en):
                        LanguageTargetText(text: t, pack: ctx.content, font: .title3.bold(), centered: true)
                        if (model.api?.peeked ?? false) || ctx.store.settings.peekAlways, ctx.code != "en", !en.isEmpty {
                            Text(en).font(.subheadline)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .transition(.opacity)
        }
    }

    private func tools(api: LangRoundAPI) -> some View {
        HStack(spacing: 12) {
            if ctx.hasVoice {
                toolButton("speaker.wave.2.fill", label: "Hear it again", on: false) { model.replay() }
                toolButton("tortoise.fill", label: model.slow ? "Slow is on" : "Say it slowly", on: model.slow) { model.toggleSlow() }
            } else {
                toolButton("text.bubble.fill", label: "Sound guide", on: showGuide) { showGuide.toggle() }
            }
            // The screen is in English already, so with English as the language there is nothing to peek at.
            if !ctx.store.settings.peekAlways, ctx.code != "en" {
                toolButton("eye.fill", label: "Peek at the English", on: api.peeked) { model.peek() }
            }
            Spacer(minLength: 0)
            if api.result == .wrong {
                Button {
                    api.finish()
                } label: {
                    Label("Next", systemImage: "arrow.right")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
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

    private var endCard: some View {
        let count = model.practised.count
        return ScrollView {
            VStack(spacing: 16) {
                Text(count == 1 ? "You helped 1 plant grow" : "You helped \(count) plants grow")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    ForEach(model.practised, id: \.self) { key in
                        let level = ctx.store.level(ctx.code, key)
                        VStack(spacing: 6) {
                            LangPlant(level: level, size: 56)
                            if let entry = ctx.get(key) {
                                LanguageTargetText(text: entry.t, pack: ctx.content, font: .headline, centered: true)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 110)
                        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text(LanguagePack.attributed(ctx.get(key)?.t ?? "", code: ctx.code))
                                            + Text(", \(LangProgressStore.levelName(level))"))
                    }
                }
                HStack(spacing: 12) {
                    Button {
                        model.start(again?() ?? rounds)
                    } label: {
                        Text("Again")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        onDone()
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
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Small drawn pieces

/// A picture that gives one little hop when it appears (a fade when motion is reduced).
struct LangHopper<Content: View>: View {
    var reduceMotion: Bool
    @ViewBuilder var content: Content
    @State private var up = false
    @State private var shown = false

    var body: some View {
        content
            .offset(y: up ? -14 : 0)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.easeIn(duration: 0.2)) { shown = true }
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 0.18).repeatCount(4, autoreverses: true)) { up = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    withAnimation(.easeIn(duration: 0.15)) { up = false }
                }
            }
            .accessibilityHidden(true)
    }
}

/// A plant drawn in code: a seed, a sprout, a bud or a flower. The levels differ in shape, not only in colour.
struct LangPlant: View {
    /// 0 new, 1 seed, 2 sprout, 3 bud, 4 flower.
    var level: Int
    var size: CGFloat

    var body: some View {
        let stem = Color(hex: 0x9BE08A)
        ZStack(alignment: .bottom) {
            // The soil.
            Ellipse()
                .fill(Color(hex: 0x6B4A2E))
                .frame(width: size * 0.8, height: size * 0.2)
            if level <= 0 {
                Circle()
                    .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                    .frame(width: size * 0.2, height: size * 0.2)
                    .offset(y: -size * 0.12)
            } else if level == 1 {
                Ellipse()
                    .fill(Color(hex: 0xE2C48A))
                    .frame(width: size * 0.26, height: size * 0.18)
                    .offset(y: -size * 0.1)
            } else {
                let height = size * (level == 2 ? 0.4 : 0.62)
                Capsule()
                    .fill(stem)
                    .frame(width: size * 0.07, height: height)
                    .offset(y: -size * 0.08)
                // Two leaves.
                Ellipse()
                    .fill(stem)
                    .frame(width: size * 0.26, height: size * 0.13)
                    .rotationEffect(.degrees(-28))
                    .offset(x: -size * 0.14, y: -size * 0.08 - height * 0.45)
                Ellipse()
                    .fill(stem)
                    .frame(width: size * 0.26, height: size * 0.13)
                    .rotationEffect(.degrees(28))
                    .offset(x: size * 0.14, y: -size * 0.08 - height * 0.45)
                if level == 3 {
                    Ellipse()
                        .fill(Color(hex: 0xFFC2D9))
                        .frame(width: size * 0.18, height: size * 0.26)
                        .offset(y: -size * 0.08 - height)
                } else if level >= 4 {
                    ZStack {
                        ForEach(0..<6, id: \.self) { petal in
                            Ellipse()
                                .fill(Color(hex: 0xFFC2D9))
                                .frame(width: size * 0.16, height: size * 0.3)
                                .offset(y: -size * 0.13)
                                .rotationEffect(.degrees(Double(petal) * 60))
                        }
                        Circle()
                            .fill(Color(hex: 0xFFD84A))
                            .frame(width: size * 0.16, height: size * 0.16)
                    }
                    .offset(y: -size * 0.02 - height)
                }
            }
        }
        .frame(width: size, height: size, alignment: .bottom)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

// MARK: - Built-in rounds

enum LangPromptKind: String, Equatable {
    /// The word is said aloud.
    case hear
    /// The word's picture is shown.
    case picture
    /// The word is shown written in the language.
    case text
}

enum LangAnswerKind: String, Equatable {
    case picture
    /// Written in the language.
    case text
    /// Speaker tiles: each plays its word and has a "Choose" button.
    case sound
}

/// Makers for the rounds every feature shares.
enum LangRounds {
    /// A "which one is it?" round. With no voice for the language a "hear" prompt becomes a picture or a
    /// written prompt and sound tiles become written tiles; a word with no picture is never used as a
    /// picture. Gives nil when no sensible round can be made (unknown key, or nothing else to offer).
    /// `choices` nil means 2, 3 or 4 by the item's box.
    static func choice(_ ctx: LangPlusContext, _ key: String, prompt: LangPromptKind = .hear,
                       answers: LangAnswerKind = .picture, mode: LangDistractorMode = .meaning,
                       choices: Int? = nil) -> LangChoiceRound? {
        guard let entry = ctx.get(key),
              let kinds = LangRounds.shape(prompt: prompt, answers: answers, hasVoice: ctx.hasVoice,
                                           hasPicture: entry.hasPicture) else { return nil }
        let count = choices ?? LangProgressStore.choiceCount(box: ctx.store.item(ctx.code, key).b)
        let others = LangPicker.distractors(ctx, key, n: max(1, count - 1), mode: mode, requirePicture: kinds.answers == .picture)
        guard !others.isEmpty else { return nil }
        return LangChoiceRound(key: key, skill: kinds.answers == .text ? .r : .l, prompt: kinds.prompt,
                               answers: kinds.answers, options: ([key] + others).shuffled())
    }

    /// The prompt and answer kinds that can really be shown, or nil when none can.
    static func shape(prompt: LangPromptKind, answers: LangAnswerKind, hasVoice: Bool,
                      hasPicture: Bool) -> (prompt: LangPromptKind, answers: LangAnswerKind)? {
        var p = prompt
        var a = answers
        if !hasVoice {
            // Never read one language with another language's voice: no voice means no sound at all.
            if p == .hear { p = hasPicture ? .picture : .text }
            if a == .sound { a = .text }
        }
        if !hasPicture {
            if p == .picture { p = hasVoice ? .hear : .text }
            if a == .picture { a = .text }
        }
        if p == .picture && a == .picture { a = .text }
        if p == .hear && a == .sound { a = hasPicture ? .picture : .text }
        if p == .text && a == .text {
            if hasPicture {
                p = .picture
            } else if hasVoice {
                p = .hear
            } else {
                return nil
            }
        }
        return (p, a)
    }

    /// A "meet this word" card: picture, word, sound guide, hear it, hear it slowly. Records "seen".
    static func meet(_ ctx: LangPlusContext, _ key: String) -> LangMeetRound? {
        guard ctx.get(key) != nil else { return nil }
        return LangMeetRound(key: key)
    }

    /// The same makers under the specification's names.
    static func choiceRound(_ ctx: LangPlusContext, _ key: String, prompt: LangPromptKind = .hear,
                            answers: LangAnswerKind = .picture, mode: LangDistractorMode = .meaning) -> (any LangRound)? {
        choice(ctx, key, prompt: prompt, answers: answers, mode: mode)
    }

    static func meetRound(_ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        meet(ctx, key)
    }
}

struct LangChoiceRound: LangRound {
    let key: String
    let skill: LangSkill
    let prompt: LangPromptKind
    let answers: LangAnswerKind
    /// The choices in the order shown; the item itself is one of them.
    let options: [String]

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangChoiceRoundView(round: self, api: api))
    }
}

struct LangChoiceRoundView: View {
    let round: LangChoiceRound
    @ObservedObject var api: LangRoundAPI
    @State private var faded: Set<String> = []
    @State private var wobbling: String?
    @Environment(\.palette) private var palette

    private var ctx: LangPlusContext { api.ctx }

    /// The right tile is marked once the child has answered, right or wrong.
    private var showsAnswer: Bool { api.result != nil }

    var body: some View {
        VStack(spacing: 18) {
            promptView
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
                ForEach(Array(round.options.enumerated()), id: \.element) { position, option in
                    tile(option, position: position)
                }
            }
        }
        .onAppear {
            if round.prompt == .hear { api.say(round.key) }
        }
    }

    @ViewBuilder
    private var promptView: some View {
        switch round.prompt {
        case .hear:
            Button {
                api.say(round.key)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 40))
                    .frame(width: 96, height: 96)
                    .background(Color.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hear it in \(ctx.languageName)")
        case .picture:
            ctx.picture(round.key, size: 140)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("What is this?")
        case .text:
            if let entry = ctx.get(round.key) {
                VStack(spacing: 4) {
                    LanguageTargetText(text: entry.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                    LanguageRomanised(text: entry.tr, centered: true)
                    if !ctx.hasVoice { LanguageSayGuide(say: entry.say, centered: true) }
                }
            }
        }
    }

    @ViewBuilder
    private func tile(_ option: String, position: Int) -> some View {
        let isRight = option == round.key
        let isFaded = faded.contains(option)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Group {
            if round.answers == .sound {
                VStack(spacing: 8) {
                    Button {
                        api.say(option)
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
                    tileLabel(option)
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 132)
                        .background(palette.card.opacity(0.94), in: shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LanguagePack.attributed(ctx.get(option)?.t ?? "", code: ctx.code)))
            }
        }
        // The right answer is marked with a border and a tick, not by colour alone.
        .overlay(shape.stroke(Color.white, lineWidth: showsAnswer && isRight ? 4 : 0))
        .overlay(alignment: .topTrailing) {
            if showsAnswer && isRight {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .padding(6)
                    .accessibilityLabel("This one")
            }
        }
        .opacity(isFaded ? 0.35 : 1)
        .rotationEffect(.degrees(wobbling == option ? 5 : 0))
        .disabled(isFaded)
    }

    @ViewBuilder
    private func tileLabel(_ option: String) -> some View {
        if round.answers == .picture {
            ctx.picture(option, size: 108)
        } else if let entry = ctx.get(option) {
            VStack(spacing: 4) {
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .title3.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                if !ctx.hasVoice { LanguageSayGuide(say: entry.say, centered: true) }
            }
        }
    }

    private func tap(_ option: String) {
        if option == round.key {
            if api.result == nil {
                api.answer(.right)
            } else if api.result == .wrong {
                // The right one, after a miss: on to the next round.
                api.finish()
            }
            return
        }
        guard !faded.contains(option) else { return }
        if ctx.reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) { _ = faded.insert(option) }
        } else {
            // One small wobble, then the tile fades.
            withAnimation(.easeInOut(duration: 0.1).repeatCount(3, autoreverses: true)) { wobbling = option }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeOut(duration: 0.3)) {
                    wobbling = nil
                    _ = faded.insert(option)
                }
            }
        }
        if api.result == nil { api.answer(.wrong) }
    }
}

struct LangMeetRound: LangRound {
    let key: String
    var skill: LangSkill { .l }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangMeetRoundView(key: key, api: api))
    }
}

struct LangMeetRoundView: View {
    let key: String
    @ObservedObject var api: LangRoundAPI
    @Environment(\.palette) private var palette

    var body: some View {
        let ctx = api.ctx
        VStack(spacing: 14) {
            ctx.picture(key, size: 150)
            if let entry = ctx.get(key) {
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                LanguageSayGuide(say: entry.say, centered: true)
            }
            if ctx.hasVoice {
                HStack(spacing: 12) {
                    Button {
                        api.say(key, slow: false)
                    } label: {
                        Label("Hear it", systemImage: "speaker.wave.2.fill")
                            .font(.headline)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        api.say(key, slow: true)
                    } label: {
                        Label("Hear it slowly", systemImage: "tortoise.fill")
                            .font(.headline)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("A grown-up can read the sound guide aloud.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                api.answer(.seen)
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
        .onAppear {
            api.say(key)
        }
    }
}
