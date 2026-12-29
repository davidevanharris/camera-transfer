import SwiftUI
import AVFoundation
import Observation

/// The clip finder for one video: analysis in the background (cancellable, with progress, cached), the
/// suggested clips, the user's changes to them, and saving copies. The original is never changed.
@MainActor
@Observable
final class ClipFinderModel {
    enum Phase: Equatable {
        case idle
        case analysing(fraction: Double, step: String)
        case stopped
        case ready
        case failed(String)
    }

    enum SaveState: Equatable {
        case idle
        case saving(String)
        case done(message: String, reencoded: Int)
        case failed(String)
        case needsPermission(String)
    }

    let video: BestVideoItem
    private(set) var phase: Phase = .idle
    private(set) var analysis: ClipAnalysis?
    private(set) var timeline: ClipTimeline?
    private(set) var suggestions: [ClipSuggestion] = []
    /// Ranges the user changed with the handles, by suggestion id.
    private(set) var edited: [Int: VideoTimeRange] = [:]
    private(set) var rejected: Set<Int> = []
    var selected: Int?
    private(set) var saveState: SaveState = .idle
    /// Files of the last save, for the share sheet.
    private(set) var shareFiles: [URL] = []

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Stopped because another video was opened (not the person's Stop): opening this one again goes on.
    @ObservationIgnored private(set) var stoppedForOther = false
    /// Opened again while that stop was still landing: it starts again once the stop has.
    @ObservationIgnored private var resumeAfterStop = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let cache: ClipCache
    @ObservationIgnored var analyzer = ClipAnalyzer()
    @ObservationIgnored var options = ClipFinderOptions()
    /// Suggestions whose handle change was already learned from.
    @ObservationIgnored private var learnedAdjustments: Set<Int> = []
    @ObservationIgnored private var folders: Set<URL> = []
    @ObservationIgnored private var nextManualID = 1000

    init(video: BestVideoItem, cache: ClipCache = .shared) {
        self.video = video
        self.cache = cache
    }

    var duration: Double { analysis?.duration ?? video.duration }
    var visible: [ClipSuggestion] { suggestions.filter { !rejected.contains($0.id) } }
    var isAnalysing: Bool { if case .analysing = phase { return true } else { return false } }
    var isSaving: Bool { if case .saving = saveState { return true } else { return false } }

    func range(_ suggestion: ClipSuggestion) -> VideoTimeRange { edited[suggestion.id] ?? suggestion.range }

    func range(id: Int) -> VideoTimeRange? {
        suggestions.first { $0.id == id }.map { range($0) }
    }

    // MARK: Analysis

    /// Uses the cached analysis, or measures the video in the background. The cached file is read off the main
    /// thread (a read waits for a save of the cache in progress). Returns the task that reads it (tests).
    @discardableResult
    func start() -> Task<Void, Never>? {
        guard task == nil, analysis == nil else { return nil }
        let cache = self.cache
        let key = video.cacheKey
        let opening = Task { [weak self] in
            let cached = await Task.detached(priority: .userInitiated) { cache.analysis(forKey: key) }.value
            guard let self else { return }
            self.task = nil
            if let cached {
                self.apply(cached)
            } else if !Task.isCancelled || self.takeResume() {
                self.measure()
            }
        }
        task = opening
        return opening
    }

    /// Measures the video in the background (no cached analysis).
    private func measure() {
        phase = .analysing(fraction: 0, step: "Opening the video")
        let awake = KeepAwake.jobOwner("analysis-\(video.cacheKey)")
        KeepAwake.begin(.clipFinder, owner: awake)
        let video = self.video
        let analyzer = self.analyzer
        let cache = self.cache
        let progressHandler: @Sendable (Double, String) -> Void = { [weak self] fraction, step in
            guard let model = self else { return }
            Task { @MainActor in model.report(fraction, step) }
        }
        task = Task { [weak self] in
            let job = Task.detached(priority: .utility) { () -> Result<ClipAnalysis, Error> in
                do {
                    let asset = try await BestVideoLibrary.asset(for: video)
                    let analysis = try await analyzer.analyze(asset, progress: progressHandler)
                    return .success(analysis)
                } catch {
                    return .failure(error)
                }
            }
            let outcome = await withTaskCancellationHandler {
                await job.value
            } onCancel: {
                job.cancel()
            }
            KeepAwake.end(.clipFinder, owner: awake)
            guard let self else { return }
            self.task = nil
            ActivityCenter.shared.end(.videoAnalysis, instance: video.cacheKey)
            switch outcome {
            case .success(let analysis):
                let key = video.cacheKey
                Task.detached(priority: .utility) { cache.store(analysis, forKey: key) }  // a file write, off the main thread
                self.apply(analysis)
            case .failure(let error):
                if error is CancellationError || Task.isCancelled {
                    if self.takeResume() {
                        self.measure()
                    } else {
                        self.phase = .stopped
                    }
                } else {
                    self.phase = .failed(PlainError.line("Nothing was changed. Try again.", detail: error.localizedDescription))
                }
            }
        }
    }

    /// The person's Stop.
    func stop() {
        stoppedForOther = false
        resumeAfterStop = false
        task?.cancel()
    }

    /// Another video was opened: this one stops, and goes on when it is opened again.
    func stopForOther() {
        guard task != nil else { return }
        stoppedForOther = true
        resumeAfterStop = false
        task?.cancel()
    }

    /// Opened again after `stopForOther`: goes on, now or once the stop has landed.
    func resumeIfStoppedForOther() {
        guard stoppedForOther else { return }
        if task != nil {
            resumeAfterStop = true
        } else {
            stoppedForOther = false
            if phase == .stopped || phase == .idle { restart() }
        }
    }

    private func takeResume() -> Bool {
        guard resumeAfterStop else { return false }
        resumeAfterStop = false
        stoppedForOther = false
        return true
    }

    /// Measure again (after Stop or a failure).
    func restart() {
        guard task == nil else { return }
        analysis = nil
        start()
    }

    private func report(_ fraction: Double, _ step: String) {
        guard case .analysing(let old, let oldStep) = phase else { return }
        if step == oldStep && fraction - old < 0.01 && fraction < 1 { return }
        phase = .analysing(fraction: min(1, max(0, fraction)), step: step)
        // The app-wide activity pill (shell).
        ActivityCenter.shared.update(.videoAnalysis, instance: video.cacheKey, title: "Analyzing \(video.name)",
                                     detail: step, progress: min(1, max(0, fraction)))
    }

    private func apply(_ analysis: ClipAnalysis) {
        self.analysis = analysis
        let found = ClipWindows.suggestions(analysis, options: options)
        timeline = found.timeline
        suggestions = found.suggestions
        edited = [:]
        rejected = []
        selected = suggestions.first?.id
        phase = .ready
    }

    // MARK: Changes

    func select(_ id: Int?) {
        selected = id
    }

    /// The handles moved: the new range of a suggestion (at least 1 s, inside the video).
    func setRange(_ range: VideoTimeRange, for id: Int) {
        let start = min(max(0, range.start), max(0, duration - 1))
        let end = min(duration, max(start + 1, range.end))
        edited[id] = VideoTimeRange(start: start, end: end)
    }

    func resetRange(for id: Int) {
        edited[id] = nil
    }

    /// "Not this one": hidden, and learned from (the best remaining suggestion is preferred over it).
    func reject(_ id: Int) {
        guard let suggestion = suggestions.first(where: { $0.id == id }) else { return }
        rejected.insert(id)
        if selected == id { selected = visible.first?.id }
        if let preferred = visible.first, preferred.id < 1000, id < 1000 {
            learn(kind: ClipTaste.kind(suggestion.facts), decision: .clipRejected, chosen: range(preferred), passed: suggestion.range,
                  isPeople: suggestion.facts.isPeople)
        }
    }

    func restoreRejected() {
        rejected = []
        if selected == nil { selected = visible.first?.id }
    }

    /// A part chosen by hand (when nothing is suggested, or in addition): 10 s around the middle.
    func addOwnClip() {
        guard let analysis, let timeline else { return }
        let length = min(10, analysis.duration)
        let start = max(0, analysis.duration / 2 - length / 2)
        let range = VideoTimeRange(start: start, end: start + length)
        var facts = ClipWindows.facts(range, timeline: timeline, analysis: analysis)
        facts.duration = length
        let suggestion = ClipSuggestion(id: nextManualID, range: range, score: ClipWindows.mean(timeline, range), facts: facts,
                                        reason: "Your own choice: drag the handles to pick the part.")
        nextManualID += 1
        suggestions.append(suggestion)
        selected = suggestion.id
    }

    /// Learns from saved clips whose handles were moved (once per suggestion).
    private func learnFromAdjustments(_ ids: [Int]) {
        for id in ids where id < 1000 && !learnedAdjustments.contains(id) {
            guard let suggestion = suggestions.first(where: { $0.id == id }), let chosen = edited[id],
                  ClipTaste.isMeaningfulChange(from: suggestion.range, to: chosen) else { continue }
            learnedAdjustments.insert(id)
            learn(kind: ClipTaste.kind(suggestion.facts), decision: .clipAdjusted, chosen: chosen, passed: suggestion.range,
                  isPeople: suggestion.facts.isPeople)
        }
    }

    private func learn(kind: SubjectKind, decision: TasteDecision, chosen: VideoTimeRange, passed: VideoTimeRange, isPeople: Bool) {
        guard TasteLearner.isEnabled(), let analysis, let timeline else { return }
        let difference = ClipWindows.mean(timeline, chosen) - ClipWindows.mean(timeline, passed)
        guard let example = ClipTaste.example(kind: kind, decision: decision,
                                              chosen: ClipTaste.features(chosen, analysis: analysis, isPeople: isPeople),
                                              passed: ClipTaste.features(passed, analysis: analysis, isPeople: isPeople),
                                              scoreDifference: difference) else { return }
        TasteStore.shared.append(example)
    }

    // MARK: Saving

    /// Saves the clips (by suggestion id) as NEW videos, or joined into one highlight reel.
    func save(_ ids: [Int], asReel: Bool) {
        guard !isSaving, let analysis else { return }
        let items = visible.filter { ids.contains($0.id) }
            .map { (id: $0.id, range: range($0)) }
            .sorted { $0.range.start < $1.range.start }
        guard !items.isEmpty else { return }
        learnFromAdjustments(items.map(\.id))
        let count = items.count
        saveState = .saving(asReel ? "Joining \(count) clips into one video\u{2026}"
                                   : (count == 1 ? "Saving the clip\u{2026}" : "Saving \(count) clips\u{2026}"))
        let awake = KeepAwake.jobOwner("save-\(video.cacheKey)")
        KeepAwake.begin(.clipFinder, owner: awake)
        let video = self.video
        let cuts = analysis.sceneCuts
        saveTask = Task { [weak self] in
            let job = Task.detached(priority: .userInitiated) { () -> Result<ClipSaveResult, Error> in
                var madeFolder: URL?
                do {
                    let asset = try await BestVideoLibrary.asset(for: video)
                    try Task.checkCancellation()
                    let folder = try ClipExporter.makeFolder()
                    madeFolder = folder
                    var files: [URL] = []
                    var reencoded = 0
                    if asReel {
                        var pieces: [ClipCopyPlan.Piece] = []
                        for item in items {
                            try Task.checkCancellation()
                            pieces.append(await ClipExporter.plan(asset, range: item.range, cuts: cuts))
                        }
                        let url = folder.appendingPathComponent(ClipCopyPlan.reelTitle(name: video.name)).appendingPathExtension("mov")
                        if try await ClipExporter.exportReel(asset, segments: ClipCopyPlan.reelSegments(pieces), to: url) { reencoded += 1 }
                        files.append(url)
                    } else {
                        for (position, item) in items.enumerated() {
                            try Task.checkCancellation()
                            let piece = await ClipExporter.plan(asset, range: item.range, cuts: cuts)
                            let title = ClipCopyPlan.title(name: video.name, index: position + 1, range: item.range)
                            let url = folder.appendingPathComponent(title).appendingPathExtension("mov")
                            if try await ClipExporter.export(asset, piece: piece, to: url) { reencoded += 1 }
                            files.append(url)
                        }
                    }
                    let original = await ClipExporter.dateAndPlace(video, asset: asset)
                    // Last point a Stop can take effect: once Photos has the files the copies are kept.
                    try Task.checkCancellation()
                    var result = try await ClipExporter.addToPhotos(files, date: original.date, place: original.place)
                    result.reencoded = reencoded
                    return .success(result)
                } catch {
                    // Stopped or failed: nothing of this save is kept in the temporary folder.
                    if let madeFolder { try? FileManager.default.removeItem(at: madeFolder) }
                    return .failure(error)
                }
            }
            let outcome = await withTaskCancellationHandler {
                await job.value
            } onCancel: {
                job.cancel()
            }
            KeepAwake.end(.clipFinder, owner: awake)
            guard let self else {
                // The finder closed while saving: its copies are already in Photos.
                if case .success(let result) = outcome {
                    for folder in Set(result.files.map { $0.deletingLastPathComponent() }) { try? FileManager.default.removeItem(at: folder) }
                }
                return
            }
            self.saveTask = nil
            switch outcome {
            case .success(let result):
                self.shareFiles = result.files
                for file in result.files { self.folders.insert(file.deletingLastPathComponent()) }
                let reached = result.confirmed + result.unconfirmed
                if reached == 0 {
                    self.saveState = .failed(result.line + " The original is unchanged.")
                } else {
                    self.saveState = .done(message: result.line + " The original is unchanged.", reencoded: result.reencoded)
                }
            case .failure(let error):
                if error is CancellationError {
                    // The user stopped it: no message, nothing saved.
                    self.saveState = .idle
                } else if case PhotoExportError.accessDenied? = error as? PhotoExportError {
                    self.saveState = .needsPermission(error.localizedDescription)
                } else {
                    self.saveState = .failed(PlainError.line("Not saved. The original is unchanged; try again.", detail: error.localizedDescription))
                }
            }
        }
    }

    /// Stops a save in progress. The part-written copies are removed and no message is shown; copies that
    /// already reached Photos stay there (the result then says so).
    func cancelSave() {
        guard isSaving, let saveTask else { return }
        saveState = .saving("Stopping\u{2026}")
        saveTask.cancel()
    }

    /// The save in progress, so a caller (tests) can wait for it to end instead of watching the clock.
    var saveInProgress: Task<Void, Never>? { saveTask }

    /// Whether the save in progress is being stopped.
    var isStoppingSave: Bool { saveState == .saving("Stopping\u{2026}") }

    func dismissSaveMessage() {
        if !isSaving { saveState = .idle }
    }

    /// Removes this finder's temporary copies (the copies in Photos stay).
    func removeTemporaryFiles() {
        guard !isSaving else { return }
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        shareFiles = []
    }

    /// Stops everything (the screen closed for good).
    func shutDown() {
        task?.cancel()
        saveTask?.cancel()
        removeTemporaryFiles()
    }
}
