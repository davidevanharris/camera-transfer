import XCTest
@testable import CameraTransfer

/// The Cull review must hold up at every text size: rows never squeeze labels into narrow columns.
final class ControlLayoutTests: XCTestCase {
    /// Burst Review's row (Accept Suggestions moved to the ••• menu; Keep Best 1 / 2 sit above the row).
    private let burstActions = ["Clear", "Reject Burst", "Next Burst"]
    /// One-Handed Review's row, which keeps Accept Suggestions.
    private let quickActions = ["Accept Suggestions", "Reject Burst", "Next Burst"]
    private let viewTools = ["100%", "Compare", "Peaking", "Details"]
    // Usable widths: smallest iPhone (375 - 32), standard (402 - 32), largest (440 - 32).
    private let widths: [Double] = [343, 370, 408]

    private func index(_ name: String) -> Int { ControlLayout.sizeNames.firstIndex(of: name)! }

    func testNeverLabelledWhenTheLabelsDoNotFit() {
        for width in widths {
            for size in ControlLayout.sizeNames.indices {
                for titles in [burstActions, quickActions, viewTools, ["Reject", "Keep"]] {
                    let arrangement = ControlLayout.arrangement(titles: titles, available: width, sizeIndex: size)
                    let scale = ControlLayout.textScale(sizeIndex: size)
                    let total = titles.map { ControlLayout.labelledWidth($0, scale: scale) }.reduce(0, +) + 8 * Double(titles.count - 1)
                    if arrangement == .labelled {
                        XCTAssertLessThanOrEqual(total, width, "\(titles) at \(ControlLayout.sizeNames[size]) in \(width)")
                    }
                    if arrangement == .iconsOnly {
                        XCTAssertLessThanOrEqual(ControlLayout.iconWidth(scale: scale) * Double(titles.count), width)
                    }
                }
            }
        }
    }

    func testOrdinarySizesKeepWordsOnTheStandardPhone() {
        // The owner's setting is xLarge: the burst actions stay as words (one or two rows), never icons.
        for name in ["xSmall", "Large", "xLarge"] {
            for titles in [burstActions, quickActions] {
                let arrangement = ControlLayout.arrangement(titles: titles, available: 370, sizeIndex: index(name),
                                                            allowsIconsOnly: false)
                switch arrangement {
                case .labelled, .twoRows: break
                default: XCTFail("\(name) \(titles): \(arrangement)")
                }
            }
        }
        XCTAssertEqual(ControlLayout.arrangement(titles: ["Reject", "Keep"], available: 246, sizeIndex: index("xLarge")), .labelled)
    }

    func testTwoRowsWrapLikeText() {
        // Three actions that don't fit on one line at xLarge on the standard phone wrap like text: One-Handed
        // Review's long Accept title alone on the first row, Burst Review's shorter row 2 + 1.
        XCTAssertEqual(ControlLayout.arrangement(titles: quickActions, available: 378, sizeIndex: index("xLarge"), allowsIconsOnly: false),
                       .twoRows(firstRow: 1))
        XCTAssertEqual(ControlLayout.arrangement(titles: burstActions, available: 378, sizeIndex: index("xLarge"), allowsIconsOnly: false),
                       .twoRows(firstRow: 2))
        XCTAssertEqual(ControlLayout.arrangement(titles: burstActions, available: 370, sizeIndex: index("xLarge"), allowsIconsOnly: false),
                       .twoRows(firstRow: 2))
    }

    func testAccessibilitySizesCollapseIntoAMenu() {
        for name in ["AX1", "AX3", "AX5"] {
            XCTAssertEqual(ControlLayout.arrangement(titles: burstActions, available: 343, sizeIndex: index(name),
                                                     allowsIconsOnly: false), .menu, name)
            XCTAssertEqual(ControlLayout.arrangement(titles: quickActions, available: 343, sizeIndex: index(name),
                                                     allowsIconsOnly: false), .menu, name)
            XCTAssertNotEqual(ControlLayout.arrangement(titles: viewTools, available: 343, sizeIndex: index(name)), .labelled, name)
        }
        // Keep and Reject never become a menu: big symbols at the largest sizes.
        XCTAssertEqual(ControlLayout.arrangement(titles: ["Reject", "Keep"], available: 210, sizeIndex: index("AX5")), .iconsOnly)
    }

    func testThePhotoKeepsItsShare() {
        for size in ControlLayout.sizeNames.indices {
            XCTAssertGreaterThanOrEqual(ControlLayout.minimumImageShare(sizeIndex: size), 0.4)
        }
    }

    // MARK: Selection never lands on a hidden single photo

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "F|\(n)") }

    func testSelectionMovesToTheVisibleBurstHoldingTheFrame() {
        // Burst [1,2,3] was split into a single [1] and a burst [2,3]; 1 was selected.
        let bursts = [(id: id(1), frames: [id(1)]), (id: id(2), frames: [id(2), id(3)]), (id: id(4), frames: [id(4), id(5)])]
        XCTAssertEqual(CullSelection.resolve(id(1), bursts: bursts, visible: [id(2), id(4)]), id(2))
        XCTAssertEqual(CullSelection.resolve(id(4), bursts: bursts, visible: [id(2), id(4)]), id(4))
        XCTAssertEqual(CullSelection.resolve(id(3), bursts: bursts, visible: [id(2), id(4)]), id(2))
        XCTAssertNil(CullSelection.resolve(nil, bursts: bursts, visible: [id(2)]))
        XCTAssertNil(CullSelection.resolve(id(1), bursts: [(id: id(1), frames: [id(1)])], visible: []))
    }

    // MARK: A photo is never "a near-duplicate of" itself

    func testNoSelfReferentialDuplicateCaption() {
        var why = CullWhy()
        why.duplicateOf = id(9)
        let text = CullExplainer.rejectReason(why, suggestion: .nearDuplicate, selfName: "R0003741") { _ in "R0003741" }
        XCTAssertNotNil(text)
        XCTAssertFalse(text!.contains("Near-duplicate of R0003741"))
        XCTAssertTrue(text!.contains("second copy"))
        let normal = CullExplainer.rejectReason(why, suggestion: .nearDuplicate, selfName: "R0003742") { _ in "R0003741" }
        XCTAssertEqual(normal, "Near-duplicate of R0003741, slightly softer.")
    }
}
