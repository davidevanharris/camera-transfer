import Foundation
import SwiftUI
import UIKit
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

// The phone's side of the Apple Watch app. It only READS what the app already knows (ActivityCenter,
// the importer's counts, the camera batteries) and sends it to the paired watch over WatchConnectivity;
// it changes no model and never delays an import. A watch command runs the same function the activity
// pill's button runs (ImporterModel.pause(), resume(), endImport()).
//
// - No network of any kind: WatchConnectivity is a local link between the two devices.
// - Every WCSession call runs on a private queue, never on the main thread.
// - Nothing happens on an iPad, on a phone without a paired watch with the app installed, in unit tests
//   or in screenshot mode.
// - When iOS suspends the app nothing can be sent: the watch notices the silence and says so.

#if os(iOS) && canImport(WatchConnectivity)

/// Owns the WCSession. Thread-safe: delegate callbacks arrive on arbitrary threads.
final class WatchSessionBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    struct State: Equatable, Sendable {
        var activated = false
        var paired = false
        var installed = false
        var reachable = false
        var isUsable: Bool { activated && paired && installed }
    }

    typealias CommandHandler = @Sendable (WatchCommandRequest, @escaping @Sendable (WatchCommandReply) -> Void) -> Void

    private let session: WCSession
    private let queue = DispatchQueue(label: "WatchLink.session", qos: .utility)
    private let lock = NSLock()
    private var current = State()
    private let onCommand: CommandHandler
    private let onStateChange: @Sendable () -> Void

    init?(onCommand: @escaping CommandHandler, onStateChange: @escaping @Sendable () -> Void) {
        guard WCSession.isSupported() else { return nil }
        self.session = WCSession.default
        self.onCommand = onCommand
        self.onStateChange = onStateChange
        super.init()
        session.delegate = self
        let session = self.session
        queue.async { session.activate() }
    }

    /// The last state the system reported (a copy, safe to read from any thread).
    var state: State {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    private func refresh(_ session: WCSession) {
        let next = State(activated: session.activationState == .activated, paired: session.isPaired,
                         installed: session.isWatchAppInstalled, reachable: session.isReachable)
        lock.lock()
        let changed = next != current
        current = next
        lock.unlock()
        if changed { onStateChange() }
    }

    // MARK: Sending (all on the private queue)

    func send(statusData: Data, context: Bool, message: Bool) {
        queue.async { [session] in
            guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
            let payload: [String: Any] = [WatchWireKey.status: statusData]
            if context { try? session.updateApplicationContext(payload) }
            if message && session.isReachable {
                session.sendMessage(payload, replyHandler: nil, errorHandler: { _ in })
            }
        }
    }

    /// Must arrive, even if the watch app is not running now: queued by the system.
    func send(eventData: Data) {
        queue.async { [session] in
            guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
            // Old undelivered events are not worth a late buzz.
            let waiting = session.outstandingUserInfoTransfers
            if waiting.count >= 5 { waiting.first?.cancel() }
            session.transferUserInfo([WatchWireKey.event: eventData])
        }
    }

    /// Runs `done` once every send queued before it has been handed to the system.
    func afterPendingSends(_ done: @escaping @Sendable () -> Void) {
        queue.async(execute: done)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        refresh(session)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        refresh(session)
    }

    func sessionDidDeactivate(_ session: WCSession) {
        // The user switched to another watch: start the session again for the new one.
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        refresh(session)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        refresh(session)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let request = WatchWire.command(from: message) else {
            let refusal = WatchCommandReply(id: "", ok: false, message: "That command is not known.")
            replyHandler(WatchWire.payload(reply: refusal) ?? [:])
            return
        }
        onCommand(request) { reply in
            replyHandler(WatchWire.payload(reply: reply) ?? [:])
        }
    }
}

@MainActor
final class WatchLink {
    static let shared = WatchLink()

    private(set) var isRunning = false
    /// The shared models (the importer), asked for only when needed: a watch that wakes the app in the
    /// background is answered before any window exists, and a phone without a watch never makes them here.
    private var services: (@MainActor () -> AppServices)?
    private var seededHistory = false
    private var bridge: WatchSessionBridge?
    private var policy = WatchSendPolicy()
    private var lastBuilt: WatchStatus?
    private var retention = WatchResultRetention()
    private var seenHistory: [String: Date] = [:]
    private var startedAt = Date()
    private var sequence = 0
    private var inBackground = false
    private var tasks: [Task<Void, Never>] = []

    private init() {}

    /// Starts once, at launch (ShellAppDelegate), so a watch message that wakes the app in the background
    /// finds the session's delegate set. Cheap: the session activates on its own queue, and the shared
    /// models are made only when a paired watch with the app needs them. Does nothing where there can be
    /// no watch.
    func start(services: @escaping @MainActor () -> AppServices = { AppServices.shared }) {
        guard !isRunning else { return }
        guard !ImportLiveActivity.isRunningUnitTests, !SampleMode.isActive,
              UIDevice.current.userInterfaceIdiom == .phone else { return }
        self.services = services
        startedAt = Date()
        inBackground = UIApplication.shared.applicationState == .background
        guard let bridge = WatchSessionBridge(
            onCommand: { request, reply in
                Task { @MainActor in reply(await WatchLink.shared.perform(request)) }
            },
            onStateChange: {
                Task { @MainActor in WatchLink.shared.sessionStateChanged() }
            }) else { return }
        self.bridge = bridge
        isRunning = true
        // On the main queue and synchronously inside the notification: a Task hop here ran after iOS had
        // already suspended the app, and the last snapshot never left. Held under background time until
        // the session's queue has handed it over.
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                WatchLink.sendLastSnapshot(tick: { WatchLink.shared.setBackground(true) },
                                           flush: { done in
                                               guard let bridge = WatchLink.shared.bridge else { return done() }
                                               bridge.afterPendingSends { DispatchQueue.main.async { MainActor.assumeIsolated { done() } } }
                                           })
            }
        }
        tasks.append(Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) {
                self?.setBackground(false)
            }
        })
        tasks.append(Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tick()
                // A second while a job is running and a watch can be told; every few seconds while nothing
                // runs (a job that starts shows within that); slowly while there is no watch to tell.
                let usable = self.bridge?.state.isUsable ?? false
                let running = !ActivityCenter.shared.isEmpty || !(self.lastBuilt?.jobs.isEmpty ?? true)
                try? await Task.sleep(nanoseconds: WatchLink.tickInterval(usable: usable, running: running))
            }
        })
    }

    private var backgroundObserver: NSObjectProtocol?

    /// The last snapshot as the app leaves the screen: background time first, the snapshot built and queued
    /// at once (no hop), the time handed back once `flush` says the queue has sent it. Static, for tests.
    static func sendLastSnapshot(tick: () -> Void, flush: (@escaping @MainActor () -> Void) -> Void) {
        let grace = GraceTime.begin("Watch status") {}
        tick()
        flush { GraceTime.end(grace) }
    }

    /// Nanoseconds until the next snapshot.
    nonisolated static func tickInterval(usable: Bool, running: Bool) -> UInt64 {
        guard usable else { return 10_000_000_000 }
        return running ? 1_000_000_000 : 5_000_000_000
    }

    private func setBackground(_ value: Bool) {
        guard inBackground != value else { return }
        inBackground = value
        // One last snapshot before iOS may suspend the app, so the watch can say why updates stopped.
        tick()
    }

    private func sessionStateChanged() {
        // A watch app installed or paired just now knows nothing yet: send everything again.
        policy.reset()
        tick()
    }

    // MARK: Building and sending

    /// The importer, once a paired watch needs it; the history seen so far is noted the first time.
    private func sharedImporter() -> ImporterModel? {
        guard let services else { return nil }
        let model = services().importer
        if !seededHistory {
            seededHistory = true
            for entry in model.history { seenHistory[entry.id] = entry.endedAt }
        }
        return model
    }

    private func tick(now: Date = Date()) {
        guard let bridge else { return }
        let state = bridge.state
        guard state.isUsable, let importer = sharedImporter() else { return }
        let center = ActivityCenter.shared
        let items = center.activities

        var context = WatchSnapshotBuilder.Context()
        context.secondsLeft = { item in center.estimate(for: item)?.shownSeconds }
        context.importFailures = importer.liveCounts?.failed ?? 0
        let counts = importer.pillEndCounts
        context.endCounts = (counts.added, counts.left)
        context.cardName = importer.pillEndCardName
        context.batteries = WatchSnapshotBuilder.batteries(CameraModel.displayOrder.map {
            (name: $0.shortName, status: CameraBatteryStore.shared.status(for: $0, now: now))
        })
        context.remoteReady = DJIRemoteController.shared.isRemoteReady
        context.phoneInBackground = inBackground
        context.sequence = sequence

        // An import that ended leaves the activity list at once: its result comes from the history.
        for entry in importer.history where entry.endedAt > startedAt {
            if let seen = seenHistory[entry.id], seen >= entry.endedAt { continue }
            seenHistory[entry.id] = entry.endedAt
            if let result = WatchSnapshotBuilder.resultJob(for: entry) { retention.add(result, at: now) }
        }
        let current = WatchSnapshotBuilder.jobs(items: items, context: context)
        let kept = retention.update(current: current, now: now)
        var status = WatchSnapshotBuilder.build(items: items, extraJobs: kept, context: context, now: now)
        sequence += 1
        status.sequence = sequence

        // Events (finished, needs you) go by the queue that must arrive, whatever the throttle decides.
        for event in WatchEventDetector.events(from: lastBuilt, to: status) {
            if let data = WatchWire.encode(event) { bridge.send(eventData: data) }
        }
        lastBuilt = status

        let decision = policy.decide(status, reachable: state.reachable, now: now)
        guard !decision.isNothing, let data = WatchWire.encode(status) else { return }
        bridge.send(statusData: data, context: decision.context, message: decision.message)
    }

    // MARK: Commands from the watch

    /// Runs on the main actor. Refuses anything that is not what the activity pill offers right now.
    func perform(_ request: WatchCommandRequest, now: Date = Date()) async -> WatchCommandReply {
        func reply(_ ok: Bool) -> WatchCommandReply {
            WatchCommandReply(id: request.id, ok: ok, message: WatchWording.reply(for: request.command, ok: ok))
        }
        guard services != nil, request.isCurrent(at: now) else { return reply(false) }
        if request.command == .pressShutter {
            let remote = DJIRemoteController.shared
            guard remote.isRemoteReady else { return reply(false) }
            do {
                try await remote.pressShutter()
                return reply(true)
            } catch {
                return reply(false)
            }
        }
        guard let control = WatchSnapshotBuilder.control(for: request.command),
              let item = ActivityCenter.shared.activities.first(where: { ActivityControls.isImportOwnedByImporter($0) }),
              request.jobID == nil || request.jobID == item.id,
              ActivityControls.controls(for: item).contains(control),
              let importer = sharedImporter() else { return reply(false) }
        switch control {
        case .pause: importer.pause()
        case .resume: importer.resume()
        case .endImport: importer.endImport()
        }
        tick()
        return reply(true)
    }
}

#else

/// Without WatchConnectivity (not on iOS) there is nothing to do.
@MainActor
final class WatchLink {
    static let shared = WatchLink()
    private init() {}
    func start(services: @escaping @MainActor () -> AppServices = { AppServices.shared }) {}
    static func sendLastSnapshot(tick: () -> Void, flush: (@escaping @MainActor () -> Void) -> Void) { tick() }
}

#endif

/// One line at the app's root: starts the link once.
struct WatchLinkModifier: ViewModifier {
    let app: AppModel

    func body(content: Content) -> some View {
        // Started at launch already (ShellAppDelegate); this only covers a launch path without it.
        content.task { WatchLink.shared.start() }
    }
}

extension View {
    func watchLink(app: AppModel) -> some View {
        modifier(WatchLinkModifier(app: app))
    }
}
