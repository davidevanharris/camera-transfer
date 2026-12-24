import Foundation

// Your shooting profile: per camera, counts and histograms of how photos were taken, plus what Cull found
// in them. Only aggregates are kept (and at most a few example photo references per finding, so a tip
// can show its examples). Pure: `LearnProfileBuilder` turns shots into a profile; tests feed it synthetic
// shots.

/// Fixed histogram bins. Each bin holds the values above the previous edge up to its own edge.
enum LearnBins {
    /// Exposure time upper edges in seconds.
    static let shutter: [Double] = [1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250, 1.0 / 125, 1.0 / 60, 1.0 / 30, 1.0 / 8, 0.5, .infinity]
    static let shutterLabels = ["1/4000 or faster", "to 1/2000", "to 1/1000", "to 1/500", "to 1/250", "to 1/125", "to 1/60",
                                "to 1/30", "to 1/8", "to 1/2", "1/2 s or longer"]
    static let iso: [Double] = [200, 400, 800, 1600, 3200, 6400, 12800, .infinity]
    static let isoLabels = ["200 or lower", "to 400", "to 800", "to 1600", "to 3200", "to 6400", "to 12800", "Higher"]
    static let aperture: [Double] = [1.9, 2.8, 4, 5.6, 8, 11, 16, 22, .infinity]
    static let apertureLabels = ["f/1.8 or wider", "f/2–2.8", "f/3.2–4", "f/4.5–5.6", "f/6.3–8", "f/9–11", "f/13–16", "f/18–22", "f/25 or more"]
    /// 35 mm equivalent focal length.
    static let focal: [Double] = [23.5, 35.5, 50.5, 85.5, 135.5, 299.5, 599.5, .infinity]
    static let focalLabels = ["Under 24 mm", "24–35 mm", "36–50 mm", "51–85 mm", "86–135 mm", "136–299 mm", "300–599 mm", "600 mm or longer"]
    static let burst: [Double] = [3, 9, 19, 49, .infinity]
    static let burstLabels = ["2–3 frames", "4–9", "10–19", "20–49", "50 or more"]

    /// The bin of `value` (a small tolerance so 1/250 written as 0.004 lands in "to 1/250").
    static func index(_ value: Double, edges: [Double]) -> Int {
        for (index, edge) in edges.enumerated() where value <= edge * 1.02 { return index }
        return edges.count - 1
    }
}

/// Every count a camera profile keeps. Stored by name, so adding one never breaks a saved profile.
enum LearnCount: String, CaseIterable, Sendable {
    // How many photos had each detail written.
    case withExposure, withISO, withAperture, withFocal, withProgram, withMetering, withBias, withFlash, withWhiteBalance
    case withMaxAperture, withHour
    // Shutter speed against focal length (long lens: 300 mm equivalent or longer).
    case longLens, longLensSlow, longLensAnalyzed, longLensBlurred
    case longLensSlowAnalyzed, longLensSlowBlurred, longLensFastAnalyzed, longLensFastBlurred
    /// Slower than 1 / (35 mm equivalent focal length).
    case belowReciprocal, belowReciprocalAnalyzed, belowReciprocalBlurred
    // ISO.
    case dimSlow, dimBaseISO, iso3200, iso6400, highISOSlowLens, veryFastHighISO
    // Shutter range.
    case atMechanicalMax, electronicRange, longExposures
    // Aperture.
    case wideOpen, fastLens, fastLensWideOpen, dimFastLensStoppedDown, diffraction
    // Exposure, light and other settings.
    case biasUsed, biasNegative, biasPositive, flashFired, whiteBalanceManual, bracketed, digitalZoomed
    case midday, goldenHours, artificialLightJPEG
    // Files.
    case raw, rawPlusJPEG, jpegOnly
    // What Cull found.
    case analyzed, blurred, missedFocus, subjectFound, tiny, tinyMissedFocus, tinyLongLens, edgeTouch
    case clipped, clippedNoBias, clippedWithNegativeBias
    case peopleFrames, eyesClosed, peopleSlow, peopleSlowAnalyzed, peopleSlowBlurred, peopleFlash, peopleInBursts
    case animalFrames, animalBlurred, animalMissedFocus, animalTiny, animalInBursts, animalAperturePriority
    case animalShutterKnown
    // Bursts and keepers.
    case bursts, burstFrames, longBursts, longBurstFrames, longBurstDecided, longBurstKept
    case decided, kept
}

/// Example photos kept per finding (at most `LearnCameraProfile.examplesPerBucket` each).
enum LearnExampleBucket: String, CaseIterable, Sendable {
    case longLensSlowBlurred, belowReciprocalBlurred, animalBlurred, missedFocus, tinyMissedFocus, tiny, edgeTouch
    case clippedNoBias, clipped, eyesClosed, peopleSlowBlurred, diffraction, dimBaseISO, highISO, midday, fastSharp
}

/// One camera's aggregates.
struct LearnCameraProfile: Codable, Equatable, Sendable, Identifiable {
    var camera: LearnCamera
    var photos = 0
    var videos = 0
    /// Photos of this camera read from files kept in this app (videos are only counted there).
    var photosInApp = 0
    var shutter = Array(repeating: 0, count: LearnBins.shutter.count)
    var aperture = Array(repeating: 0, count: LearnBins.aperture.count)
    var iso = Array(repeating: 0, count: LearnBins.iso.count)
    var focal = Array(repeating: 0, count: LearnBins.focal.count)
    var hours = Array(repeating: 0, count: 24)
    var burstLengths = Array(repeating: 0, count: LearnBins.burst.count)
    var animalShutter = Array(repeating: 0, count: LearnBins.shutter.count)
    var programs: [String: Int] = [:]
    var metering: [String: Int] = [:]
    var lenses: [String: Int] = [:]
    var counts: [String: Int] = [:]
    var cropSum = 0.0
    var cropSamples = 0
    var maxFocal: Double?
    var fastestExposure: Double?
    var slowestExposure: Double?
    var maxBurst = 0
    var examples: [String: [LearnPhotoRef]] = [:]
    /// The tracked counts per capture day ("2026-12-21") and per week (its Monday), for progress over time.
    /// Optional so profiles saved before they existed still load.
    var days: [String: [String: Int]]?
    var weeks: [String: [String: Int]]?

    static let examplesPerBucket = 6
    /// Days and weeks kept.
    static let maxDays = 120
    static let maxWeeks = 104
    static let maxLenses = 12

    var id: String { camera.key }

    init(camera: LearnCamera) {
        self.camera = camera
    }

    subscript(_ count: LearnCount) -> Int {
        get { counts[count.rawValue] ?? 0 }
        set { counts[count.rawValue] = newValue }
    }

    func examples(_ bucket: LearnExampleBucket) -> [LearnPhotoRef] { examples[bucket.rawValue] ?? [] }

    mutating func addExample(_ ref: LearnPhotoRef?, to bucket: LearnExampleBucket) {
        guard let ref else { return }
        var list = examples[bucket.rawValue] ?? []
        guard list.count < Self.examplesPerBucket, !list.contains(ref) else { return }
        list.append(ref)
        examples[bucket.rawValue] = list
    }

    /// The crop factor: the average of what the photos say, else the family's typical one.
    var cropFactor: Double? {
        if cropSamples >= 3 { return cropSum / Double(cropSamples) }
        return LearnSensorSize.typicalCropFactor(camera.family)
    }

    var sensor: LearnSensorSize? { cropFactor.map(LearnSensorSize.from(cropFactor:)) }

    func programCount(_ program: LearnExposureProgram) -> Int { programs[program.rawValue] ?? 0 }
    func meteringCount(_ mode: LearnMetering) -> Int { metering[mode.rawValue] ?? 0 }

    /// The share `part / whole`, 0 when `whole` is 0.
    static func share(_ part: Int, _ whole: Int) -> Double { whole > 0 ? Double(part) / Double(whole) : 0 }

    /// The median bin of a histogram (nil when empty).
    static func medianBin(_ histogram: [Int]) -> Int? {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return nil }
        var running = 0
        for (index, count) in histogram.enumerated() {
            running += count
            if running * 2 >= total { return index }
        }
        return histogram.count - 1
    }

    /// Adds `other` (the same camera) into this profile.
    mutating func merge(_ other: LearnCameraProfile) {
        photos += other.photos
        videos += other.videos
        photosInApp += other.photosInApp
        func add(_ a: inout [Int], _ b: [Int]) {
            if a.count < b.count { a += Array(repeating: 0, count: b.count - a.count) }
            for index in b.indices { a[index] += b[index] }
        }
        add(&shutter, other.shutter)
        add(&aperture, other.aperture)
        add(&iso, other.iso)
        add(&focal, other.focal)
        add(&hours, other.hours)
        add(&burstLengths, other.burstLengths)
        add(&animalShutter, other.animalShutter)
        programs.merge(other.programs, uniquingKeysWith: +)
        metering.merge(other.metering, uniquingKeysWith: +)
        counts.merge(other.counts, uniquingKeysWith: +)
        for (lens, count) in other.lenses where lenses[lens] != nil || lenses.count < Self.maxLenses {
            lenses[lens, default: 0] += count
        }
        cropSum += other.cropSum
        cropSamples += other.cropSamples
        maxFocal = [maxFocal, other.maxFocal].compactMap { $0 }.max()
        fastestExposure = [fastestExposure, other.fastestExposure].compactMap { $0 }.min()
        slowestExposure = [slowestExposure, other.slowestExposure].compactMap { $0 }.max()
        maxBurst = max(maxBurst, other.maxBurst)
        days = LearnTimeline.merge(days, other.days, keep: Self.maxDays)
        weeks = LearnTimeline.merge(weeks, other.weeks, keep: Self.maxWeeks)
        for (bucket, refs) in other.examples {
            for ref in refs {
                if let bucket = LearnExampleBucket(rawValue: bucket) { addExample(ref, to: bucket) }
            }
        }
    }
}

/// The whole profile: one entry per camera, plus what could not be read.
struct LearnProfile: Codable, Equatable, Sendable {
    /// 2: the habit and maker-note counts (LearnHabits) were added. A profile saved with an older version
    /// still loads; LearnStore then reads the library again from the start, so those counts fill.
    static let currentVersion = 2

    var version = LearnProfile.currentVersion
    var cameras: [LearnCameraProfile] = []
    /// Photos whose details were read (all cameras).
    var photosRead = 0
    /// Photos left out: only in iCloud (this app never downloads), unreadable, or without camera details.
    var skippedInCloud = 0
    var skippedNoDetails = 0
    var updated: Date?

    /// Cameras with the most photos first.
    var sortedCameras: [LearnCameraProfile] {
        cameras.sorted { ($0.photos, $0.camera.name) > ($1.photos, $1.camera.name) }
    }

    func camera(_ key: String) -> LearnCameraProfile? { cameras.first { $0.camera.key == key } }

    mutating func merge(_ other: LearnProfile) {
        for profile in other.cameras {
            if let index = cameras.firstIndex(where: { $0.camera.key == profile.camera.key }) {
                cameras[index].merge(profile)
            } else {
                cameras.append(profile)
            }
        }
        photosRead += other.photosRead
        skippedInCloud += other.skippedInCloud
        skippedNoDetails += other.skippedNoDetails
        updated = [updated, other.updated].compactMap { $0 }.max()
    }

    func merged(with other: LearnProfile) -> LearnProfile {
        var copy = self
        copy.merge(other)
        return copy
    }
}

/// Turns shots into a profile. Bursts are found in `finish()` from the capture times of each camera's
/// shots (frames under `burstGap` apart), so the builder keeps one small record per shot until then.
struct LearnProfileBuilder {
    /// Frames closer than this in time belong to one burst.
    static let burstGap: TimeInterval = 1.0
    /// "Long lens": 300 mm equivalent or longer.
    static let longLensFocal = 300.0
    /// "Slow" for a long lens: 1/250 s or slower.
    static let longLensSlowExposure = 1.0 / 250
    /// "Fast": 1/1000 s or faster.
    static let fastExposure = 1.0 / 1000
    /// The fastest common mechanical shutter speed.
    static let mechanicalMax = 1.0 / 8000

    private var profiles: [String: LearnCameraProfile] = [:]
    private var order: [String] = []
    private var timeline: [String: [Frame]] = [:]
    private(set) var skippedInCloud = 0
    private(set) var skippedNoDetails = 0

    private struct Frame {
        var date: Date
        var decision: CullDecision
        var animal: Bool
        var people: Bool
    }

    init() {}

    private mutating func withProfile(_ camera: LearnCamera, _ change: (inout LearnCameraProfile) -> Void) {
        if profiles[camera.key] == nil {
            profiles[camera.key] = LearnCameraProfile(camera: camera)
            order.append(camera.key)
        }
        change(&profiles[camera.key]!)
    }

    mutating func addVideo(camera: LearnCamera) {
        withProfile(camera) { $0.videos += 1 }
    }

    mutating func skipInCloud() { skippedInCloud += 1 }
    mutating func skipNoDetails() { skippedNoDetails += 1 }

    mutating func add(_ shot: LearnShot, inApp: Bool = false) {
        withProfile(shot.camera) { profile in
            let before = LearnTimeline.tracked.map { profile[$0] }
            Self.count(shot, into: &profile, inApp: inApp)
            if let date = shot.date {
                var delta: [String: Int] = ["photos": 1]
                for (index, key) in LearnTimeline.tracked.enumerated() {
                    let change = profile[key] - before[index]
                    if change != 0 { delta[key.rawValue] = change }
                }
                LearnTimeline.add(delta, date: date, to: &profile)
            }
        }
        if let date = shot.date {
            timeline[shot.camera.key, default: []].append(Frame(date: date, decision: shot.decision,
                                                                animal: shot.cull?.animal ?? false,
                                                                people: (shot.cull?.faces ?? 0) > 0))
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func count(_ shot: LearnShot, into p: inout LearnCameraProfile, inApp: Bool) {
        p.photos += 1
        if inApp { p.photosInApp += 1 }
        let ref = shot.ref
        let cull = shot.cull
        let exposure = shot.exposureTime
        let focal = shot.equivalentFocal
        let iso = shot.iso
        let fNumber = shot.fNumber
        if let crop = shot.cropFactor {
            p.cropSum += crop
            p.cropSamples += 1
        }
        if let exposure {
            p[.withExposure] += 1
            p.shutter[LearnBins.index(exposure, edges: LearnBins.shutter)] += 1
            p.fastestExposure = min(p.fastestExposure ?? exposure, exposure)
            p.slowestExposure = max(p.slowestExposure ?? exposure, exposure)
            if exposure < mechanicalMax * 0.95 { p[.electronicRange] += 1 }
            if abs(exposure - mechanicalMax) <= mechanicalMax * 0.05 { p[.atMechanicalMax] += 1 }
            if exposure >= 1 { p[.longExposures] += 1 }
        }
        if let iso {
            p[.withISO] += 1
            p.iso[LearnBins.index(Double(iso), edges: LearnBins.iso)] += 1
            if iso >= 3200 { p[.iso3200] += 1 }
            if iso >= 6400 {
                p[.iso6400] += 1
                p.addExample(ref, to: .highISO)
                if let fNumber, fNumber >= 5.6 { p[.highISOSlowLens] += 1 }
            }
            if let exposure, exposure <= 1.0 / 4000 * 1.02, iso >= 3200 { p[.veryFastHighISO] += 1 }
        }
        if let fNumber {
            p[.withAperture] += 1
            p.aperture[LearnBins.index(fNumber, edges: LearnBins.aperture)] += 1
            let crop = shot.cropFactor ?? LearnSensorSize.typicalCropFactor(shot.camera.family)
            if let crop, fNumber >= LearnSensorSize.from(cropFactor: crop).diffractionFNumber * 0.98 {
                p[.diffraction] += 1
                p.addExample(ref, to: .diffraction)
            }
        }
        if let maxAperture = shot.maxAperture, let fNumber {
            p[.withMaxAperture] += 1
            let open = fNumber <= maxAperture * 1.06
            if open { p[.wideOpen] += 1 }
            if maxAperture <= 2.85 {
                p[.fastLens] += 1
                if open { p[.fastLensWideOpen] += 1 }
                if !open, let exposure, exposure >= 1.0 / 60 * 0.98, let iso, iso >= 3200 { p[.dimFastLensStoppedDown] += 1 }
            }
        }
        if let focal {
            p[.withFocal] += 1
            p.focal[LearnBins.index(focal, edges: LearnBins.focal)] += 1
            p.maxFocal = max(p.maxFocal ?? focal, focal)
        }
        if shot.program != .unknown {
            p[.withProgram] += 1
        }
        p.programs[shot.program.rawValue, default: 0] += 1
        if shot.metering != .unknown { p[.withMetering] += 1 }
        p.metering[shot.metering.rawValue, default: 0] += 1
        if let lens = shot.lens, p.lenses[lens] != nil || p.lenses.count < LearnCameraProfile.maxLenses {
            p.lenses[lens, default: 0] += 1
        }
        let biasUsed = abs(shot.exposureBias ?? 0) >= 0.3
        if let bias = shot.exposureBias {
            p[.withBias] += 1
            if biasUsed { p[.biasUsed] += 1 }
            if bias <= -0.3 { p[.biasNegative] += 1 }
            if bias >= 0.3 { p[.biasPositive] += 1 }
        }
        if let flash = shot.flashFired {
            p[.withFlash] += 1
            if flash { p[.flashFired] += 1 }
        }
        if let manual = shot.whiteBalanceManual {
            p[.withWhiteBalance] += 1
            if manual { p[.whiteBalanceManual] += 1 }
        }
        if shot.bracketed { p[.bracketed] += 1 }
        if let zoom = shot.digitalZoom, zoom > 1.05 { p[.digitalZoomed] += 1 }
        if let hour = shot.localHour {
            p[.withHour] += 1
            p.hours[hour] += 1
            if (11...14).contains(hour) {
                p[.midday] += 1
                p.addExample(ref, to: .midday)
            }
            if (5...8).contains(hour) || (17...20).contains(hour) { p[.goldenHours] += 1 }
            if (hour >= 19 || hour < 6), let iso, iso >= 1600, !shot.format.hasRAW, shot.flashFired != true {
                p[.artificialLightJPEG] += 1
            }
        }
        switch shot.format {
        case .raw: p[.raw] += 1
        case .rawPlusJPEG:
            p[.raw] += 1
            p[.rawPlusJPEG] += 1
        case .jpeg, .heif: p[.jpegOnly] += 1
        case .unknown: break
        }
        // Shutter speed against focal length.
        let isLong = (focal ?? 0) >= longLensFocal
        let isSlowLong = isLong && (exposure.map { $0 >= longLensSlowExposure * 0.98 } ?? false)
        let isFast = exposure.map { $0 <= fastExposure * 1.02 } ?? false
        let belowReciprocal: Bool = {
            guard let exposure, let focal, focal > 0 else { return false }
            return exposure > 1.0 / focal * 1.05
        }()
        if isLong { p[.longLens] += 1 }
        if isSlowLong { p[.longLensSlow] += 1 }
        if belowReciprocal { p[.belowReciprocal] += 1 }
        if exposure.map({ $0 >= 1.0 / 30 * 0.98 }) ?? false {
            p[.dimSlow] += 1
            if let iso, iso <= 200 {
                p[.dimBaseISO] += 1
                p.addExample(ref, to: .dimBaseISO)
            }
        }
        if shot.decision != .undecided {
            p[.decided] += 1
            if shot.decision == .keep { p[.kept] += 1 }
        }
        guard let cull else { return }
        p[.analyzed] += 1
        if cull.blurred { p[.blurred] += 1 }
        if cull.missedFocus {
            p[.missedFocus] += 1
            p.addExample(ref, to: .missedFocus)
        }
        if cull.subjectFound { p[.subjectFound] += 1 }
        if cull.tinySubject {
            p[.tiny] += 1
            p.addExample(ref, to: .tiny)
            if cull.missedFocus {
                p[.tinyMissedFocus] += 1
                p.addExample(ref, to: .tinyMissedFocus)
            }
            if isLong { p[.tinyLongLens] += 1 }
        }
        if cull.subjectTouchesEdge {
            p[.edgeTouch] += 1
            p.addExample(ref, to: .edgeTouch)
        }
        if cull.clippedHighlights {
            p[.clipped] += 1
            p.addExample(ref, to: .clipped)
            if !biasUsed {
                p[.clippedNoBias] += 1
                p.addExample(ref, to: .clippedNoBias)
            }
            if (shot.exposureBias ?? 0) <= -0.3 { p[.clippedWithNegativeBias] += 1 }
        }
        if isLong {
            p[.longLensAnalyzed] += 1
            if cull.blurred { p[.longLensBlurred] += 1 }
            if isSlowLong {
                p[.longLensSlowAnalyzed] += 1
                if cull.blurred {
                    p[.longLensSlowBlurred] += 1
                    p.addExample(ref, to: .longLensSlowBlurred)
                }
            }
            if isFast {
                p[.longLensFastAnalyzed] += 1
                if cull.blurred {
                    p[.longLensFastBlurred] += 1
                } else if !cull.missedFocus {
                    p.addExample(ref, to: .fastSharp)
                }
            }
        }
        if belowReciprocal {
            p[.belowReciprocalAnalyzed] += 1
            if cull.blurred {
                p[.belowReciprocalBlurred] += 1
                p.addExample(ref, to: .belowReciprocalBlurred)
            }
        }
        if cull.faces > 0 {
            p[.peopleFrames] += 1
            if cull.eyesClosed {
                p[.eyesClosed] += 1
                p.addExample(ref, to: .eyesClosed)
            }
            if shot.flashFired == true { p[.peopleFlash] += 1 }
            if let exposure, exposure >= 1.0 / 60 * 0.98, shot.flashFired != true {
                p[.peopleSlow] += 1
                p[.peopleSlowAnalyzed] += 1
                if cull.blurred {
                    p[.peopleSlowBlurred] += 1
                    p.addExample(ref, to: .peopleSlowBlurred)
                }
            }
        }
        if cull.animal {
            p[.animalFrames] += 1
            if cull.blurred {
                p[.animalBlurred] += 1
                p.addExample(ref, to: .animalBlurred)
            }
            if cull.missedFocus { p[.animalMissedFocus] += 1 }
            if cull.tinySubject { p[.animalTiny] += 1 }
            if shot.program == .aperturePriority { p[.animalAperturePriority] += 1 }
            if let exposure {
                p[.animalShutterKnown] += 1
                p.animalShutter[LearnBins.index(exposure, edges: LearnBins.shutter)] += 1
            }
        }
    }

    /// The profile, with bursts counted.
    mutating func finish(updated: Date? = Date()) -> LearnProfile {
        for (key, frames) in timeline {
            let sorted = frames.sorted { $0.date < $1.date }
            var runs: [[Frame]] = []
            var current: [Frame] = []
            for frame in sorted {
                if let last = current.last, frame.date.timeIntervalSince(last.date) > Self.burstGap {
                    runs.append(current)
                    current = []
                }
                current.append(frame)
            }
            if !current.isEmpty { runs.append(current) }
            guard var profile = profiles[key] else { continue }
            for run in runs where run.count >= 2 {
                profile[.bursts] += 1
                profile[.burstFrames] += run.count
                profile.burstLengths[LearnBins.index(Double(run.count), edges: LearnBins.burst)] += 1
                profile.maxBurst = max(profile.maxBurst, run.count)
                profile[.animalInBursts] += run.filter(\.animal).count
                profile[.peopleInBursts] += run.filter(\.people).count
                if run.count >= 20 {
                    profile[.longBursts] += 1
                    profile[.longBurstFrames] += run.count
                    profile[.longBurstDecided] += run.filter { $0.decision != .undecided }.count
                    profile[.longBurstKept] += run.filter { $0.decision == .keep }.count
                }
            }
            profiles[key] = profile
        }
        timeline = [:]
        var profile = LearnProfile()
        profile.cameras = order.compactMap { profiles[$0] }
        profile.photosRead = profile.cameras.reduce(0) { $0 + $1.photos }
        profile.skippedInCloud = skippedInCloud
        profile.skippedNoDetails = skippedNoDetails
        profile.updated = updated
        return profile
    }
}

/// Counts by capture day and week, for progress and trends. Pure.
enum LearnTimeline {
    /// The counts kept per day and week (the metrics the coach compares).
    static let tracked: [LearnCount] = [.analyzed, .blurred, .missedFocus, .clipped, .subjectFound, .tiny, .withHour, .midday,
                                        .peopleFrames, .eyesClosed, .animalFrames, .animalBlurred, .longLensAnalyzed,
                                        .longLensBlurred, .withBias, .biasUsed]

    /// Capture times are the camera's clock written as if it were UTC (see `CullMetadataReader`): read them so.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    static func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The Monday of the week, as a day key.
    static func weekKey(_ date: Date) -> String {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        return dayKey(start)
    }

    static func date(ofKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func add(_ delta: [String: Int], date: Date, to profile: inout LearnCameraProfile) {
        var days = profile.days ?? [:]
        days[dayKey(date), default: [:]].merge(delta, uniquingKeysWith: +)
        profile.days = prune(days, keep: LearnCameraProfile.maxDays)
        var weeks = profile.weeks ?? [:]
        weeks[weekKey(date), default: [:]].merge(delta, uniquingKeysWith: +)
        profile.weeks = prune(weeks, keep: LearnCameraProfile.maxWeeks)
    }

    static func merge(_ a: [String: [String: Int]]?, _ b: [String: [String: Int]]?, keep: Int) -> [String: [String: Int]]? {
        guard a != nil || b != nil else { return nil }
        var result = a ?? [:]
        for (key, counts) in b ?? [:] { result[key, default: [:]].merge(counts, uniquingKeysWith: +) }
        return prune(result, keep: keep)
    }

    /// The newest `keep` buckets (keys sort by date).
    static func prune(_ buckets: [String: [String: Int]], keep: Int) -> [String: [String: Int]] {
        guard buckets.count > keep else { return buckets }
        let kept = buckets.keys.sorted().suffix(keep)
        return buckets.filter { kept.contains($0.key) }
    }

    /// Sums the buckets whose key passes `include`, over every camera (or one).
    static func sum(_ profile: LearnProfile, weeks: Bool = false, camera: String? = nil,
                    include: (String) -> Bool) -> [String: Int] {
        var total: [String: Int] = [:]
        for entry in profile.cameras where camera == nil || entry.camera.key == camera {
            for (key, counts) in (weeks ? entry.weeks : entry.days) ?? [:] where include(key) {
                total.merge(counts, uniquingKeysWith: +)
            }
        }
        return total
    }
}

// MARK: - Skill levels (from the quiz)

/// How well you know one skill: a level on a 0 to 4 scale (about the question difficulty you get right
/// half the time), and how many answers it rests on.
struct LearnSkillLevel: Codable, Equatable, Sendable {
    static let maxRating = 4.0

    var rating: Double
    var answered = 0
    var correct = 0

    /// 0 with no answers, rising towards 1 as answers add up (0.5 at four answers).
    var confidence: Double { Double(answered) / Double(answered + 4) }

    /// Enough answers to word advice by it.
    var isMeasured: Bool { answered >= 2 }

    var band: LearnSkillBand {
        if rating < 1.4 { return .basic }
        if rating < 2.3 { return .intermediate }
        return .advanced
    }
}

enum LearnSkillBand: String, Codable, Sendable {
    case basic, intermediate, advanced
}

/// One question's history, for spaced repetition.
struct LearnQuestionRecord: Codable, Equatable, Sendable {
    var asked = 0
    var correct = 0
    var lastAsked: Date
    var lastCorrect: Bool
    /// Review step after a miss: 0 just missed, 1 and 2 right once and twice since.
    var box = 0
    /// When a missed question comes back (nil once it has been right enough times).
    var due: Date?
}

/// Per-skill levels and the question history. Kept inside the "About You" answers (same file, same store).
struct LearnSkillProfile: Codable, Equatable, Sendable {
    static let currentVersion = 1
    /// Days before a missed question comes back, by review step; right at the last step, it is retired.
    static let reviewDays: [Double] = [2, 5, 12]

    var version = LearnSkillProfile.currentVersion
    /// The starting level of every skill not yet answered (from the stated experience).
    var prior = 1.5
    var skills: [String: LearnSkillLevel] = [:]
    var history: [String: LearnQuestionRecord] = [:]
    /// Questions asked in this round of the bank (cleared when the round is over).
    var seen: Set<String> = []
    var rounds = 0
    /// Days a practice was finished ("2026-12-24").
    var practiceDays: [String] = []

    func level(_ skill: LearnQuizSkill) -> LearnSkillLevel {
        skills[skill.rawValue] ?? LearnSkillLevel(rating: prior)
    }

    /// Measured skills, weakest first.
    var weakest: [LearnQuizSkill] {
        LearnQuizSkill.allCases.filter { level($0).isMeasured }
            .sorted { (level($0).rating, $0.rawValue) < (level($1).rating, $1.rawValue) }
    }

    static func prior(for level: LearnLevel?) -> Double {
        switch level {
        case .new: return 0.8
        case .improving: return 1.4
        case .confident: return 2.0
        case .advanced: return 2.6
        case nil: return 1.5
        }
    }

    mutating func setPrior(from level: LearnLevel?) {
        let value = Self.prior(for: level)
        // Skills not yet answered move with the stated level; answered ones keep what the answers say.
        for (key, skill) in skills where skill.answered == 0 { skills[key]?.rating = value }
        prior = value
    }

    func isDue(_ id: String, at date: Date) -> Bool {
        guard let due = history[id]?.due else { return false }
        return due <= date
    }

    /// Counts an answer: moves the skill's level (an Elo-style step that shrinks as answers add up) and
    /// schedules a missed question to come back.
    mutating func record(_ question: LearnBankQuestion, correct: Bool, at date: Date) {
        var level = self.level(question.skill)
        let expected = 1 / (1 + exp(-(level.rating - Double(question.difficulty)) * 1.5))
        let step = max(0.2, 0.9 / (1 + Double(level.answered) * 0.25))
        level.rating = min(LearnSkillLevel.maxRating, max(0, level.rating + step * ((correct ? 1 : 0) - expected)))
        level.answered += 1
        if correct { level.correct += 1 }
        skills[question.skill.rawValue] = level

        var record = history[question.id] ?? LearnQuestionRecord(lastAsked: date, lastCorrect: correct)
        let wasInReview = record.due != nil
        record.asked += 1
        if correct { record.correct += 1 }
        record.lastAsked = date
        record.lastCorrect = correct
        if !correct {
            record.box = 0
            record.due = date.addingTimeInterval(Self.reviewDays[0] * 86_400)
        } else if wasInReview {
            record.box += 1
            record.due = record.box < Self.reviewDays.count
                ? date.addingTimeInterval(Self.reviewDays[record.box] * 86_400) : nil
        }
        history[question.id] = record
        seen.insert(question.id)
    }

    /// After a practice: starts a new round of the bank once every question you may be asked was seen.
    mutating func finishPractice(eligible: Set<String>, at date: Date) {
        if !eligible.isEmpty, eligible.isSubset(of: seen) {
            seen = []
            rounds += 1
        }
        let day = Self.dayKey(date)
        if practiceDays.last != day { practiceDays.append(day) }
        if practiceDays.count > 400 { practiceDays.removeFirst(practiceDays.count - 400) }
    }

    func practised(on date: Date) -> Bool { practiceDays.last == Self.dayKey(date) }

    /// Your own calendar day ("2026-12-24").
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// From answers saved before skill levels existed: the stated experience as the starting level, and the
    /// old knowledge checks (their ids are in the bank) counted as answers on the day the quiz was done, so
    /// a missed one comes back in practice.
    static func migrated(from answers: LearnAnswers, bank: LearnQuizBank = .shared) -> LearnSkillProfile {
        var profile = LearnSkillProfile()
        profile.prior = prior(for: answers.statedLevel)
        guard answers.hasAnswers else { return profile }
        let date = answers.completed ?? Date(timeIntervalSince1970: 0)
        for id in answers.values.keys.sorted() {
            guard let question = bank.question(id), let chosen = answers.first(id) else { continue }
            profile.record(question, correct: question.isCorrect(chosen), at: date)
        }
        return profile
    }
}
