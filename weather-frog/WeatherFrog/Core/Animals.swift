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
    /// What the animals are doing in this weather's illustration, for VoiceOver.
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
