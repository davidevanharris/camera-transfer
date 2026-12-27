import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Whether automatic sync can be offered, and the person's choice. Off by default.
enum ResultsSyncFeature {
    /// The switch in Settings is shown only when this is true: it needs the iCloud transport and a build
    /// signed with the iCloud capability. False: Settings offers only "Send results" and "Open results".
    static let transportReady = false

    static let enabledKey = "resultsSync.enabled"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        transportReady && defaults.bool(forKey: enabledKey)
    }
}

/// Runs something later; tests pass a fake clock that runs it when told.
protocol ResultsSyncScheduling: AnyObject {
    @MainActor func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> ResultsSyncCancellable
}

protocol ResultsSyncCancellable {
    func cancel()
}

final class ResultsSyncTaskScheduler: ResultsSyncScheduling {
    private struct Handle: ResultsSyncCancellable {
        let task: Task<Void, Never>
        func cancel() { task.cancel() }
    }

    @MainActor
    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> ResultsSyncCancellable {
        Handle(task: Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        })
    }
}

/// Automatic sync while the switch is on: merges other devices' results at launch, when the app comes back
/// and when the transport says something changed, and writes this device's results a little after marks
/// change (debounced) and when the app leaves the screen. Turning it off stops all of that and changes no
/// result on this device. Nothing here deletes anything.
@MainActor
@Observable
final class ResultsSyncCoordinator {
    enum Status: Equatable {
        case off
        case working
        case upToDate(Date)
        /// iCloud signed out or turned off for the app, in words.
        case unavailable(String)
        case failed(String)
    }

    static let shared = ResultsSyncCoordinator()

    private(set) var status: Status = .off
    /// What the last automatic merge brought (shown quietly in Settings).
    private(set) var lastSummary: ResultsImportSummary?

    /// Seconds between the last change of a mark and writing this device's results.
    let debounce: TimeInterval
    @ObservationIgnored private let engine: ResultsSyncEngine
    @ObservationIgnored private let makeTransport: () -> ResultsSyncTransport?
    @ObservationIgnored private let scheduler: ResultsSyncScheduling
    @ObservationIgnored private let enabled: () -> Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var transport: ResultsSyncTransport?
    @ObservationIgnored private var pendingWrite: ResultsSyncCancellable?
    @ObservationIgnored private var chain: Task<Void, Never>?
    @ObservationIgnored private var lastWritten: [ResultsSyncPart: Data] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false

    init(engine: ResultsSyncEngine = ResultsLocalEngine.shared,
         makeTransport: @escaping () -> ResultsSyncTransport? = { ResultsSyncCoordinator.defaultTransport() },
         scheduler: ResultsSyncScheduling = ResultsSyncTaskScheduler(),
         debounce: TimeInterval = 20,
         enabled: @escaping () -> Bool = { ResultsSyncFeature.isEnabled() },
         now: @escaping () -> Date = { Date() }) {
        self.engine = engine
        self.makeTransport = makeTransport
        self.scheduler = scheduler
        self.debounce = debounce
        self.enabled = enabled
        self.now = now
    }

    /// The transport automatic sync uses: iCloud documents, only when the feature is ready.
    nonisolated static func defaultTransport() -> ResultsSyncTransport? {
        ResultsSyncFeature.transportReady ? ResultsSyncICloudTransport() : nil
    }

    var isOn: Bool { enabled() }

    /// At launch: marks get their times from now on; when the switch is on, a first merge.
    func start(observeApp: Bool = true) {
        guard !started else { return }
        started = true
        if observeApp { observeSystem() }
        if enabled() { turnedOn() }
    }

    /// The switch changed (the caller stored the choice).
    func setEnabled(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: ResultsSyncFeature.enabledKey)
        if enabled() { turnedOn() } else { turnedOff() }
    }

    /// A mark changed on this device: written after `debounce` seconds without another change.
    func localChanged() {
        guard enabled() else { return }
        pendingWrite?.cancel()
        pendingWrite = scheduler.schedule(after: debounce) { [weak self] in
            guard let self else { return }
            self.pendingWrite = nil
            self.enqueue { await $0.write(parts: [.marks]) }
        }
    }

    func appBecameActive() {
        guard enabled() else { return }
        enqueue { await $0.mergeRemote() }
    }

    /// Leaving the screen: what waits is written now, analyses too.
    func appEnteredBackground() {
        guard enabled() else { return }
        pendingWrite?.cancel()
        pendingWrite = nil
        enqueue { await $0.write(parts: ResultsSyncPart.allCases) }
    }

    /// The transport noticed another device's documents changed.
    func remoteChanged() {
        guard enabled() else { return }
        enqueue { await $0.mergeRemote() }
    }

    /// Returns once every queued step has run (tests, Settings).
    func untilIdle() async {
        while let current = chain {
            await current.value
            if chain == current { break }
        }
    }

    // MARK: Private

    private func turnedOn() {
        if transport == nil { transport = makeTransport() }
        guard let transport else {
            status = .unavailable(ResultsSyncWording.notAvailable)
            return
        }
        transport.startObserving { [weak self] in
            Task { @MainActor in self?.remoteChanged() }
        }
        enqueue { coordinator in
            await coordinator.mergeRemote()
            await coordinator.write(parts: ResultsSyncPart.allCases)
        }
    }

    private func turnedOff() {
        pendingWrite?.cancel()
        pendingWrite = nil
        transport?.stopObserving()
        transport = nil
        lastWritten = [:]
        status = .off
    }

    /// Runs steps one after another.
    private func enqueue(_ step: @escaping @MainActor (ResultsSyncCoordinator) async -> Void) {
        let previous = chain
        chain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.enabled() else { return }
            await step(self)
        }
    }

    private func checkedTransport() async -> ResultsSyncTransport? {
        guard let transport else {
            status = .unavailable(ResultsSyncWording.notAvailable)
            return nil
        }
        if case .unavailable(let why) = await transport.availability() {
            status = .unavailable(why)
            return nil
        }
        return transport
    }

    private func mergeRemote() async {
        guard let transport = await checkedTransport() else { return }
        status = .working
        do {
            let read = try await transport.readAll()
            var summary = await engine.importDocuments(read.documents)
            summary.newerIgnored = read.newer
            summary.unreadable = read.unreadable
            lastSummary = summary
            status = .upToDate(now())
            // What arrived travels on in this device's own document (another device may be missing it).
            if !summary.addedNothing { await write(parts: [.marks]) }
        } catch {
            status = .failed(ResultsSyncWording.couldNotRead)
        }
    }

    private func write(parts: [ResultsSyncPart]) async {
        guard let transport = await checkedTransport() else { return }
        status = .working
        let document = await engine.exportDocument(includeAnalyses: parts.contains(.analysis))
        do {
            for part in parts {
                let slice = part.slice(of: document)
                let bytes = try ResultsFileCodec.encodeJSON(slice)
                if lastWritten[part] == bytes { continue }  // unchanged: not written again
                try await transport.write(slice, part: part)
                lastWritten[part] = bytes
            }
            status = .upToDate(now())
        } catch {
            status = .failed(ResultsSyncWording.couldNotWrite)
        }
    }

    private func observeSystem() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: CullDecisionStore.didChange, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.localChanged() }
        })
        #if canImport(UIKit)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appBecameActive() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appEnteredBackground() }
        })
        #endif
    }
}
