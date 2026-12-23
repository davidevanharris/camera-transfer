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
    var log: @Sendable (String) -> Void = { ImportLog.shared.append("Overnight analysis: " + $0) }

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
    }

    func run(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> NightRunSummary {
        var summary = NightRunSummary(finishedAt: Date())
        defer { log(NightAnalysisWording.lastRun(summary, now: Date(), calendar: calendar)) }
        guard CullPhotosAccess.level.canRead else {
            summary.stopReason = .noPhotosAccess
            stateStore.update { $0.lastRun = summary }
            return summary
        }
        let tonight = Counter()
        let stop: @Sendable () -> NightStopReason? = {
            if let reason = shouldStop() { return reason }
            let info = ProcessInfo.processInfo
            return NightConditions.stopReason(expired: false, lowPower: info.isLowPowerModeEnabled,
                                              thermal: NightConditions.thermal(info.thermalState),
                                              analysedTonight: tonight.count, enabled: true)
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
                                                     now: Date(), calendar: calendar))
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
            }
            if summary.stopReason != nil { break }
        }
        summary.analysed = tonight.count
        summary.finishedAt = Date()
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
        if outcome.analysed > 0 {
            index.mutate { contents in
                guard let position = contents.records.firstIndex(where: { $0.id == record.id }) else { return }
                contents.records[position].analysedOvernight += outcome.analysed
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
        let todo = CullPipeline.partitionAll(items, cache: cache, keepOrder: true).remaining
        var analysed = 0
        for range in CullIncremental.batches(count: todo.count, size: NightPlanner.batchSize) {
            if let reason = stop() { return (analysed, reason) }
            if Task.isCancelled { return (analysed, .expired) }
            var pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: config)
            pipeline.concurrency = 2
            pipeline.keepOrder = true
            let batch = Counter()
            await pipeline.run(items: Array(todo[range])) { delivered in
                if !delivered.fromCache { batch.add(delivered.analyses.count) }
            }
            analysed += batch.count
            counter.add(batch.count)
        }
        if Task.isCancelled { return (analysed, .expired) }
        return (analysed, nil)
    }
}
