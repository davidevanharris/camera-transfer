import Foundation

/// A batch of results delivered while analysis runs.
struct CullAnalysisBatch: Sendable {
    var analyses: [(CullContentID, FrameAnalysis)] = []
    var failures: [(CullContentID, String)] = []
    /// Results of an older analysis version for frames that are analysed again in this run (first batch only):
    /// shown meanwhile, not counted as done.
    var stale: [(CullContentID, FrameAnalysis)] = []
    /// Frames finished so far (analysed, cached or failed) and the total.
    var done: Int
    var total: Int
    var fromCache = false
}

/// Runs analysis over a source: cached results first, then the rest in capture order with bounded
/// concurrency. Cancellable (cancel the calling task); every result is cached as soon as it exists, so a
/// killed or cancelled run resumes where it stopped.
struct CullPipeline: Sendable {
    let source: CullSource
    let analyzer: FrameAnalyzing
    let cache: CullAnalysisCache
    var config: CullConfig
    /// The most photos this run analyses at once. The real limit is lower: `AnalysisLoad.currentConcurrency()`
    /// read again after each photo, and the app-wide `AnalysisGate` shared with every other analysis.
    var concurrency: Int = CullPipeline.maxConcurrency
    /// Results are delivered at most this often (seconds) or every `batchSize` results.
    var batchInterval: TimeInterval = 0.4
    var batchSize: Int = 24
    /// Analyse in the order given (most useful first) instead of capture order.
    var keepOrder = false
    /// Use a saved Built-in result for a photo the default model has not analysed (`CullItem.reusesBuiltInResults`).
    /// The overnight run turns it off: it is the run that gives those photos the model's result.
    var reusesBuiltInResults = true
    /// Photos that ended the app (tests replace it).
    var crashLoop: AnalysisCrashLoop = .shared

    static var defaultConcurrency: Int {
        AnalysisLoad.currentConcurrency()
    }

    /// A ceiling, not the value of the moment: a run created while the list scrolled or the phone was warm
    /// used to keep that lower limit for the whole run.
    static let maxConcurrency = 4

    /// What the cache already knows about a list of items.
    struct Partition {
        /// Items with a saved analysis.
        var cached: [(CullContentID, FrameAnalysis)] = []
        /// Items an earlier run could not analyse (same app version): not tried again.
        var failed: [(CullContentID, String)] = []
        /// The rest, to analyse.
        var remaining: [CullItem] = []
        /// Older-version results of some of `remaining` (they are analysed again; these show meanwhile).
        var stale: [(CullContentID, FrameAnalysis)] = []
    }

    /// Items with a cached analysis, and the rest in capture order.
    static func partition(_ items: [CullItem], cache: CullAnalysisCache, keepOrder: Bool = false) -> (cached: [(CullContentID, FrameAnalysis)], remaining: [CullItem]) {
        let result = partitionAll(items, cache: cache, keepOrder: keepOrder)
        return (result.cached, result.remaining)
    }

    /// Saved results (also under an older key format, which is then saved under the current key), frames
    /// that failed before, and the rest.
    ///
    /// Subject detector: a photo with no result under the model's key but a saved Built-in result counts as
    /// cached when `reuseBuiltIn` and the item allows it (the model is only the default), else it is analysed
    /// again with the Built-in result shown meanwhile (as an older-version result is).
    static func partitionAll(_ items: [CullItem], cache: CullAnalysisCache, keepOrder: Bool = false,
                             reuseBuiltIn: Bool = true) -> Partition {
        // Results sync: analyses from another device waiting for these photos are saved first (quick when none).
        if cache === CullAnalysisCache.shared { ResultsLocalEngine.shared.applyPending(to: items) }
        let found = cache.analyses(forKeys: items.flatMap { [$0.analysisKey] + $0.legacyAnalysisKeys + $0.builtInAnalysisKeys })
        var result = Partition()
        var undecided: [CullItem] = []
        var builtInMeanwhile: [CullContentID: FrameAnalysis] = [:]
        for item in items {
            if let analysis = found[item.analysisKey] {
                result.cached.append((item.id, analysis))
            } else if let analysis = item.legacyAnalysisKeys.lazy.compactMap({ found[$0] }).first {
                // Found under the older key format: keep it under the key that survives a Favorite or a rating.
                cache.store(analysis, forKey: item.analysisKey)
                result.cached.append((item.id, analysis))
            } else if let builtIn = item.builtInAnalysisKeys.lazy.compactMap({ found[$0] }).first {
                if reuseBuiltIn && item.reusesBuiltInResults {
                    result.cached.append((item.id, builtIn))
                } else {
                    undecided.append(item)
                    builtInMeanwhile[item.id] = builtIn
                }
            } else {
                undecided.append(item)
            }
        }
        let failedBefore = cache.failures(forKeys: undecided.map(\.analysisKey))
        let older = cache.staleAnalyses(forKeys: undecided.flatMap { [$0.analysisKey] + $0.legacyAnalysisKeys })
        for item in undecided {
            if let reason = failedBefore[item.analysisKey] {
                result.failed.append((item.id, reason))
            } else {
                result.remaining.append(item)
                if let analysis = older[item.analysisKey] ?? item.legacyAnalysisKeys.lazy.compactMap({ older[$0] }).first
                    ?? builtInMeanwhile[item.id] {
                    result.stale.append((item.id, analysis))
                }
            }
        }
        if !keepOrder {
            result.remaining.sort { lhs, rhs in
                switch (lhs.captureDate, rhs.captureDate) {
                case let (l?, r?) where l != r: return l < r
                case (nil, _?): return false
                case (_?, nil): return true
                default: return lhs.name < rhs.name
                }
            }
        }
        return result
    }

    /// A failure worth remembering across launches: the file was there and could not be read or analysed.
    /// Not an iCloud original that is simply not on the device, or a file that is gone (those can change).
    static func isPermanentFailure(_ error: Error) -> Bool {
        isPermanentFailure(error, cancelled: Task.isCancelled, availableMB: AnalysisLoad.availableMemoryMB())
    }

    /// Not when the run was cancelled, or when memory was low (a decode that failed for lack of memory
    /// works later); only a real unreadable file or analysis error is remembered.
    static func isPermanentFailure(_ error: Error, cancelled: Bool, availableMB: Double?) -> Bool {
        if cancelled || error is CancellationError || error is AnalysisPaused { return false }
        if let availableMB, availableMB < AnalysisLoad.lowMemoryMB { return false }
        if let imageError = error as? CullImageError {
            switch imageError {
            case .unreadable: return true
            case .notOnDevice, .gone: return false
            }
        }
        return true
    }

    func run(items: [CullItem], deliver: @escaping @Sendable (CullAnalysisBatch) async -> Void) async {
        let total = items.count
        // On a Dispatch lane: reading the saved analyses can decode the whole file, which would hold one of the
        // few cooperative-pool threads the photos on screen need.
        let cache = self.cache, keepOrder = self.keepOrder, reuseBuiltIn = reusesBuiltInResults
        let partition = await CullBlockingWork.perform(.analysis) {
            CullPipeline.partitionAll(items, cache: cache, keepOrder: keepOrder, reuseBuiltIn: reuseBuiltIn)
        }
        let remaining = partition.remaining
        var done = partition.cached.count + partition.failed.count
        // Always delivered first, even when nothing is saved, so the screen can stop saying
        // "Checking saved analysis" and show how much is already done.
        await deliver(CullAnalysisBatch(analyses: partition.cached, failures: partition.failed, stale: partition.stale,
                                        done: done, total: total, fromCache: true))
        guard !remaining.isEmpty else { return }
        // The analyser gets ready once before the first frame (the real one loads its learned models, whose
        // first prediction is slow; a fake one has nothing to load).
        let analyzer = self.analyzer
        await CullBlockingWork.perform(.analysis) { analyzer.warmUp() }

        let source = self.source
        let config = self.config
        var pending = CullAnalysisBatch(done: done, total: total)
        var lastDelivery = Date()

        let crashLoop = self.crashLoop
        let trail = AnalysisTrail.shared
        let work: @Sendable (CullItem) async -> (CullContentID, Result<FrameAnalysis, Error>) = { item in
            if Task.isCancelled { return (item.id, .failure(CancellationError())) }
            // A photo whose analysis ended the app twice (AnalysisCrashLoop) is marked as not analysable for this
            // app version, so it is not tried first again on every run.
            if crashLoop.shouldGiveUp(analysisKey: item.analysisKey) {
                cache.storeFailure(AnalysisCrashLoop.failureReason, forKey: item.analysisKey)
                crashLoop.markGivenUp(analysisKey: item.analysisKey)
                return (item.id, .failure(CullImageError.unreadable(AnalysisCrashLoop.failureReason)))
            }
            let photoHash = AnalysisCrashLoop.hash(item.analysisKey)
            do {
                // One permit of the app-wide limit for the decode and the analysis, given back only when
                // both have ended (see `AnalysisGate`). The decoded image goes out of scope with it.
                let analysis = try await AnalysisGate.shared.run {
                    // The read is noted in the trail too (with the photo's hash), until the image is here.
                    let slot = trail.begin(photoHash: photoHash)
                    if let slot { trail.note(source.kind == .photos ? .photosRead : .decode, slot: slot) }
                    let loaded: CullLoadedImage
                    do {
                        loaded = try await source.image(for: item, maxPixelSize: config.workingSize, purpose: .analysis)
                    } catch {
                        if let slot { trail.end(slot) }
                        throw error
                    }
                    if let slot { trail.end(slot) }
                    let image = loaded
                    try Task.checkCancellation()
                    // Vision and Core ML run on Dispatch threads, so the cooperative pool stays free for
                    // the photos on screen.
                    return try await CullBlockingWork.run(.analysis) {
                        try trail.run(photoHash: photoHash) { try analyzer.analyze(image, config: config) }
                    }
                }
                // Saved under the key of the detector that made it (a fallback result under Built-in's key).
                cache.store(analysis, forKey: item.analysisKey)
                return (item.id, .success(analysis))
            } catch {
                if CullPipeline.isPermanentFailure(error) {
                    cache.storeFailure(error.localizedDescription, forKey: item.analysisKey)
                }
                return (item.id, .failure(error))
            }
        }

        await withTaskGroup(of: (CullContentID, Result<FrameAnalysis, Error>).self) { group in
            var next = 0
            var inFlight = 0
            var paused = false
            // The limit is read again after each photo: heat and Low Power Mode lower it while the run goes on.
            let configured = concurrency
            let limit = { min(max(1, configured), AnalysisLoad.currentConcurrency()) }
            while next < min(remaining.count, limit()) {
                let item = remaining[next]
                next += 1
                inFlight += 1
                group.addTask { await work(item) }
            }

            while let finished = await group.next() {
                let (id, outcome) = finished
                inFlight -= 1
                switch outcome {
                case .success(let analysis):
                    pending.analyses.append((id, analysis))
                    done += 1
                case .failure(let error):
                    if error is AnalysisPaused {
                        // In the background with memory short: no new photo starts; this one and the rest wait for
                        // a later run (nothing is marked as failed).
                        paused = true
                    } else if !(error is CancellationError) {
                        pending.failures.append((id, error.localizedDescription))
                        done += 1
                    }
                }
                if Task.isCancelled || paused {
                    group.cancelAll()
                } else {
                    while next < remaining.count && inFlight < limit() {
                        let item = remaining[next]
                        next += 1
                        inFlight += 1
                        group.addTask { await work(item) }
                    }
                }
                let count = pending.analyses.count + pending.failures.count
                if count >= batchSize || (count > 0 && Date().timeIntervalSince(lastDelivery) >= batchInterval) {
                    pending.done = done
                    await deliver(pending)
                    pending = CullAnalysisBatch(done: done, total: total)
                    lastDelivery = Date()
                }
            }
        }
        cache.flush()
        pending.done = done
        await deliver(pending)
    }
}
