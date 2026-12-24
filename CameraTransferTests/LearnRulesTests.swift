import XCTest
@testable import CameraTransfer

// Learn's tips engine: every rule fires on a synthetic profile that shows its pattern, stays quiet on one
// that does not, and stays quiet below its minimum number of photos. Then ordering and dismissal.
// All data is synthetic.

let learnOM = LearnCamera(key: "TEST MAKER|TEST-M43", name: "Test M43 body", family: .omSystem)
let learnGR = LearnCamera(key: "TEST RICOH|TEST GR", name: "Test GR compact", family: .ricohGR)
let learnPhone = LearnCamera(key: "APPLE|TEST PHONE", name: "Test phone", family: .iPhone)
/// Cameras with a bundled guide (model-specific rules and setups).
let learnOM3 = LearnCamera(key: "OM DIGITAL SOLUTIONS|OM-3", name: "Test OM-3", family: .omSystem)
let learnA7CR = LearnCamera(key: "SONY|ILCE-7CR", name: "Test A7CR", family: .sony)
let learnOsmo = LearnCamera(key: "DJI|OSMO ACTION 6", name: "Test Osmo", family: .dji)
let learnGRIV = LearnCamera(key: "RICOH IMAGING COMPANY, LTD.|RICOH GR IV", name: "Test GR IV", family: .ricohGR)

/// A profile of `count` synthetic shots, each configured by `configure(index, &shot)`.
func learnProfile(_ count: Int, camera: LearnCamera = learnOM, inApp: Bool = false, videos: Int = 0,
                  _ configure: (Int, inout LearnShot) -> Void) -> LearnCameraProfile {
    var builder = LearnProfileBuilder()
    var habits = LearnHabitCounter()
    for index in 0..<count {
        var shot = LearnShot(ref: .file("Test/\(index).JPG"), camera: camera)
        configure(index, &shot)
        builder.add(shot, inApp: inApp)
        habits.add(shot)
    }
    for _ in 0..<videos { builder.addVideo(camera: camera) }
    var profile = builder.finish(updated: nil)
    LearnHabitCounter.merge(habits.finish(), into: &profile)
    return profile.camera(camera.key) ?? LearnCameraProfile(camera: camera)
}

/// Sets maker-note settings on a shot.
func maker(_ shot: inout LearnShot, _ change: (inout LearnMakerSettings) -> Void) {
    var settings = shot.maker ?? LearnMakerSettings()
    change(&settings)
    shot.maker = settings
}

/// Shots 10 s apart (never a burst).
func spacedDate(_ index: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + Double(index) * 10) }

func analysed(_ shot: inout LearnShot, _ change: (inout LearnCullSignals) -> Void = { _ in }) {
    var cull = shot.cull ?? LearnCullSignals()
    change(&cull)
    shot.cull = cull
}

/// Frames 0.1 s apart in runs of `length`, 10 s between runs.
func burstDate(_ index: Int, length: Int) -> Date {
    let run = index / length
    let within = index % length
    return Date(timeIntervalSince1970: 1_790_000_000 + Double(run) * 10 + Double(within) * 0.1)
}

private struct RuleFixture {
    let id: String
    var camera: LearnCamera = learnOM
    var inApp = false
    /// Count for the firing profile (default: twice the minimum plus 20).
    var count: Int?
    let fires: (Int, inout LearnShot) -> Void
    let quiet: (Int, inout LearnShot) -> Void
    var quietVideos = 0
}

private func every(_ n: Int, _ index: Int) -> Bool { index % n == 0 }

private let fixtures: [RuleFixture] = [
    // Motion
    RuleFixture(id: "motion.longLensSlow",
                fires: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 200; analysed(&s) { $0.blurred = every(2, i) } },
                quiet: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 200; analysed(&s) { $0.blurred = every(10, i) } }),
    RuleFixture(id: "motion.handheld",
                fires: { i, s in s.focalLength35 = 200; s.exposureTime = 1.0 / 60; analysed(&s) { $0.blurred = every(2, i) } },
                quiet: { i, s in s.focalLength35 = 200; s.exposureTime = 1.0 / 60; analysed(&s) { $0.blurred = every(10, i) } }),
    RuleFixture(id: "motion.animalShutter",
                fires: { i, s in s.exposureTime = 1.0 / 250; analysed(&s) { $0.animal = true; $0.blurred = i % 5 < 2 } },
                quiet: { i, s in s.exposureTime = 1.0 / 2000; analysed(&s) { $0.animal = true; $0.blurred = i % 5 < 2 } }),
    RuleFixture(id: "motion.fastStillSoft",
                fires: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 2000; analysed(&s) { $0.blurred = i % 5 < 2 } },
                quiet: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 2000; analysed(&s) { $0.blurred = every(20, i) } }),
    RuleFixture(id: "motion.overall",
                fires: { i, s in analysed(&s) { $0.blurred = i % 5 < 2 } },
                quiet: { i, s in analysed(&s) { $0.blurred = every(10, i) } }),
    RuleFixture(id: "motion.peopleIndoor",
                fires: { i, s in s.exposureTime = 1.0 / 30; s.flashFired = false; analysed(&s) { $0.faces = 1; $0.blurred = i % 5 < 2 } },
                quiet: { i, s in s.exposureTime = 1.0 / 30; s.flashFired = false; analysed(&s) { $0.faces = 1; $0.blurred = every(10, i) } }),
    RuleFixture(id: "motion.shutterPriorityAnimals",
                fires: { i, s in s.program = .aperturePriority; analysed(&s) { $0.animal = true; $0.blurred = i % 10 < 3 } },
                quiet: { i, s in s.program = .shutterPriority; analysed(&s) { $0.animal = true; $0.blurred = i % 10 < 3 } }),
    RuleFixture(id: "motion.fastWorks",
                fires: { _, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 2000; analysed(&s) },
                quiet: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 2000; analysed(&s) { $0.blurred = i % 10 < 3 } }),
    // Exposure
    RuleFixture(id: "exposure.clippedNoComp",
                fires: { i, s in s.exposureBias = 0; analysed(&s) { $0.clippedHighlights = every(5, i) } },
                quiet: { i, s in s.exposureBias = -0.7; analysed(&s) { $0.clippedHighlights = every(5, i) } }),
    RuleFixture(id: "exposure.clippedDespiteComp",
                fires: { i, s in s.exposureBias = -1; analysed(&s) { $0.clippedHighlights = i % 10 < 3 } },
                quiet: { i, s in s.exposureBias = 0; analysed(&s) { $0.clippedHighlights = i % 10 < 3 } }),
    RuleFixture(id: "exposure.patternClipped",
                fires: { i, s in s.metering = .pattern; analysed(&s) { $0.clippedHighlights = every(5, i) } },
                quiet: { i, s in s.metering = .spot; analysed(&s) { $0.clippedHighlights = every(5, i) } }),
    RuleFixture(id: "exposure.onlyAuto",
                fires: { _, s in s.program = .program },
                quiet: { _, s in s.program = .aperturePriority }),
    RuleFixture(id: "exposure.compUsedWell",
                fires: { i, s in s.exposureBias = every(5, i) ? -0.7 : 0; analysed(&s) },
                quiet: { i, s in s.exposureBias = every(5, i) ? -0.7 : 0; analysed(&s) { $0.clippedHighlights = every(5, i) } }),
    RuleFixture(id: "exposure.baseISOInDim",
                fires: { i, s in s.exposureTime = 1.0 / 15; s.iso = 100; analysed(&s) { $0.blurred = i % 5 < 2 } },
                quiet: { i, s in s.exposureTime = 1.0 / 15; s.iso = 100; analysed(&s) { $0.blurred = every(10, i) } }),
    RuleFixture(id: "exposure.highISOSlowLens",
                fires: { _, s in s.iso = 6400; s.fNumber = 6.3 },
                quiet: { _, s in s.iso = 6400; s.fNumber = 2.8 }),
    RuleFixture(id: "exposure.tooFastHighISO",
                fires: { i, s in s.exposureTime = i % 10 < 3 ? 1.0 / 4000 : 1.0 / 500; s.iso = 6400 },
                quiet: { i, s in s.exposureTime = i % 10 < 3 ? 1.0 / 4000 : 1.0 / 500; s.iso = 800 }),
    RuleFixture(id: "exposure.highISOJPEG",
                fires: { i, s in s.iso = every(2, i) ? 3200 : 400; s.format = .jpeg },
                quiet: { i, s in s.iso = every(2, i) ? 3200 : 400; s.format = .rawPlusJPEG }),
    RuleFixture(id: "exposure.highISOConfident",
                fires: { i, s in s.iso = i % 10 < 3 ? 3200 : 400; analysed(&s) },
                quiet: { i, s in s.iso = i % 10 < 3 ? 3200 : 400; analysed(&s) { $0.blurred = i % 10 < 3 } }),
    RuleFixture(id: "exposure.alwaysWideOpen",
                fires: { _, s in s.maxAperture = 1.8; s.fNumber = 1.8; s.focalLength35 = 50 },
                quiet: { _, s in s.maxAperture = 1.8; s.fNumber = 4; s.focalLength35 = 50 }),
    RuleFixture(id: "exposure.openUpInDim",
                fires: { _, s in s.maxAperture = 1.8; s.fNumber = 4; s.exposureTime = 1.0 / 30; s.iso = 6400 },
                quiet: { _, s in s.maxAperture = 1.8; s.fNumber = 1.8; s.exposureTime = 1.0 / 30; s.iso = 6400 }),
    RuleFixture(id: "exposure.apertureVariety",
                fires: { i, s in s.fNumber = [2, 3.5, 5, 7][i % 4] },
                quiet: { _, s in s.fNumber = 4 }),
    // Focus
    RuleFixture(id: "focus.diffraction",
                fires: { i, s in s.fNumber = i % 10 < 3 ? 16 : 5.6 },
                quiet: { _, s in s.fNumber = 5.6 }),
    RuleFixture(id: "focus.smallSubjects",
                fires: { i, s in analysed(&s) { $0.subjectFound = true; $0.tinySubject = true; $0.missedFocus = i % 5 < 2 } },
                quiet: { i, s in analysed(&s) { $0.subjectFound = true; $0.tinySubject = true; $0.missedFocus = every(20, i) } }),
    RuleFixture(id: "focus.missedOverall",
                fires: { i, s in analysed(&s) { $0.subjectFound = true; $0.missedFocus = every(4, i) } },
                quiet: { i, s in analysed(&s) { $0.subjectFound = true; $0.missedFocus = every(20, i) } }),
    RuleFixture(id: "focus.goingWell",
                fires: { _, s in analysed(&s) { $0.subjectFound = true } },
                quiet: { i, s in analysed(&s) { $0.subjectFound = true; $0.missedFocus = every(5, i) } }),
    RuleFixture(id: "focus.snapFocus", camera: learnGR,
                fires: { i, s in analysed(&s) { $0.faces = every(2, i) ? 1 : 0 } },
                quiet: { _, s in analysed(&s) }),
    RuleFixture(id: "focus.subjectDetection",
                fires: { i, s in analysed(&s) { $0.animal = true; $0.missedFocus = i % 10 < 3 } },
                quiet: { i, s in analysed(&s) { $0.animal = true; $0.missedFocus = every(20, i) } }),
    // Composition and people
    RuleFixture(id: "composition.tinySubject",
                fires: { i, s in s.focalLength35 = 100; analysed(&s) { $0.subjectFound = true; $0.tinySubject = every(2, i) } },
                quiet: { i, s in s.focalLength35 = 100; analysed(&s) { $0.subjectFound = true; $0.tinySubject = every(10, i) } }),
    RuleFixture(id: "composition.tinyAtLongFocal",
                fires: { _, s in s.focalLength35 = 400; analysed(&s) { $0.subjectFound = true; $0.tinySubject = true } },
                quiet: { _, s in s.focalLength35 = 100; analysed(&s) { $0.subjectFound = true; $0.tinySubject = true } }),
    RuleFixture(id: "composition.cutOff",
                fires: { i, s in analysed(&s) { $0.subjectFound = true; $0.subjectTouchesEdge = i % 5 < 2 } },
                quiet: { i, s in analysed(&s) { $0.subjectFound = true; $0.subjectTouchesEdge = every(10, i) } }),
    RuleFixture(id: "composition.oneFocalRange",
                fires: { _, s in s.focalLength35 = 400; s.lens = "Test 100-400mm F5.0-6.3" },
                quiet: { i, s in s.focalLength35 = every(2, i) ? 400 : 50; s.lens = "Test 100-400mm F5.0-6.3" }),
    RuleFixture(id: "composition.subjectSizeGood",
                fires: { _, s in analysed(&s) { $0.subjectFound = true } },
                quiet: { i, s in analysed(&s) { $0.subjectFound = true; $0.tinySubject = i % 10 < 3 } }),
    RuleFixture(id: "people.blinks",
                fires: { i, s in analysed(&s) { $0.faces = 1; $0.eyesClosed = every(5, i) } },
                quiet: { i, s in analysed(&s) { $0.faces = 1; $0.eyesClosed = every(50, i) } }),
    RuleFixture(id: "people.goingWell",
                fires: { _, s in analysed(&s) { $0.faces = 1 } },
                quiet: { i, s in analysed(&s) { $0.faces = 1; $0.eyesClosed = every(5, i) } }),
    // Light
    RuleFixture(id: "light.midday",
                fires: { i, s in s.localHour = i % 10 < 6 ? 12 : 8 },
                quiet: { i, s in s.localHour = i % 10 < 3 ? 12 : 10 }),
    RuleFixture(id: "light.goldenHours",
                fires: { i, s in s.localHour = every(2, i) ? 7 : 12 },
                quiet: { _, s in s.localHour = 12 }),
    RuleFixture(id: "light.directFlashPeople",
                fires: { i, s in s.flashFired = every(2, i); analysed(&s) { $0.faces = 1 } },
                quiet: { _, s in s.flashFired = false; analysed(&s) { $0.faces = 1 } }),
    RuleFixture(id: "light.artificialJPEG",
                fires: { i, s in
                    s.localHour = i % 10 < 3 ? 21 : 10; s.iso = 3200; s.format = .jpeg; s.flashFired = false; s.whiteBalanceManual = false
                },
                quiet: { i, s in
                    s.localHour = i % 10 < 3 ? 21 : 10; s.iso = 3200; s.format = .raw; s.flashFired = false; s.whiteBalanceManual = false
                }),
    // Camera features
    RuleFixture(id: "features.noRAW",
                fires: { i, s in s.format = .jpeg; s.iso = every(5, i) ? 3200 : 200 },
                quiet: { i, s in s.format = every(10, i) ? .rawPlusJPEG : .jpeg; s.iso = every(5, i) ? 3200 : 200 }),
    RuleFixture(id: "features.rawPlusJPEG",
                fires: { _, s in s.format = .rawPlusJPEG },
                quiet: { i, s in s.format = every(2, i) ? .jpeg : .rawPlusJPEG }),
    RuleFixture(id: "features.noBursts",
                fires: { _, s in analysed(&s) { $0.animal = true } },
                quiet: { i, s in s.date = burstDate(i, length: 10); analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "features.longBurstsLowKeep",
                fires: { i, s in s.date = burstDate(i, length: 25); s.decision = .reject },
                quiet: { i, s in s.date = burstDate(i, length: 25); s.decision = every(2, i) ? .keep : .reject }),
    RuleFixture(id: "features.proCapture", camera: learnOM3,
                fires: { i, s in s.date = burstDate(i, length: 5); analysed(&s) { $0.animal = true } },
                quiet: { _, s in analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "features.neverBracketed",
                fires: { i, s in analysed(&s) { $0.clippedHighlights = every(5, i) } },
                quiet: { i, s in s.bracketed = i == 0; analysed(&s) { $0.clippedHighlights = every(5, i) } }),
    RuleFixture(id: "features.electronicShutter",
                fires: { i, s in s.exposureTime = i < 12 ? 1.0 / 8000 : 1.0 / 1000 },
                quiet: { i, s in s.exposureTime = i < 12 ? 1.0 / 8000 : (i == 12 ? 1.0 / 16000 : 1.0 / 1000) }),
    RuleFixture(id: "features.longExposureModes", camera: learnOM3,
                fires: { _, s in s.exposureTime = 1.0 / 100 },
                quiet: { i, s in s.exposureTime = i == 0 ? 2 : 1.0 / 100 }),
    RuleFixture(id: "features.ndFilter", camera: learnGR,
                fires: { i, s in s.exposureTime = i % 10 < 3 ? 1.0 / 2500 : 1.0 / 1000; s.fNumber = 2.8 },
                quiet: { i, s in s.exposureTime = i % 10 < 3 ? 1.0 / 2500 : 1.0 / 1000; s.fNumber = 8 }),
    RuleFixture(id: "features.noVideo", inApp: true,
                fires: { _, _ in },
                quiet: { _, _ in }, quietVideos: 1),
    RuleFixture(id: "features.digitalZoom", camera: learnPhone,
                fires: { i, s in s.digitalZoom = i % 10 < 3 ? 2 : 1 },
                quiet: { _, s in s.digitalZoom = 1 })
] + habitFixtures

private let macroLens = "Test 60mm F2.8 Macro"

/// The habit rules (`LearnRulesHabits`).
private let habitFixtures: [RuleFixture] = [
    // Motion
    RuleFixture(id: "motion.animalSlowForFocal",
                fires: { i, s in s.focalLength35 = 400; s.exposureTime = every(2, i) ? 1.0 / 250 : 1.0 / 2000
                    analysed(&s) { $0.animal = true; $0.blurred = every(4, i) } },
                quiet: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 2000; analysed(&s) { $0.animal = true; $0.blurred = every(4, i) } }),
    RuleFixture(id: "motion.animalSlowLowISO",
                fires: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 250; s.iso = 200; analysed(&s) { $0.animal = true; $0.blurred = every(3, i) } },
                quiet: { i, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 250; s.iso = 6400; analysed(&s) { $0.animal = true; $0.blurred = every(3, i) } }),
    RuleFixture(id: "motion.longLensSlowLowISO",
                fires: { _, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 200; s.iso = 200 },
                quiet: { _, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 200; s.iso = 6400 }),
    RuleFixture(id: "motion.stabilisationOff",
                fires: { _, s in s.focalLength35 = 100; s.exposureTime = 1.0 / 30; maker(&s) { $0.stabilisation = false } },
                quiet: { _, s in s.focalLength35 = 100; s.exposureTime = 1.0 / 30; maker(&s) { $0.stabilisation = true } }),
    RuleFixture(id: "motion.peopleMidSpeedBlur",
                fires: { i, s in s.exposureTime = 1.0 / 125; s.flashFired = false; analysed(&s) { $0.faces = 1; $0.blurred = i % 5 < 2 } },
                quiet: { i, s in s.exposureTime = 1.0 / 125; s.flashFired = false; analysed(&s) { $0.faces = 1; $0.blurred = every(10, i) } }),
    RuleFixture(id: "motion.burstsTooSlow",
                fires: { i, s in s.date = burstDate(i, length: 5); s.exposureTime = 1.0 / 250; analysed(&s) { $0.animal = true; $0.blurred = i % 5 < 2 } },
                quiet: { i, s in s.date = burstDate(i, length: 5); s.exposureTime = 1.0 / 2000; analysed(&s) { $0.animal = true; $0.blurred = i % 5 < 2 } }),
    RuleFixture(id: "motion.speedMatchesFocal",
                fires: { _, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 2000; analysed(&s) { $0.animal = true } },
                quiet: { _, s in s.focalLength35 = 400; s.exposureTime = 1.0 / 250; analysed(&s) { $0.animal = true } }),
    // Exposure
    RuleFixture(id: "exposure.sameAperture",
                fires: { i, s in s.fNumber = 5.6; s.maxAperture = 4; s.focalLength35 = [24, 100, 400][i % 3] },
                quiet: { i, s in s.fNumber = [2.8, 5.6, 8][i % 3]; s.maxAperture = 2.8; s.focalLength35 = [24, 100, 400][i % 3] }),
    RuleFixture(id: "exposure.compNeverUsed",
                fires: { i, s in s.exposureBias = 0; analysed(&s) { $0.clippedHighlights = every(10, i) } },
                quiet: { i, s in s.exposureBias = every(10, i) ? -0.7 : 0; analysed(&s) { $0.clippedHighlights = every(10, i) } }),
    RuleFixture(id: "exposure.compLeftOn",
                fires: { _, s in s.exposureBias = -0.7 },
                quiet: { i, s in s.exposureBias = [0, -0.7, 0.7][i % 3] }),
    RuleFixture(id: "exposure.positiveCompClipped",
                fires: { i, s in s.exposureBias = every(2, i) ? 1 : 0; analysed(&s) { $0.clippedHighlights = every(4, i) } },
                quiet: { i, s in s.exposureBias = every(2, i) ? 1 : 0; analysed(&s) { $0.clippedHighlights = every(10, i) } }),
    RuleFixture(id: "exposure.underexposedHighISO",
                fires: { _, s in s.iso = 6400; s.exposureBias = -1 },
                quiet: { _, s in s.iso = 6400; s.exposureBias = 0 }),
    RuleFixture(id: "exposure.highISOForSensor",
                fires: { i, s in s.iso = every(2, i) ? 6400 : 400 },
                quiet: { _, s in s.iso = 800 }),
    RuleFixture(id: "exposure.isoCeiling",
                fires: { i, s in s.iso = every(2, i) ? 3200 : 400; s.focalLength35 = 400; s.exposureTime = every(2, i) ? 1.0 / 250 : 1.0 / 2000 },
                quiet: { i, s in s.iso = every(2, i) ? 3200 : 400; s.focalLength35 = 400; s.exposureTime = 1.0 / 2000 }),
    RuleFixture(id: "exposure.compBothWays",
                fires: { i, s in s.exposureBias = [0.7, -0.7, 0, 0][i % 4] },
                quiet: { _, s in s.exposureBias = 0 }),
    RuleFixture(id: "exposure.shutterPriorityWorks",
                fires: { _, s in s.program = .shutterPriority; analysed(&s) { $0.animal = true } },
                quiet: { _, s in s.program = .aperturePriority; analysed(&s) { $0.animal = true } }),
    // Focus
    RuleFixture(id: "focus.groupThinDOF",
                fires: { _, s in s.fNumber = 1.8; analysed(&s) { $0.faces = 2 } },
                quiet: { _, s in s.fNumber = 4; analysed(&s) { $0.faces = 2 } }),
    RuleFixture(id: "focus.wideTooDeep",
                fires: { _, s in s.focalLength35 = 24; s.fNumber = 16 },
                quiet: { _, s in s.focalLength35 = 24; s.fNumber = 5.6 }),
    RuleFixture(id: "focus.portraitDeep",
                fires: { _, s in s.focalLength35 = 85; s.fNumber = 8; analysed(&s) { $0.faces = 1 } },
                quiet: { _, s in s.focalLength35 = 85; s.fNumber = 1.8; analysed(&s) { $0.faces = 1 } }),
    RuleFixture(id: "focus.singleAFAnimals",
                fires: { i, s in maker(&s) { $0.afMode = .single }; analysed(&s) { $0.animal = true; $0.missedFocus = i % 5 < 2 } },
                quiet: { i, s in maker(&s) { $0.afMode = .continuous }; analysed(&s) { $0.animal = true; $0.missedFocus = i % 5 < 2 } }),
    RuleFixture(id: "focus.singleAFBursts",
                fires: { i, s in s.date = burstDate(i, length: 5); maker(&s) { $0.afMode = .single }; analysed(&s) { $0.animal = true } },
                quiet: { i, s in s.date = burstDate(i, length: 5); maker(&s) { $0.afMode = .continuous }; analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "focus.detectionOff", camera: learnOM3,
                fires: { i, s in maker(&s) { $0.detection = .off }; analysed(&s) { $0.animal = true; $0.missedFocus = every(5, i) } },
                quiet: { i, s in maker(&s) { $0.detection = .birds; $0.detectionFound = true }; analysed(&s) { $0.animal = true; $0.missedFocus = every(5, i) } }),
    RuleFixture(id: "focus.detectionWrongSubject",
                fires: { _, s in maker(&s) { $0.detection = .people; $0.detectionFound = false }; analysed(&s) { $0.animal = true } },
                quiet: { _, s in maker(&s) { $0.detection = .birds; $0.detectionFound = true }; analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "focus.detectionNotFinding",
                fires: { _, s in maker(&s) { $0.detection = .birds; $0.detectionFound = false }; analysed(&s) { $0.animal = true } },
                quiet: { _, s in maker(&s) { $0.detection = .birds; $0.detectionFound = true }; analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "focus.manualOnAnimals",
                fires: { i, s in maker(&s) { $0.afMode = .manual }; analysed(&s) { $0.animal = true; $0.missedFocus = every(2, i) } },
                quiet: { i, s in maker(&s) { $0.afMode = .continuous }; analysed(&s) { $0.animal = true; $0.missedFocus = every(2, i) } }),
    RuleFixture(id: "focus.wideAreaSmallSubjects", camera: learnA7CR,
                fires: { i, s in maker(&s) { $0.afAreaWide = true }; analysed(&s) { $0.subjectFound = true; $0.tinySubject = true; $0.missedFocus = every(2, i) } },
                quiet: { i, s in maker(&s) { $0.afAreaWide = false }; analysed(&s) { $0.subjectFound = true; $0.tinySubject = true; $0.missedFocus = every(2, i) } }),
    RuleFixture(id: "focus.continuousWorks",
                fires: { _, s in maker(&s) { $0.afMode = .continuous }; analysed(&s) { $0.animal = true } },
                quiet: { i, s in maker(&s) { $0.afMode = .continuous }; analysed(&s) { $0.animal = true; $0.missedFocus = i % 5 < 2 } }),
    // Features
    RuleFixture(id: "features.proCaptureKeepers", camera: learnOM3,
                fires: { _, s in maker(&s) { $0.drive = .proCapture }; s.decision = .reject },
                quiet: { i, s in maker(&s) { $0.drive = .proCapture }; s.decision = every(5, i) ? .keep : .reject }),
    RuleFixture(id: "features.singleShotAnimals",
                fires: { _, s in maker(&s) { $0.drive = .single }; analysed(&s) { $0.animal = true } },
                quiet: { _, s in maker(&s) { $0.drive = .sequential }; analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "features.focusStackMacro", camera: learnOM3,
                fires: { _, s in s.lens = macroLens; s.fNumber = 11; maker(&s) { $0.stackedRead = true } },
                quiet: { i, s in s.lens = macroLens; s.fNumber = 11; maker(&s) { $0.stackedRead = true; $0.stacked = i == 0 ? .focusStacked : nil } }),
    RuleFixture(id: "features.macroDiffraction",
                fires: { _, s in s.lens = macroLens; s.fNumber = 16 },
                quiet: { _, s in s.lens = macroLens; s.fNumber = 5.6 }),
    RuleFixture(id: "features.liveNDInsteadOfStoppingDown", camera: learnOM3,
                fires: { _, s in s.exposureTime = 0.5; s.fNumber = 16 },
                quiet: { _, s in s.exposureTime = 0.5; s.fNumber = 5.6 }),
    RuleFixture(id: "features.highResLandscapes", camera: learnOM3,
                fires: { _, s in s.focalLength35 = 24; s.iso = 200; maker(&s) { $0.stackedRead = true } },
                quiet: { i, s in s.focalLength35 = 24; s.iso = 200; maker(&s) { $0.stackedRead = true; $0.stacked = i == 0 ? .highResHandheld : nil } }),
    RuleFixture(id: "features.pixelShiftLandscapes", camera: learnA7CR,
                fires: { _, s in s.focalLength35 = 24; s.iso = 100 },
                quiet: { _, s in s.focalLength35 = 24; s.iso = 3200 }),
    RuleFixture(id: "features.osmoLowLight", camera: learnOsmo,
                fires: { i, s in s.iso = every(2, i) ? 3200 : 100 },
                quiet: { _, s in s.iso = 100 }),
    RuleFixture(id: "features.proCaptureWorks", camera: learnOM3,
                fires: { i, s in maker(&s) { $0.drive = .proCapture }; s.decision = every(5, i) ? .keep : .reject },
                quiet: { _, s in maker(&s) { $0.drive = .proCapture }; s.decision = .reject }),
    // Composition, light, people
    RuleFixture(id: "composition.zoomLongEnd",
                fires: { _, s in s.lens = "Test 100-400mm F5.0-6.3"; s.focalLength = 400 },
                quiet: { _, s in s.lens = "Test 100-400mm F5.0-6.3"; s.focalLength = 200 }),
    RuleFixture(id: "composition.zoomShortEnd",
                fires: { _, s in s.lens = "Test 12-40mm F2.8"; s.focalLength = 12 },
                quiet: { _, s in s.lens = "Test 12-40mm F2.8"; s.focalLength = 25 }),
    RuleFixture(id: "composition.neverVertical",
                fires: { _, s in s.vertical = false },
                quiet: { i, s in s.vertical = every(5, i) }),
    RuleFixture(id: "people.groupsNoBurst",
                fires: { i, s in s.date = spacedDate(i); analysed(&s) { $0.faces = 2; $0.eyesClosed = every(5, i) } },
                quiet: { i, s in s.date = burstDate(i, length: 4); analysed(&s) { $0.faces = 2; $0.eyesClosed = every(5, i) } }),
    RuleFixture(id: "light.animalsMidday",
                fires: { _, s in s.localHour = 12; analysed(&s) { $0.animal = true } },
                quiet: { _, s in s.localHour = 8; analysed(&s) { $0.animal = true } }),
    RuleFixture(id: "light.clippedMidday",
                fires: { i, s in s.localHour = every(2, i) ? 12 : 8; analysed(&s) { $0.clippedHighlights = i % 4 == 0 } },
                quiet: { i, s in s.localHour = every(2, i) ? 12 : 8; analysed(&s) { $0.clippedHighlights = i % 4 < 2 } }),
    RuleFixture(id: "light.animalsGoldenHours",
                fires: { _, s in s.localHour = 7; analysed(&s) { $0.animal = true } },
                quiet: { _, s in s.localHour = 12; analysed(&s) { $0.animal = true } })
]

final class LearnRuleTableTests: XCTestCase {
    func testAtLeastFortyRulesWithUniqueIDsAndPlainText() {
        let rules = LearnRules.all
        XCTAssertGreaterThanOrEqual(rules.count, 40)
        XCTAssertEqual(Set(rules.map(\.id)).count, rules.count, "rule ids are unique")
        for rule in rules {
            XCTAssertFalse(rule.title.isEmpty, rule.id)
            XCTAssertGreaterThanOrEqual(rule.minSample, 15, "\(rule.id): every rule needs a real minimum")
        }
        XCTAssertEqual(Set(LearnTopic.allCases), Set(rules.map(\.topic)), "every Skills topic has rules")
    }

    func testEveryRuleHasAFixture() {
        XCTAssertEqual(Set(fixtures.map(\.id)), Set(LearnRules.all.map(\.id)))
    }

    private func tips(_ profile: LearnCameraProfile) -> [LearnTip] {
        LearnTipEngine.tips(for: profile)
    }

    func testEveryRuleFires() throws {
        for fixture in fixtures {
            let rule = try XCTUnwrap(LearnRules.rule(fixture.id))
            let count = fixture.count ?? rule.minSample * 2 + 20
            let profile = learnProfile(count, camera: fixture.camera, inApp: fixture.inApp, fixture.fires)
            let tip = tips(profile).first { $0.ruleID == fixture.id }
            XCTAssertNotNil(tip, "\(fixture.id) should fire on \(count) photos")
            guard let tip else { continue }
            XCTAssertGreaterThanOrEqual(tip.sampleSize, rule.minSample, fixture.id)
            XCTAssertTrue(tip.basis.hasPrefix("From \(LearnText.photos(tip.sampleSize))"), "\(fixture.id): \(tip.basis)")
            XCTAssertFalse(tip.finding.isEmpty, fixture.id)
            XCTAssertFalse(tip.why.isEmpty, fixture.id)
            XCTAssertFalse(tip.tryThis.isEmpty, fixture.id)
            XCTAssertFalse(tip.finding.contains("nan") || tip.finding.contains("inf"), "\(fixture.id): \(tip.finding)")
            XCTAssertTrue((0...1).contains(tip.strength), fixture.id)
        }
    }

    func testEveryRuleStaysQuietWithoutItsPattern() throws {
        for fixture in fixtures {
            let rule = try XCTUnwrap(LearnRules.rule(fixture.id))
            let count = fixture.count ?? rule.minSample * 2 + 20
            let profile = learnProfile(count, camera: fixture.camera, inApp: fixture.inApp, videos: fixture.quietVideos, fixture.quiet)
            XCTAssertNil(tips(profile).first { $0.ruleID == fixture.id }, "\(fixture.id) should stay quiet")
        }
    }

    func testEveryRuleStaysQuietBelowItsMinimum() throws {
        for fixture in fixtures {
            let rule = try XCTUnwrap(LearnRules.rule(fixture.id))
            let profile = learnProfile(rule.minSample - 1, camera: fixture.camera, inApp: fixture.inApp, fixture.fires)
            XCTAssertNil(tips(profile).first { $0.ruleID == fixture.id }, "\(fixture.id) must not fire on \(rule.minSample - 1) photos")
        }
    }

    func testCameraSpecificRulesOnlyForTheirFamily() {
        // Snap Focus is the GR's; the same photos from another camera do not get it.
        let fromOM = learnProfile(120, camera: learnOM) { i, s in analysed(&s) { $0.faces = i % 2 == 0 ? 1 : 0 } }
        XCTAssertNil(LearnTipEngine.tips(for: fromOM).first { $0.ruleID == "focus.snapFocus" })
        // Pro Capture is OM System's.
        let fromGR = learnProfile(120, camera: learnGR) { i, s in s.date = burstDate(i, length: 5); analysed(&s) { $0.animal = true } }
        XCTAssertNil(LearnTipEngine.tips(for: fromGR).first { $0.ruleID == "features.proCapture" })
        // Phones are never told to leave P/Auto.
        let phone = learnProfile(120, camera: learnPhone) { _, s in s.program = .auto }
        XCTAssertNil(LearnTipEngine.tips(for: phone).first { $0.ruleID == "exposure.onlyAuto" })
    }

    func testFindingsUseTheUsersOwnNumbers() throws {
        let profile = learnProfile(80, camera: learnOM) { i, s in
            s.focalLength35 = 400; s.exposureTime = 1.0 / 200; analysed(&s) { $0.blurred = i % 2 == 0 }
        }
        let tip = try XCTUnwrap(LearnTipEngine.tips(for: profile).first { $0.ruleID == "motion.longLensSlow" })
        XCTAssertTrue(tip.finding.hasPrefix("40 of 80 photos"), tip.finding)
        XCTAssertEqual(tip.basis, "From 80 photos taken with the Test M43 body.")
        XCTAssertEqual(tip.manualSearch, "ISO")
        XCTAssertEqual(tip.examples.count, LearnCameraProfile.examplesPerBucket, "example photos come with the tip")
    }

    func testDiffractionThresholdFollowsSensorSize() throws {
        // f/16 is past the Micro Four Thirds threshold (f/11) but not the full-frame one (f/22).
        let m43 = learnProfile(100, camera: learnOM) { i, s in s.fNumber = i % 10 < 3 ? 16 : 5.6 }
        XCTAssertNotNil(LearnTipEngine.tips(for: m43).first { $0.ruleID == "focus.diffraction" })
        let fullFrame = LearnCamera(key: "TEST|FF", name: "Test full frame", family: .other)
        let ff = learnProfile(100, camera: fullFrame) { i, s in
            s.fNumber = i % 10 < 3 ? 16 : 5.6; s.focalLength = 100; s.focalLength35 = 100
        }
        XCTAssertNil(LearnTipEngine.tips(for: ff).first { $0.ruleID == "focus.diffraction" })
    }
}

final class LearnTipOrderTests: XCTestCase {
    private func tip(_ id: String, _ kind: LearnTipKind, strength: Double, sample: Int = 100, metric: Double = 0.4) -> LearnTip {
        LearnTip(ruleID: id, camera: learnOM, topic: .motion, kind: kind, title: id, finding: "f", basis: "b", why: "w",
                 tryThis: "t", manualSearch: nil, evidence: [], chart: nil, examples: [], sampleSize: sample, metric: metric,
                 strength: strength)
    }

    func testProblemsThenFeaturesThenGoingWell() {
        let ordered = LearnTipEngine.order([tip("good", .goingWell, strength: 1), tip("feature", .feature, strength: 1),
                                            tip("weak", .problem, strength: 0.1), tip("strong", .problem, strength: 0.9)])
        XCTAssertEqual(ordered.map(\.ruleID), ["strong", "weak", "feature", "good"])
    }

    func testNextIsAtMostThreeAndNeverGoingWell() {
        let set = LearnTipSet(tips: LearnTipEngine.order([tip("a", .problem, strength: 0.5), tip("b", .problem, strength: 0.4),
                                                         tip("c", .feature, strength: 0.4), tip("d", .feature, strength: 0.3),
                                                         tip("e", .goingWell, strength: 1)]), dismissed: [])
        XCTAssertEqual(set.next.map(\.ruleID), ["a", "b", "c"])
        XCTAssertEqual(set.goingWell.map(\.ruleID), ["e"])
    }

    func testMoreEvidenceBreaksTies() {
        let ordered = LearnTipEngine.order([tip("few", .problem, strength: 0.5, sample: 20), tip("many", .problem, strength: 0.5, sample: 2000)])
        XCTAssertEqual(ordered.first?.ruleID, "many")
    }

    func testSkillsGroupEveryTopic() {
        let set = LearnTipSet(tips: [tip("a", .problem, strength: 0.5), tip("b", .goingWell, strength: 1)], dismissed: [])
        let skills = LearnTipEngine.skills(set)
        XCTAssertEqual(skills.map(\.topic), LearnTopic.allCases)
        let motion = skills.first { $0.topic == .motion }
        XCTAssertEqual(motion?.summary, "1 thing to try, 1 going well")
        XCTAssertEqual(skills.first { $0.topic == .light }?.summary, "Not enough photos to say yet")
    }
}

final class LearnDismissalTests: XCTestCase {
    private func blurProfile(rate: Int, of total: Int = 100) -> LearnProfile {
        var builder = LearnProfileBuilder()
        for index in 0..<total {
            var shot = LearnShot(camera: learnOM)
            shot.focalLength35 = 400
            shot.exposureTime = 1.0 / 200
            analysed(&shot) { $0.blurred = index < rate }
            builder.add(shot)
        }
        return builder.finish(updated: nil)
    }

    private let id = LearnTip.id(rule: "motion.longLensSlow", camera: learnOM.key)

    func testGotItHidesTheTipUntilTheNumbersChangeALot() throws {
        let before = LearnTipEngine.evaluate(blurProfile(rate: 40))
        let tip = try XCTUnwrap(before.tips.first { $0.id == id })
        // Answered 30 days ago: past the quiet days.
        let feedback = [id: LearnFeedback(verdict: .gotIt, metric: tip.metric, sample: tip.sampleSize, date: Date().addingTimeInterval(-30 * 86_400))]
        // Same numbers: hidden.
        let same = LearnTipEngine.evaluate(blurProfile(rate: 40), feedback: feedback)
        XCTAssertNil(same.tips.first { $0.id == id })
        XCTAssertNotNil(same.dismissed.first { $0.id == id })
        // A small change (40% -> 45%): still hidden. (Held tips count as back: shown or held behind a
        // stronger tip of the same group.)
        let small = LearnTipEngine.evaluate(blurProfile(rate: 45), feedback: feedback)
        XCTAssertNil((small.tips + small.held).first { $0.id == id })
        // A big change (40% -> 70%): back.
        let big = LearnTipEngine.evaluate(blurProfile(rate: 70), feedback: feedback)
        XCTAssertNotNil((big.tips + big.held).first { $0.id == id })
    }

    func testNotUsefulNeedsAnEvenBiggerChange() throws {
        let tip = try XCTUnwrap(LearnTipEngine.evaluate(blurProfile(rate: 30)).tips.first { $0.id == id })
        let notUseful = LearnFeedback(verdict: .notUseful, metric: tip.metric, sample: tip.sampleSize, date: Date().addingTimeInterval(-100 * 86_400))
        let gotIt = LearnFeedback(verdict: .gotIt, metric: tip.metric, sample: tip.sampleSize, date: Date().addingTimeInterval(-100 * 86_400))
        var moved = tip
        moved.metric = 0.5
        XCTAssertTrue(gotIt.allowsReturn(of: moved))
        XCTAssertFalse(notUseful.allowsReturn(of: moved))
        moved.metric = 0.65
        XCTAssertTrue(notUseful.allowsReturn(of: moved))
    }

    func testFeedbackIsRemembered() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnFeedback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let tip = try XCTUnwrap(LearnTipEngine.evaluate(blurProfile(rate: 40)).tips.first { $0.id == id })
        LearnFeedbackStore(directory: directory).record(.notUseful, for: tip)
        let reloaded = LearnFeedbackStore(directory: directory).all()
        XCTAssertEqual(reloaded[id]?.verdict, .notUseful)
        XCTAssertEqual(reloaded[id]?.metric ?? 0, tip.metric, accuracy: 1e-9)
        let store = LearnFeedbackStore(directory: directory)
        store.forget(id)
        XCTAssertNil(LearnFeedbackStore(directory: directory).all()[id])
    }
}
