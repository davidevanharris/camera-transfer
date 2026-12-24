import SwiftUI

// Language Animals "plus", feature 10: Weather Reporter.
//
// The child is the weather reporter for today's real weather, with today's animal:
//   studio    the animal behind a desk (drawn here in code), with today's weather sign
//   weather   choose the weather card for today among three pictures
//   second    choose what the animal is wearing (or, when it wears nothing today, what it does)
//   script    the report: hello, the weather sentence, the animal sentence, goodbye. Hear it.
//   air       say it line by line: hear the line, then say it
//   done      "Play my report" where there are takes, then Again or Done
// What is saved: the weather card as "right" or "helped" on "m:<mood>" (reading); the clothes card the
// same way on its word; an action card as "seen"; each spoken line as stars through `recordSpeak` on the
// line's main item, or "seen" when the child says it out loud with the microphone off. Nothing else.
//
// The microphone is used only through the foundation's speaking helper (`LangSpeech`), which stays off
// until a grown-up turns it on. A take lives in memory only, is never saved or shared, and is let go
// when the feature closes or is played again. There is no export button and no link out.

enum LangReporter {
    /// Register with `features.append(LangReporter.feature)`.
    static let feature = LangFeature(
        id: "reporter",
        title: "Weather reporter",
        icon: "wx:cloud",
        order: 10,
        // Needs today's weather sentence in the language; everything else is optional and the report gets shorter.
        available: { ctx in LangReporter.plan(ctx).mood != nil },
        makeView: { ctx in AnyView(LangReporterScreen(ctx: ctx)) })

    /// Tries on each line.
    static let maxTries = 3
    static let heardYou = "I heard you!"
    static let grownUpNote = "Grown-ups: the microphone can be turned on in the grown-up area."
    static let microphoneGoneNote = "The microphone is not available just now. A grown-up can check it in the Settings app."
    static let endTitle = "That was the weather. Thank you for your report!"

    /// Weather that can be true on the same day: never offered beside each other as "the other choice".
    static let alike: [[String]] = [["sunny", "hot"], ["snowy", "cold"], ["rainy", "stormy"], ["cloudy", "foggy"]]
    /// What an animal wears in each resting picture (cell), as a word id in the language file.
    static let wearWords: [Int: String] = [6: "sunhat", 7: "leafumbrella", 8: "scarf", 9: "nightcap"]
    /// How an animal travels (animals.json), as a word id in the language file.
    static let moveWords: [String: String] = ["hop": "hops", "climb": "climbs", "walk": "walks", "run": "runs",
                                              "fly": "flies", "slither": "slithers"]

    struct Second: Equatable {
        enum Kind: String, Equatable {
            case wears, does
        }
        var kind: Kind
        /// The clothes or action word ("w:scarf").
        var key: String
    }

    /// What today's report is about.
    struct Plan: Equatable {
        /// "m:<mood>", or nil when the language has no sentence for today's weather.
        var mood: String?
        /// "a:<id>" of today's first animal that the language names, or nil.
        var animal: String?
        /// The picture cell the animal is shown in (0 unless it wears something today).
        var cell: Int
        /// What the animal wears today or, when it wears nothing, how it moves. Nil when the language has neither.
        var second: Second?
        var hello: String?
        var bye: String?
    }

    /// One line of the script. `key` is the line's main item: what a spoken line is saved on.
    struct Line: Equatable, Identifiable {
        /// "hello", "weather", "wears", "does" or "bye".
        var id: String
        var key: String
        var t: String
        var en: String
        var tr: String
        /// A sound guide a grown-up can read aloud; empty when the language file has none.
        var say: String
    }

    /// How an animal travels, from the app's own list.
    static func appMove(_ animalID: String) -> String? {
        AnimalLibrary.animal(id: animalID)?.move
    }

    /// The picture cell today's animals rest in (0 when they wear nothing): the app's own outfit rule.
    static func restingCell(mood: String) -> Int {
        FrogMood(rawValue: mood)?.restingCell ?? 0
    }

    static func mode(_ ctx: LangPlusContext) -> LangSpeechMode {
        ctx.speech?.mode() ?? .off
    }

    /// Kind words for a try. Stars are only spoken of when the device listened for the words.
    static func feedback(stars: Int, mode: LangSpeechMode) -> String {
        if mode == .asr {
            switch stars {
            case 3...: return "The animal understood you!"
            case 2: return "So close. Listen once more."
            case 1: return "I heard you! Let's listen again."
            default: return "I didn't catch that. Try a bit louder?"
            }
        }
        return stars >= 1 ? heardYou : "I didn't catch that. Try a bit louder?"
    }

    static func plan(_ ctx: LangPlusContext, move: (String) -> String? = LangReporter.appMove) -> Plan {
        func has(_ key: String?) -> Bool {
            guard let key = key, let entry = ctx.get(key) else { return false }
            return !entry.t.isEmpty
        }
        let moodKey = LangPlusContext.moodKey(ctx.weather.mood)
        let animalID = ctx.animalsToday.first { has(LangPlusContext.animalKey($0)) }
        let animal = animalID.map { LangPlusContext.animalKey($0) }
        var second: Second?
        var cell = 0
        if let id = animalID, let animal = animal {
            let resting = restingCell(mood: ctx.weather.mood)
            let outfit = wearWords[resting].map { LangPlusContext.wordKey($0) }
            let action = move(id).flatMap { moveWords[$0] }.map { LangPlusContext.wordKey($0) }
            let noAction = ctx.plus?.noAction ?? []
            if let outfit = outfit, has(outfit), LangPicker.fill(ctx, "wears", animal: animal, clothes: outfit) != nil {
                second = Second(kind: .wears, key: outfit)
                cell = resting
            } else if let action = action, has(action), !noAction.contains(id),
                      LangPicker.fill(ctx, "does", animal: animal, action: action) != nil {
                second = Second(kind: .does, key: action)
            }
        }
        let hellos = ["w:hi", "w:goodmorning"]
        let byes = ctx.weather.isDay ? ["w:bye", "w:seeyou", "w:goodnight"] : ["w:goodnight", "w:bye", "w:seeyou"]
        return Plan(mood: has(moodKey) ? moodKey : nil, animal: animal, cell: cell, second: second,
                    hello: hellos.first { has($0) }, bye: byes.first { has($0) })
    }

    /// Up to three weather keys, mixed up, today's among them. Empty when there is nothing else to choose from.
    static func weatherCards<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ moodKey: String,
                                                       using generator: inout G) -> [String] {
        guard let target = ctx.get(moodKey), !target.icon.isEmpty else { return [] }
        let id = LangPlusContext.itemID(of: moodKey)
        var near: Set<String> = []
        for pair in alike where pair.contains(id) { near.formUnion(pair) }
        var icons: Set<String> = [target.icon]
        var others: [String] = []
        let pool = ctx.keys("m").filter { $0 != moodKey && !near.contains(LangPlusContext.itemID(of: $0)) }
        for key in pool.shuffled(using: &generator) {
            guard let entry = ctx.get(key), !entry.t.isEmpty, !entry.icon.isEmpty,
                  !icons.contains(entry.icon), entry.t != target.t else { continue }
            icons.insert(entry.icon)
            others.append(key)
            if others.count >= 2 { break }
        }
        if others.isEmpty { return [] }
        return ([moodKey] + others).shuffled(using: &generator)
    }

    /// Up to three word keys of the same group (clothes or actions), mixed up, the right one among them.
    static func secondCards<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ second: Second, cell: Int,
                                                      using generator: inout G) -> [String] {
        guard let target = ctx.get(second.key) else { return [] }
        var texts: Set<String> = [target.t.lowercased()]
        var icons: Set<String> = target.icon.isEmpty ? [] : [target.icon]
        var others: [String] = []
        let pool = ctx.keys("w", group: target.group).filter { $0 != second.key }
        for key in pool.shuffled(using: &generator) {
            guard let entry = ctx.get(key), !entry.t.isEmpty else { continue }
            let text = entry.t.lowercased()
            if texts.contains(text) { continue }
            if !entry.icon.isEmpty && icons.contains(entry.icon) { continue }
            // Another word drawn with the same clothes on would be a second right answer.
            if second.kind == .wears && cell > 0 && entry.icon.hasSuffix(":\(cell)") { continue }
            if second.kind == .does && entry.icon.isEmpty { continue }
            texts.insert(text)
            if !entry.icon.isEmpty { icons.insert(entry.icon) }
            others.append(key)
            if others.count >= 2 { break }
        }
        if others.isEmpty { return [] }
        return ([second.key] + others).shuffled(using: &generator)
    }

    /// The script, two to four lines in order: hello, the weather, the animal, goodbye.
    static func lines(_ ctx: LangPlusContext, _ plan: Plan) -> [Line] {
        var result: [Line] = []
        func word(_ id: String, _ key: String?) {
            guard let key = key, let entry = ctx.get(key), !entry.t.isEmpty else { return }
            result.append(Line(id: id, key: key, t: LangPicker.capitalised(entry.t), en: LangPicker.capitalised(entry.en),
                               tr: LangPicker.capitalised(entry.tr), say: entry.say))
        }
        word("hello", plan.hello)
        if let mood = plan.mood, let entry = ctx.get(mood) {
            result.append(Line(id: "weather", key: mood, t: entry.t, en: entry.en, tr: entry.tr, say: entry.say))
        }
        if let second = plan.second, let animal = plan.animal {
            let wears = second.kind == .wears
            let filled = wears
                ? LangPicker.fill(ctx, "wears", animal: animal, clothes: second.key)
                : LangPicker.fill(ctx, "does", animal: animal, action: second.key)
            if let filled = filled {
                var romanised = ""
                if let pattern = ctx.phrase(second.kind.rawValue), !pattern.tr.isEmpty {
                    let slots: [String: String] = wears ? ["animal": animal, "clothes": second.key]
                                                        : ["animal": animal, "action": second.key]
                    let made = LangPicker.fill(t: pattern.tr, en: "", slots: slots) { key in
                        guard var entry = ctx.get(key) else { return nil }
                        if !entry.tr.isEmpty { entry.t = entry.tr }
                        return entry
                    }
                    romanised = made?.t ?? ""
                }
                let guides = [ctx.get(animal)?.say ?? "", ctx.get(second.key)?.say ?? ""].filter { !$0.isEmpty }
                result.append(Line(id: second.kind.rawValue, key: second.key, t: filled.t, en: filled.en,
                                   tr: romanised, say: guides.joined(separator: " · ")))
            }
        }
        word("bye", plan.bye)
        return result
    }
}

// MARK: - Takes

/// One spoken line, kept in memory until the report is closed or played again.
struct LangReporterTake {
    /// Plays the take and comes back when it has ended.
    var play: @MainActor () async -> Void
    /// Lets the take go.
    var release: @MainActor () -> Void
}

/// One try at a line: the line's place in the script and its words. Tests pass their own.
typealias LangReporterListen = (Int, String) async -> (attempt: LangSpeechAttempt, take: LangReporterTake?)

/// The real microphone for the reporter: one speaking helper for each line, so each line's recording
/// stays in memory (a helper keeps only its latest recording) until the report is closed.
final class LangReporterStudio {
    private let ctx: LangPlusContext
    private var helpers: [Int: LangSpeech] = [:]

    init(ctx: LangPlusContext) {
        self.ctx = ctx
    }

    @MainActor
    private func helper(_ line: Int) -> LangSpeech? {
        // No speaking helper in the context means no microphone at all.
        guard ctx.speech != nil else { return nil }
        if let made = helpers[line] { return made }
        let made = LangSpeech(code: ctx.code, voices: LangPlusContext.voiceCodes(for: ctx.content), store: ctx.store)
        let ctx = self.ctx
        made.beforeListening = { [weak ctx] in ctx?.stopSaying() }
        helpers[line] = made
        return made
    }

    @MainActor
    func listen(_ line: Int, _ text: String) async -> (attempt: LangSpeechAttempt, take: LangReporterTake?) {
        guard let speech = helper(line) else {
            return (attempt: LangSpeechAttempt(mode: .off, stars: 0, heard: ""), take: nil)
        }
        let attempt = await speech.attempt(text)
        guard attempt.mode != .off, speech.coach.attempt?.hasRecording == true else { return (attempt: attempt, take: nil) }
        let take = LangReporterTake(
            play: { await LangReporterStudio.play(speech) },
            release: { speech.endRound() })
        return (attempt: attempt, take: take)
    }

    /// Plays a helper's recording and waits for it to end (never longer than twelve seconds).
    @MainActor
    static func play(_ speech: LangSpeech) async {
        guard speech.playback() else { return }
        var waited = 0
        while speech.coach.isPlayingBack && waited < 120 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
    }

    @MainActor
    func stopListening() {
        for speech in helpers.values { speech.stopListening() }
    }

    /// Stops the microphone and every sound, and drops every recording.
    @MainActor
    func closeAll() {
        for speech in helpers.values { speech.stopEverything() }
        helpers = [:]
    }
}

// MARK: - The report

/// Where the child is in the report, and what gets saved. The screen only draws this.
final class LangReporterModel: ObservableObject {
    enum Step: String, Equatable {
        case studio, weather, second, script, air, done
    }

    let ctx: LangPlusContext
    let hasVoice: Bool

    @Published private(set) var step: Step = .studio
    @Published private(set) var plan: LangReporter.Plan
    /// The cards on the weather step or the clothes/action step.
    @Published private(set) var cards: [String] = []
    /// The card tapped by mistake, if any (it fades; the right one is marked).
    @Published private(set) var missedCard: String?
    @Published private(set) var answered = false
    @Published private(set) var peeked = false
    /// Kind words after a card, in the language.
    @Published private(set) var praise: LangPlusLine?
    @Published private(set) var lines: [LangReporter.Line] = []
    @Published private(set) var lineIndex = 0
    @Published private(set) var mode: LangSpeechMode
    @Published private(set) var listening = false
    /// Tries made on this line.
    @Published private(set) var tries = 0
    /// The best stars on this line; -1 before the first try.
    @Published private(set) var best = -1
    @Published private(set) var lastStars = -1
    @Published private(set) var lastMode: LangSpeechMode = .off
    /// The microphone was refused or is missing: the report carries on out loud.
    @Published private(set) var microphoneRefused = false
    /// The lines that have a take, in order.
    @Published private(set) var takeLines: [Int] = []
    /// The line being played from the child's takes, if any.
    @Published private(set) var playingLine: Int?
    /// The line the model voice is reading on the script step, if any.
    @Published private(set) var hearingLine: Int?

    private var takes: [Int: LangReporterTake] = [:]
    private let listen: LangReporterListen
    private let studio: LangReporterStudio?
    private let move: (String) -> String?
    private let fixedMode: LangSpeechMode?
    private var generator: LangRandom
    private var turn = 0
    private var started = Date()
    private var closed = false

    /// - Parameters:
    ///   - hasVoice: nil means "ask the context".
    ///   - mode: nil means "ask the speaking helper now".
    ///   - seed: for the order of the cards; nil means a new order every time.
    ///   - move: how an animal travels ("hop"); nil means the app's own list.
    ///   - listen: one try at a line; nil means the real microphone. Tests pass their own.
    init(ctx: LangPlusContext, hasVoice: Bool? = nil, mode: LangSpeechMode? = nil, seed: UInt64? = nil,
         move: ((String) -> String?)? = nil, listen: LangReporterListen? = nil) {
        self.ctx = ctx
        self.hasVoice = hasVoice ?? ctx.hasVoice
        self.fixedMode = mode
        self.mode = mode ?? LangReporter.mode(ctx)
        let mover = move ?? LangReporter.appMove
        self.move = mover
        self.generator = LangRandom(seed: seed ?? UInt64.random(in: UInt64.min...UInt64.max))
        self.plan = LangReporter.plan(ctx, move: mover)
        if let listen = listen {
            self.listen = listen
            self.studio = nil
        } else {
            let studio = LangReporterStudio(ctx: ctx)
            self.studio = studio
            self.listen = { line, text in await studio.listen(line, text) }
        }
    }

    // MARK: What the screen asks

    /// The card that is right on this step.
    var rightCard: String? {
        switch step {
        case .weather: return plan.mood
        case .second: return plan.second?.key
        default: return nil
        }
    }

    /// The line on air; nil off the air.
    var line: LangReporter.Line? {
        guard step == .air, lineIndex < lines.count else { return nil }
        return lines[lineIndex]
    }

    var usesMicrophone: Bool { mode != .off }
    var triesLeft: Bool { tries < LangReporter.maxTries }
    var takesHeld: Int { takes.count }

    /// The microphone button shows until the tries are used up or the device understood the line.
    var showsMicrophone: Bool {
        guard step == .air, usesMicrophone else { return false }
        return listening || (triesLeft && best < 3)
    }

    /// Kind words about the latest try; nil before it.
    var feedback: String? {
        guard step == .air, tries > 0, !listening else { return nil }
        return LangReporter.feedback(stars: lastStars, mode: lastMode)
    }

    var canHearMine: Bool {
        step == .air && tries > 0 && lastStars >= 1 && takes[lineIndex] != nil
    }

    // MARK: Steps

    private func go(_ next: Step) {
        turn += 1
        ctx.stopSaying()
        missedCard = nil
        answered = false
        peeked = false
        praise = nil
        hearingLine = nil
        playingLine = nil
        step = next
    }

    /// "Start the report": on to the weather cards (or past them when there is nothing to choose from).
    func begin() {
        guard step == .studio else { return }
        guard let mood = plan.mood else {
            goSecond()
            return
        }
        let made = LangReporter.weatherCards(ctx, mood, using: &generator)
        guard made.count >= 2 else {
            ctx.store.record(ctx.code, mood, skill: .r, result: .seen)
            goSecond()
            return
        }
        go(.weather)
        cards = made
        ctx.say(mood)
    }

    private func goSecond() {
        guard let second = plan.second else {
            goScript()
            return
        }
        let made = LangReporter.secondCards(ctx, second, cell: plan.cell, using: &generator)
        guard made.count >= 2 else {
            ctx.store.record(ctx.code, second.key, skill: .r, result: .seen)
            goScript()
            return
        }
        go(.second)
        cards = made
    }

    private func goScript() {
        lines = LangReporter.lines(ctx, plan)
        cards = []
        go(lines.isEmpty ? .done : .script)
    }

    /// A card was tapped. A miss is never marked wrong: the card fades, the right one is shown and said,
    /// and the child taps it to go on (saved as "helped").
    func choose(_ key: String) {
        guard step == .weather || step == .second, !answered, cards.contains(key), let right = rightCard else { return }
        if key != right {
            guard missedCard == nil else { return }
            missedCard = key
            ctx.say(right)
            return
        }
        answered = true
        let result: LangResult = (missedCard != nil || peeked) ? .helped : .right
        if step == .weather {
            ctx.store.record(ctx.code, right, skill: .r, result: result)
        } else if let second = plan.second {
            // Clothes are read from words against the picture: a real answer. How an animal moves is
            // general knowledge: only "seen".
            ctx.store.record(ctx.code, right, skill: .r, result: second.kind == .wears ? result : .seen)
            if let animal = plan.animal {
                ctx.store.record(ctx.code, animal, skill: .l, result: .seen)
            }
        }
        praise = ctx.praise()
        if let words = praise { ctx.say(words.t) }
    }

    /// The English was looked at before answering: a right answer is then saved as "helped".
    func peek() {
        if (step == .weather || step == .second) && !answered { peeked = true }
    }

    /// "Next" after a card.
    func next() {
        guard answered else { return }
        if step == .weather {
            goSecond()
        } else if step == .second {
            goScript()
        }
    }

    /// "On air!": the first line.
    func goOnAir() {
        guard step == .script, !lines.isEmpty else { return }
        if fixedMode == nil && !microphoneRefused { mode = LangReporter.mode(ctx) }
        lineIndex = 0
        resetTry()
        go(.air)
        ctx.say(lines[0].t)
    }

    private func resetTry() {
        tries = 0
        best = -1
        lastStars = -1
        lastMode = .off
        listening = false
    }

    private func advance() {
        resetTry()
        if lineIndex + 1 < lines.count {
            lineIndex += 1
            turn += 1
            ctx.stopSaying()
            ctx.say(lines[lineIndex].t)
        } else {
            go(.done)
        }
    }

    /// The microphone is off: the child said the line out loud. Saved as "seen".
    func saidIt() {
        guard let line = line, !usesMicrophone else { return }
        ctx.store.record(ctx.code, line.key, skill: .s, result: .seen)
        advance()
    }

    /// "Next line" after a try, or "Skip" before one. Nothing more is saved.
    func nextLine() {
        guard step == .air else { return }
        advance()
    }

    /// One try at the line on air. The stars go to the store; what the device thought it heard is dropped here.
    @MainActor
    func tryNow() async {
        guard let line = line, usesMicrophone, !listening, triesLeft, !closed else { return }
        let mine = turn
        let index = lineIndex
        // The line's old take is let go before the microphone opens again.
        release(index)
        listening = true
        ctx.stopSaying()
        let heard = await listen(index, line.t)
        guard mine == turn, !closed else {
            // The report moved on or closed while the microphone listened: the late take is let go at once.
            heard.take?.release()
            return
        }
        listening = false
        if heard.attempt.mode == .off {
            // Refused or missing: no try was made and nothing is saved.
            microphoneRefused = true
            mode = .off
            return
        }
        tries += 1
        var stars = min(3, max(0, heard.attempt.stars))
        if heard.attempt.mode != .asr { stars = min(1, stars) } // without recognition nothing above "I heard you"
        ctx.store.recordSpeak(ctx.code, line.key, stars: stars)
        best = max(best, stars)
        lastStars = stars
        lastMode = heard.attempt.mode
        if let take = heard.take {
            takes[index] = take
            takeLines = takes.keys.sorted()
        }
    }

    /// Ends the listening early (the child tapped the microphone again).
    @MainActor
    func stopListening() {
        studio?.stopListening()
    }

    /// "Hear me": the take of the line on air.
    @MainActor
    func hearMine() async {
        guard step == .air, let take = takes[lineIndex] else { return }
        ctx.stopSaying()
        await take.play()
    }

    /// "Hear the report": the model voice reads the lines in order.
    @MainActor
    func hearReport() async {
        guard step == .script, hearingLine == nil, hasVoice else { return }
        let mine = turn
        for (index, line) in lines.enumerated() {
            guard mine == turn else { return }
            hearingLine = index
            await ctx.sayAndWait(line.t)
        }
        if mine == turn { hearingLine = nil }
    }

    /// "Play my report": the child's takes in order, each followed by nothing else.
    @MainActor
    func playReport() async {
        guard step == .done, playingLine == nil, !takeLines.isEmpty else { return }
        let mine = turn
        ctx.stopSaying()
        for index in takeLines {
            guard mine == turn, let take = takes[index] else { break }
            playingLine = index
            await take.play()
        }
        if mine == turn { playingLine = nil }
    }

    @MainActor
    private func release(_ index: Int) {
        guard let take = takes.removeValue(forKey: index) else { return }
        take.release()
        takeLines = takes.keys.sorted()
    }

    @MainActor
    private func releaseAll() {
        let all = takes
        takes = [:]
        takeLines = []
        for take in all.values { take.release() }
        studio?.closeAll()
    }

    /// "Again": a new report. The takes of the old one are let go.
    @MainActor
    func startOver() {
        releaseAll()
        plan = LangReporter.plan(ctx, move: move)
        lines = []
        cards = []
        lineIndex = 0
        microphoneRefused = false
        mode = fixedMode ?? LangReporter.mode(ctx)
        resetTry()
        go(.studio)
    }

    /// The screen is closing: nothing of the child's voice is left behind.
    @MainActor
    func close() {
        guard !closed else { return }
        closed = true
        turn += 1
        listening = false
        playingLine = nil
        hearingLine = nil
        ctx.stopSaying()
        releaseAll()
        let seconds = min(20 * 60, Int(Date().timeIntervalSince(started)))
        ctx.store.addTime(ctx.code, seconds: seconds)
    }
}

// MARK: - The screen

/// The on-air light: lit only while the microphone listens. The words and the shape change too, not only the colour.
struct LangReporterOnAir: View {
    var on: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: on ? "circle.fill" : "circle")
            Text("ON AIR")
                .font(.headline)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
        .background(on ? Color(red: 0.7, green: 0.15, blue: 0.12) : Color.clear, in: Capsule())
        .overlay(Capsule().stroke(Color.white, lineWidth: 2))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(on ? "On air light: on" : "On air light: off")
    }
}

/// The reporter's desk, drawn in code.
struct LangReporterDesk: View {
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(red: 0.55, green: 0.43, blue: 0.39))
                .frame(height: 16)
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(red: 0.43, green: 0.30, blue: 0.25))
                    .padding(.horizontal, 14)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.97, blue: 0.88))
                    .frame(width: 56, height: 22)
            }
            .frame(height: 44)
        }
        .frame(width: 240)
        .accessibilityHidden(true)
    }
}

struct LangReporterScreen: View {
    @ObservedObject var ctx: LangPlusContext
    @StateObject private var model: LangReporterModel
    @Environment(\.palette) private var palette
    @State private var showsEnglish = false

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        _model = StateObject(wrappedValue: LangReporterModel(ctx: ctx))
    }

    /// English shows only on a peek, unless a grown-up chose "always". An English pack has nothing to peek at.
    private var english: Bool {
        ctx.code != "en" && (showsEnglish || ctx.store.settings.peekAlways)
    }

    private var canPeek: Bool {
        ctx.code != "en" && !showsEnglish && !ctx.store.settings.peekAlways
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Weather reporter")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                switch model.step {
                case .studio: studio
                case .weather: weather
                case .second: second
                case .script: script
                case .air: air
                case .done: done
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .onChange(of: model.step) { _, _ in
            showsEnglish = false
        }
        .onDisappear {
            let model = self.model
            Task { @MainActor in model.close() }
        }
    }

    // MARK: Steps

    @ViewBuilder
    private var studio: some View {
        ask("You are the weather reporter today!")
        VStack(spacing: -14) {
            HStack(alignment: .top, spacing: 8) {
                if let mood = model.plan.mood {
                    ctx.picture(mood, size: 56)
                        .accessibilityHidden(true)
                }
                if let animal = model.plan.animal {
                    animalPicture(animal, size: 120)
                }
            }
            LangReporterDesk()
        }
        plainButton("Start the report", symbol: "mic.fill", filled: true) { model.begin() }
    }

    @ViewBuilder
    private var weather: some View {
        ask("What is the weather today?")
        if let mood = model.plan.mood, let entry = ctx.get(mood) {
            HStack(spacing: 12) {
                if model.hasVoice {
                    LanguageSpeakerButton(languageName: ctx.languageName) { ctx.say(mood) }
                }
                VStack(spacing: 4) {
                    LanguageTargetText(text: entry.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                    LanguageRomanised(text: entry.tr, centered: true)
                    if !model.hasVoice || !entry.tr.isEmpty { LanguageSayGuide(say: entry.say, centered: true) }
                    if english { englishText(entry.en) }
                }
            }
            peekButton
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
            ForEach(model.cards, id: \.self) { key in
                cardButton(key) {
                    ctx.picture(key, size: 96)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        afterCard
    }

    @ViewBuilder
    private var second: some View {
        let wears = model.plan.second?.kind == .wears
        ask(wears ? "What is the animal wearing today?" : "What does the animal do?")
        if let animal = model.plan.animal, let entry = ctx.get(animal) {
            animalPicture(animal, size: 140)
            VStack(spacing: 4) {
                LanguageTargetText(text: entry.t, pack: ctx.content, font: .title3.bold(), centered: true)
                LanguageRomanised(text: entry.tr, centered: true)
                if !model.hasVoice { LanguageSayGuide(say: entry.say, centered: true) }
            }
        }
        VStack(spacing: 12) {
            ForEach(model.cards, id: \.self) { key in
                HStack(spacing: 10) {
                    if model.hasVoice {
                        LanguageSpeakerButton(languageName: ctx.languageName) { ctx.say(key) }
                    }
                    cardButton(key) {
                        HStack(spacing: 10) {
                            // Clothes cards are words only (the animal's picture already shows the answer);
                            // action cards have their pictures.
                            if !wears { ctx.picture(key, size: 64) }
                            if let entry = ctx.get(key) {
                                VStack(spacing: 2) {
                                    LanguageTargetText(text: entry.t, pack: ctx.content, font: .title3.bold(), centered: true)
                                    LanguageRomanised(text: entry.tr, centered: true)
                                    if !model.hasVoice || !entry.tr.isEmpty { LanguageSayGuide(say: entry.say, centered: true) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        afterCard
    }

    @ViewBuilder
    private var script: some View {
        ask("Here is your report.")
        scriptList(marked: model.hearingLine)
        if !model.hasVoice {
            Text("A grown-up can read the sound guide aloud.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 12) {
            if model.hasVoice {
                plainButton("Hear the report", symbol: "speaker.wave.2.fill", filled: false) { hearReport() }
            }
            plainButton("On air!", symbol: "mic.fill", filled: true) { model.goOnAir() }
        }
        peekButton
    }

    @ViewBuilder
    private var air: some View {
        if let line = model.line {
            Text("Line \(model.lineIndex + 1) of \(model.lines.count)")
                .font(.subheadline)
            ask(model.usesMicrophone ? "Hear your line. Then tap the microphone and say it."
                                     : "Hear your line. Then say it out loud!")
            LangReporterOnAir(on: model.listening)
            lineText(line, big: true)
            if model.hasVoice {
                HStack(spacing: 12) {
                    plainButton("Hear it", symbol: "speaker.wave.2.fill", filled: false) { ctx.say(line.t, slow: false) }
                    plainButton("Hear it slowly", symbol: "tortoise.fill", filled: false) { ctx.say(line.t, slow: true) }
                }
            }
            peekButton
            if model.usesMicrophone {
                if model.showsMicrophone { microphoneButton }
                if let words = model.feedback {
                    Text(words)
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.tries > 0 && !model.listening {
                    HStack(spacing: 12) {
                        if model.canHearMine {
                            plainButton("Hear me", symbol: "person.wave.2.fill", filled: false) { hearMine() }
                        }
                        plainButton(model.lineIndex + 1 < model.lines.count ? "Next line" : "Finish",
                                    symbol: "arrow.right", filled: true) { model.nextLine() }
                    }
                } else if !model.listening {
                    skipButton
                }
            } else {
                plainButton("Next", symbol: "arrow.right", filled: true) { model.saidIt() }
                Text(model.microphoneRefused ? LangReporter.microphoneGoneNote : LangReporter.grownUpNote)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var done: some View {
        Text(LangReporter.endTitle)
            .font(.title2.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        if let animal = model.plan.animal {
            LangHopper(reduceMotion: ctx.reduceMotion) {
                ctx.picture(animal, size: 64)
            }
            .accessibilityHidden(true)
        }
        scriptList(marked: model.playingLine)
        if !model.takeLines.isEmpty {
            plainButton("Play my report", symbol: "play.fill", filled: true) { playReport() }
        }
        HStack(spacing: 12) {
            // Both choices look the same: neither is the "right" one.
            plainButton("Again", symbol: nil, filled: false) { startOver() }
            plainButton("Done", symbol: nil, filled: false) { ctx.close() }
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

    private func englishText(_ words: String) -> some View {
        Text(words)
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("In English: \(words)")
    }

    /// The animal in the picture it rests in today (with its sun hat, leaf, scarf or nightcap), never mirrored.
    private func animalPicture(_ animalKey: String, size: CGFloat) -> some View {
        let id = LangPlusContext.itemID(of: animalKey)
        let name = ctx.get(animalKey)?.t ?? ""
        return ctx.picture("animal:\(id):\(model.plan.cell)", size: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LanguagePack.attributed(name, code: ctx.code)))
    }

    @ViewBuilder
    private var peekButton: some View {
        if canPeek {
            Button {
                showsEnglish = true
                model.peek()
            } label: {
                Label("Peek at the English", systemImage: "eyes")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(Color.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// A card. After a miss the tapped card fades and the right one gets a dashed frame; once the right
    /// one is tapped it gets a tick. Nothing is marked wrong.
    private func cardButton<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        let right = key == model.rightCard
        let shown = right && (model.answered || model.missedCard != nil)
        let faded = !right && (model.answered || model.missedCard != nil)
        let label = ctx.get(key)?.t ?? ""
        return Button {
            model.choose(key)
        } label: {
            content()
                .padding(10)
                .frame(minWidth: 88, minHeight: 64)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    if shown {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 4, dash: model.answered ? [] : [8, 6]))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if right && model.answered {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .padding(4)
                            .accessibilityHidden(true)
                    }
                }
                .opacity(faded ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(model.answered || faded)
        .animation(.easeOut(duration: 0.3), value: model.missedCard)
        // The label is in the language being learned, so it never gives the answer away in English.
        .accessibilityLabel(Text(LanguagePack.attributed(label, code: ctx.code)))
    }

    /// Kind words and "Next" once the right card is tapped; after a miss, the right words again.
    @ViewBuilder
    private var afterCard: some View {
        if model.answered {
            if let words = model.praise {
                LanguageTargetText(text: words.t, pack: ctx.content, font: .title3.bold(), centered: true)
            } else {
                Text("Well done!")
                    .font(.title3.bold())
            }
            plainButton("Next", symbol: "arrow.right", filled: true) { model.next() }
        } else if model.missedCard != nil, let right = model.rightCard, let entry = ctx.get(right) {
            LanguageTargetText(text: entry.t, pack: ctx.content, font: .title3.bold(), centered: true)
        }
    }

    private func scriptList(marked: Int?) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(model.lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 10) {
                    if model.hasVoice && model.step == .script {
                        LanguageSpeakerButton(languageName: ctx.languageName) { ctx.say(line.t) }
                    }
                    // The line being read or played has a pointer beside it, not only another colour.
                    if marked == index {
                        Image(systemName: "play.fill")
                            .accessibilityLabel("Now")
                    }
                    lineText(line, big: false)
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(marked == index ? 0.28 : 0.12),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func lineText(_ line: LangReporter.Line, big: Bool) -> some View {
        VStack(spacing: 4) {
            LanguageTargetText(text: line.t, pack: ctx.content, font: big ? .largeTitle.bold() : .title3.bold(), centered: big)
            LanguageRomanised(text: line.tr, centered: big)
            if !model.hasVoice || !line.tr.isEmpty { LanguageSayGuide(say: line.say, centered: big) }
            if english && !line.en.isEmpty { englishText(line.en) }
        }
    }

    private var skipButton: some View {
        Button {
            model.nextLine()
        } label: {
            Text("Skip")
                .font(.headline)
                .underline()
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Skip this line")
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

    /// The big microphone. While it listens the on-air light is lit and the words say "Listening".
    private var microphoneButton: some View {
        let listening = model.listening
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel(listening ? "Listening. Tap to stop." : (model.tries > 0 ? "Try again" : "Tap, then say your line"))
    }

    // MARK: Actions that wait

    private func microphoneTapped() {
        let model = self.model
        if model.listening {
            // A second tap ends the listening early.
            Task { @MainActor in model.stopListening() }
            return
        }
        Task { @MainActor in await model.tryNow() }
    }

    private func hearMine() {
        let model = self.model
        Task { @MainActor in await model.hearMine() }
    }

    private func hearReport() {
        let model = self.model
        Task { @MainActor in await model.hearReport() }
    }

    private func playReport() {
        let model = self.model
        Task { @MainActor in await model.playReport() }
    }

    private func startOver() {
        let model = self.model
        Task { @MainActor in model.startOver() }
    }
}
