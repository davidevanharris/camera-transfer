import XCTest
import UIKit
@testable import CameraTransfer

/// The watch's last snapshot as the app leaves the screen: sent at once, under background time that is
/// handed back only after the session's queue has taken it.
@MainActor
final class WatchLinkLaunchTests: XCTestCase {
    private var savedBegin: ((String, @escaping () -> Void) -> UIBackgroundTaskIdentifier)!
    private var savedEnd: ((UIBackgroundTaskIdentifier) -> Void)!

    override func setUp() {
        super.setUp()
        savedBegin = GraceTime.systemBegin
        savedEnd = GraceTime.systemEnd
    }

    override func tearDown() {
        GraceTime.systemBegin = savedBegin
        GraceTime.systemEnd = savedEnd
        super.tearDown()
    }

    func testLastSnapshotIsSentInsideBackgroundTime() {
        var log: [String] = []
        GraceTime.systemBegin = { name, _ in log.append("begin \(name)"); return UIBackgroundTaskIdentifier(rawValue: 77) }
        GraceTime.systemEnd = { id in log.append("end \(id.rawValue)") }
        var pendingFlush: (@MainActor () -> Void)?
        WatchLink.sendLastSnapshot(tick: { log.append("tick") }, flush: { done in pendingFlush = done })
        XCTAssertEqual(log, ["begin Watch status", "tick"], "the snapshot is built at once, under background time")
        pendingFlush?()
        XCTAssertEqual(log, ["begin Watch status", "tick", "end 77"], "the time goes back once the queue has sent it")
    }

    func testNoTimeGivenStillSends() {
        var ticks = 0
        GraceTime.systemBegin = { _, _ in .invalid }
        GraceTime.systemEnd = { _ in XCTFail("nothing to hand back") }
        WatchLink.sendLastSnapshot(tick: { ticks += 1 }, flush: { done in done() })
        XCTAssertEqual(ticks, 1)
    }

    /// Started from the app delegate at launch, not from a view's task (a background wake has no window).
    func testTheLinkStartsAtLaunch() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let delegate = try String(contentsOf: root.appendingPathComponent("CameraTransfer/Core/Shell/QuickActions.swift"), encoding: .utf8)
        let launch = try XCTUnwrap(delegate.range(of: "didFinishLaunchingWithOptions"))
        let end = try XCTUnwrap(delegate.range(of: "return true", range: launch.upperBound..<delegate.endIndex))
        XCTAssertTrue(delegate[launch.upperBound..<end.lowerBound].contains("WatchLink.shared.start()"))
    }
}
