import SwiftUI
import AVFoundation
import UIKit

// Language Animals "plus", game 13: Count and Colour Chant (the iPhone twin of web/js/langplus/chant.js).
//
// The animals chant the numbers 1 to 10 (the dots light up one by one), the colours (the swatches light up) and,
// when the plus file has one, a four-line rhyme, over a soft beat made here in code (80 beats a minute; no sound
// files). Each chant has three passes:
//   1 "listen"    every word is said and its picture lit
//   2 "together"  the same again, for saying along with the animals
//   3 "my turn"   every second word is left silent for one beat with only its dots or swatch showing, so the child
//                 can say it, and is then said as the answer
// Nothing is right or wrong and nothing is counted. A word is saved as "seen" once each time a chant is opened; a
// line of the rhyme is never saved. Speech is never forced onto the beat: one word is said, the chant waits for it to
// end, then waits for the next beat. The drum pad is pure play. With the beat sound off, the ring switch on, or no
// voice for the language (then a grown-up chants from the sound guide), the chant still runs on screen. Nothing is
// ever read by another language's voice, and the microphone is never used.

/// One thing to chant: a word (with its key) or a line of the rhyme (key nil, never saved).
struct LangChantItem: Equatable, Identifiable {
    var index: Int
    var key: String?
    var t: String
    var en: String
    var say: String
    var tr: String
    /// An icon spec, or "" for a rhyme line.
    var icon: String
    var id: Int { index }
}

/// One chant: "numbers", "colours" or "rhyme".
struct LangChantSet: Equatable, Identifiable {
    var id: String
    var title: String
    var icon: String
    var items: [LangChantItem]
}

/// One step of a pass. In a gap the item is silent for `beats` beats, then said as the answer.
struct LangChantStep: Equatable {
    var index: Int
    var key: String?
    var gap: Bool
    var beats: Int
}

enum LangChantPass: String, CaseIterable, Equatable {
    case listen, together, mine

    var name: String {
        switch self {
        case .listen: return "Listen"
        case .together: return "Together"
        case .mine: return "My turn"
        }
    }

    var says: String {
        switch self {
        case .listen: return "Listen to the animals."
        case .together: return "Say it together with the animals!"
        case .mine: return "Your turn! When a word is missing, you say it."
        }
    }

    var after: String {
        switch self {
        case .listen: return "Now let's say it together!"
        case .together: return "Now it's your turn!"
        case .mine: return "You chanted with the animals!"
        }
    }

    var next: LangChantPass? {
        switch self {
        case .listen: return .together
        case .together: return .mine
        case .mine: return nil
        }
    }
}

// MARK: - The feature

enum LangChant {
    static let title = "Count and Colour Chant"
    static let icon = "dots:3"
    static let bpm = 80
    static var beatSeconds: Double { 60.0 / Double(bpm) } // 0.75
    static let maxNumbers = 10
    static let maxLines = 4
    /// A chant of one word is not a chant.
    static let minWords = 2
    /// How long a word stays lit when nothing could be said.
    static let quietBeats = 2
    /// The longest a visit is counted for, in seconds.
    static let maxSeconds = 20 * 60
    static let grownUpLine = "A grown-up can chant the words aloud. The sound guide shows how to say them."

    static let feature = LangFeature(
        id: "chant",
        title: LangChant.title,
        icon: LangChant.icon,
        order: 13,
        available: { ctx in !LangChant.chants(ctx).isEmpty },
        makeView: { ctx in AnyView(LangChantView(ctx: ctx)) })

    private static func groupKeys(_ ctx: LangPlusContext, _ group: String) -> [String] {
        ctx.keys("w", group: group).filter { key in
            guard let entry = ctx.get(key) else { return false }
            return !entry.t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The number in a "dots:N" icon spec, or nil.
    static func dots(_ icon: String) -> Int? {
        guard icon.hasPrefix("dots:") else { return nil }
        return Int(icon.dropFirst(5))
    }

    /// The number words in counting order (by their dots picture when every one has one, else file order), ten at most.
    static func numberKeys(_ ctx: LangPlusContext) -> [String] {
        let list = groupKeys(ctx, "numbers").enumerated().map { (position, key) in
            (key: key, position: position, n: dots(ctx.get(key)?.icon ?? ""))
        }
        var ordered = list
        if !list.isEmpty && list.allSatisfy({ $0.n != nil }) {
            ordered = list.sorted { a, b in
                let x = a.n ?? 0, y = b.n ?? 0
                return x != y ? x < y : a.position < b.position
            }
        }
        return Array(ordered.prefix(maxNumbers)).map { $0.key }
    }

    /// The colour words, in file order.
    static func colourKeys(_ ctx: LangPlusContext) -> [String] {
        groupKeys(ctx, "colours")
    }

    /// The lines of the rhyme in the plus file (four at most); none when the file has no rhyme.
    static func rhymeLines(_ plus: LangPlusContent?) -> [LangChantItem] {
        let lines = (plus?.chant ?? []).filter { !$0.t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return Array(lines.prefix(maxLines)).enumerated().map { (index, line) in
            LangChantItem(index: index, key: nil, t: line.t.trimmingCharacters(in: .whitespacesAndNewlines),
                          en: line.en, say: line.say, tr: line.tr, icon: "")
        }
    }

    private static func items(_ ctx: LangPlusContext, _ keys: [String]) -> [LangChantItem] {
        keys.enumerated().compactMap { (index, key) in
            guard let entry = ctx.get(key) else { return nil }
            return LangChantItem(index: index, key: key, t: entry.t, en: entry.en, say: entry.say, tr: entry.tr, icon: entry.icon)
        }
    }

    /// Only the chants this language can do: numbers and colours when there are at least two of them, and the rhyme
    /// when the plus file has one.
    static func chants(_ ctx: LangPlusContext) -> [LangChantSet] {
        var out: [LangChantSet] = []
        let numbers = numberKeys(ctx), colours = colourKeys(ctx), lines = rhymeLines(ctx.plus)
        if numbers.count >= minWords {
            out.append(LangChantSet(id: "numbers", title: "Numbers", icon: icon, items: items(ctx, numbers)))
        }
        if colours.count >= minWords {
            let list = items(ctx, colours)
            out.append(LangChantSet(id: "colours", title: "Colours", icon: list.first?.icon.isEmpty == false ? list[0].icon : colours[0], items: list))
        }
        if !lines.isEmpty {
            let who = ctx.animalsToday.first(where: { ctx.content.animals[$0] != nil })
            out.append(LangChantSet(id: "rhyme", title: "Rhyme", icon: who.map { "animal:" + $0 } ?? icon, items: lines))
        }
        return out
    }

    /// How many beats a "my turn" gap lasts: one for a word, one for each word of a line (two at least).
    static func gapBeats(_ item: LangChantItem) -> Int {
        if item.key != nil { return 1 }
        let words = item.t.split(whereSeparator: { $0.isWhitespace }).count
        // Chinese and Japanese lines have no spaces: one beat for about every two characters.
        let spaceless = LangScript.looksSpaceless(item.t) ? (LangScript.graphemes(item.t).filter { $0.first?.isLetter == true }.count + 1) / 2 : 0
        return max(2, words, spaceless)
    }

    /// The steps of a pass, in chanting order. "listen" and "together" have no gaps; in "mine" every second item
    /// (the 2nd, 4th, ...) is a gap. Every item is said in every pass.
    static func sequence(_ items: [LangChantItem], pass: LangChantPass) -> [LangChantStep] {
        items.enumerated().map { (index, item) in
            let gap = pass == .mine && index % 2 == 1
            return LangChantStep(index: index, key: item.key, gap: gap, beats: gap ? gapBeats(item) : 0)
        }
    }
}

// MARK: - The beat

/// What makes the ticks. The app uses `LangChantTone`; tests count calls instead.
protocol LangChantSound: AnyObject {
    /// One soft tick; `accent` for the first of every four. False when nothing could sound.
    @discardableResult func tick(accent: Bool) -> Bool
    /// One low tap for the drum pad.
    @discardableResult func drum() -> Bool
    /// Stops everything that is sounding.
    func silence()
    /// Stops everything and gives the audio back to the device; nothing sounds after it.
    func close()
}

/// Short ticks made in code with the system audio engine. No sound files. When the engine cannot start, every
/// call still works; there is just no sound.
final class LangChantTone: LangChantSound {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var closed = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)
    private var buffers: [String: AVAudioPCMBuffer] = [:]

    private func ready() -> AVAudioPlayerNode? {
        if closed { return nil }
        if let engine = engine, let player = player, engine.isRunning { return player }
        guard let format = format else { return nil }
        let engine = self.engine ?? AVAudioEngine()
        let player = self.player ?? AVAudioPlayerNode()
        if self.engine == nil {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            self.engine = engine
            self.player = player
        }
        do { try engine.start() } catch { return nil }
        return player
    }

    private func buffer(freq: Double, peak: Float, length: Double, triangle: Bool) -> AVAudioPCMBuffer? {
        let name = "\(freq)-\(peak)-\(length)-\(triangle)"
        if let made = buffers[name] { return made }
        guard let format = format else { return nil }
        let rate = format.sampleRate
        let frames = AVAudioFrameCount(max(1, Int(rate * length)))
        guard let made = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = made.floatChannelData?[0] else { return nil }
        made.frameLength = frames
        let attack = 0.008
        for i in 0..<Int(frames) {
            let time = Double(i) / rate
            let phase = (time * freq).truncatingRemainder(dividingBy: 1)
            let wave = triangle ? (4 * abs(phase - 0.5) - 1) : sin(2 * Double.pi * phase)
            let envelope = time < attack ? time / attack : exp(-6 * (time - attack) / max(0.001, length - attack))
            samples[i] = Float(wave * envelope) * peak
        }
        buffers[name] = made
        return made
    }

    private func play(freq: Double, peak: Float, length: Double, triangle: Bool = false) -> Bool {
        guard let player = ready(), let sound = buffer(freq: freq, peak: peak, length: length, triangle: triangle) else { return false }
        player.scheduleBuffer(sound, completionHandler: nil)
        if !player.isPlaying { player.play() }
        return true
    }

    @discardableResult func tick(accent: Bool) -> Bool { play(freq: accent ? 660 : 520, peak: 0.12, length: 0.07) }
    @discardableResult func drum() -> Bool { play(freq: 165, peak: 0.2, length: 0.13, triangle: true) }
    func silence() { player?.stop() }

    func close() {
        closed = true
        player?.stop()
        engine?.stop()
        if let engine = engine, let player = player { engine.detach(player) }
        engine = nil
        player = nil
        buffers = [:]
    }

    deinit { close() }
}

/// The beat: a tick now, then one every `beatSeconds`, on the main thread. `wait(n)` ends n ticks from now (at once
/// when the beat is not running); `stop()` ends every wait. Nothing here can make a pass run fast or get stuck.
final class LangChantBeat {
    private final class Waiter {
        var left: Int
        let done: CheckedContinuation<Void, Never>
        init(left: Int, done: CheckedContinuation<Void, Never>) { self.left = left; self.done = done }
    }

    let beatSeconds: Double
    private let sound: LangChantSound
    private(set) var count = 0
    private(set) var running = false
    private(set) var closed = false
    private var ticker: Task<Void, Never>?
    private var waiters: [Waiter] = []
    private var generation = 0
    /// Called on every tick (for the drum's little bounce).
    var onBeat: ((Int) -> Void)?
    /// The "Beat sound" switch. Off: no ticks and no drum sound, the chant still runs.
    var soundOn = true {
        didSet { if !soundOn { sound.silence() } }
    }

    init(beatSeconds: Double = LangChant.beatSeconds, sound: LangChantSound = LangChantTone()) {
        self.beatSeconds = max(0.001, beatSeconds)
        self.sound = sound
    }

    func start() {
        stop()
        guard !closed else { return }
        running = true
        count = 0
        generation += 1
        let mine = generation
        let nanoseconds = UInt64(beatSeconds * 1_000_000_000)
        tick()
        ticker = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: nanoseconds)
                guard let self = self, !Task.isCancelled, self.running, self.generation == mine else { return }
                self.tick()
            }
        }
    }

    func stop() {
        running = false
        generation += 1
        ticker?.cancel()
        ticker = nil
        let left = waiters
        waiters = []
        for waiter in left { waiter.done.resume() }
        sound.silence()
    }

    @MainActor
    func wait(_ beats: Int) async {
        guard running else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            waiters.append(Waiter(left: max(1, beats), done: done))
        }
    }

    @discardableResult
    func drum() -> Bool {
        guard soundOn, !closed else { return false }
        return sound.drum()
    }

    func close() {
        stop()
        closed = true
        sound.close()
    }

    private func tick() {
        count += 1
        if soundOn && !closed { sound.tick(accent: count % 4 == 1) }
        var due: [Waiter] = []
        waiters = waiters.filter { waiter in
            waiter.left -= 1
            if waiter.left <= 0 { due.append(waiter); return false }
            return true
        }
        for waiter in due { waiter.done.resume() }
        onBeat?(count)
    }
}

// MARK: - The game

/// Runs the chant. Every method is called on the main thread (from the screen, or from tests on the main actor).
final class LangChantPlayer: ObservableObject {
    enum State: String { case ready, playing, done }
    enum Mark: String { case wait, lit, done }

    /// The "Beat sound" switch, remembered while the app is open.
    static var beatSoundOn = true

    let ctx: LangPlusContext
    let beat: LangChantBeat
    @Published private(set) var chant: LangChantSet?
    @Published private(set) var pass: LangChantPass?
    @Published private(set) var state: State = .ready
    @Published private(set) var current: Int?
    @Published private(set) var inGap = false
    @Published private(set) var marks: [Mark] = []
    @Published private(set) var gaps: [Int] = []
    @Published private(set) var status = ""
    @Published private(set) var nextUp: LangChantPass?
    @Published private(set) var praise: LangPlusLine?
    @Published private(set) var pulse = 0
    @Published private(set) var drumPulse = 0
    @Published private(set) var soundOn: Bool
    @Published var peeked = false
    /// The words saved as "seen" since this chant was opened.
    private(set) var seen: Set<String> = []
    private(set) var gone = false
    private var turn = 0
    private var task: Task<Void, Never>?
    private let started = Date()

    init(ctx: LangPlusContext, beatSeconds: Double = LangChant.beatSeconds, sound: LangChantSound? = nil) {
        self.ctx = ctx
        self.beat = LangChantBeat(beatSeconds: beatSeconds, sound: sound ?? LangChantTone())
        self.soundOn = LangChantPlayer.beatSoundOn
        beat.soundOn = soundOn
        beat.onBeat = { [weak self] _ in self?.drumPulse += 1 }
    }

    var chants: [LangChantSet] { LangChant.chants(ctx) }

    /// True when the English may show (a peek, or the grown-up's "always").
    var showsEnglish: Bool { ctx.code != "en" && (peeked || ctx.store.settings.peekAlways) }

    /// Opens a chant and starts its "listen" pass.
    @discardableResult
    func open(_ id: String) -> Task<Void, Never>? {
        guard !gone, let found = chants.first(where: { $0.id == id }) else { return nil }
        stopPass()
        chant = found
        seen = []
        peeked = false
        current = nil
        inGap = false
        marks = Array(repeating: .wait, count: found.items.count)
        gaps = []
        return run(.listen)
    }

    func backToChooser() {
        stopPass()
        chant = nil
        pass = nil
        state = .ready
        current = nil
        inGap = false
        marks = []
        gaps = []
        status = ""
        nextUp = nil
        praise = nil
    }

    /// Starts a pass from its beginning (any pass can be chosen at any time). Returns the running pass, for tests.
    @discardableResult
    func run(_ pass: LangChantPass) -> Task<Void, Never>? {
        guard !gone, let chant = chant else { return nil }
        stopPass()
        let mine = turn
        let steps = LangChant.sequence(chant.items, pass: pass)
        marks = Array(repeating: .wait, count: chant.items.count)
        gaps = []
        self.pass = pass
        state = .playing
        nextUp = nil
        praise = nil
        status = pass.says
        current = nil
        inGap = false
        beat.start()
        let made = Task { @MainActor [weak self] in
            for step in steps {
                guard let self = self, self.alive(mine), chant.items.indices.contains(step.index) else { return }
                let item = chant.items[step.index]
                self.marks[step.index] = .lit
                self.current = step.index
                self.inGap = step.gap
                self.pulse += 1
                if step.gap {
                    self.gaps.append(step.index)
                    await self.beat.wait(step.beats) // the child's turn: silent, only the dots or swatch showing
                    guard self.alive(mine) else { return }
                    self.inGap = false               // then the answer, written and said
                }
                self.note(item)
                let spoke = await self.speak(item.key ?? item.t)
                guard self.alive(mine) else { return }
                await self.beat.wait(spoke ? 1 : LangChant.quietBeats) // on to the next beat
                guard self.alive(mine) else { return }
                self.marks[step.index] = .done
            }
            self?.finish(pass, turn: mine)
        }
        task = made
        return made
    }

    /// A tile tapped when no pass is playing: shows the word and says it.
    func tap(_ index: Int) {
        guard !gone, state != .playing, let chant = chant, chant.items.indices.contains(index) else { return }
        let item = chant.items[index]
        current = index
        inGap = false
        note(item)
        if ctx.hasVoice { ctx.say(item.key ?? item.t) }
    }

    func drum() {
        beat.drum()
        drumPulse += 1
    }

    func toggleSound() {
        soundOn.toggle()
        LangChantPlayer.beatSoundOn = soundOn
        beat.soundOn = soundOn
    }

    /// Leaving: everything stops, the audio is given back, the time is added. Safe to call twice.
    func leave() {
        guard !gone else { return }
        gone = true
        stopPass()
        beat.close()
        let seconds = min(LangChant.maxSeconds, Int(Date().timeIntervalSince(started).rounded()))
        if seconds > 0 { ctx.store.addTime(ctx.code, seconds: seconds) }
    }

    // A word is saved as "seen" once each time a chant is opened; a line of the rhyme is never saved.
    private func note(_ item: LangChantItem) {
        guard let key = item.key, !seen.contains(key) else { return }
        seen.insert(key)
        _ = ctx.store.record(ctx.code, key, skill: .l, result: .seen)
    }

    // Says a word and waits for it to end. With no voice for the language nothing is said (never another voice).
    @MainActor
    private func speak(_ text: String) async -> Bool {
        guard ctx.hasVoice else { return false }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            ctx.say(text) { done.resume() }
        }
        return true
    }

    private func alive(_ mine: Int) -> Bool { !gone && mine == turn }

    private func finish(_ pass: LangChantPass, turn mine: Int) {
        guard alive(mine) else { return }
        beat.stop()
        state = .done
        status = pass.after
        nextUp = pass.next
        if pass == .mine {
            let lines = (ctx.plus?.praise ?? []).filter { !$0.t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if let line = lines.randomElement() {
                praise = line
                if ctx.hasVoice { ctx.say(line.t) }
            }
        }
    }

    private func stopPass() {
        turn += 1
        task?.cancel()
        task = nil
        beat.stop()
        ctx.stopSaying()
    }
}

// MARK: - The screen

struct LangChantView: View {
    @ObservedObject var ctx: LangPlusContext
    @StateObject private var player: LangChantPlayer
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var deviceReduceMotion

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        _player = StateObject(wrappedValue: LangChantPlayer(ctx: ctx))
    }

    private var calm: Bool { ctx.reduceMotion || deviceReduceMotion }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let chant = player.chant {
                    playScreen(chant)
                } else {
                    chooser
                }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(16)
            .padding(.bottom, 32)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.sheet.ignoresSafeArea())
        .onDisappear { player.leave() }
    }

    // MARK: Chooser

    private var chooser: some View {
        let list = player.chants
        return VStack(spacing: 16) {
            Text(LangChant.title)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(list.isEmpty ? "There is nothing to chant in this language yet." : "Which chant shall we do?")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(list) { chant in
                    Button {
                        player.open(chant.id)
                    } label: {
                        VStack(spacing: 8) {
                            ctx.picture(chant.icon, size: 64)
                            Text(chant.title).font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 130)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.5), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chant.title) chant")
                }
            }
            if !ctx.hasVoice { grownUpNote }
            quietButton("Back") { ctx.close() }
        }
    }

    private var grownUpNote: some View {
        Text(LangChant.grownUpLine)
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Playing

    private func playScreen(_ chant: LangChantSet) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    player.backToChooser()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .frame(width: 48, height: 48)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to the chants")
                Text("\(chant.title) chant")
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            passButtons
            nowShowing(chant)
            if !ctx.hasVoice { grownUpNote }
            tiles(chant)
            tools
            VStack(spacing: 6) {
                if let line = player.praise {
                    LanguageTargetText(text: line.t, pack: ctx.content, font: .title3.bold(), centered: true)
                }
                Text(player.status)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
        .onChange(of: player.status) { _, text in
            if !text.isEmpty { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }

    /// The three parts. They always run from left to right, in every language.
    private var passButtons: some View {
        HStack(spacing: 8) {
            ForEach(Array(LangChantPass.allCases.enumerated()), id: \.element) { position, pass in
                let on = player.pass == pass && player.state != .ready
                let next = player.nextUp == pass
                Button {
                    player.run(pass)
                } label: {
                    Text("\(position + 1) \(pass.name)\(next ? " ▶" : "")")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(on ? palette.card : Color.white)
                        .background(on ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white, lineWidth: next ? 4 : 2))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityHint(next ? "Next" : "")
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// The big middle of the screen: the picture and the word being chanted. In a gap only the picture shows.
    private func nowShowing(_ chant: LangChantSet) -> some View {
        VStack(spacing: 8) {
            if let index = player.current, chant.items.indices.contains(index) {
                let item = chant.items[index]
                let hideWord = player.inGap && item.key != nil // a line has no picture to go on, so its words stay
                if let key = item.key {
                    ctx.picture(key, size: 120)
                } else if !item.icon.isEmpty {
                    ctx.picture(item.icon, size: 120)
                }
                if !hideWord {
                    LanguageTargetText(text: item.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                    LanguageRomanised(text: item.tr, centered: true)
                    if !ctx.hasVoice || !item.tr.isEmpty { LanguageSayGuide(say: item.say, centered: true) }
                }
                if player.inGap {
                    yourTurn
                }
                if player.showsEnglish && !item.en.isEmpty && !hideWord {
                    Text(item.en)
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private var yourTurn: some View {
        let prompt = ctx.plus?.prompt("yourTurn")
        return HStack(spacing: 6) {
            Image(systemName: "star.fill").accessibilityHidden(true)
            if let prompt = prompt, !prompt.t.isEmpty {
                Text(LanguagePack.attributed(prompt.t, code: ctx.code))
            } else {
                Text("Your turn!")
            }
        }
        .font(.title3.bold())
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .overlay(Capsule().stroke(Color.white, style: StrokeStyle(lineWidth: 3, dash: [6, 4])))
    }

    /// The row of words. For Hebrew it runs right to left; the pictures themselves are never mirrored.
    private func tiles(_ chant: LangChantSet) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: chant.id == "rhyme" ? 260 : 64), spacing: 8)], spacing: 8) {
            ForEach(chant.items) { item in
                tile(item)
            }
        }
        .environment(\.layoutDirection, ctx.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    private func tile(_ item: LangChantItem) -> some View {
        let mark = player.marks.indices.contains(item.index) ? player.marks[item.index] : .wait
        let lit = mark == .lit
        let dashed = lit && player.inGap
        return Button {
            player.tap(item.index)
        } label: {
            Group {
                if let key = item.key {
                    ctx.picture(key, size: 48)
                } else {
                    LanguageTargetText(text: item.t, pack: ctx.content, font: .body.weight(.semibold))
                        .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(4)
            .background(lit ? Color.white.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(mark == .wait ? Color.clear : (lit ? Color.white : Color.white.opacity(0.4)),
                            style: StrokeStyle(lineWidth: 3, dash: dashed ? [6, 4] : []))
            )
            .opacity(mark == .wait ? 0.45 : 1)
            .modifier(LangChantBounce(trigger: lit ? player.pulse : 0, active: !calm && lit))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LanguagePack.attributed(item.t, code: ctx.code)))
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    private var tools: some View {
        HStack(spacing: 12) {
            Button {
                player.drum()
                if !calm { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
            } label: {
                Text("🥁")
                    .font(.system(size: 40))
                    .frame(width: 96, height: 96)
                    .background(Color.white.opacity(0.22), in: Circle())
                    .modifier(LangChantBounce(trigger: player.drumPulse, active: !calm))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Drum. Tap the beat.")
            VStack(spacing: 10) {
                Button {
                    player.toggleSound()
                } label: {
                    Text(player.soundOn ? "Beat sound: on" : "Beat sound: off")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .overlay(Capsule().stroke(Color.white.opacity(0.6), lineWidth: 2))
                }
                .buttonStyle(.plain)
                if ctx.code != "en" && !ctx.store.settings.peekAlways {
                    Button {
                        player.peeked.toggle()
                    } label: {
                        Label(player.peeked ? "Hide the English" : "Peek at the English", systemImage: "eye.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .overlay(Capsule().stroke(Color.white.opacity(0.6), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 24)
                .frame(minHeight: 52)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A small bounce each time `trigger` changes; nothing at all when not `active` (reduced motion).
struct LangChantBounce: ViewModifier {
    var trigger: Int
    var active: Bool

    func body(content: Content) -> some View {
        if active {
            content.phaseAnimator([1.0, 1.08, 1.0], trigger: trigger) { view, scale in
                view.scaleEffect(scale)
            } animation: { _ in .easeOut(duration: 0.14) }
        } else {
            content
        }
    }
}
