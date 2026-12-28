import Foundation

// The numbers on the Library Analysis screen, built from the stored rows in two streaming passes (nothing is
// collected but counts): the first learns each camera's crop factor and each phone's built-in lenses, the
// second counts. Pure and unit-tested.

/// The three ways of counting on the screen.
enum LAStatsMode: String, CaseIterable, Identifiable, Sendable {
    case all
    /// Each burst counts as one photo.
    case burstsOnce
    case favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All Photos"
        case .burstsOnce: return "Bursts Once"
        case .favorites: return "Favorites"
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .all: return "All photos"
        case .burstsOnce: return "Bursts counted once"
        case .favorites: return "Favorites only"
        }
    }
}

/// 35 mm-equivalent focal length buckets.
enum LAFocalBucket: Int, CaseIterable, Identifiable, Sendable {
    case ultraWide, mm24, mm28, mm35, mm50, mm85, mm135, mm200, mm300, mm400

    var id: Int { rawValue }

    static func of(_ mm: Double) -> LAFocalBucket? {
        guard mm.isFinite, mm > 0 else { return nil }
        switch mm {
        case ..<20: return .ultraWide
        case ..<26: return .mm24
        case ..<32: return .mm28
        case ..<43: return .mm35
        case ..<65: return .mm50
        case ..<105: return .mm85
        case ..<170: return .mm135
        case ..<250: return .mm200
        case ..<350: return .mm300
        default: return .mm400
        }
    }

    /// The short label under a bar.
    var label: String {
        switch self {
        case .ultraWide: return "<20"
        case .mm24: return "24"
        case .mm28: return "28"
        case .mm35: return "35"
        case .mm50: return "50"
        case .mm85: return "85"
        case .mm135: return "135"
        case .mm200: return "200"
        case .mm300: return "300"
        case .mm400: return "400+"
        }
    }

    /// In a sentence: "ultra-wide", "50 mm", "400 mm or longer".
    var words: String {
        switch self {
        case .ultraWide: return "ultra-wide"
        case .mm400: return "400 mm or longer"
        default: return label + " mm"
        }
    }

    /// The bucket's representative focal length, for "half are 300 mm or more".
    var nominal: Int {
        switch self {
        case .ultraWide: return 16
        case .mm24: return 24
        case .mm28: return 28
        case .mm35: return 35
        case .mm50: return 50
        case .mm85: return 85
        case .mm135: return 135
        case .mm200: return 200
        case .mm300: return 300
        case .mm400: return 400
        }
    }
}

/// One line of a ranked list.
struct LARankedItem: Identifiable, Equatable, Sendable {
    var key: String
    var name: String
    var count: Int
    /// Share of the photos counted (0...1).
    var share: Double
    var isUnknown = false
    var id: String { key }
}

/// What one counting mode found.
struct LAModeStats: Equatable, Sendable {
    /// Photos counted with camera details.
    var photos = 0
    /// Per `LAFocalBucket`, in order.
    var focalBuckets = Array(repeating: 0, count: LAFocalBucket.allCases.count)
    /// Photos with a known equivalent focal length.
    var withFocal = 0
    /// The most used exact focal lengths (rounded mm), most used first.
    var topFocals: [(mm: Int, count: Int)] = []
    var cameras: [LARankedItem] = []
    var lenses: [LARankedItem] = []

    static func == (lhs: LAModeStats, rhs: LAModeStats) -> Bool {
        lhs.photos == rhs.photos && lhs.focalBuckets == rhs.focalBuckets && lhs.withFocal == rhs.withFocal
            && lhs.topFocals.map(\.mm) == rhs.topFocals.map(\.mm) && lhs.topFocals.map(\.count) == rhs.topFocals.map(\.count)
            && lhs.cameras == rhs.cameras && lhs.lenses == rhs.lenses
    }

    /// The bucket that holds the middle photo, nil without focal lengths.
    var medianBucket: LAFocalBucket? {
        guard withFocal > 0 else { return nil }
        let half = (withFocal + 1) / 2
        var running = 0
        for bucket in LAFocalBucket.allCases {
            running += focalBuckets[bucket.rawValue]
            if running >= half { return bucket }
        }
        return nil
    }
}

struct LAYearLine: Equatable, Sendable {
    var year: Int
    var photos: Int
    var favorites: Int
    /// The camera used most that year (nil without camera details).
    var topCamera: String?
}

struct LARateLine: Equatable, Sendable, Identifiable {
    var name: String
    var photos: Int
    var favorites: Int
    var rate: Double { photos > 0 ? Double(favorites) / Double(photos) : 0 }
    var id: String { name }
}

/// Everything the screen shows as numbers.
struct LAStats: Equatable, Sendable {
    var modes: [LAStatsMode: LAModeStats] = [:]
    /// Photos analysed (screenshots and failed photos left out).
    var photos = 0
    var screenshots = 0
    var favorites = 0
    /// Photos that are part of a burst, and how many bursts.
    var inBursts = 0
    var bursts = 0
    /// Photos with camera details read on this device.
    var withDetails = 0
    /// Originals only in iCloud (their details are not counted).
    var notOnDevice = 0
    /// Files without camera details.
    var noDetails = 0
    var years: [LAYearLine] = []
    /// Photos per hour of the day (24 entries).
    var hours = Array(repeating: 0, count: 24)
    var apertures: [LARankedItem] = []
    var isoRanges: [LARankedItem] = []
    var favoriteRateByCamera: [LARateLine] = []
    var favoriteRateByFocal: [LARateLine] = []

    func mode(_ mode: LAStatsMode) -> LAModeStats { modes[mode] ?? LAModeStats() }
    var isEmpty: Bool { photos == 0 }
}

// MARK: - Names

/// Camera and lens names grouped so that case, spacing, punctuation and a maker's name in front do not make
/// two entries of the same thing.
enum LANames {
    /// Known maker spellings, as written in EXIF, and how the screen names them.
    static let makers: [(prefixes: [String], name: String)] = [
        (["nikon corporation", "nikon"], "Nikon"),
        (["canon"], "Canon"),
        (["sony"], "Sony"),
        (["fujifilm", "fuji photo film"], "Fujifilm"),
        (["om digital solutions", "om system"], "OM System"),
        (["olympus imaging corp.", "olympus corporation", "olympus"], "Olympus"),
        (["panasonic"], "Panasonic"),
        (["leica camera ag", "leica"], "Leica"),
        (["ricoh imaging company, ltd.", "ricoh imaging company", "ricoh"], "Ricoh"),
        (["pentax corporation", "pentax"], "Pentax"),
        (["apple"], "Apple"),
        (["google"], "Google"),
        (["samsung"], "Samsung"),
        (["dji"], "DJI"),
        (["hasselblad"], "Hasselblad"),
        (["gopro"], "GoPro"),
        (["sigma"], "Sigma"),
        (["tamron"], "Tamron"),
        (["zeiss"], "Zeiss"),
        (["tokina"], "Tokina"),
        (["viltrox"], "Viltrox"),
        (["samyang"], "Samyang"),
        (["laowa", "venus optics"], "Laowa"),
    ]

    /// Lowercase letters and digits only ("ILCE-7M4" and "ilce 7m4" are both "ilce7m4").
    static func squash(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init))
    }

    static func trimmed(_ text: String?) -> String? {
        guard let text else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return value.isEmpty ? nil : value
    }

    /// The screen's maker name for an EXIF make.
    static func maker(_ make: String?) -> String? {
        guard let make = trimmed(make) else { return nil }
        let lower = make.lowercased()
        for entry in makers where entry.prefixes.contains(where: { lower.hasPrefix($0) }) { return entry.name }
        // An unknown maker in capitals reads better in title case ("ACME" -> "Acme").
        if make == make.uppercased(), make.count > 3 { return make.capitalized }
        return make
    }

    /// `text` without a maker's name in front ("Canon EOS R5" -> "EOS R5", "SONY FE 70-200" -> "FE 70-200").
    static func withoutMaker(_ text: String, make: String?) -> String {
        var candidates = makers.flatMap(\.prefixes)
        if let make = trimmed(make)?.lowercased() { candidates.insert(make, at: 0) }
        let lower = text.lowercased()
        for prefix in candidates.sorted(by: { $0.count > $1.count }) where lower.hasPrefix(prefix) {
            let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-_,.")))
            if !rest.isEmpty { return rest }
        }
        return text
    }

    /// (grouping key, name to show) for a camera; nil without a model.
    static func camera(make: String?, model: String?) -> (key: String, name: String)? {
        guard let model = trimmed(model) else {
            guard let maker = maker(make) else { return nil }
            return ("maker:" + squash(maker), maker)
        }
        let maker = maker(make)
        let bare = withoutMaker(model, make: make)
        let key = squash(maker ?? "") + ":" + squash(bare)
        // Phones and models that already say the maker keep their own name ("iPhone 15 Pro", "Canon EOS R5").
        let name: String
        if model.lowercased().hasPrefix("iphone") || model.lowercased().hasPrefix("ipad") {
            name = model
        } else if let maker, !bare.lowercased().hasPrefix(maker.lowercased()) {
            name = maker + " " + bare
        } else {
            name = bare
        }
        return (key, name)
    }

    /// Lens grouping key: maker removed, "mm" and dashes normalised, letters and digits only.
    static func lensKey(_ lens: String, make: String?) -> String {
        "lens:" + squash(withoutMaker(lens, make: make).replacingOccurrences(of: "\u{2013}", with: "-"))
    }

    /// Physical focal length in a lens name ("... 6.765mm f/1.78" -> 6.765).
    static func millimetres(in lens: String) -> Double? {
        guard let range = lens.range(of: #"([0-9]+(\.[0-9]+)?)\s*mm"#, options: .regularExpression) else { return nil }
        let number = lens[range].replacingOccurrences(of: "mm", with: "").trimmingCharacters(in: .whitespaces)
        return Double(number)
    }

    static func isPhone(make: String?, model: String?) -> Bool {
        let model = (model ?? "").lowercased()
        return model.hasPrefix("iphone") || model.hasPrefix("ipad")
    }

    enum PhoneLens: String, Sendable {
        case ultraWide = "Ultra Wide"
        case main = "Main"
        case telephoto = "Telephoto"
        case front = "Front"
    }

    /// Which built-in lens of a phone took the photo, from the lens name and the other back lenses seen
    /// on the same model (smallest focal length = ultra wide, largest = telephoto).
    static func phoneLens(_ lens: String, backLenses: [Double]) -> PhoneLens {
        let lower = lens.lowercased()
        if lower.contains("front") { return .front }
        guard let mm = millimetres(in: lens) else { return .main }
        let distinct = Array(Set(backLenses.map { ($0 * 100).rounded() / 100 })).sorted()
        let value = (mm * 100).rounded() / 100
        switch distinct.count {
        case 0, 1:
            return .main
        case 2:
            // Two back lenses: wide + main when the smaller is very short, else main + telephoto.
            if distinct[0] < 3 { return value == distinct[0] ? .ultraWide : .main }
            return value == distinct[1] ? .telephoto : .main
        default:
            if value == distinct.first { return .ultraWide }
            if value == distinct.last { return .telephoto }
            return .main
        }
    }
}

// MARK: - Builder

/// Learned in the first pass.
struct LAStatsContext: Sendable {
    /// Crop factor per camera key (median of the photos that say it).
    var crops: [String: Double] = [:]
    /// Distinct back lens focal lengths per phone camera key.
    var phoneBackLenses: [String: [Double]] = [:]
}

/// Counts one ranked list, remembering the most common spelling of each key.
struct LARankCounter: Sendable {
    private(set) var counts: [String: Int] = [:]
    private var spellings: [String: [String: Int]] = [:]
    private(set) var total = 0

    mutating func add(key: String, name: String) {
        counts[key, default: 0] += 1
        spellings[key, default: [:]][name, default: 0] += 1
        total += 1
    }

    /// Most used first (ties by name); `unknownKey` is always kept when present, even below the top `limit`.
    func ranked(limit: Int, unknownKey: String? = nil) -> [LARankedItem] {
        let denominator = Double(max(1, total))
        let sorted = counts.sorted { lhs, rhs in
            lhs.value != rhs.value ? lhs.value > rhs.value : name(lhs.key) < name(rhs.key)
        }
        var result: [LARankedItem] = []
        for (key, count) in sorted where key != unknownKey && result.count < limit {
            result.append(LARankedItem(key: key, name: name(key), count: count, share: Double(count) / denominator))
        }
        if let unknownKey, let count = counts[unknownKey] {
            result.append(LARankedItem(key: unknownKey, name: name(unknownKey), count: count,
                                       share: Double(count) / denominator, isUnknown: true))
        }
        return result
    }

    func name(_ key: String) -> String {
        spellings[key]?.max { lhs, rhs in lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key }?.key ?? key
    }
}

struct LAStatsBuilder {
    static let unknownCamera = "Unknown camera"
    static let unknownLens = "Unknown lens"
    static let unknownCameraKey = "unknown-camera"
    static let unknownLensKey = "unknown-lens"
    static let rankLimit = 8

    var calendar: Calendar = .current
    var config = CullConfig()

    // Pass 1
    private var cropSamples: [String: [Double]] = [:]
    private var backLenses: [String: Set<Double>] = [:]
    private(set) var context = LAStatsContext()
    private var prepared = false

    // Pass 2
    private var stats = LAStats()
    private var focalCounts: [LAStatsMode: [Int: Int]] = [:]
    private var cameraCounters: [LAStatsMode: LARankCounter] = [:]
    private var lensCounters: [LAStatsMode: LARankCounter] = [:]
    private var yearCounts: [Int: (photos: Int, favorites: Int)] = [:]
    private var yearCameras: [Int: LARankCounter] = [:]
    private var apertureCounter = LARankCounter()
    private var isoCounter = LARankCounter()
    private var rateByCamera: [String: (name: String, photos: Int, favorites: Int)] = [:]
    private var rateByBucket: [LAFocalBucket: (photos: Int, favorites: Int)] = [:]
    private var seenPhotoKitBursts = Set<String>()
    private var burstsCounted = Set<String>()
    // Camera bursts (no PhotoKit burst id): the previous photo of the same camera and the run so far.
    private var previous: (camera: String, time: Double, burst: String?)?
    private var runIntervals: [Double] = []
    private var runFirstID: String?
    private var runCounted = false
    private var runSize = 0

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    /// Photos that count at all: finished, not screenshots.
    static func counts(_ record: LARecord) -> Bool {
        record.status == .done && !record.isScreenshot
    }

    // MARK: Pass 1

    mutating func learn(_ record: LARecord) {
        guard Self.counts(record), record.exifState == .read else { return }
        let camera = LANames.camera(make: record.exif.make, model: record.exif.model)?.key ?? Self.unknownCameraKey
        if let crop = Self.crop(of: record.exif) { cropSamples[camera, default: []].append(crop) }
        if LANames.isPhone(make: record.exif.make, model: record.exif.model), let lens = record.exif.lens,
           !lens.lowercased().contains("front"), let mm = LANames.millimetres(in: lens) {
            backLenses[camera, default: []].insert((mm * 100).rounded() / 100)
        }
    }

    mutating func finishLearning() {
        var context = LAStatsContext()
        for (camera, samples) in cropSamples where !samples.isEmpty {
            let sorted = samples.sorted()
            context.crops[camera] = sorted[sorted.count / 2]
        }
        for (camera, lenses) in backLenses { context.phoneBackLenses[camera] = lenses.sorted() }
        self.context = context
        prepared = true
    }

    /// A photo's own crop factor, when it says one that makes sense.
    static func crop(of exif: LAExif) -> Double? {
        if let crop = exif.cropFactor, crop.isFinite, crop >= 0.9, crop <= 12 { return crop }
        guard let focal = exif.focalLength, let focal35 = exif.focalLength35, focal > 0.5, focal35 > 0.5 else { return nil }
        let crop = focal35 / focal
        return crop.isFinite && crop >= 0.9 && crop <= 12 ? crop : nil
    }

    /// The 35 mm-equivalent focal length: as written, else the real one times the camera's crop factor.
    static func equivalentFocal(_ exif: LAExif, cameraCrop: Double?) -> Double? {
        if let focal35 = exif.focalLength35, focal35.isFinite, focal35 > 0.5 { return focal35 }
        guard let focal = exif.focalLength, focal.isFinite, focal > 0.5 else { return nil }
        if let crop = exif.cropFactor ?? cameraCrop, crop.isFinite, crop >= 0.9, crop <= 12 { return focal * crop }
        return nil
    }

    // MARK: Pass 2

    mutating func add(_ record: LARecord) {
        if !prepared { finishLearning() }
        guard record.status == .done else { return }
        if record.isScreenshot {
            stats.screenshots += 1
            return
        }
        stats.photos += 1
        let favorite = record.stub.favorite
        if favorite { stats.favorites += 1 }
        let year = record.stub.year(calendar: calendar)
        var line = yearCounts[year] ?? (0, 0)
        line.photos += 1
        if favorite { line.favorites += 1 }
        yearCounts[year] = line
        if let hour = record.exif.hour ?? record.stub.created.map({ calendar.component(.hour, from: Date(timeIntervalSince1970: $0)) }),
           (0..<24).contains(hour) {
            stats.hours[hour] += 1
        }

        let countedOnce = burstCountsOnce(record)
        switch record.exifState {
        case .read: stats.withDetails += 1
        case .notOnDevice: stats.notOnDevice += 1
        case .noDetails, .skipped: stats.noDetails += 1
        }
        guard record.exifState == .read else { return }

        let camera = LANames.camera(make: record.exif.make, model: record.exif.model)
            ?? (Self.unknownCameraKey, Self.unknownCamera)
        let lens = lensEntry(record, cameraKey: camera.key, cameraName: camera.name)
        let focal = Self.equivalentFocal(record.exif, cameraCrop: context.crops[camera.key])
        var modes: [LAStatsMode] = [.all]
        if countedOnce { modes.append(.burstsOnce) }
        if favorite { modes.append(.favorites) }
        for mode in modes {
            var modeStats = stats.modes[mode] ?? LAModeStats()
            modeStats.photos += 1
            if let focal, let bucket = LAFocalBucket.of(focal) {
                modeStats.focalBuckets[bucket.rawValue] += 1
                modeStats.withFocal += 1
                focalCounts[mode, default: [:]][Int(saturating: focal.rounded()), default: 0] += 1
            }
            stats.modes[mode] = modeStats
            cameraCounters[mode, default: LARankCounter()].add(key: camera.key, name: camera.name)
            lensCounters[mode, default: LARankCounter()].add(key: lens.key, name: lens.name)
        }
        yearCameras[year, default: LARankCounter()].add(key: camera.key, name: camera.name)
        var rate = rateByCamera[camera.key] ?? (camera.name, 0, 0)
        rate.photos += 1
        if favorite { rate.favorites += 1 }
        rateByCamera[camera.key] = rate
        if let focal, let bucket = LAFocalBucket.of(focal) {
            var bucketRate = rateByBucket[bucket] ?? (0, 0)
            bucketRate.photos += 1
            if favorite { bucketRate.favorites += 1 }
            rateByBucket[bucket] = bucketRate
        }
        if let f = record.exif.fNumber, f.isFinite, f > 0.5 {
            let stop = Self.nearestStop(f)
            apertureCounter.add(key: "f\(stop)", name: "f/" + Self.stopText(stop))
        }
        if let iso = record.exif.iso, iso > 0 {
            let range = Self.isoRange(iso)
            isoCounter.add(key: range.key, name: range.name)
        }
    }

    private func lensEntry(_ record: LARecord, cameraKey: String, cameraName: String) -> (key: String, name: String) {
        guard let lens = LANames.trimmed(record.exif.lens) else { return (Self.unknownLensKey, Self.unknownLens) }
        if LANames.isPhone(make: record.exif.make, model: record.exif.model) {
            let role = LANames.phoneLens(lens, backLenses: context.phoneBackLenses[cameraKey] ?? [])
            return (cameraKey + ":" + role.rawValue, cameraName + " \u{00B7} " + role.rawValue)
        }
        return (LANames.lensKey(lens, make: record.exif.make), lens)
    }

    /// Whether this photo counts in "Bursts Once": a photo outside any burst, or the first of its burst.
    /// Also counts photos in bursts and the bursts themselves. Rows arrive ordered by camera and time.
    private mutating func burstCountsOnce(_ record: LARecord) -> Bool {
        if let burst = record.stub.burstID {
            let first = seenPhotoKitBursts.insert(burst).inserted
            stats.inBursts += 1
            if first { stats.bursts += 1 }
            // A camera run in progress ends at a PhotoKit burst.
            previous = nil
            return first
        }
        let camera = LANames.camera(make: record.exif.make, model: record.exif.model)?.key
        guard let camera, record.exifState == .read, let time = record.stub.created else {
            previous = nil
            return true
        }
        if let prev = previous, prev.camera == camera {
            let gap = time - prev.time
            let a = BurstFrame(id: CullContentID(rawValue: "a"), cameraKey: camera, time: prev.time)
            let b = BurstFrame(id: CullContentID(rawValue: "b"), cameraKey: camera, time: time)
            if gap >= 0, gap <= BurstGrouper.allowedGap(intervals: runIntervals, previous: a, next: b, config: config) {
                runIntervals.append(gap)
                runSize += 1
                if runSize == 2 {
                    // The run became a burst: its first photo was counted alone, now both are in a burst.
                    stats.inBursts += 2
                    stats.bursts += 1
                } else {
                    stats.inBursts += 1
                }
                previous = (camera, time, nil)
                return false
            }
        }
        runIntervals = []
        runSize = 1
        previous = (camera, time, nil)
        return true
    }

    func finish() -> LAStats {
        var result = stats
        for mode in LAStatsMode.allCases {
            var modeStats = result.modes[mode] ?? LAModeStats()
            let focals = focalCounts[mode] ?? [:]
            modeStats.topFocals = focals.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(3).map { (mm: $0.key, count: $0.value) }
            modeStats.cameras = (cameraCounters[mode] ?? LARankCounter()).ranked(limit: Self.rankLimit, unknownKey: Self.unknownCameraKey)
            modeStats.lenses = (lensCounters[mode] ?? LARankCounter()).ranked(limit: Self.rankLimit, unknownKey: Self.unknownLensKey)
            result.modes[mode] = modeStats
        }
        result.years = yearCounts.keys.sorted(by: >).map { year in
            let counts = yearCounts[year] ?? (0, 0)
            let top = yearCameras[year]?.ranked(limit: 1, unknownKey: nil).first?.name
            return LAYearLine(year: year, photos: counts.photos, favorites: counts.favorites, topCamera: top)
        }
        result.apertures = apertureCounter.ranked(limit: 6)
        result.isoRanges = isoCounter.ranked(limit: 6)
        result.favoriteRateByCamera = rateByCamera.values.map { LARateLine(name: $0.name, photos: $0.photos, favorites: $0.favorites) }
            .sorted { $0.photos > $1.photos }
        result.favoriteRateByFocal = LAFocalBucket.allCases.compactMap { bucket in
            rateByBucket[bucket].map { LARateLine(name: bucket.words, photos: $0.photos, favorites: $0.favorites) }
        }
        return result
    }

    // MARK: Apertures and ISO

    static let stops: [Double] = [1.0, 1.2, 1.4, 1.8, 2.0, 2.8, 4.0, 5.6, 8.0, 11, 16, 22, 32]

    static func nearestStop(_ f: Double) -> Double {
        stops.min { abs(log2($0) - log2(f)) < abs(log2($1) - log2(f)) } ?? f
    }

    static func stopText(_ stop: Double) -> String {
        stop == stop.rounded() && stop >= 4 ? String(Int(stop)) : String(format: "%.1f", stop)
    }

    static func isoRange(_ iso: Int) -> (key: String, name: String) {
        switch iso {
        case ...200: return ("iso1", "ISO 200 or lower")
        case ...800: return ("iso2", "ISO 250\u{2013}800")
        case ...3200: return ("iso3", "ISO 1000\u{2013}3200")
        case ...12800: return ("iso4", "ISO 4000\u{2013}12800")
        default: return ("iso5", "Above ISO 12800")
        }
    }

    /// Both passes over a source that can be read twice (the store, or an array in tests).
    static func build(calendar: Calendar = .current, enumerate: ((LARecord) -> Void) -> Void) -> LAStats {
        var builder = LAStatsBuilder(calendar: calendar)
        enumerate { builder.learn($0) }
        builder.finishLearning()
        enumerate { builder.add($0) }
        return builder.finish()
    }
}

// MARK: - Sentences

/// The plain sentence above each chart.
enum LAStatsWording {
    static func percent(_ share: Double) -> String {
        let value = max(0, min(1, share)) * 100
        if value > 0 && value < 1 { return "under 1%" }
        return "\(Int(value.rounded()))%"
    }

    static func grouped(_ value: Int) -> String {
        ImportActivityAttributes.ContentState.grouped(value)
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return items[0] + " and " + items[1]
        default: return items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
        }
    }

    /// "Your most used focal length is 24 mm, then 50 mm and 300 mm."
    static func focalHeadline(_ stats: LAModeStats, mode: LAStatsMode) -> String {
        guard let first = stats.topFocals.first else {
            return "No focal lengths to show yet."
        }
        let rest = stats.topFocals.dropFirst().map { "\($0.mm) mm" }
        let subject: String
        switch mode {
        case .all: subject = "Your most used focal length is"
        case .burstsOnce: subject = "Counting each burst once, your most used focal length is"
        case .favorites: subject = "Your favorites are most often at"
        }
        return subject + " \(first.mm) mm" + (rest.isEmpty ? "." : ", then " + list(rest) + ".")
    }

    /// "Your favorites lean longer than your library: half are 300 mm or more."
    static func favoritesCompared(all: LAModeStats, favorites: LAModeStats) -> String? {
        guard favorites.withFocal >= 5, let favMedian = favorites.medianBucket, let allMedian = all.medianBucket else { return nil }
        if favMedian.rawValue > allMedian.rawValue {
            return "Your favorites lean longer than your library: half are \(favMedian.nominal) mm or more."
        }
        if favMedian.rawValue < allMedian.rawValue {
            return "Your favorites lean wider than your library: half are \(favMedian.nominal) mm or less."
        }
        return "Your favorites use about the same focal lengths as the rest of your photos."
    }

    /// "You used the OM-1 most: 42% of your photos."
    static func camerasHeadline(_ stats: LAModeStats, mode: LAStatsMode) -> String {
        guard let top = stats.cameras.first(where: { !$0.isUnknown }) else { return "No camera names to show yet." }
        switch mode {
        case .all: return "You used the \(top.name) most: \(percent(top.share)) of your photos."
        case .burstsOnce: return "Counting each burst once, you used the \(top.name) most: \(percent(top.share))."
        case .favorites: return "Most of your favorites come from the \(top.name): \(percent(top.share))."
        }
    }

    /// "Your most used lens is the FE 100-400mm F4.5-5.6 GM OSS: 31% of your photos."
    static func lensesHeadline(_ stats: LAModeStats, mode: LAStatsMode) -> String {
        guard let top = stats.lenses.first(where: { !$0.isUnknown }) else {
            return stats.lenses.isEmpty ? "No lens names to show yet." : "None of these photos name their lens."
        }
        switch mode {
        case .all: return "Your most used lens is the \(top.name): \(percent(top.share)) of your photos."
        case .burstsOnce: return "Counting each burst once, your most used lens is the \(top.name): \(percent(top.share))."
        case .favorites: return "Most of your favorites were taken with the \(top.name): \(percent(top.share))."
        }
    }

    /// "You took the most photos in 2024: 12,340."
    static func yearsHeadline(_ years: [LAYearLine]) -> String? {
        guard let top = years.filter({ $0.year > 0 }).max(by: { $0.photos < $1.photos }), top.photos > 0 else { return nil }
        return "You took the most photos in \(top.year): \(grouped(top.photos))."
    }

    /// "18% of your photos are in bursts (2,140 bursts)."
    static func burstsHeadline(_ stats: LAStats) -> String? {
        guard stats.photos > 0 else { return nil }
        guard stats.bursts > 0 else { return "None of your photos are in bursts." }
        let share = Double(stats.inBursts) / Double(stats.photos)
        let noun = stats.bursts == 1 ? "burst" : "bursts"
        return "\(percent(share)) of your photos are in bursts (\(grouped(stats.bursts)) \(noun))."
    }

    /// "You take the most photos between 4 and 6 pm."
    static func hoursHeadline(_ hours: [Int]) -> String? {
        guard hours.count == 24, hours.reduce(0, +) > 0 else { return nil }
        var best = 0
        var bestCount = -1
        for start in 0..<24 {
            let count = hours[start] + hours[(start + 1) % 24]
            if count > bestCount {
                bestCount = count
                best = start
            }
        }
        return "You take the most photos between \(hourText(best)) and \(hourText((best + 2) % 24))."
    }

    static func hourText(_ hour: Int) -> String {
        switch hour {
        case 0: return "midnight"
        case 12: return "noon"
        case 1..<12: return "\(hour) am"
        default: return "\(hour - 12) pm"
        }
    }

    /// "Your keepers come from the OM-1: 6% of its photos are favorites, against 2% overall."
    static func keepersHeadline(_ stats: LAStats, minimumPhotos: Int = 50) -> String? {
        guard stats.withDetails > 0 else { return nil }
        let overall = Double(stats.modes[.favorites]?.photos ?? 0) / Double(max(1, stats.withDetails))
        let candidates = stats.favoriteRateByCamera.filter { $0.photos >= minimumPhotos && $0.favorites > 0 }
        guard let best = candidates.max(by: { $0.rate < $1.rate }), candidates.count >= 2 || best.rate > overall else { return nil }
        return "Your keepers come from the \(best.name): \(percent(best.rate)) of its photos are favorites, against \(percent(overall)) overall."
    }

    /// "Photos at 300 mm become favorites most often: 5%."
    static func focalKeepersHeadline(_ stats: LAStats, minimumPhotos: Int = 50) -> String? {
        let candidates = stats.favoriteRateByFocal.filter { $0.photos >= minimumPhotos && $0.favorites > 0 }
        guard candidates.count >= 2, let best = candidates.max(by: { $0.rate < $1.rate }) else { return nil }
        return "Photos at \(best.name) become favorites most often: \(percent(best.rate))."
    }

    static func apertureHeadline(_ stats: LAStats) -> String? {
        guard let top = stats.apertures.first else { return nil }
        return "Your most used aperture is \(top.name)."
    }

    static func isoHeadline(_ stats: LAStats) -> String? {
        guard let top = stats.isoRanges.first else { return nil }
        return "Most of your photos are at \(top.name): \(percent(top.share))."
    }

    /// "Based on 9,120 photos with camera details. 1,400 are only in iCloud, so their details are not counted."
    static func basis(_ stats: LAStats) -> String {
        var text = "Based on \(grouped(stats.withDetails)) photos with camera details."
        if stats.notOnDevice > 0 {
            let verb = stats.notOnDevice == 1 ? "is" : "are"
            text += " \(grouped(stats.notOnDevice)) \(verb) only in iCloud, so their details are not counted."
        }
        if stats.noDetails > 0 {
            text += " \(grouped(stats.noDetails)) have no camera details."
        }
        return text
    }
}
