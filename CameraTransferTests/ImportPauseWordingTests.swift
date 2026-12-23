import XCTest
@testable import CameraTransfer

/// Round three, item G: a pause says only what is known, and one import has one status word in the
/// list, on its screen and in its notification.
final class ImportPauseWordingTests: XCTestCase {
    private func paused(_ cause: ImportStatusInput.PauseCause) -> ImportStatusInput {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 732
        input.added = 412
        input.pauseCause = cause
        return input
    }

    func testBackgroundPauseNeverClaimsTheLock() throws {
        let block = try XCTUnwrap(ImportStatusWording.block(paused(.iOS)))
        XCTAssertEqual(block.word, "Paused")
        XCTAssertEqual(block.sentences.first, "The import paused while the app was in the background.")
        for text in block.sentences { XCTAssertFalse(text.contains("locked"), text) }
        let note = try XCTUnwrap(ImportNotificationWording.content(card: "Card A", block: block, input: paused(.iOS)))
        XCTAssertEqual(note.title, "Card A: Paused", "the notification uses the screen's word")
        XCTAssertFalse(note.body.contains("locked"))
    }

    func testNotificationTitleIsTheBlockWord() throws {
        for cause in [ImportStatusInput.PauseCause.disconnected, .storage(needed: nil, free: nil), .photosAccess] {
            var input = paused(cause)
            input.cardConnected = false
            let block = try XCTUnwrap(ImportStatusWording.block(input))
            let note = try XCTUnwrap(ImportNotificationWording.content(card: "Card A", block: block, input: input))
            XCTAssertEqual(note.title, "Card A: \(block.word)")
        }
    }

    func testListRowUsesTheSameWordAsTheCardScreen() throws {
        let pairs: [(ImportStopReason?, ImportStatusInput.PauseCause?)] = [
            (.systemPaused, .iOS), (.appEnded, .appClosed), (.sourceDisconnected, .disconnected),
            (.storageFull, .storage(needed: nil, free: nil)), (.photosAccess, .photosAccess), (.folderAccess, .folderAccess),
            (.userStopped, .you)
        ]
        for (reason, cause) in pairs {
            var input = ImportStatusInput(cardName: "Card A")
            input.stage = .unfinished
            input.total = 10
            input.added = 4
            input.pauseCause = cause
            let block = try XCTUnwrap(ImportStatusWording.block(input))
            let row = ImportInProgressWording.status(stopReason: reason, mark: nil)
            XCTAssertEqual(row.word, block.word, "\(String(describing: reason))")
            XCTAssertEqual(row.status, block.status, "\(String(describing: reason))")
        }
        XCTAssertEqual(ImportInProgressWording.status(stopReason: .sourceDisconnected, mark: .ended).word, "Stopped")
        XCTAssertEqual(ImportInProgressWording.status(stopReason: .sourceDisconnected, mark: .paused).word, "Paused")
    }

    // MARK: Item H: Wi-Fi downloads

    func testWiFiDownloadWordingSaysWhatLeavingTheAppDoesAndNoRawErrors() {
        XCTAssertEqual(WirelessDownloadWording.keepOpen, LeaveAppPolicy.line(.wirelessDownload))
        XCTAssertFalse(WirelessDownloadWording.keepOpen.contains("keeps going"), "a Wi-Fi download is never promised to keep going")
        for text in [WirelessDownloadWording.continued, WirelessDownloadWording.pausedLine,
                     WirelessDownloadWording.pausedConnect, WirelessDownloadWording.pausedWake] {
            XCTAssertTrue(text.contains("in the background"), text)
            XCTAssertFalse(text.contains("("), "no nested system error text: \(text)")
        }
        XCTAssertTrue(WirelessDownloadWording.pausedWake.contains("Photos already copied are safe"))
    }
}
