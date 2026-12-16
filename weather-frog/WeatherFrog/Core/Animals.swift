import SwiftUI
import UIKit

/// One illustrated animal in the library. Each has a sprite atlas (5 x 2 cells, one per kind of weather).
struct Animal: Codable, Identifiable, Equatable {
    let id: String
    let kind: String
    let common: String
    let latin: String

    var isWildcard: Bool { kind == AnimalLibrary.wildcardKind }
}

enum AnimalLibrary {
    static let wildcardKind = "Wildcard"
    /// The regular cast. Each kind has several members that take turns.
    static let kinds = ["Glass frog", "Sloth", "Koala", "Panda", "Capybara", "Bat", "Snake"]

    /// Every animal listed in animals.json whose illustrations are in the app.
    static let all: [Animal] = {
        guard let url = Bundle.main.url(forResource: "animals", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Animal].self, from: data) else { return [] }
        return list.filter { Bundle.main.url(forResource: $0.id, withExtension: "webp") != nil }
    }()

    /// Section title for a kind. Some groups include close relatives, and say so.
    static func title(for kind: String) -> String {
        switch kind {
        case "Glass frog": return "Glass frogs"
        case "Sloth": return "Sloths"
        case "Koala": return "Koalas"
        case "Panda": return "Pandas and red pandas"
        case "Capybara": return "Capybaras and relatives"
        case "Bat": return "Bats"
        case "Snake": return "Snakes"
        case wildcardKind: return "Guests"
        default: return kind
        }
    }

    static var illustrationCount: Int { all.count * FrogMood.spriteOrder.count }
}

extension FrogMood {
    /// Order of the cells in every sprite atlas: left to right, top row then bottom row.
    static let spriteOrder: [FrogMood] = [.sunny, .clearNight, .cloudy, .foggy, .rainy, .stormy, .snowy, .windy, .hot, .cold]
}

extension FrogMood {
    /// A general description of the weather's scene, used only when a kind has no outfit list of its own.
    var pose: String {
        switch self {
        case .sunny: return "relaxing in sunglasses with a drink"
        case .clearNight: return "in pajamas with a telescope"
        case .cloudy: return "reading with a warm drink"
        case .foggy: return "holding a lantern"
        case .rainy: return "in a raincoat and boots, splashing"
        case .stormy: return "sheltering under a big leaf"
        case .snowy: return "in a hat and scarf, building a snowman"
        case .windy: return "flying a kite"
        case .hot: return "in a sun hat with an ice pop and a fan"
        case .cold: return "in earmuffs and a scarf with a warm drink"
        }
    }

    /// Short name of the weather an outfit is for.
    var outfitTitle: String {
        switch self {
        case .sunny: return "Sunny"
        case .clearNight: return "Clear night"
        case .cloudy: return "Cloudy"
        case .foggy: return "Fog"
        case .rainy: return "Rain"
        case .stormy: return "Storm"
        case .snowy: return "Snow"
        case .windy: return "Wind"
        case .hot: return "Heat"
        case .cold: return "Cold"
        }
    }
}

/// A checked fact about an animal, with where it came from. Loaded from facts.json when the app includes it.
struct AnimalFact: Codable, Equatable {
    let fact: String
    let home: String?
    let source: String?
}

enum AnimalFacts {
    static let all: [String: AnimalFact] = {
        guard let url = Bundle.main.url(forResource: "facts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let facts = try? JSONDecoder().decode([String: AnimalFact].self, from: data) else { return [:] }
        return facts
    }()
}

/// What each kind of animal wears and does in each kind of weather, in the order of the sprite atlas.
/// These match the illustrations, and are read out by VoiceOver.
enum AnimalOutfits {
    static let scenes: [String: [String]] = [
        "Glass frog": [
            "wearing a straw boater hat, sitting in a small inflatable swim ring",
            "in striped pajamas, looking at the stars through a telescope",
            "in a knitted cardigan, painting at a small easel",
            "in a yellow fisherman's hat, holding up a glowing lantern",
            "in a raincoat and rain boots, jumping in a puddle",
            "in a hooded cape, sheltering under one big leaf",
            "in a bobble hat and scarf, building a small snowman",
            "with a long scarf streaming sideways, flying a kite",
            "in a wide sun hat, eating an ice pop",
            "in earmuffs and mittens, holding a steaming mug",
        ],
        "Sloth": [
            "in a flowery short-sleeved shirt and sunglasses, lying in a hammock",
            "in a nightcap and sleep mask, fast asleep hugging a pillow",
            "in a cosy sweater, knitting a long scarf",
            "in a trench coat, shining a flashlight ahead",
            "in a rain poncho, sitting under a huge umbrella",
            "wrapped in a blanket, wearing big headphones, eyes closed calmly",
            "in a puffy parka, sitting on a wooden sled",
            "in pilot goggles and a scarf, holding a balloon on a string that pulls sideways",
            "in a sleeveless top, sitting in front of an electric fan with a glass of lemonade",
            "bundled in a thick duvet, hugging a hot water bottle",
        ],
        "Koala": [
            "in a bucket hat, carrying a surfboard under one arm",
            "in a dressing gown, reading a book by candlelight",
            "in denim overalls, watering a potted plant",
            "in a knitted beanie, looking through binoculars",
            "under a clear dome umbrella, in tall rubber boots",
            "with the hood of a raincoat pulled up, hugging a tree stump tightly",
            "in a ski jacket and goggles, standing on skis with poles",
            "in a windbreaker jacket, holding a spinning pinwheel",
            "in a sun visor, drinking from a big water bottle beside a garden sprinkler",
            "in a woolly sweater and beanie, toasting a marshmallow over a tiny campfire",
        ],
        "Panda": [
            "in a baseball cap, having a picnic with a basket of bamboo",
            "in a star-patterned onesie, yawning and holding a teddy bear",
            "in a hoodie, playing a ukulele",
            "in a detective cape, peering through a magnifying glass",
            "in a yellow raincoat, sailing a paper boat on a puddle",
            "peeking out of a small dome tent, holding a torch",
            "in earmuffs and a scarf, about to throw a snowball",
            "in a scarf, running after its hat as it blows away",
            "in swim shorts, sitting in a paddling pool with a slice of watermelon",
            "in a puffer vest and mittens, ice skating",
        ],
        "Capybara": [
            "in a flower garland and sunglasses, floating in an inflatable ring",
            "soaking in a wooden hot tub with a small towel on its head, under a crescent moon",
            "in an apron, holding a tray of fresh buns",
            "in a tweed flat cap, drinking tea on a small bench",
            "with a lily pad held up as an umbrella, wearing rain boots, smiling",
            "in a life jacket and helmet, completely calm, holding a flashlight",
            "sitting in a steaming hot spring with snow on the rocks around it and an orange on its head",
            "in a bandana, holding an umbrella that has blown inside out",
            "in a straw hat, munching a big slice of watermelon",
            "in a knitted poncho, carrying a bundle of firewood",
        ],
        "Bat": [
            "hanging upside down under a beach parasol, wearing big sunglasses and a tiny sun hat",
            "wide awake and happy, flying in a small cape and top hat among stars",
            "hanging upside down in a sweater vest, reading a newspaper",
            "in a reflective vest and a headlamp that shines a beam",
            "hanging upside down, wrapped in its wings, holding a tiny umbrella",
            "in a pilot's leather helmet, clinging tightly to a branch",
            "in tiny earmuffs and a long striped scarf, catching a snowflake on its tongue",
            "in pilot goggles and a scarf, gliding with wings spread wide",
            "fanning itself with a leaf and sipping fruit juice through a straw",
            "hanging upside down, rolled up snugly in a blanket",
        ],
        "Snake": [
            "coiled on a warm rock, wearing a tiny sun visor, a bottle of sunscreen beside it",
            "in a nightcap, coiled in a basket bed with an open book",
            "in a bow tie, coiled around a large teacup",
            "in a deerstalker hat, holding a small lantern with its tail",
            "in a rain hat, holding an umbrella with its tail",
            "peeking out of a flowerpot, wearing a small safety helmet",
            "wearing one very long striped knitted tube sweater along its body and a bobble hat",
            "with a long scarf streaming sideways, holding a pinwheel in its tail",
            "coiled happily around a big ice cream cone, wearing sunglasses",
            "wearing several small scarves along its body, coiled around a hot water bottle",
        ],
        "Wildcard": [
            "in a flower-print shirt, playing a small guitar",
            "in pajamas, sitting on a mushroom, holding a jar of glowing fireflies",
            "in a beret, writing in a notebook",
            "in an explorer's pith helmet, holding a compass",
            "in swim goggles, dancing joyfully in the rain with no coat",
            "sitting inside a teacup, wearing the saucer on its head like a helmet",
            "in mittens and earmuffs, pulling a tiny sled",
            "in a poncho, floating down holding a dandelion seed like a parachute",
            "in swim trunks, lounging in a coconut-shell bath with a paper-umbrella drink",
            "in a woolly sweater, holding a steaming bowl of soup",
        ],
    ]

    static func pose(kind: String, mood: FrogMood) -> String {
        let index = FrogMood.spriteOrder.firstIndex(of: mood) ?? 0
        let list = scenes[kind] ?? scenes[AnimalLibrary.wildcardKind] ?? []
        return list.indices.contains(index) ? list[index] : mood.pose
    }
}

/// Decides which animals are out in a given hour: two to four different ones,
/// the same for everyone during that hour, with a wildcard guest each day.
enum AnimalRoster {
    /// Small deterministic generator (mulberry32) so an hour always gives the same group.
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

    static func animals(day: Int, hour: Int, from library: [Animal] = AnimalLibrary.all) -> [Animal] {
        guard !library.isEmpty else { return [] }
        var random = Generator(state: UInt32(truncatingIfNeeded: day * 24 + hour + 7919))
        let count = 2 + Int(random.next() * 3)
        var result: [Animal] = []

        let wildcards = library.filter(\.isWildcard)
        if !wildcards.isEmpty {
            let guest = wildcards[day % wildcards.count]
            let chance = random.next()
            if hour % 3 == day % 3 || chance < 0.25 {
                result.append(guest)
            }
        }

        var kinds = AnimalLibrary.kinds
        for i in stride(from: kinds.count - 1, to: 0, by: -1) {
            let j = Int(random.next() * Double(i + 1))
            kinds.swapAt(i, j)
        }
        for kind in kinds where result.count < count {
            let members = library.filter { $0.kind == kind }
            guard !members.isEmpty, let kindIndex = AnimalLibrary.kinds.firstIndex(of: kind) else { continue }
            result.append(members[(day + hour + kindIndex) % members.count])
        }
        return result
    }

    /// Days since 1 January 1970 in local time. The web and Android app count the same way, so every version shows the same animals.
    static func dayNumber(for date: Date, calendar: Calendar = .current) -> Int {
        let offset = Double(calendar.timeZone.secondsFromGMT(for: date))
        return Int(((date.timeIntervalSince1970 + offset) / 86_400).rounded(.down))
    }

    /// Whether the scene is mirrored this hour, for variety.
    static func isFlipped(at date: Date, calendar: Calendar = .current) -> Bool {
        let day = dayNumber(for: date, calendar: calendar)
        return (day + calendar.component(.hour, from: date)) % 2 == 1
    }

    static func animals(at date: Date, calendar: Calendar = .current, from library: [Animal] = AnimalLibrary.all) -> [Animal] {
        let day = dayNumber(for: date, calendar: calendar)
        let hour = calendar.component(.hour, from: date)
        return animals(day: day, hour: hour, from: library)
    }
}

/// Cuts single illustrations out of the bundled atlases and keeps them in memory.
enum SpriteStore {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for animal: Animal, mood: FrogMood) -> UIImage? {
        let index = FrogMood.spriteOrder.firstIndex(of: mood) ?? 0
        let key = "\(animal.id)-\(index)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = Bundle.main.url(forResource: animal.id, withExtension: "webp"),
              let atlas = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
        let cell = CGFloat(atlas.width) / 5
        let rect = CGRect(x: CGFloat(index % 5) * cell, y: CGFloat(index / 5) * cell, width: cell, height: cell)
        guard let cropped = atlas.cropping(to: rect) else { return nil }
        let image = UIImage(cgImage: cropped)
        cache.setObject(image, forKey: key)
        return image
    }
}
