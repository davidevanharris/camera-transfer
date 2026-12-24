import SwiftUI
import Speech

// Language Animals "plus", feature 15: the grown-up area. The same screen as web/js/langplus/grownup.js.
//
// A grown-up first answers the app's own small multiplication (GrownUpGateView, the check every link out uses).
// Only then are the progress and the controls drawn; before that the screen shows nothing a child can change.
//
//   1. Progress       the "how much do you know" level, words met, plants at each level, what is ready to
//                     practise again, this week, the words that needed the most help. No grades, no percentages.
//   2. Microphone     the one switch that turns speaking practice on (settings.mic, off by default).
//   3. Options        new words a day, English, sound guide, tricky mode, Quick peek again, clear progress.
//   4. Tips           six lines for playing together.
//   5. Limits         what the app can and cannot tell you about speaking.
//
// Nothing here leaves the device: no export, no share, no link out. Everything goes through ctx.store.

enum LangGrownUp {
    static let title = "For grown-ups"
    static let newPerDayChoices = [3, 6, 9]
    /// "always" (default) or "tap": the sound guide (and the romanised spelling) under each word.
    static let guideSetting = "guide"
    /// The same name LangFrogSays reads.
    static let trickySetting = LangFrogSays.trickySetting

    static let micLabel = "Let my child practise speaking with the microphone"
    static let micText = "Sounds are checked on this device. Nothing is recorded to keep, and nothing is sent anywhere."
    static let modeASR = "Listens for the word (on this device)"
    static let modeCompare = "Records so your child can hear themselves"
    static let starsNote = "Stars are a rough guide and encouragement, not an assessment."
    static let tips = [
        "Sit together for the first few visits.",
        "Use the new words during the day: at breakfast, on a walk, at bedtime.",
        "Belize Kriol, Nigerian Pidgin, Egyptian Arabic and Hausa have no computer voice yet. Read the sound guide aloud together.",
        "Five minutes a day does more than one long session.",
        "Praise trying and careful listening, not getting it right.",
        "The stars are a rough guide. A good try can get one star.",
    ]
    static let limitsCan = [
        "Where the device can listen for words by itself, the app can tell whether it heard the word your child was trying to say, or something near it. That means the word was clear to a general listening program made mostly from adult voices.",
        "Everywhere else, the app records a short try and plays it back next to the animal's voice. Hearing yourself is what does the teaching.",
    ]
    static let limitsCannot = [
        "It cannot tell which sound was off.",
        "It cannot judge accent, vowels, a rolled r, or which part of a word is stressed.",
        "It hears children's voices, short words, names and noisy rooms less well. A child who said the word well will sometimes get one star, and a different word that sounds alike may get three.",
        "The animal's voice is a computer voice, not a recording of a person, and it says some words imperfectly. Belize Kriol, Nigerian Pidgin, Egyptian Arabic and Hausa have no voice at all.",
        "Listening for words does not work in every language or on every device. The app checks each time.",
    ]
    static let limitsNote = "The microphone is off until a grown-up turns it on. Sounds are handled on this device, and are not kept or sent anywhere. " + starsNote

    /// Languages the app has, for the "other languages" lines (only counts are read; no words are loaded).
    /// Every language the app knows, by number of speakers (LangScript.speakerOrder).
    static let languageNames: [(code: String, name: String)] =
        LangScript.speakerOrder.map { (code: $0, name: LanguageInfo.builtIn($0).en) }

    // MARK: What section 1 shows

    struct HardWord: Equatable {
        var key: String
        var lapses: Int
    }

    struct Report: Equatable {
        /// store.summary(code, allKeys) as it is.
        var summary: LangSummary
        var total: Int
        var met: Int
        var levels: [Int]
        var dueNow: Int
        var week: [Bool]
        var visits: Int
        var secondsWeek: Int
        var minutesWeek: Int
        /// Answers given in each skill (speaking: tries on the days still kept).
        var practised: [LangSkill: Int]
        /// Up to five words that needed the most help, most first.
        var enjoy: [HardWord]
        var speakingTries: Int
        var speakingTriesWeek: Int
        var bestStars: Int
    }

    struct OtherLanguage: Equatable {
        var code: String
        var name: String
        var met: Int
        var dueNow: Int
    }

    /// Every key of the language that can be practised: words, animals, weather sentences, commands, sounds.
    static func allKeys(_ ctx: LangPlusContext) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for kind in ["w", "a", "m", "c", "s"] {
            for key in ctx.keys(kind) where !seen.contains(key) {
                seen.insert(key)
                out.append(key)
            }
        }
        return out
    }

    /// The local date `daysAgo` days before today, as the store writes day records.
    static func dayName(_ store: LangProgressStore, daysAgo: Int) -> String {
        let ms = store.dayStart(daysAhead: -daysAgo)
        return store.dayString(Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func report(_ ctx: LangPlusContext) -> Report {
        let store = ctx.store, code = ctx.code, keys = allKeys(ctx)
        let summary = store.summary(code, keys: keys)
        let days = store.load(code).days
        var secondsWeek = 0, triesWeek = 0
        for back in 0..<7 {
            if let day = days[dayName(store, daysAgo: back)] {
                secondsWeek += max(0, day.sec)
                triesWeek += max(0, day.spk)
            }
        }
        let tries = days.values.reduce(0) { $0 + max(0, $1.spk) }
        var hard: [(word: HardWord, order: Int)] = []
        var best = 0
        for (index, key) in keys.enumerated() {
            let item = store.item(code, key)
            if item.lapses > 0 { hard.append((HardWord(key: key, lapses: item.lapses), index)) }
            if (1...3).contains(item.stars) { best = max(best, item.stars) }
        }
        hard.sort { $0.word.lapses != $1.word.lapses ? $0.word.lapses > $1.word.lapses : $0.order < $1.order }
        let levels = summary.levels.count == 5 ? summary.levels : [0, 0, 0, 0, 0]
        var practised: [LangSkill: Int] = [:]
        for skill in [LangSkill.l, .r, .b] { practised[skill] = summary.skills[skill].count > 1 ? summary.skills[skill][1] : 0 }
        practised[.s] = tries
        return Report(summary: summary, total: summary.total, met: summary.total - levels[0], levels: levels,
                      dueNow: summary.dueNow, week: summary.week, visits: summary.week.filter { $0 }.count,
                      secondsWeek: secondsWeek, minutesWeek: Int((Double(secondsWeek) / 60).rounded()),
                      practised: practised, enjoy: hard.prefix(5).map { $0.word },
                      speakingTries: tries, speakingTriesWeek: triesWeek, bestStars: best)
    }

    /// The other languages that have something saved.
    static func otherLanguages(_ ctx: LangPlusContext) -> [OtherLanguage] {
        languageNames.compactMap { entry in
            guard entry.code != ctx.code else { return nil }
            let keys = Array(ctx.store.load(entry.code).items.keys)
            guard !keys.isEmpty else { return nil }
            let summary = ctx.store.summary(entry.code, keys: keys)
            let met = summary.total - (summary.levels.first ?? 0)
            return met > 0 ? OtherLanguage(code: entry.code, name: entry.name, met: met, dueNow: summary.dueNow) : nil
        }
    }

    /// The "how much do you know" level, in words, or a line saying it has not been chosen yet.
    static func levelLine(_ ctx: LangPlusContext) -> String {
        guard let level = ctx.store.learnerLevel(ctx.code) else {
            return "Starting level: not chosen yet. The card asks the first time the language is opened."
        }
        switch level {
        case .starting: return "Starting level: just starting (\(level.plantName))."
        case .someWords: return "Starting level: knows some words (\(level.plantName))."
        case .aLot: return "Starting level: knows a lot (\(level.plantName))."
        }
    }

    /// Whether speakers of the language have read the words yet (the language file says).
    static func reviewedLine(_ ctx: LangPlusContext) -> String {
        ctx.content.reviewed
            ? "The \(ctx.languageName) words have been read by speakers of the language."
            : "The \(ctx.languageName) words have not been checked by speakers of the language yet. Some may be a little off."
    }

    static func timeLine(_ report: Report) -> String {
        if report.secondsWeek <= 0 { return "Time played in the last seven days: none yet." }
        if report.minutesWeek < 1 { return "Time played in the last seven days: less than a minute." }
        return "Time played in the last seven days: about \(report.minutesWeek) \(report.minutesWeek == 1 ? "minute" : "minutes")."
    }

    static func practisedLine(_ skill: LangSkill, _ times: Int) -> String {
        let name: String
        switch skill {
        case .l: name = "Listening"
        case .r: name = "Reading"
        case .s: name = "Speaking"
        case .b: name = "Building sentences"
        }
        if times <= 0 { return "\(name): not practised yet." }
        return "\(name): practised \(times == 1 ? "once" : "\(times) times")."
    }

    // MARK: The microphone

    /// What the microphone does on this device for this language. Nil mode: it cannot be used right now.
    static func deviceMode(_ ctx: LangPlusContext) -> (mode: LangSpeechMode?, line: String, why: String) {
        guard let speech = ctx.speech else {
            return (nil, "The microphone cannot be used here.",
                    "Speaking games still work: your child listens, says the words out loud, and taps “I said it”.")
        }
        guard ctx.store.settings.mic else {
            return (.off, "The microphone is off.",
                    "Your child still listens and says the words out loud. Nothing is recorded.")
        }
        switch speech.mode() {
        case .asr:
            return (.asr, modeASR, "This device can listen for \(ctx.languageName) words by itself, so nothing has to be sent anywhere.")
        case .compare:
            return (.compare, modeCompare,
                    "This device cannot listen for \(ctx.languageName) words by itself, and the app never sends sound anywhere. "
                    + "So it records a short try, plays it back next to the animal's voice, and then lets it go."
                    + (ctx.hasVoice ? "" : " There is no \(ctx.languageName) voice on this device, so your child hears only their own try."))
        case .off:
            return (nil, "The microphone is not allowed right now.",
                    "A grown-up can allow it in the Settings app, under Weather Frog. Speaking games still work without it.")
        }
    }

    /// Turns speaking practice on or off. Call only after the check. Turning it on shows the system questions
    /// (microphone, then speech recognition) the first time.
    @MainActor
    static func setMic(_ ctx: LangPlusContext, _ on: Bool) async {
        ctx.store.settings.mic = on
        guard let speech = ctx.speech else { return }
        if on {
            await speech.coach.requestPermissions(speakingEnabled: true)
            if hasUsageDescription("NSSpeechRecognitionUsageDescription"),
               SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                _ = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                    SFSpeechRecognizer.requestAuthorization { status in done.resume(returning: status == .authorized) }
                }
            }
        } else {
            speech.stopEverything()
        }
        speech.refresh()
    }

    private static func hasUsageDescription(_ name: String) -> Bool {
        guard let text = Bundle.main.object(forInfoDictionaryKey: name) as? String else { return false }
        return !text.isEmpty
    }

    // MARK: Options

    static func newPerDay(_ store: LangProgressStore) -> Int {
        newPerDayChoices.contains(store.settings.newPerDay) ? store.settings.newPerDay : 6
    }

    static func guideAlways(_ store: LangProgressStore) -> Bool {
        store.setting(guideSetting)?.stringValue != "tap"
    }

    static func setGuideAlways(_ store: LangProgressStore, _ always: Bool) {
        store.setSetting(guideSetting, .string(always ? "always" : "tap"))
    }

    /// Quick peek comes back for this language (placed = false: "a grown-up asked for it again"). Nothing learnt is lost.
    static func playQuickPeekAgain(_ ctx: LangPlusContext) {
        ctx.store.settings.placed[ctx.code] = false
    }

    /// Forgets every word and plant of this language only.
    static func clearProgress(_ ctx: LangPlusContext) {
        ctx.store.reset(ctx.code)
    }

    static let feature = LangFeature(
        id: "grownup",
        title: LangGrownUp.title,
        icon: "wx:moon",
        order: 15,
        available: { _ in true },
        makeView: { ctx in AnyView(LangGrownUpView(ctx: ctx)) }
    )
}

// MARK: - The screen

struct LangGrownUpView: View {
    @ObservedObject var ctx: LangPlusContext
    @ObservedObject private var store: LangProgressStore
    @Environment(\.palette) private var palette

    @State private var unlocked = false
    @State private var showGate = false
    @State private var resetStep = 0
    @State private var note = ""
    /// Changes after the microphone switch settles, so the device line is read again.
    @State private var micTick = 0

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        self._store = ObservedObject(wrappedValue: ctx.store)
    }

    var body: some View {
        Group {
            if unlocked {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(LangGrownUp.title)
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        progressCard
                        micCard
                        optionsCard
                        LangAdvGrownUpCard(store: store)   // older learners (LangAdvancedViews.swift)
                        listCard("Tips for playing together", LangGrownUp.tips)
                        limitsCard
                        Button { ctx.close() } label: {
                            Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(16)
                    .foregroundStyle(.white)
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill").font(.largeTitle).accessibilityHidden(true)
                    Text("This part is for grown-ups.").font(.title2.bold())
                    Button { showGate = true } label: {
                        Text("Ask a grown-up").font(.headline).frame(minWidth: 200, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { if !unlocked { showGate = true } }
        .sheet(isPresented: $showGate, onDismiss: { if !unlocked { ctx.close() } }) {
            GrownUpGateView(url: nil,
                            explanation: "This part is for grown-ups: \(ctx.languageName) progress, the microphone and the options. A grown-up can type the answer to open it.",
                            action: "Open the grown-up area",
                            onPass: { unlocked = true })
        }
    }

    // MARK: Sections

    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func line(_ text: String, small: Bool = false) -> some View {
        Text(text)
            .font(small ? .subheadline : .body)
            .opacity(small ? 0.85 : 1)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var progressCard: some View {
        let report = LangGrownUp.report(ctx)
        let others = LangGrownUp.otherLanguages(ctx)
        return card("\(ctx.languageName): how it is going") {
            line(LangGrownUp.levelLine(ctx))
            line("Words and sentences met: \(report.met) of \(report.total).")
            HStack(spacing: 10) {
                ForEach(1...4, id: \.self) { level in
                    VStack(spacing: 4) {
                        LangPlant(level: level, size: 32)
                        Text("\(LangProgressStore.levelName(level)): \(report.levels[level])").font(.footnote.bold())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(LangProgressStore.levelName(level)): \(report.levels[level])")
                }
            }
            line("A seed has just been met. A sprout, then a bud, then a flower: remembered again after a longer and longer wait.", small: true)
            line(report.dueNow > 0 ? "Ready to practise again now: \(report.dueNow)." : "Nothing is waiting to be practised right now.")
            HStack(spacing: 8) {
                ForEach(Array(report.week.enumerated()), id: \.offset) { _, on in
                    Circle()
                        .fill(on ? Color.white : Color.clear)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .frame(width: 16, height: 16)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
            line("Days played in the last seven: \(report.visits).")
            line(LangGrownUp.timeLine(report))
            ForEach([LangSkill.l, .r, .s, .b], id: \.self) { skill in
                line(LangGrownUp.practisedLine(skill, report.practised[skill] ?? 0))
            }
            line(LangGrownUp.reviewedLine(ctx), small: true)

            Text("Words to enjoy together").font(.headline).accessibilityAddTraits(.isHeader)
            if report.enjoy.isEmpty {
                line("No word has needed extra help yet.")
            } else {
                line("These have needed the most help. Say them together when the moment comes up.", small: true)
                ForEach(report.enjoy, id: \.key) { word in
                    enjoyRow(word.key)
                }
            }

            Text("Speaking").font(.headline).accessibilityAddTraits(.isHeader)
            if report.speakingTries > 0 {
                line("Tries with the microphone: \(report.speakingTries)"
                     + (report.speakingTriesWeek != report.speakingTries ? " (\(report.speakingTriesWeek) in the last seven days)" : "")
                     + ". " + (report.bestStars > 0 ? "Most stars on one word so far: \(report.bestStars) of 3." : "No stars yet, which is fine."))
            } else {
                line("No tries with the microphone yet.")
            }
            line(LangGrownUp.starsNote + " See “What this app can and cannot tell you” below.", small: true)

            if !others.isEmpty {
                Text("Other languages").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(others, id: \.code) { other in
                    line("\(other.name): \(other.met) met" + (other.dueNow > 0 ? ", \(other.dueNow) ready to practise again" : "") + ".")
                }
            }
        }
    }

    @ViewBuilder
    private func enjoyRow(_ key: String) -> some View {
        if let entry = ctx.get(key) {
            HStack(spacing: 12) {
                ctx.picture(key, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.t)
                        .font(.headline)
                        .environment(\.layoutDirection, ctx.isRightToLeft ? .rightToLeft : .leftToRight)
                    if !entry.tr.isEmpty { Text(entry.tr).font(.subheadline) }
                    if !entry.say.isEmpty {
                        Text("Say it like this: \(entry.say)").font(.subheadline)
                    }
                    if !entry.en.isEmpty { Text(entry.en).font(.footnote).opacity(0.85) }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var micCard: some View {
        let _ = micTick
        let mode = LangGrownUp.deviceMode(ctx)
        return card("Speaking and the microphone") {
            Toggle(isOn: Binding(
                get: { store.settings.mic },
                set: { on in
                    note = on ? "The microphone is on for speaking practice." : "The microphone is off."
                    Task { @MainActor in
                        await LangGrownUp.setMic(ctx, on)
                        micTick += 1
                    }
                })) {
                Text(LangGrownUp.micLabel).font(.headline)
            }
            .tint(.green)
            line(LangGrownUp.micText)
            line(mode.mode == .asr || mode.mode == .compare ? "With the microphone on, this device: \(mode.line)." : mode.line)
            line(mode.why, small: true)
            if store.settings.mic {
                line("The first time, the phone asks whether the app may use the microphone and speech recognition.", small: true)
            }
            if !note.isEmpty { line(note, small: true).accessibilityAddTraits(.updatesFrequently) }
        }
    }

    private var optionsCard: some View {
        card("Options") {
            Text("New words a day").font(.headline)
            Picker("New words a day", selection: Binding(
                get: { LangGrownUp.newPerDay(store) },
                set: { store.settings.newPerDay = $0 })) {
                ForEach(LangGrownUp.newPerDayChoices, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)

            Text("Show the English").font(.headline)
            Picker("Show the English", selection: Binding(
                get: { store.settings.peek == "always" ? "always" : "tap" },
                set: { store.settings.peek = $0 })) {
                Text("When peek is tapped").tag("tap")
                Text("Always").tag("always")
            }
            .pickerStyle(.segmented)

            Text("Show the sound guide").font(.headline)
            Picker("Show the sound guide", selection: Binding(
                get: { LangGrownUp.guideAlways(store) },
                set: { LangGrownUp.setGuideAlways(store, $0) })) {
                Text("Always").tag(true)
                Text("Only when tapped").tag(false)
            }
            .pickerStyle(.segmented)
            line("“Only when tapped” is for children who read the words. Russian and Hebrew keep the romanised spelling at the start.", small: true)

            Toggle(isOn: Binding(
                get: { store.settingBool(LangGrownUp.trickySetting) },
                set: { store.setSetting(LangGrownUp.trickySetting, .bool($0)) })) {
                Text("Tricky mode in Frog Says").font(.headline)
            }
            .tint(.green)
            line("Adds “Only when the frog says please” rounds for words your child knows very well. Leave it off for younger children.", small: true)

            Text("Start again").font(.headline).accessibilityAddTraits(.isHeader)
            Button {
                LangGrownUp.playQuickPeekAgain(ctx)
                note = "Quick peek is back on the Language Animals screen."
            } label: {
                Text("Play Quick peek again (“Do you know some words already?”)")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            line("Nothing your child has learnt is lost. Words they already know skip ahead.", small: true)

            resetZone
        }
    }

    @ViewBuilder
    private var resetZone: some View {
        switch resetStep {
        case 1:
            confirm("Clear \(ctx.languageName) progress on this device and start again from the beginning?", yes: "Yes, go on") {
                resetStep = 2
            }
        case 2:
            confirm("This forgets every word and plant in \(ctx.languageName). Other languages stay as they are. It cannot be undone.",
                    yes: "Forget everything in \(ctx.languageName)") {
                LangGrownUp.clearProgress(ctx)
                resetStep = 0
                note = "\(ctx.languageName) progress has been cleared."
            }
        default:
            Button { resetStep = 1 } label: {
                Text("Clear \(ctx.languageName) progress").frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
    }

    private func confirm(_ text: String, yes: String, _ onYes: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            line(text)
            Button {
                resetStep = 0
                note = "Nothing was changed."
            } label: {
                Text("Keep everything").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            Button(action: onYes) {
                Text(yes).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.6), lineWidth: 2))
    }

    private func listCard(_ title: String, _ lines: [String]) -> some View {
        card(title) {
            ForEach(lines, id: \.self) { text in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").accessibilityHidden(true)
                    line(text)
                }
            }
        }
    }

    private var limitsCard: some View {
        card("What this app can and cannot tell you") {
            Text("What it can do").font(.headline)
            ForEach(LangGrownUp.limitsCan, id: \.self) { text in line("• " + text) }
            Text("What it cannot do").font(.headline)
            ForEach(LangGrownUp.limitsCannot, id: \.self) { text in line("• " + text) }
            line(LangGrownUp.limitsNote)
        }
    }
}
