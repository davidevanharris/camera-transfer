import SwiftUI
import PDFKit

/// Screenshot mode (`-SampleScreen learn…`): Learn on a made-up profile and a generated manual. Every
/// number, camera use and page is invented; nothing is read from Photos and nothing is saved.
@MainActor
enum LearnSamples {
    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        let made = makeModel(empty: screen == .learnEmpty, coached: screen == .learnFocus || screen == .learnProgress)
        let model = made.0
        let manual = made.1
        NavigationStack {
            switch screen {
            case .learnTip:
                LearnHomeView(model: model, expandedTip: model.next.first?.id)
            case .learnQuiz:
                LearnAboutYouView(initial: sampleAnswers(complete: false), finish: { _ in }, skip: {})
            case .learnRecap:
                CardScroll {
                    if let recap = model.recap { LearnRecapCard(recap: recap) }
                    LearnFocusCard(model: model)
                }
                .navigationTitle("Learn")
            case .learnProgress:
                LearnSkillsView(model: model)
            case .learnSkills:
                LearnSkillsView(model: model)
            case .learnProfile:
                LearnProfileView(model: model)
            case .learnSharpSpeeds:
                LearnSharpSpeedsView(profile: LearnSharpSpeedSamples.profile())
            case .learnReader:
                if let manual {
                    LearnManualReader(manual: manual, library: model.library, search: nil)
                }
            default:
                LearnHomeView(model: model)
            }
        }
    }

    static func makeModel(empty: Bool, coached: Bool = false) -> (LearnModel, LearnManual?) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnSampleManuals", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        let library = LearnManualLibrary(directory: directory)
        guard !empty else {
            return (LearnModel(sampleProfile: LearnProfile(), manuals: [], library: library), nil)
        }
        var manual: LearnManual?
        let pdfURL = FileManager.default.temporaryDirectory.appendingPathComponent("Sample Camera Manual.pdf")
        if (try? makePDF().write(to: pdfURL)) != nil,
           let added = try? library.add(from: pdfURL, yourCameras: [], catalog: nil) {
            library.assign(added.manual.id, to: omCamera)
            library.toggleBookmark(added.manual.id, page: 2)
            manual = library.manual(added.manual.id)
        }
        let profile = sampleProfile()
        for (index, ref) in sampleRefs.enumerated() {
            LearnThumbnailLoader.sampleImages[ref] = SampleImages.image(index: index * 3, size: CGSize(width: 200, height: 200))
        }
        var coach = LearnCoachStore.State()
        if coached, let drill = LearnCoach.drill("freeze-birds") {
            // Started on day 28 of the sample; the "before" is every photo up to then.
            let started = sampleStart.addingTimeInterval(28 * 86_400)
            let key = LearnTimeline.dayKey(started)
            let before = drill.metric.counts(LearnTimeline.sum(profile, camera: omCamera.key) { $0 < key })
            coach.focus = LearnFocus(drillID: drill.id, cameraKey: omCamera.key, cameraName: omCamera.name, started: started,
                                     baselinePart: before.part, baselineWhole: before.whole)
            coach.wantsReminder = true
        }
        let model = LearnModel(sampleProfile: profile, manuals: library.manuals(), library: library,
                               answers: sampleAnswers(complete: true), coach: coach)
        model.now = { sampleStart.addingTimeInterval(41 * 86_400) }
        return (model, manual)
    }

    static let sampleStart = Date(timeIntervalSince1970: 1_780_000_000)

    /// Made-up answers: birds first, then family; blurry birds and too many frames frustrate; one check missed.
    static func sampleAnswers(complete: Bool) -> LearnAnswers {
        var values: [String: [String]] = [LearnQuiz.subjects: ["wildlife", "family"]]
        guard complete else { return LearnAnswers(values: values) }
        values[LearnQuiz.level] = ["confident"]
        values[LearnQuiz.mode] = ["aperture"]
        values[LearnQuiz.frustrations] = ["blurryBirds", "tooManyFrames"]
        values[LearnQuiz.goal] = ["motion"]
        values["check.birdShutter"] = ["1000"]
        values["check.egret"] = ["brighter"]
        values["check.aperture"] = ["more"]
        values["check.iso"] = ["speed"]
        return LearnAnswers(values: values, completed: sampleStart)
    }

    static let omCamera = LearnCamera(key: "OM DIGITAL SOLUTIONS|SAMPLE-1", name: "OM System Sample-1", family: .omSystem)
    static let grCamera = LearnCamera(key: "RICOH IMAGING COMPANY, LTD.|RICOH GR SAMPLE", name: "Ricoh GR Sample", family: .ricohGR)
    static let phoneCamera = LearnCamera(key: "APPLE|IPHONE SAMPLE", name: "iPhone Sample", family: .iPhone)
    static let sampleRefs: [LearnPhotoRef] = (0..<8).map { .file("Sample/IMG_\(1000 + $0).JPG") }

    /// A wildlife-heavy profile: long lens, bursts, some blur at slow speeds, small subjects; a compact for
    /// family photos; a phone at midday.
    static func sampleProfile() -> LearnProfile {
        var builder = LearnProfileBuilder()
        var random = SampleRandom(seed: 7)
        let start = sampleStart
        var time = start
        for index in 0..<900 {
            var shot = LearnShot(ref: sampleRefs[index % sampleRefs.count], camera: omCamera)
            // 22 or so photos a day over 41 days, in bursts at 10 per second.
            let day = index / 22
            let within = index % 22
            time = start.addingTimeInterval(Double(day) * 86_400 + 7 * 3600 + Double(within / 24) * 400 + Double(within % 24) * 0.1)
            let improved = day >= 28
            shot.date = time
            shot.localHour = [7, 8, 9, 11, 12, 13, 16, 17][index % 8]
            let focals: [Double] = [150, 200, 300, 300]
            let apertures: [Double] = [5.6, 6.3, 6.3, 8]
            shot.focalLength = focals[index % 4]
            shot.focalLength35 = focals[index % 4] * 2
            shot.fNumber = apertures[index % 4]
            shot.maxAperture = 5.6
            let slow = random.next() < (improved ? 0.15 : 0.45)
            let slowTimes: [Double] = [0.004, 0.005, 0.00625]
            let fastTimes: [Double] = [0.001, 0.000625, 0.0005]
            let slowISO: [Int] = [800, 1600, 3200]
            let fastISO: [Int] = [3200, 6400, 12800]
            shot.exposureTime = slow ? slowTimes[index % 3] : fastTimes[index % 3]
            shot.iso = slow ? slowISO[index % 3] : fastISO[index % 3]
            shot.program = index % 5 == 0 ? .shutterPriority : .aperturePriority
            shot.metering = .pattern
            shot.exposureBias = 0
            shot.flashFired = false
            shot.whiteBalanceManual = false
            shot.format = .rawPlusJPEG
            shot.lens = "Sample 150-600mm"
            var cull = LearnCullSignals()
            cull.animal = true
            cull.subjectFound = true
            cull.blurred = slow ? random.next() < 0.45 : random.next() < 0.06
            cull.tinySubject = random.next() < 0.3
            cull.missedFocus = cull.tinySubject ? random.next() < 0.4 : random.next() < 0.05
            cull.clippedHighlights = random.next() < 0.14
            cull.subjectTouchesEdge = random.next() < 0.1
            shot.cull = cull
            if random.next() < 0.6 {
                shot.decision = random.next() < 0.12 ? .keep : .reject
            }
            builder.add(shot)
        }
        time = start.addingTimeInterval(3 * 86_400)
        for index in 0..<260 {
            var shot = LearnShot(ref: sampleRefs[(index + 3) % sampleRefs.count], camera: grCamera)
            time = time.addingTimeInterval(index % 4 == 0 ? 300 : 0.4)
            shot.date = time
            shot.localHour = [10, 13, 18, 19, 20][index % 5]
            shot.focalLength = 18.3
            shot.focalLength35 = 28
            let grApertures: [Double] = [2.8, 2.8, 4, 5.6]
            let grTimes: [Double] = [1.0 / 30, 1.0 / 60, 1.0 / 125, 1.0 / 500]
            let grISO: [Int] = [1600, 3200, 800, 200]
            shot.fNumber = grApertures[index % 4]
            shot.maxAperture = 2.8
            shot.exposureTime = grTimes[index % 4]
            shot.iso = grISO[index % 4]
            shot.program = .program
            shot.metering = .pattern
            shot.exposureBias = 0
            shot.flashFired = false
            shot.whiteBalanceManual = false
            shot.format = .jpeg
            var cull = LearnCullSignals()
            cull.faces = 2
            cull.subjectFound = true
            cull.eyesClosed = random.next() < 0.15
            let slowGR = grTimes[index % 4] >= 1.0 / 60
            cull.blurred = random.next() < (slowGR ? 0.35 : 0.05)
            cull.missedFocus = random.next() < 0.12
            shot.cull = cull
            builder.add(shot, inApp: true)
        }
        for index in 0..<180 {
            var shot = LearnShot(ref: sampleRefs[(index + 5) % sampleRefs.count], camera: phoneCamera)
            shot.date = start.addingTimeInterval(4 * 86_400 + Double(index) * 1200)
            shot.localHour = [11, 12, 13, 14, 15][index % 5]
            shot.focalLength = 6.8
            shot.focalLength35 = 24
            shot.fNumber = 1.8
            shot.maxAperture = 1.8
            shot.exposureTime = 1.0 / 1000
            shot.iso = 50
            shot.program = .auto
            shot.format = .heif
            shot.digitalZoom = index % 4 == 0 ? 2.5 : 1
            builder.add(shot)
        }
        return builder.finish(updated: start.addingTimeInterval(10_000_000))
    }

    /// A made-up manual: a title page, a contents list, and pages about features (sample text only).
    static func makePDF() -> Data {
        let headings = ["Getting Started", "Exposure Compensation", "ISO and Auto ISO", "Metering", "AF and Subject Detection",
                        "Sequential Shooting", "Pro Capture", "Live ND", "Bracketing", "RAW and JPEG"]
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 595)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 26)]
            let heading: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 20)]
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12)]
            context.beginPage()
            ("Sample Camera Manual" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: title)
            ("Made-up text for screenshots. Not a real manual." as NSString).draw(at: CGPoint(x: 40, y: 130), withAttributes: body)
            for (index, text) in headings.enumerated() {
                context.beginPage()
                (text as NSString).draw(at: CGPoint(x: 40, y: 60), withAttributes: heading)
                let paragraph = "Sample page \(index + 2). This page describes \(text.lowercased()) in made-up words so the reader, its search and its contents can be shown."
                (paragraph as NSString).draw(in: CGRect(x: 40, y: 100, width: 340, height: 400), withAttributes: body)
            }
        }
        guard let document = PDFDocument(data: data) else { return data }
        let root = PDFOutline()
        for (index, text) in headings.enumerated() {
            guard let page = document.page(at: index + 1) else { continue }
            let item = PDFOutline()
            item.label = text
            item.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: bounds.height))
            root.insertChild(item, at: root.numberOfChildren)
        }
        document.outlineRoot = root
        document.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Sample Camera Manual"]
        return document.dataRepresentation() ?? data
    }
}

/// A small deterministic generator (the same sample every run).
struct SampleRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 6_364_136_223_846_793_005 &+ 1 }

    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }
}
