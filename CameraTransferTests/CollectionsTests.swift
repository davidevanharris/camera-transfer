import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Best Photos and the sharing flow, with synthetic data only.
final class BestPhotosPlanTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "P|\(n)") }

    func testChooseKeepsAMinimumPerDayThenTheBest() {
        let day1 = Date(timeIntervalSince1970: 1_765_000_000)
        let day2 = day1.addingTimeInterval(86_400)
        // Ranked: day 1 dominates the top.
        let ranked = (1...10).map(id)
        var dates: [CullContentID: Date] = [:]
        for n in 1...8 { dates[id(n)] = day1.addingTimeInterval(Double(n) * 60) }
        for n in 9...10 { dates[id(n)] = day2.addingTimeInterval(Double(n) * 60) }
        let picks = BestPhotosPlan.choose(ranked, dates: dates, amount: 5, minPerDay: 2, calendar: calendar)
        XCTAssertEqual(picks, [id(1), id(2), id(3), id(9), id(10)])
        let days = BestPhotosPlan.days(picks, dates: dates, calendar: calendar)
        XCTAssertEqual(days.map(\.ids.count), [2, 3], "newest day first")
        XCTAssertEqual(BestPhotosPlan.summary(picked: 5, photos: 2846, videos: 64, days: days),
                       "5 suggested from 2,846 photos and 64 videos, at least 2 from each of the 2 days.")
        XCTAssertEqual(BestPhotosPlan.summary(picked: 8, photos: 350, videos: 12, days: [BestPhotosPlan.Day(date: day1, ids: Array(ranked.prefix(8)))]),
                       "8 suggested from 350 photos and 12 videos.")
        // More days than the amount allows two each: one each.
        XCTAssertEqual(BestPhotosPlan.choose(ranked, dates: dates, amount: 2, minPerDay: 2, calendar: calendar), [id(1), id(9)])
        XCTAssertEqual(BestPhotosPlan.choose(ranked, dates: dates, amount: 0, minPerDay: 2, calendar: calendar), [])
    }

    func testRangesQuestionsAndButtons() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z")!
        let today = BestPhotosRange.preset(.today, now: now, calendar: calendar)!
        XCTAssertEqual(today.days(calendar), 1)
        let week = BestPhotosRange.preset(.thisWeek, now: now, calendar: calendar)!
        XCTAssertEqual(week.days(calendar), 7)
        XCTAssertNil(BestPhotosRange.preset(.lastTrip, now: now, calendar: calendar))
        XCTAssertEqual(BestPhotosRange(start: week.start, end: week.end).label(calendar), "Dec 6 \u{2013} 12")
        let question = BestPhotosPlan.question(photos: 12_400)
        XCTAssertEqual(question.title, "Analyze 12,400 photos?")
        XCTAssertEqual(BestPhotosPlan.question(photos: 12_400, measuredSecondsPerPhoto: nil, device: "iPad").message,
                       "Roughly 1.5 to 3.5 hours on this iPad. Photos analysed before are skipped. You can keep using the app.")
        XCTAssertEqual(BestPhotosPlan.mainAction(favorites: 1, picked: 40), "Share 1 Favorite\u{2026}")
        XCTAssertEqual(BestPhotosPlan.mainAction(favorites: 0, picked: 40), "Add 40 to an Album\u{2026}")
    }
}

final class ShareFlowTests: XCTestCase {
    func testWording() {
        let items: [ShareItem] = (1...8).map { .asset("p\($0)", isVideo: false) } + [.asset("v1", isVideo: true)]
        XCTAssertEqual(ShareFlowText.items(items).title, "9 items")
        XCTAssertEqual(ShareFlowText.items(items).detail, "8 photos, 1 video")
        XCTAssertEqual(ShareFlowText.sheetTitle(9), "Share 9 Items")
        XCTAssertEqual(ShareFlowText.button(count: 8, destination: .sharedAlbum(id: "a", title: "Family 2026")), "Share 8 Items to Family 2026")
        XCTAssertEqual(ShareFlowText.button(count: 1, destination: .otherApps), "Share 1 Item\u{2026}")
        XCTAssertEqual(ShareFlowText.button(count: 3, destination: .photosAlbum(id: "b", title: "To Print")), "Add 3 Items to \u{201C}To Print\u{201D}")
        XCTAssertEqual(ShareFlowText.footer(.photosAlbum(id: "b", title: "X"), count: 8), "Adds 8 items to the album. Nothing is shared.")
        XCTAssertTrue(ShareFlowText.footer(.sharedAlbum(id: "a", title: "F"), count: 8).contains("needs the internet"))
        XCTAssertEqual(ShareFlowText.location(7), "7 items include a location")
        XCTAssertEqual(ShareFlowText.people(1), "1 photo may show other people")
        XCTAssertFalse(ShareDestination.photosAlbum(id: "b", title: "X").isShared)
        XCTAssertEqual(ShareFlowText.items([.text("log")]).detail, "text")
    }

    func testOtherPeopleAreJudgedOnlyWithinTheSet() {
        let usual: [Float] = [1, 0, 0, 0]
        let other: [Float] = [0, 0, 1, 0]
        let prints: [String: [[Float]]] = [
            "a": [usual], "b": [usual, [0.98, 0.05, 0, 0]], "c": [usual], "d": [other]
        ]
        XCTAssertEqual(SharePeople.unusual(prints), ["d"])
        // No recurring group: nothing to compare with.
        XCTAssertEqual(SharePeople.unusual(["a": [usual], "d": [other]]), [])
        XCTAssertEqual(SharePeople.unusual([:]), [])
    }

    func testCopiesLoseTheirLocationButOriginalsKeepIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A tiny JPEG with a made-up GPS position.
        let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        let gps: [String: Any] = [kCGImagePropertyGPSLatitude as String: 10.0, kCGImagePropertyGPSLatitudeRef as String: "N",
                                  kCGImagePropertyGPSLongitude as String: 20.0, kCGImagePropertyGPSLongitudeRef as String: "E"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary as String: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let original = data as Data
        func hasGPS(_ url: URL) -> Bool {
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
            return properties[kCGImagePropertyGPSDictionary as String] != nil
        }
        let kept = folder.appendingPathComponent("kept.jpg")
        XCTAssertTrue(ShareCopies.writeImage(original, to: kept, keepLocation: true))
        XCTAssertTrue(hasGPS(kept))
        let stripped = folder.appendingPathComponent("stripped.jpg")
        XCTAssertTrue(ShareCopies.writeImage(original, to: stripped, keepLocation: false))
        XCTAssertFalse(hasGPS(stripped))
        XCTAssertEqual(ShareInspector.withLocation([.file(kept, isVideo: false), .file(stripped, isVideo: false)]),
                       [ShareItem.file(kept, isVideo: false).id])
        let cleaned = ShareCopies.withoutLocation([kCGImagePropertyGPSDictionary as String: gps, "Other": 1])
        XCTAssertNil(cleaned[kCGImagePropertyGPSDictionary as String])
        XCTAssertNotNil(cleaned["Other"])
    }
}

final class PrintPicksTests: XCTestCase {
    private let eight = PrintSize(short: 8, long: 10, metric: false)

    func testSuitableWithCropAndLargestSize() {
        let facts = PrintFacts(pixelWidth: 6000, pixelHeight: 4000, sharpness: .sharp, source: .jpeg, subject: nil)
        let fit = PrintEstimate.fit(width: 6000, height: 4000, size: eight)
        XCTAssertEqual(fit.keepWidth, 0.8333, accuracy: 0.001)
        XCTAssertEqual(fit.keepHeight, 1)
        XCTAssertEqual(PrintEstimate.ppi(facts, size: eight), 500, accuracy: 0.5)
        let verdict = PrintEstimate.verdict(facts, size: eight)
        XCTAssertTrue(verdict.suitable)
        XCTAssertEqual(verdict.title, "Estimated suitable for 8 \u{00D7} 10")
        XCTAssertEqual(verdict.detail, "Probably fine up to 16 \u{00D7} 20. Judged on the JPEG. Loses a lot at the sides.")
    }

    func testSoftFewPixelsPreviewAndSubject() {
        let soft = PrintFacts(pixelWidth: 6000, pixelHeight: 4000, sharpness: .soft("Slight motion blur found."), source: .raw, subject: nil)
        let verdict = PrintEstimate.verdict(soft, size: eight)
        XCTAssertFalse(verdict.suitable)
        XCTAssertEqual(verdict.title, "May look soft at 8 \u{00D7} 10")
        XCTAssertEqual(verdict.detail, "Slight motion blur found. Judged on the RAW. Loses a lot at the sides.")
        let small = PrintFacts(pixelWidth: 1200, pixelHeight: 800, sharpness: .sharp, source: .preview, subject: nil)
        XCTAssertEqual(PrintEstimate.verdict(small, size: eight).detail,
                       "Not many pixels for this size. Probably fine up to 4 \u{00D7} 6. Judged on a preview; the original is in iCloud. Loses a lot at the sides.")
        let edge = PrintFacts(pixelWidth: 6000, pixelHeight: 4000, sharpness: .sharp, source: .jpeg,
                              subject: NormRect(x: 0.02, y: 0.3, width: 0.3, height: 0.3))
        let cut = PrintEstimate.verdict(edge, size: eight)
        XCTAssertTrue(cut.cutsSubject)
        XCTAssertTrue(cut.detail.hasSuffix("This paper shape cuts into the subject."))
        XCTAssertEqual(PrintSize.centimetres[2].label, "20 \u{00D7} 25 cm")
        XCTAssertEqual(PrintSize.inches.map(\.label).first, "4 \u{00D7} 6")
    }
}

final class WildlifeLogTests: XCTestCase {
    private func burst(_ id: String, _ minutes: Double, _ kind: WildlifeKind, frames: Int = 15, kept: Int = 1) -> WildlifeBurst {
        WildlifeBurst(id: id, date: Date(timeIntervalSince1970: 1_765_000_000 + minutes * 60), frames: frames, kept: kept, kind: kind, bestFrame: "P|\(id)")
    }

    func testGeneralKindsFromLabels() {
        XCTAssertEqual(WildlifeKind.from(labels: [(identifier: "bird", confidence: 0.8), (identifier: "animal", confidence: 0.9)]).kind, .bird)
        XCTAssertEqual(WildlifeKind.from(labels: [(identifier: "mammal_other", confidence: 0.5)]).kind, .mammal)
        XCTAssertEqual(WildlifeKind.from(labels: [(identifier: "canine", confidence: 0.9)]).kind, .unclear)
        XCTAssertEqual(WildlifeKind.from(labels: [(identifier: "heron", confidence: 0.1)]).kind, .unclear, "too unsure")
    }

    func testEntriesWordingAndConfirmations() {
        let bursts = [burst("b1", 0, .bird), burst("b2", 5, .bird, kept: 2), burst("b3", 6, .mammal), burst("b4", 30, .bird), burst("b5", 40, .unclear)]
        let entries = WildlifeLog.entries(bursts)
        XCTAssertEqual(entries.map(\.bursts.count), [2, 1, 1, 1])
        XCTAssertEqual(entries[0].counts, "2 bursts \u{00B7} 30 photos \u{00B7} 3 kept")
        XCTAssertEqual(WildlifeLog.wording(entries[0], note: nil), "Possible bird")
        XCTAssertEqual(WildlifeLog.wording(entries[3], note: nil), "Possible animal, kind unclear")
        var notes: [String: WildlifeNote] = ["b3": WildlifeNote(kind: nil, notAnimal: true), "b4": WildlifeNote(kind: .reptile)]
        let confirmed = WildlifeLog.entries(bursts, notes: notes)
        XCTAssertEqual(confirmed.count, 3, "not an animal leaves the log")
        let reptile = confirmed.first { $0.id == "b4" }!
        XCTAssertEqual(reptile.kind, .reptile)
        XCTAssertEqual(WildlifeLog.wording(reptile, note: notes["b4"]), "Reptile \u{2713} Confirmed by you")
        let counts = WildlifeLog.counts(confirmed)
        XCTAssertEqual(counts.first?.count, 3)
        XCTAssertEqual(counts.compactMap(\.kind), [.bird, .reptile, .unclear])
        notes["b1"] = WildlifeNote(kind: .bird, notAnimal: false, notes: "by the lake")
        let text = WildlifeLog.text(WildlifeLog.entries(bursts, notes: notes), notes: notes)
        XCTAssertTrue(text.hasPrefix("Wildlife Log"))
        XCTAssertTrue(text.contains("Bird \u{2713} Confirmed by you"))
        XCTAssertTrue(text.contains("by the lake"))
        XCTAssertTrue(text.hasSuffix("Kinds are estimates and general; species are not identified."))
    }

    func testStoreKeepsNotesOnTheDevice() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wildlife-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WildlifeLogStore(directory: folder)
        XCTAssertTrue(store.all().isEmpty)
        store.set(WildlifeNote(kind: .bird), for: "b1")
        XCTAssertEqual(store.all()["b1"]?.kind, .bird)
        store.set(nil, for: "b1")
        XCTAssertNil(store.all()["b1"])
    }
}

final class StoryToVideoEditorTests: XCTestCase {
    @MainActor
    func testTheWorkingVersionBecomesAnEditorCutWithCaptions() {
        let (inputs, candidates) = StoryFixtures.day()
        let plan = StoryPlanner.plan(candidates, settings: StoryPlannerSettings(target: 60))
        let words = Dictionary(uniqueKeysWithValues: inputs.map { ($0.video.id, $0.transcript?.words ?? []) })
        let cut = StoryEditorModel.editorCut(plan: plan, videos: inputs.map(\.video), words: words)
        XCTAssertEqual(cut.clips.count, plan.items.count)
        XCTAssertEqual(cut.clips.first?.start, plan.items.first?.range.start)
        XCTAssertEqual(cut.clips.first?.end, plan.items.first?.range.end)
        XCTAssertEqual(cut.clips.first?.label, "Moment 1")
        let spoken = plan.items.enumerated().filter { $0.element.kind == .speech }.map(\.offset)
        XCTAssertEqual(Set(cut.captions.map(\.clipIndex)), Set(spoken))
        for caption in cut.captions {
            let item = plan.items[caption.clipIndex]
            XCTAssertGreaterThanOrEqual(caption.start, item.range.start - 0.01)
            XCTAssertLessThanOrEqual(caption.end, item.range.end + 0.01)
            XCTAssertFalse(caption.text.isEmpty)
        }
        // The fixtures have no Photos identifier or file, so the editor would leave these clips out.
        let project = EditorProjectImport.makeProject(title: "Story: test", clips: cut.clips, captions: cut.captions, origin: "Story Edit")
        XCTAssertTrue(project.clips.isEmpty)
    }
}
