import XCTest
@testable import CameraTransfer

final class CullDisplayLoadPolicyTests: XCTestCase {
    private struct PlainError: Error {}

    func testACancelledTaskIsNeverAFailureWhateverTheError() {
        // A request cut short by a swipe often ends in an ordinary error; the task says what happened.
        let decision = CullDisplayLoadPolicy.decide(error: CullImageError.notOnDevice("IMG_0001"), taskCancelled: true,
                                                    name: "IMG_0001", smallerLongEdge: 2048)
        XCTAssertEqual(decision, .cancelled)
    }

    func testACancellationErrorIsNotAFailure() {
        XCTAssertEqual(CullDisplayLoadPolicy.decide(error: CancellationError(), taskCancelled: false,
                                                    name: "IMG_0001", smallerLongEdge: nil), .cancelled)
        let userCancelled = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        XCTAssertEqual(CullDisplayLoadPolicy.decide(error: userCancelled, taskCancelled: false,
                                                    name: "IMG_0001", smallerLongEdge: nil), .cancelled)
    }

    func testARealFailureWithASmallerCopyShowsItWithTheReason() {
        let decision = CullDisplayLoadPolicy.decide(error: CullImageError.notOnDevice("IMG_0001"), taskCancelled: false,
                                                    name: "IMG_0001", smallerLongEdge: 2048)
        XCTAssertEqual(decision, .showSmaller(note: "Showing a 2048 px copy. IMG_0001 is not on this device (iCloud) and downloading is off."))
    }

    func testARealFailureWithNothingSmallerSaysTheErrorsOwnReason() {
        let decision = CullDisplayLoadPolicy.decide(error: CullImageError.unreadable("IMG_0002.ORF"), taskCancelled: false,
                                                    name: "IMG_0002", smallerLongEdge: nil)
        XCTAssertEqual(decision, .failed(reason: "IMG_0002.ORF could not be read."))
    }

    func testAnEmptySmallerCopyDoesNotCount() {
        let decision = CullDisplayLoadPolicy.decide(error: CullImageError.gone("IMG_0003"), taskCancelled: false,
                                                    name: "IMG_0003", smallerLongEdge: 0)
        XCTAssertEqual(decision, .failed(reason: "IMG_0003 is no longer available."))
    }

    func testAnErrorWithoutItsOwnWordsStillGivesAReasonNotABareCouldNotBeShown() {
        let reason = CullDisplayLoadPolicy.reason(for: PlainError(), name: "IMG_0004")
        XCTAssertTrue(reason.hasPrefix("IMG_0004 could not be loaded: "), reason)
        XCTAssertGreaterThan(reason.count, "IMG_0004 could not be loaded: ".count)

        let system = NSError(domain: "SyntheticDomain", code: 7, userInfo: [NSLocalizedDescriptionKey: "The photo library is busy."])
        XCTAssertEqual(CullDisplayLoadPolicy.reason(for: system, name: "IMG_0004"), "IMG_0004 could not be loaded: The photo library is busy.")
    }
}
