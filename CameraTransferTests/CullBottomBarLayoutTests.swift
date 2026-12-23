import XCTest
@testable import CameraTransfer

/// Cull's bottom bar (Review and Finish…), the progress headline and the review filmstrip's size: the
/// owner found two huge half-width pills with small labels, a Finish clipped to "is" on iPad, and
/// "Every burst is reviewed" over 33 bursts not reviewed.
final class CullBottomBarLayoutTests: XCTestCase {
    private func index(_ name: String) -> Int { ControlLayout.sizeNames.firstIndex(of: name)! }
    private let finish = CullFinishWording.buttonTitle
    // Usable widths: smallest iPhone (375 - 32), standard (402 - 32), largest (440 - 32), iPad list column (360 - 32),
    // a 13-inch iPad in full width (1032 - 32).
    private let widths: [Double] = [343, 370, 408, 328, 1000]

    func testStandardHeightAtTheDefaultSizeGrowingWithText() {
        XCTAssertEqual(BottomActionPairLayout.height(sizeIndex: index("Large")), 50)
        XCTAssertEqual(BottomActionPairLayout.height(sizeIndex: index("xSmall")), 50)
        var last = 0.0
        for size in ControlLayout.sizeNames.indices {
            let height = BottomActionPairLayout.height(sizeIndex: size)
            XCTAssertGreaterThanOrEqual(height, 44, "a bar button is never below the 44 pt target")
            XCTAssertGreaterThanOrEqual(height, last, "never shrinks as the text grows")
            last = height
        }
        XCTAssertGreaterThan(BottomActionPairLayout.height(sizeIndex: index("AX2")), 50)
    }

    func testReviewIsTheWiderMainActionAtTheDefaultSize() {
        for width in widths {
            let arrangement = BottomActionPairLayout.arrangement(primary: "Review", secondary: finish, available: width,
                                                                 sizeIndex: index("Large"))
            guard case .sideBySide(let primary, let secondary) = arrangement else {
                return XCTFail("\(width): \(arrangement)")
            }
            XCTAssertGreaterThan(primary, secondary * 1.5, "Review clearly wider than Finish at \(width)")
            XCTAssertLessThanOrEqual(primary + secondary + BottomActionPairLayout.spacing, min(width, BottomActionPairLayout.maxWidth) + 1)
        }
    }

    func testNeverStretchedAcrossAnIPad() {
        let arrangement = BottomActionPairLayout.arrangement(primary: "Review", secondary: finish, available: 1000,
                                                             sizeIndex: index("Large"))
        guard case .sideBySide(let primary, let secondary) = arrangement else { return XCTFail("\(arrangement)") }
        XCTAssertLessThanOrEqual(primary + secondary + BottomActionPairLayout.spacing, BottomActionPairLayout.maxWidth)
        XCTAssertEqual(BottomActionPairLayout.barWidth(available: 1000), BottomActionPairLayout.maxWidth)
    }

    func testLabelsAlwaysFitOrTheButtonsStack() {
        for width in widths {
            for size in ControlLayout.sizeNames.indices {
                let scale = ControlLayout.textScale(sizeIndex: size)
                let arrangement = BottomActionPairLayout.arrangement(primary: "Review", secondary: finish, available: width, sizeIndex: size)
                if case .sideBySide(let primary, let secondary) = arrangement {
                    XCTAssertGreaterThanOrEqual(primary + 1, BottomActionPairLayout.neededWidth("Review", hasSymbol: true, scale: scale),
                                                "Review fits at \(ControlLayout.sizeNames[size]) in \(width)")
                    XCTAssertGreaterThanOrEqual(secondary + 1, BottomActionPairLayout.neededWidth(finish, hasSymbol: false, scale: scale),
                                                "Finish fits at \(ControlLayout.sizeNames[size]) in \(width)")
                    XCTAssertGreaterThan(primary, secondary)
                }
            }
        }
    }

    func testTheNarrowestPhoneStacksBeforeCuttingAWord() {
        // AX2 on the smallest phone: side by side would cut Review or Finish, so they stack.
        XCTAssertEqual(BottomActionPairLayout.arrangement(primary: "Review", secondary: finish, available: 343,
                                                          sizeIndex: index("AX2")), .stacked)
        // The owner's xLarge stays side by side.
        if case .sideBySide = BottomActionPairLayout.arrangement(primary: "Review", secondary: finish, available: 370,
                                                                 sizeIndex: index("xLarge")) {} else { XCTFail() }
    }

    func testFinishMovesToTheMenuFromAX3() {
        for name in ["AX3", "AX4", "AX5"] {
            XCTAssertFalse(BottomActionPairLayout.pinsSecondary(sizeIndex: index(name)))
            XCTAssertEqual(BottomActionPairLayout.arrangement(primary: "Review", secondary: finish, available: 408,
                                                              sizeIndex: index(name)), .primaryOnly)
        }
        XCTAssertTrue(BottomActionPairLayout.pinsSecondary(sizeIndex: index("AX2")))
        // Same threshold as the app's other bottom bars.
        XCTAssertEqual(BottomActionPairLayout.pinsSecondary(sizeIndex: index("AX3")), BottomActionLayout.pins(.accessibility3))
    }

    // MARK: Progress headline

    func testHeadlineNeverSaysEveryBurstIsReviewedOverBurstsNotReviewed() {
        // The sample: 33 bursts, none analyzed, nothing marked.
        XCTAssertEqual(CullScreenWording.reviewHeadline(toReview: 0, notReady: 33, total: 33), "33 of 33 bursts not ready yet")
        XCTAssertEqual(CullScreenWording.reviewedCount(toReview: 0, notReady: 33, total: 33), 0)
    }

    func testHeadlineFollowsTheCounts() {
        XCTAssertEqual(CullScreenWording.reviewHeadline(toReview: 0, notReady: 0, total: 0), "No bursts to review")
        XCTAssertEqual(CullScreenWording.reviewHeadline(toReview: 4, notReady: 2, total: 10), "4 of 10 bursts to review")
        XCTAssertEqual(CullScreenWording.reviewHeadline(toReview: 0, notReady: 0, total: 10), "Every burst is reviewed")
        XCTAssertEqual(CullScreenWording.reviewHeadline(toReview: 1, notReady: 0, total: 1), "1 of 1 burst to review")
        XCTAssertEqual(CullScreenWording.reviewHeadline(toReview: 0, notReady: 1, total: 1), "1 of 1 burst not ready yet")
        XCTAssertEqual(CullScreenWording.reviewedCount(toReview: 4, notReady: 2, total: 10), 4)
        XCTAssertEqual(CullScreenWording.reviewedCount(toReview: 9, notReady: 9, total: 10), 0)
    }

    // MARK: Filmstrip

    func testFilmstripThumbnailsGrowOnALargeIPad() {
        XCTAssertEqual(CullFilmstripRule.thumbSize(width: 402, height: 700), 56, "phone")
        XCTAssertEqual(CullFilmstripRule.thumbSize(width: 874, height: 360), 56, "phone in landscape")
        XCTAssertEqual(CullFilmstripRule.thumbSize(width: 672, height: 1300), 72, "13-inch iPad beside the list")
        XCTAssertEqual(CullFilmstripRule.thumbSize(width: 1032, height: 1300), 88, "13-inch iPad, list hidden")
    }

    func testAShortStripIsAPlainCentredRow() {
        // Five 88 pt frames under a 13-inch iPad photo fit: no scroll view (which pushed them off to the right).
        XCTAssertTrue(CullFilmstripRule.fitsWithoutScrolling(count: 5, cellWidth: 94, padding: 12, available: 672))
        XCTAssertFalse(CullFilmstripRule.fitsWithoutScrolling(count: 40, cellWidth: 62, padding: 12, available: 402))
        XCTAssertTrue(CullFilmstripRule.fitsWithoutScrolling(count: 0, cellWidth: 62, padding: 12, available: 10))
        // Exactly full still fits; one point more does not.
        XCTAssertTrue(CullFilmstripRule.fitsWithoutScrolling(count: 2, cellWidth: 40, spacing: 4, padding: 12, available: 108))
        XCTAssertFalse(CullFilmstripRule.fitsWithoutScrolling(count: 2, cellWidth: 40, spacing: 4, padding: 12, available: 107))
    }
}
