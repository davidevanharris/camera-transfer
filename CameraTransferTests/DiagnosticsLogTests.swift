import XCTest
@testable import CameraTransfer

final class PreviousExitDecisionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private lazy var boot = t0.addingTimeInterval(-86_400)

    private func marker(_ scene: AppScene, running: [String] = [], memory: Int? = 900) -> LastRunMarker {
        LastRunMarker(launchedAt: t0.addingTimeInterval(-840), updatedAt: t0, appVersion: "2.8 (431)", osVersion: "26.2",
                      bootTime: boot, scene: scene, screen: "Import", running: running, availableMemoryMB: memory,
                      thermal: "fair", lowPower: true)
    }

    private func facts(app: String = "2.8 (431)", os: String = "26.2", boot: Date? = nil) -> LaunchFacts {
        LaunchFacts(appVersion: app, osVersion: os, bootTime: boot ?? self.boot, now: t0.addingTimeInterval(3_600))
    }

    private func decide(_ previous: LastRunMarker?, jobs: [String] = [], facts: LaunchFacts? = nil) -> PreviousExit? {
        PreviousExitDecision.decide(previous: previous, openJobs: jobs, facts: facts ?? self.facts())
    }

    func testFirstRunSaysNothing() {
        XCTAssertNil(decide(nil))
    }

    func testSuspendedThenEndedInTheBackgroundIsNormal() throws {
        let exit = try XCTUnwrap(decide(marker(.background)))
        XCTAssertEqual(exit.kind, .backgroundIdle)
        XCTAssertFalse(exit.isUnexpected)
        XCTAssertFalse(exit.line.contains("crash"))
    }

    func testEndedInTheBackgroundWhileAJobRan() throws {
        let exit = try XCTUnwrap(decide(marker(.background, running: ["importing"])))
        XCTAssertEqual(exit.kind, .backgroundWhileRunning)
        XCTAssertTrue(exit.isUnexpected)
        XCTAssertTrue(exit.line.hasPrefix("The app was closed by iOS while the import was running in the background."), exit.line)
        XCTAssertTrue(exit.line.contains("Free memory 900 MB"), exit.line)
        XCTAssertTrue(exit.line.contains("Low Power Mode on"), exit.line)
        XCTAssertTrue(exit.line.contains("14 min after launch"), exit.line)
    }

    func testOpenBreadcrumbsCountAsRunning() throws {
        // A job that started after the last scene change is known from its breadcrumb.
        let exit = try XCTUnwrap(decide(marker(.active), jobs: ["cullingAnalysis", "libraryAnalysis"]))
        XCTAssertEqual(exit.kind, .foreground)
        XCTAssertTrue(exit.line.contains("while the photo analysis and Library Analysis was running in the foreground"), exit.line)
    }

    func testOnScreenEnding() throws {
        let exit = try XCTUnwrap(decide(marker(.active, running: ["editor"])))
        XCTAssertEqual(exit.kind, .foreground)
        XCTAssertTrue(exit.isUnexpected)
        XCTAssertTrue(exit.line.contains("the editor was running in the foreground"), exit.line)
        XCTAssertTrue(exit.line.contains("Screen: Import."), exit.line)
    }

    func testLowMemoryOnScreenPointsAtMemory() throws {
        var previous = marker(.active, memory: 80)
        let exit = try XCTUnwrap(decide(previous))
        XCTAssertTrue(exit.line.contains("too much memory"), exit.line)
        previous = marker(.active, memory: 2_000)
        previous.lastMemoryWarning = t0.addingTimeInterval(-20)
        let warned = try XCTUnwrap(decide(previous))
        XCTAssertTrue(warned.line.contains("too much memory"), warned.line)
        XCTAssertTrue(warned.line.contains("memory warning 20 s before"), warned.line)
        // An old warning does not count.
        previous.lastMemoryWarning = t0.addingTimeInterval(-600)
        XCTAssertFalse(try XCTUnwrap(decide(previous)).line.contains("too much memory"))
    }

    func testNormalUpdateAndRestart() throws {
        var previous = marker(.active)
        previous.endedNormally = true
        XCTAssertEqual(decide(previous)?.kind, .normal)
        XCTAssertEqual(decide(marker(.active), facts: facts(app: "2.9 (440)"))?.kind, .updated)
        XCTAssertEqual(decide(marker(.active), facts: facts(os: "26.3"))?.kind, .restarted)
        XCTAssertEqual(decide(marker(.active), facts: facts(boot: boot.addingTimeInterval(7_200)))?.kind, .restarted)
        // A boot time that drifted by a second is the same boot.
        XCTAssertEqual(decide(marker(.background), facts: facts(boot: boot.addingTimeInterval(1)))?.kind, .backgroundIdle)
    }

    func testFrozenAndBehindSystemScreen() throws {
        var previous = marker(.active, running: ["cullingAnalysis"])
        previous.frozenSince = t0.addingTimeInterval(-12)
        let frozen = try XCTUnwrap(decide(previous))
        XCTAssertEqual(frozen.kind, .frozen)
        XCTAssertTrue(frozen.line.contains("after at least 12 s"), frozen.line)
        XCTAssertTrue(frozen.line.contains("the photo analysis"), frozen.line)
        XCTAssertEqual(decide(marker(.inactive))?.kind, .behindSystemScreen)
        XCTAssertEqual(decide(marker(.launching))?.kind, .foreground)
        XCTAssertTrue(try XCTUnwrap(decide(marker(.launching))).line.contains("while it was starting"))
    }

    func testSinceLaunchText() {
        XCTAssertEqual(PreviousExitDecision.sinceLaunch(40), "40 s")
        XCTAssertEqual(PreviousExitDecision.sinceLaunch(840), "14 min")
        XCTAssertEqual(PreviousExitDecision.sinceLaunch(11_100), "3 h 5 min")
        XCTAssertEqual(PreviousExitDecision.sinceLaunch(-5), "0 s")
    }

    func testFreezeThreshold() {
        XCTAssertFalse(FreezeWatchdog.isFrozen(missedTicks: 3, onScreen: true))
        XCTAssertTrue(FreezeWatchdog.isFrozen(missedTicks: 4, onScreen: true))
        XCTAssertFalse(FreezeWatchdog.isFrozen(missedTicks: 40, onScreen: false))
    }

    func testMarkerStoreRoundTripAndEndingsCap() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LastRunMarkerStore(directory: folder)
        XCTAssertNil(store.loadPrevious())
        store.update { $0.scene = .active }  // no marker begun yet: ignored
        XCTAssertNil(store.loadPrevious())
        store.begin(marker(.launching))
        store.update { $0.scene = .background; $0.running = ["importing"] }
        let again = LastRunMarkerStore(directory: folder)
        XCTAssertEqual(again.loadPrevious()?.scene, .background)
        XCTAssertEqual(again.loadPrevious()?.running, ["importing"])
        for index in 0..<(LastRunMarkerStore.maxEndings + 7) {
            again.record(PreviousExit(kind: .backgroundIdle, endedAround: t0.addingTimeInterval(Double(index)), line: "\(index)"))
        }
        let endings = again.endings()
        XCTAssertEqual(endings.count, LastRunMarkerStore.maxEndings)
        XCTAssertEqual(endings.first?.line, "\(LastRunMarkerStore.maxEndings + 6)", "newest first")
        again.clearEndings()
        XCTAssertEqual(again.endings(), [])
    }
}

final class DiagnosticsRedactorTests: XCTestCase {
    private let context = RedactionContext(deviceNames: ["David’s iPhone 16"], cardNames: ["EOS_DIGITAL", "Iceland card"],
                                           albumNames: ["Puffins 2026", "Mum"], wifiNames: ["OM-5-P-9Z8Y7X"],
                                           peopleNames: ["Anna Larsen"])

    private func redacted(_ text: String) -> String { DiagnosticsRedactor.redact(text, context: context) }

    func testPhotoFileNamesKeepOnlyLastFour() {
        let out = redacted("Added IMG_5298.JPG + IMG_5298.ORF and DSC01234.ARW, P1000999.RW2, clip_0042.MOV")
        for name in ["IMG_5298", "DSC01234", "P1000999", "clip_0042"] { XCTAssertFalse(out.contains(name), out) }
        XCTAssertTrue(out.contains("…5298.JPG"), out)
        XCTAssertTrue(out.contains("…1234.ARW"), out)
    }

    func testPathsAndQuotedNames() {
        let out = redacted("Could not read /var/mobile/Media/DCIM/Trip to Skye/IMG_0001.HEIC: The file “Holiday at Grandma.jpg” couldn’t be opened; file:///private/var/mobile/Containers/Data/x/Documents/Iceland/DSC_0001.NEF")
        for secret in ["/var/mobile", "Skye", "Grandma", "Holiday", "Containers", "Iceland", "DSC_0001", "IMG_0001"] {
            XCTAssertFalse(out.contains(secret), "\(secret) in \(out)")
        }
    }

    func testPlacesRemoved() {
        let samples = [
            "Added a location 64.1466, -21.9426 to 3 photos",
            "GPS +64.1466-021.9426/",
            "latitude=64.146600 longitude: -21.942600 altitude 12.5",
            "at 64° 8' 47.8\" N, 21° 56' 33.4\" W"
        ]
        for sample in samples {
            let out = redacted(sample)
            for digits in ["64.14", "21.94", "47.8", "33.4", "12.5"] { XCTAssertFalse(out.contains(digits), "\(digits) in \(out)") }
        }
    }

    func testNamesOfDeviceCardsAlbumsWiFiAndPeopleRemoved() {
        let out = redacted("David’s iPhone 16 imported from EOS_DIGITAL and Iceland card into Puffins 2026 (with Mum); joined OM-5-P-9Z8Y7X; face of Anna Larsen")
        for secret in ["David", "EOS_DIGITAL", "Iceland", "Puffins", "Mum", "9Z8Y7X", "Anna", "Larsen"] {
            XCTAssertFalse(out.contains(secret), "\(secret) in \(out)")
        }
        // A name inside a longer word is left alone.
        XCTAssertTrue(redacted("Mumbai is not an album").contains("Mumbai"))
    }

    func testWiFiPasswordsSerialsAndIdentifiers() {
        let out = redacted("""
        Camera QR code (OM): WIFI:S:OM-3-P-A1B2C3;T:WPA;P:12345678;;
        SSID: HomeNetwork5G, password: hunter22
        card label: SANDISK_64) serial number: BJ123456 asset 1F2E3D4C-5B6A-4789-9ABC-DEF012345678/L0/001
        Bluetooth A4:C1:38:9F:22:10 by someone@example.org
        """)
        for secret in ["A1B2C3", "12345678", "HomeNetwork5G", "hunter22", "SANDISK_64", "BJ123456", "1F2E3D4C", "A4:C1:38", "someone@"] {
            XCTAssertFalse(out.contains(secret), "\(secret) in \(out)")
        }
    }

    func testOrdinaryDiagnosticsStayReadable() {
        let line = "Import method: pipelined; 412 of 731 items, 4 / 5 steps, 1/250 s at f/2.8, 62 MB/s, free memory 640 MB, iOS 26.2, iPhone17,1, 2026-12-26T09:12:00Z"
        XCTAssertEqual(DiagnosticsRedactor.redact(line), line)
        let ending = "The app was closed by iOS while the import was running in the background. Free memory 212 MB, thermal state fair, 2 h 5 min after launch."
        XCTAssertEqual(DiagnosticsRedactor.redact(ending), ending)
    }
}

final class DiagnosticsExportTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private var facts: DiagnosticsDeviceFacts {
        DiagnosticsDeviceFacts(modelIdentifier: "iPhone17,1", osVersion: "26.2", appVersion: "2.8 (431)",
                               freeDiskBytes: 41_200_000_000, physicalMemoryBytes: 8_000_000_000,
                               availableMemoryMB: 2_410, thermal: "nominal", lowPower: false)
    }

    func testTimelineNewestFirstWithTimes() {
        let entries = DiagnosticsExport.timeline(["2026-12-26T09:00:00Z  first", "no time here", "2026-12-26T09:05:00Z  last"])
        XCTAssertEqual(entries.map(\.text), ["last", "no time here", "first"])
        XCTAssertNotNil(entries[0].date)
        XCTAssertNil(entries[1].date)
        XCTAssertEqual(DiagnosticsExport.timeline((0..<50).map { "line \($0)" }, limit: 10).count, 10)
        XCTAssertEqual(DiagnosticsExport.timeline((0..<50).map { "line \($0)" }, limit: 10).first?.text, "line 49")
    }

    func testExportTextHasSectionsAndNoPrivateData() {
        let context = RedactionContext(deviceNames: ["Kitchen iPad"], cardNames: ["NIKON Z8"], albumNames: ["Wedding"],
                                       wifiNames: ["GR_A1B2C3"], peopleNames: ["Sam"])
        let text = DiagnosticsExport.text(
            facts: facts, sharedAt: t0,
            endings: [PreviousExit(kind: .backgroundWhileRunning, endedAround: t0,
                                   line: "The app was closed by iOS while the import was running in the background."),
                      PreviousExit(kind: .backgroundIdle, endedAround: t0.addingTimeInterval(-60), line: "Normal.")],
            importLog: ["2026-12-26T09:00:00Z  Listed 200 files on NIKON Z8",
                        "2026-12-26T09:01:00Z  Added DSC_7781.NEF to “Wedding” at 51.5007, -0.1246 from /var/mobile/Media/DCIM/100NIKON",
                        "2026-12-26T09:02:00Z  Joined GR_A1B2C3 on Kitchen iPad; Sam in 3 photos"],
            cullLog: ["9:00:01 AM Analysed DSC_7781.NEF"],
            context: context)
        for heading in ["Photo Super App diagnostics", "== How the app ended (newest first; 1 unexpected) ==",
                        "== App and import log (newest first, 3 lines) ==", "== Cull log", "App 2.8 (431), iOS 26.2, iPhone17,1",
                        "free storage 41.2 GB", "The app was closed by iOS while the import was running in the background.",
                        DiagnosticsExport.privacyNote] {
            XCTAssertTrue(text.contains(heading), "missing \(heading)")
        }
        for secret in ["NIKON Z8", "DSC_7781", "Wedding", "51.50", "0.124", "GR_A1B2C3", "Kitchen", "Sam", "/var/mobile"] {
            XCTAssertFalse(text.contains(secret), "\(secret) in export")
        }
        XCTAssertTrue(text.contains("…7781.NEF"))
        // Newest first: the Wi-Fi line comes before the listing line.
        let joined = text.range(of: "Joined")!.lowerBound
        let listed = text.range(of: "Listed 200")!.lowerBound
        XCTAssertLessThan(joined, listed)
    }

    func testEmptyExport() {
        let text = DiagnosticsExport.text(facts: facts, sharedAt: t0, endings: [], importLog: [], cullLog: [], context: RedactionContext())
        XCTAssertTrue(text.contains("Nothing recorded yet."))
        XCTAssertTrue(text.contains("Empty."))
    }

    func testFileName() {
        let name = DiagnosticsExport.fileName(at: t0)
        XCTAssertTrue(name.hasPrefix("Photo-Super-App-diagnostics-"))
        XCTAssertTrue(name.hasSuffix(".txt"))
    }
}
