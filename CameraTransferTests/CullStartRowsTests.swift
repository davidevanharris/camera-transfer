import XCTest
@testable import CameraTransfer

/// The Cull start screen's rows: no card offered twice, Continue Reviewing and Cull Before Importing.
/// All names are synthetic.
final class CullStartRowsTests: XCTestCase {
    private func rows(remembered: String? = nil, saved: [String] = [], hasSaved: Bool? = nil, notice: Bool = false,
                      importing: String? = nil) -> CullStartRows {
        CullStartRows.decide(rememberedFolderName: remembered, savedFolderTitles: saved,
                             hasSavedCulls: hasSaved ?? !saved.isEmpty, hasNotice: notice, importFolderName: importing)
    }

    func testNothingRememberedNothingSavedNothingInImport() {
        let result = rows()
        XCTAssertNil(result.rememberedRow)
        XCTAssertFalse(result.showsContinueSection)
        XCTAssertEqual(result.card, .chooseCard)
        XCTAssertEqual(result.cardRowTitle, "Cull Before Importing\u{2026}")
    }

    func testRememberedCardAloneIsARowInContinueReviewing() {
        let result = rows(remembered: "CARD_A")
        XCTAssertEqual(result.rememberedRow, "CARD_A")
        XCTAssertTrue(result.showsContinueSection, "the remembered card shows Continue Reviewing by itself")
    }

    func testRememberedCardAlreadyListedIsNotRepeated() {
        let result = rows(remembered: "CARD_A", saved: ["CARD_A", "CARD_B"])
        XCTAssertNil(result.rememberedRow)
        XCTAssertTrue(result.showsContinueSection)
    }

    func testRememberedCardNotListedJoinsTheSavedCulls() {
        let result = rows(remembered: "CARD_C", saved: ["CARD_A"])
        XCTAssertEqual(result.rememberedRow, "CARD_C")
        XCTAssertTrue(result.showsContinueSection)
    }

    func testSavedPhotosCullsShowTheSectionWithoutFolderTitles() {
        let result = rows(saved: [], hasSaved: true)
        XCTAssertNil(result.rememberedRow)
        XCTAssertTrue(result.showsContinueSection)
    }

    func testANoticeAloneShowsTheSection() {
        XCTAssertTrue(rows(notice: true).showsContinueSection)
    }

    func testBlankRememberedNameIsIgnored() {
        let result = rows(remembered: "  ")
        XCTAssertNil(result.rememberedRow)
        XCTAssertFalse(result.showsContinueSection)
    }

    func testCardOpenInImportNamesTheOneRow() {
        let result = rows(importing: "CARD_B")
        XCTAssertEqual(result.card, .card(name: "CARD_B"))
        XCTAssertEqual(result.cardRowTitle, "Cull CARD_B Before Importing\u{2026}")
        XCTAssertTrue(result.cardRowHint.contains("card"))
    }

    func testCardOpenInImportThatIsAlsoRememberedStillHasItsRow() {
        // Before: the "Open in Import" section was hidden here; the one row now always shows, named for the card.
        let result = rows(remembered: "CARD_A", importing: "CARD_A")
        XCTAssertEqual(result.rememberedRow, "CARD_A")
        XCTAssertEqual(result.card, .card(name: "CARD_A"))
    }

    func testBlankImportNameFallsBackToChoosing() {
        XCTAssertEqual(rows(importing: "").card, .chooseCard)
    }

    func testRememberedAndADifferentCardInImportEachHaveOneRow() {
        let result = rows(remembered: "CARD_A", importing: "CARD_B")
        XCTAssertEqual(result.rememberedRow, "CARD_A")
        XCTAssertEqual(result.card, .card(name: "CARD_B"))
        XCTAssertEqual(result.cardRowTitle, "Cull CARD_B Before Importing\u{2026}")
    }

    func testChoosingRowHintAsksForACardOrFolder() {
        XCTAssertTrue(rows().cardRowHint.hasPrefix("Choose a card or folder"))
    }

    func testAPhotosCullListedDoesNotHideTheRememberedCard() {
        // Saved culls of other kinds give no folder titles, so the remembered card still has its row.
        let result = rows(remembered: "CARD_A", saved: [], hasSaved: true)
        XCTAssertEqual(result.rememberedRow, "CARD_A")
    }
}
