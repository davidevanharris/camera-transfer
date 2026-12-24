import SwiftUI

// Language Animals "plus", feature 7: Frog Says (move your body).
//
// The frog says a command in the language ("Jump!", "Touch your nose!"). The child does it and taps
// "I did it!". The first two times a command is met it is said AND shown at once (saved as "seen" for the
// command and for the word it is linked to). From the third time it is only said (and written, in the
// language); after "I did it!", or after six quiet seconds, the animal shows it and the child checks
// themself: "Did you do the same?" "Yes!" is saved as "right" (listening); after "Show me again" the round
// is saved as "helped". Nothing here is ever saved as "wrong", and the six seconds only bring the answer.
// "Play sitting down" uses the hand actions only (wave, clap, touch your head, touch your nose).
// Trick rounds ("Only when the frog says please") exist only when a grown-up has turned "tricky mode" on
// (the extra setting "tricky", off by default), only for commands at the top level (flower), and only when
// the language file has the word "please".
// The commands come from the plus file; without them the feature is not offered.
// No pictures of its own: it shows the picture of the linked word (or today's animal) and moves it in code.

/// How one round is played.
enum LangFrogSaysMode: String, Equatable {
    /// Said and shown at once.
    case show
    /// Said only; the animal shows it afterwards and the child checks themself.
    case listen
    /// Tricky mode: said with "please", so the child does it.
    case please
    /// Tricky mode: said without "please", so the child stays still.
    case trick
}

/// The movement drawn in code for a command.
enum LangFrogSaysMotion: String, Equatable {
    case bounce
    case sway
    case spin
}

/// One round of a sitting, before it is made into a screen.
struct LangFrogSaysStep: Equatable {
    var key: String
    var mode: LangFrogSaysMode
}

enum LangFrogSays {
    static let roundCount = 8
    /// The quiet wait before the animal shows the answer. It is not a time limit: nothing is lost.
    static let revealAfter: TimeInterval = 6
    /// New commands in one sitting.
    static let maxNew = 3
    /// The commands that can be done sitting down.
    static let sittingIDs = ["wave", "clap", "touchHead", "touchNose"]
    static let icon = "animal:glass-manduriacu:1"
    /// The grown-up's switch, kept with the store's extra settings. Off unless it has been turned on.
    static let trickySetting = "tricky"

    static let feature = LangFeature(
        id: "frogsays",
        title: "Frog Says",
        icon: LangFrogSays.icon,
        order: 7,
        available: { ctx in !LangFrogSays.commandKeys(ctx).isEmpty },
        makeView: { ctx in AnyView(LangFrogSaysView(ctx: ctx)) },
        makeRound: { ctx, key in
            let mode: LangFrogSaysMode = LangFrogSays.timesMet(ctx, key) < 2 ? .show : .listen
            guard let made = LangFrogSays.round(ctx, key, mode: mode) else { return nil }
            return made
        })

    /// The commands that can be played, as keys ("c:jump"), in file order. `sitting`: hand actions only.
    static func commandKeys(_ ctx: LangPlusContext, sitting: Bool = false) -> [String] {
        guard ctx.plus != nil else { return [] }
        return ctx.keys("c").filter { key in
            guard let entry = ctx.get(key), !entry.t.isEmpty else { return false }
            return !sitting || sittingIDs.contains(LangPlusContext.itemID(of: key))
        }
    }

    /// How often the child has met a command: times shown ("seen") plus times answered.
    static func timesMet(_ ctx: LangPlusContext, _ key: String) -> Int {
        let item = ctx.store.item(ctx.code, key)
        return item.seen + item.n
    }

    /// The word a command is linked to ("w:hops"), or nil when it has none or the language has no such word.
    static func linkedWord(_ ctx: LangPlusContext, _ key: String) -> String? {
        guard LangPlusContext.kind(of: key) == "c",
              let command = ctx.plus?.command(id: LangPlusContext.itemID(of: key)),
              LangPlusContext.kind(of: command.word) == "w",
              let entry = ctx.get(command.word), !entry.t.isEmpty else { return nil }
        return command.word
    }

    /// The picture for a command: its linked word's picture (for an action word that is the animal doing
    /// it), else today's first animal.
    static func pictureSpec(_ ctx: LangPlusContext, _ key: String) -> String {
        if let word = linkedWord(ctx, key), let entry = ctx.get(word), entry.hasPicture { return entry.icon }
        if let animal = ctx.animalsToday.first { return "animal:" + animal }
        return "animal:glass-manduriacu"
    }

    static func motion(for id: String) -> LangFrogSaysMotion {
        switch id {
        case "walk", "sleep", "wave": return .sway
        case "spin": return .spin
        default: return .bounce
        }
    }

    /// The word "please" for trick rounds, or nil: tricky mode is off, or the language has no such word.
    static func pleaseKey(_ ctx: LangPlusContext) -> String? {
        guard ctx.store.settingBool(trickySetting) else { return nil }
        let key = LangPlusContext.wordKey("please")
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        return key
    }

    /// Which commands one sitting asks, and how. A command is shown the first two times it is met and only
    /// said after that. One command is never asked twice in a row (nor with only one other between, when
    /// there are enough commands). At most three new commands a sitting. `chance` gives a number from 0 up
    /// to 1 for each possible trick round (tests pass their own).
    static func plan(_ ctx: LangPlusContext, sitting: Bool = false, rounds: Int = LangFrogSays.roundCount,
                     chance: () -> Double = { Double.random(in: 0..<1) }) -> [LangFrogSaysStep] {
        let pool = commandKeys(ctx, sitting: sitting)
        guard !pool.isEmpty, rounds > 0 else { return [] }
        var times: [String: Int] = [:]
        var used: [String: Int] = [:]
        var place: [String: Int] = [:]
        for (index, key) in pool.enumerated() {
            times[key] = timesMet(ctx, key)
            used[key] = 0
            place[key] = index
        }
        let please = pleaseKey(ctx)

        func least(_ list: [String]) -> String? {
            list.min { a, b in
                let ua = used[a] ?? 0
                let ub = used[b] ?? 0
                if ua != ub { return ua < ub }
                return (place[a] ?? 0) < (place[b] ?? 0)
            }
        }

        var out: [LangFrogSaysStep] = []
        var listenTurn = true
        var fresh = 0
        var tricks = 0
        for index in 0..<rounds {
            let last = out.last?.key
            let prev = out.count > 1 ? out[out.count - 2].key : nil
            var candidates = pool.filter { $0 != last }
            if candidates.isEmpty { candidates = pool }
            let far = candidates.filter { $0 != prev }
            if !far.isEmpty { candidates = far }
            let half = candidates.filter { (times[$0] ?? 0) == 1 }
            let old = candidates.filter { (times[$0] ?? 0) >= 2 }
            var young = candidates.filter { (times[$0] ?? 0) == 0 }
            if fresh >= maxNew && (!half.isEmpty || !old.isEmpty) { young = [] }

            var picked: String?
            if !half.isEmpty {
                // Finish showing a command before a new one starts.
                picked = least(half)
            } else if !old.isEmpty && !young.isEmpty {
                picked = listenTurn ? least(old) : young.first
                listenTurn.toggle()
            } else if !old.isEmpty {
                picked = least(old)
            } else if !young.isEmpty {
                picked = young.first
            } else {
                picked = least(candidates)
            }
            guard let key = picked else { break }

            let met = times[key] ?? 0
            var mode: LangFrogSaysMode = met < 2 ? .show : .listen
            if mode == .listen, please != nil, ctx.store.level(ctx.code, key) >= 4 {
                mode = .please
                if index > 0 && tricks < 2 && chance() < 1.0 / 3.0 {
                    mode = .trick
                    tricks += 1
                }
            }
            if met == 0 { fresh += 1 }
            times[key] = met + 1
            used[key] = (used[key] ?? 0) + 1
            out.append(LangFrogSaysStep(key: key, mode: mode))
        }
        return out
    }

    /// One round on a command; nil for anything that is not a command with words. A "please" or "trick"
    /// round becomes a plain "listen" round when tricky mode is off.
    static func round(_ ctx: LangPlusContext, _ key: String, mode: LangFrogSaysMode = .show,
                      revealAfter: TimeInterval = LangFrogSays.revealAfter) -> LangFrogSaysRound? {
        guard LangPlusContext.kind(of: key) == "c", let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        let please = pleaseKey(ctx)
        var kind = mode
        if (kind == .please || kind == .trick) && please == nil { kind = .listen }
        let showsPlease = kind == .please || kind == .trick
        var spoken = entry.t
        var english = entry.en
        if kind == .please, let pleaseWord = please, let word = ctx.get(pleaseWord) {
            spoken = entry.t + " " + word.t
            if !entry.en.isEmpty, !word.en.isEmpty {
                let capital = word.en.prefix(1).uppercased() + String(word.en.dropFirst())
                english = entry.en + " " + capital + "."
            }
        }
        return LangFrogSaysRound(key: key, mode: kind,
                                 motion: motion(for: LangPlusContext.itemID(of: key)),
                                 word: linkedWord(ctx, key),
                                 please: showsPlease ? please : nil,
                                 picture: pictureSpec(ctx, key),
                                 spoken: spoken, english: english, revealAfter: revealAfter)
    }

    /// The rounds of one sitting, in order.
    static func rounds(_ ctx: LangPlusContext, sitting: Bool = false) -> [any LangRound] {
        var made: [any LangRound] = []
        for step in plan(ctx, sitting: sitting) {
            if let one = LangFrogSays.round(ctx, step.key, mode: step.mode) { made.append(one) }
        }
        return made
    }
}

// MARK: - The round

struct LangFrogSaysRound: LangRound {
    let key: String
    let mode: LangFrogSaysMode
    let motion: LangFrogSaysMotion
    /// The linked word's key, or nil.
    let word: String?
    /// The key of the word "please" in a tricky-mode round, else nil.
    let please: String?
    /// The icon spec shown when the animal shows the action.
    let picture: String
    /// What is said aloud: the command, with "please" after it in a "please" round.
    let spoken: String
    let english: String
    var revealAfter: TimeInterval = LangFrogSays.revealAfter

    var skill: LangSkill { .l }
    var replayText: String? { spoken }
    var peekText: String? { english }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangFrogSaysRoundView(round: self, api: api))
    }
}

/// The buttons a round can show.
enum LangFrogSaysChoice: String, Equatable, Identifiable {
    case did, still, yes, again, nowDid, moved, next

    var id: String { rawValue }

    var title: String {
        switch self {
        case .did: return "I did it!"
        case .still: return "I stayed still"
        case .yes: return "Yes!"
        case .again: return "Show me again"
        case .nowDid: return "Now I did it!"
        case .moved: return "I moved"
        case .next: return "Next"
        }
    }
}

/// What one round is doing. It has no screen of its own, so the tests drive it directly.
final class LangFrogSaysState: ObservableObject {
    let round: LangFrogSaysRound
    let api: LangRoundAPI

    /// The picture is on screen.
    @Published private(set) var revealed = false
    /// The animal stays still (a trick round's answer).
    @Published private(set) var still = false
    /// Goes up each time the animal shows the action, so the movement starts again.
    @Published private(set) var moves = 0
    /// The kind words under the picture; empty at first.
    @Published private(set) var question = ""
    @Published private(set) var buttons: [LangFrogSaysChoice] = [.did]

    /// "Show me again" was used, or the child stayed still when the frog said please: saved as "helped".
    private(set) var helped = false
    private var token = 0
    private var gone = false

    init(round: LangFrogSaysRound, api: LangRoundAPI) {
        self.round = round
        self.api = api
        self.revealed = round.mode == .show
        self.buttons = round.please != nil && round.mode != .show ? [.did, .still] : [.did]
    }

    private var ctx: LangPlusContext { api.ctx }

    /// Starts the quiet wait (call when the frog has finished speaking). After it the animal shows the
    /// answer; nothing is saved and nothing is lost.
    func startWaiting() {
        guard round.mode != .show, !revealed, !gone, api.result == nil else { return }
        token += 1
        let mine = token
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, round.revealAfter)) { [weak self] in
            guard let self = self, self.token == mine else { return }
            self.quiet()
        }
    }

    /// The quiet wait is over.
    func quiet() {
        guard round.mode != .show, !revealed, !gone, api.result == nil else { return }
        token += 1
        if round.mode == .trick {
            still = true
            revealed = true
            question = "The frog did not say please, so the frog stays still. Did you stay still?"
            buttons = [.yes, .moved]
        } else {
            reveal()
        }
    }

    /// The round has left the screen.
    func leave() {
        gone = true
        token += 1
    }

    private func reveal() {
        revealed = true
        moves += 1
        question = "Did you do the same?"
        buttons = [.yes, .again]
    }

    func tap(_ choice: LangFrogSaysChoice) {
        guard !gone, api.result == nil, buttons.contains(choice) else { return }
        token += 1
        switch choice {
        case .did:
            switch round.mode {
            case .show:
                if !api.isRepeat, let word = round.word {
                    ctx.store.record(ctx.code, word, skill: .l, result: .seen)
                }
                api.answer(.seen)
            case .trick:
                still = true
                revealed = true
                helped = true
                question = "The frog did not say please that time, so the frog stays still. Listen for it next time!"
                buttons = [.next]
            case .listen, .please:
                reveal()
            }
        case .still:
            if round.mode == .trick {
                still = true
                revealed = true
                question = "The frog did not say please. You listened carefully!"
                buttons = []
                api.answer(.right)
            } else {
                helped = true
                revealed = true
                moves += 1
                question = "The frog said please! Watch the animal, then you try."
                buttons = [.nowDid, .again]
            }
        case .yes:
            api.answer(helped ? .helped : .right)
        case .again:
            helped = true
            moves += 1
            question = "Watch the animal, then you try."
            buttons = [.nowDid, .again]
            api.say(round.spoken)
        case .nowDid, .moved, .next:
            api.answer(.helped)
        }
    }
}

struct LangFrogSaysRoundView: View {
    let round: LangFrogSaysRound
    @ObservedObject var api: LangRoundAPI
    @StateObject private var state: LangFrogSaysState
    @Environment(\.palette) private var palette

    init(round: LangFrogSaysRound, api: LangRoundAPI) {
        self.round = round
        self.api = api
        _state = StateObject(wrappedValue: LangFrogSaysState(round: round, api: api))
    }

    private var ctx: LangPlusContext { api.ctx }

    /// The sound guide is shown when nothing can be read aloud, and while the command is still young.
    private var showsGuide: Bool {
        !ctx.hasVoice || ctx.store.level(ctx.code, round.key) <= 2
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(round.please != nil ? "Only when the frog says please!" : "Frog says…")
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let entry = ctx.get(round.key) {
                words(entry, font: .largeTitle.bold())
            }
            if round.mode == .please, let pleaseWord = round.please, let entry = ctx.get(pleaseWord) {
                words(entry, font: .title2.bold())
            }
            if ctx.hasVoice {
                Button {
                    api.say(round.spoken)
                } label: {
                    Label("Hear it", systemImage: "speaker.wave.2.fill")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hear what the frog says in \(ctx.languageName)")
            }
            if state.revealed {
                LangFrogSaysMover(motion: round.motion, still: state.still, reduceMotion: ctx.reduceMotion, trigger: state.moves) {
                    ctx.picture(round.picture, size: 150)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(state.still ? "The animal stays still" : "The animal shows it")
                if round.mode == .show, let word = round.word, let entry = ctx.get(word) {
                    words(entry, font: .title3.bold())
                }
            }
            if !state.question.isEmpty {
                Text(state.question)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                ForEach(state.buttons) { choice in
                    Button {
                        state.tap(choice)
                    } label: {
                        Text(choice.title)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(isMain(choice) ? Color.white : Color.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(isMain(choice) ? palette.card : Color.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            // The wait starts when the frog has finished speaking (at once when there is no voice).
            api.say(round.spoken) { state.startWaiting() }
        }
        .onDisappear {
            state.leave()
        }
    }

    private func isMain(_ choice: LangFrogSaysChoice) -> Bool {
        switch choice {
        case .did, .yes, .nowDid, .next: return true
        case .still, .again, .moved: return false
        }
    }

    @ViewBuilder
    private func words(_ entry: LangEntry, font: Font) -> some View {
        VStack(spacing: 4) {
            LanguageTargetText(text: entry.t, pack: ctx.content, font: font, centered: true)
            LanguageRomanised(text: entry.tr, centered: true)
            if showsGuide { LanguageSayGuide(say: entry.say, centered: true) }
        }
    }
}

/// Moves a picture in code: a few hops, a sway or two slow turns. With reduced motion, or when the animal
/// is to stay still, it only fades in. Nothing flashes.
struct LangFrogSaysMover<Content: View>: View {
    var motion: LangFrogSaysMotion
    var still: Bool
    var reduceMotion: Bool
    /// Changes when the movement should start again.
    var trigger: Int
    @ViewBuilder var content: Content

    @State private var lift: CGFloat = 0
    @State private var angle: Double = 0
    @State private var shown = false
    @State private var run = 0

    var body: some View {
        content
            .offset(y: lift)
            .rotationEffect(.degrees(angle))
            .opacity(shown ? 1 : 0.35)
            .onAppear { play() }
            .onChange(of: trigger) { play() }
    }

    private func settle(after seconds: Double, _ mine: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard run == mine else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                lift = 0
                if motion == .sway { angle = 0 }
            }
        }
    }

    private func play() {
        run += 1
        let mine = run
        shown = false
        withAnimation(.easeIn(duration: 0.4)) { shown = true }
        guard !reduceMotion, !still else { return }
        switch motion {
        case .bounce:
            lift = 0
            withAnimation(.easeInOut(duration: 0.3).repeatCount(5, autoreverses: true)) { lift = -20 }
            settle(after: 1.55, mine)
        case .sway:
            angle = -9
            withAnimation(.easeInOut(duration: 0.6).repeatCount(5, autoreverses: true)) { angle = 9 }
            settle(after: 3.05, mine)
        case .spin:
            withAnimation(.easeInOut(duration: 3.2)) { angle += 720 }
        }
    }
}

// MARK: - The feature's screen

struct LangFrogSaysView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    /// Nil on the first card; then whether the child plays sitting down.
    @State private var sitting: Bool?
    @State private var rounds: [any LangRound] = []

    var body: some View {
        if let sitting = sitting, !rounds.isEmpty {
            LangRoundRunner(ctx: ctx, rounds: rounds, title: "Frog Says",
                            again: { LangFrogSays.rounds(ctx, sitting: sitting) },
                            onDone: { ctx.close() })
        } else {
            startCard
        }
    }

    private var startCard: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Frog Says")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let animal = ctx.animalsToday.first {
                    ctx.picture(LangPlusContext.animalKey(animal), size: 140)
                        .accessibilityHidden(true)
                } else {
                    ctx.picture(LangFrogSays.icon, size: 140)
                        .accessibilityHidden(true)
                }
                Text("Find some space and stand up.")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The frog says what to do, and you do it. Sitting down, you play with your hands.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    start(sitting: false)
                } label: {
                    Text("I'm standing up")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
                if !LangFrogSays.commandKeys(ctx, sitting: true).isEmpty {
                    Button {
                        start(sitting: true)
                    } label: {
                        Text("Play sitting down")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.sheet.ignoresSafeArea())
    }

    private func start(sitting wanted: Bool) {
        let made = LangFrogSays.rounds(ctx, sitting: wanted)
        guard !made.isEmpty else { return }
        rounds = made
        sitting = wanted
    }
}
