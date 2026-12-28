import SwiftUI
import AVFoundation
import Speech

// Language Animals "plus": the one object every feature is given. It wraps the first version's language
// pack (LanguagePack), the progress store, the voice and, when a grown-up has turned it on, the
// speaking helper (SpeechCoach). Features use this and nothing else: they never read UserDefaults,
// the bundle or the microphone themselves.

// MARK: - The plus content file

/// A line in the plus file: words in the language, their English, a sound guide and (for Russian and
/// Hebrew) the spelling in Latin letters. Every field may be missing.
struct LangPlusLine: Decodable, Equatable {
    var t: String = ""
    var en: String = ""
    var say: String = ""
    var tr: String = ""

    init(t: String = "", en: String = "", say: String = "", tr: String = "") {
        self.t = t
        self.en = en
        self.say = say
        self.tr = tr
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        t = c.langString("t") ?? ""
        en = c.langString("en") ?? ""
        say = c.langString("say") ?? ""
        tr = c.langString("tr") ?? ""
    }
}

/// A "Frog says" command. `word` links to a word card ("w:hops") or is empty.
struct LangPlusCommand: Decodable, Equatable, Identifiable {
    var id: String = ""
    var t: String = ""
    var en: String = ""
    var say: String = ""
    var tr: String = ""
    var word: String = ""

    init(id: String = "", t: String = "", en: String = "", say: String = "", tr: String = "", word: String = "") {
        self.id = id
        self.t = t
        self.en = en
        self.say = say
        self.tr = tr
        self.word = word
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        t = c.langString("t") ?? ""
        en = c.langString("en") ?? ""
        say = c.langString("say") ?? ""
        tr = c.langString("tr") ?? ""
        word = c.langString("word") ?? ""
    }
}

/// A special sound or letter of the language, with word cards that contain it.
struct LangPlusSound: Decodable, Equatable, Identifiable {
    var id: String = ""
    var letters: String = ""
    /// "ny in canyon".
    var like: String = ""
    /// Word keys ("w:...").
    var words: [String] = []

    init(id: String = "", letters: String = "", like: String = "", words: [String] = []) {
        self.id = id
        self.letters = letters
        self.like = like
        self.words = words
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        letters = c.langString("letters") ?? ""
        like = c.langString("like") ?? ""
        let list: [LangLossy<String>]? = try? c.decodeIfPresent([LangLossy<String>].self, forKey: LangKey("words"))
        words = (list ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
    }
}

struct LangPlusPage: Decodable, Equatable {
    var t: String = ""
    var en: String = ""
    var say: String = ""
    var tr: String = ""
    /// An icon spec such as "animal:golden:6".
    var picture: String = ""
    /// Word keys ("w:...").
    var words: [String] = []

    init(t: String = "", en: String = "", say: String = "", tr: String = "", picture: String = "", words: [String] = []) {
        self.t = t
        self.en = en
        self.say = say
        self.tr = tr
        self.picture = picture
        self.words = words
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        t = c.langString("t") ?? ""
        en = c.langString("en") ?? ""
        say = c.langString("say") ?? ""
        tr = c.langString("tr") ?? ""
        picture = c.langString("picture") ?? ""
        let list: [LangLossy<String>]? = try? c.decodeIfPresent([LangLossy<String>].self, forKey: LangKey("words"))
        words = (list ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
    }
}

struct LangPlusStory: Decodable, Equatable, Identifiable {
    var id: String = ""
    var title = LangPlusLine()
    var pages: [LangPlusPage] = []

    init(id: String = "", title: LangPlusLine = LangPlusLine(), pages: [LangPlusPage] = []) {
        self.id = id
        self.title = title
        self.pages = pages
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        id = c.langString("id") ?? ""
        let decodedTitle: LangPlusLine? = try? c.decodeIfPresent(LangPlusLine.self, forKey: LangKey("title"))
        title = decodedTitle ?? LangPlusLine()
        let list: [LangLossy<LangPlusPage>]? = try? c.decodeIfPresent([LangLossy<LangPlusPage>].self, forKey: LangKey("pages"))
        pages = (list ?? []).compactMap { $0.value }.filter { !$0.t.isEmpty }
    }
}

/// The plus file for one language: WeatherFrog/Animals/lang-<code>-plus.json. Everything is optional;
/// lines with no words in the language are dropped, so a half-written file simply gives less.
struct LangPlusContent: Decodable, Equatable {
    var version: Int = 1
    var code: String = ""
    var praise: [LangPlusLine] = []
    var prompts: [String: LangPlusLine] = [:]
    var commands: [LangPlusCommand] = []
    var sounds: [LangPlusSound] = []
    var chant: [LangPlusLine] = []
    /// Animal ids that must not be used in a "does" sentence.
    var noAction: [String] = []
    var stories: [LangPlusStory] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        version = c.langInt("version") ?? 1
        code = c.langString("code") ?? ""

        let decodedPraise: [LangLossy<LangPlusLine>]? = try? c.decodeIfPresent([LangLossy<LangPlusLine>].self, forKey: LangKey("praise"))
        praise = (decodedPraise ?? []).compactMap { $0.value }.filter { !$0.t.isEmpty }

        let decodedPrompts: [String: LangLossy<LangPlusLine>]? =
            try? c.decodeIfPresent([String: LangLossy<LangPlusLine>].self, forKey: LangKey("prompts"))
        var kept: [String: LangPlusLine] = [:]
        for (name, entry) in decodedPrompts ?? [:] {
            if let line = entry.value, !line.t.isEmpty { kept[name] = line }
        }
        prompts = kept

        let decodedCommands: [LangLossy<LangPlusCommand>]? =
            try? c.decodeIfPresent([LangLossy<LangPlusCommand>].self, forKey: LangKey("commands"))
        commands = (decodedCommands ?? []).compactMap { $0.value }.filter { !$0.id.isEmpty && !$0.t.isEmpty }

        let decodedSounds: [LangLossy<LangPlusSound>]? =
            try? c.decodeIfPresent([LangLossy<LangPlusSound>].self, forKey: LangKey("sounds"))
        sounds = (decodedSounds ?? []).compactMap { $0.value }.filter { !$0.id.isEmpty && !$0.letters.isEmpty }

        let decodedChant: [LangLossy<LangPlusLine>]? = try? c.decodeIfPresent([LangLossy<LangPlusLine>].self, forKey: LangKey("chant"))
        chant = (decodedChant ?? []).compactMap { $0.value }.filter { !$0.t.isEmpty }

        let decodedNoAction: [LangLossy<String>]? = try? c.decodeIfPresent([LangLossy<String>].self, forKey: LangKey("noAction"))
        noAction = (decodedNoAction ?? []).compactMap { $0.value }.filter { !$0.isEmpty }

        let decodedStories: [LangLossy<LangPlusStory>]? =
            try? c.decodeIfPresent([LangLossy<LangPlusStory>].self, forKey: LangKey("stories"))
        stories = (decodedStories ?? []).compactMap { $0.value }.filter { !$0.id.isEmpty && !$0.pages.isEmpty }
    }

    /// Reads a plus file. Gives nil for anything that is not a JSON object.
    static func decode(_ data: Data) -> LangPlusContent? {
        try? JSONDecoder().decode(LangPlusContent.self, from: data)
    }

    /// The plus file for a language from the app bundle (lang-<code>-plus.json), or nil when there is none.
    static func load(code: String, bundle: Bundle = .main) -> LangPlusContent? {
        guard !code.isEmpty,
              let url = bundle.url(forResource: "lang-\(code)-plus", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    func prompt(_ name: String) -> LangPlusLine? {
        prompts[name]
    }

    func command(id: String) -> LangPlusCommand? {
        commands.first { $0.id == id }
    }

    func sound(id: String) -> LangPlusSound? {
        sounds.first { $0.id == id }
    }
}

// MARK: - What the context hands out

/// One thing that can be learned, whatever kind it is. `key` is "w:<word id>", "a:<animal id>",
/// "m:<mood id>", "c:<command id>" or "s:<sound id>".
struct LangEntry: Equatable, Identifiable {
    var key: String
    /// In the language being learned.
    var t: String
    /// In Latin letters (Russian, Hebrew); empty otherwise.
    var tr: String
    var en: String
    /// A sound guide a grown-up can read aloud.
    var say: String
    /// An icon spec ("wx:sun", "animal:golden:6", "land:choco", "swatch:#f08a24", "dots:3"), or empty
    /// for a letter tile.
    var icon: String
    /// The word's group id; "animals", "moods", "commands" or "sounds" for the other kinds.
    var group: String

    var id: String { key }
    /// "w", "a", "m", "c" or "s".
    var kind: String { LangPlusContext.kind(of: key) }
    var hasPicture: Bool { LanguageIcon.parse(icon) != .letter }
}

/// Today's weather, as the features need it.
struct LangWeatherNow: Equatable {
    /// A mood id as in the language file: sunny, clearNight, cloudy, foggy, rainy, stormy, snowy, windy, hot, cold.
    var mood: String = "sunny"
    var isDay: Bool = true
    /// Degrees Celsius, or nil when there is no forecast yet.
    var tempC: Double? = nil
}

enum LangSpeechMode: String, Equatable {
    /// The device listens for the word (on this device only).
    case asr
    /// The device records so the child can hear themselves; nothing is judged.
    case compare
    /// No microphone: the child says it out loud and nothing is recorded.
    case off
}

/// What a speaking try gave. Stars: 0 nothing heard, 1 heard a try, 2 close, 3 matched.
/// In `compare` mode the stars are never more than 1.
struct LangSpeechAttempt: Equatable {
    var mode: LangSpeechMode
    var stars: Int
    /// What the device thought it heard. For the grown-up area only: never show it to the child as a correction.
    var heard: String
}

// MARK: - The voice

/// Says words with a system voice of the language being learned and tells the caller when it has finished.
/// It never speaks with another language's voice: with no matching voice it says nothing.
final class LangVoice: NSObject, AVSpeechSynthesizerDelegate {
    static let normalRate: Float = 0.45
    static let slowRate: Float = 0.3

    private let synthesizer = AVSpeechSynthesizer()
    /// Who is waiting, by utterance. The utterance itself is held too, so while it waits no new utterance
    /// can be made at the same address (a late "finished" for an old one would otherwise end a new one).
    private var finishers: [ObjectIdentifier: (utterance: AVSpeechUtterance, finished: () -> Void)] = [:]
    private var sessionReady = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    deinit {
        // Nobody is left waiting when the voice goes away.
        for entry in finishers.values { entry.finished() }
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    /// Stops whatever is being said and starts `text`. `finished` is called on the main thread exactly
    /// once, when the words end or are cut off.
    func say(_ text: String, voice: AVSpeechSynthesisVoice, slow: Bool, finished: (() -> Void)?) {
        stop()
        let speakable = LanguagePack.speakable(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !speakable.isEmpty else {
            finished?()
            return
        }
        if !sessionReady {
            // Play even when the ring switch is off, as the first version's speaking helper does.
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                try? session.setCategory(.playback, mode: .default, options: [])
            }
            try? session.setActive(true)
            sessionReady = true
        }
        let utterance = AVSpeechUtterance(string: speakable)
        utterance.voice = voice
        utterance.rate = slow ? LangVoice.slowRate : LangVoice.normalRate
        if let finished = finished {
            finishers[ObjectIdentifier(utterance)] = (utterance: utterance, finished: finished)
            watch(utterance, waited: 0, limit: LangVoice.longestWait(for: speakable, slow: slow))
        }
        synthesizer.speak(utterance)
    }

    /// The longest a line may take before the voice is treated as stuck, in seconds: far more than any voice needs.
    static func longestWait(for text: String, slow: Bool) -> Double {
        20 + Double(text.count) * (slow ? 1.0 : 0.6)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        // Anything waiting is told at once, so no round is left hanging.
        let waiting = finishers
        finishers = [:]
        for entry in waiting.values { entry.finished() }
    }

    /// Calls the finisher once and forgets it, only when it still belongs to this utterance.
    private func end(_ utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        guard let entry = finishers[id], entry.utterance === utterance else { return }
        finishers[id] = nil
        entry.finished()
    }

    /// The system voice now and then never says that it has finished (an interruption such as a phone call,
    /// a voice that failed to load). A lesson waiting for it would then wait for ever. So: once the voice
    /// has gone quiet, or after `limit` seconds in all, the waiting code is told the words have ended.
    private func watch(_ utterance: AVSpeechUtterance, waited: Double, limit: Double) {
        let step = waited == 0 ? 4.0 : 1.5
        DispatchQueue.main.asyncAfter(deadline: .now() + step) { [weak self] in
            guard let self = self, let entry = self.finishers[ObjectIdentifier(utterance)], entry.utterance === utterance else { return }
            let total = waited + step
            if self.synthesizer.isSpeaking && total < limit {
                self.watch(utterance, waited: total, limit: limit)
                return
            }
            if self.synthesizer.isSpeaking { self.synthesizer.stopSpeaking(at: .immediate) }
            self.end(utterance)
        }
    }

    private func ended(_ utterance: AVSpeechUtterance) {
        // The utterance is held by this block until it runs, so its address cannot be reused meanwhile.
        DispatchQueue.main.async { [weak self] in
            self?.end(utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(utterance)
    }
}

// MARK: - Speaking practice

/// Speaking practice, wrapped around the first version's SpeechCoach. The microphone is used only when a
/// grown-up has turned it on (settings.mic); recognition is on this device or not at all; the recording
/// stays in memory and is dropped by `endRound()`.
final class LangSpeech {
    let coach: SpeechCoach
    private let code: String
    private let voices: [String]
    private let store: LangProgressStore
    private var recognitionChecked = false
    private var recognitionOnDevice = false
    /// Set by `endRound()` and `stopEverything()`: a try that was listening then was ended on purpose.
    private var endedDuringTry = false
    /// Set by the context, so its own voice goes quiet before the microphone opens.
    var beforeListening: () -> Void = {}
    /// Set by the context: turns "w:rain" into its words.
    var textFor: (String) -> String = { $0 }

    @MainActor
    init(code: String, voices: [String], store: LangProgressStore) {
        self.coach = SpeechCoach()
        self.code = code
        self.voices = voices
        self.store = store
    }

    private static func hasUsageDescription(_ name: String) -> Bool {
        guard let text = Bundle.main.object(forInfoDictionaryKey: name) as? String else { return false }
        return !text.isEmpty
    }

    /// Forget what was found out about this device's recogniser, so it is looked up again.
    func refresh() {
        recognitionChecked = false
    }

    /// "off" unless a grown-up has turned the microphone on (and the app may use it); "asr" only when this
    /// device says, now, that it can recognise this language without sending sound anywhere; otherwise "compare".
    func mode() -> LangSpeechMode {
        guard store.settings.mic else { return .off }
        guard LangSpeech.hasUsageDescription("NSMicrophoneUsageDescription") else { return .off }
        if AVAudioApplication.shared.recordPermission == .denied { return .off }
        guard LangSpeech.hasUsageDescription("NSSpeechRecognitionUsageDescription") else { return .compare }
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .denied || status == .restricted { return .compare }
        if !recognitionChecked {
            let locales = PronunciationScore.recognitionLocales(for: code)
            recognitionOnDevice = !locales.isEmpty && SpeechCoach.onDeviceRecognizer(for: locales) != nil
            recognitionChecked = true
        }
        return recognitionOnDevice ? .asr : .compare
    }

    /// Listens to one try at a word (pass its key) or at any text. Shows the system's microphone question
    /// the first time. With the microphone off, or refused, it gives mode "off" and no stars.
    @MainActor
    func attempt(_ textOrKey: String) async -> LangSpeechAttempt {
        let wanted = mode()
        guard wanted != .off else { return LangSpeechAttempt(mode: .off, stars: 0, heard: "") }
        let target = textFor(textOrKey)
        guard !target.isEmpty else { return LangSpeechAttempt(mode: wanted, stars: 0, heard: "") }
        beforeListening()
        let locales = wanted == .asr ? PronunciationScore.recognitionLocales(for: code) : []
        endedDuringTry = false
        await coach.listen(target: target, languageCode: code, localeCandidates: locales, modelVoices: voices,
                           speakingEnabled: true)
        guard coach.state == .result, let result = coach.attempt else {
            switch coach.state {
            case .off, .denied, .unavailable:
                // The microphone was refused or is missing: no recording was made.
                return LangSpeechAttempt(mode: .off, stars: 0, heard: "")
            default:
                // The round ended or the screen closed while listening: as before, no try is counted.
                if endedDuringTry { return LangSpeechAttempt(mode: .off, stars: 0, heard: "") }
                // Cut short (a phone call, Control Center pulled down, the app sent to the background) or
                // another try already listening: nothing was heard this time, but the microphone still works.
                // "Off" here would turn speaking off for the rest of the visit.
                return LangSpeechAttempt(mode: wanted, stars: 0, heard: "")
            }
        }
        switch result.kind {
        case .recognised:
            if result.wasTooQuiet { return LangSpeechAttempt(mode: .asr, stars: 0, heard: "") }
            let stars = min(3, max(1, result.score?.stars ?? 1))
            return LangSpeechAttempt(mode: .asr, stars: stars, heard: result.heard)
        case .compareOnly:
            return LangSpeechAttempt(mode: .compare, stars: result.wasTooQuiet ? 0 : 1, heard: "")
        }
    }

    /// Plays the child's last try. False when there is none.
    @MainActor
    @discardableResult
    func playback() -> Bool {
        coach.playBack()
    }

    /// The model voice, then the child's own try straight after.
    @MainActor
    @discardableResult
    func playModelThenMine(_ textOrKey: String) -> Bool {
        beforeListening()
        return coach.playModelThenMine(LanguagePack.speakable(textFor(textOrKey)), languageVoices: voices)
    }

    /// Ends listening early (the child tapped the microphone again).
    @MainActor
    func stopListening() {
        coach.stopListening()
    }

    /// Drops the recording. Call when a round ends.
    @MainActor
    func endRound() {
        endedDuringTry = true
        coach.reset()
    }

    /// Stops the microphone and every sound, and drops the recording. Call when the screen closes.
    @MainActor
    func stopEverything() {
        endedDuringTry = true
        coach.stopEverything()
    }
}

// MARK: - The context

final class LangPlusContext: ObservableObject {
    let code: String
    /// "ltr" or "rtl".
    let dir: String
    /// The first version's content for this language (lang-<code>.json).
    let content: LanguagePack
    /// The plus file, or nil when the language has none yet.
    let plus: LangPlusContent?
    let store: LangProgressStore
    /// Speaking practice, or nil when there is no speaking helper. Ask `speech?.mode()` before using it.
    let speech: LangSpeech?
    @Published var weather: LangWeatherNow
    /// The ids of today's animals, in the order the app shows them.
    @Published var animalsToday: [String]
    @Published var reduceMotion: Bool
    /// What `close()` does. The hub sets this when it opens a feature.
    var onClose: () -> Void = {}
    /// The features on offer, so one feature can ask another for a round (see `feature(_:)`).
    var features: [LangFeature] = LangPlusRegistry.all

    private let voiceLookup: (LanguagePack) -> AVSpeechSynthesisVoice?
    private var voiceChecked = false
    private var foundVoice: AVSpeechSynthesisVoice?
    private let voice = LangVoice()
    private var entries: [String: LangEntry] = [:]
    private var order: [String: [String]] = [:]

    /// - Parameters:
    ///   - plus: the plus file. When nil, lang-<code>-plus.json is read from the bundle (nil when missing)
    ///     unless `loadsPlus` is false.
    ///   - animalOrder: animal ids in display order; leave out to use animals.json.
    ///   - voiceLookup: finds the system voice; tests pass `{ _ in nil }`.
    init(pack: LanguagePack,
         plus: LangPlusContent? = nil,
         loadsPlus: Bool = true,
         store: LangProgressStore = .shared,
         weather: LangWeatherNow = LangWeatherNow(),
         animalsToday: [String] = [],
         reduceMotion: Bool = false,
         speech: LangSpeech? = nil,
         animalOrder: [String]? = nil,
         voiceLookup: @escaping (LanguagePack) -> AVSpeechSynthesisVoice? = LangPlusContext.systemVoice) {
        self.code = pack.code
        self.dir = pack.isRightToLeft ? "rtl" : "ltr"
        self.content = pack
        if let given = plus {
            self.plus = given
        } else {
            self.plus = loadsPlus ? LangPlusContent.load(code: pack.code) : nil
        }
        self.store = store
        self.speech = speech
        self.weather = weather
        self.animalsToday = animalsToday
        self.reduceMotion = reduceMotion
        self.voiceLookup = voiceLookup
        buildIndex(animalOrder: animalOrder ?? AnimalLibrary.all.map { $0.id })
        speech?.beforeListening = { [weak self] in self?.stopSaying() }
        speech?.textFor = { [weak self] value in self?.text(for: value) ?? value }
    }

    /// The usual way to make a context in the app: with the speaking helper. The microphone stays off
    /// until a grown-up turns it on.
    @MainActor
    static func make(pack: LanguagePack,
                     store: LangProgressStore = .shared,
                     weather: LangWeatherNow = LangWeatherNow(),
                     animalsToday: [String] = [],
                     reduceMotion: Bool = false) -> LangPlusContext {
        let speech = LangSpeech(code: pack.code, voices: voiceCodes(for: pack), store: store)
        return LangPlusContext(pack: pack, store: store, weather: weather, animalsToday: animalsToday,
                               reduceMotion: reduceMotion, speech: speech)
    }

    var isRightToLeft: Bool { dir == "rtl" }

    /// The language's name in English ("Spanish").
    var languageName: String { content.language.en }

    // MARK: Items

    static func wordKey(_ id: String) -> String { "w:" + id }
    static func animalKey(_ id: String) -> String { "a:" + id }
    static func moodKey(_ id: String) -> String { "m:" + id }
    static func commandKey(_ id: String) -> String { "c:" + id }
    static func soundKey(_ id: String) -> String { "s:" + id }

    /// "w", "a", "m", "c" or "s"; empty when the text is not a key.
    static func kind(of key: String) -> String {
        let parts = key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 1, !parts[1].isEmpty else { return "" }
        let kind = String(parts[0])
        return ["w", "a", "m", "c", "s"].contains(kind) ? kind : ""
    }

    /// The part of a key after the colon ("w:rain" gives "rain").
    static func itemID(of key: String) -> String {
        guard !kind(of: key).isEmpty else { return key }
        return String(key.dropFirst(2))
    }

    /// The weather sign for a mood, as an icon spec.
    static func moodIcon(_ mood: String) -> String {
        switch mood {
        case "sunny": return "wx:sun"
        case "clearNight": return "wx:moon"
        case "cloudy": return "wx:cloud"
        case "foggy": return "wx:fog"
        case "rainy": return "wx:rain"
        case "stormy": return "wx:storm"
        case "snowy": return "wx:snow"
        case "windy": return "wx:wind"
        case "hot": return "wx:hot"
        case "cold": return "wx:cold"
        default: return ""
        }
    }

    private func buildIndex(animalOrder: [String]) {
        var words: [String] = []
        for word in content.words {
            let key = LangPlusContext.wordKey(word.id)
            guard entries[key] == nil else { continue }
            entries[key] = LangEntry(key: key, t: word.t, tr: word.tr, en: word.en, say: word.say, icon: word.icon, group: word.group)
            words.append(key)
        }
        order["w"] = words

        var animals: [String] = []
        // The file keeps animals by id, so their order comes from the app's own list; any others follow by name.
        let listed = animalOrder.filter { content.animals[$0] != nil }
        let others = content.animals.keys.filter { !listed.contains($0) }.sorted()
        for id in listed + others {
            guard let name = content.animals[id] else { continue }
            let key = LangPlusContext.animalKey(id)
            guard entries[key] == nil else { continue }
            entries[key] = LangEntry(key: key, t: name.t, tr: name.tr, en: name.en, say: name.say, icon: "animal:" + id, group: "animals")
            animals.append(key)
        }
        order["a"] = animals

        var moods: [String] = []
        for mood in FrogMood.allCases {
            guard let sentence = content.moodSentence(mood.rawValue) else { continue }
            let key = LangPlusContext.moodKey(mood.rawValue)
            entries[key] = LangEntry(key: key, t: sentence.t, tr: sentence.tr, en: sentence.en, say: sentence.say,
                                     icon: LangPlusContext.moodIcon(mood.rawValue), group: "moods")
            moods.append(key)
        }
        order["m"] = moods

        var commands: [String] = []
        for command in plus?.commands ?? [] {
            let key = LangPlusContext.commandKey(command.id)
            guard entries[key] == nil else { continue }
            entries[key] = LangEntry(key: key, t: command.t, tr: command.tr, en: command.en, say: command.say,
                                     icon: entries[command.word]?.icon ?? "", group: "commands")
            commands.append(key)
        }
        order["c"] = commands

        var sounds: [String] = []
        for sound in plus?.sounds ?? [] {
            let key = LangPlusContext.soundKey(sound.id)
            guard entries[key] == nil else { continue }
            entries[key] = LangEntry(key: key, t: sound.letters, tr: "", en: sound.like, say: sound.like, icon: "", group: "sounds")
            sounds.append(key)
        }
        order["s"] = sounds
    }

    /// The item for a key, or nil when the language has no such item.
    func get(_ key: String) -> LangEntry? {
        entries[key]
    }

    /// Keys of one kind ("w", "a", "m", "c", "s"), in the content's order. For words, `group` keeps one group.
    func keys(_ kind: String, group: String? = nil) -> [String] {
        let all = order[kind] ?? []
        guard let group = group else { return all }
        return all.filter { entries[$0]?.group == group }
    }

    /// The words to say or show for a key; any other text comes back unchanged.
    func text(for textOrKey: String) -> String {
        entries[textOrKey]?.t ?? textOrKey
    }

    /// A phrase pattern ("wears", "does", "here", "almost", "yes"), or nil.
    func phrase(_ id: String) -> LanguageSentence? {
        content.phrase(id: id)
    }

    /// A kind word for a right answer, in the language: one of the plus file's praise lines, or the
    /// first version's "yes" phrase. Nil when the language has neither.
    func praise() -> LangPlusLine? {
        if let line = plus?.praise.randomElement() { return line }
        if let yes = content.phrase(id: "yes") { return LangPlusLine(t: yes.t, en: yes.en, say: yes.say, tr: yes.tr) }
        return nil
    }

    /// Another feature by its id, when it is registered and can run here.
    func feature(_ id: String) -> LangFeature? {
        features.first { $0.id == id && $0.available(self) }
    }

    // MARK: Voice

    /// The voice language codes to try, best first: the file's own list, then the bare language code.
    static func voiceCodes(for pack: LanguagePack) -> [String] {
        // Belize Kriol, Nigerian Pidgin, Egyptian Arabic and Hausa: no voice on any device, never a near one.
        if LangScript.isVoiceless(pack.code) { return [] }
        var codes = pack.language.voices
        let base = pack.code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        if !base.isEmpty && !codes.contains(base) { codes.append(base) }
        return codes
    }

    /// The system voice for a language, or nil when the device has none (always nil for Belize Kriol, Nigerian
    /// Pidgin, Egyptian Arabic and Hausa).
    static func systemVoice(_ pack: LanguagePack) -> AVSpeechSynthesisVoice? {
        SpeechCoach.voice(for: voiceCodes(for: pack))
    }

    private var voiceForLanguage: AVSpeechSynthesisVoice? {
        if !voiceChecked {
            foundVoice = voiceLookup(content)
            voiceChecked = true
        }
        return foundVoice
    }

    /// False when no system voice matches the language. Then nothing is ever read aloud: speaker
    /// buttons become sound-guide buttons and listening rounds become picture or text rounds.
    var hasVoice: Bool { voiceForLanguage != nil }

    /// Says a word (pass its key) or any text in the language. `slow` nil means the grown-up's setting.
    /// `finished` is called on the main thread when the words end; at once when there is no voice.
    func say(_ textOrKey: String, slow: Bool? = nil, finished: (() -> Void)? = nil) {
        let words = text(for: textOrKey)
        guard let voice = voiceForLanguage, !words.isEmpty else {
            if let finished = finished { DispatchQueue.main.async(execute: finished) }
            return
        }
        self.voice.say(words, voice: voice, slow: slow ?? store.settings.slow, finished: finished)
    }

    /// As `say`, for code that waits: returns when the words have ended.
    func sayAndWait(_ textOrKey: String, slow: Bool? = nil) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                self.say(textOrKey, slow: slow) { continuation.resume() }
            }
        }
    }

    func stopSaying() {
        voice.stop()
    }

    // MARK: Pictures

    /// The picture for a key or for an icon spec, `size` points square. Anything without a picture gets a
    /// coloured tile with a letter. Pictures are never mirrored.
    func picture(_ specOrKey: String, size: CGFloat) -> AnyView {
        let entry = entries[specOrKey]
        let word = LanguageWord(id: entry?.key ?? specOrKey, t: entry?.t ?? "", icon: entry?.icon ?? specOrKey)
        return AnyView(
            LanguageWordTile(word: word, size: size)
                .environment(\.layoutDirection, .leftToRight)
        )
    }

    // MARK: Leaving

    /// Leaves the feature that is open. Everything is already saved.
    func close() {
        stopSaying()
        if let speech = speech {
            Task { @MainActor in speech.stopEverything() }
        }
        onClose()
    }
}
