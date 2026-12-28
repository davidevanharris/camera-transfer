import XCTest
@testable import CameraTransfer

/// Clearing a mark ("Undecided", "Forget all decisions") travels between devices like a mark: a clear made
/// later wins over an older mark, a mark made later wins over an older clear, and nothing is ever deleted.
/// Two simulated devices; synthetic data only.
final class ResultsClearsTests: XCTestCase {
    private var devices: [SimulatedDevice] = []

    override func tearDown() {
        devices.forEach { $0.remove() }
        devices = []
        super.tearDown()
    }

    private func device(_ name: String, clock: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> SimulatedDevice {
        let made = SimulatedDevice(name, clock: clock)
        devices.append(made)
        return made
    }

    private let shot1 = ResultsSamples.file(1)
    private let shot2 = ResultsSamples.file(2)
    private let shot3 = ResultsSamples.file(3)

    /// Both devices have the photos (analysed) and the iPad has the iPhone's marks.
    private func pair(_ shots: [CullContentID]) -> (phone: SimulatedDevice, pad: SimulatedDevice) {
        let phone = device("phone")
        let pad = device("pad")
        for shot in shots {
            phone.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue)
            pad.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue)
        }
        return (phone, pad)
    }

    func testSettingAMarkBackToUndecidedClearsItOnTheOtherDevice() {
        let (phone, pad) = pair([shot1])
        phone.mark(.keep, [shot1])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .keep)
        phone.advance(30)
        phone.mark(.undecided, [shot1])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .undecided, "the later clear wins")
        // And the iPad does not send the old mark back.
        phone.receive(pad.export())
        XCTAssertEqual(phone.decisions.decision(for: shot1), .undecided, "the clear is not undone by the other device")
    }

    func testAnOlderClearNeverRemovesANewerMark() {
        let (phone, pad) = pair([shot1])
        phone.mark(.keep, [shot1])
        phone.advance(5)
        phone.mark(.undecided, [shot1])
        pad.advance(60)
        pad.mark(.reject, [shot1])  // later than the iPhone's clear
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .reject)
        phone.receive(pad.export())
        XCTAssertEqual(phone.decisions.decision(for: shot1), .reject, "the newer mark wins over the older clear")
    }

    func testAMarkMadeAfterSeeingAClearWinsEvenWithASlowClock() {
        let phone = device("phone", clock: Date(timeIntervalSince1970: 1_800_000_000))
        let pad = device("pad", clock: Date(timeIntervalSince1970: 1_800_000_000 - 86_400))
        for d in [phone, pad] { d.cache.store(ResultsSamples.analysis(), forKey: shot1.rawValue) }
        phone.mark(.keep, [shot1])
        phone.advance(1)
        phone.mark(.undecided, [shot1])
        pad.receive(phone.export())
        pad.mark(.reject, [shot1])  // after the clear arrived, with a clock a day behind
        phone.receive(pad.export())
        XCTAssertEqual(phone.decisions.decision(for: shot1), .reject)
    }

    func testForgetAllDecisionsTravelsAndIsNotUndoneByTheOtherDevice() {
        let (phone, pad) = pair([shot1, shot2, shot3])
        phone.mark(.keep, [shot1, shot2])
        phone.mark(.reject, [shot3])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.count, 3)
        phone.advance(60)
        phone.decisions.clearAll()
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.count, 0, "forgotten on the iPad too")
        phone.receive(pad.export())
        XCTAssertEqual(phone.decisions.count, 0, "and the iPad does not send them back")
        for shot in [shot1, shot2, shot3] { XCTAssertNotNil(pad.cache.analysis(forKey: shot.rawValue), "no result is deleted") }
    }

    func testUndoOfForgetAllPutsTheMarksBackOnBothDevices() {
        let (phone, pad) = pair([shot1, shot2])
        phone.mark(.keep, [shot1])
        phone.mark(.reject, [shot2])
        let snapshot = phone.decisions.snapshot()
        phone.advance(10)
        phone.decisions.clearAll()
        pad.receive(phone.export())
        phone.advance(10)
        phone.decisions.restore(snapshot)
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .keep)
        XCTAssertEqual(pad.decisions.decision(for: shot2), .reject)
    }

    func testDecisionsForgottenAfterTheFilesWereDeletedAreNotClearedElsewhere() {
        // Finish on the iPhone removed the rejected files and forgot their marks: the iPad keeps its Reject.
        let (phone, pad) = pair([shot1])
        phone.mark(.reject, [shot1])
        pad.receive(phone.export())
        phone.advance(30)
        phone.decisions.forget([shot1])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .reject)
    }

    func testAClearNeverDeletesAPhotoOrAResult() {
        let (phone, pad) = pair([shot1, shot2])
        pad.mark(.reject, [shot1, shot2])
        phone.receive(pad.export())
        phone.advance(30)
        phone.mark(.undecided, [shot1])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .undecided)
        XCTAssertEqual(pad.decisions.decision(for: shot2), .reject, "only the cleared photo changes")
        XCTAssertEqual(pad.cache.count, 2)
    }

    func testThreeDevicesConvergeWithClearsWhateverTheOrder() {
        let a = device("a")
        let b = device("b")
        let c = device("c")
        let shots = (60..<66).map(ResultsSamples.file)
        for d in [a, b, c] { for shot in shots { d.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue) } }
        a.mark(.keep, Array(shots.prefix(4)))
        b.receive(a.export())
        c.receive(a.export())
        b.advance(5); b.mark(.undecided, [shots[0], shots[1]])
        c.advance(9); c.mark(.reject, [shots[1]]); c.mark(.undecided, [shots[2]])
        a.advance(2); a.mark(.reject, [shots[4]])
        b.receive(c.export()); c.receive(a.export()); a.receive(b.export()); c.receive(b.export()); b.receive(a.export())
        a.receive(c.export())
        let marks = [a, b, c].map { $0.decisions.snapshot() }
        XCTAssertEqual(marks[0], marks[1])
        XCTAssertEqual(marks[1], marks[2])
        XCTAssertNil(marks[0][shots[0].rawValue], "cleared on b, later than a's keep")
        XCTAssertEqual(marks[0][shots[1].rawValue], .reject, "c's reject is later than b's clear")
        XCTAssertNil(marks[0][shots[2].rawValue])
        XCTAssertEqual(marks[0][shots[3].rawValue], .keep)
        XCTAssertEqual(marks[0][shots[4].rawValue], .reject)
    }
    // MARK: A mark made here while an import runs

    func testAnArrivingMarkNeverOverwritesAMarkMadeHereMeanwhile() {
        let store = CullDecisionStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("clears-\(UUID().uuidString)"))
        store.set(.keep, for: [shot1])  // the person's mark, made after the import read "undecided"
        let applied = store.set([shot1: .reject, shot2: .reject], ifStill: [shot1: .undecided])
        XCTAssertEqual(applied, [shot2: .reject])
        XCTAssertEqual(store.decision(for: shot1), .keep, "the person's newer mark stays")
        XCTAssertEqual(store.decision(for: shot2), .reject)
        XCTAssertTrue(store.set([shot2: .reject], ifStill: [shot2: .reject]).isEmpty, "no change, no notice")
    }

    func testTheWordsAfterAnImportSayWhatWasCleared() {
        let (phone, pad) = pair([shot1, shot2, shot3])
        phone.mark(.keep, [shot1, shot2])
        pad.receive(phone.export())
        phone.advance(30)
        phone.mark(.undecided, [shot1, shot2])
        phone.mark(.reject, [shot3])
        let summary = pad.receive(phone.export())
        XCTAssertEqual(summary.cleared, 2)
        XCTAssertEqual(summary.decisions, 1)
        XCTAssertEqual(ResultsSyncWording.added(summary, locale: Locale(identifier: "en_US")),
                       "1 decision added from your other device. 2 marks cleared on your other device are cleared here too.")
        // A clear for a photo never marked here says nothing.
        let other = device("other")
        let quiet = other.receive(phone.export())
        XCTAssertEqual(quiet.cleared, 0)
    }

    func testAMarksArrivedNoticeNamesTheStoreThatChanged() {
        let (phone, pad) = pair([shot1])
        phone.mark(.keep, [shot1])
        let notice = expectation(forNotification: ResultsLocalEngine.marksArrived, object: pad.decisions)
        pad.receive(phone.export())
        wait(for: [notice], timeout: 2)
    }
}
