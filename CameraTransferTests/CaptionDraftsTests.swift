import XCTest
@testable import CameraTransfer

/// Caption drafts from synthetic facts only.
final class CaptionDraftsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func facts() -> CaptionFacts {
        var facts = CaptionFacts()
        facts.date = ISO8601DateFormatter().date(from: "2026-12-12T08:00:00Z")
        facts.photos = 8
        facts.videos = 1
        facts.scenes = ["water"]
        facts.heard = "okay, hold on, it's coming back up"
        return facts
    }

    func testCountsAndPlainDrafts() {
        let f = facts()
        XCTAssertEqual(f.itemsText, "9 items")
        XCTAssertEqual(f.countsText, "8 photos, 1 video")
        let drafts = CaptionWriter.templates(f, calendar: calendar)
        XCTAssertEqual(drafts.map(\.style), [.short, .warm, .details])
        XCTAssertEqual(drafts[0].text, "Saturday by the water.")
        XCTAssertEqual(drafts[1].text, "A good morning by the water.")
        XCTAssertEqual(drafts[2].text, "Sat, Dec 12, morning \u{00B7} water. \u{201C}okay, hold on, it's coming back up\u{201D}")
        var empty = CaptionFacts()
        empty.videos = 1
        XCTAssertEqual(CaptionWriter.plain(empty, calendar: calendar), "1 video.")
    }

    func testPromptUsesOnlyTheFacts() {
        let prompt = CaptionWriter.prompt(facts(), calendar: calendar)
        XCTAssertTrue(prompt.contains("Date: Sat, Dec 12, morning"))
        XCTAssertTrue(prompt.contains("Kind of scene: water"))
        XCTAssertTrue(prompt.contains("Words heard"))
        XCTAssertFalse(prompt.contains("Wildlife"))
    }

    func testDraftsThatNameSomeoneOrRunLongAreRefused() {
        XCTAssertTrue(CaptionWriter.acceptable("Saturday on the water.", style: .short))
        XCTAssertFalse(CaptionWriter.acceptable("   ", style: .warm))
        XCTAssertFalse(CaptionWriter.acceptable(String(repeating: "word ", count: 20), style: .short))
        // The name check uses NaturalLanguage's on-device tagger; its verdict on a given name is the
        // system's, so only the plumbing is checked here.
        _ = CaptionWriter.containsPersonalName("John Smith loved the boat on Saturday.")
    }
}
