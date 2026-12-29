import XCTest
import UIKit
@testable import CameraTransfer

/// The device crash reports show the app out of address space (the Neural Engine had reserved 3 to 5 GB of it) with
/// little memory in use, which no footprint figure sees. Analysis now pauses when the address space is nearly used
/// up, the trail records it, a photo that ends the app twice is given up on, and a background launch that never
/// finished starting is reported as one. Synthetic data only.
final class AddressSpaceGateTests: XCTestCase {
    private func snapshot(mappedMB: UInt64, spanGB: UInt64? = nil, ane: Int = 0) -> AddressSpaceSnapshot {
        AddressSpaceSnapshot(mappedBytes: mappedMB << 20, spanBytes: spanGB.map { $0 << 30 }, threads: 100, neuralEngineThreads: ane)
    }

    // MARK: Limit

    func testLimitComesFromTheReportsAndTheCeiling() {
        XCTAssertEqual(AddressSpace.limitBytes(span: nil), 6_800 << 20, "below the 7.3 GB of the earliest failure")
        XCTAssertEqual(AddressSpace.limitBytes(span: 63 << 30), 6_800 << 20)
        XCTAssertEqual(AddressSpace.limitBytes(span: 8 << 30), (8 << 30) - (2_560 << 20), "a lower ceiling lowers it")
        XCTAssertEqual(AddressSpace.limitBytes(span: 4 << 30), 3 << 30, "never below 3 GB")
        XCTAssertEqual(AddressSpace.limitBytes(span: 1 << 30), 6_800 << 20, "a span smaller than the margin says nothing")
        XCTAssertFalse(AddressSpace.isNearlyFull(nil), "unknown counts as enough")
        XCTAssertFalse(AddressSpace.isNearlyFull(snapshot(mappedMB: 5_000)))
        XCTAssertTrue(AddressSpace.isNearlyFull(snapshot(mappedMB: 7_300)), "the earliest failure in the reports")
        XCTAssertTrue(AddressSpace.isNearlyFull(snapshot(mappedMB: 6_000, spanGB: 8)))
    }

    /// The real snapshot works and is cheap enough to take once per photo.
    func testSnapshotOfThisProcess() throws {
        let started = DispatchTime.now().uptimeNanoseconds
        let taken = try XCTUnwrap(AddressSpace.snapshot())
        let millis = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
        XCTAssertGreaterThan(taken.mappedBytes, 0)
        XCTAssertGreaterThan(taken.threads, 0)
        XCTAssertLessThanOrEqual(taken.neuralEngineThreads, taken.threads)
        print("ADDRSPACE mapped=\(taken.mappedMB)MB span=\(taken.spanBytes.map { "\($0 >> 20)MB" } ?? "unknown") threads=\(taken.threads) ane=\(taken.neuralEngineThreads) millis=\(millis)")
        XCTAssertLessThan(millis, 250)
        XCTAssertTrue(AddressSpace.logLine(taken).contains("MB mapped"))
    }

    // MARK: The gates

    func testGateChecksAtMostOnceASecondAndLogsOncePerEpisode() {
        let calls = Counter()
        let mapped = Counter()
        mapped.add(5_000)
        let lines = LockedLines()
        let gate = AddressSpaceGate(snapshot: { calls.add(1); return AddressSpaceSnapshot(mappedBytes: UInt64(mapped.value) << 20, spanBytes: nil, threads: 10, neuralEngineThreads: 0) },
                                    interval: 1, log: { lines.append($0) })
        XCTAssertFalse(gate.isNearlyFull(now: 100))
        XCTAssertFalse(gate.isNearlyFull(now: 100.5))
        XCTAssertEqual(calls.value, 1, "cached within a second")
        mapped.add(3_000)
        XCTAssertTrue(gate.isNearlyFull(now: 101.1))
        XCTAssertTrue(gate.isNearlyFull(now: 102.2))
        XCTAssertEqual(lines.all.count, 1, "one line for the episode")
        XCTAssertTrue(lines.all[0].contains("8,000 MB mapped"), lines.all[0])
        XCTAssertEqual(gate.lastSnapshot?.mappedMB, 8_000)
    }

    func testAnalysisPausesWhenAddressSpaceIsNearlyFullInFrontToo() async {
        XCTAssertTrue(AnalysisLoad.shouldPause(background: false, availableMB: 4_000, addressSpaceFull: true))
        XCTAssertTrue(AnalysisLoad.shouldPause(background: true, availableMB: 4_000, addressSpaceFull: true))
        XCTAssertFalse(AnalysisLoad.shouldPause(background: false, availableMB: 4_000, addressSpaceFull: false))
        let gate = AnalysisGate(limit: { 1 }, pauseNow: { AnalysisLoad.shouldPause(background: false, availableMB: 4_000, addressSpaceFull: true) },
                                waitForMemory: {})
        do {
            _ = try await gate.run { 1 }
            XCTFail("no photo starts")
        } catch {
            XCTAssertTrue(error is AnalysisPaused)
        }
    }

    func testHorizonDetectorDoesNotRunWhenAddressSpaceIsNearlyFull() {
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: 4_000, secondsSinceWarning: nil, background: false, addressSpaceFull: true))
        XCTAssertTrue(VisionFrameAnalyzer.horizonAllowed(availableMB: 4_000, secondsSinceWarning: nil, background: false, addressSpaceFull: false))
    }

    func testImageLayerIsNotMappedWhenAddressSpaceIsNearlyFull() {
        XCTAssertFalse(PhotoEditOriginal.layerMayLoadWhole(availableMB: 4_000, addressSpaceFull: true))
        XCTAssertTrue(PhotoEditOriginal.layerMayLoadWhole(availableMB: 4_000, addressSpaceFull: false))
    }

    // MARK: Trail version 2

    func testVersionTwoRecordCarriesTheAddressSpaceAndVersionOneIsStillRead() {
        var record = AnalysisTrailRecord(stage: .sharpness, width: 2048, height: 1536, bytes: 0, background: true,
                                         availableMB: 1_900, time: 1_800_000_000)
        record.mappedMB = 7_412
        record.threads = 171
        record.neuralEngineThreads = 157
        record.modelLoads = 5
        record.job = .overnight
        record.photoHash = 0xDEAD_BEEF_0123
        var bytes = [UInt8](repeating: 0, count: AnalysisTrailRecord.size)
        bytes.withUnsafeMutableBytes { record.write(to: $0.baseAddress!) }
        XCTAssertEqual(bytes.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) }, record)
        XCTAssertEqual(bytes[4], 2)
        XCTAssertTrue(record.line.contains("7,412 MB of address space used, 157 of 171 threads on the Neural Engine, 5 model loads"), record.line)
        // A changed byte in the new part is caught.
        var damaged = bytes
        damaged[45] ^= 1
        XCTAssertNil(damaged.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) })

        // Version 1 (an older build's record): bytes 0..<40, its checksum over 4..<36.
        var old = [UInt8](repeating: 0, count: AnalysisTrailRecord.size)
        old.withUnsafeMutableBytes { raw in
            let base = raw.baseAddress!
            base.storeBytes(of: UInt8(1), toByteOffset: 4, as: UInt8.self)
            base.storeBytes(of: AnalysisStage.decode.rawValue, toByteOffset: 5, as: UInt8.self)
            base.storeBytes(of: Int32(640).littleEndian, toByteOffset: 8, as: Int32.self)
            base.storeBytes(of: Int32(480).littleEndian, toByteOffset: 12, as: Int32.self)
            base.storeBytes(of: Int32(-1).littleEndian, toByteOffset: 24, as: Int32.self)
            var hash: UInt32 = 2_166_136_261
            for offset in 4..<36 { hash = (hash ^ UInt32(base.load(fromByteOffset: offset, as: UInt8.self))) &* 16_777_619 }
            base.storeBytes(of: hash.littleEndian, toByteOffset: 36, as: UInt32.self)
            base.storeBytes(of: AnalysisTrailRecord.magic.littleEndian, toByteOffset: 0, as: UInt32.self)
        }
        let read = old.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) }
        XCTAssertEqual(read?.stage, .decode)
        XCTAssertEqual(read?.width, 640)
        XCTAssertEqual(read?.mappedMB, 0)
        XCTAssertEqual(read?.job, .unknown)
    }

    func testSlotCarriesTheSnapshotJobAndModelLoadNote() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let trail = AnalysisTrail(url: folder.appendingPathComponent("trail.bin"))
        trail.availableMB = { nil }
        trail.addressSpace = { AddressSpaceSnapshot(mappedBytes: 7_000 << 20, spanBytes: nil, threads: 150, neuralEngineThreads: 120) }
        trail.modelLoads = { 3 }
        var during: AnalysisTrailRecord?
        var after: AnalysisTrailRecord?
        trail.run(job: .gaze, photoHash: 42) {
            trail.note(.subjectModel, width: 2048, height: 1365)
            _ = trail.whileLoadingModel { () -> Int in
                during = trail.leftovers().first
                return 1
            }
            after = trail.leftovers().first
        }
        XCTAssertEqual(during?.stage, .loadingModel)
        XCTAssertEqual(after?.stage, .subjectModel, "the stage that was running is noted again after the load")
        XCTAssertEqual(during?.mappedMB, 7_000)
        XCTAssertEqual(during?.neuralEngineThreads, 120)
        XCTAssertEqual(during?.modelLoads, 3)
        XCTAssertEqual(during?.job, .gaze)
        XCTAssertEqual(during?.photoHash, 42)
        XCTAssertTrue(trail.leftovers().isEmpty)
    }

    // MARK: A photo that keeps ending the app

    /// Simulated kills: the app ends twice with the same photo in progress; at the third run that photo is marked as
    /// not analysable for this version and the others are analysed.
    func testPhotoThatEndsTheAppTwiceIsGivenUpOn() async throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "crashloop-\(UUID().uuidString)"))
        let loop = AnalysisCrashLoop(defaults: defaults)
        let items = (0..<3).map { CullTestSupport.item("P\($0)", time: Double($0)) }
        let poison = items[1]
        let night = NightAnalysisStateStore(directory: folder)
        for attempt in 1...2 {
            var killed: AnalysisTrail? = AnalysisTrail(url: folder.appendingPathComponent("trail.bin"))
            killed!.addressSpace = { nil }
            let slot = try XCTUnwrap(killed!.begin(job: .cull, photoHash: AnalysisCrashLoop.hash(poison.analysisKey)))
            killed!.note(.foregroundMask, slot: slot)
            killed = nil
            let next = AnalysisTrail(url: folder.appendingPathComponent("trail.bin"))
            AnalysisTrail.reportAtLaunch(trail: next, night: night, crashLoop: loop) { _ in }
            XCTAssertEqual(loop.attempts(analysisKey: poison.analysisKey), attempt)
        }
        XCTAssertTrue(loop.shouldGiveUp(analysisKey: poison.analysisKey))
        XCTAssertFalse(loop.shouldGiveUp(analysisKey: items[0].analysisKey))
        XCTAssertNotEqual(AnalysisCrashLoop.hash("a"), AnalysisCrashLoop.hash("b"))
        XCTAssertNotEqual(AnalysisCrashLoop.hash(""), 0)

        let cache = CullAnalysisCache(directory: folder.appendingPathComponent("cache"))
        let analyzer = FakeAnalyzer()
        var pipeline = CullPipeline(source: FakeCullSource(items: items), analyzer: analyzer, cache: cache, config: CullConfig())
        pipeline.crashLoop = loop
        pipeline.concurrency = 1
        let failures = Counter()
        await pipeline.run(items: items) { failures.add($0.failures.count) }
        XCTAssertEqual(analyzer.calls, 2, "the other photos are analysed")
        XCTAssertEqual(failures.value, 1)
        XCTAssertEqual(cache.failures(forKeys: [poison.analysisKey])[poison.analysisKey], AnalysisCrashLoop.failureReason)
        XCTAssertEqual(loop.attempts(analysisKey: poison.analysisKey), 0, "its count goes once the failure is stored")
        // The next run: the stored failure keeps it from being tried, the others come from the cache.
        let again = FakeAnalyzer()
        await CullPipeline(source: FakeCullSource(items: items), analyzer: again, cache: cache, config: CullConfig()).run(items: items) { _ in }
        XCTAssertEqual(again.calls, 0)
    }

    // MARK: In front

    /// The test host is in front, so the app's background flag must say so. It used to stay "background" from
    /// launch until the app had left and come back once (the first activation posts no willEnterForeground), which
    /// made a foreground app run CPU-only, one photo at a time, without species identification.
    func testTheAppIsNotTakenForBackgroundAfterLaunch() async throws {
        try await Task.sleep(nanoseconds: 200_000_000)
        let state = await MainActor.run { UIApplication.shared.applicationState }
        try XCTSkipIf(state == .background, "the test host itself is in the background")
        XCTAssertFalse(BackgroundCompute.isBackground)
    }

    // MARK: Previous exit

    func testABackgroundLaunchThatNeverStartedIsReportedAsOne() throws {
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        var marker = LastRunMarker(launchedAt: t0, updatedAt: t0.addingTimeInterval(1), appVersion: "1.0 (1)", osVersion: "27.2",
                                   bootTime: t0.addingTimeInterval(-86_400), scene: .launching)
        marker.launchedInBackground = true
        marker.launchTask = "overnight analysis"
        let facts = LaunchFacts(appVersion: "1.0 (1)", osVersion: "27.2", bootTime: t0.addingTimeInterval(-86_400), now: t0.addingTimeInterval(600))
        let exit = try XCTUnwrap(PreviousExitDecision.decide(previous: marker, openJobs: [], facts: facts))
        XCTAssertTrue(exit.line.hasPrefix("The app was closed by iOS while it was starting in the background for the overnight analysis."), exit.line)
        XCTAssertFalse(exit.line.contains("foreground"))
        marker.launchedInBackground = false
        let front = try XCTUnwrap(PreviousExitDecision.decide(previous: marker, openJobs: [], facts: facts))
        XCTAssertTrue(front.line.contains("in the foreground"), front.line)
        // A marker saved by an older build (no such fields) still decodes.
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(marker)) as! [String: Any]
        json["launchedInBackground"] = nil
        json["launchTask"] = nil
        json["mappedMB"] = nil
        let decoded = try JSONDecoder().decode(LastRunMarker.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.launchedInBackground)
    }
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
