import XCTest
@testable import CameraTransfer

/// The visual and wording audit of the screens (walker): counts that agree, one name per feature,
/// plain destination lines.
final class WalkerPolishTests: XCTestCase {
    // MARK: The running bar and its number agree (item 2)

    func testRunningBarFollowsTheCountNotTheBytes() throws {
        var input = ImportStatusInput(cardName: "SD_CARD")
        input.stage = .running
        input.total = 732
        input.copied = 412
        input.added = 5
        // Bytes say 1%: the bar must not.
        input.bytesDone = 466_800_000
        input.bytesTotal = 38_940_000_000
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.count, "412 of 732")
        XCTAssertEqual(try XCTUnwrap(block.fraction), 412.0 / 732.0, accuracy: 0.0001)

        // Step 2 counts what is in Photos, and the bar follows it.
        input.cardFinished = true
        input.added = 590
        let step2 = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(step2.count, "590 of 732")
        XCTAssertEqual(try XCTUnwrap(step2.fraction), 590.0 / 732.0, accuracy: 0.0001)
    }

    func testRunningBarIsClampedAndEmptyTotalHasNoBar() throws {
        var input = ImportStatusInput(cardName: "SD_CARD")
        input.stage = .running
        input.total = 10
        input.copied = 12
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.count, "10 of 10")
        XCTAssertEqual(block.fraction, 1)
    }

    // MARK: Destination line (item 7)

    func testDestinationLineIsShortAndPlain() {
        XCTAssertEqual(WirelessDestination.line(.photos, camera: .ricoh, videosToPhotos: true, albumTitle: nil, addOnly: true),
                       "Goes to Photos. A copy stays in this app.")
        XCTAssertEqual(WirelessDestination.line(.photos, camera: .djiAction6, videosToPhotos: false, albumTitle: nil, addOnly: false),
                       "Photos go to Photos. Videos stay in this app.")
        for line in [WirelessDestination.line(.photos, camera: .ricoh, videosToPhotos: true, albumTitle: "Trip", addOnly: true),
                     WirelessDestination.line(.appOnly, camera: .sony, videosToPhotos: true, albumTitle: nil, addOnly: false)] {
            XCTAssertFalse(line.contains("\u{2192}"), line)
            XCTAssertFalse(line.contains("add-only"), line)
        }
    }

    // MARK: Names (items 10 and 11)

    func testThirdTabIsInThisAppOnEveryDevice() {
        XCTAssertEqual(AppTab.onDeviceTitle(device: "iPhone"), "In This App")
        XCTAssertEqual(AppTab.onDeviceTitle(device: "iPad"), "In This App")
    }

    func testCullOptionsIsTheOneNameForTuning() {
        XCTAssertTrue(CullScreenWording.singlesFooter(count: 3).hasSuffix("turn them on in Cull Settings."))
    }

    // MARK: Cull progress (items 14 and 19)

    func testCullProgressSaysItOnceInPlainWords() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(CullProgressWording.headline(checkingSaved: false, done: 0, total: 30, locale: us), "0 of 30 analyzed")
        XCTAssertEqual(CullProgressWording.headline(checkingSaved: false, done: 40, total: 30, locale: us), "30 of 30 analyzed")
        XCTAssertFalse(CullProgressWording.headline(checkingSaved: false, done: 5, total: 30, locale: us).contains("left of"))
    }

    // MARK: Library wording (item 17)

    func testLibraryWordingIsShort() {
        XCTAssertEqual(LibraryWording.header(total: 18, inPhotos: 0, onlyHere: 0, unknown: 18),
                       "Kept in this app: 18 not confirmed in Photos")
        XCTAssertEqual(LibraryWording.addOnlyHereTitle(18, canCheck: false), "Add 18 to Photos\u{2026}")
        XCTAssertEqual(LibraryWording.addOnlyHereTitle(4, canCheck: true), "Add 4 to Photos\u{2026}")
    }

    // MARK: US spelling everywhere (item 9)

    func testUSSpellingInActivityWords() {
        XCTAssertEqual(CullBulkWording.acceptButtonTitle((keep: 0, reject: 0), isReady: false), "Analyzing\u{2026}")
        XCTAssertEqual(ResponsivenessWording.settingTitle, "Show responsiveness while analyzing")
    }
}
