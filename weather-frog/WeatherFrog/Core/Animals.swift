import SwiftUI
import UIKit

/// A web page an animal's facts come from.
struct AnimalSource: Codable, Equatable, Hashable {
    var title: String
    var organisation: String
    var url: String

    init(title: String = "", organisation: String = "", url: String = "") {
        self.title = title
        self.organisation = organisation
        self.url = url
    }

    enum CodingKeys: String, CodingKey {
        case title, organisation, url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        organisation = (try? c.decodeIfPresent(String.self, forKey: .organisation)) ?? ""
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
    }
}

/// A real, properly licensed photo of an animal. None are bundled yet.
struct AnimalPhoto: Codable, Equatable, Hashable {
    var url: String
    var credit: String
    var license: String
    var licenseUrl: String
    /// The photo's own page, where its maker and licence are shown in full.
    var page: String

    init(url: String = "", credit: String = "", license: String = "", licenseUrl: String = "", page: String = "") {
        self.url = url
        self.credit = credit
        self.license = license
        self.licenseUrl = licenseUrl
        self.page = page
    }

    enum CodingKeys: String, CodingKey {
        case url, credit, license, licenseUrl, page
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        credit = (try? c.decodeIfPresent(String.self, forKey: .credit)) ?? ""
        license = (try? c.decodeIfPresent(String.self, forKey: .license)) ?? ""
        licenseUrl = (try? c.decodeIfPresent(String.self, forKey: .licenseUrl)) ?? ""
        page = (try? c.decodeIfPresent(String.self, forKey: .page)) ?? ""
    }
}

/// One threatened animal, as listed in animals.json. Every field is optional in the file,
/// so a missing key never stops the app from starting.
struct Animal: Codable, Identifiable, Equatable {
    var id: String
    var kind: String
    var common: String
    var latin: String
    /// The id of the landscape it lives in (landscapes.json).
    var landscape: String
    /// How it travels: hop, walk, run, climb, fly or slither.
    var move: String
    /// What each of the six natural pictures (cells 0 to 5) shows.
    var behaviours: [String]
    /// NT, VU, EN, CR or EW.
    var status: String
    var statusAuthority: String
    /// Words that replace the usual status name, when set.
    var statusLabel: String?
    var statusUrl: String?
    /// "main", "one of several", "not a main threat" or "unclear".
    var climate: String
    var quote: String
    /// Our own sentence, with the quote already inside it.
    var homeSentence: String
    /// A short version of the home sentence for the card, in a young reader's words (15 words at most, no quote).
    var kidSentence: String = ""
    var quoteSource: String
    var quoteUrl: String?
    var learnMore: String
    var indigenous: String?
    var indigenousUrl: String?
    var range: String
    var habitat: String
    var photos: [AnimalPhoto]
    var sources: [AnimalSource]

    init(id: String, kind: String = "", common: String = "", latin: String = "", landscape: String = "",
         move: String = "walk", behaviours: [String] = [], status: String = "", statusAuthority: String = "",
         statusLabel: String? = nil, statusUrl: String? = nil, climate: String = "unclear", quote: String = "",
         homeSentence: String = "", quoteSource: String = "", quoteUrl: String? = nil, learnMore: String = "",
         indigenous: String? = nil, indigenousUrl: String? = nil, range: String = "", habitat: String = "",
         photos: [AnimalPhoto] = [], sources: [AnimalSource] = []) {
        self.id = id
        self.kind = kind
        self.common = common
        self.latin = latin
        self.landscape = landscape
        self.move = move
        self.behaviours = behaviours
        self.status = status
        self.statusAuthority = statusAuthority
        self.statusLabel = statusLabel
        self.statusUrl = statusUrl
        self.climate = climate
        self.quote = quote
        self.homeSentence = homeSentence
        self.quoteSource = quoteSource
        self.quoteUrl = quoteUrl
        self.learnMore = learnMore
        self.indigenous = indigenous
        self.indigenousUrl = indigenousUrl
        self.range = range
        self.habitat = habitat
        self.photos = photos
        self.sources = sources
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, common, latin, landscape, move, behaviours, status, statusAuthority, statusLabel, statusUrl
        case climate, quote, homeSentence, kidSentence, quoteSource, quoteUrl, learnMore, indigenous, indigenousUrl
        case range, habitat, photos, sources
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String {
            let value: String? = (try? c.decodeIfPresent(String.self, forKey: key))
            return value ?? ""
        }
        func optionalText(_ key: CodingKeys) -> String? {
            let value: String? = (try? c.decodeIfPresent(String.self, forKey: key))
            guard let value = value, !value.isEmpty else { return nil }
            return value
        }
        id = text(.id)
        kind = text(.kind)
        common = text(.common)
        latin = text(.latin)
        landscape = text(.landscape)
        move = text(.move)
        let decodedBehaviours: [String]? = (try? c.decodeIfPresent([String].self, forKey: .behaviours))
        behaviours = decodedBehaviours ?? []
        status = text(.status)
        statusAuthority = text(.statusAuthority)
        statusLabel = optionalText(.statusLabel)
        statusUrl = optionalText(.statusUrl)
        climate = text(.climate)
        quote = text(.quote)
        homeSentence = text(.homeSentence)
        kidSentence = text(.kidSentence)
        quoteSource = text(.quoteSource)
        quoteUrl = optionalText(.quoteUrl)
        learnMore = text(.learnMore)
        indigenous = optionalText(.indigenous)
        indigenousUrl = optionalText(.indigenousUrl)
        range = text(.range)
        habitat = text(.habitat)
        let decodedPhotos: [AnimalPhoto]? = (try? c.decodeIfPresent([AnimalPhoto].self, forKey: .photos))
        photos = decodedPhotos ?? []
        let decodedSources: [AnimalSource]? = (try? c.decodeIfPresent([AnimalSource].self, forKey: .sources))
        sources = decodedSources ?? []
    }

    var moveStyle: MoveStyle { MoveStyle(text: move) }

    /// The status in words: the special label when there is one, otherwise the usual name.
    var statusText: String { statusLabel ?? AnimalStatus.name(status) }

    /// A short label for one of the six natural pictures, or nil when the file has none.
    func behaviourLabel(_ cell: Int) -> String? {
        guard behaviours.indices.contains(cell) else { return nil }
        let label = AnimalStatus.shortLabel(behaviours[cell])
        return label.isEmpty ? nil : label
    }
}

/// A hidden spot in a landscape. `x` runs from 0 (left edge) to 1 (right edge).
struct LandscapeSpot: Codable, Equatable, Hashable {
    var name: String
    var x: Double

    init(name: String, x: Double) {
        self.name = name
        self.x = x
    }

    enum CodingKeys: String, CodingKey {
        case name, x
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName: String? = (try? c.decodeIfPresent(String.self, forKey: .name))
        name = decodedName ?? ""
        let decodedX: Double? = (try? c.decodeIfPresent(Double.self, forKey: .x))
        x = min(max(decodedX ?? 0.5, 0), 1)
    }
}

/// One real place where some of the animals live (landscapes.json).
struct Landscape: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var place: String
    var spots: [LandscapeSpot]
    var detail: String
    /// Ids of the animals that really live there.
    var animals: [String]

    init(id: String, title: String = "", place: String = "", spots: [LandscapeSpot] = [], detail: String = "", animals: [String] = []) {
        self.id = id
        self.title = title
        self.place = place
        self.spots = spots
        self.detail = detail
        self.animals = animals
    }

    enum CodingKeys: String, CodingKey {
        case id, title, place, spots, detail, animals
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String {
            let value: String? = (try? c.decodeIfPresent(String.self, forKey: key))
            return value ?? ""
        }
        id = text(.id)
        title = text(.title)
        place = text(.place)
        detail = text(.detail)
        let decodedSpots: [LandscapeSpot]? = (try? c.decodeIfPresent([LandscapeSpot].self, forKey: .spots))
        spots = decodedSpots ?? []
        let decodedAnimals: [String]? = (try? c.decodeIfPresent([String].self, forKey: .animals))
        animals = decodedAnimals ?? []
    }
}

enum AnimalLibrary {
    /// Every animal listed in animals.json, whether or not its pictures are in the app yet.
    static let all: [Animal] = {
        guard let url = Bundle.main.url(forResource: "animals", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decodeAnimals(data)
    }()

    /// Every landscape listed in landscapes.json, in the file's order.
    static let landscapes: [Landscape] = {
        guard let url = Bundle.main.url(forResource: "landscapes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decodeLandscapes(data)
    }()

    static func decodeAnimals(_ data: Data) -> [Animal] {
        let list: [Animal]? = try? JSONDecoder().decode([Animal].self, from: data)
        return (list ?? []).filter { !$0.id.isEmpty }
    }

    static func decodeLandscapes(_ data: Data) -> [Landscape] {
        let list: [Landscape]? = try? JSONDecoder().decode([Landscape].self, from: data)
        return (list ?? []).filter { !$0.id.isEmpty }
    }

    static func animal(id: String, in library: [Animal] = all) -> Animal? {
        library.first { $0.id == id }
    }

    /// The animals of a landscape, in the order the landscape lists them. Unknown ids are skipped.
    static func members(of landscape: Landscape, in library: [Animal] = all) -> [Animal] {
        var result: [Animal] = []
        for id in landscape.animals {
            if let found = library.first(where: { $0.id == id }) {
                result.append(found)
            }
        }
        return result
    }
}

/// Status names, what they mean for a child, and the climate line.
enum AnimalStatus {
    static func name(_ code: String) -> String {
        switch code {
        case "NT": return "Near Threatened"
        case "VU": return "Vulnerable"
        case "EN": return "Endangered"
        case "CR": return "Critically Endangered"
        case "EW": return "Extinct in the Wild"
        default: return "Status not known"
        }
    }

    /// How many of five dots are filled, so the badge never relies on colour alone.
    static func dots(_ code: String) -> Int {
        switch code {
        case "NT": return 1
        case "VU": return 2
        case "EN": return 3
        case "CR": return 4
        case "EW": return 5
        default: return 0
        }
    }

    static func kidLine(_ code: String) -> String {
        switch code {
        case "NT": return "This animal could be in danger soon if things don't change."
        case "VU": return "This animal has a high chance of disappearing from the wild."
        case "EN": return "This animal has a very high chance of disappearing from the wild."
        case "CR": return "This animal is in the most danger of disappearing from the wild."
        case "EW": return "This animal no longer lives free in nature. It lives only in places where people care for it."
        default: return "Scientists are still learning how this animal is doing."
        }
    }

    static func climateLine(_ climate: String) -> String {
        switch climate {
        case "main": return "Climate change is one of the main dangers for this animal."
        case "one of several": return "Climate change is one of several dangers for this animal."
        case "not a main threat": return "Climate change is not the main danger for this animal. The bigger problems are described above."
        default: return "Scientists are still studying how climate change affects this animal."
        }
    }

    /// A short label for a picture description: no notes in brackets, only the part before the first comma, starting with a capital.
    static func shortLabel(_ text: String) -> String {
        var cleaned = ""
        var depth = 0
        for character in text {
            if character == "(" {
                depth += 1
            } else if character == ")" {
                depth = max(0, depth - 1)
            } else if depth == 0 {
                cleaned.append(character)
            }
        }
        if let comma = cleaned.firstIndex(of: ",") {
            cleaned = String(cleaned[cleaned.startIndex..<comma])
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleaned.first else { return "" }
        return first.uppercased() + String(cleaned.dropFirst())
    }

    /// Three simple things a child can really do.
    static let actions: [String] = [
        "Learn about animals in danger, and tell your family and friends what you found out.",
        "Save energy at home. Turn off lights and screens when you are not using them.",
        "Visit a park, zoo or nature center that helps look after wild animals.",
    ]
}

extension FrogMood {
    /// The picture an animal shows while resting in this weather (see SPEC: subtle outfits).
    var restingCell: Int {
        switch self {
        case .sunny, .hot: return 6
        case .rainy, .stormy: return 7
        case .snowy, .cold: return 8
        case .clearNight: return 9
        case .cloudy, .foggy, .windy: return 0
        }
    }

    /// The little thing the animal wears while resting, if any.
    var accessory: AnimalAccessory? {
        switch restingCell {
        case 6: return .sunHat
        case 7: return .leaf
        case 8: return .scarf
        case 9: return .nightcap
        default: return nil
        }
    }
}

enum AnimalAccessory: Equatable {
    case sunHat, leaf, scarf, nightcap
}

/// Picks the landscape and animals of the day. The web app does exactly the same sums.
enum DailyScene {
    /// The order the landscapes take turns in: indexes into landscapes.json.
    static let perm: [Int] = [0, 7, 13, 3, 16, 10, 5, 18, 1, 12, 8, 15, 2, 19, 6, 11, 4, 17, 9, 14]

    /// Small deterministic generator (mulberry32), the same as the web app's.
    struct Generator {
        var state: UInt32
        mutating func next() -> Double {
            state = state &+ 0x6D2B79F5
            var t = state
            t = (t ^ (t >> 15)) &* (t | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }

    /// Days since 1 January 1970 in local time.
    static func dayNumber(for date: Date, calendar: Calendar = .current) -> Int {
        let offset = Double(calendar.timeZone.secondsFromGMT(for: date))
        return Int(((date.timeIntervalSince1970 + offset) / 86_400).rounded(.down))
    }

    /// A remainder that is never negative, for days before 1970.
    static func positiveModulo(_ value: Int, _ divisor: Int) -> Int {
        guard divisor > 0 else { return 0 }
        let r = value % divisor
        return r < 0 ? r + divisor : r
    }

    /// Index into landscapes.json for a day.
    static func landscapeIndex(day: Int) -> Int {
        perm[positiveModulo(day, perm.count)]
    }

    static func landscape(day: Int, from landscapes: [Landscape] = AnimalLibrary.landscapes) -> Landscape? {
        let index = landscapeIndex(day: day)
        if landscapes.indices.contains(index) { return landscapes[index] }
        return landscapes.first
    }

    /// The first number the generator gives for a day, from 0 up to 1.
    static func draw(day: Int) -> Double {
        var random = Generator(state: UInt32(truncatingIfNeeded: day + 4242))
        return random.next()
    }

    /// Ids of the day's animals: one to three members of the day's landscape, in order, wrapping round.
    static func animalIDs(day: Int, landscape: Landscape) -> [String] {
        let members = landscape.animals
        guard !members.isEmpty else { return [] }
        let count = min(members.count, 1 + Int(draw(day: day) * 3))
        let start = positiveModulo(day / 20, members.count)
        var result: [String] = []
        for i in 0..<count {
            result.append(members[(start + i) % members.count])
        }
        return result
    }

    static func animals(day: Int, landscape: Landscape, from library: [Animal] = AnimalLibrary.all) -> [Animal] {
        var result: [Animal] = []
        for id in animalIDs(day: day, landscape: landscape) {
            if let found = library.first(where: { $0.id == id }) {
                result.append(found)
            }
        }
        return result
    }

    static func animals(day: Int, landscapes: [Landscape] = AnimalLibrary.landscapes, from library: [Animal] = AnimalLibrary.all) -> [Animal] {
        guard let land = landscape(day: day, from: landscapes) else { return [] }
        return animals(day: day, landscape: land, from: library)
    }
}

/// Cuts single pictures out of the bundled atlases and keeps them in memory.
/// Until the drawings arrive, missing files give nil and the views draw a friendly placeholder.
enum SpriteStore {
    private static let cache = NSCache<NSString, UIImage>()
    /// Files already found to be missing, so the bundle is not searched on every frame.
    private static var missing = Set<String>()

    /// Cell 0 to 9 of `<id>.webp`: five columns, two rows, left to right, top row first.
    static func image(for animal: Animal, cell: Int) -> UIImage? {
        image(id: animal.id, cell: cell)
    }

    static func image(id: String, cell: Int) -> UIImage? {
        let index = min(max(cell, 0), 9)
        let key = "\(id)-\(index)"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        guard let atlas = atlasImage(id) else { return nil }
        let size = CGFloat(atlas.width) / 5
        let rect = CGRect(x: CGFloat(index % 5) * size, y: CGFloat(index / 5) * size, width: size, height: size)
        guard let cropped = atlas.cropping(to: rect) else { return nil }
        let image = UIImage(cgImage: cropped)
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    private static func atlasImage(_ id: String) -> CGImage? {
        let key = "atlas-\(id)"
        if missing.contains(key) { return nil }
        guard let url = Bundle.main.url(forResource: id, withExtension: "webp"),
              let image = UIImage(contentsOfFile: url.path)?.cgImage else {
            missing.insert(key)
            return nil
        }
        return image
    }

    /// The landscape picture `land-<id>.webp`, or nil when it is not in the app yet.
    static func landscapeImage(id: String, lifelike: Bool = false) -> UIImage? {
        // The Lifelike style has its own picture of each home; where one is missing, the drawn picture is used.
        if lifelike, let image = landscapeImage(key: "photo-land-\(id)") { return image }
        return landscapeImage(key: "land-\(id)")
    }

    private static func landscapeImage(key: String) -> UIImage? {
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if missing.contains(key) { return nil }
        guard let url = Bundle.main.url(forResource: key, withExtension: "webp"),
              let image = UIImage(contentsOfFile: url.path) else {
            missing.insert(key)
            return nil
        }
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    /// A steady colour for an animal's placeholder, worked out from its id.
    static func placeholderHue(for id: String) -> Double {
        var hash: UInt32 = 2_166_136_261
        for unit in id.unicodeScalars {
            hash = (hash ^ unit.value) &* 16_777_619
        }
        return Double(hash % 360) / 360
    }
}
