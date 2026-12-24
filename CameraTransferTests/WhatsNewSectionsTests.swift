import XCTest
@testable import CameraTransfer

/// What's New groups: optional in the file, decoded when present, and the bundled 1.0 entry keeps its
/// groups in the agreed order with short, finished sentences.
final class WhatsNewSectionsTests: XCTestCase {
    private var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    func testAnEntryWithoutGroupsStillDecodes() {
        let json = #"{"entries":[{"version":"0.9","title":"T","changes":["a"],"unverified":[]}]}"#
        let entries = WhatsNew.decode(Data(json.utf8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertNil(entries[0].sections)
        XCTAssertEqual(entries[0].sectionLineCount, 0)
    }

    func testGroupsDecodeAndCount() {
        let json = #"{"entries":[{"version":"2.0","title":"T","changes":["a"],"unverified":[],"#
            + #""sections":[{"title":"Culling","changes":["x","y"]},{"title":"Import","changes":["z"]}]}]}"#
        let entry = try? XCTUnwrap(WhatsNew.decode(Data(json.utf8)).first)
        XCTAssertEqual(entry?.sections?.map(\.title), ["Culling", "Import"])
        XCTAssertEqual(entry?.sectionLineCount, 3)
    }

    func testBundledEntryGroupsAreInOrderAndReadable() throws {
        let data = try Data(contentsOf: repo.appendingPathComponent("docs/WHATS-NEW.json"))
        let entry = try XCTUnwrap(WhatsNew.decode(data).first { $0.version == "1.0" })
        let sections = try XCTUnwrap(entry.sections)
        XCTAssertEqual(sections.map(\.title), ["Culling", "Sharing and Finish", "Import", "Wildlife", "Learn", "Stability"])
        XCTAssertEqual(Set(sections.map(\.id)).count, sections.count, "one group per title")
        XCTAssertEqual(entry.changes.count, 3, "the card shows three highlights")
        let lines = sections.flatMap(\.changes) + entry.changes
        XCTAssertEqual(Set(sections.flatMap(\.changes)).count, sections.flatMap(\.changes).count, "no line twice")
        for line in lines {
            XCTAssertTrue(line.hasSuffix("."), "a finished sentence: \(line)")
            XCTAssertFalse(line.contains("  "), line)
            XCTAssertTrue(line.first?.isUppercase ?? false, line)
            XCTAssertFalse(line.lowercased().contains("http"), "no links: \(line)")
        }
        XCTAssertTrue(sections.allSatisfy { !$0.changes.isEmpty })
    }
}
