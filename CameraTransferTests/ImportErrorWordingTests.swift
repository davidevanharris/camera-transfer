import XCTest
@testable import CameraTransfer

/// Round three, item K (import, card and camera Wi-Fi parts): each message says what happened, whether
/// photos are safe and what to do; codes and system text stay off the first line.
final class ImportErrorWordingTests: XCTestCase {
    private func firstLine(_ text: String) -> String { String(text.split(separator: "\n").first ?? "") }

    func testCameraErrorsLeadWithWhatToDo() {
        let http = CameraError.httpStatus(503, "/v1/photos").errorDescription ?? ""
        XCTAssertFalse(firstLine(http).contains("HTTP"), http)
        XCTAssertFalse(firstLine(http).contains("503"), http)
        XCTAssertTrue(http.contains("Details: HTTP 503"), "the code stays on a second line for the log")

        let bad = CameraError.badResponse("photo list is not valid JSON").errorDescription ?? ""
        XCTAssertEqual(firstLine(bad), "The camera sent something this app can\u{2019}t read. Try again; if it repeats, use the card instead.")

        let lost = CameraError.userMessage(for: URLError(.badServerResponse), baseURL: nil)
        XCTAssertTrue(firstLine(lost).contains("Photos already copied are safe"), lost)

        let unreachable = CameraError.userMessage(for: URLError(.timedOut), baseURL: nil)
        XCTAssertTrue(unreachable.hasPrefix("Can\u{2019}t reach the camera."), unreachable)
        XCTAssertTrue(unreachable.contains("Local Network access may be off"), "honest: a guess, not a fact")
    }

    /// Open Settings is offered only when the camera could not be reached at all.
    func testOpenSettingsOnlyWhenLocalNetworkIsAPlausibleCause() {
        for code in [URLError.Code.timedOut, .cannotConnectToHost, .notConnectedToInternet, .cannotFindHost] {
            XCTAssertTrue(CameraError.mayBeLocalNetworkPermission(URLError(code)), "\(code)")
        }
        XCTAssertTrue(CameraError.mayBeLocalNetworkPermission(DJIDatalinkError.noHandshake))
        XCTAssertFalse(CameraError.mayBeLocalNetworkPermission(URLError(.cancelled)))
        XCTAssertFalse(CameraError.mayBeLocalNetworkPermission(URLError(.badServerResponse)))
        XCTAssertFalse(CameraError.mayBeLocalNetworkPermission(CameraError.httpStatus(503, "/v1/photos")), "the camera answered")
        XCTAssertFalse(CameraError.mayBeLocalNetworkPermission(CameraError.badResponse("x")))
        XCTAssertFalse(CameraError.mayBeLocalNetworkPermission(DJIDatalinkError.listUnanswered))
    }

    func testImportMessagesSaySomethingIsSafe() {
        for text in [ImportErrorWording.didntStart, ImportErrorWording.queuedDidntStart("Card A"), ImportErrorWording.notInAlbum,
                     ImportErrorWording.indexFailed, ImportErrorWording.photosDidntAnswer] {
            XCTAssertFalse(text.contains("Error"), text)
            XCTAssertFalse(text.contains("Indexing"), text)
        }
        XCTAssertTrue(ImportErrorWording.didntStart.contains("the card is unchanged"))
        XCTAssertTrue(ImportErrorWording.notInAlbum.contains("Nothing was lost"))
    }

    func testFailureWordsAreNeverEmpty() {
        XCTAssertEqual(ImportFailureCause.unknown(ImportErrorDetail(domain: "D", code: 1, description: "x")).title, "Something went wrong")
        XCTAssertTrue(WirelessTransfer.downloadFailedPrefix.contains("still on the camera"))
        XCTAssertFalse(RSDK.describeReturnCode(0x01).contains("code"))
        XCTAssertFalse(RSDK.describeReturnCode(0x02).contains("code"))
    }
}
