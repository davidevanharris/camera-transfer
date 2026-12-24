import Foundation

// Learn: the extra counts the newer tips need (shooting habits, maker-note settings, depth of field), and
// a "recent" view of a camera's profile so a tip can speak about your latest photos and retire once the
// pattern is gone. The counts are kept in the camera profile's own `counts` (stored by name, prefixed
// "h.") and, per capture day, in its `days`, next to the counts the profile keeps itself. Pure: tests feed
// it synthetic shots.

/// The counts the habit counter keeps, stored as "h.<name>".
enum LearnHabit: String, CaseIterable, Sendable {
    case photos
    // Animal shutter speed against focal length.
    case animalTimed, animalSlowForFocal, animalSlowForFocalBlurred, animalFastForFocal, animalFastForFocalBlurred
    case animalSlowLowISO
    case longLensWithISO, longLensSlowLowISO
    // Stabilisation (maker notes).
    case stabilisationSlowRead, stabilisationSlowOff
    // People at middle shutter speeds.
    case peopleMid, peopleMidBlurred
    // Bursts (counted when the bursts are known).
    case animalBurstTimed, animalBurstSlow, groupFrames, groupInBurst, afBurstAnimalRead, afBurstAnimalSingle
    // Exposure compensation.
    case biasPositiveAnalyzed, biasPositiveClipped, noisyWithBias, noisyNegativeBias, biasBoth
    // ISO for the sensor (full-frame equivalent ISO: ISO × crop²).
    case withFullFrameISO, noisy, sensorHighISO, sensorHighSlowLens, veryFastNoisy
    // Depth of field.
    case groups, groupsThin, groupsThinMissed, wideShots, wideDeep, portraits, portraitsDeep
    // Focus mode and detection (maker notes).
    case afAnimalRead, afAnimalSingle, afAnimalSingleMissed, afAnimalContinuous, afAnimalContinuousMissed
    case afAnimalManual, afAnimalManualMissed
    case detectAnimalRead, detectAnimalOff, detectAnimalOther, detectAnimalSet, detectAnimalNotFound
    case areaTinyRead, areaTinyWide, areaTinyWideMissed
    // Drive and computational modes (maker notes).
    case driveAnimalRead, driveAnimalSingle, driveRead, proCaptureFrames, proCaptureDecided, proCaptureKept
    case bracketShots, stackRead, liveND, highRes, focusStacked, longExposureModes
    // Macro, long exposure, landscapes.
    case macroShots, macroDeep, macroStackedOrBracketed, slowShots, slowStoppedDown, landscapeLike
    // Zoom ends.
    case zoomShots, zoomLong, zoomShort
    // Light.
    case animalHour, animalMidday, animalGolden, analyzedMidday, clippedMidday, analyzedOther, clippedOther
    // Orientation, modes.
    case oriented, vertical, animalSM, animalSMBlurred
    case dimBaseAnalyzed, dimBaseBlurred
    // Shutter limits.
    case atQuarterK, fasterThanQuarterK, fastWide
    case fastShort, fastShortWide, lowLight1600

    var key: String { "h." + rawValue }
}

extension LearnCameraProfile {
    subscript(habit habit: LearnHabit) -> Int {
        get { counts[habit.key] ?? 0 }
        set { counts[habit.key] = newValue }
    }

    /// A count kept by name (exact ISO values: "h.iso=6400").
    func named(_ key: String) -> Int { counts[key] ?? 0 }

    /// Days a recent view covers, back from the newest capture day.
    static let recentDays = 90

    /// The newest capture day of this camera.
    var newestDay: Date? { (days ?? [:]).keys.max().flatMap(LearnTimeline.date(ofKey:)) }

    /// The counts of the photos taken in the `recentDays` days up to the newest one, as a profile of its
    /// own (counts only: no histograms, bursts or examples). nil when there are no day counts.
    func recent(days window: Int = LearnCameraProfile.recentDays) -> (profile: LearnCameraProfile, since: Date)? {
        guard let buckets = days, !buckets.isEmpty, let newestKey = buckets.keys.max(),
              let newest = LearnTimeline.date(ofKey: newestKey),
              let start = LearnTimeline.calendar.date(byAdding: .day, value: -(window - 1), to: newest) else { return nil }
        let startKey = LearnTimeline.dayKey(start)
        var view = LearnCameraProfile(camera: camera)
        // Only days read with the habit counter have every count (older days keep a few): leave the others
        // out, so no rule sees half its numbers.
        let included = buckets.filter { $0.key >= startKey && $0.value[LearnHabit.photos.key] != nil }
        guard let firstKey = included.keys.min(), let first = LearnTimeline.date(ofKey: firstKey) else { return nil }
        for counts in included.values {
            view.counts.merge(counts, uniquingKeysWith: +)
        }
        view.photos = view[habit: .photos]
        view.photosInApp = photosInApp
        view.videos = videos
        view.cropSum = cropSum
        view.cropSamples = cropSamples
        view.maxFocal = maxFocal
        view.lenses = lenses
        view.counts.removeValue(forKey: "photos")
        return (view, first)
    }
}

/// Lens names: zoom range and macro.
enum LearnLensName {
    /// "M.Zuiko Digital ED 100-400mm F5.0-6.3 IS" -> (100, 400). nil for a prime or an unreadable name.
    static func zoomRange(_ name: String) -> (short: Double, long: Double)? {
        let scalars = Array(name.lowercased())
        var index = 0
        while index < scalars.count {
            guard scalars[index].isNumber else { index += 1; continue }
            var first = ""
            while index < scalars.count, scalars[index].isNumber || scalars[index] == "." { first.append(scalars[index]); index += 1 }
            guard index < scalars.count, scalars[index] == "-" else { continue }
            index += 1
            var second = ""
            while index < scalars.count, scalars[index].isNumber || scalars[index] == "." { second.append(scalars[index]); index += 1 }
            var rest = index
            while rest < scalars.count, scalars[rest] == " " { rest += 1 }
            guard rest + 1 < scalars.count, scalars[rest] == "m", scalars[rest + 1] == "m",
                  let short = Double(first), let long = Double(second), short > 0, long > short * 1.15, long < 2000 else { continue }
            return (short, long)
        }
        return nil
    }

    static func isMacro(_ name: String) -> Bool { name.lowercased().contains("macro") }
}

/// Counts habits from shots, next to `LearnProfileBuilder`, and merges them into its profile.
struct LearnHabitCounter {
    /// A shot is "in a burst" with frames closer than this (the profile builder's own gap).
    static let burstGap = LearnProfileBuilder.burstGap

    private var profiles: [String: LearnCameraProfile] = [:]
    private var frames: [String: [Frame]] = [:]

    private struct Frame {
        var date: Date
        var animal: Bool
        var group: Bool
        var timed: Bool
        var slow: Bool
        var afRead: Bool
        var afSingle: Bool
    }

    init() {}

    mutating func add(_ shot: LearnShot) {
        var delta: [String: Int] = [:]
        Self.count(shot, into: &delta)
        let key = shot.camera.key
        var profile = profiles[key] ?? LearnCameraProfile(camera: shot.camera)
        profile.counts.merge(delta, uniquingKeysWith: +)
        if let date = shot.date {
            // The profile builder keeps only a few counts per day: the rest go in here, so a recent view
            // has every count (its own tracked counts are already there and are left out).
            var daily = delta.filter { !$0.key.hasPrefix("h.iso=") && !$0.key.hasPrefix("h.bias=") && !$0.key.hasPrefix("h.isoSlow=") }
            var single = LearnProfileBuilder()
            var undated = shot
            undated.date = nil
            single.add(undated)
            let tracked = Set(LearnTimeline.tracked.map(\.rawValue))
            if let counts = single.finish(updated: nil).cameras.first?.counts {
                for (name, value) in counts where value != 0 && !tracked.contains(name) { daily[name, default: 0] += value }
            }
            Self.addDay(daily, date: date, to: &profile)
            let cull = shot.cull
            let animal = cull?.animal ?? false
            let timed = shot.exposureTime != nil
            frames[key, default: []].append(Frame(date: date, animal: animal, group: (cull?.faces ?? 0) >= 2, timed: timed,
                                                  slow: (shot.exposureTime ?? 0) > LearnProfileBuilder.fastExposure * 1.05,
                                                  afRead: shot.maker?.afMode != nil, afSingle: shot.maker?.afMode == .single))
        }
        profiles[key] = profile
    }

    private static func addDay(_ delta: [String: Int], date: Date, to profile: inout LearnCameraProfile) {
        guard !delta.isEmpty else { return }
        var days = profile.days ?? [:]
        days[LearnTimeline.dayKey(date), default: [:]].merge(delta, uniquingKeysWith: +)
        profile.days = LearnTimeline.prune(days, keep: LearnCameraProfile.maxDays)
    }

    /// The shutter speed an animal at this focal length (35 mm equivalent) needs to be sharp when it moves
    /// a little: 1/1000 s at 300 mm or longer, 1/500 s from 100 mm, 1/250 s below.
    static func animalSpeed(focal: Double) -> Double {
        if focal >= LearnProfileBuilder.longLensFocal { return 1.0 / 1000 }
        if focal >= 100 { return 1.0 / 500 }
        return 1.0 / 250
    }

    /// Full-frame equivalent ISO above which noise is plain to see (ISO 25600 on full frame, 6400 on
    /// Micro Four Thirds).
    static let sensorHighISO = 25600.0
    /// Full-frame equivalent ISO above which noise starts to cost detail (ISO 12800 on full frame).
    static let noisyISO = 12800.0
    /// Full-frame equivalent ISO at or below which there is room to raise it (ISO 3200 on full frame,
    /// 800 on Micro Four Thirds).
    static let headroomISO = 3200.0

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func count(_ shot: LearnShot, into d: inout [String: Int]) {
        func add(_ habit: LearnHabit, _ condition: Bool = true) { if condition { d[habit.key, default: 0] += 1 } }
        add(.photos)
        let cull = shot.cull
        let analysed = cull != nil
        let animal = cull?.animal ?? false
        let faces = cull?.faces ?? 0
        let blurred = cull?.blurred ?? false
        let missed = cull?.missedFocus ?? false
        let exposure = shot.exposureTime
        let focal = shot.equivalentFocal
        let crop = shot.anyCropFactor
        let ffISO = shot.fullFrameEquivalentISO
        let fNumber = shot.fNumber
        let sensor = crop.map(LearnSensorSize.from(cropFactor:))
        let maker = shot.maker

        // Animals: shutter speed against what the focal length needs.
        if animal, let exposure, let focal {
            add(.animalTimed)
            let needed = animalSpeed(focal: focal)
            if exposure > needed * 1.05 {
                add(.animalSlowForFocal)
                add(.animalSlowForFocalBlurred, blurred)
                add(.animalSlowLowISO, (ffISO ?? .infinity) <= headroomISO)
            } else {
                add(.animalFastForFocal)
                add(.animalFastForFocalBlurred, blurred)
            }
        }
        let isLong = (focal ?? 0) >= LearnProfileBuilder.longLensFocal
        if isLong, let exposure, let ffISO {
            add(.longLensWithISO)
            add(.longLensSlowLowISO, exposure >= LearnProfileBuilder.longLensSlowExposure * 0.98 && ffISO <= headroomISO)
        }
        // Stabilisation off on shots slower than 1 / focal length (shorter than 1 s, so mostly hand-held).
        if let stabilisation = maker?.stabilisation, let exposure, let focal, exposure > 1.0 / focal * 1.05, exposure < 1 {
            add(.stabilisationSlowRead)
            add(.stabilisationSlowOff, !stabilisation)
        }
        if faces > 0, shot.flashFired != true, let exposure,
           exposure > 1.0 / 250 * 1.02, exposure < 1.0 / 60 * 0.98 {
            add(.peopleMid)
            add(.peopleMidBlurred, blurred)
        }
        // Exposure compensation.
        if let bias = shot.exposureBias {
            if abs(bias) >= 0.3 { d["h.bias=\(Int((bias * 3).rounded()))", default: 0] += 1 }
            if bias >= 0.3, analysed {
                add(.biasPositiveAnalyzed)
                add(.biasPositiveClipped, cull?.clippedHighlights ?? false)
            }
            if let ffISO, ffISO >= noisyISO {
                add(.noisyWithBias)
                add(.noisyNegativeBias, bias <= -0.65)
            }
        }
        // ISO for the sensor.
        if let iso = shot.iso {
            d["h.iso=\(iso)", default: 0] += 1
            if let exposure, let focal, exposure > animalSpeed(focal: focal) * 1.05 { d["h.isoSlow=\(iso)", default: 0] += 1 }
            add(.lowLight1600, iso >= 1600)
        }
        if let ffISO {
            add(.withFullFrameISO)
            add(.noisy, ffISO >= noisyISO)
            if ffISO >= sensorHighISO {
                add(.sensorHighISO)
                add(.sensorHighSlowLens, (fNumber ?? 0) >= 5.6)
            }
            add(.veryFastNoisy, (exposure ?? 1) <= 1.0 / 4000 * 1.02 && ffISO >= noisyISO)
        }
        // Depth of field (equivalent f-number: f-number × crop factor).
        if let fNumber, let crop {
            let equivalent = fNumber * crop
            if faces >= 2 {
                add(.groups)
                if equivalent <= 4.05 {
                    add(.groupsThin)
                    add(.groupsThinMissed, missed)
                }
            }
            if faces == 1, (focal ?? 0) >= 50 {
                add(.portraits)
                add(.portraitsDeep, equivalent >= 11 * 0.98)
            }
            if let focal, focal <= 35.5 {
                add(.wideShots)
                add(.wideDeep, equivalent >= 22 * 0.98)
            }
        }
        // Focus mode and detection.
        if animal, let af = maker?.afMode {
            add(.afAnimalRead)
            switch af {
            case .single:
                add(.afAnimalSingle)
                add(.afAnimalSingleMissed, missed)
            case .continuous:
                add(.afAnimalContinuous)
                add(.afAnimalContinuousMissed, missed)
            case .manual:
                add(.afAnimalManual)
                add(.afAnimalManualMissed, missed)
            case .automatic:
                break
            }
        }
        if animal, let detection = maker?.detection {
            add(.detectAnimalRead)
            switch detection {
            case .off: add(.detectAnimalOff)
            case .people, .vehicles: add(.detectAnimalOther)
            case .birds, .animals:
                add(.detectAnimalSet)
                add(.detectAnimalNotFound, maker?.detectionFound == false)
            }
        }
        if cull?.tinySubject == true, let wide = maker?.afAreaWide {
            add(.areaTinyRead)
            if wide {
                add(.areaTinyWide)
                add(.areaTinyWideMissed, missed)
            }
        }
        // Drive and computational modes.
        if let drive = maker?.drive {
            add(.driveRead)
            if animal {
                add(.driveAnimalRead)
                add(.driveAnimalSingle, drive == .single)
            }
            if drive == .proCapture {
                add(.proCaptureFrames)
                if shot.decision != .undecided {
                    add(.proCaptureDecided)
                    add(.proCaptureKept, shot.decision == .keep)
                }
            }
            add(.bracketShots, drive == .bracketing || drive == .focusBracketing)
        }
        if let maker, maker.stackedRead {
            add(.stackRead)
            switch maker.stacked {
            case .liveND?, .liveGND?: add(.liveND)
            case .highResTripod?, .highResHandheld?: add(.highRes)
            case .focusStacked?: add(.focusStacked)
            case .liveComposite?, .liveTime?: add(.longExposureModes)
            default: break
            }
        }
        if maker?.drive == .highRes { add(.highRes) }
        let diffraction = sensor?.diffractionFNumber
        if let lens = shot.lens, LearnLensName.isMacro(lens) {
            add(.macroShots)
            if let fNumber, let diffraction { add(.macroDeep, fNumber >= diffraction * 0.98) }
            add(.macroStackedOrBracketed, maker?.stacked == .focusStacked || maker?.drive == .focusBracketing)
        }
        if let exposure, exposure >= 1.0 / 8 * 0.98 {
            add(.slowShots)
            if let fNumber, let diffraction { add(.slowStoppedDown, fNumber >= diffraction * 0.98) }
        }
        if let focal, focal <= 50.5, let iso = shot.iso, iso <= 400, faces == 0, !animal {
            add(.landscapeLike)
        }
        // Zoom ends.
        if let lens = shot.lens, let range = LearnLensName.zoomRange(lens), let real = shot.focalLength {
            add(.zoomShots)
            add(.zoomLong, real >= range.long * 0.97)
            add(.zoomShort, real <= range.short * 1.03)
        }
        // Light.
        if let hour = shot.localHour {
            let midday = (11...14).contains(hour)
            if animal {
                add(.animalHour)
                add(.animalMidday, midday)
                add(.animalGolden, (5...8).contains(hour) || (17...20).contains(hour))
            }
            if analysed {
                if midday {
                    add(.analyzedMidday)
                    add(.clippedMidday, cull?.clippedHighlights ?? false)
                } else {
                    add(.analyzedOther)
                    add(.clippedOther, cull?.clippedHighlights ?? false)
                }
            }
        }
        if let vertical = shot.vertical {
            add(.oriented)
            add(.vertical, vertical)
        }
        if animal, shot.program == .shutterPriority || shot.program == .manual {
            add(.animalSM)
            add(.animalSMBlurred, blurred)
        }
        if let exposure, exposure >= 1.0 / 30 * 0.98, let iso = shot.iso, iso <= 200, analysed {
            add(.dimBaseAnalyzed)
            add(.dimBaseBlurred, blurred)
        }
        if let exposure {
            add(.atQuarterK, abs(exposure - 1.0 / 4000) <= 1.0 / 4000 * 0.05)
            add(.fasterThanQuarterK, exposure < 1.0 / 4000 * 0.95)
            if let fNumber { add(.fastWide, exposure <= 1.0 / 2000 * 1.02 && fNumber <= 4.05) }
        }
        if let max = shot.maxAperture, max <= 2.85, let fNumber, let focal, focal < 135 {
            add(.fastShort)
            add(.fastShortWide, fNumber <= max * 1.06)
        }
        if let bias = shot.exposureBias, abs(bias) >= 0.3 {
            d[bias > 0 ? "h.biasPlus" : "h.biasMinus", default: 0] += 1
        }
    }

    /// The habit counts per camera, with bursts counted; merge them into the builder's profile.
    mutating func finish() -> [String: LearnCameraProfile] {
        for (key, list) in frames {
            guard var profile = profiles[key] else { continue }
            let sorted = list.sorted { $0.date < $1.date }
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
            for run in runs {
                let inBurst = run.count >= 2
                for frame in run {
                    var delta: [String: Int] = [:]
                    func add(_ habit: LearnHabit, _ condition: Bool = true) { if condition { delta[habit.key, default: 0] += 1 } }
                    if frame.group {
                        add(.groupFrames)
                        add(.groupInBurst, inBurst)
                    }
                    if inBurst, frame.animal {
                        if frame.timed {
                            add(.animalBurstTimed)
                            add(.animalBurstSlow, frame.slow)
                        }
                        if frame.afRead {
                            add(.afBurstAnimalRead)
                            add(.afBurstAnimalSingle, frame.afSingle)
                        }
                    }
                    guard !delta.isEmpty else { continue }
                    profile.counts.merge(delta, uniquingKeysWith: +)
                    Self.addDay(delta, date: frame.date, to: &profile)
                }
            }
            profiles[key] = profile
        }
        frames = [:]
        return profiles
    }

    /// Adds habit counts into a finished profile (same cameras by key; cameras only here are added).
    static func merge(_ habits: [String: LearnCameraProfile], into profile: inout LearnProfile) {
        for (key, extra) in habits {
            guard let index = profile.cameras.firstIndex(where: { $0.camera.key == key }) else { continue }
            profile.cameras[index].counts.merge(extra.counts, uniquingKeysWith: +)
            profile.cameras[index].days = LearnTimeline.merge(profile.cameras[index].days, extra.days, keep: LearnCameraProfile.maxDays)
        }
    }
}
