import Foundation

// "Suggested stories": sets of the user's videos that could make one edit, found from on-device signals
// only (dates, the location stored with each video as plain numbers, the camera, subjects found by
// Vision in sets the user opens, and words of transcripts already on the device). No place names are
// looked up (that would need a server); places are shown without names or distances.

/// What is known about one video before anything heavy runs.
struct StoryVideoMeta: Hashable, Sendable, Identifiable {
    var id: String
    var date: Date
    var duration: Double
    var latitude: Double?
    var longitude: Double?
    var camera: String?
    /// "people", "animals", "dog", "person-group-2" (from Vision, only for opened sets).
    var subjects: Set<String> = []
    /// Content words of a cached transcript.
    var keywords: Set<String> = []
    /// Good highlight windows, when the video was already measured.
    var highlightCount: Int?
    /// Words recognised (nil: not listened to yet).
    var spokenWords: Int?
    /// One clear sentence that was heard, for the suggestion card.
    var heard: String?

    var hasLocation: Bool { latitude != nil && longitude != nil }
}

enum StorySuggestionKind: String, Hashable, Sendable, CaseIterable {
    case outing, day, trip, place, camera, subjects, topic

    /// Higher wins when two kinds find the same set.
    var specificity: Int {
        switch self {
        case .outing: return 6
        case .trip: return 5
        case .camera: return 4
        case .subjects: return 3
        case .topic: return 2
        case .place: return 1
        case .day: return 0
        }
    }
}

struct StorySuggestion: Identifiable, Hashable, Sendable {
    var kind: StorySuggestionKind
    /// Time order.
    var videoIDs: [String]
    /// "Sat, Dec 12, morning"
    var title: String
    /// "6 videos · 7 min · mostly speech"
    var meta: String
    /// "Heard: “…”" or "Would be built from picture and sound." (nil: not listened to yet).
    var heardLine: String?
    /// Why these belong together ("Shot within an hour at the same place").
    var reason: String
    var totalDuration: Double
    var rank: Double
    var firstDate: Date
    var lastDate: Date

    var id: String { kind.rawValue + ":" + videoIDs.joined(separator: ",") }
}

enum StorySuggester {
    struct Options: Sendable {
        /// A gap longer than this starts a new outing.
        var outingGap: TimeInterval = 2 * 3600
        /// Same place: within this many metres of the set's centre.
        var placeRadius = 500.0
        /// The usual area: videos within this many metres belong to "home".
        var homeRadius = 25_000.0
        /// Away: farther than this from the usual area.
        var tripDistance = 50_000.0
        var minClips = 2
        var minTotal = 20.0
        var maxSuggestions = 24
    }

    // MARK: Geometry

    /// Great-circle distance in metres.
    static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
    }

    static func centre(_ videos: [StoryVideoMeta]) -> (Double, Double)? {
        let located = videos.compactMap { v -> (Double, Double)? in
            guard let lat = v.latitude, let lon = v.longitude else { return nil }
            return (lat, lon)
        }
        guard !located.isEmpty else { return nil }
        return (located.map(\.0).reduce(0, +) / Double(located.count), located.map(\.1).reduce(0, +) / Double(located.count))
    }

    /// All located videos within `radius` of the set's centre (and at least two located).
    static func samePlace(_ videos: [StoryVideoMeta], radius: Double) -> Bool {
        let located = videos.filter(\.hasLocation)
        guard located.count >= 2, located.count * 2 >= videos.count, let middle = centre(located) else { return false }
        return located.allSatisfy { distance($0.latitude!, $0.longitude!, middle.0, middle.1) <= radius }
    }

    /// Greedy clusters of located videos (each joins the first cluster whose centre is within `radius`).
    static func clusters(_ videos: [StoryVideoMeta], radius: Double) -> [[StoryVideoMeta]] {
        var groups: [[StoryVideoMeta]] = []
        for video in videos.sorted(by: { $0.date < $1.date }) where video.hasLocation {
            if let index = groups.firstIndex(where: { group in
                guard let middle = centre(group) else { return false }
                return distance(video.latitude!, video.longitude!, middle.0, middle.1) <= radius
            }) {
                groups[index].append(video)
            } else {
                groups.append([video])
            }
        }
        return groups
    }

    // MARK: Wording

    static func partOfDay(_ date: Date, calendar: Calendar) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        case 17..<21: return "evening"
        default: return "night"
        }
    }

    static func formatter(_ template: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? Locale.current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    /// "Today", "Yesterday", "Sat, Dec 12" (with the year when it is not this year).
    static func dayName(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return formatter(sameYear ? "EEEMMMd" : "yEEEMMMd", calendar: calendar).string(from: date)
    }

    /// "Dec 5 \u{2013} 13" or "Nov 28 \u{2013} Dec 3"
    static func dayRange(_ first: Date, _ last: Date, calendar: Calendar) -> String {
        let start = formatter("MMMd", calendar: calendar).string(from: first)
        let sameMonth = calendar.isDate(first, equalTo: last, toGranularity: .month)
        let end = formatter(sameMonth ? "d" : "MMMd", calendar: calendar).string(from: last)
        return "\(start) \u{2013} \(end)"
    }

    /// "45 s", "7 min"
    static func roughLength(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(saturating: seconds.rounded())) s" : "\(max(1, Int(saturating: (seconds / 60).rounded()))) min"
    }

    /// Meta line and heard line of a set.
    static func describe(_ set: [StoryVideoMeta], total: Double) -> (meta: String, heard: String?) {
        var meta = "\(set.count) videos \u{00B7} \(roughLength(total))"
        let listened = set.filter { $0.spokenWords != nil }
        guard listened.count * 2 >= set.count, !listened.isEmpty else { return (meta, nil) }
        let talkers = listened.filter { ($0.spokenWords ?? 0) >= 8 }
        meta += talkers.count * 2 >= listened.count ? " \u{00B7} mostly speech" : " \u{00B7} mostly action"
        if let best = set.filter({ $0.heard?.isEmpty == false }).max(by: { ($0.spokenWords ?? 0) < ($1.spokenWords ?? 0) }),
           let heard = best.heard {
            return (meta, "Heard: \u{201C}\(StoryText.shorten(heard, limit: 60))\u{201D}")
        }
        return (meta, "Would be built from picture and sound.")
    }

    static func clipsAndLength(_ count: Int, _ seconds: Double) -> String {
        "\(count) clips, \(StoryText.length(seconds))"
    }

    static func hours(_ span: TimeInterval) -> String {
        let hours = Int((span / 3600).rounded(.up))
        switch hours {
        case ...1: return "an hour"
        case 2: return "two hours"
        case 3: return "three hours"
        default: return "\(hours) hours"
        }
    }

    // MARK: Grouping

    static func suggest(_ input: [StoryVideoMeta], now: Date, calendar: Calendar = .current, options: Options = Options()) -> [StorySuggestion] {
        let videos = input.filter { $0.duration > 0 }.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
        guard videos.count >= options.minClips else { return [] }
        var found: [StorySuggestion] = []

        func make(_ kind: StorySuggestionKind, _ set: [StoryVideoMeta], title: String, reason: String) {
            let set = set.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
            let total = set.reduce(0) { $0 + $1.duration }
            guard set.count >= options.minClips, total >= options.minTotal, let first = set.first, let last = set.last else { return }
            let described = describe(set, total: total)
            found.append(StorySuggestion(kind: kind, videoIDs: set.map(\.id),
                                         title: title, meta: described.meta, heardLine: described.heard, reason: reason,
                                         totalDuration: total, rank: rank(set, kind: kind),
                                         firstDate: first.date, lastDate: last.date))
        }

        // Outings: split at long gaps.
        var outings: [[StoryVideoMeta]] = []
        for video in videos {
            if let last = outings.last?.last, video.date.timeIntervalSince(last.date) <= options.outingGap,
               calendar.isDate(video.date, inSameDayAs: last.date) || video.date.timeIntervalSince(last.date) < 3600 {
                outings[outings.count - 1].append(video)
            } else {
                outings.append([video])
            }
        }
        for outing in outings {
            guard let first = outing.first, let last = outing.last else { continue }
            let span = last.date.addingTimeInterval(last.duration).timeIntervalSince(first.date)
            let title = "\(dayName(first.date, now: now, calendar: calendar)), \(partOfDay(first.date, calendar: calendar))"
            let reason = samePlace(outing, radius: options.placeRadius)
                ? "Shot within \(hours(span)) at the same place"
                : "Shot within \(hours(span)) of each other"
            make(.outing, outing, title: title, reason: reason)
            // Same camera inside a mixed-camera outing.
            cameraSubsets(outing, title: title, make: make)
        }

        // Whole days with more than one outing.
        let days = Dictionary(grouping: videos) { calendar.startOfDay(for: $0.date) }
        for (day, set) in days {
            let outingCount = outings.filter { calendar.isDate($0[0].date, inSameDayAs: day) }.count
            guard outingCount > 1 else { continue }
            make(.day, set, title: "\(dayName(day, now: now, calendar: calendar)), whole day", reason: "Everything you filmed that day (\(outingCount) outings)")
        }

        // Trips: consecutive days away from the usual area.
        let wide = clusters(videos, radius: options.homeRadius)
        if let home = wide.max(by: { a, b in
            let da = Set(a.map { calendar.startOfDay(for: $0.date) }).count, db = Set(b.map { calendar.startOfDay(for: $0.date) }).count
            return da != db ? da < db : a.count < b.count
        }), let homeCentre = centre(home), wide.count > 1 {
            let (homeLat, homeLon) = homeCentre
            let sortedDays = days.keys.sorted()
            var run: [Date] = []
            func flushTrip() {
                defer { run = [] }
                guard run.count >= 2, let first = run.first, let last = run.last else { return }
                let set = run.flatMap { days[$0] ?? [] }
                make(.trip, set, title: "\(dayRange(first, last, calendar: calendar)), whole trip",
                     reason: "Filmed over \(run.count) days away from where you usually film")
            }
            for day in sortedDays {
                let located = (days[day] ?? []).filter(\.hasLocation)
                let away = !located.isEmpty && located.allSatisfy { distance($0.latitude!, $0.longitude!, homeLat, homeLon) > options.tripDistance }
                if away {
                    if let previous = run.last, let gap = calendar.dateComponents([.day], from: previous, to: day).day, gap > 2 { flushTrip() }
                    run.append(day)
                } else {
                    flushTrip()
                }
            }
            flushTrip()
        }

        // Same place on different days.
        for cluster in clusters(videos, radius: options.placeRadius) {
            let dayCount = Set(cluster.map { calendar.startOfDay(for: $0.date) }).count
            guard dayCount >= 2 else { continue }
            make(.place, cluster, title: "Same place, \(dayCount) days", reason: "Filmed at the same place on \(dayCount) different days")
        }

        // Same subjects (only known for analysed videos).
        let tags = Set(videos.flatMap(\.subjects))
        for tag in tags.sorted() {
            let set = videos.filter { $0.subjects.contains(tag) }
            guard set.count < videos.count || tag.hasPrefix("person-group") else { continue }
            let (title, reason) = subjectWording(tag)
            make(.subjects, set, title: title, reason: reason)
        }

        // Topic overlap of cached transcripts: videos sharing at least two content words.
        for group in topicGroups(videos, calendar: calendar) {
            let shared = group.dropFirst().reduce(group[0].keywords) { $0.intersection($1.keywords) }
            let words = (shared.isEmpty ? mostCommon(group) : Array(shared)).sorted().prefix(2)
            let quoted = words.map { "\u{201C}\($0)\u{201D}" }.joined(separator: " and ")
            make(.topic, group, title: "About \(quoted)", reason: "You talk about \(quoted) in these clips")
        }

        // One suggestion per set of videos: the most specific kind.
        var best: [String: StorySuggestion] = [:]
        for suggestion in found {
            let key = suggestion.videoIDs.joined(separator: ",")
            if let existing = best[key], existing.kind.specificity >= suggestion.kind.specificity { continue }
            best[key] = suggestion
        }
        return best.values
            .sorted { $0.rank != $1.rank ? $0.rank > $1.rank : ($0.lastDate != $1.lastDate ? $0.lastDate > $1.lastDate : $0.id < $1.id) }
            .prefix(options.maxSuggestions)
            .map { $0 }
    }

    private static func cameraSubsets(_ set: [StoryVideoMeta], title: String,
                                      make: (StorySuggestionKind, [StoryVideoMeta], String, String) -> Void) {
        let cameras = Dictionary(grouping: set.filter { $0.camera != nil }) { $0.camera! }
        guard cameras.count >= 2 else { return }
        for (camera, subset) in cameras.sorted(by: { $0.key < $1.key }) where subset.count >= 2 {
            make(.camera, subset, "\(title), \(camera)", "Same camera (\(camera)), same outing")
        }
    }

    static func subjectWording(_ tag: String) -> (String, String) {
        switch tag {
        case "people": return ("People", "People appear in each of these clips")
        case "animals": return ("Animals", "Animals appear in each of these clips")
        case "dog": return ("Dogs", "A dog appears in each of these clips")
        case "cat": return ("Cats", "A cat appears in each of these clips")
        default:
            if tag.hasPrefix("person-group") { return ("Same faces", "Faces that look alike appear in each of these clips") }
            return (tag.capitalized, "\(tag.capitalized) in each of these clips")
        }
    }

    /// Videos linked when they share at least two keywords, joined transitively; only groups that span
    /// more than one day or outing are useful (the rest are already an outing).
    static func topicGroups(_ videos: [StoryVideoMeta], calendar: Calendar = .current) -> [[StoryVideoMeta]] {
        let withWords = videos.filter { $0.keywords.count >= 2 }
        guard withWords.count >= 2 else { return [] }
        var parent = Array(withWords.indices)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for i in withWords.indices {
            for j in withWords.indices where j > i && withWords[i].keywords.intersection(withWords[j].keywords).count >= 2 {
                parent[find(i)] = find(j)
            }
        }
        let groups = Dictionary(grouping: withWords.indices) { find($0) }.values.map { $0.map { withWords[$0] } }
        return groups.filter { $0.count >= 2 && Set($0.map { calendar.startOfDay(for: $0.date) }).count >= 2 }
            .sorted { ($0.first?.date ?? .distantPast) < ($1.first?.date ?? .distantPast) }
    }

    static func mostCommon(_ group: [StoryVideoMeta]) -> [String] {
        var counts: [String: Int] = [:]
        for video in group { for word in video.keywords { counts[word, default: 0] += 1 } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(2).map(\.key)
    }

    /// More good highlight windows and more variety rank higher.
    static func rank(_ set: [StoryVideoMeta], kind: StorySuggestionKind) -> Double {
        let highlights = set.reduce(0) { total, video in
            total + (video.highlightCount ?? (video.duration >= 5 ? Int.clamped(video.duration / 20, to: 1...3) : 0))
        }
        let cameras = Set(set.compactMap(\.camera)).count
        let subjects = Set(set.flatMap(\.subjects)).count
        let spread = min(3, Set(set.map { Int($0.date.timeIntervalSince1970 / 3600) }).count)
        let talk = set.filter { !$0.keywords.isEmpty }.count > 0 ? 1 : 0
        let variety = Double(min(3, cameras) + min(3, subjects) + spread + talk)
        let bonus: Double = kind == .outing ? 0.5 : (kind == .trip ? 0.7 : 0)
        return log(1 + Double(highlights)) * 2 + variety * 0.5 + bonus
    }
}
