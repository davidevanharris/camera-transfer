import Foundation
import Combine

// Language Animals "plus": what a child has met and practised, kept on this device only (UserDefaults).
// The saved shape is the same JSON as the web app's (see the specification, section 3.2), one record per language.
// Nothing here ever throws: a missing or damaged record is read as empty, and fields this version does not
// know are kept and written back unchanged.

// MARK: - Small JSON helpers

/// A key of any name.
struct LangKey: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int? { nil }

    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(_ name: String) { stringValue = name }
}

/// Any JSON value, so fields this version does not know can be kept and written back.
enum LangJSON: Codable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case number(Double)
    case string(String)
    case array([LangJSON])
    case object([String: LangJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let value = try? c.decode(Bool.self) { self = .bool(value); return }
        if let value = try? c.decode(Int64.self) { self = .int(value); return }
        if let value = try? c.decode(Double.self) { self = .number(value); return }
        if let value = try? c.decode(String.self) { self = .string(value); return }
        if let value = try? c.decode([LangJSON].self) { self = .array(value); return }
        if let value = try? c.decode([String: LangJSON].self) { self = .object(value); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .int(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let value): return Int(clamping: value)
        case .number(let value): return value.isFinite ? Int(max(-9e15, min(9e15, value)).rounded()) : nil
        default: return nil
        }
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

/// Decodes a value, or gives nil when that one value is damaged, so one bad entry never loses the rest.
struct LangLossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension KeyedDecodingContainer where K == LangKey {
    /// A whole number that may be missing, null, written with a decimal point, or of the wrong type.
    func langInt64(_ name: String) -> Int64? {
        let key = LangKey(name)
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite {
            return Int64(max(-9e15, min(9e15, value)).rounded())
        }
        return nil
    }

    func langInt(_ name: String) -> Int? {
        langInt64(name).map { Int(clamping: $0) }
    }

    func langString(_ name: String) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: LangKey(name)) { return value }
        return nil
    }

    func langBool(_ name: String) -> Bool? {
        if let value = try? decodeIfPresent(Bool.self, forKey: LangKey(name)) { return value }
        return nil
    }

    /// Every field whose name is not in `known`, as plain JSON.
    func langExtra(known: Set<String>) -> [String: LangJSON] {
        var extra: [String: LangJSON] = [:]
        for key in allKeys where !known.contains(key.stringValue) {
            if let value = try? decode(LangJSON.self, forKey: key) { extra[key.stringValue] = value }
        }
        return extra
    }
}

extension KeyedEncodingContainer where K == LangKey {
    mutating func langEncodeExtra(_ extra: [String: LangJSON], known: Set<String>) throws {
        for (name, value) in extra where !known.contains(name) {
            try encode(value, forKey: LangKey(name))
        }
    }
}

// MARK: - Saved shapes

/// The four skills an answer can practise: l listening, r reading, s speaking, b building.
enum LangSkill: String, CaseIterable, Codable {
    case l, r, s, b
}

/// What happened in one round.
enum LangResult: String, Equatable {
    /// Right on the first try, with no hint.
    case right
    case wrong
    /// Right after a hint, a peek at the English, or a second try.
    case helped
    /// Looked at or heard; no question was asked.
    case seen
}

/// [right, total] for each skill.
struct LangSkills: Codable, Equatable {
    var l: [Int] = [0, 0]
    var r: [Int] = [0, 0]
    var s: [Int] = [0, 0]
    var b: [Int] = [0, 0]
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["l", "r", "s", "b"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        func pair(_ name: String) -> [Int] {
            let list: [LangLossy<Double>]? = try? c.decodeIfPresent([LangLossy<Double>].self, forKey: LangKey(name))
            let numbers = (list ?? []).map { entry -> Int in
                guard let value = entry.value, value.isFinite else { return 0 }
                return Int(max(0, min(9e15, value)).rounded())
            }
            return [numbers.count > 0 ? numbers[0] : 0, numbers.count > 1 ? numbers[1] : 0]
        }
        l = pair("l")
        r = pair("r")
        s = pair("s")
        b = pair("b")
        extra = c.langExtra(known: LangSkills.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(l, forKey: LangKey("l"))
        try c.encode(r, forKey: LangKey("r"))
        try c.encode(s, forKey: LangKey("s"))
        try c.encode(b, forKey: LangKey("b"))
        try c.langEncodeExtra(extra, known: LangSkills.known)
    }

    subscript(skill: LangSkill) -> [Int] {
        get {
            switch skill {
            case .l: return l
            case .r: return r
            case .s: return s
            case .b: return b
            }
        }
        set {
            switch skill {
            case .l: l = newValue
            case .r: r = newValue
            case .s: s = newValue
            case .b: b = newValue
            }
        }
    }

    mutating func add(_ skill: LangSkill, right: Bool) {
        var pair = self[skill]
        while pair.count < 2 { pair.append(0) }
        if right { pair[0] += 1 }
        pair[1] += 1
        self[skill] = pair
    }
}

/// One word, animal, mood, command or sound, as the store remembers it.
struct LangItem: Codable, Equatable {
    /// The box, 0 to 5. 0 means never met.
    var b: Int = 0
    /// When it is next ready, in milliseconds since 1970.
    var due: Int64 = 0
    /// How many times it has been looked at or heard without a question.
    var seen: Int = 0
    /// Answers that were scored.
    var n: Int = 0
    /// Answers that were right on the first try.
    var ok: Int = 0
    var lapses: Int = 0
    /// The local date ("2026-12-24") it last moved up a box.
    var up: String = ""
    /// When it was last touched, in milliseconds since 1970.
    var last: Int64 = 0
    var sk = LangSkills()
    /// Best speaking stars, 0 to 3.
    var stars: Int = 0
    /// The highest level ever drawn in the garden (written by `noteTop`). 0 until then.
    var top: Int = 0
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["b", "due", "seen", "n", "ok", "lapses", "up", "last", "sk", "stars", "top"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        b = min(5, max(0, c.langInt("b") ?? 0))
        due = max(0, c.langInt64("due") ?? 0)
        seen = max(0, c.langInt("seen") ?? 0)
        n = max(0, c.langInt("n") ?? 0)
        ok = max(0, c.langInt("ok") ?? 0)
        lapses = max(0, c.langInt("lapses") ?? 0)
        up = c.langString("up") ?? ""
        last = max(0, c.langInt64("last") ?? 0)
        let skills: LangSkills? = try? c.decodeIfPresent(LangSkills.self, forKey: LangKey("sk"))
        sk = skills ?? LangSkills()
        stars = min(3, max(0, c.langInt("stars") ?? 0))
        top = min(4, max(0, c.langInt("top") ?? 0))
        extra = c.langExtra(known: LangItem.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(b, forKey: LangKey("b"))
        try c.encode(due, forKey: LangKey("due"))
        try c.encode(seen, forKey: LangKey("seen"))
        try c.encode(n, forKey: LangKey("n"))
        try c.encode(ok, forKey: LangKey("ok"))
        try c.encode(lapses, forKey: LangKey("lapses"))
        try c.encode(up, forKey: LangKey("up"))
        try c.encode(last, forKey: LangKey("last"))
        try c.encode(sk, forKey: LangKey("sk"))
        try c.encode(stars, forKey: LangKey("stars"))
        if top > 0 { try c.encode(top, forKey: LangKey("top")) }
        try c.langEncodeExtra(extra, known: LangItem.known)
    }

    /// 0 new, 1 seed, 2 sprout, 3 bud, 4 flower.
    var level: Int { LangProgressStore.level(box: b) }
}

/// What was done on one day.
struct LangDay: Codable, Equatable {
    /// Scored answers.
    var n: Int = 0
    /// First-try right answers.
    var ok: Int = 0
    /// Items met for the first time.
    var new: Int = 0
    /// Seconds spent.
    var sec: Int = 0
    /// Speaking tries.
    var spk: Int = 0
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["n", "ok", "new", "sec", "spk"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        n = max(0, c.langInt("n") ?? 0)
        ok = max(0, c.langInt("ok") ?? 0)
        new = max(0, c.langInt("new") ?? 0)
        sec = max(0, c.langInt("sec") ?? 0)
        spk = max(0, c.langInt("spk") ?? 0)
        extra = c.langExtra(known: LangDay.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(n, forKey: LangKey("n"))
        try c.encode(ok, forKey: LangKey("ok"))
        try c.encode(new, forKey: LangKey("new"))
        try c.encode(sec, forKey: LangKey("sec"))
        try c.encode(spk, forKey: LangKey("spk"))
        try c.langEncodeExtra(extra, known: LangDay.known)
    }
}

/// Everything remembered for one language.
struct LangProgress: Codable, Equatable {
    var v: Int = 1
    var lang: String = ""
    var items: [String: LangItem] = [:]
    var days: [String: LangDay] = [:]
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["v", "lang", "items", "days"]

    init(lang: String = "") {
        self.lang = lang
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        v = c.langInt("v") ?? 1
        lang = c.langString("lang") ?? ""
        let decodedItems: [String: LangLossy<LangItem>]? =
            try? c.decodeIfPresent([String: LangLossy<LangItem>].self, forKey: LangKey("items"))
        var kept: [String: LangItem] = [:]
        for (key, entry) in decodedItems ?? [:] {
            if let item = entry.value { kept[key] = item }
        }
        items = kept
        let decodedDays: [String: LangLossy<LangDay>]? =
            try? c.decodeIfPresent([String: LangLossy<LangDay>].self, forKey: LangKey("days"))
        var keptDays: [String: LangDay] = [:]
        for (key, entry) in decodedDays ?? [:] {
            if let day = entry.value { keptDays[key] = day }
        }
        days = keptDays
        extra = c.langExtra(known: LangProgress.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(v, forKey: LangKey("v"))
        try c.encode(lang, forKey: LangKey("lang"))
        try c.encode(items, forKey: LangKey("items"))
        try c.encode(days, forKey: LangKey("days"))
        try c.langEncodeExtra(extra, known: LangProgress.known)
    }

    /// Reads a saved record. Anything that is not a record gives an empty one; never throws.
    static func decode(_ data: Data?, lang: String = "") -> LangProgress {
        guard let data = data, let decoded = try? JSONDecoder().decode(LangProgress.self, from: data) else {
            return LangProgress(lang: lang)
        }
        var progress = decoded
        if progress.lang.isEmpty { progress.lang = lang }
        return progress
    }

    func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }
}

/// The grown-up's choices for Language Animals, shared by every language.
struct LangSettings: Codable, Equatable {
    /// The chosen language code.
    var lang: String = "es"
    /// The microphone. Off until a grown-up turns it on in the grown-up area.
    var mic: Bool = false
    /// Say everything slowly.
    var slow: Bool = false
    /// "tap" (English only when asked for) or "always".
    var peek: String = "tap"
    var newPerDay: Int = 6
    /// Languages whose Quick Peek has been done or skipped.
    var placed: [String: Bool] = [:]
    /// "How much do you know?" (LangLevel.swift), by language: `level` is "new", "some" or "lots" as the
    /// level game found it, `said` what the child chose on the card. Nil until a card has been answered.
    var level: [String: String]?
    var said: [String: String]?
    /// Any other setting, by name (for example a feature's own switch).
    var extra: [String: LangJSON] = [:]

    private static let known: Set<String> = ["lang", "mic", "slow", "peek", "newPerDay", "placed", "level", "said"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LangKey.self)
        let code = c.langString("lang") ?? ""
        lang = code.isEmpty ? "es" : code
        mic = c.langBool("mic") ?? false
        slow = c.langBool("slow") ?? false
        peek = c.langString("peek") == "always" ? "always" : "tap"
        let perDay = c.langInt("newPerDay") ?? 6
        newPerDay = min(30, max(0, perDay))
        let decodedPlaced: [String: LangLossy<Bool>]? =
            try? c.decodeIfPresent([String: LangLossy<Bool>].self, forKey: LangKey("placed"))
        var kept: [String: Bool] = [:]
        for (key, entry) in decodedPlaced ?? [:] {
            if let value = entry.value { kept[key] = value }
        }
        placed = kept
        // Old settings have neither field; a damaged entry is dropped and the rest kept.
        func texts(_ name: String) -> [String: String]? {
            let decoded: [String: LangLossy<String>]? = try? c.decodeIfPresent([String: LangLossy<String>].self, forKey: LangKey(name))
            return decoded?.compactMapValues { $0.value }
        }
        level = texts("level")
        said = texts("said")
        extra = c.langExtra(known: LangSettings.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: LangKey.self)
        try c.encode(lang, forKey: LangKey("lang"))
        try c.encode(mic, forKey: LangKey("mic"))
        try c.encode(slow, forKey: LangKey("slow"))
        try c.encode(peek, forKey: LangKey("peek"))
        try c.encode(newPerDay, forKey: LangKey("newPerDay"))
        try c.encode(placed, forKey: LangKey("placed"))
        if let level = level { try c.encode(level, forKey: LangKey("level")) }
        if let said = said { try c.encode(said, forKey: LangKey("said")) }
        try c.langEncodeExtra(extra, known: LangSettings.known)
    }

    var peekAlways: Bool { peek == "always" }

    static func decode(_ data: Data?) -> LangSettings {
        guard let data = data, let decoded = try? JSONDecoder().decode(LangSettings.self, from: data) else {
            return LangSettings()
        }
        return decoded
    }
}

/// What `record` did.
struct LangOutcome: Equatable {
    var box: Int
    var prevBox: Int
    var promoted: Bool
    /// 0 new, 1 seed, 2 sprout, 3 bud, 4 flower.
    var level: Int
    /// Milliseconds since 1970.
    var due: Int64
}

/// Numbers for the garden and the grown-up area.
struct LangSummary: Equatable {
    /// How many keys were asked about.
    var total: Int = 0
    /// How many of them are at each level, 0 to 4.
    var levels: [Int] = [0, 0, 0, 0, 0]
    /// How many are ready to practise now.
    var dueNow: Int = 0
    var today = LangDay()
    /// The last seven days, oldest first; true when something was answered that day.
    var week: [Bool] = [false, false, false, false, false, false, false]
    /// [right, total] for each skill, added up over the keys.
    var skills = LangSkills()

    /// Items at level 3 or 4.
    var known: Int { levels.count > 4 ? levels[3] + levels[4] : 0 }
}

// MARK: - The store

/// The progress store. Use `LangProgressStore.shared` in the app; tests make their own with a
/// separate UserDefaults suite and a clock they control.
final class LangProgressStore: ObservableObject {
    static let shared = LangProgressStore()

    static let progressPrefix = "langProgress.v1."
    static let settingsKey = "langSettings.v1"
    /// Days until an item is ready again, by box.
    static let intervalDays = [0, 0, 1, 3, 7, 21]
    /// "Soon": ten minutes, in milliseconds.
    static let soon: Int64 = 10 * 60 * 1000
    /// The hour of the local day at which items become ready.
    static let dayStartHour = 4
    static let daysKept = 90

    /// The grown-up's choices. Changing any of them saves at once.
    @Published var settings: LangSettings {
        didSet {
            guard settings != oldValue else { return }
            saveSettings()
        }
    }

    private let defaults: UserDefaults
    private let clock: () -> Date
    private let calendar: Calendar
    private var cache: [String: LangProgress] = [:]
    private var listeners: [Int: (String, String?) -> Void] = [:]
    private var nextListener = 0

    init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.defaults = defaults
        self.clock = clock
        self.calendar = calendar
        self.settings = LangSettings.decode(defaults.data(forKey: LangProgressStore.settingsKey))
    }

    // MARK: Plain rules (no saved state)

    /// 0 new (box 0), 1 seed, 2 sprout, 3 bud, 4 flower (boxes 4 and 5).
    static func level(box: Int) -> Int {
        [0, 1, 2, 3, 4, 4][min(5, max(0, box))]
    }

    static func levelName(_ level: Int) -> String {
        ["new", "seed", "sprout", "bud", "flower"][min(4, max(0, level))]
    }

    /// How many choices to offer for an item in this box: 2, then 3, then 4.
    static func choiceCount(box: Int) -> Int {
        if box <= 1 { return 2 }
        if box <= 3 { return 3 }
        return 4
    }

    // MARK: Time

    /// Now, in milliseconds since 1970.
    var nowMs: Int64 {
        Int64((clock().timeIntervalSince1970 * 1000).rounded())
    }

    /// The local date as "2026-12-24".
    func dayString(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    var today: String { dayString(clock()) }

    /// 04:00 local time on the day that is `days` days after today, in milliseconds since 1970.
    func dayStart(daysAhead days: Int) -> Int64 {
        let start = calendar.startOfDay(for: clock())
        let day = calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(Double(days) * 86_400)
        let at = calendar.date(bySettingHour: LangProgressStore.dayStartHour, minute: 0, second: 0, of: day)
            ?? day.addingTimeInterval(Double(LangProgressStore.dayStartHour) * 3_600)
        return Int64((at.timeIntervalSince1970 * 1000).rounded())
    }

    // MARK: Reading

    /// The whole record for a language (kept in memory after the first read).
    func load(_ code: String) -> LangProgress {
        if let cached = cache[code] { return cached }
        let progress = LangProgress.decode(defaults.data(forKey: LangProgressStore.progressPrefix + code), lang: code)
        cache[code] = progress
        return progress
    }

    /// One item, with zeros for anything never recorded.
    func item(_ code: String, _ key: String) -> LangItem {
        load(code).items[key] ?? LangItem()
    }

    func level(_ code: String, _ key: String) -> Int {
        item(code, key).level
    }

    /// The keys that have been met and are ready now: the longest-waiting first, then the lowest box.
    func due(_ code: String, keys: [String], limit: Int? = nil) -> [String] {
        let progress = load(code)
        let now = nowMs
        var ready: [(key: String, due: Int64, box: Int, order: Int)] = []
        var used = Set<String>()
        for (order, key) in keys.enumerated() where !used.contains(key) {
            used.insert(key)
            guard let item = progress.items[key], item.b >= 1, item.due <= now else { continue }
            ready.append((key, item.due, item.b, order))
        }
        ready.sort { a, b in
            if a.due != b.due { return a.due < b.due }
            if a.box != b.box { return a.box < b.box }
            return a.order < b.order
        }
        let result = ready.map { $0.key }
        if let limit = limit { return Array(result.prefix(max(0, limit))) }
        return result
    }

    /// The keys never met (box 0), in the order given.
    func fresh(_ code: String, keys: [String], limit: Int? = nil) -> [String] {
        let progress = load(code)
        var result: [String] = []
        var used = Set<String>()
        for key in keys where !used.contains(key) {
            used.insert(key)
            if (progress.items[key]?.b ?? 0) == 0 { result.append(key) }
        }
        if let limit = limit { return Array(result.prefix(max(0, limit))) }
        return result
    }

    /// How many more new items may be met today.
    func newLeftToday(_ code: String) -> Int {
        max(0, settings.newPerDay - (load(code).days[today]?.new ?? 0))
    }

    func summary(_ code: String, keys: [String]) -> LangSummary {
        let progress = load(code)
        let now = nowMs
        var result = LangSummary()
        var used = Set<String>()
        for key in keys where !used.contains(key) {
            used.insert(key)
            result.total += 1
            let item = progress.items[key] ?? LangItem()
            result.levels[item.level] += 1
            if item.b >= 1 && item.due <= now { result.dueNow += 1 }
            for skill in LangSkill.allCases {
                let pair = item.sk[skill]
                var sum = result.skills[skill]
                sum[0] += pair.count > 0 ? pair[0] : 0
                sum[1] += pair.count > 1 ? pair[1] : 0
                result.skills[skill] = sum
            }
        }
        result.today = progress.days[today] ?? LangDay()
        let start = calendar.startOfDay(for: clock())
        var week: [Bool] = []
        for back in stride(from: 6, through: 0, by: -1) {
            let day = calendar.date(byAdding: .day, value: -back, to: start) ?? start.addingTimeInterval(Double(-back) * 86_400)
            week.append((progress.days[dayString(day)]?.n ?? 0) > 0)
        }
        result.week = week
        return result
    }

    // MARK: Writing

    /// Records what happened to one item in one round, following the schedule in the specification (3.3).
    @discardableResult
    func record(_ code: String, _ key: String, skill: LangSkill, result: LangResult) -> LangOutcome {
        apply(code, key, skill: skill, result: result, speakStars: nil)
    }

    /// Records a speaking try. Keeps the best stars. Three stars count as "right", two as "helped",
    /// and none or one as "seen": a speaking try is never "wrong".
    @discardableResult
    func recordSpeak(_ code: String, _ key: String, stars: Int) -> LangOutcome {
        let kept = min(3, max(0, stars))
        let result: LangResult = kept >= 3 ? .right : (kept == 2 ? .helped : .seen)
        return apply(code, key, skill: .s, result: result, speakStars: kept)
    }

    private func apply(_ code: String, _ key: String, skill: LangSkill, result: LangResult, speakStars: Int?) -> LangOutcome {
        var progress = load(code)
        var item = progress.items[key] ?? LangItem()
        let now = nowMs
        let day = today
        let prevBox = item.b
        var promoted = false
        var dayRecord = progress.days[day] ?? LangDay()

        switch result {
        case .seen:
            item.seen += 1
            if item.b == 0 {
                item.b = 1
                item.due = now
            }
        case .right:
            item.n += 1
            item.ok += 1
            item.sk.add(skill, right: true)
            dayRecord.n += 1
            dayRecord.ok += 1
            if (item.b <= 1 || now >= item.due) && item.up != day {
                item.b = min(5, item.b + 1)
                item.up = day
                item.due = item.b <= 1 ? now + LangProgressStore.soon
                                       : dayStart(daysAhead: LangProgressStore.intervalDays[item.b])
                promoted = true
            }
        case .helped:
            item.n += 1
            item.sk.add(skill, right: false)
            dayRecord.n += 1
            if item.b == 0 { item.b = 1 }
            item.due = now + LangProgressStore.soon
        case .wrong:
            item.n += 1
            item.lapses += 1
            item.sk.add(skill, right: false)
            dayRecord.n += 1
            item.b = max(1, item.b - 1)
            item.due = now
        }
        if let stars = speakStars {
            item.stars = max(item.stars, stars)
            dayRecord.spk += 1
        }
        if prevBox == 0 && item.b > 0 { dayRecord.new += 1 }
        item.last = now

        progress.items[key] = item
        progress.days[day] = dayRecord
        save(code, progress, key: key)
        return LangOutcome(box: item.b, prevBox: prevBox, promoted: promoted, level: item.level, due: item.due)
    }

    /// Adds time spent today, in seconds.
    func addTime(_ code: String, seconds: Int) {
        guard seconds > 0 else { return }
        var progress = load(code)
        var dayRecord = progress.days[today] ?? LangDay()
        dayRecord.sec += seconds
        progress.days[today] = dayRecord
        save(code, progress, key: nil)
    }

    /// Remembers the highest level an item has reached, so a plant in the garden never looks smaller
    /// than it once was. Gives back that highest level.
    @discardableResult
    func noteTop(_ code: String, _ key: String) -> Int {
        var progress = load(code)
        guard var item = progress.items[key] else { return 0 }
        let best = max(item.top, item.level)
        guard best != item.top else { return best }
        item.top = best
        progress.items[key] = item
        save(code, progress, key: key)
        return best
    }

    /// Quick Peek: starts an item the child already knows in a higher box (2 unless told otherwise), ready
    /// again after that box's wait (tomorrow at 04:00 for box 2). Never lowers a box, and does not count
    /// as a new word today.
    @discardableResult
    func place(_ code: String, _ key: String, box: Int = 2) -> LangOutcome {
        var progress = load(code)
        var item = progress.items[key] ?? LangItem()
        let prevBox = item.b
        let wanted = min(5, max(1, box))
        guard wanted > item.b else {
            return LangOutcome(box: item.b, prevBox: prevBox, promoted: false, level: item.level, due: item.due)
        }
        item.b = wanted
        item.up = today
        item.due = wanted <= 1 ? nowMs + LangProgressStore.soon : dayStart(daysAhead: LangProgressStore.intervalDays[wanted])
        item.last = nowMs
        progress.items[key] = item
        save(code, progress, key: key)
        return LangOutcome(box: item.b, prevBox: prevBox, promoted: true, level: item.level, due: item.due)
    }

    /// Forgets everything for one language. Only the grown-up area calls this.
    func reset(_ code: String) {
        cache[code] = LangProgress(lang: code)
        defaults.removeObject(forKey: LangProgressStore.progressPrefix + code)
        if settings.placed[code] != nil { settings.placed[code] = nil }
        if learnerLevel(code) != nil || saidLevel(code) != nil { clearLearnerLevel(code) }   // the card is asked again
        changed(code, nil)
    }

    private func save(_ code: String, _ progress: LangProgress, key: String?) {
        var kept = progress
        kept.v = 1
        kept.lang = code
        if kept.days.count > LangProgressStore.daysKept {
            // Dates written as year-month-day sort in time order.
            let old = kept.days.keys.sorted().dropLast(LangProgressStore.daysKept)
            for name in old { kept.days[name] = nil }
        }
        cache[code] = kept
        if let data = kept.encoded() {
            defaults.set(data, forKey: LangProgressStore.progressPrefix + code)
        }
        changed(code, key)
    }

    // MARK: Settings

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: LangProgressStore.settingsKey)
        }
        for listener in listeners.values { listener("", nil) }
    }

    /// Saves a setting this file has no name for (a feature's own switch).
    func setSetting(_ name: String, _ value: LangJSON?) {
        settings.extra[name] = value
    }

    func setting(_ name: String) -> LangJSON? {
        settings.extra[name]
    }

    func settingBool(_ name: String, default fallback: Bool = false) -> Bool {
        settings.extra[name]?.boolValue ?? fallback
    }

    // MARK: Listening for changes

    /// Calls `listener` after every write with the language code and the item key (nil when the write was
    /// not about one item; the code is empty for a settings change). Call the returned closure to stop.
    @discardableResult
    func onChange(_ listener: @escaping (String, String?) -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    private func changed(_ code: String, _ key: String?) {
        objectWillChange.send()
        for listener in listeners.values { listener(code, key) }
    }
}
