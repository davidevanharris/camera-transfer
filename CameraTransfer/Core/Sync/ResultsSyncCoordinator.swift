import CryptoKit
import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Whether automatic sync can be offered, and the person's choice. Off by default.
enum ResultsSyncFeature {
    /// The switch in Settings is shown only when this is true: it needs the iCloud transport and a build
    /// signed with the iCloud capability. False: Settings offers only "Send results" and "Open results".
    static let transportReady = true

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
        /// Signed into a different iCloud account than the one this device's results were synced with:
        /// nothing is read or written until the person chooses (`useNewAccount`, `keepOnThisDevice`).
        case accountChanged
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
    @ObservationIgnored private let keepAlive: @MainActor () -> CullDecisionStore.KeepAliveEnd
    @ObservationIgnored private var transport: ResultsSyncTransport?
    @ObservationIgnored private var pendingWrite: ResultsSyncCancellable?
    @ObservationIgnored private var chain: Task<Void, Never>?
    /// SHA-256 of each part as last written (not the bytes: the analysis part can be tens of megabytes), kept
    /// across launches so an unchanged part is not uploaded again every time the app starts.
    @ObservationIgnored private var lastWritten: [ResultsSyncPart: String] = [:]
    @ObservationIgnored private let writtenDefaults: UserDefaults
    static let writtenKey = "resultsSync.writtenDigests"
    /// The archived account (see `ResultsSyncTransport.currentAccount`) this device's synced results belong to.
    static let accountKey = "resultsSync.account"
    /// Whether this device's own single analysis file from an earlier build may still be there (nil: not
    /// known yet). Removed once every shard is written.
    @ObservationIgnored private var legacyOwnPresent: Bool?
    /// The account found when it changed, until the person chooses.
    @ObservationIgnored private var changedAccount: Data?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false
    /// Launched in the background (overnight analysis, Library Analysis, Bluetooth): the first merge and write wait
    /// for the app to be in front, instead of reading every device's results beside the background work.
    @ObservationIgnored private var turnOnWhenActive = false
    @ObservationIgnored private let isAppInBackground: @MainActor () -> Bool
    /// Back in the app: one merge at most every `mergeInterval` seconds, `mergeDelay` seconds after the return (not
    /// at the same instant as every other screen's resume). Control Center or a banner is a return too.
    let mergeDelay: TimeInterval
    let mergeInterval: TimeInterval
    @ObservationIgnored private var lastMergeAt: Date?
    @ObservationIgnored private var pendingMerge: ResultsSyncCancellable?

    init(engine: ResultsSyncEngine = ResultsLocalEngine.shared,
         makeTransport: @escaping () -> ResultsSyncTransport? = { ResultsSyncCoordinator.defaultTransport() },
         scheduler: ResultsSyncScheduling = ResultsSyncTaskScheduler(),
         debounce: TimeInterval = 20,
         enabled: @escaping () -> Bool = { ResultsSyncFeature.isEnabled() },
         now: @escaping () -> Date = { Date() },
         keepAlive: @escaping @MainActor () -> CullDecisionStore.KeepAliveEnd = ResultsSyncCoordinator.applicationKeepAlive,
         writtenDefaults: UserDefaults = .standard,
         isAppInBackground: @escaping @MainActor () -> Bool = ResultsSyncCoordinator.applicationIsInBackground,
         mergeDelay: TimeInterval = 3,
         mergeInterval: TimeInterval = 300) {
        self.isAppInBackground = isAppInBackground
        self.mergeDelay = mergeDelay
        self.mergeInterval = mergeInterval
        self.engine = engine
        self.makeTransport = makeTransport
        self.scheduler = scheduler
        self.debounce = debounce
        self.enabled = enabled
        self.now = now
        self.keepAlive = keepAlive
        self.writtenDefaults = writtenDefaults
        let stored = writtenDefaults.dictionary(forKey: Self.writtenKey) as? [String: String] ?? [:]
        for (key, digest) in stored {
            if let part = ResultsSyncPart(rawValue: key) { lastWritten[part] = digest }
        }
    }

    private func saveWritten() {
        if lastWritten.isEmpty {
            writtenDefaults.removeObject(forKey: Self.writtenKey)
        } else {
            writtenDefaults.set(Dictionary(uniqueKeysWithValues: lastWritten.map { ($0.key.rawValue, $0.value) }), forKey: Self.writtenKey)
        }
    }

    /// A background-task assertion while results are written as the app leaves the screen, ended once by
    /// whichever comes first: the write finishing or iOS's expiry. A write cut short by iOS leaves the earlier
    /// document whole (every write is atomic: the new file replaces the old one only once it is complete).
    static func applicationKeepAlive() -> CullDecisionStore.KeepAliveEnd {
        #if canImport(UIKit)
        let task = CullDecisionStore.KeepAliveTask()
        task.start(UIApplication.shared.beginBackgroundTask(withName: "Save results for your other devices") { task.end() })
        return { task.end() }
        #else
        return {}
        #endif
    }

    static func applicationIsInBackground() -> Bool {
        #if canImport(UIKit)
        return UIApplication.shared.applicationState == .background
        #else
        return false
        #endif
    }

    /// The transport automatic sync uses: iCloud documents, only when the feature is ready.
    nonisolated static func defaultTransport() -> ResultsSyncTransport? {
        ResultsSyncFeature.transportReady ? ResultsSyncICloudTransport() : nil
    }

    var isOn: Bool { enabled() }

    /// At launch: marks get their times from now on; when the switch is on, a first merge.
    func start(observeApp: Bool = true, center: NotificationCenter = .default) {
        guard !started else { return }
        started = true
        if observeApp { observeSystem(center) }
        guard enabled() else { return }
        if isAppInBackground() {
            turnOnWhenActive = true
        } else {
            turnedOn()
        }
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

    /// The app is in front again (didBecomeActive). Launched in the background: the first merge and write run now.
    /// Otherwise a merge, then what changed here (analyses included), `mergeDelay` seconds later, and not again
    /// within `mergeInterval` seconds: each merge reads every other device's results, and doing that at every return
    /// (also after Control Center) on top of the screens' own resumes made a memory peak.
    func appReturned() {
        guard enabled() else { return }
        if turnOnWhenActive {
            turnOnWhenActive = false
            turnedOn()
            return
        }
        if let last = lastMergeAt, now().timeIntervalSince(last) < mergeInterval { return }
        guard pendingMerge == nil else { return }
        pendingMerge = scheduler.schedule(after: mergeDelay) { [weak self] in
            guard let self else { return }
            self.pendingMerge = nil
            self.lastMergeAt = self.now()
            self.enqueue { coordinator in
                await coordinator.mergeRemote()
                await coordinator.write(parts: coordinator.partsToWrite())
            }
        }
    }

    /// Leaving the screen: the marks that wait are written now, under a background-task assertion so iOS lets the
    /// write finish. Never the analyses: building them reads every analysis on this device back into memory
    /// (undoing the analysis cache's release at didEnterBackground), and a large app in the background is the first
    /// one iOS ends. They go while the app is in front (`appReturned`, `turnedOn`).
    func appEnteredBackground() {
        guard enabled() else { return }
        pendingWrite?.cancel()
        pendingWrite = nil
        pendingMerge?.cancel()
        pendingMerge = nil
        let end = keepAlive()
        enqueue({ await $0.write(parts: [.marks]) }, finally: end)
    }

    /// The analysis revision the analyses were last written at (`ResultsSyncEngine.analysisRevision`), kept across
    /// launches with the written digests, so a launch does not read every analysis back to find nothing changed.
    static let analysesWrittenKey = "resultsSync.analysesWrittenAt"
    private var analysesWrittenAt: Int? {
        get { writtenDefaults.object(forKey: Self.analysesWrittenKey) as? Int }
        set {
            if let newValue { writtenDefaults.set(newValue, forKey: Self.analysesWrittenKey) } else { writtenDefaults.removeObject(forKey: Self.analysesWrittenKey) }
        }
    }

    /// Analyses only when one was stored since they were last written: building them reads every analysis on this
    /// device into memory, and doing that each time the app left the screen kept it large in the background, where
    /// a large app is the first one iOS ends.
    private func partsToWrite() -> [ResultsSyncPart] {
        let marksOnly = ResultsSyncPart.allCases.filter { !$0.isAnalysis }
        guard let revision = engine.analysisRevision() else { return ResultsSyncPart.allCases }
        return revision == analysesWrittenAt ? marksOnly : ResultsSyncPart.allCases
    }

    /// The transport noticed another device's documents changed.
    func remoteChanged() {
        guard enabled() else { return }
        enqueue { await $0.mergeRemote() }
    }

    /// After an account change: sync with the account signed in now. This device's results (with what came
    /// from the earlier account's devices) go to the new account; nothing is deleted anywhere.
    func useNewAccount() {
        guard let account = changedAccount else { return }
        writtenDefaults.set(account, forKey: Self.accountKey)
        changedAccount = nil
        // The new account has none of this device's files.
        lastWritten = [:]
        analysesWrittenAt = nil
        saveWritten()
        legacyOwnPresent = nil
        status = .working
        if enabled() { turnedOn() }
    }

    /// After an account change: stop syncing; every result stays on this device. The earlier account stays
    /// remembered, so turning sync on again asks again while the new account is signed in.
    func keepOnThisDevice(defaults: UserDefaults = .standard) {
        changedAccount = nil
        setEnabled(false, defaults: defaults)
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
        // Not "Off" beside a switch that is on while the first merge waits its turn.
        status = .working
        lastMergeAt = now()
        enqueue { coordinator in
            await coordinator.mergeRemote()
            await coordinator.write(parts: coordinator.partsToWrite())
        }
    }

    private func turnedOff() {
        pendingWrite?.cancel()
        pendingWrite = nil
        pendingMerge?.cancel()
        pendingMerge = nil
        turnOnWhenActive = false
        transport?.stopObserving()
        transport = nil
        lastWritten = [:]
        analysesWrittenAt = nil
        saveWritten()
        changedAccount = nil
        status = .off
    }

    /// Runs steps one after another.
    /// `finally` runs after the step, or in its place when the step does not run (sync turned off meanwhile).
    private func enqueue(_ step: @escaping @MainActor (ResultsSyncCoordinator) async -> Void, finally: (() -> Void)? = nil) {
        let previous = chain
        chain = Task { @MainActor [weak self] in
            await previous?.value
            defer { finally?() }
            guard let self, self.enabled() else { return }
            await step(self)
        }
    }

    private func checkedTransport() async -> ResultsSyncTransport? {
        guard let transport else {
            status = .unavailable(ResultsSyncWording.notAvailable)
            return nil
        }
        // This run's install ID is a stand-in (the stored one could not be read yet): nothing is synced under it.
        guard !ResultsInstallID.isProvisional(engine.deviceID) else { return nil }
        if case .unavailable(let why) = await transport.availability() {
            status = .unavailable(why)
            return nil
        }
        // Another account than the one this device's results were synced with: nothing is read from it or
        // written to it until the person chooses. The first account seen is remembered.
        if let current = await transport.currentAccount() {
            if let stored = writtenDefaults.data(forKey: Self.accountKey) {
                guard transport.isSameAccount(stored, current) else {
                    changedAccount = current
                    pendingWrite?.cancel()
                    pendingWrite = nil
                    status = .accountChanged
                    return nil
                }
            } else {
                writtenDefaults.set(current, forKey: Self.accountKey)
            }
        }
        changedAccount = nil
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
            // Clears older than a year that every device has seen are let go (see ResultsLocalEngine).
            await engine.pruneOldClears(seen: read.documents)
            status = .upToDate(now())
            // This device's files that are gone (iCloud storage cleared, say) are written again.
            let device = engine.deviceID
            var missing: [ResultsSyncPart] = []
            for part in ResultsSyncPart.allCases where lastWritten[part] != nil && !read.present.contains(part.fileName(device: device)) {
                lastWritten[part] = nil
                missing.append(part)
            }
            if !missing.isEmpty { saveWritten() }
            legacyOwnPresent = read.present.contains(ResultsSyncPart.legacyAnalysisFileName(device: device))
            // What arrived travels on in this device's own document (another device may be missing it).
            if !missing.isEmpty {
                await write(parts: missing.contains(where: \.isAnalysis) ? ResultsSyncPart.allCases : [.marks])
            } else if !summary.addedNothing {
                await write(parts: [.marks])
            }
        } catch {
            status = .failed(ResultsSyncWording.couldNotRead)
        }
    }

    private func write(parts: [ResultsSyncPart]) async {
        guard let transport = await checkedTransport() else { return }
        status = .working
        let revision = engine.analysisRevision()
        let document = await engine.exportDocument(includeAnalyses: parts.contains(where: \.isAnalysis))
        do {
            // Encoded and hashed off the main thread (analyses can be tens of megabytes in all).
            let prepared = try await Task.detached(priority: .utility) {
                try parts.map { part -> (part: ResultsSyncPart, slice: ResultsDocument, digest: String) in
                    let slice = part.slice(of: document)
                    let digest = SHA256.hash(data: try ResultsFileCodec.encodeJSON(slice)).map { String(format: "%02x", $0) }.joined()
                    return (part, slice, digest)
                }
            }.value
            for (part, slice, digest) in prepared {
                if lastWritten[part] == digest { continue }  // unchanged: not written again
                // An analysis shard with nothing in it that was never written: no empty file.
                if part.isAnalysis, slice.analyses.isEmpty, lastWritten[part] == nil { continue }
                try await transport.write(slice, part: part)
                lastWritten[part] = digest
                saveWritten()
            }
            // Every shard is written: this device's single analysis file from an earlier build is no longer
            // needed (its analyses are all in the shards). Only this device's own file, never another's.
            if ResultsSyncPart.analysisShards.allSatisfy({ parts.contains($0) }), legacyOwnPresent != false {
                try await transport.removeOwn(named: ResultsSyncPart.legacyAnalysisFileName(device: document.device))
                legacyOwnPresent = false
            }
            if ResultsSyncPart.analysisShards.allSatisfy({ parts.contains($0) }) { analysesWrittenAt = revision }
            status = .upToDate(now())
        } catch {
            status = .failed(ResultsSyncWording.couldNotWrite)
        }
    }

    private func observeSystem(_ center: NotificationCenter) {
        observers.append(center.addObserver(forName: CullDecisionStore.didChange, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.localChanged() }
        })
        #if canImport(UIKit)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appReturned() }
        })
        // At once, inside the notification (the block runs on the main queue): the background time must be begun
        // before didEnterBackground returns. After a hop to a later turn of the main actor iOS could suspend the
        // app first, and the write never ran.
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appEnteredBackground() }
        })
        #endif
    }
}
