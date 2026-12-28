import XCTest
@testable import CameraTransfer

/// Per-group choices (Treat as, stack or normal, stack option) are stored under the frame that was the group's
/// first when the choice was made; they must still apply when a regroup moves that frame inside its group.
final class BurstEditsRegroupTests: XCTestCase {
    private func id(_ name: String) -> CullContentID { CullTestSupport.item(name, time: 0).id }

    /// Two bursts of three frames, ten minutes apart.
    private func items() -> [CullItem] {
        var list: [CullItem] = []
        for b in 0..<2 {
            for f in 0..<3 {
                list.append(CullTestSupport.item("B\(b)F\(f)", time: 1_700_000_000 + Double(b) * 600 + Double(f) * 0.1))
            }
        }
        return list
    }

    private func regroup(_ items: [CullItem], edits: BurstEdits) -> [CullBurstState] {
        CullRegrouper.compute(CullRegroupInput(items: items, analyses: [:], failed: [], burstEdits: edits,
                                               config: CullConfig(), taste: nil, defaultStackOption: .resultAndBest))
    }

    func testAChoiceFollowsItsFrameWhenAnEarlierFrameJoinsTheGroup() {
        let list = items()
        var edits = BurstEdits()
        let second = list.filter { $0.id.rawValue.contains("B1") }.map(\.id)
        edits.setSubjectKind(.animal, for: second)
        edits.setStack(false, for: second)
        // The second burst is joined to the first: its first frame is no longer the group's first.
        edits.joinBefore.insert(second[0])
        let groups = regroup(list, edits: edits)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].kind?.kind, .animal, "Treat as still applies after the merge")
        XCTAssertEqual(groups[0].kind?.source, .you)
        XCTAssertNil(groups[0].stack, "Treat as normal burst still applies")
        XCTAssertEqual(edits.subjectKind(for: groups[0].frameIDs), .animal)
        XCTAssertEqual(edits.stackChoice(for: groups[0].frameIDs), false)
    }

    func testTheEarliestFramesChoiceWinsAndSettingAChoiceClearsTheGroups() {
        let frames = ["a", "b", "c", "d"].map(id)
        var edits = BurstEdits()
        edits.subjectKinds[frames[2]] = .animal
        edits.subjectKinds[frames[1]] = .person
        edits.stackOptions[frames[3]] = .keepAll
        edits.forceStack.insert(frames[3])
        XCTAssertEqual(edits.subjectKind(for: frames), .person, "the earliest frame carrying one")
        XCTAssertEqual(edits.stackOption(for: frames), .keepAll)
        XCTAssertEqual(edits.stackChoice(for: frames), true)

        // Back to automatic: no frame of the group keeps an older choice that would come back.
        edits.setSubjectKind(nil, for: frames)
        edits.setStack(nil, for: frames)
        edits.setStackOption(nil, for: frames)
        XCTAssertNil(edits.subjectKind(for: frames))
        XCTAssertNil(edits.stackChoice(for: frames))
        XCTAssertNil(edits.stackOption(for: frames))

        // A new choice is stored once, under the group's first frame.
        edits.setSubjectKind(.animal, for: frames)
        XCTAssertEqual(edits.subjectKinds, [frames[0]: .animal])
    }

    func testAChoiceStaysWithTheHalfThatKeepsItsFrameAfterASplit() {
        let list = items()
        let first = list.filter { $0.id.rawValue.contains("B0") }.map(\.id)
        var edits = BurstEdits()
        edits.setSubjectKind(.animal, for: first)
        edits.breakBefore.insert(first[2])
        let groups = regroup(list, edits: edits)
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].kind?.kind, .animal)
        XCTAssertNotEqual(groups[1].kind?.source, .you, "the split-off half is automatic")
    }
}
