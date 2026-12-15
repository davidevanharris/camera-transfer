import Foundation
import AVFoundation
import Observation
import UIKit

/// Drives one Story Edit: transcribe → measure → find the story → preview → feedback → save.
@MainActor
@Observable
final class StoryEditorModel {
    enum Phase: Equatable {
        case setup
        case working
        case ready
        case failed(String)
    }

    enum SaveState: Equatable {
        case idle
        case saving(Double)
        case saved(String)
        case failed(String)
    }

    let title: String
    var videos: [BestVideoItem]
    var included: Set<CullContentID>
    var phase: Phase = .setup

    // Settings
    var languages: [StorySpeechLanguages.Language] = []
    var languageID: String?
    var secondLanguageID: String?
    var length: StoryLength
    var transition: StoryTransition
    var includeBRoll: Bool
    var languagesLoaded = false

    // Progress
    var progress = 0.0
    var stage = ""
    /// Per-video notes ("IMG_0042: Music only, not transcribed").
    var notes: [String] = []

    // Result
    private(set) var history = StoryVersionHistory()
    private(set) var candidates: [StoryCandidate] = []
    private(set) var storyVideos: [StoryVideo] = []
    private(set) var transcripts: [String: StoryTranscript] = [:]
    private(set) var composition: StoryComposition?
    let player = AVPlayer()
    var modelStatus: StoryModelAvailability = .unavailable("")
    var planNote: String?
    var feedbackText = ""
    var feedbackMessage: String?
    var isApplying = false
    var saveState: SaveState = .idle
    var savedFile: URL?

    // Subjects found in this set (Vision, only after the user opens it).
    var subjectCounts: [String: Int] = [:]
    var subjectsByVideo: [CullContentID: Set<String>] = [:]
    var isTagging = false

    @ObservationIgnored private var assets: [String: AVAsset] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var tagTask: Task<Void, Never>?
    private let work: BackgroundWork
    @ObservationIgnored var scorer: StoryHighlightScoring = StoryBestOfDayScorer()
    @ObservationIgnored var languageModel: StoryLanguageModel = StoryAppleModel()
    let analyzer = StoryNaturalLanguageAnalyzer()
    @ObservationIgnored private var taste: StoryTaste

    init(title: String, videos: [BestVideoItem]) {
        self.title = title
        self.videos = videos.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        included = Set(videos.map(\.id))
        let taste = StoryTaste.load()
        self.taste = taste
        work = BackgroundWork(kind: .storyEdit)
        length = taste.length
        transition = taste.transition
        includeBRoll = taste.includeBRoll
        modelStatus = languageModel.availability()
        work.onPause = { [weak self] in self?.cancel() }
    }

    var current: StoryVersion? { history.current }
    var plan: StoryPlan? { history.current?.plan }
    var includedVideos: [BestVideoItem] { videos.filter { included.contains($0.id) } }
    var includedDuration: Double { includedVideos.reduce(0) { $0 + $1.duration } }

    func names() -> [String: String] {
        Dictionary(storyVideos.map { ($0.id, $0.item.name) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Setup

    func loadLanguages() async {
        guard !languagesLoaded else { return }
        languages = await StorySpeechLanguages.installed()
        languagesLoaded = true
        if languageID == nil { languageID = languages.first?.id }
    }

    func toggle(_ id: CullContentID) {
        if included.contains(id) { included.remove(id) } else { included.insert(id) }
    }

    func add(_ items: [BestVideoItem]) {
        let known = Set(videos.map(\.id))
        let new = items.filter { !known.contains($0.id) }
        videos = (videos + new).sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        for item in new { included.insert(item.id) }
    }

    /// Vision subjects for this set (people, animals, faces that look alike), so the user can narrow it.
    func findSubjects() {
        guard tagTask == nil else { return }
        isTagging = true
        let items = videos
        tagTask = Task { [weak self] in
            var subjects: [CullContentID: Set<String>] = [:]
            var prints: [String: [[Float]]] = [:]
            for item in items {
                if Task.isCancelled { break }
                guard let asset = try? await BestVideoLibrary.asset(for: item, allowNetwork: false) else { continue }
                let duration = item.duration > 0 ? item.duration : ((try? await asset.load(.duration).seconds) ?? 0)
                guard duration > 0 else { continue }
                let found = await StorySubjectTagger.tag(asset, duration: duration)
                subjects[item.id] = found.subjects
                if !found.facePrints.isEmpty { prints[item.id.rawValue] = found.facePrints }
            }
            for (id, group) in StorySubjectTagger.faceGroups(prints) {
                subjects[CullContentID(rawValue: id), default: []].insert(group)
            }
            guard let self else { return }
            self.subjectsByVideo = subjects
            var counts: [String: Int] = [:]
            for tags in subjects.values { for tag in tags { counts[tag, default: 0] += 1 } }
            self.subjectCounts = counts
            self.isTagging = false
            self.tagTask = nil
        }
    }

    /// Keeps only the clips with this subject.
    func keepOnly(_ subject: String) {
        included = Set(videos.filter { subjectsByVideo[$0.id]?.contains(subject) == true }.map(\.id))
    }

    // MARK: Making the edit

    func start() {
        guard task == nil else { return }
        let chosen = includedVideos
        guard !chosen.isEmpty else { return }
        phase = .working
        notes = []
        progress = 0
        stage = "Getting ready"
        task = Task { [weak self] in
            await self?.run(chosen)
            self?.task = nil
        }
    }

    func cancel() {
        task?.cancel()
        tagTask?.cancel()
    }

    private func report(_ fraction: Double, _ text: String? = nil) {
        progress = max(0, min(1, fraction))
        if let text { stage = text }
        work.report(fraction: progress, subtitle: text)
    }

    private func run(_ chosen: [BestVideoItem]) async {
        KeepAwake.begin(.storyEdit)
        work.begin(title: "Making a story edit", subtitle: "\(chosen.count) videos")
        var outcome = BackgroundWorkOutcome.failure
        defer {
            KeepAwake.end(.storyEdit)
            work.finish(outcome)
        }
        let speechAllowed = await StorySpeechLanguages.authorize()
        await loadLanguages()
        var locales: [String] = []
        if let languageID { locales.append(languageID) }
        if let secondLanguageID, secondLanguageID != languageID { locales.append(secondLanguageID) }
        if locales.isEmpty {
            notes.append("No speech language is installed for on-device recognition, so the edit uses pictures and sound only. \(StorySpeechLanguages.installHelp)")
        } else if !speechAllowed {
            notes.append("Speech recognition is off for this app in Settings; it may still work with the newest on-device recogniser. Nothing is ever sent to a server.")
        }
        let transcriber = StoryTranscriber(locales: locales)
        var inputs: [StoryCandidates.Input] = []
        var videos: [StoryVideo] = []
        assets = [:]
        transcripts = [:]
        let count = Double(chosen.count)
        for (index, item) in chosen.enumerated() {
            if Task.isCancelled { break }
            let base = Double(index) / count
            report(base, "Reading video \(index + 1) of \(chosen.count)")
            let asset: AVAsset
            do {
                asset = try await BestVideoLibrary.asset(for: item, allowNetwork: false)
            } catch BestVideoLibrary.LoadError.notOnDevice {
                notes.append("\(item.name): only in iCloud. Story Edit never downloads, so it was left out.")
                continue
            } catch {
                notes.append("\(item.name): could not be read.")
                continue
            }
            let duration = (try? await asset.load(.duration).seconds) ?? item.duration
            guard duration.isFinite, duration > 0.5 else { continue }
            var display = CGSize.zero
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let loaded = try? await track.load(.naturalSize, .preferredTransform) {
                display = StoryTimeline.displaySize(natural: loaded.0, preferred: loaded.1)
            }
            let video = StoryVideo(id: "v\(videos.count + 1)", item: item, duration: duration, date: item.date, displaySize: display)
            var transcript: StoryTranscript?
            if !locales.isEmpty {
                report(base, "Listening to video \(index + 1) of \(chosen.count)")
                do {
                    transcript = try await transcriber.transcript(for: video, asset: asset) { [weak self] fraction in
                        Task { @MainActor in self?.report(base + 0.7 * fraction / count) }
                    }
                } catch is CancellationError {
                    break
                } catch {
                    notes.append("\(item.name): \(error.localizedDescription)")
                }
                if let note = transcript?.note, note != .speech {
                    notes.append("\(item.name): \(note.label).")
                }
            }
            if Task.isCancelled { break }
            report(base + 0.75 / count, "Measuring video \(index + 1) of \(chosen.count)")
            let scores = (try? await scorer.scores(for: video)) ?? StoryVideoScores.flat(duration: duration)
            videos.append(video)
            assets[video.id] = asset
            if let transcript { transcripts[video.id] = transcript }
            inputs.append(StoryCandidates.Input(video: video, transcript: transcript, scores: scores))
        }
        if Task.isCancelled {
            phase = .setup
            stage = ""
            outcome = .cancelled
            return
        }
        storyVideos = videos
        candidates = StoryCandidates.build(inputs)
        guard !candidates.isEmpty else {
            phase = .failed("No usable moments were found in these videos.")
            return
        }
        report(0.97, "Finding the story")
        let settings = StoryPlannerSettings(target: length.seconds, talkBias: taste.talkBias, includeBRoll: includeBRoll)
        let plan = await makePlan(settings: settings)
        history = StoryVersionHistory()
        history.add(StoryEditState(plan: plan, settings: settings), note: "First edit")
        await compose()
        phase = composition == nil ? .failed(planNote ?? "The edit could not be built.") : .ready
        outcome = .success
        report(1, "Ready")
    }

    /// Apple's on-device model when available and its answer passes every check; else the built-in story.
    private func makePlan(settings: StoryPlannerSettings) async -> StoryPlan {
        modelStatus = languageModel.availability()
        if modelStatus.isAvailable {
            do {
                let selection = try await languageModel.select(candidates, settings: settings)
                let plan = try StoryModelPrompt.plan(from: selection, candidates: candidates, settings: settings)
                planNote = nil
                return plan
            } catch {
                planNote = "Apple Intelligence\u{2019}s choice did not pass the app\u{2019}s checks, so the built-in story rules chose instead."
            }
        } else if case .unavailable(let reason) = modelStatus, !reason.isEmpty {
            planNote = "\(reason) The built-in story rules chose the moments."
        }
        return StoryPlanner.plan(candidates, settings: settings, analyzer: analyzer)
    }

    private func compose() async {
        guard let plan else { return }
        do {
            let built = try await StoryComposer.build(plan.items, assets: assets, names: names(), transition: transition)
            composition = built
            player.replaceCurrentItem(with: built.playerItem())
        } catch {
            composition = nil
            player.replaceCurrentItem(with: nil)
            planNote = error.localizedDescription
        }
    }

    // MARK: Feedback

    func apply(_ change: StoryChange) {
        guard let current, !isApplying else { return }
        isApplying = true
        feedbackMessage = nil
        let state = StoryEditState(plan: current.plan, settings: current.settings)
        let next = StoryEditor.apply(change, to: state, candidates: candidates, analyzer: analyzer)
        if next.plan.items == current.plan.items && change != .shorter && change != .longer {
            feedbackMessage = "Nothing to change for \u{201C}\(change.label)\u{201D} with these videos."
        }
        if next.plan.items.isEmpty {
            feedbackMessage = "That would leave nothing in the edit, so it was not changed."
            isApplying = false
            return
        }
        history.add(next, note: change.label)
        taste.record(change)
        taste.save()
        saveState = .idle
        Task {
            await compose()
            isApplying = false
        }
    }

    func applyText() {
        let text = feedbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let current else { return }
        isApplying = true
        Task {
            var changes: [StoryChange] = []
            if languageModel.availability().isAvailable,
               let intent = try? await languageModel.interpret(text, items: current.plan.items),
               let change = StoryModelPrompt.change(intent) {
                changes = [change]
            }
            if changes.isEmpty { changes = StoryEditor.interpret(text, items: current.plan.items) }
            isApplying = false
            guard !changes.isEmpty else {
                feedbackMessage = "Not sure what to change. Try \u{201C}shorter\u{201D}, \u{201C}more talking\u{201D}, \u{201C}start with the waterfall\u{201D} or \u{201C}remove the part about the car\u{201D}."
                return
            }
            for change in changes { apply(change); while isApplying { try? await Task.sleep(nanoseconds: 50_000_000) } }
            feedbackText = ""
        }
    }

    func undo() {
        history.undo()
        saveState = .idle
        Task { await compose() }
    }

    func select(_ version: StoryVersion) {
        history.select(version.id)
        saveState = .idle
        Task { await compose() }
    }

    func seek(to itemID: Int) {
        guard let entry = composition?.entries.first(where: { $0.itemID == itemID }) else { return }
        player.seek(to: CMTime(seconds: entry.start + entry.overlapBefore, preferredTimescale: 600))
        player.play()
    }

    // MARK: Save

    func save() {
        guard let composition, let plan else { return }
        saveState = .saving(0)
        player.pause()
        let lastDate = plan.items.compactMap { item -> Date? in
            guard let video = storyVideos.first(where: { $0.id == item.videoID }), let date = video.date else { return nil }
            return date.addingTimeInterval(item.range.start)
        }.max()
        Task {
            KeepAwake.begin(.storyEdit)
            work.begin(title: "Saving a story edit", subtitle: StoryText.length(composition.duration))
            defer { KeepAwake.end(.storyEdit) }
            do {
                let folder = try StoryExporter.makeFolder()
                let url = folder.appendingPathComponent("Story Edit \(Self.fileStamp()).mov")
                try await StoryExporter.export(composition, date: lastDate, to: url) { [weak self] fraction in
                    Task { @MainActor in
                        self?.saveState = .saving(fraction)
                        self?.work.report(fraction: fraction * 0.9)
                    }
                }
                work.setPhase("Adding to Photos")
                let result = try await StoryExporter.addToPhotos(url)
                savedFile = url
                saveState = .saved(result.line)
                taste.recordSave(duration: plan.duration, transition: transition, includeBRoll: current?.settings.includeBRoll ?? includeBRoll)
                taste.save()
                work.finish(.success)
            } catch is CancellationError {
                saveState = .idle
                work.finish(.cancelled)
            } catch {
                saveState = .failed(error.localizedDescription)
                work.finish(.failure)
            }
        }
    }

    static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    func cutList() -> String {
        guard let plan else { return "" }
        return StoryExporter.cutList(plan, videos: storyVideos, entries: composition?.entries ?? [])
    }

    @discardableResult
    func share(includeCutList: Bool) -> Bool {
        var items: [Any] = []
        if let savedFile { items.append(savedFile) }
        if includeCutList { items.append(cutList()) }
        guard !items.isEmpty else { return false }
        return CullActivityPresenter.present(items: items, excluded: []) { _, _ in }
    }

    func close() {
        cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        StoryExporter.removeTemporaryFiles()
    }
}
