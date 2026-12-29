import Foundation
import AVFoundation
import Observation
import UIKit
import Vision

/// Drives one Story Edit: listen (15) → make the edit → sample edit (16) → Change the Edit (17) /
/// Versions (18) → Save (19).
@MainActor
@Observable
final class StoryEditorModel {
    enum Phase: Equatable {
        case transcribing
        /// Paused by the person: finished transcripts are kept; Resume carries on.
        case paused
        /// Some videos had speech that could not be transcribed on this device.
        case needsYou(unrecognized: Int)
        case making
        case ready
        /// Ended by the person: finished transcripts are kept.
        case stopped
        case failed(String)
    }

    enum VideoStatus: Equatable {
        case waiting
        case transcribing(Double)
        case done(spoken: Int)
        /// Speech was heard but not recognised (possibly a language not installed).
        case unrecognized
        case skipped(String)
    }

    struct SavedInfo: Equatable {
        var version: Int
        var duration: Double
        var resolution: String
        var bytes: Int64
        var line: String
    }

    enum SaveState: Equatable {
        case idle
        case saving(fraction: Double, label: String, started: Date)
        case done(SavedInfo)
        case failed(reason: String, detail: String, outOfSpace: Bool, option: StorySaveOption)
    }

    let title: String
    let videos: [BestVideoItem]
    var phase: Phase = .transcribing

    // Settings (from the owner's past choices and the More menu)
    var length: StoryLength
    var transition: StoryTransition
    var includeBRoll: Bool
    var subtitlesOn = true

    // Transcribing (71, 72)
    var status: [CullContentID: VideoStatus] = [:]
    var currentIndex = 0
    var justHeard = ""
    var secondsDone = 0.0
    var secondsTotal = 0.0
    @ObservationIgnored private var startedAt = Date()
    var notes: [String] = []
    var noLanguage = false

    // Result
    private(set) var history = StoryVersionHistory()
    private(set) var candidates: [StoryCandidate] = []
    private(set) var storyVideos: [StoryVideo] = []
    private(set) var composition: StoryComposition?
    let player = AVPlayer()
    var currentTime = 0.0
    var isPlaying = false
    var modelStatus: StoryModelAvailability = .unavailable("")
    var planNote: String?
    /// "Making version 3…" while a new version is built (the old one stays usable).
    var makingVersion: Int?
    var saveState: SaveState = .idle
    var savedFile: URL?
    /// Shown while saving when the save had to start again: the video cannot be made while the app is in the
    /// background (it is drawn on the GPU, which iOS does not allow there).
    var saveRestartNote: String?
    @ObservationIgnored let foregroundSave = ForegroundOnlyWork()
    @ObservationIgnored private var lifecycle: NotificationObservers?
    /// The editor is on screen: the edit plays only then (it starts when the editor opens).
    @ObservationIgnored private(set) var editorOnScreen = false
    @ObservationIgnored private var playWhenShown = false
    /// The moment selected in the editor (tools act on it).
    var selectedID: Int?
    /// List mode (75): default at accessibility sizes and with VoiceOver.
    var listMode = false
    /// The message in the bottom slot with Undo ("Restored Version 1").
    var toast: String?
    var thumbnails: [Int: UIImage] = [:]
    var descriptions: [Int: String] = [:]
    /// People and animals per story video (Vision, only for sets the user opens).
    var subjectsByVideo: [String: Set<String>] = [:]

    @ObservationIgnored private var assets: [String: AVAsset] = [:]
    @ObservationIgnored private var pendingInputs: [StoryCandidates.Input] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var tagTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var undoStack: [StoryVersionHistory] = []
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private(set) var canUndo = false
    /// Words per story video (for trims that never end inside a word).
    @ObservationIgnored private var wordsByVideo: [String: [StoryWord]] = [:]
    private let work: BackgroundWork
    @ObservationIgnored var scorer: StoryHighlightScoring = StoryDefaultScorer.make()
    @ObservationIgnored var languageModel: StoryLanguageModel = StoryAppleModel()
    let analyzer = StoryNaturalLanguageAnalyzer()
    @ObservationIgnored private var taste: StoryTaste

    init(title: String, videos: [BestVideoItem]) {
        self.title = title
        self.videos = videos.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        let taste = StoryTaste.load()
        self.taste = taste
        work = BackgroundWork(kind: .storyEdit)
        length = taste.length
        transition = taste.transition
        includeBRoll = taste.includeBRoll
        modelStatus = languageModel.availability()
        work.onPause = { [weak self] in self?.pause() }
        lifecycle = NotificationObservers(center: .default, [
            (UIApplication.didEnterBackgroundNotification, { [weak self] in self?.foregroundSave.appEnteredBackground() }),
            (UIApplication.didBecomeActiveNotification, { [weak self] in self?.foregroundSave.appBecameActive() }),
        ])
        listMode = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                self.isPlaying = self.player.rate != 0
            }
        }
    }

    var current: StoryVersion? { history.current }
    var plan: StoryPlan? { history.current?.plan }
    var nextVersionNumber: Int { (history.versions.map(\.id).max() ?? 0) + 1 }

    func names() -> [String: String] {
        Dictionary(storyVideos.map { ($0.id, $0.item.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// "Clip 1" for the first video of the story.
    func clipLabel(_ videoID: String) -> String {
        "Clip " + videoID.dropFirst()
    }

    // MARK: Playback

    /// The moment playing now.
    var currentItemID: Int? {
        guard let entries = composition?.entries else { return nil }
        return entries.last { $0.start <= currentTime + 0.05 }?.itemID
    }

    var subtitle: String? {
        guard subtitlesOn, let id = currentItemID, let item = plan?.items.first(where: { $0.candidateID == id }), !item.text.isEmpty else { return nil }
        return StoryText.shorten(item.text, limit: 90)
    }

    func togglePlay() {
        if player.rate != 0 {
            player.pause()
        } else {
            if let duration = composition?.duration, currentTime >= duration - 0.1 { player.seek(to: .zero) }
            player.play()
        }
        isPlaying = player.rate != 0
    }

    func seek(to itemID: Int) {
        guard let entry = composition?.entries.first(where: { $0.itemID == itemID }) else { return }
        seek(seconds: entry.start + entry.overlapBefore)
        player.play()
    }

    func seek(seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: Transcribing (71)

    func start() {
        guard task == nil, phase == .transcribing, candidates.isEmpty else { return }
        startedAt = Date()
        for item in videos where status[item.id] == nil { status[item.id] = .waiting }
        secondsTotal = videos.reduce(0) { $0 + max(0, $1.duration) }
        task = Task { [weak self] in
            await self?.run()
            self?.task = nil
        }
    }

    /// Pause: the work stops; finished transcripts are kept and Resume carries on from there.
    func pause() {
        guard phase == .transcribing else { return }
        pausing = true
        task?.cancel()
    }

    func resume() {
        guard phase == .paused || phase == .stopped, task == nil else { return }
        phase = .transcribing
        start()
    }

    /// Stop Transcribing (after confirmation): ends the work; finished transcripts are kept.
    func stop() {
        pausing = false
        task?.cancel()
        if phase == .paused { phase = .stopped }
    }

    @ObservationIgnored private var pausing = false

    var finishedTranscripts: Int {
        status.values.filter { if case .done = $0 { return true } else { return false } }.count
    }

    var isWorking: Bool { phase == .transcribing || phase == .making || phase == .paused }

    /// Transcription is running now (Search waits for it instead of transcribing at the same time).
    var isTranscribing: Bool { task != nil && phase == .transcribing }

    func stopSaving() {
        if foregroundSave.state == .paused { saveState = .idle }
        foregroundSave.cancel()
        saveTask?.cancel()
    }

    var remainingText: String? {
        StoryProgressText.remaining(done: secondsDone, total: secondsTotal, elapsed: Date().timeIntervalSince(startedAt))
    }

    var doneCount: Int {
        status.values.filter { if case .done = $0 { return true } else { return false } }.count
    }

    var hasMaterial: Bool { !pendingInputs.isEmpty }

    private func report(_ text: String? = nil) {
        let fraction = secondsTotal > 0 ? secondsDone / secondsTotal : Double(currentIndex) / Double(max(1, videos.count))
        work.report(fraction: min(0.95, fraction), subtitle: text)
    }

    private func run() async {
        // One owner name per run: a run ending (an old story's, cancelled) never ends another's.
        let awake = KeepAwake.jobOwner("story-transcribe")
        KeepAwake.begin(.storyEdit, owner: awake)
        work.customWords = .storyTranscribe
        work.begin(title: JobWords.storyTranscribe.running, subtitle: "Transcribing 1 of \(videos.count.formatted())")
        var outcome = BackgroundWorkOutcome.failure
        defer {
            KeepAwake.end(.storyEdit, owner: awake)
            work.finish(outcome)
        }
        _ = await StorySpeechLanguages.authorize()
        let locales = await StoryLanguageChoice.locales()
        noLanguage = locales.isEmpty
        let transcriber = StoryTranscriber(locales: locales)
        var inputs: [StoryCandidates.Input] = []
        var made: [StoryVideo] = []
        var finishedSeconds = 0.0
        for (index, item) in videos.enumerated() {
            if Task.isCancelled { break }
            currentIndex = index
            if case .done = status[item.id], let ready = doneInputs[item.id] {
                made.append(ready.video)
                inputs.append(ready.input)
                assets[ready.video.id] = ready.asset
                finishedSeconds += ready.video.duration
                continue
            }
            status[item.id] = .transcribing(0)
            report("Transcribing \(index + 1) of \(videos.count)")
            let asset: AVAsset
            do {
                asset = try await BestVideoLibrary.asset(for: item, allowNetwork: false)
            } catch BestVideoLibrary.LoadError.notOnDevice {
                status[item.id] = .skipped("Only in iCloud")
                notes.append("\(item.name): only in iCloud. Story Edit never downloads, so it was left out.")
                finishedSeconds += max(0, item.duration)
                continue
            } catch {
                status[item.id] = .skipped("Could not be read")
                finishedSeconds += max(0, item.duration)
                continue
            }
            let duration = (try? await asset.load(.duration).seconds) ?? item.duration
            guard duration.isFinite, duration > 0.5 else {
                status[item.id] = .skipped("Too short")
                continue
            }
            var display = CGSize.zero
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let loaded = try? await track.load(.naturalSize, .preferredTransform) {
                display = StoryTimeline.displaySize(natural: loaded.0, preferred: loaded.1)
            }
            let video = StoryVideo(id: "v\(index + 1)", item: item, duration: duration, date: item.date, displaySize: display)
            var transcript: StoryTranscript?
            if !locales.isEmpty {
                let base = finishedSeconds
                let id = item.id
                do {
                    transcript = try await transcriber.transcript(for: video, asset: asset, progress: { [weak self] fraction in
                        Task { @MainActor in
                            guard let self, case .transcribing = self.status[id] else { return }
                            self.status[id] = .transcribing(fraction)
                            self.secondsDone = base + fraction * duration
                        }
                    }, heard: { [weak self] line in
                        Task { @MainActor in self?.justHeard = line }
                    })
                } catch is CancellationError {
                    status[item.id] = .waiting
                    break
                } catch {
                    notes.append("\(item.name): \(error.localizedDescription)")
                }
                if let last = transcript.flatMap({ StorySentences.sentences($0.words).last }) { justHeard = last.text }
            }
            if Task.isCancelled {
                status[item.id] = .waiting
                break
            }
            let scores = (try? await scorer.scores(for: video)) ?? StoryVideoScores.flat(duration: duration)
            finishedSeconds += duration
            secondsDone = finishedSeconds
            let spoken = StorySentences.sentences(transcript?.words ?? []).count
            if let transcript, (transcript.note == .speech || transcript.note == .windy), transcript.words.count < 3, !locales.isEmpty {
                status[item.id] = .unrecognized
            } else {
                status[item.id] = .done(spoken: spoken)
            }
            if let note = transcript?.note, note != .speech, note != .noSpeech { notes.append("\(item.name): \(note.label).") }
            made.append(video)
            assets[video.id] = asset
            let input = StoryCandidates.Input(video: video, transcript: transcript, scores: scores)
            inputs.append(input)
            doneInputs[item.id] = (video, input, asset)
            wordsByVideo[video.id] = transcript?.words ?? []
        }
        storyVideos = made
        pendingInputs = inputs
        if Task.isCancelled {
            phase = pausing ? .paused : .stopped
            pausing = false
            outcome = .cancelled
            return
        }
        let unrecognized = status.values.filter { $0 == .unrecognized }.count
        if unrecognized > 0 {
            phase = .needsYou(unrecognized: unrecognized)
            outcome = .success
            return
        }
        await makeEdit()
        outcome = phase == .ready ? .success : .failure
    }

    @ObservationIgnored private var doneInputs: [CullContentID: (video: StoryVideo, input: StoryCandidates.Input, asset: AVAsset)] = [:]

    /// "Continue with Picture and Sound", or after Stop: build the edit from what is transcribed.
    func makeFromWhatIsDone() {
        guard task == nil, hasMaterial || !doneInputs.isEmpty else { return }
        task = Task { [weak self] in
            await self?.makeEdit()
            self?.task = nil
        }
    }

    private func makeEdit() async {
        phase = .making
        report("Building the edit")
        // Grouping and planning compare many sentences (NaturalLanguage): off the main thread.
        let inputs = pendingInputs
        candidates = await Task.detached(priority: .userInitiated) { StoryCandidates.build(inputs) }.value
        guard !candidates.isEmpty else {
            phase = .failed("No usable moments were found in these videos.")
            return
        }
        let settings = StoryPlannerSettings(target: length.seconds, talkBias: taste.talkBias, includeBRoll: includeBRoll)
        let plan = await makePlan(settings: settings)
        history = StoryVersionHistory()
        history.add(StoryEditState(plan: plan, settings: settings), note: "First edit")
        undoStack = []
        canUndo = false
        await compose()
        phase = composition == nil ? .failed(planNote ?? "The edit could not be built.") : .ready
        if phase == .ready {
            selectedID = plan.items.first?.candidateID
            if editorOnScreen { player.play() } else { playWhenShown = true }
            tagSubjects()
        }
    }

    /// Screenshot mode only: a finished first edit from invented moments (no files, so the preview is an
    /// empty composition of the right length; nothing is transcribed or rendered).
    func installSampleEdit(_ candidates: [StoryCandidate], reasons: [String], videos: [StoryVideo]) {
        storyVideos = videos
        self.candidates = candidates
        let items = zip(candidates, reasons).map { StoryItem($0, reason: $1) }
        let plan = StoryPlan(items: items, summary: "A day at the lake, from leaving the shore to the evening light.",
                             source: .builtIn)
        let settings = StoryPlannerSettings(target: length.seconds, talkBias: taste.talkBias, includeBRoll: includeBRoll)
        history = StoryVersionHistory()
        history.add(StoryEditState(plan: plan, settings: settings), note: "First edit")
        var start = 0.0
        var entries: [StoryTimelineEntry] = []
        for item in items {
            entries.append(StoryTimelineEntry(itemID: item.candidateID, start: start, duration: item.duration, overlapBefore: 0))
            start += item.duration
        }
        composition = StoryComposition(composition: AVMutableComposition(), videoComposition: AVMutableVideoComposition(),
                                       audioMix: AVMutableAudioMix(), renderSize: CGSize(width: 1920, height: 1080),
                                       entries: entries, duration: start)
        selectedID = items.first?.candidateID
    }

    /// Apple's on-device model when available and its answer passes every check; else the built-in story.
    private func makePlan(settings: StoryPlannerSettings) async -> StoryPlan {
        modelStatus = languageModel.availability()
        if modelStatus.isAvailable {
            do {
                let selection = try await languageModel.select(candidates, settings: settings)
                do {
                    let plan = try StoryModelPrompt.plan(from: selection, candidates: candidates, settings: settings)
                    planNote = nil
                    return plan
                } catch {
                    planNote = StoryPlanNote.checksFailed
                }
            } catch {
                // The model itself had no answer (busy, not ready, too much to read): not a failed check.
                planNote = StoryPlanNote.modelFailed
            }
        } else if case .unavailable(let reason) = modelStatus, !reason.isEmpty {
            planNote = "\(reason) The built-in story rules chose the moments."
        }
        let candidates = self.candidates
        let analyzer = self.analyzer
        return await Task.detached(priority: .userInitiated) {
            StoryPlanner.plan(candidates, settings: settings, analyzer: analyzer)
        }.value
    }

    /// Each preview build gets a number; only the newest one is installed (quick nudges or an edit then
    /// Undo start several, and an older one finishing last showed an older plan than the list).
    @ObservationIgnored private var composeGeneration = 0

    private func compose(keepTime: Bool = false) async {
        guard let plan else { return }
        composeGeneration += 1
        let generation = composeGeneration
        do {
            let built = try await StoryComposer.build(plan.items, assets: assets, names: names(), transition: transition)
            guard generation == composeGeneration else { return }
            composition = built
            let wasPlaying = player.rate != 0
            let time = keepTime ? min(currentTime, max(0, built.duration - 0.1)) : 0
            player.replaceCurrentItem(with: built.playerItem())
            if time > 0 { _ = await player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            currentTime = time
            if wasPlaying { player.play() }
            await loadThumbnails(plan.items)
        } catch {
            guard generation == composeGeneration else { return }
            composition = nil
            player.replaceCurrentItem(with: nil)
            planNote = PlainError.line("Couldn't build the story preview. Your photos and videos are unchanged; try again.",
                                       detail: error.localizedDescription)
        }
    }

    /// Thumbnails of the moments, and a few words for quiet moments ("Boat and water") from Vision's
    /// on-device image classifier.
    private func loadThumbnails(_ items: [StoryItem]) async {
        for item in items where thumbnails[item.candidateID] == nil {
            guard let asset = assets[item.videoID] else { continue }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            let time = CMTime(seconds: item.range.start + min(1, item.duration / 2), preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image else { continue }
            thumbnails[item.candidateID] = UIImage(cgImage: image)
            if item.kind == .action, descriptions[item.candidateID] == nil {
                descriptions[item.candidateID] = await Self.describe(image)
            }
        }
    }

    nonisolated static func describe(_ image: CGImage) async -> String? {
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).performBackgroundSafe([request])
        let labels = (request.results ?? []).filter { $0.confidence > 0.3 }.prefix(2)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        guard let first = labels.first else { return nil }
        let text = labels.count > 1 ? "\(first) and \(labels[1])" : first
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// People and animals in the opened set (a few frames per video, on this device).
    private func tagSubjects() {
        let videos = storyVideos
        let assets = self.assets
        // Kept so a new set or Close stops it (it analyses frames of every video).
        tagTask?.cancel()
        tagTask = Task { [weak self] in
            for video in videos {
                guard !Task.isCancelled else { return }
                guard let asset = assets[video.id] else { continue }
                let found = await StorySubjectTagger.tag(asset, duration: video.duration)
                guard !Task.isCancelled else { return }
                self?.subjectsByVideo[video.id] = found.subjects
            }
        }
    }

    // MARK: Editing by hand (73, 75)

    var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return plan?.items.firstIndex { $0.candidateID == selectedID }
    }

    var durationsByVideo: [String: Double] {
        Dictionary(storyVideos.map { ($0.id, $0.duration) }, uniquingKeysWith: { first, _ in first })
    }

    private func remember() {
        undoStack.append(history)
        if undoStack.count > 50 { undoStack.removeFirst() }
        canUndo = true
    }

    /// Applies a hand edit to the working version at once (undoable). False when it is not possible.
    @discardableResult
    func edit(_ edit: StoryHandEdit) -> Bool {
        guard let plan, let changed = StoryHandEditor.apply(edit, to: plan, words: wordsByVideo, durations: durationsByVideo) else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        remember()
        history.updateCurrent(changed)
        saveState = .idle
        if case .remove(let id) = edit, selectedID == id {
            selectedID = changed.items.first?.candidateID
        }
        if case .restore(let id) = edit { selectedID = id }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { await compose(keepTime: true) }
        return true
    }

    /// Start or end of the selected moment by `delta` seconds (steppers, [ and ]).
    func nudge(start: Bool, by delta: Double) {
        guard let index = selectedIndex, let item = plan?.items[index] else { return }
        let range = item.range
        edit(.trim(id: item.candidateID, start: start ? range.start + delta : range.start, end: start ? range.end : range.end + delta))
    }

    /// Trim the selected moment's start or end to the playhead.
    func trimToPlayhead(start: Bool) {
        guard let index = selectedIndex, let item = plan?.items[index],
              let entry = composition?.entries.first(where: { $0.itemID == item.candidateID }) else { return }
        let source = item.range.start + (currentTime - entry.start)
        edit(.trim(id: item.candidateID, start: start ? source : item.range.start, end: start ? item.range.end : source))
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        history = previous
        canUndo = !undoStack.isEmpty
        saveState = .idle
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let selectedID, plan?.items.contains(where: { $0.candidateID == selectedID }) != true {
            self.selectedID = plan?.items.first?.candidateID
        }
        Task { await compose(keepTime: true) }
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UIAccessibility.isVoiceOverRunning ? 20_000_000_000 : 6_000_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    // MARK: Refine Edit (76)

    /// Makes one new version from everything chosen. Returns the reasons for choices that could not be
    /// met (then nothing is made, so the person can adjust and try again).
    func makeVersion(_ draft: StoryFeedbackDraft) async -> [String] {
        // One version at a time: a second quick tap does not make a duplicate.
        guard makingVersion == nil, let current else { return [] }
        var changes: [StoryChange] = []
        if let excluded = draft.excludedVideos { changes.append(.setVideos(excluded: excluded)) }
        changes += draft.leaveOut.map { StoryChange.remove(candidateID: $0) }
        if let order = draft.order { changes.append(.reorder(order.filter { !draft.leaveOut.contains($0) })) }
        changes += draft.chips
        let typed = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var understood = false
        makingVersion = nextVersionNumber
        defer { makingVersion = nil }
        if !typed.isEmpty {
            var fromText: [StoryChange] = []
            if languageModel.availability().isAvailable,
               let intent = try? await languageModel.interpret(typed, items: current.plan.items),
               let change = StoryModelPrompt.change(intent) {
                fromText = [change]
            }
            if Task.isCancelled { return [] }
            if fromText.isEmpty { fromText = StoryEditor.interpret(typed, items: current.plan.items) }
            if fromText.isEmpty && changes.isEmpty {
                return ["Not sure what to change. Try \u{201C}shorter\u{201D}, \u{201C}more speech\u{201D}, \u{201C}start with the waterfall\u{201D} or \u{201C}remove the part about the car\u{201D}."]
            }
            understood = !fromText.isEmpty
            changes += fromText
        }
        let state = StoryEditState(plan: current.plan, settings: current.settings)
        let candidates = self.candidates
        let analyzer = self.analyzer
        let toApply = changes
        let result = await Task.detached(priority: .userInitiated) {
            StoryEditor.applyAll(toApply, to: state, candidates: candidates, analyzer: analyzer)
        }.value
        if !result.refused.isEmpty {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return result.refused.map { $0.1 }
        }
        remember()
        var next = result.state
        next.plan.removed = []
        history.add(next, note: draft.note(textChanges: understood))
        for change in changes { taste.record(change) }
        taste.save()
        saveState = .idle
        selectedID = next.plan.items.first?.candidateID
        await compose()
        return []
    }

    /// Versions ▸ Restore: makes that version the working one (undoable).
    func restore(_ version: StoryVersion) {
        guard version.id != current?.id else { return }
        remember()
        history.select(version.id)
        saveState = .idle
        selectedID = plan?.items.first?.candidateID
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("Restored Version \(version.id)")
        Task { await compose() }
    }

    /// More ▸ Transitions: the same moments, rebuilt.
    func setTransition(_ value: StoryTransition) {
        transition = value
        Task { await compose(keepTime: true) }
    }

    // MARK: Save Video (78–81)

    var saveOptions: [StorySaveOption] {
        guard let composition else { return [] }
        return StorySaveEstimate.options(renderSize: composition.renderSize, duration: composition.duration)
    }

    func save(_ option: StorySaveOption) {
        startSave(option, restarted: false)
    }

    private func startSave(_ option: StorySaveOption, restarted: Bool) {
        guard let plan, let version = current else { return }
        savedFile = nil
        saveState = .saving(fraction: 0, label: option.label, started: Date())
        saveRestartNote = restarted ? StorySaveWording.restarted : nil
        player.pause()
        let lastDate = plan.items.compactMap { item -> Date? in
            guard let video = storyVideos.first(where: { $0.id == item.videoID }), let date = video.date else { return nil }
            return date.addingTimeInterval(item.range.start)
        }.max()
        let items = plan.items
        let assets = self.assets
        let sourceNames = self.names()
        let transition = self.transition
        saveTask = Task {
            let awake = KeepAwake.jobOwner("story-save")
            KeepAwake.begin(.storyEdit, owner: awake)
            work.customWords = .storySave
            work.begin(title: JobWords.storySave.running, subtitle: option.label)
            defer { KeepAwake.end(.storyEdit, owner: awake) }
            let started = Date()
            var saveFolder: URL?
            do {
                // Making the video draws on the GPU: it stops when the app leaves the screen and starts again
                // when the app is back (`ForegroundOnlyWork`).
                foregroundSave.begin(stop: { [weak self] in self?.saveTask?.cancel() },
                                     restart: { [weak self] in self?.startSave(option, restarted: true) })
                let edit = try await StoryComposer.build(items, assets: assets, names: sourceNames, transition: transition, resolution: option.shortEdge)
                let folder = try StoryExporter.makeFolder()
                saveFolder = folder
                let url = folder.appendingPathComponent("Story Edit \(Self.fileStamp()).mov")
                try await StoryExporter.export(edit, date: lastDate, to: url) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, case .saving = self.saveState else { return }
                        self.saveState = .saving(fraction: fraction, label: option.label, started: started)
                        self.work.report(fraction: fraction * 0.9)
                    }
                }
                try Task.checkCancellation()
                foregroundSave.leftGPUPart()
                work.setPhase("Adding to Photos")
                let result = try await StoryExporter.addToPhotos(url)
                savedFile = url
                guard result.kept else {
                    // Photos did not keep it: say so (the rendered file stays for Share until the editor closes).
                    saveState = .failed(reason: "Photos didn\u{2019}t keep the video", detail: result.line,
                                        outOfSpace: false, option: option)
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    work.finish(.failure)
                    return
                }
                let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
                saveState = .done(SavedInfo(version: version.id, duration: edit.duration, resolution: option.label, bytes: bytes, line: result.line))
                taste.recordSave(duration: plan.duration, transition: transition, includeBRoll: version.settings.includeBRoll)
                taste.save()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                work.finish(.success)
            } catch {
                StoryExporter.removeFolder(saveFolder)
                // An export the app's leaving cut short (stopped by `foregroundSave`, or failed because iOS
                // refused the GPU before the stop) is paused, not failed: no file is kept, and it starts again
                // from the beginning when the app is back.
                if !(error is CancellationError), BackgroundCompute.isBackground { foregroundSave.appEnteredBackground() }
                if foregroundSave.stoppedForBackground {
                    saveState = .saving(fraction: 0, label: option.label, started: Date())
                    work.finish(.paused)
                    foregroundSave.ended()
                    return
                }
                foregroundSave.ended()
                if error is CancellationError {
                    saveState = .idle
                    work.finish(.cancelled)
                    return
                }
                let outOfSpace = StorySaveEstimate.isOutOfSpace(error)
                let free = StorySaveEstimate.freeSpace().map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "less"
                saveState = .failed(reason: outOfSpace ? "Not enough space" : "The video was not saved",
                                    detail: outOfSpace
                                        ? "This video needs about \(ByteCountFormatter.string(fromByteCount: option.bytes, countStyle: .file)). \(free) is free on this \(DeviceWords.word)."
                                        : PlainError.line("Your photos and videos are unchanged. Try again.", detail: error.localizedDescription),
                                    outOfSpace: outOfSpace, option: option)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                work.finish(.failure)
            }
        }
    }

    /// "4K", "1080p"
    nonisolated static func resolution(_ size: CGSize) -> String {
        let long = max(size.width, size.height), short = min(size.width, size.height)
        if long >= 3800 { return "4K" }
        return "\(Int(short))p"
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

    /// Pure: the working version as a cut for the video editor (source seconds per moment, with the
    /// recognised sentences as captions).
    static func editorCut(plan: StoryPlan, videos: [StoryVideo], words: [String: [StoryWord]])
        -> (clips: [EditorImportClip], captions: [EditorImportCaption]) {
        let byID = Dictionary(videos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var clips: [EditorImportClip] = []
        var captions: [EditorImportCaption] = []
        for (index, item) in plan.items.enumerated() {
            guard let video = byID[item.videoID] else { continue }
            let media = EditorProjectImport.mediaRef(photosIdentifier: video.item.assetIdentifier, fileURL: video.item.url)
            clips.append(EditorImportClip(media: media, start: item.range.start, end: item.range.end, mediaDuration: video.duration,
                                          label: "Moment \(index + 1)", note: item.text))
            let inside = (words[item.videoID] ?? []).filter { $0.start >= item.range.start - 0.01 && $0.end <= item.range.end + 0.01 }
            for sentence in StorySentences.sentences(inside) {
                captions.append(EditorImportCaption(clipIndex: clips.count - 1, start: sentence.start, end: sentence.end, text: sentence.text))
            }
        }
        return (clips, captions)
    }

    /// The video editor project made from each version, so opening it again opens that project (with any
    /// changes made there) instead of making another copy.
    /// The plan and transition are kept with it: hand edits change a version in place under the same number, and
    /// Undo reuses numbers, so the number alone could reopen a project without the latest edits.
    @ObservationIgnored private var editorProjects: [Int: StoryEditorProjectMemo] = [:]

    /// Saves the working version as a video editor project (once per version); returns its id. Nil, with a
    /// message, when the project couldn't be saved.
    func openInVideoEditor(store: EditorProjectStore = .shared) -> UUID? {
        guard let plan else { return nil }
        player.pause()
        let version = current?.id ?? 1
        if let existing = editorProjects[version]?.reusable(plan: plan, transition: transition),
           (try? store.load(existing)) != nil { return existing }
        let cut = Self.editorCut(plan: plan, videos: storyVideos, words: wordsByVideo)
        do {
            let id = try EditorProjectImport.importAndSave(title: "Story: \(title), Version \(version)", clips: cut.clips,
                                                           transition: transition == .crossfade ? .crossDissolve : nil,
                                                           captions: cut.captions, origin: "Story Edit",
                                                           detail: "Version \(version)", store: store).id
            editorProjects[version] = StoryEditorProjectMemo(id: id, plan: plan, transition: transition)
            return id
        } catch {
            showToast(PlainError.line("Couldn\u{2019}t open the story in the video editor. Your story is unchanged.",
                                      detail: error.localizedDescription))
            return nil
        }
    }

    /// Facts a caption may be built from (date, time of day, scene words, one heard line).
    func captionFacts() -> CaptionFacts {
        var facts = CaptionFacts()
        facts.date = storyVideos.compactMap(\.date).min()
        facts.videos = 1
        let items = plan?.items ?? []
        facts.scenes = items.compactMap { descriptions[$0.candidateID]?.lowercased() }
            .flatMap { $0.components(separatedBy: " and ") }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        facts.heard = items.first { $0.kind == .speech && $0.text.split(separator: " ").count >= 4 }?.text
        return facts
    }

    /// Shares the saved video with a caption as text.
    func share(caption: String?) {
        player.pause()
        var items: [Any] = []
        if let savedFile { items.append(savedFile) }
        if let caption, !caption.isEmpty { items.append(caption) }
        guard !items.isEmpty else { return }
        CullActivityPresenter.present(items: items, excluded: []) { _, _ in }
    }

    @discardableResult
    func share(file: Bool, cutList includeCutList: Bool) -> Bool {
        player.pause()
        var items: [Any] = []
        if file, let savedFile { items.append(savedFile) }
        if includeCutList { items.append(cutList()) }
        guard !items.isEmpty else { return false }
        return CullActivityPresenter.present(items: items, excluded: []) { _, _ in }
    }

    /// The editor opened: a new edit made while it was closed starts playing now.
    func editorAppeared() {
        editorOnScreen = true
        if playWhenShown {
            playWhenShown = false
            player.play()
        }
    }

    /// The editor closed (or something covers it): nothing plays behind it.
    func editorDisappeared() {
        editorOnScreen = false
        player.pause()
    }

    func showInPhotos() {
        if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) }
    }

    func close() {
        task?.cancel()
        foregroundSave.cancel()
        saveTask?.cancel()
        tagTask?.cancel()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.replaceCurrentItem(with: nil)
        StoryExporter.removeTemporaryFiles()
    }
}

/// The spoken languages chosen in Story Edit's More menu (stored on this device).
enum StoryLanguageChoice {
    static let primaryKey = "storyLanguage"
    static let secondKey = "storySecondLanguage"

    /// The chosen language (else the first installed one), and the second if set.
    static func locales(_ defaults: UserDefaults = .standard) async -> [String] {
        let installed = await StorySpeechLanguages.installed().map(\.id)
        var result: [String] = []
        if let chosen = defaults.string(forKey: primaryKey), installed.contains(chosen) {
            result.append(chosen)
        } else if let first = installed.first {
            result.append(first)
        }
        if let second = defaults.string(forKey: secondKey), installed.contains(second), !result.contains(second) {
            result.append(second)
        }
        return result
    }
}

/// Why the built-in story rules chose instead of Apple Intelligence.
enum StoryPlanNote {
    /// Its answer didn't pass the app's checks.
    static let checksFailed = "Apple Intelligence\u{2019}s choice did not pass the app\u{2019}s checks, so the built-in story rules chose instead."
    /// It gave no answer this time.
    static let modelFailed = "Apple Intelligence couldn\u{2019}t make a choice this time, so the built-in story rules chose instead."
}

/// The video editor project made from one story version, and what it was made from.
struct StoryEditorProjectMemo: Equatable {
    var id: UUID
    var plan: StoryPlan
    var transition: StoryTransition

    /// The project's id when it was made from exactly this plan and transition; nil when the story changed since.
    func reusable(plan: StoryPlan, transition: StoryTransition) -> UUID? {
        plan == self.plan && transition == self.transition ? id : nil
    }
}
