import SwiftUI
import UIKit
import Observation

/// A burst with its ranking, as the review UI sees it.
struct CullBurstState: Identifiable, Hashable {
    let burst: Burst
    var ranks: [CullContentID: FrameRank]
    /// Every frame analysed (or failed): suggestions are final.
    var isReady: Bool

    var id: CullContentID { burst.id }
    var frameIDs: [CullContentID] { burst.frameIDs }
    var count: Int { burst.count }

    /// Suggested best picks, best first.
    var picks: [CullContentID] {
        frameIDs.filter { ranks[$0]?.suggestion == .best }
            .sorted { (ranks[$0]?.score ?? 0) > (ranks[$1]?.score ?? 0) }
    }

    /// The single best frame (or the first frame while analysing).
    var bestID: CullContentID { picks.first ?? frameIDs[0] }
}

enum CullFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case needsReview = "Needs review"
    case bursts = "Bursts"
    case singles = "Singles"

    var id: String { rawValue }
}

/// One culling session: a source, its items, analysis progress, bursts, rankings and decisions.
@MainActor
@Observable
final class CullSessionModel {
    enum Phase: Equatable {
        case idle
        case loading
        case analysing
        case finished
    }

    var phase: Phase = .idle
    var sourceTitle = ""
    var sourceKind: CullSourceKind?
    var items: [CullItem] = []
    var analyses: [CullContentID: FrameAnalysis] = [:]
    var failures: [CullContentID: String] = [:]
    var bursts: [CullBurstState] = []
    var decisions: [CullContentID: CullDecision] = [:]
    var loadedCount = 0
    var progressDone = 0
    var progressTotal = 0
    var config: CullConfig = CullPreferences.config()
    var filter: CullFilter = .all
    var message: String?
    var log: [String] = []
    var selectedBurstID: CullContentID?
    /// Frames per second of the current run (for the log and the progress line).
    var rate: Double?

    private(set) var source: CullSource?
    @ObservationIgnored private var itemIndex: [CullContentID: Int] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var regroupScheduled = false
    @ObservationIgnored private let analyzer: FrameAnalyzing
    @ObservationIgnored private let cache: CullAnalysisCache
    @ObservationIgnored let decisionStore: CullDecisionStore
    @ObservationIgnored let images = CullImageCache()
    @ObservationIgnored private var runStarted: Date?
    @ObservationIgnored private var analysedThisRun = 0

    init(analyzer: FrameAnalyzing = VisionFrameAnalyzer(),
         cache: CullAnalysisCache = .shared,
         decisionStore: CullDecisionStore = .shared) {
        self.analyzer = analyzer
        self.cache = cache
        self.decisionStore = decisionStore
    }

    var hasSession: Bool { source != nil }
    var isRunning: Bool { phase == .loading || phase == .analysing }

    func item(_ id: CullContentID) -> CullItem? {
        itemIndex[id].map { items[$0] }
    }

    func burst(_ id: CullContentID) -> CullBurstState? {
        bursts.first { $0.id == id } ?? bursts.first { $0.frameIDs.contains(id) }
    }

    func decision(_ id: CullContentID) -> CullDecision {
        decisions[id] ?? .undecided
    }

    var suggestions: [CullContentID: CullSuggestion] {
        var result: [CullContentID: CullSuggestion] = [:]
        for burst in bursts {
            for (id, rank) in burst.ranks { result[id] = rank.suggestion }
        }
        return result
    }

    var filteredBursts: [CullBurstState] {
        switch filter {
        case .all: return bursts
        case .needsReview: return bursts.filter { needsReview($0) }
        case .bursts: return bursts.filter { $0.count > 1 }
        case .singles: return bursts.filter { $0.count == 1 }
        }
    }

    func needsReview(_ burst: CullBurstState) -> Bool {
        burst.isReady && burst.frameIDs.contains { decision($0) == .undecided && burst.ranks[$0]?.suggestion != .failed }
    }

    func counts(_ burst: CullBurstState) -> (kept: Int, rejected: Int) {
        var kept = 0
        var rejected = 0
        for id in burst.frameIDs {
            switch decision(id) {
            case .keep: kept += 1
            case .reject: rejected += 1
            case .undecided: break
            }
        }
        return (kept, rejected)
    }

    var totals: (keep: Int, reject: Int, undecided: Int) {
        var keep = 0
        var reject = 0
        for item in items {
            switch decision(item.id) {
            case .keep: keep += 1
            case .reject: reject += 1
            case .undecided: break
            }
        }
        return (keep, reject, items.count - keep - reject)
    }

    // MARK: Session

    func start(_ newSource: CullSource) {
        close()
        source = newSource
        sourceTitle = newSource.title
        sourceKind = newSource.kind
        phase = .loading
        message = nil
        loadedCount = 0
        config = CullPreferences.config()
        appendLog("Opened \(newSource.title) (\(newSource.kind.rawValue))")
        keepAwake(true)
        task = Task { [weak self] in
            await self?.load(newSource)
        }
    }

    func cancelAnalysis() {
        task?.cancel()
        task = nil
        if isRunning {
            phase = .finished
            appendLog("Analysis stopped by the user (\(progressDone) of \(progressTotal) done; results so far are kept)")
            message = "Analysis stopped. Results so far are kept; open the source again to continue."
        }
        keepAwake(false)
    }

    /// Ends the session (decisions stay saved).
    func close() {
        task?.cancel()
        task = nil
        source?.close()
        source = nil
        items = []
        itemIndex = [:]
        analyses = [:]
        failures = [:]
        bursts = []
        decisions = [:]
        selectedBurstID = nil
        progressDone = 0
        progressTotal = 0
        rate = nil
        phase = .idle
        images.removeAll()
        decisionStore.flush()
        keepAwake(false)
    }

    private func load(_ source: CullSource) async {
        let loaded: [CullItem]
        do {
            loaded = try await source.loadItems { count in
                Task { @MainActor [weak self] in self?.loadedCount = count }
            }
        } catch {
            guard self.source === source else { return }
            phase = .idle
            message = error is CancellationError ? "Cancelled." : "Could not read \(source.title): \(error.localizedDescription)"
            appendLog("Load failed: \(error.localizedDescription)")
            self.source?.close()
            self.source = nil
            keepAwake(false)
            return
        }
        guard self.source === source, !Task.isCancelled else { return }
        items = loaded
        itemIndex = Dictionary(loaded.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        decisions = decisionStore.decisions(for: loaded.map(\.id))
        progressTotal = loaded.count
        progressDone = 0
        appendLog("\(loaded.count) shots (\(loaded.reduce(0) { $0 + $1.files.count }) files); \(decisions.count) already decided")
        if loaded.isEmpty {
            message = "No photos (JPEG, HEIF or RAW) were found in \(source.title)."
        }
        regroup()
        phase = .analysing
        runStarted = Date()
        analysedThisRun = 0

        let pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: config)
        await pipeline.run(items: loaded) { [weak self] batch in
            await self?.receive(batch, from: source)
        }
        guard self.source === source else { return }
        if !Task.isCancelled {
            phase = .finished
            let failed = failures.count
            appendLog("Analysis finished: \(analyses.count) analysed, \(failed) not analysed" + (rate.map { String(format: ", %.1f frames/s", $0) } ?? ""))
            logSummary()
        }
        regroup()
        keepAwake(false)
    }

    private func receive(_ batch: CullAnalysisBatch, from source: CullSource) {
        guard self.source === source else { return }
        for (id, analysis) in batch.analyses {
            analyses[id] = analysis
        }
        for (id, reason) in batch.failures {
            failures[id] = reason
            appendLog("Not analysed: \(item(id)?.name ?? id.rawValue): \(reason)")
        }
        if batch.fromCache {
            appendLog("\(batch.analyses.count) results from the cache")
        } else {
            analysedThisRun += batch.analyses.count
            if let runStarted {
                let elapsed = Date().timeIntervalSince(runStarted)
                if elapsed > 1 { rate = Double(analysedThisRun) / elapsed }
            }
        }
        progressDone = batch.done
        scheduleRegroup()
    }

    private func scheduleRegroup() {
        guard !regroupScheduled else { return }
        regroupScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self else { return }
            self.regroupScheduled = false
            self.regroup()
        }
    }

    /// Groups and ranks from what is known now. Cheap: no files are read.
    func regroup() {
        let frames = items.map(BurstFrame.init(item:))
        let analyses = self.analyses
        let distance: BurstGrouper.Distance = { a, b in
            guard let pa = analyses[a]?.featurePrint, let pb = analyses[b]?.featurePrint else { return nil }
            return FeaturePrintMath.distance(pa, pb)
        }
        let grouped = BurstGrouper.group(frames, config: config, distance: distance)
        let failed = Set(failures.keys)
        bursts = grouped.map { burst in
            let ready = burst.frameIDs.allSatisfy { analyses[$0] != nil || failed.contains($0) }
            let ranks = CullRanker.rank(frameIDs: burst.frameIDs, analyses: analyses, failed: failed, config: config)
            return CullBurstState(burst: burst, ranks: ranks, isReady: ready)
        }
        if let selected = selectedBurstID, !bursts.contains(where: { $0.id == selected }) {
            selectedBurstID = burst(selected)?.id
        }
    }

    /// Re-reads the tuning settings and re-ranks from the cached analysis.
    func applyTuning() {
        config = CullPreferences.config()
        regroup()
        appendLog(String(format: "Tuning: keep margin %.2f, keepers %d/%d/%d, burst gap %.2fs × %.1f",
                         config.keepMargin, config.keepersSmall, config.keepersMedium, config.keepersLarge,
                         config.minBurstGap, config.cadenceMultiplier))
    }

    // MARK: Decisions

    func setDecision(_ decision: CullDecision, for id: CullContentID) {
        setDecisions([id: decision])
    }

    func setDecisions(_ changes: [CullContentID: CullDecision]) {
        for (id, decision) in changes {
            decisions[id] = decision == .undecided ? nil : decision
            let members = item(id)?.memberIDs ?? [id]
            decisionStore.set(decision, for: members)
        }
    }

    /// Keep picks and keep candidates, reject the rest (suggestions only for analysed frames).
    func acceptSuggestions(_ burst: CullBurstState) {
        var changes: [CullContentID: CullDecision] = [:]
        for id in burst.frameIDs {
            guard let suggestion = burst.ranks[id]?.suggestion else { continue }
            let decision = suggestion.suggestedDecision
            if decision != .undecided { changes[id] = decision }
        }
        setDecisions(changes)
    }

    /// Keep the best picks, reject every other analysed frame.
    func rejectAllButPicks(_ burst: CullBurstState) {
        let picks = Set(burst.picks)
        var changes: [CullContentID: CullDecision] = [:]
        for id in burst.frameIDs {
            guard let suggestion = burst.ranks[id]?.suggestion, suggestion != .pending, suggestion != .failed else { continue }
            changes[id] = picks.contains(id) ? .keep : .reject
        }
        setDecisions(changes)
    }

    /// The next burst (after `current`, in list order) that still needs review; nil when none.
    func nextBurstNeedingReview(after current: CullContentID?) -> CullContentID? {
        let list = bursts
        let start = current.flatMap { id in list.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        let ordered = Array(list[min(start, list.count)...]) + Array(list[..<min(start, list.count)])
        return ordered.first { needsReview($0) && $0.id != current }?.id
    }

    func adjacentBurst(to current: CullContentID?, offset: Int) -> CullContentID? {
        let list = filteredBursts
        guard !list.isEmpty else { return nil }
        guard let current, let index = list.firstIndex(where: { $0.id == current }) else { return list.first?.id }
        let target = index + offset
        return list.indices.contains(target) ? list[target].id : nil
    }

    // MARK: After actions

    /// Drops deleted shots from the session and forgets their decisions.
    func removeItems(_ ids: [CullContentID]) {
        let gone = Set(ids)
        guard !gone.isEmpty else { return }
        for id in ids {
            if let item = item(id) { decisionStore.forget(item.memberIDs) }
            decisions[id] = nil
            analyses[id] = nil
            failures[id] = nil
        }
        items.removeAll { gone.contains($0.id) }
        itemIndex = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        progressTotal = items.count
        progressDone = min(progressDone, items.count)
        regroup()
    }

    @ObservationIgnored private var holdsIdleTimer = false

    /// Keeps the screen on while analysing (only undoes what it did itself).
    private func keepAwake(_ on: Bool) {
        if on && !holdsIdleTimer {
            holdsIdleTimer = true
            UIApplication.shared.isIdleTimerDisabled = true
        } else if !on && holdsIdleTimer {
            holdsIdleTimer = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: Log

    func appendLog(_ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("\(stamp) \(line)")
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }

    func clearLog() {
        log = []
    }

    private func logSummary() {
        var methods: [SubjectMethod: Int] = [:]
        var low = 0
        var faces = 0
        var aesthetics = 0
        for analysis in analyses.values {
            methods[analysis.subjectMethod, default: 0] += 1
            if analysis.lowConfidence { low += 1 }
            if analysis.faceCount > 0 { faces += 1 }
            if analysis.aesthetics != nil { aesthetics += 1 }
        }
        appendLog("Subject found by mask: \(methods[.foregroundMask] ?? 0), saliency: \(methods[.saliency] ?? 0), centre fallback: \(methods[.centre] ?? 0); small previews: \(low); with faces: \(faces); aesthetics scored: \(aesthetics)")
        appendLog("\(bursts.count) bursts (\(bursts.filter { $0.count > 1 }.count) with several frames)")
    }
}
