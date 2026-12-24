import Foundation
import Combine

// Geography Animals: the age band, the parts seen and the stamps collected, kept on this device only
// (UserDefaults key "geo.v1", a JSON string in the same shape as the web app's localStorage "wf-geo:v1";
// docs/geography-animals-spec.md 4.5). Nothing else is stored. Nothing here throws: a missing or damaged
// record is read as empty.

/// The four age bands (spec 1.2).
enum GeoBand: Int, CaseIterable, Codable, Comparable {
    case b1 = 1, b2, b3, b4

    static func < (lhs: GeoBand, rhs: GeoBand) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The band for a number, kept between b1 and b4.
    init(clamping value: Int) {
        self = GeoBand(rawValue: min(max(value, 1), 4)) ?? .b1
    }

    /// Plain words for grown-ups and screen readers: "Words for ages 9 to 11".
    var wordsLine: String {
        switch self {
        case .b1: return "Words for ages 5 to 6"
        case .b2: return "Words for ages 7 to 8"
        case .b3: return "Words for ages 9 to 11"
        case .b4: return "Words for ages 12 and up"
        }
    }
}

/// What the child chose on the age card. Grade 0 is Kindergarten.
enum GeoPick: Equatable, Codable {
    case age(Int)
    case grade(Int)
    case older

    static let ages = Array(5...14)
    /// 0 is Kindergarten.
    static let grades = Array(0...8)

    /// spec 1.2 `bandFor`: age 5,6 -> 1; 7,8 -> 2; 9,10,11 -> 3; 12,13,14 -> 4; grade K,1 -> 1; 2,3 -> 2;
    /// 4,5 -> 3; 6,7,8 -> 4; older -> 4. Numbers outside the card's buttons are kept to the nearest end.
    var band: GeoBand {
        switch self {
        case .older: return .b4
        case .age(let age):
            switch age {
            case ..<7: return .b1
            case 7...8: return .b2
            case 9...11: return .b3
            default: return .b4
            }
        case .grade(let grade):
            switch grade {
            case ..<2: return .b1
            case 2...3: return .b2
            case 4...5: return .b3
            default: return .b4
            }
        }
    }

    /// True for the choices that are on the card (age 5 to 14, grade K to 8, older).
    var isOnCard: Bool {
        switch self {
        case .older: return true
        case .age(let age): return GeoPick.ages.contains(age)
        case .grade(let grade): return GeoPick.grades.contains(grade)
        }
    }

    /// What a button says: "7", "K", "3", "Older".
    var label: String {
        switch self {
        case .age(let age): return String(age)
        case .grade(let grade): return grade == 0 ? "K" : String(grade)
        case .older: return "Older"
        }
    }

    /// What VoiceOver says: "Age 7", "Kindergarten", "Grade 3", "Older".
    var spoken: String {
        switch self {
        case .age(let age): return "Age \(age)"
        case .grade(let grade): return grade == 0 ? "Kindergarten" : "Grade \(grade)"
        case .older: return "Older"
        }
    }

    // Saved as {"kind": "age" | "grade" | "older", "value": 5..14 | "K" | 1..8 | null}, the web app's shape.

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let kind = c.geoString("kind") ?? ""
        switch kind {
        case "older":
            self = .older
        case "age":
            guard let age = c.geoInt("value") else { throw GeoPick.damaged(decoder) }
            self = .age(age)
        case "grade":
            if let grade = c.geoInt("value") {
                self = .grade(grade)
            } else if let text = c.geoString("value")?.trimmingCharacters(in: .whitespaces).uppercased() {
                if text == "K" { self = .grade(0) } else if let grade = Int(text) { self = .grade(grade) } else { throw GeoPick.damaged(decoder) }
            } else {
                throw GeoPick.damaged(decoder)
            }
        default:
            throw GeoPick.damaged(decoder)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: GeoKey.self)
        switch self {
        case .older:
            try c.encode("older", forKey: GeoKey("kind"))
            try c.encodeNil(forKey: GeoKey("value"))
        case .age(let age):
            try c.encode("age", forKey: GeoKey("kind"))
            try c.encode(age, forKey: GeoKey("value"))
        case .grade(let grade):
            try c.encode("grade", forKey: GeoKey("kind"))
            if grade == 0 { try c.encode("K", forKey: GeoKey("value")) } else { try c.encode(grade, forKey: GeoKey("value")) }
        }
    }

    private static func damaged(_ decoder: Decoder) -> DecodingError {
        DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a pick"))
    }
}

/// The saved record: { "v": 1, "pick", "band", "seen", "stamps" }.
struct GeoSavedState: Codable, Equatable {
    var pick: GeoPick?
    var band: GeoBand?
    var seen: [String: [String]] = [:]
    var stamps: [String: String] = [:]

    init(pick: GeoPick? = nil, band: GeoBand? = nil, seen: [String: [String]] = [:], stamps: [String: String] = [:]) {
        self.pick = pick; self.band = band; self.seen = seen; self.stamps = stamps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        pick = c.geoValue("pick")
        band = c.geoInt("band").flatMap { GeoBand(rawValue: $0) }
        if pick != nil, band == nil { band = pick?.band }
        var seen: [String: [String]] = [:]
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("seen")) {
            for key in box.allKeys {
                var parts: [String] = []
                for part in box.geoStrings(key.stringValue) where !part.isEmpty && !parts.contains(part) { parts.append(part) }
                if !parts.isEmpty { seen[key.stringValue.lowercased()] = parts }
            }
        }
        self.seen = seen
        var stamps: [String: String] = [:]
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("stamps")) {
            for key in box.allKeys {
                if let day = box.geoString(key.stringValue), !day.isEmpty { stamps[key.stringValue.lowercased()] = day }
            }
        }
        self.stamps = stamps
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: GeoKey.self)
        try c.encode(1, forKey: GeoKey("v"))
        if let pick { try c.encode(pick, forKey: GeoKey("pick")) } else { try c.encodeNil(forKey: GeoKey("pick")) }
        if let band { try c.encode(band.rawValue, forKey: GeoKey("band")) } else { try c.encodeNil(forKey: GeoKey("band")) }
        try c.encode(seen, forKey: GeoKey("seen"))
        try c.encode(stamps, forKey: GeoKey("stamps"))
    }

    /// Reads a saved JSON string; a missing or damaged one is an empty record.
    static func read(_ text: String?) -> GeoSavedState {
        guard let text, let data = text.data(using: .utf8),
              let state = try? JSONDecoder().decode(GeoSavedState.self, from: data) else { return GeoSavedState() }
        return state
    }

    func json() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

@MainActor
final class GeoStore: ObservableObject {
    static let key = "geo.v1"

    @Published private(set) var pick: GeoPick?
    /// nil: show the age card.
    @Published private(set) var band: GeoBand?
    /// iso2 -> part ids, in the order they were explored.
    @Published private(set) var seen: [String: [String]]
    /// iso2 -> the local day the stamp was collected, "2026-12-24".
    @Published private(set) var stamps: [String: String]

    private let defaults: UserDefaults
    private let today: () -> Date

    init(defaults: UserDefaults = .standard, today: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.today = today
        let state = GeoSavedState.read(defaults.string(forKey: GeoStore.key))
        pick = state.pick
        band = state.band
        seen = state.seen
        stamps = state.stamps
    }

    /// One tap on the age card: keeps the choice and sets the band from it.
    func choose(_ pick: GeoPick) {
        self.pick = pick
        band = pick.band
        save()
    }

    /// "Easier words" (-1) or "More detail" (+1): moves the band, not the recorded age. Kept between b1 and b4.
    func nudge(_ by: Int) {
        let current = band ?? pick?.band ?? .b1
        let next = GeoBand(clamping: current.rawValue + (by > 0 ? 1 : by < 0 ? -1 : 0))
        guard next != band else { return }
        band = next
        save()
    }

    /// Marks a part explored. Returns true only when this made the country's stamp newly collected.
    @discardableResult
    func markSeen(_ part: String, in iso2: String, need: Int = 5) -> Bool {
        let code = iso2.lowercased()
        guard !code.isEmpty, !part.isEmpty else { return false }
        var parts = seen[code] ?? []
        var changed = false
        if !parts.contains(part) {
            parts.append(part)
            seen[code] = parts
            changed = true
        }
        var collected = false
        if stamps[code] == nil, parts.count >= max(1, need) {
            stamps[code] = GeoStore.dayString(today())
            collected = true
            changed = true
        }
        if changed { save() }
        return collected
    }

    func hasStamp(_ iso2: String) -> Bool {
        stamps[iso2.lowercased()] != nil
    }

    func seenParts(_ iso2: String) -> [String] {
        seen[iso2.lowercased()] ?? []
    }

    /// Every stamp, newest first (then by code, so the order is steady).
    var stampList: [(iso2: String, day: String)] {
        stamps.map { (iso2: $0.key, day: $0.value) }
            .sorted { $0.day != $1.day ? $0.day > $1.day : $0.iso2 < $1.iso2 }
    }

    /// "Start again" for grown-ups: clears geo.v1 only.
    func reset() {
        pick = nil
        band = nil
        seen = [:]
        stamps = [:]
        defaults.removeObject(forKey: GeoStore.key)
    }

    private func save() {
        let state = GeoSavedState(pick: pick, band: band, seen: seen, stamps: stamps)
        if let text = state.json() { defaults.set(text, forKey: GeoStore.key) }
    }

    /// The local calendar day, "2026-12-24".
    nonisolated static func dayString(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
