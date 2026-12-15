import Foundation

/// A batch of results delivered while analysis runs.
struct CullAnalysisBatch: Sendable {
    var analyses: [(CullContentID, FrameAnalysis)] = []
    var failures: [(CullContentID, String)] = []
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
    var concurrency: Int = CullPipeline.defaultConcurrency
    /// Results are delivered at most this often (seconds) or every `batchSize` results.
    var batchInterval: TimeInterval = 0.4
    var batchSize: Int = 24
    /// Analyse in the order given (most useful first) instead of capture order.
    var keepOrder = false

    static var defaultConcurrency: Int {
        min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    /// Items with a cached analysis, and the rest in capture order.
    static func partition(_ items: [CullItem], cache: CullAnalysisCache, keepOrder: Bool = false) -> (cached: [(CullContentID, FrameAnalysis)], remaining: [CullItem]) {
        let found = cache.analyses(forKeys: items.map(\.analysisKey))
        var cached: [(CullContentID, FrameAnalysis)] = []
        var remaining: [CullItem] = []
        for item in items {
            if let analysis = found[item.analysisKey] {
                cached.append((item.id, analysis))
            } else {
                remaining.append(item)
            }
        }
        if keepOrder { return (cached, remaining) }
        remaining.sort { lhs, rhs in
            switch (lhs.captureDate, rhs.captureDate) {
            case let (l?, r?) where l != r: return l < r
            case (nil, _?): return false
            case (_?, nil): return true
            default: return lhs.name < rhs.name
            }
        }
        return (cached, remaining)
    }

    func run(items: [CullItem], deliver: @escaping @Sendable (CullAnalysisBatch) async -> Void) async {
        let total = items.count
        let (cached, remaining) = CullPipeline.partition(items, cache: cache, keepOrder: keepOrder)
        var done = cached.count
        if !cached.isEmpty || remaining.isEmpty {
            await deliver(CullAnalysisBatch(analyses: cached, failures: [], done: done, total: total, fromCache: true))
        }
        guard !remaining.isEmpty else { return }
        // Load the learned models once before the first frame (their first prediction is slow).
        _ = await CullBlockingWork.perform(.analysis) { AssessmentModels.shared.warmUp() }

        let source = self.source
        let analyzer = self.analyzer
        let config = self.config
        let cache = self.cache
        var pending = CullAnalysisBatch(done: done, total: total)
        var lastDelivery = Date()

        let work: @Sendable (CullItem) async -> (CullContentID, Result<FrameAnalysis, Error>) = { item in
            if Task.isCancelled { return (item.id, .failure(CancellationError())) }
            do {
                let image = try await source.image(for: item, maxPixelSize: config.workingSize, purpose: .analysis)
                if Task.isCancelled { return (item.id, .failure(CancellationError())) }
                // Vision and Core ML run on Dispatch threads, so the cooperative pool stays free for
                // the photos on screen.
                let analysis = try await CullBlockingWork.run(.analysis) { try analyzer.analyze(image, config: config) }
                cache.store(analysis, forKey: item.analysisKey)
                return (item.id, .success(analysis))
            } catch {
                return (item.id, .failure(error))
            }
        }

        await withTaskGroup(of: (CullContentID, Result<FrameAnalysis, Error>).self) { group in
            var next = 0
            while next < min(remaining.count, max(1, concurrency)) {
                let item = remaining[next]
                next += 1
                group.addTask { await work(item) }
            }

            while let finished = await group.next() {
                let (id, outcome) = finished
                switch outcome {
                case .success(let analysis):
                    pending.analyses.append((id, analysis))
                    done += 1
                case .failure(let error):
                    if !(error is CancellationError) {
                        pending.failures.append((id, error.localizedDescription))
                        done += 1
                    }
                }
                if Task.isCancelled {
                    group.cancelAll()
                } else if next < remaining.count {
                    let item = remaining[next]
                    next += 1
                    group.addTask { await work(item) }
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
