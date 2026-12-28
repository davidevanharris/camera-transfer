import XCTest
@testable import CameraTransfer

/// Clears (marks taken back) are not kept for ever: once older than a year and seen by every device whose
/// results were ever read, they are let go, and nothing comes back. Synthetic data, simulated devices.
final class ResultsClearPruningTests: XCTestCase {
    private var devices: [SimulatedDevice] = []

    override func tearDown() {
        devices.forEach { $0.remove() }
        devices = []
        super.tearDown()
    }

    private func device(_ name: String, shots: [CullContentID]) -> SimulatedDevice {
        let made = SimulatedDevice(name)
        for shot in shots { made.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue) }
        devices.append(made)
        return made
    }

    private let shot1 = ResultsSamples.file(1)
    /// Only on the iPhone: on the iPad its results wait in the inbox.
    private let shot9 = ResultsSamples.file(9)
    private let year: TimeInterval = 365 * 86_400

    private func key(_ shot: CullContentID) -> String { ResultsPhotoKey.file(shot)! }

    /// What sync would have written for these exports: each device's marks part and analysis shards.
    private func sent(_ exports: ResultsDocument...) -> [ResultsDocument] {
        exports.flatMap { export in ResultsSyncPart.allCases.map { $0.slice(of: export) } }
    }

    func testAClearEveryDeviceHasIsLetGoAfterAYearAndNothingComesBack() {
        let phone = device("phone", shots: [shot1, shot9])
        let pad = device("pad", shots: [shot1])
        phone.mark(.keep, [shot1, shot9])
        pad.receive(phone.export())
        phone.advance(60)
        phone.mark(.undecided, [shot1, shot9])
        pad.receive(phone.export())
        phone.receive(pad.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .undecided)
        XCTAssertEqual(pad.export().decisions[key(shot9)]?.isClear, true, "waiting in the iPad's inbox")

        // A young clear is kept.
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export())), 0)
        phone.advance(year + 86_400)
        pad.advance(year + 86_400)
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export())), 2)
        XCTAssertNil(phone.export().decisions[key(shot1)])
        XCTAssertNil(phone.export().decisions[key(shot9)])
        // The iPad has not let go yet and sends its old clears: not taken in again, nothing changes.
        let summary = phone.receive(pad.export())
        XCTAssertTrue(summary.addedNothing)
        XCTAssertNil(phone.export().decisions[key(shot1)], "no ping-pong")
        XCTAssertEqual(pad.engine.pruneNow(seen: sent(phone.export())), 2)
        XCTAssertNil(pad.export().decisions[key(shot1)])
        XCTAssertNil(pad.export().decisions[key(shot9)], "gone from the inbox too")
        // Both ways again: no mark appears anywhere.
        pad.receive(phone.export())
        phone.receive(pad.export())
        for d in [phone, pad] { XCTAssertEqual(d.decisions.decision(for: shot1), .undecided) }
        XCTAssertEqual(phone.decisions.decision(for: shot9), .undecided)
        XCTAssertTrue(phone.export().decisions.isEmpty && pad.export().decisions.isEmpty)
    }

    func testADeviceThatHasNotSeenTheClearKeepsItAndThenGetsIt() {
        let phone = device("phone", shots: [shot1])
        let pad = device("pad", shots: [shot1])
        let old = device("old-ipad", shots: [shot1])
        phone.mark(.keep, [shot1])
        pad.receive(phone.export())
        old.receive(phone.export())
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export(), old.export())), 0, "both now known")
        // The old iPad stays in a drawer; the mark is cleared.
        phone.advance(60)
        phone.mark(.undecided, [shot1])
        pad.receive(phone.export())
        for d in [phone, pad, old] { d.advance(2 * year) }
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export())), 0, "the old iPad was not read")
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export(), old.export())), 0, "the old iPad still has the older Keep")
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export()) + [old.withoutMarks]), 0, "its marks were not read")
        // It comes back: the two-year-old clear still takes back its older mark.
        old.receive(phone.export())
        XCTAssertEqual(old.decisions.decision(for: shot1), .undecided)
        XCTAssertEqual(phone.engine.pruneNow(seen: sent(pad.export(), old.export())), 1)
        pad.engine.pruneNow(seen: sent(phone.export(), old.export()))
        old.engine.pruneNow(seen: sent(phone.export(), pad.export()))
        for d in [phone, pad, old] {
            for other in [phone, pad, old] where other !== d { d.receive(other.export()) }
            XCTAssertEqual(d.decisions.decision(for: shot1), .undecided, d.device)
            XCTAssertNil(d.export().decisions[key(shot1)], d.device)
        }
    }

    func testMarksAndNewerEntriesAreNeverLetGo() {
        let phone = device("phone", shots: [shot1, shot9])
        let pad = device("pad", shots: [shot1, shot9])
        phone.mark(.reject, [shot1])
        phone.mark(.keep, [shot9])
        phone.advance(5)
        phone.mark(.undecided, [shot9])
        pad.receive(phone.export())
        pad.advance(2 * year)
        pad.mark(.keep, [shot9])  // later than the clear
        phone.receive(pad.export())
        phone.advance(2 * year)
        pad.engine.pruneNow(seen: sent(phone.export()))
        phone.engine.pruneNow(seen: sent(pad.export()))
        for d in [phone, pad] {
            XCTAssertEqual(d.decisions.decision(for: shot1), .reject, "an old mark is never pruned")
            XCTAssertEqual(d.decisions.decision(for: shot9), .keep)
            XCTAssertEqual(d.export().decisions[key(shot1)]?.known, .reject)
        }
    }
}

private extension SimulatedDevice {
    /// The device's analysis shards only (as when its marks file is not downloaded yet).
    var withoutMarks: ResultsDocument {
        var copy = ResultsSyncPart.analysis(shard: 0).slice(of: export())
        copy.analyses = export().analyses
        return copy
    }
}

/// A mark the person makes in the moment between another device's mark being saved here and its time
/// being recorded keeps its own (later) time, so it is not undone by the next sync.
final class ResultsLedgerRaceTests: XCTestCase {
    func testAMarkMadeDuringAnImportKeepsItsOwnTime() {
        let pad = SimulatedDevice("race-pad")
        defer { pad.remove() }
        let shot = ResultsSamples.file(4)
        // Another device's Keep is saved here: no time of this device's is recorded for it.
        pad.decisions.set([shot: .keep], ifStill: [:])
        XCTAssertNil(pad.ledger.stamp(for: shot), "a mark from another device is not stamped as this device's")
        // The person rejects it right then; the import records the other device's (older) time after.
        pad.mark(.reject, [shot])
        let mine = pad.ledger.stamp(for: shot)!
        pad.ledger.setExact([shot: .init(at: mine.at - 5_000, by: "phone")])
        XCTAssertEqual(pad.ledger.stamp(for: shot), mine, "the later mark keeps its time")
        XCTAssertEqual(pad.export().decisions[ResultsPhotoKey.file(shot)!]?.known, .reject)
        // An exact time that is later or equal is taken as before.
        pad.ledger.setExact([shot: .init(at: mine.at + 1, by: "phone")])
        XCTAssertEqual(pad.ledger.stamp(for: shot)?.by, "phone")
    }
}
