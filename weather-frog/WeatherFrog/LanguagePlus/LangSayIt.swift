import SwiftUI
import AudioToolbox

// Language Animals "plus", feature 4: Say It (the speaking ladder).
//
// One word or short sentence at a time, in small steps (the lily pads):
//   1 listen   hear it, see the picture and the word
//   2 shadow   hear it slowly and say it along with the animal
//   3 alone    say it alone after a beep
//   4 name     see only the picture and name it (left out for a word with no picture)
// Which steps are shown follows what the device can do right now:
//   a voice, microphone "asr"      listen, shadow, alone, name   the device listens for the word: 0 to 3 stars
//   a voice, microphone "compare"  listen, shadow, alone, name   record, hear the animal, hear me, "Does it sound alike?"
//   a voice, microphone off        listen, shadow, aloud         "Say it out loud!" and "I said it"; nothing is recorded
//   no voice (Belize Kriol)        guide, record                 read the sound guide with a grown-up, record, hear yourself
//   no voice, microphone off       guide, aloud
// The microphone is only ever used through `ctx.speech`, which stays off until a grown-up turns it on.
// This file does no recognising and no recording of its own, and never shows or keeps what the device
// thought it heard. A try is saved only as a number of stars, through `recordSpeak`. Steps that are only
// listened to are saved as "seen". Skipping saves nothing. There is no way to fail.

enum LangSayIt {
    /// Register with `features.append(LangSayIt.feature)`.
    static let feature = LangFeature(
        id: "sayit",
        title: "Say it",
        icon: "wx:star",
        order: 4,
        // Saying comes after understanding: the feature appears once at least one word is a sprout.
        available: { ctx in !LangSayIt.queue(ctx, limit: 1).isEmpty },
        makeView: { ctx in AnyView(LangSayItScreen(ctx: ctx)) },
        makeRound: { ctx, key in
            guard let made = LangSayIt.round(ctx, key) else { return nil }
            return made
        })

    /// Tries on each speaking step. The best one is shown.
    static let maxTries = 3
    /// Words in one sitting.
    static let queueSize = 5
    /// The system's short "start" sound, played before the microphone opens.
    static let beepSound: SystemSoundID = 1113

    static let heardYou = "I heard you!"
    static let grownUpNote = "Grown-ups: the microphone can be turned on in the grown-up area."
    static let microphoneGoneNote = "The microphone is not available just now. A grown-up can check it in the Settings app."

    enum Step: String, Equatable {
        case listen, shadow, alone, name, guide, record, aloud

        /// True for the steps that use the microphone.
        var isSpeaking: Bool { self == .alone || self == .name || self == .record }

        /// For VoiceOver, after "Step 2 of 4:".
        var label: String {
            switch self {
            case .listen: return "listen"
            case .shadow: return "say it along"
            case .alone: return "say it alone"
            case .name: return "name the picture"
            case .guide: return "read the sound guide"
            case .record: return "say it and hear yourself"
            case .aloud: return "say it out loud"
            }
        }
    }

    /// The steps for one item, in order (see the table at the top of this file).
    static func steps(hasVoice: Bool, mode: LangSpeechMode, hasPicture: Bool) -> [Step] {
        if !hasVoice { return [.guide, mode == .off ? .aloud : .record] }
        if mode == .off { return [.listen, .shadow, .aloud] }
        return hasPicture ? [.listen, .shadow, .alone, .name] : [.listen, .shadow, .alone]
    }

    /// What the microphone can do now. "off" when there is no speaking helper or a grown-up has not turned it on.
    static func mode(_ ctx: LangPlusContext) -> LangSpeechMode {
        ctx.speech?.mode() ?? .off
    }

    /// Kind words for a try, by its stars. Never a mark, never "wrong".
    static func feedback(stars: Int) -> String {
        switch stars {
        case 3...: return "The animal understood you!"
        case 2: return "So close. Listen once more."
        case 1: return "I heard you! Let's listen again."
        default: return "I didn't catch that. Try a bit louder?"
        }
    }

    /// The items to practise saying: words, animals and weather sentences that are a sprout or more
    /// (box 2 and up). Those ready for review come first (longest waiting first), then the best known.
    static func queue(_ ctx: LangPlusContext, limit: Int = LangSayIt.queueSize) -> [String] {
        var all: [String] = []
        var boxes: [String: Int] = [:]
        for key in ctx.keys("w") + ctx.keys("a") + ctx.keys("m") {
            guard let entry = ctx.get(key), !entry.t.isEmpty else { continue }
            let box = ctx.store.item(ctx.code, key).b
            guard box >= 2 else { continue }
            boxes[key] = box
            all.append(key)
        }
        let ready = ctx.store.due(ctx.code, keys: all)
        let first = Set(ready)
        var rest: [(key: String, box: Int, order: Int)] = []
        for (order, key) in all.enumerated() where !first.contains(key) {
            rest.append((key: key, box: boxes[key] ?? 0, order: order))
        }
        rest.sort { a, b in
            if a.box != b.box { return a.box > b.box }
            return a.order < b.order
        }
        let keys = ready + rest.map { $0.key }
        return Array(keys.prefix(max(0, limit)))
    }

    /// The ladder for one item, as one round for the runner. Nil for an unknown key.
    static func round(_ ctx: LangPlusContext, _ key: String) -> LangSayItRound? {
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        return LangSayItRound(key: key)
    }

    /// One sitting: a round for each item in the queue.
    static func rounds(_ ctx: LangPlusContext) -> [any LangRound] {
        var list: [any LangRound] = []
        for key in queue(ctx) {
            if let made = LangSayIt.round(ctx, key) { list.append(made) }
        }
        return list
    }
}

// MARK: - The ladder for one item

/// Where the child is on the ladder for one item, and what gets saved. The screen only draws this.
final class LangSayItModel: ObservableObject {
    enum Phase: Equatable {
        case ready
        case listening
        /// A try has come back; `lastStars` and `best` are set.
        case heard
    }

    let ctx: LangPlusContext
    let key: String
    let hasVoice: Bool
    /// Under the round runner the first step's "seen" is left to the runner, which saves one "seen"
    /// itself when the round ends.
    let defersFirstSeen: Bool
    /// Called once, when the last step is left.
    var onFinished: () -> Void = {}

    @Published private(set) var steps: [LangSayIt.Step]
    @Published private(set) var index = 0
    @Published private(set) var phase: Phase = .ready
    /// Tries made on this step.
    @Published private(set) var tries = 0
    /// The best stars on this step; -1 before the first try.
    @Published private(set) var best = -1
    /// The stars of the latest try; -1 before the first try.
    @Published private(set) var lastStars = -1
    @Published private(set) var lastMode: LangSpeechMode = .off
    /// The microphone was refused or is missing: the ladder carries on without it.
    @Published private(set) var microphoneRefused = false
    @Published private(set) var finished = false

    private let listen: (String) async -> LangSpeechAttempt
    private var turn = 0

    /// - Parameters:
    ///   - hasVoice: nil means "ask the context".
    ///   - mode: nil means "ask the speaking helper now".
    ///   - listen: one try at the item; nil means the context's speaking helper. Tests pass their own.
    init(ctx: LangPlusContext, key: String, hasVoice: Bool? = nil, mode: LangSpeechMode? = nil,
         defersFirstSeen: Bool = false, listen: ((String) async -> LangSpeechAttempt)? = nil) {
        let voice = hasVoice ?? ctx.hasVoice
        self.ctx = ctx
        self.key = key
        self.hasVoice = voice
        self.defersFirstSeen = defersFirstSeen
        self.steps = LangSayIt.steps(hasVoice: voice, mode: mode ?? LangSayIt.mode(ctx),
                                     hasPicture: ctx.get(key)?.hasPicture ?? false)
        if let listen = listen {
            self.listen = listen
        } else if let speech = ctx.speech {
            self.listen = { text in await speech.attempt(text) }
        } else {
            self.listen = { _ in LangSpeechAttempt(mode: .off, stars: 0, heard: "") }
        }
    }

    /// The step in front; nil when the ladder is finished.
    var step: LangSayIt.Step? {
        index < steps.count ? steps[index] : nil
    }

    var triesLeft: Bool { tries < LangSayIt.maxTries }

    /// A try may start now.
    var canTry: Bool {
        guard let step = step, step.isSpeaking, !finished else { return false }
        return phase != .listening && triesLeft
    }

    /// Record-and-listen: the child heard themselves and decides ("Does it sound alike?").
    var selfJudging: Bool {
        phase == .heard && lastMode != .asr && lastStars >= 1
    }

    var showsMicrophone: Bool {
        guard let step = step, step.isSpeaking, !finished else { return false }
        if phase == .listening { return true }
        if !triesLeft { return false }
        if phase == .heard {
            return lastMode == .asr ? best < 3 : lastStars < 1
        }
        return true
    }

    /// Stars are shown only when the device listened for the word.
    var showsStars: Bool {
        phase == .heard && lastMode == .asr
    }

    var showsNext: Bool {
        guard phase == .heard else { return false }
        return lastMode == .asr || (lastStars < 1 && !triesLeft)
    }

    var showsSkip: Bool {
        guard let step = step, !finished else { return false }
        if !step.isSpeaking { return step == .shadow || step == .aloud }
        if phase == .ready { return true }
        return phase == .heard && lastMode != .asr && lastStars < 1 && triesLeft
    }

    /// Kind words about the latest try; nil before it.
    var feedback: String? {
        guard phase == .heard else { return nil }
        if lastMode == .asr { return LangSayIt.feedback(stars: lastStars) }
        return lastStars >= 1 ? LangSayIt.heardYou : LangSayIt.feedback(stars: 0)
    }

    /// "Next" on a listening step and "I said it": saved as "seen", then on to the next lily pad.
    /// On a speaking step it only moves on (the tries have saved themselves).
    func next() {
        guard let step = step, !finished else { return }
        if !step.isSpeaking && !(defersFirstSeen && index == 0) {
            ctx.store.record(ctx.code, key, skill: .s, result: .seen)
        }
        advance()
    }

    /// "Skip": on to the next lily pad. Nothing is saved.
    func skip() {
        guard !finished else { return }
        advance()
    }

    private func advance() {
        turn += 1
        ctx.stopSaying()
        tries = 0
        best = -1
        lastStars = -1
        lastMode = .off
        phase = .ready
        index += 1
        if index >= steps.count {
            finished = true
            onFinished()
        }
    }

    /// One try with the microphone. The stars go to the store; what the device thought it heard is dropped here.
    @MainActor
    func tryNow() async {
        guard canTry else { return }
        let mine = turn
        phase = .listening
        ctx.stopSaying()
        let result = await listen(key)
        guard mine == turn, !finished else { return }
        if result.mode == .off {
            // Refused or missing: no try was made and nothing is saved.
            withoutMicrophone()
            return
        }
        tries += 1
        var stars = min(3, max(0, result.stars))
        if result.mode != .asr { stars = min(1, stars) } // without recognition nothing above "I heard you"
        ctx.store.recordSpeak(ctx.code, key, stars: stars)
        best = max(best, stars)
        lastStars = stars
        lastMode = result.mode
        phase = .heard
        if hasVoice && result.mode == .asr {
            if stars == 2 {
                ctx.say(key, slow: true)
            } else if stars == 1 {
                ctx.say(key, slow: false)
            }
        }
    }

    private func withoutMicrophone() {
        microphoneRefused = true
        steps = Array(steps.prefix(index)) + [.aloud]
        tries = 0
        best = -1
        lastStars = -1
        lastMode = .off
        phase = .ready
    }
}

struct LangSayItRound: LangRound {
    let key: String
    var skill: LangSkill { .s }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangSayItRoundView(api: api))
    }
}

// MARK: - The screen for one item

struct LangSayItRoundView: View {
    @ObservedObject var api: LangRoundAPI
    @StateObject private var model: LangSayItModel
    @Environment(\.palette) private var palette

    init(api: LangRoundAPI) {
        self.api = api
        _model = StateObject(wrappedValue: LangSayItModel(ctx: api.ctx, key: api.key, defersFirstSeen: true))
    }

    private var ctx: LangPlusContext { api.ctx }
    private var key: String { api.key }

    var body: some View {
        VStack(spacing: 16) {
            pads
            if let step = model.step {
                stepView(step)
            }
        }
        .onAppear {
            let api = self.api
            // The runner saves one "seen" for the round and moves on.
            model.onFinished = { api.answer(.seen) }
            enter()
        }
        .onChange(of: model.index) { enter() }
    }

    /// What is said when a step opens.
    private func enter() {
        guard let step = model.step else { return }
        let ctx = self.ctx
        let key = self.key
        let model = self.model
        let index = model.index
        switch step {
        case .listen:
            ctx.say(key, slow: false)
        case .shadow:
            if let lead = ctx.plus?.prompt("slowly"), !lead.t.isEmpty {
                ctx.say(lead.t, slow: false) {
                    // Only if the child is still on this step.
                    if model.index == index && !model.finished { ctx.say(key, slow: true) }
                }
            } else {
                ctx.say(key, slow: true)
            }
        case .alone, .name, .guide, .record, .aloud:
            break
        }
    }

    // MARK: Lily pads

    /// One lily pad for each step. They always run from left to right, in every language.
    private var pads: some View {
        HStack(spacing: 10) {
            ForEach(Array(model.steps.enumerated()), id: \.offset) { position, _ in
                let isNow = position == model.index
                ZStack {
                    Ellipse()
                        .fill(Color(hex: 0x2E7D32).opacity(position <= model.index ? 1 : 0.55))
                    Ellipse()
                        .stroke(Color.white, lineWidth: isNow ? 3 : 0)
                    if position < model.index {
                        Image(systemName: "checkmark")
                            .font(.caption.bold())
                    } else {
                        Text("\(position + 1)")
                            .font(.subheadline.bold())
                    }
                }
                .frame(width: isNow ? 54 : 42, height: isNow ? 40 : 30)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(min(model.index + 1, model.steps.count)) of \(model.steps.count): \(model.step?.label ?? "")")
    }

    // MARK: Steps

    @ViewBuilder
    private func stepView(_ step: LangSayIt.Step) -> some View {
        switch step {
        case .listen:
            VStack(spacing: 14) {
                ask("Listen.")
                cue("listen")
                ctx.picture(key, size: 150)
                wordView(guide: true)
                hearButton(slow: false)
                plainButton("Next", symbol: "arrow.right", filled: true) { model.next() }
            }
        case .shadow:
            VStack(spacing: 14) {
                ask("Now slowly. Say it along with the animal!")
                cue("slowly")
                if let animal = ctx.animalsToday.first {
                    ctx.picture(LangPlusContext.animalKey(animal), size: 72)
                        .accessibilityHidden(true)
                }
                wordView(guide: true)
                hearButton(slow: true)
                plainButton("Next", symbol: "arrow.right", filled: true) { model.next() }
                skipButton
            }
        case .guide:
            VStack(spacing: 14) {
                ask("Read the sound guide with a grown-up.")
                ctx.picture(key, size: 150)
                wordView(guide: false)
                bigGuide
                plainButton("Next", symbol: "arrow.right", filled: true) { model.next() }
            }
        case .aloud:
            VStack(spacing: 14) {
                ask("Say it out loud!")
                cue("yourTurn")
                ctx.picture(key, size: 130)
                wordView(guide: true)
                if model.hasVoice { hearButton(slow: false) }
                plainButton("I said it", symbol: "checkmark", filled: true) { model.next() }
                skipButton
                Text(model.microphoneRefused ? LangSayIt.microphoneGoneNote : LangSayIt.grownUpNote)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .alone, .name, .record:
            speakingStep(step)
        }
    }

    @ViewBuilder
    private func speakingStep(_ step: LangSayIt.Step) -> some View {
        VStack(spacing: 14) {
            ask(step == .name ? "What is it? Say its name after the beep."
                : (step == .record ? "Now you say it. Tap the microphone and wait for the beep."
                   : "Your turn! Say it alone after the beep."))
            cue("yourTurn")
            ctx.picture(key, size: 150)
            // Step 4 shows only the picture until the first try.
            if step != .name || model.tries > 0 {
                wordView(guide: !model.hasVoice || step == .record)
            }
            if model.showsMicrophone { microphoneButton }
            if model.showsStars { starsView }
            if let words = model.feedback {
                Text(words)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.phase == .heard { afterTry }
            if model.showsSkip { skipButton }
        }
    }

    /// What follows a try: hear the animal, hear me, and the way on.
    @ViewBuilder
    private var afterTry: some View {
        if model.showsStars && model.best >= 3, let animal = ctx.animalsToday.first {
            LangHopper(reduceMotion: ctx.reduceMotion) {
                ctx.picture(LangPlusContext.animalKey(animal), size: 64)
            }
        }
        if model.lastStars >= 1 || (model.hasVoice && model.lastMode == .asr) {
            HStack(spacing: 12) {
                if model.hasVoice {
                    plainButton("Hear the animal", symbol: "speaker.wave.2.fill", filled: false) {
                        ctx.say(key, slow: false)
                    }
                }
                if model.lastStars >= 1 {
                    plainButton("Hear me", symbol: "person.wave.2.fill", filled: false) { playMine() }
                }
            }
        }
        if model.selfJudging {
            if model.hasVoice {
                Text("Does it sound alike?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                plainButton(model.hasVoice ? "Yes" : "Next", symbol: nil, filled: true) { model.next() }
                if model.triesLeft {
                    plainButton("One more try", symbol: "mic.fill", filled: false) { microphoneTapped() }
                }
            }
        } else if model.showsNext {
            plainButton("Next", symbol: "arrow.right", filled: true) { model.next() }
        }
    }

    // MARK: Pieces

    private func ask(_ words: String) -> some View {
        Text(words)
            .font(.title3.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// A short line in the language from the plus file ("Your turn!"), when the language has one.
    @ViewBuilder
    private func cue(_ name: String) -> some View {
        if let line = ctx.plus?.prompt(name), !line.t.isEmpty {
            LanguageTargetText(text: line.t, pack: ctx.content, font: .headline, centered: true)
        }
    }

    @ViewBuilder
    private func wordView(guide: Bool) -> some View {
        if let entry = ctx.get(key) {
            VStack(spacing: 4) {
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                if guide { LanguageSayGuide(say: entry.say, centered: true) }
            }
        }
    }

    /// The sound guide in large letters, for a grown-up to read aloud where there is no voice.
    @ViewBuilder
    private var bigGuide: some View {
        if let entry = ctx.get(key), !entry.say.isEmpty {
            Text(entry.say)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Sound guide: \(entry.say)")
        }
    }

    private func hearButton(slow: Bool) -> some View {
        plainButton(slow ? "Hear it slowly" : "Hear it", symbol: slow ? "tortoise.fill" : "speaker.wave.2.fill", filled: false) {
            ctx.say(key, slow: slow)
        }
    }

    private var skipButton: some View {
        Button {
            model.skip()
        } label: {
            Text("Skip")
                .font(.headline)
                .underline()
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Skip this step")
    }

    private func plainButton(_ title: String, symbol: String?, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol = symbol {
                    Image(systemName: symbol)
                }
                Text(title)
            }
            .font(.headline)
            .padding(.horizontal, 18)
            .frame(minHeight: 52)
            .background(filled ? Color.white : Color.white.opacity(0.18), in: Capsule())
            .foregroundStyle(filled ? palette.card : Color.white)
        }
        .buttonStyle(.plain)
    }

    private var starsView: some View {
        let best = max(0, model.best)
        return HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { position in
                // A full star and an outline are different shapes, not only different colours.
                Image(systemName: position < best ? "star.fill" : "star")
                    .font(.title)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(best == 1 ? "1 star" : "\(best) stars")
    }

    /// The big microphone. While it listens a ring follows the loudness and the words say "Listening".
    private var microphoneButton: some View {
        let listening = model.phase == .listening
        return Button {
            microphoneTapped()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 40))
                Text(listening ? "Listening" : (model.tries > 0 ? "Try again" : "Tap to talk"))
                    .font(.subheadline.bold())
                    .multilineTextAlignment(.center)
            }
            .frame(width: 132, height: 132)
            .background(listening ? Color.white : Color.white.opacity(0.18), in: Circle())
            .foregroundStyle(listening ? palette.card : Color.white)
            .overlay {
                if listening {
                    if let coach = ctx.speech?.coach {
                        LangSayItRing(coach: coach, reduceMotion: ctx.reduceMotion)
                    } else {
                        Circle()
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 4, dash: [8, 6]))
                            .padding(-10)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(listening ? "Listening. Tap to stop." : (model.tries > 0 ? "Try again" : "Tap, wait for the beep, then say it"))
    }

    private func microphoneTapped() {
        if model.phase == .listening {
            // A second tap ends the listening early.
            if let speech = ctx.speech {
                Task { @MainActor in speech.stopListening() }
            }
            return
        }
        guard model.canTry else { return }
        let model = self.model
        AudioServicesPlaySystemSound(LangSayIt.beepSound)
        Task { @MainActor in
            // The beep ends before the microphone opens.
            try? await Task.sleep(nanoseconds: 350_000_000)
            await model.tryNow()
        }
    }

    private func playMine() {
        ctx.stopSaying()
        if let speech = ctx.speech {
            Task { @MainActor in speech.playback() }
        }
    }
}

/// The ring round the microphone while it listens: it grows with the loudness (or stays still when
/// motion is reduced). The word "Listening" on the button says the same thing.
struct LangSayItRing: View {
    @ObservedObject var coach: SpeechCoach
    var reduceMotion: Bool

    var body: some View {
        let level = min(1, max(0, coach.inputLevel))
        Circle()
            .stroke(Color.white, style: StrokeStyle(lineWidth: 4, dash: [8, 6]))
            .padding(-10)
            .scaleEffect(reduceMotion ? 1 : 1 + 0.2 * level)
            .opacity(0.55 + 0.45 * level)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)
            .accessibilityHidden(true)
    }
}

// MARK: - The feature's screen

/// One sitting of Say It: up to five items, each with its ladder, shown by the shared round runner.
struct LangSayItScreen: View {
    @ObservedObject var ctx: LangPlusContext
    @State private var rounds: [any LangRound]

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        _rounds = State(initialValue: LangSayIt.rounds(ctx))
    }

    var body: some View {
        if rounds.isEmpty {
            VStack(spacing: 16) {
                Text("Say it")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Say It opens when some of your words have grown into sprouts. Play the listening games first!")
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
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(24)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            LangRoundRunner(ctx: ctx, rounds: rounds, title: "Say it",
                            again: { LangSayIt.rounds(ctx) },
                            onDone: { ctx.close() })
        }
    }
}
