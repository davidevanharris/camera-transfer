import Foundation

/// Which photos of a list still need analysing: no saved result (under the key or an older key format) and
/// not marked as unreadable by this app version. Everything already analysed is kept as it is. Pure.
enum CullIncremental {
    static func needsAnalysis(_ items: [CullItem], analysed: Set<String>, failed: Set<String>) -> [CullItem] {
        items.filter { item in
            if analysed.contains(item.analysisKey) { return false }
            if item.legacyAnalysisKeys.contains(where: analysed.contains) { return false }
            return !failed.contains(item.analysisKey)
        }
    }

    /// Splits `count` items into batches of `size` (the overnight work saves and checks between batches).
    static func batches(count: Int, size: Int) -> [Range<Int>] {
        guard count > 0, size > 0 else { return [] }
        return stride(from: 0, to: count, by: size).map { $0..<min($0 + size, count) }
    }
}

/// The real overnight work: unfinished culls first, then the recent days in Photos, newest first, through the
/// same analysis and the same saved results the Cull and Best Photos screens use. Small batches, a save and a
/// check (time left, Low Power Mode, heat, the night's budget) after each, so stopping at any moment loses at
/// most one batch. Never downloads from iCloud (offline): a photo only in iCloud waits for a later open.
struct NightAnalysisWorker: NightWorking {
    var cache: CullAnalysisCache = .shared
    var index: CullSessionIndexStore = .shared
    var stateStore: NightAnalysisStateStore = .shared
    var decisions: CullDecisionStore = .shared
    var analyzer: FrameAnalyzing = VisionFrameAnalyzer()
    var calendar: Calendar = .current
    /// Best Photos days through the Best Photos queue (nil in tests that only check Cull).
    var bestPhotos: NightBestPhotosRunning? = NightBestPhotosAdapter()
    /// Learn's photo reading, the night's last unit (nil in tests that only check Cull).
    var learn: NightLearnRunning? = NightLearnAdapter()
    var log: @Sendable (String) -> Void = { ImportLog.shared.append("Overnight analysis: " + $0) }
    /// Memory is too short for another photo while the app is in the background (`AnalysisLoad.shouldPause`); the
    /// night then stops with everything analysed so far saved, and the next run goes on from there.
    var memoryShort: @Sendable () -> Bool = {
        AnalysisLoad.shouldPause(background: BackgroundCompute.isBackground, availableMB: AnalysisLoad.availableMemoryMB())
    }

    /// Photos analysed tonight (shared by the stop check and the batches).
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        func add(_ amount: Int) {
            lock.lock()
            value += amount
            lock.unlock()
        }
        func set(_ amount: Int) {
            lock.lock()
            value = amount
            lock.unlock()
        }
    }

    /// A batch ended with photos neither analysed nor failed, without being cancelled: the pipeline paused
    /// (`AnalysisPaused`) and returned normally. Pure.
    static func batchPaused(finished: Int, asked: Int, cancelled: Bool) -> Bool {
        !cancelled && finished < asked
    }

    func run(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> NightRunSummary {
        var summary = NightRunSummary(finishedAt: Date())
        // What the analysis trail notes while this runs is the overnight run's (AnalysisTrail.reportAtLaunch).
        AnalysisTrail.setOvernightRunning(true)
        defer { AnalysisTrail.setOvernightRunning(false) }
        defer { log(NightAnalysisWording.lastRun(summary, now: Date(), calendar: calendar)) }
        guard CullPhotosAccess.level.canRead else {
            summary.stopReason = .noPhotosAccess
            stateStore.update { $0.lastRun = summary }
            return summary
        }
        // Any model loaded on the Neural Engine goes before the night's first photo: its reservation of address
        // space is what ran the overnight runs out of it. The night loads its models on the CPU only.
        NeuralEngineModels.shared.releaseAll()
        // One detector pass for the night's Cull units: a fallback left by an earlier run is cleared (the model
        // itself stays loaded, CPU only; it goes on a memory warning).
        let detector = (analyzer as? VisionFrameAnalyzer)?.subjectDetection as? SubjectDetectorCenter
        detector?.beginPass()
        defer { detector?.endPass() }
        let tonight = Counter()
        let stop: @Sendable () -> NightStopReason? = {
            if let reason = shouldStop() { return reason }
            let info = ProcessInfo.processInfo
            return NightConditions.stopReason(expired: false, lowPower: info.isLowPowerModeEnabled,
                                              thermal: NightConditions.thermal(info.thermalState),
                                              analysedTonight: tonight.count, enabled: true,
                                              memoryShort: memoryShort())
        }
        let state = stateStore.load()
        let sessions = index.records()
        var counts: [String: Int] = [:]
        let days = (0..<NightPlanner.recentDays).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: Date()))
        }
        for day in days {
            counts[CullSessionIdentity.dayText(day, calendar: calendar)] = CullPhotosLibrary.count(.day(day), excludeFavorites: false)
        }
        let units = NightPlanner.plan(NightPlanInput(sessions: sessions, doneDays: state.doneDays, dayCounts: counts,
                                                     now: Date(), calendar: calendar, includeLearn: learn != nil))
        log("\(units.count) things to look at")
        for unit in units {
            if let reason = stop() {
                summary.stopReason = reason
                break
            }
            switch unit {
            case .session(let id):
                guard let record = sessions.first(where: { $0.id == id }) else { continue }
                let outcome = await runSession(record, stop: stop, counter: tonight)
                if outcome.analysed > 0 {
                    summary.sessions += 1
                    summary.photosToReview += outcome.analysed
                }
                if let reason = outcome.stopped { summary.stopReason = reason }
            case .day(let day):
                let outcome = await runDay(day, stop: stop, counter: tonight)
                if outcome.analysed > 0 {
                    summary.days += 1
                    summary.photosToReview += outcome.toReview
                }
                if let reason = outcome.stopped { summary.stopReason = reason }
            case .learn:
                // Runs after Best Photos, below.
                continue
            }
            if summary.stopReason != nil { break }
        }
        // Best Photos: the recent days through its own queue and store, so they show their checkmark and open
        // at once. Not after the night was stopped; the photo budget does not apply (most photos are analysed
        // above, what is left is ranking and videos).
        if let bestPhotos, summary.stopReason == nil || summary.stopReason == .budget {
            let bestStop: @Sendable () -> NightStopReason? = {
                if let reason = shouldStop() { return reason }
                let info = ProcessInfo.processInfo
                return NightConditions.stopReason(expired: false, lowPower: info.isLowPowerModeEnabled,
                                                  thermal: NightConditions.thermal(info.thermalState),
                                                  analysedTonight: 0, enabled: true, memoryShort: memoryShort())
            }
            let outcome = await bestPhotos.runRecentDays(shouldStop: bestStop)
            summary.bestDays = outcome.finished
            if let reason = outcome.stopped { summary.stopReason = reason }
        }
        // Learn last, at the lowest priority: a bounded batch of photo settings, stopped like the rest.
        if let learn, units.contains(.learn), summary.stopReason == nil || summary.stopReason == .budget {
            let learnStop: @Sendable () -> NightStopReason? = {
                if let reason = shouldStop() { return reason }
                let info = ProcessInfo.processInfo
                return NightConditions.stopReason(expired: false, lowPower: info.isLowPowerModeEnabled,
                                                  thermal: NightConditions.thermal(info.thermalState),
                                                  analysedTonight: 0, enabled: true, memoryShort: memoryShort())
            }
            if learnStop() == nil {
                let outcome = await learn.read(shouldStop: learnStop)
                summary.learnPhotosRead = outcome.read
                if let reason = outcome.stopped, summary.stopReason == nil { summary.stopReason = reason }
            }
        }
        summary.analysed = tonight.count
        summary.finishedAt = Date()
        // iOS ended the task while the last step was finishing: the night did not end by itself.
        if shouldStop() == .expired { summary.stopReason = .expired }
        cache.flush()
        // Every result is on disk: the night's memory goes back.
        cache.releaseMemory()
        let finished = summary
        stateStore.update { $0.lastRun = finished }
        return summary
    }

    // MARK: Units

    /// New photos of an unfinished cull (the chosen cameras, and singles only when they are shown).
    private func runSession(_ record: CullSessionRecord, stop: @escaping @Sendable () -> NightStopReason?,
                            counter: Counter) async -> (analysed: Int, stopped: NightStopReason?) {
        let source: CullSource
        switch record.kind {
        case .photos:
            guard let scope = record.photosScope else { return (0, nil) }
            source = PhotosCullSource(scope: scope, excludeFavorites: record.excludeFavorites, allowNetwork: false)
        case .library:
            source = FileCullSource()
        case .folder:
            return (0, nil)
        }
        defer { source.close() }
        guard var items = try? await source.loadItems(progress: { _ in }) else { return (0, nil) }
        let key = "\(source.kind.rawValue)|\(source.title)"
        let selection = CullCameraFilterStore.shared.selection(for: key)
            .effective(available: CullCameraFilter.counts(items).map(\.name))
        items = CullCameraFilter.apply(selection, to: items)
        let config = CullPreferences.config()
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let order = BurstGrouper.analysisOrder(items.map(BurstFrame.init(item:)), config: config,
                                               includeSingles: CullPreferences.showSingles())
            .compactMap { byID[$0] }
        let outcome = await analyse(order, source: source, config: config, stop: stop, counter: counter)
        let allDone = outcome.stopped == nil
        if outcome.analysed > 0 || (allDone && record.analysisVersion != FrameAnalysis.currentVersion) {
            index.mutate { contents in
                guard let position = contents.records.firstIndex(where: { $0.id == record.id }) else { return }
                contents.records[position].analysedOvernight += outcome.analysed
                // Every photo is analysed with the current version now: the row's "updating" note goes.
                if allDone { contents.records[position].analysisVersion = FrameAnalysis.currentVersion }
            }
        }
        return outcome
    }

    /// Every photo of one day (Best Photos needs the single photos too). A day finished tonight is remembered
    /// with its photo count, so it is not looked at again until photos are added to it. A day with photos not
    /// decided on yet is listed under Continue Reviewing.
    private func runDay(_ day: Date, stop: @escaping @Sendable () -> NightStopReason?,
                        counter: Counter) async -> (analysed: Int, toReview: Int, stopped: NightStopReason?) {
        let scope = CullPhotosScope.day(day)
        let source = PhotosCullSource(scope: scope, excludeFavorites: false, allowNetwork: false)
        defer { source.close() }
        guard let items = try? await source.loadItems(progress: { _ in }) else { return (0, 0, nil) }
        let config = CullPreferences.config()
        let outcome = await analyse(items, source: source, config: config, stop: stop, counter: counter)
        let key = CullSessionIdentity.dayText(day, calendar: calendar)
        if outcome.stopped == nil {
            let count = source.count
            stateStore.update { $0.markDone(key, count: count) }
        }
        let decided = decisions.decisions(for: items.map(\.id))
        let undecided = items.filter { decided[$0.id] == nil }.count
        if outcome.analysed > 0 && undecided > 0 {
            listDay(scope: scope, items: items, analysed: outcome.analysed)
        }
        return (outcome.analysed, outcome.analysed > 0 ? undecided : 0, outcome.stopped)
    }

    /// Adds the day to Continue Reviewing (or notes the new photos on its row). A day removed from the list
    /// comes back only when photos were added to it since.
    private func listDay(scope: CullPhotosScope, items: [CullItem], analysed: Int) {
        let id = CullSessionIdentity.photos(scope, excludeFavorites: false, calendar: calendar)
        if let removed = index.removedCount(id: id), items.count <= removed { return }
        if var existing = index.record(id: id) {
            existing.analysedOvernight += analysed
            index.upsert(existing)
            return
        }
        let dates = items.compactMap(\.captureDate)
        let record = CullSessionRecord(id: id, kind: .photos, photosScope: scope, title: scope.title,
                                       firstDate: dates.min(), lastDate: dates.max(), photoCount: items.count,
                                       burstsToReview: nil, analysisComplete: false,
                                       analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date(),
                                       thumbnailAssetID: items.first?.assetIdentifier, analysedOvernight: analysed,
                                       addedOvernight: true)
        index.upsert(record)
    }

    // MARK: Analysis

    /// Only the photos without a saved result, `NightPlanner.batchSize` at a time, two at once (gentle on a
    /// charging device), with the stop check before every batch.
    private func analyse(_ items: [CullItem], source: CullSource, config: CullConfig,
                         stop: @escaping @Sendable () -> NightStopReason?,
                         counter: Counter) async -> (analysed: Int, stopped: NightStopReason?) {
        // A Built-in result kept for the default model does not count: tonight gives the photo the model's result.
        let cache = self.cache
        let todo = await CullBlockingWork.perform(.analysis) {
            CullPipeline.partitionAll(items, cache: cache, keepOrder: true, reuseBuiltIn: false).remaining
        }
        var analysed = 0
        for range in CullIncremental.batches(count: todo.count, size: NightPlanner.batchSize) {
            if let reason = stop() { return (analysed, reason) }
            if Task.isCancelled { return (analysed, .expired) }
            var pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: config)
            pipeline.concurrency = 2
            pipeline.keepOrder = true
            pipeline.reusesBuiltInResults = false
            let batch = Counter()
            let finished = Counter()
            await pipeline.run(items: Array(todo[range])) { delivered in
                if !delivered.fromCache { batch.add(delivered.analyses.count) }
                finished.set(delivered.done)
            }
            analysed += batch.count
            counter.add(batch.count)
            // The pipeline paused (memory short in the background) and left photos of this batch: the night stops
            // here, so the day is not marked done with photos never analysed.
            if Self.batchPaused(finished: finished.count, asked: range.count, cancelled: Task.isCancelled) {
                return (analysed, .lowMemory)
            }
        }
        if Task.isCancelled { return (analysed, .expired) }
        return (analysed, nil)
    }
}

/// Runs Best Photos days overnight (a fake in tests).
protocol NightBestPhotosRunning: Sendable {
    func runRecentDays(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> (finished: Int, stopped: NightStopReason?)
}

/// The Best Photos part of the night: the recent days that need it go into the app's Best Photos queue
/// (`BestDaysRunner.shared`, saved in `BestDayStore`), which runs them one at a time through the same pipeline as
/// the screen and saves each finished day's picks. Stopped cleanly when the night ends; the day comes back
/// stopped and runs again next time (or with Resume).
struct NightBestPhotosAdapter: NightBestPhotosRunning {
    func runRecentDays(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> (finished: Int, stopped: NightStopReason?) {
        await NightBestPhotosAdapter.run(now: Date(), shouldStop: shouldStop)
    }

    @MainActor
    static func run(runner given: BestDaysRunner? = nil, now: Date, calendar: Calendar = .current,
                    shouldStop: @escaping @Sendable () -> NightStopReason?) async -> (finished: Int, stopped: NightStopReason?) {
        let runner = given ?? BestDaysRunner.shared
        await runner.load()
        await runner.countDays(refresh: true)
        let days = NightPlanner.bestDays(now: now, calendar: calendar, counts: runner.counts, records: runner.records,
                                         queue: runner.queue)
        guard !days.isEmpty else { return (0, nil) }
        // A card, folder or import session left open in Best Photos shares this model: the queue would replace
        // it. The days run another night.
        guard !runner.model.holdsNonDaySession else { return (0, nil) }
        let started = Date()
        // No continued-task UI or Live Activity for work iOS itself started in the background.
        let session = runner.model.session
        let makeWork = session.makeBackgroundWork
        session.makeBackgroundWork = { nil }
        // iOS started this task in the background: the day's photos are measured although the app is not on
        // screen (without this every day paused at once and stayed "Not finished overnight").
        session.mayAnalyseInBackground = true
        runner.model.overnight = true
        defer {
            session.makeBackgroundWork = makeWork
            session.mayAnalyseInBackground = false
            runner.model.overnight = false
        }
        runner.enqueue(days)
        var stopped: NightStopReason?
        while true {
            if let reason = shouldStop() {
                stopped = reason
                runner.stop(reason: BestDaysWording.notFinishedOvernight)
                break
            }
            let pending = days.contains { day in
                switch runner.queue.status(of: day) {
                case .waiting?, .running?: return true
                default: return false
                }
            }
            if !pending || !runner.isActive { break }
            try? await Task.sleep(nanoseconds: runner.pollNanoseconds)
        }
        let finished = days.filter { (runner.records[$0]?.ranAt ?? .distantPast) >= started }.count
        // Everything on disk before the night's task is reported done (iOS may suspend the app right after).
        await runner.savesFinished()
        return (finished, stopped)
    }
}

/// Learn's part of the night (a fake in tests).
protocol NightLearnRunning: Sendable {
    func read(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> (read: Int, stopped: NightStopReason?)
}

/// Reads the next batch of photo settings for Learn (`LearnScanner`, bounded by its batch limit), checking the
/// night's stop conditions between chunks. Reads only what is on this device; nothing is analysed or changed.
struct NightLearnAdapter: NightLearnRunning {
    func read(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> (read: Int, stopped: NightStopReason?) {
        let reason = NightStopBox()
        let result = await LearnScanner.run(shouldStop: {
            if let found = shouldStop() {
                reason.set(found)
                return true
            }
            return false
        })
        return (result.photosRead, reason.value)
    }
}

private final class NightStopBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: NightStopReason?
    var value: NightStopReason? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
    func set(_ reason: NightStopReason) {
        lock.lock()
        if stored == nil { stored = reason }
        lock.unlock()
    }
}
