import XCTest
@testable import CameraTransfer

/// Every status the Import screen can show, over many consistent random states: the numbers it says
/// are true (never "7 of 5", never negative, a bar within 0...1), and the claims about the card hold.
final class ImportStatusPropertyTests: XCTestCase {
    /// SplitMix64: the same states on every run.
    private struct Seeded {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ range: ClosedRange<Int>) -> Int {
            guard range.upperBound > range.lowerBound else { return range.lowerBound }
            return range.lowerBound + Int(next() % UInt64(range.upperBound - range.lowerBound + 1))
        }
        mutating func bool() -> Bool { next() % 2 == 0 }
    }

    private func randomInput(_ r: inout Seeded) -> ImportStatusInput {
        var input = ImportStatusInput(cardName: "CARD_A")
        let stages: [ImportStatusInput.Stage] = [.idle, .checking, .running, .ended, .unfinished]
        input.stage = stages[r.int(0...4)]
        input.total = r.int(0...40)
        input.added = r.int(0...input.total)
        input.failed = r.int(0...(input.total - input.added))
        input.copied = r.int(input.added...input.total)
        input.newlyAdded = r.int(0...input.added)
        input.newlyAddedVideos = r.int(0...input.newlyAdded)
        input.rawCheckPending = r.int(0...2)
        input.rawUnconfirmed = r.bool() ? 0 : r.int(0...input.added)
        input.failedKept = r.int(0...input.failed)
        input.alreadyInPhotos = r.int(0...input.added)
        input.needCard = r.bool() ? nil : r.int(0...(input.total - input.added))
        input.cardNeeded = r.bool() ? 0 : r.int(0...input.total)
        input.notImported = r.bool() ? 0 : r.int(0...5)
        input.incompleteListing = r.bool() ? nil : r.int(0...99)
        input.cardConnected = r.bool()
        input.cardFinished = r.bool()
        input.stagedOnly = r.bool()
        input.ended = r.int(0...5) == 0
        input.notRecorded = r.bool() ? 0 : r.int(0...input.newlyAdded)
        input.cardShowsNone = r.int(0...4) == 0
        input.listFailure = r.int(0...9) == 0 ? "It stopped." : nil
        let causes: [ImportStatusInput.PauseCause?] = [nil, .you, .iOS, .appClosed, .disconnected,
                                                       .storage(needed: 2_000_000, free: 1_000_000), .photosAccess,
                                                       .folderAccess, .notListed, .waiting, .stopped]
        input.pauseCause = causes[r.int(0...(causes.count - 1))]
        if r.bool() { input.exclusions = ImportExclusions(alreadyInPhotos: r.int(0...3), couldntCheck: r.int(0...1), unreadable: r.int(0...1)) }
        input.timeLine = r.bool() ? "About 4 min left" : nil
        return input
    }

    /// Every "A of B" in `text`, as numbers.
    private func ofPairs(_ text: String) -> [(Int, Int)] {
        let pattern = try! NSRegularExpression(pattern: "([0-9][0-9,]*) of ([0-9][0-9,]*)")
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { match in
            guard let a = Range(match.range(at: 1), in: text), let b = Range(match.range(at: 2), in: text),
                  let first = Int(text[a].replacingOccurrences(of: ",", with: "")),
                  let second = Int(text[b].replacingOccurrences(of: ",", with: "")) else { return nil }
            return (first, second)
        }
    }

    func testEveryStatusSaysTrueNumbersAndNeverClaimsTheCardIsSafeWhenItIsNot() {
        var r = Seeded(state: 20_261_227)
        for round in 0..<20_000 {
            let input = randomInput(&r)
            guard let block = ImportStatusWording.block(input) else { continue }
            let all = ([block.title, block.count, block.line, block.cardDoneLine, block.cardKeepLine].compactMap { $0 } + block.sentences)
                .joined(separator: " | ")
            let context = "round \(round): \(all)"
            if let fraction = block.fraction { XCTAssertTrue((0...1).contains(fraction), context) }
            XCTAssertNil(all.range(of: "-[0-9]", options: .regularExpression), "a negative number: \(context)")
            for (a, b) in ofPairs(all) { XCTAssertLessThanOrEqual(a, b, "\"\(a) of \(b)\": \(context)") }
            if block.cardDoneLine != nil {
                XCTAssertEqual(max(input.cardNeeded, input.needCard ?? 0), 0, "copied claim while photos are only on the card: \(context)")
                XCTAssertNil(input.incompleteListing, "copied claim with an incomplete list: \(context)")
                XCTAssertEqual(input.notImported, 0, "copied claim with files no import took: \(context)")
            }
            if input.incompleteListing != nil, input.listFailure == nil {
                XCTAssertNotEqual(block.status, .nothingNew, context)
                XCTAssertFalse(block.title.contains("not found"), context)
            }
            if block.status == .done { XCTAssertEqual(input.notRecorded, 0, "Done while the record is missing: \(context)") }
            if let note = ImportNotificationWording.content(card: "CARD_A", block: block, input: input) {
                let text = note.title + " | " + note.body
                XCTAssertNil(text.range(of: "-[0-9]", options: .regularExpression), "notification: \(text)")
                for (a, b) in ofPairs(text) { XCTAssertLessThanOrEqual(a, b, "notification \"\(a) of \(b)\": \(text) / \(context)") }
                if block.status == .needsYou, input.pauseCause == nil {
                    XCTAssertFalse(note.body.contains("stopped"), "nothing stopped this run: \(text) / \(context)")
                }
            }
        }
    }
}
