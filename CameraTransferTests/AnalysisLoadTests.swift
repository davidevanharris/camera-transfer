import XCTest
@testable import CameraTransfer

/// Device words, the analysis time question, the concurrency choice and the throttle. Pure, no Photos.
final class AnalysisLoadTests: XCTestCase {
    func testDeviceWord() {
        XCTAssertEqual(DeviceWords.word(idiom: .pad), "iPad")
        XCTAssertEqual(DeviceWords.word(idiom: .phone), "iPhone")
        XCTAssertEqual(DeviceWords.word(idiom: .unspecified), "iPhone")
    }

    func testConcurrencyFollowsCoresHeatAndLowPower() {
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 6, thermal: .nominal, lowPower: false), 3)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 16, thermal: .nominal, lowPower: false), 4)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 2, thermal: .nominal, lowPower: false), 2)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 6, thermal: .fair, lowPower: false), 2)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 6, thermal: .serious, lowPower: false), 1)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 6, thermal: .nominal, lowPower: true), 1)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 16, thermal: .nominal, lowPower: true), 2)
        XCTAssertEqual(AnalysisLoad.concurrency(cores: 0, thermal: .critical, lowPower: true), 1)
    }

    func testRerankInterval() {
        XCTAssertEqual(AnalysisLoad.rerankInterval(lastRankSeconds: 0.2, analysing: true), 4)
        XCTAssertEqual(AnalysisLoad.rerankInterval(lastRankSeconds: 3, analysing: true), 12)
        XCTAssertEqual(AnalysisLoad.rerankInterval(lastRankSeconds: 100, analysing: true), 30)
        XCTAssertEqual(AnalysisLoad.rerankInterval(lastRankSeconds: .nan, analysing: true), 4)
        XCTAssertEqual(AnalysisLoad.rerankInterval(lastRankSeconds: 3, analysing: false), 1.5)
    }

    func testThrottle() {
        var throttle = Throttle(interval: 1)
        let t = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(throttle.allow(t))
        XCTAssertFalse(throttle.allow(t.addingTimeInterval(0.4)))
        XCTAssertTrue(throttle.allow(t.addingTimeInterval(1.0)))
        XCTAssertFalse(throttle.allow(t.addingTimeInterval(1.5)))
    }

    func testEstimateWithoutAMeasurementIsSlowAndARange() {
        XCTAssertEqual(AnalysisEstimate.rangeText(photos: 19_262, measured: nil), "Roughly 2.5 to 5.5 hours")
        XCTAssertEqual(AnalysisEstimate.rangeText(photos: 100, measured: nil), "Roughly 5 minutes")
    }

    func testEstimateWithAMeasurement() {
        // 2 seconds a photo, 1,000 photos: 2,000 s; 0.8x to 1.4x = 1,600 s to 2,800 s.
        XCTAssertEqual(AnalysisEstimate.rangeText(photos: 1_000, measured: 2), "Roughly 30 to 50 minutes")
        XCTAssertEqual(AnalysisEstimate.duration(61), "5 minutes")
        XCTAssertEqual(AnalysisEstimate.duration(3_600), "1 hour")
        XCTAssertEqual(AnalysisEstimate.duration(3_601), "1.5 hours")
        XCTAssertEqual(AnalysisEstimate.duration(7_200), "2 hours")
    }

    func testEstimateHugeAndOddCountsDoNotCrash() {
        XCTAssertFalse(AnalysisEstimate.rangeText(photos: Int.max, measured: 1e300).isEmpty)
        XCTAssertFalse(AnalysisEstimate.rangeText(photos: -5, measured: .infinity).isEmpty)
        XCTAssertEqual(AnalysisEstimate.duration(.nan), "5 minutes")
    }

    func testRunningAverage() {
        XCTAssertNil(AnalysisEstimate.updated(rate: nil, weight: 0, seconds: 10, photos: 5), "too few photos to learn from")
        let first = AnalysisEstimate.updated(rate: nil, weight: 0, seconds: 100, photos: 100)
        XCTAssertEqual(first?.rate ?? 0, 1, accuracy: 0.0001)
        let second = AnalysisEstimate.updated(rate: 1, weight: 100, seconds: 300, photos: 100)
        XCTAssertEqual(second?.rate ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(second?.weight ?? 0, 200, accuracy: 0.0001)
        let capped = AnalysisEstimate.updated(rate: 1, weight: 1_000_000, seconds: 100, photos: 100)
        XCTAssertEqual(capped?.weight ?? 0, AnalysisEstimate.maxWeight, accuracy: 0.0001)
        let suite = UserDefaults(suiteName: "AnalysisLoadTests")!
        suite.removePersistentDomain(forName: "AnalysisLoadTests")
        XCTAssertNil(AnalysisEstimate.storedRate(suite))
        AnalysisEstimate.record(seconds: 100, photos: 100, defaults: suite)
        XCTAssertEqual(AnalysisEstimate.storedRate(suite) ?? 0, 1, accuracy: 0.0001)
        suite.removePersistentDomain(forName: "AnalysisLoadTests")
    }

    // MARK: Memory

    func testFewerPhotosAtOnceWhenMemoryIsShort() {
        XCTAssertEqual(AnalysisLoad.memoryLimited(4, availableMB: nil), 4, "iOS does not say: unchanged")
        XCTAssertEqual(AnalysisLoad.memoryLimited(4, availableMB: 6000), 4)
        XCTAssertEqual(AnalysisLoad.memoryLimited(4, availableMB: 1500), 2)
        XCTAssertEqual(AnalysisLoad.memoryLimited(1, availableMB: 1500), 1)
        XCTAssertEqual(AnalysisLoad.memoryLimited(4, availableMB: 800), 1)
        XCTAssertEqual(AnalysisLoad.memoryLimited(0, availableMB: 6000), 1, "never below one")
        XCTAssertEqual(AnalysisLoad.memoryLimited(0, availableMB: 10), 1)
    }

    func testANewPhotoWaitsOnlyWhenMemoryIsNearlyGone() {
        XCTAssertFalse(AnalysisLoad.shouldWaitForMemory(availableMB: nil))
        XCTAssertFalse(AnalysisLoad.shouldWaitForMemory(availableMB: 900))
        XCTAssertTrue(AnalysisLoad.shouldWaitForMemory(availableMB: 200))
    }

    func testWaitingForMemoryReturnsAtOnceWhenThereIsEnough() async {
        let started = Date()
        await AnalysisLoad.waitForMemory(limit: 5)
        // The Simulator does not report free memory, and a test host has plenty: no wait either way.
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testTheRunNoteCarriesFreeMemory() {
        XCTAssertEqual(RunBreadcrumb.withMemory("12 of 90", availableMB: 640.4), "12 of 90, 640 MB of memory free")
        XCTAssertEqual(RunBreadcrumb.withMemory("12 of 90", availableMB: nil), "12 of 90")
    }
}
