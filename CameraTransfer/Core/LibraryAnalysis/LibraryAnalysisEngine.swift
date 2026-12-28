import Foundation

// The Library Analysis run: year by year, newest year first, in chunks of about 200 photos. Before each photo
// its row is marked as started; after it the result is saved. After each chunk the run state is saved and
// the conditions are checked again (heat, Low Power Mode in the background, a memory warning, the person's
// Pause, iOS ending the background time). Everything PhotoKit, Vision and the clock do comes in through the
// protocols below, so the whole loop runs in unit tests with fakes and no Core ML models.

// MARK: - Seams

/// Photos access as the analysis sees it.
enum LAAccess: Equatable, Sendable {
    case full
    /// Only the photos the person picked: those are analysed, and the screen says so.
    case limited
    /// Add-only, denied or restricted: nothing can be read.
    case none
}

struct LAYearCount: Equatable, Sendable {
    var year: Int
    var count: Int
}

/// The Photos library (PhotoKit in the app, a list in tests).
protocol LALibrary: Sendable {
    func access() -> LAAccess
    /// Years that have still images, newest first (year 0, photos without a date, last).
    func years() async -> [LAYearCount]
    /// The still images of one year, newest first. No pixels, no file reads.
    func stubs(year: Int) async -> [LAAssetStub]
}

/// Reads one photo's camera details and pixels (PhotoKit, ImageIO and Vision in the app).
protocol LAAnalyzing: AnyObject, Sendable {
    /// The finished record for `stub` (status `.done`). Throws when the photo cannot be read at all.
    func analyze(_ stub: LAAssetStub) async throws -> LARecord
    /// Drop loaded models and caches (after a memory warning). They load again when needed.
    func releaseMemory()
}

/// What the device is doing, read between chunks.
protocol LAConditions: Sendable {
    var thermal: NightConditions.Thermal { get }
    var lowPower: Bool { get }
    /// The app is not on screen.
    var isBackground: Bool { get }
    func secondsSinceMemoryWarning() -> TimeInterval?
    /// In the background with too little memory left for another photo (`AnalysisLoad.shouldPause`).
    var memoryShort: Bool { get }
}

extension LAConditions {
    var memoryShort: Bool { false }
}

protocol LAClock: Sendable {
    func now() -> Date
    /// Waits about `seconds` (returns early when the task is cancelled).
    func sleep(_ seconds: TimeInterval) async
}

struct LASystemClock: LAClock {
    func now() -> Date { Date() }
    func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: PhotosResourceCollector.nanoseconds(seconds))
    }
}

// MARK: - Planner (pure)

enum LAPlanner {
    /// A photo the app was stopped on this many times is counted as failed and not tried again.
    static let maxAttempts = 2
    static let chunkSize = 200
    static let minChunkSize = 25
    /// Seconds one photo may take (reads and analysis together) before it is counted as failed.
    static let assetBudget: TimeInterval = 45

    struct YearPlan: Equatable, Sendable {
        /// New, changed or interrupted photos, newest first.
        var todo: [LAAssetStub] = []
        /// Analysed photos whose favorite flag changed (no new analysis needed).
        var favoriteChanges: [LAAssetStub] = []
        /// Photos the app was stopped on `maxAttempts` times: saved as failed, never tried again.
        var giveUp: [LAAssetStub] = []
        /// Analysed and unchanged.
        var unchanged = 0
    }

    static func plan(stubs: [LAAssetStub], stored: [String: LAStoredKey], maxAttempts: Int = maxAttempts) -> YearPlan {
        var plan = YearPlan()
        var seen = Set<String>()
        for stub in stubs where seen.insert(stub.id).inserted {
            guard let key = stored[stub.id], key.modified == stub.modified else {
                plan.todo.append(stub)
                continue
            }
            switch key.status {
            case .done, .failed:
                if key.favorite != stub.favorite { plan.favoriteChanges.append(stub) }
                plan.unchanged += 1
            case .pending:
                if key.attempts >= maxAttempts { plan.giveUp.append(stub) } else { plan.todo.append(stub) }
            }
        }
        plan.todo.sort { ($0.created ?? -.infinity) > ($1.created ?? -.infinity) }
        return plan
    }

    /// Whether Photos' listing can be trusted to say what is gone: not when it lists under half of the photos
    /// already saved. Pure.
    static func listingLooksComplete(total: Int, storedRows: Int) -> Bool {
        storedRows == 0 || total * 2 >= storedRows
    }

    static func chunks(count: Int, size: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let size = max(1, size)
        return stride(from: 0, to: count, by: size).map { $0..<min($0 + size, count) }
    }

    /// Why the run must pause now, or nil to go on. Checked between chunks (and the first two before each photo).
    static func pauseReason(userPaused: Bool, expired: Bool, conditions: LAConditions) -> LAPauseReason? {
        if userPaused { return .user }
        if expired { return .expired }
        if conditions.thermal.rawValue >= NightConditions.Thermal.serious.rawValue { return .hot }
        if conditions.lowPower && conditions.isBackground { return .lowPower }
        return nil
    }

    /// Half the chunk after a fresh memory warning (never below `minChunkSize`); back to full size slowly.
    static func nextChunkSize(current: Int, freshWarning: Bool, full: Int = chunkSize, minimum: Int = minChunkSize) -> Int {
        if freshWarning { return max(minimum, current / 2) }
        return min(full, current + max(1, full / 8))
    }
}

// MARK: - Time budget

/// How a photo's analysis ended against its time budget.
enum LABudgetOutcome<Value: Sendable>: Sendable {
    case value(Value)
    case failed
    case timedOut
    case cancelled
}

/// Resumes a continuation exactly once, from whichever finishes first.
final class LAOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var onResume: [() -> Void] = []

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        lock.lock()
        let pending = continuation
        continuation = nil
        let actions = onResume
        onResume = []
        lock.unlock()
        guard let pending else { return }
        pending.resume(returning: value)
        actions.forEach { $0() }
    }

    /// Runs `action` after the first resume (at once if it already happened).
    func afterResume(_ action: @escaping () -> Void) {
        lock.lock()
        if continuation == nil {
            lock.unlock()
            action()
            return
        }
        onResume.append(action)
        lock.unlock()
    }
}

enum LABudget {
    /// Runs `operation` for at most `seconds`. A photo that takes longer is left behind (its work may finish
    /// later, unused); the run never waits on it.
    static func run<Value: Sendable>(seconds: TimeInterval, clock: LAClock,
                                     _ operation: @escaping @Sendable () async throws -> Value) async -> LABudgetOutcome<Value> {
        let box = LATaskBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<LABudgetOutcome<Value>, Never>) in
                let once = LAOnce(continuation)
                let work = Task {
                    do {
                        once.resume(.value(try await operation()))
                    } catch {
                        once.resume(Task.isCancelled ? .cancelled : .failed)
                    }
                }
                let timer = Task {
                    await clock.sleep(seconds)
                    if !Task.isCancelled { once.resume(.timedOut) }
                }
                box.set(work: work, timer: timer, cancel: { once.resume(.cancelled) })
                once.afterResume {
                    timer.cancel()
                    work.cancel()
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// The two tasks of one budgeted photo, cancellable from the cancellation handler.
final class LATaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var resumeCancelled: (() -> Void)?

    func set(work: Task<Void, Never>, timer: Task<Void, Never>, cancel: @escaping () -> Void) {
        lock.lock()
        self.work = work
        self.timer = timer
        resumeCancelled = cancel
        let already = cancelled
        lock.unlock()
        if already { self.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let tasks = (work, timer, resumeCancelled)
        lock.unlock()
        tasks.0?.cancel()
        tasks.1?.cancel()
        tasks.2?()
    }
}

// MARK: - Engine

/// How a run ended.
enum LARunOutcome: Equatable, Sendable {
    case finished
    case paused(LAPauseReason)
}

/// Read between photos: the person's Pause and iOS ending the background time.
final class LAStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var userPaused = false
    private var expired = false

    func pauseByUser() { lock.lock(); userPaused = true; lock.unlock() }
    func expire() { lock.lock(); expired = true; lock.unlock() }

    var isUserPaused: Bool { lock.lock(); defer { lock.unlock() }; return userPaused }
    var isExpired: Bool { lock.lock(); defer { lock.unlock() }; return expired }
}

final class LibraryAnalysisEngine: @unchecked Sendable {
    let library: LALibrary
    let analyzer: LAAnalyzing
    let store: LibraryAnalysisStore
    let runStore: LibraryAnalysisRunStore
    let conditions: LAConditions
    let clock: LAClock
    var calendar: Calendar = .current
    var chunkSize = LAPlanner.chunkSize
    var assetBudget = LAPlanner.assetBudget
    /// Progress for the screen and the Live Activity, every few photos and after every chunk.
    var onProgress: (LAProgress) -> Void = { _ in }
    /// Called after each chunk is saved (tests use it to stop at a chosen boundary).
    var afterChunk: (Int) -> Void = { _ in }
    var log: (String) -> Void = { _ in }

    /// Photos analysed by this engine (tests).
    private(set) var analysedCount = 0
    private var lastHandledWarning: TimeInterval?

    init(library: LALibrary, analyzer: LAAnalyzing, store: LibraryAnalysisStore, runStore: LibraryAnalysisRunStore,
         conditions: LAConditions, clock: LAClock = LASystemClock()) {
        self.library = library
        self.analyzer = analyzer
        self.store = store
        self.runStore = runStore
        self.conditions = conditions
        self.clock = clock
    }

    func progress(total: Int) -> LAProgress {
        let counts = store.counts()
        return LAProgress(analysed: min(counts.analysed, max(total, counts.analysed)), total: max(total, counts.analysed),
                          notOnDevice: counts.notOnDevice, failed: counts.failed, lastUpdate: clock.now())
    }

    /// Runs until everything is analysed or something says pause. Safe to call again at any time: what is
    /// saved is not analysed again.
    func run(stop: LAStopFlag) async -> LARunOutcome {
        let access = library.access()
        guard access != .none else {
            pause(.noAccess)
            return .paused(.noAccess)
        }
        if let reason = LAPlanner.pauseReason(userPaused: stop.isUserPaused, expired: stop.isExpired, conditions: conditions) {
            pause(reason)
            return .paused(reason)
        }
        let years = await library.years()
        let total = years.reduce(0) { $0 + max(0, $1.count) }
        // Only with full access is a photo that is not listed really gone. With "Selected Photos" (or access
        // taken away meanwhile) the rest of the library is just out of sight: its saved results stay.
        // Photos can answer with nothing, or far too little, for a while (a library being moved after an update, an
        // early background launch): then nothing saved is removed, and with nothing listed the run waits.
        let storedRows = store.counts().rows
        if years.isEmpty && storedRows > 0 {
            log("Library Analysis: Photos listed no photos; nothing removed, it goes on later")
            pause(.background)
            return .paused(.background)
        }
        let seesWholeLibrary = access == .full && library.access() == .full
            && LAPlanner.listingLooksComplete(total: total, storedRows: storedRows)
        if seesWholeLibrary { store.removeYears(notIn: Set(years.map(\.year))) }
        let now = clock.now()
        runStore.update { state in
            if state.phase != .running && state.phase != .paused {
                // A new run (first, or after a finished one): fresh counts and a new id for its notification.
                state.runID = UUID().uuidString
                state.yearsDone = []
                state.analysedThisRun = 0
                state.startedAt = now
                state.finishedAt = nil
            }
            state.phase = .running
            state.pauseReason = nil
            state.total = total
            state.lastUpdate = now
        }
        onProgress(progress(total: total))
        var size = chunkSize
        for entry in years {
            if let reason = check(stop) { return pausedOutcome(reason, total: total) }
            runStore.update { $0.currentYear = entry.year }
            let stubs = await library.stubs(year: entry.year)
            if let reason = check(stop) { return pausedOutcome(reason, total: total) }
            if seesWholeLibrary, library.access() == .full {
                store.removeMissing(year: entry.year, keeping: Set(stubs.map(\.id)))
            }
            let plan = LAPlanner.plan(stubs: stubs, stored: store.keys(year: entry.year))
            for stub in plan.favoriteChanges { store.updateFavorite(stub.id, favorite: stub.favorite) }
            for stub in plan.giveUp {
                var record = LARecord(stub: stub, status: .failed)
                record.attempts = LAPlanner.maxAttempts
                record.exifState = .noDetails
                store.save(record, calendar: calendar)
                log("Library Analysis: a photo stopped the app twice; it is skipped")
            }
            var index = 0
            while index < plan.todo.count {
                size = adjustChunkSize(size)
                let chunk = plan.todo[index..<min(index + size, plan.todo.count)]
                for stub in chunk {
                    if stop.isUserPaused || stop.isExpired || Task.isCancelled {
                        return pausedOutcome(stop.isUserPaused ? .user : .expired, total: total)
                    }
                    // In the background iOS ends an app that runs out of memory (often while the overnight Cull
                    // analysis runs too): pause with everything saved, it goes on later.
                    if conditions.memoryShort {
                        log("Library Analysis: memory is short in the background; paused")
                        return pausedOutcome(.background, total: total)
                    }
                    await analyse(stub)
                    if analysedCount % 10 == 0 { onProgress(progress(total: total)) }
                }
                index += chunk.count
                let saved = clock.now()
                let count = chunk.count
                runStore.update { state in
                    state.lastUpdate = saved
                    state.analysedThisRun += count
                    state.hasUnseenResults = true
                }
                onProgress(progress(total: total))
                afterChunk(index)
                if index < plan.todo.count, let reason = check(stop) { return pausedOutcome(reason, total: total) }
            }
            runStore.update { state in
                if !state.yearsDone.contains(entry.year) { state.yearsDone.append(entry.year) }
            }
        }
        let finished = clock.now()
        runStore.update { state in
            state.phase = .finished
            state.pauseReason = nil
            state.currentYear = nil
            state.finishedAt = finished
            state.lastUpdate = finished
        }
        onProgress(progress(total: total))
        return .finished
    }

    private func check(_ stop: LAStopFlag) -> LAPauseReason? {
        if Task.isCancelled && !stop.isUserPaused { return .expired }
        if library.access() == .none { return .noAccess }
        return LAPlanner.pauseReason(userPaused: stop.isUserPaused, expired: stop.isExpired, conditions: conditions)
    }

    private func adjustChunkSize(_ current: Int) -> Int {
        let since = conditions.secondsSinceMemoryWarning()
        var fresh = false
        if let since, since < AnalysisMemoryPressure.quietSeconds {
            // A warning not handled yet: release models and halve the chunk.
            let stamp = clock.now().timeIntervalSince1970 - since
            if lastHandledWarning.map({ abs($0 - stamp) > 1 }) ?? true {
                lastHandledWarning = stamp
                fresh = true
                analyzer.releaseMemory()
                log("Library Analysis: memory warning; smaller chunks and models released")
            }
        }
        return LAPlanner.nextChunkSize(current: current, freshWarning: fresh, full: chunkSize,
                                       minimum: max(1, min(LAPlanner.minChunkSize, chunkSize / 2)))
    }

    private func analyse(_ stub: LAAssetStub) async {
        let attempts = store.markStarted(stub, calendar: calendar)
        let analyzer = self.analyzer
        let outcome = await LABudget.run(seconds: assetBudget, clock: clock) { try await analyzer.analyze(stub) }
        switch outcome {
        case .value(var record):
            record.stub = stub
            record.status = .done
            record.attempts = attempts
            store.save(record, calendar: calendar)
            analysedCount += 1
        case .failed, .timedOut:
            var record = LARecord(stub: stub, status: .failed)
            record.attempts = attempts
            record.exifState = .noDetails
            store.save(record, calendar: calendar)
            analysedCount += 1
            if case .timedOut = outcome { log("Library Analysis: a photo took too long and is skipped") }
        case .cancelled:
            // A clean stop (iOS ended the time it gave, or Pause) is not the photo's fault: the attempt is
            // taken back, else two background stops gave up on every photo being read at those moments.
            // Only a photo that stops the app itself (nothing comes back) keeps the attempt.
            var record = LARecord(stub: stub, status: .pending)
            record.attempts = max(0, attempts - 1)
            record.exifState = .noDetails
            store.save(record, calendar: calendar)
        }
    }

    private func pausedOutcome(_ reason: LAPauseReason, total: Int) -> LARunOutcome {
        pause(reason)
        onProgress(progress(total: total))
        return .paused(reason)
    }

    private func pause(_ reason: LAPauseReason) {
        let now = clock.now()
        runStore.update { state in
            if state.phase == .idle && reason == .noAccess { return }
            state.phase = .paused
            state.pauseReason = reason
            state.lastUpdate = now
        }
    }
}
